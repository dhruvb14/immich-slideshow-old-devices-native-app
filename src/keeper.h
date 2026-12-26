/* The file pause-until, which the app writes and immichframe-keeper reads, and what the
   keeper does next.  Plain C, so that test/run.sh can run it on a Mac. */
#include <stdlib.h>
#include <string.h>

#define HANG        60    /* seconds without a beat while in front */
#define LEFT_GRACE  300   /* seconds after Home before coming back */
#define START_GRACE 45    /* seconds a fresh launch gets to start beating */

/* In the file instead of a time.  Not a time far away: one more than a day ahead does
   not count.  Older versions read it as no pause. */
#define FOR_GOOD    "until switched back on\n"

/* the time the pause ends, -1: when it is switched back on, 0: there is none */
static inline double paused_until(const char *text, double now)
{
	double t = strtod(text, NULL);

	if (!strncmp(text, FOR_GOOD, strlen(FOR_GOOD) - 1))
		return -1;
	/* a wrong clock must not pause the frame for ever */
	return t > now && t < now + 86400 ? t : 0;
}

enum { NOTHING, FINE, HUNG, BRING_BACK, OPEN };

/* state and age: of the last beat, 'f' in front, 'b' in the background, 0 unknown.
   launched, seen, started: seconds since the keeper opened the app, saw this process of it
   first, and started itself. */
static inline int decide(int paused, int running, char state, long age, long launched, long seen, long started)
{
	/* Somebody may have it open, so a hang still needs help.  One just opened may not
	   have beaten yet: the last beat is then from before a crash or a restart. */
	if (paused)
		return running && state == 'f' && age >= HANG && launched >= START_GRACE && seen >= START_GRACE ? HUNG : NOTHING;
	if (!running)
		return OPEN;
	if (launched < START_GRACE)
		return NOTHING;
	if (state == 'f' && age < HANG)
		return FINE;
	if (state == 'b')
		return age < LEFT_GRACE && started > START_GRACE ? NOTHING : BRING_BACK;
	return HUNG;
}
