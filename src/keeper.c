/*
 * immichframe-keeper: a root LaunchDaemon that keeps the photo frame on screen.
 *
 *  - app not running            -> open it (crash, reboot, swiped away)
 *  - in front but not beating   -> it hangs: kill it, then open it
 *  - left with Home             -> bring it back after LEFT_GRACE seconds
 *  - pause-until in the future  -> do nothing (set from the app's settings)
 *
 * The app writes "fg" or "bg" to DATA/heartbeat every few seconds.
 */
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <errno.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

#define BUNDLE_ID   "org.immichframe.app"
#define PROC_NAME   "ImmichFrame"
#define DATA        "/var/mobile/Library/ImmichFrame"
#define LOG         "/var/log/immichframe-keeper.log"
#define POLL        5
#define HANG        60    /* seconds without a beat while in front */
#define LEFT_GRACE  300   /* seconds after Home before coming back */
#define START_GRACE 45    /* seconds a fresh launch gets to start beating */
#define FAST_TRIES  6     /* launches in a row before slowing down */
#define SLOW_WAIT   300

typedef int (*LaunchFn)(CFStringRef, CFDictionaryRef, Boolean);
typedef CFStringRef (*ErrFn)(int);

static LaunchFn launch_app;
static ErrFn launch_error;
static CFStringRef unlock_key;

static void say(const char *fmt, ...)
{
	struct stat st;
	char when[32];
	time_t now = time(NULL);
	va_list ap;
	FILE *f;

	if (!stat(LOG, &st) && st.st_size > 256 * 1024)
		rename(LOG, LOG ".old");
	if (!(f = fopen(LOG, "a")))
		return;
	strftime(when, sizeof when, "%Y-%m-%d %H:%M:%S", localtime(&now));
	fprintf(f, "%s ", when);
	va_start(ap, fmt);
	vfprintf(f, fmt, ap);
	va_end(ap);
	fputc('\n', f);
	fclose(f);
}

static pid_t find_app(void)
{
	int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
	struct kinfo_proc *procs = NULL;
	size_t len = 0, i, n;
	pid_t pid = 0;

	if (sysctl(mib, 4, NULL, &len, NULL, 0) < 0)
		return -1;
	len += 16 * sizeof *procs;
	if (!(procs = malloc(len)))
		return -1;
	if (sysctl(mib, 4, procs, &len, NULL, 0) < 0) {
		free(procs);
		return -1;
	}
	n = len / sizeof *procs;
	for (i = 0; i < n; i++)
		if (!strcmp(procs[i].kp_proc.p_comm, PROC_NAME) &&
		    procs[i].kp_proc.p_stat != SZOMB)
			pid = procs[i].kp_proc.p_pid;
	free(procs);
	return pid;
}

/* 'f' in front, 'b' in the background, 0 unknown; *age in seconds */
static char beat(long *age)
{
	struct stat st;
	char c = 0;
	FILE *f = fopen(DATA "/heartbeat", "r");

	*age = 0;
	if (!f)
		return 0;
	if (fread(&c, 1, 1, f) != 1)
		c = 0;
	if (!fstat(fileno(f), &st))
		*age = (long)(time(NULL) - st.st_mtime);
	fclose(f);
	return c;
}

static int paused(void)
{
	double until = 0;
	FILE *f = fopen(DATA "/pause-until", "r");

	if (!f)
		return 0;
	if (fscanf(f, "%lf", &until) != 1)
		until = 0;
	fclose(f);
	/* a wrong clock must not pause the frame for ever */
	return until > time(NULL) && until < time(NULL) + 86400;
}

static int open_app(void)
{
	const void *k[1], *v[1];
	CFDictionaryRef opts = NULL;
	char msg[128] = "";
	int rc;

	if (unlock_key) {
		k[0] = unlock_key;
		v[0] = kCFBooleanTrue;
		opts = CFDictionaryCreate(NULL, k, v, 1, &kCFTypeDictionaryKeyCallBacks,
					  &kCFTypeDictionaryValueCallBacks);
	}
	rc = launch_app(CFSTR(BUNDLE_ID), opts, 0);
	if (opts)
		CFRelease(opts);
	if (rc && launch_error) {
		CFStringRef s = launch_error(rc);
		if (s)
			CFStringGetCString(s, msg, sizeof msg, kCFStringEncodingUTF8);
	}
	say("open: %d %s", rc, msg);
	return rc;
}

int main(void)
{
	void *sbs = dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/"
			   "SpringBoardServices", RTLD_NOW);
	time_t launched = 0, started = time(NULL);
	CFStringRef *key;
	int tries = 0;

	if (sbs) {
		launch_app = (LaunchFn)dlsym(sbs, "SBSLaunchApplicationWithIdentifierAndLaunchOptions");
		launch_error = (ErrFn)dlsym(sbs, "SBSApplicationLaunchingErrorString");
		key = (CFStringRef *)dlsym(sbs, "SBSApplicationLaunchOptionUnlockDeviceKey");
		unlock_key = key ? *key : NULL;
	}
	say("keeper started: launch %s, unlock %s", launch_app ? "ok" : "MISSING",
	    unlock_key ? "ok" : "missing");
	if (!launch_app) {
		sleep(60);
		return 1;
	}

	for (;; sleep(POLL)) {
		time_t now = time(NULL);
		pid_t pid;
		long age;
		char state;

		if (now < launched)          /* the clock was set back */
			launched = 0;
		if (paused() || (pid = find_app()) < 0)
			continue;
		state = beat(&age);

		if (pid) {
			if (now - launched < START_GRACE)
				continue;
			if (state == 'f' && age < HANG) {
				tries = 0;
				continue;
			}
			if (state == 'b' && age < LEFT_GRACE && now - started > START_GRACE)
				continue;
			if (state != 'b') {
				say("pid %d: no beat for %ld s, killing it", pid, age);
				kill(pid, SIGKILL);
				sleep(2);
			} else {
				say("left %ld s ago, bringing it back", age);
			}
		} else {
			say("not running (last beat '%c' %ld s ago)", state ? state : '-', age);
		}
		if (tries >= FAST_TRIES && now - launched < SLOW_WAIT)
			continue;
		tries++;
		if (!open_app())
			launched = time(NULL);
	}
}
