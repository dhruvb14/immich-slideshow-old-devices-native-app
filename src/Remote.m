#import "Mqtt.h"
#import "Tls.h"
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>
#pragma clang diagnostic ignored "-Wdeprecated-declarations"    /* SecureTransport: iOS 9 has nothing newer */

#define HEAD       8192         /* bytes */
#define BODY       65536
#define LOG        (512 * 1024)
#define READ_TIME  5            /* seconds, from connecting to the end of the request */
#define TIME       20
#define WRONG_TIME 2
#define MAIN_TIME  5
#define EACH       4            /* connections of one address, and of all */
#define ALL        8
/* no i, l, o, 0 and 1: it is read off the screen and typed */
#define LETTERS    "abcdefghjkmnpqrstuvwxyz23456789"

static double uptime(void) { return [NSProcessInfo processInfo].systemUptime; }

/* One connection; its own thread is the only one that closes the socket */
@interface Connection : NSObject {
@public
	int fd, stage;          /* stage is guarded by the list of connections */
	NSString *peer;
	double until;           /* uptime */
	SSLContextRef tls;
}
@end
@implementation Connection
- (void)dealloc { if (tls) CFRelease(tls); }
- (void)hangUp { shutdown(fd, SHUT_RDWR); }     /* wakes its thread */
- (BOOL)wait:(short)what
{
	struct pollfd p = {fd, what, 0};
	for (;;) {
		double left = until - uptime();
		if (left <= 0)
			return NO;
		int n = poll(&p, 1, (int)(left * 1000) + 1);
		if (n > 0)
			return YES;
		if (n < 0 && errno != EINTR)
			return NO;
	}
}
/* 0 or less: it went away, or took too long */
- (ssize_t)receive:(void *)b max:(size_t)max
{
	for (;;) {
		if (![self wait:POLLIN])
			return -1;
		ssize_t n = recv(fd, b, max, 0);
		if (n >= 0 || (errno != EAGAIN && errno != EINTR))
			return n;
	}
}
static OSStatus readRaw(SSLConnectionRef c, void *b, size_t *len)
{
	size_t at = 0, all = *len;
	for (ssize_t n; at < all; at += n)
		if ((n = [(__bridge Connection *)c receive:(char *)b + at max:all - at]) <= 0)
			break;
	*len = at;
	return at == all ? noErr : errSSLClosedAbort;
}
static OSStatus writeRaw(SSLConnectionRef ref, const void *b, size_t *len)
{
	Connection *c = (__bridge Connection *)ref;
	size_t at = 0, all = *len;
	while (at < all && [c wait:POLLOUT]) {
		ssize_t n = send(c->fd, (const char *)b + at, all - at, 0);
		if (n > 0)
			at += n;
		else if (errno != EAGAIN && errno != EINTR)
			break;
	}
	*len = at;
	return at == all ? noErr : errSSLClosedAbort;
}
/* What is no TLS 1.2 fails here, and plain HTTP at its first byte: SecureTransport would
   take that for a long message and wait for the rest. */
- (BOOL)encrypt:(Identity *)i
{
	char first;
	if (![self wait:POLLIN] || recv(fd, &first, 1, MSG_PEEK) != 1 || first != 0x16)
		return NO;
	return i && (tls = tlsServer(i, (__bridge SSLConnectionRef)self, readRaw, writeRaw));
}
/* 0: it went away, or took too long */
- (size_t)read:(void *)b max:(size_t)max
{
	size_t n = 0;
	/* what is left of the last record, or it would wait for the next one to fill the buffer */
	if (!SSLGetBufferedReadSize(tls, &n) && n)
		max = MIN(max, n);
	for (n = 0; !n && !SSLRead(tls, b, max, &n); );  /* a message of TLS itself brings nothing */
	return n;
}
- (BOOL)write:(NSData *)d
{
	size_t n = 0;
	return !SSLWrite(tls, d.bytes, d.length, &n) && n == d.length;
}
@end

@interface Answer : NSObject {
@public
	int code;
	NSString *type, *more;
	NSData *body;
	BOOL restart;
}
@end
@implementation Answer
- (NSData *)head
{
	return [[NSString stringWithFormat:@"HTTP/1.1 %d %@\r\nContent-Type: %@; charset=utf-8\r\nContent-Length: %lu\r\nConnection: close\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n%@\r\n",
		 code, code == 200 ? @"OK" : @"Refused", type, (unsigned long)body.length, more ?: @""] dataUsingEncoding:NSUTF8StringEncoding];
}
@end

static Answer *json(int code, NSDictionary *d)
{
	Answer *a = [Answer new];
	a->code = code;
	a->type = @"application/json";
	a->body = [NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingPrettyPrinted error:NULL];
	return a;
}
/* the web page, web/page.html: the same for everybody, and without a login of any use to nobody */
static Answer *page(void)
{
	NSData *d = [NSData dataWithContentsOfFile:[[NSBundle mainBundle] pathForResource:@"page" ofType:@"html"] ?: @""];
	if (!d)
		return nil;
	Answer *a = [Answer new];
	a->code = 200;
	a->type = @"text/html";
	a->more = @"Content-Security-Policy: frame-ancestors 'none'\r\nX-Frame-Options: DENY\r\nReferrer-Policy: no-referrer\r\n";
	a->body = d;
	return a;
}
static Answer *no(int code, NSString *why) { return json(code, @{@"error": why}); }
static Answer *with(Answer *a, NSString *header) { a->more = header; return a; }
static Answer *done(NSString *why) { return why ? no(409, why) : json(200, @{@"ok": @YES}); }

/* in the same time however much of it is right */
static BOOL same(NSString *given, NSString *token)
{
	NSData *g = [given dataUsingEncoding:NSUTF8StringEncoding], *t = [token dataUsingEncoding:NSUTF8StringEncoding];
	const uint8_t *a = g.bytes, *b = t.bytes;
	NSUInteger bad = g.length ^ t.length;
	for (NSUInteger i = 0; i < t.length; i++)
		bad |= b[i] ^ (g.length ? a[i % g.length] : 0);
	return t.length && !bad;
}

NSInteger makesRoom(NSArray<NSArray *> *open, NSString *peer)
{
	NSInteger same = 0, reading = -1, wrong = -1, own = -1;
	for (NSInteger i = (NSInteger)open.count - 1; i >= 0; i--) {    /* ends at the oldest */
		BOOL its = [open[i][0] isEqual:peer];
		int stage = [open[i][1] intValue];
		if (its) same++;
		if (stage == READING) reading = i;
		if (stage == READING && its) own = i;
		if (stage == WRONG) wrong = i;
	}
	if (same >= EACH)
		return own >= 0 ? own : -2;
	if (open.count < ALL)
		return -1;
	return reading >= 0 ? reading : wrong >= 0 ? wrong : -2;
}

static BOOL like(NSString *s, NSString *pattern)
{
	NSRange r = [s rangeOfString:pattern options:NSRegularExpressionSearch | NSAnchoredSearch];
	return r.location == 0 && r.length == s.length;
}
static BOOL goodUser(id s) { return [s isKindOfClass:[NSString class]] && like(s, @"[A-Za-z0-9._-]{1,32}"); }

@implementation Remote {
	Store *_store;
	__weak id<RemoteFrame> _frame;
	int _port, _listening;                          /* a number for each time it listens; 0: it does not */
	int _times;
	dispatch_source_t _accept;
	dispatch_semaphore_t _closed;
	dispatch_queue_t _queue, _talk;
	NSMutableArray<Connection *> *_open;            /* oldest first; guards itself, _token and _user for the others */
	NSString *_token, *_user;
	Identity *_identity;                            /* while it is on; this and the next ones: main thread */
	NSString *_key, *_cert;                         /* as in the file */
	NSString *_problem;
	BOOL _making, _broken;
}

- (instancetype)initWithStore:(Store *)store frame:(id<RemoteFrame>)frame port:(int)port
{
	if (!(self = [super init]))
		return nil;
	_store = store;
	_frame = frame;
	_port = port;
	_open = [NSMutableArray new];
	_queue = dispatch_queue_create("remote", DISPATCH_QUEUE_SERIAL);
	_talk = dispatch_queue_create("remote talk", DISPATCH_QUEUE_CONCURRENT);
	_user = @"photoframe";
	NSData *d = [NSData dataWithContentsOfFile:self.file];
	NSDictionary *c = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
	NSString *t = [c isKindOfClass:[NSDictionary class]] ? c[@"token"] : nil;
	if ([t isKindOfClass:[NSString class]] && [t rangeOfString:@"^([" LETTERS "]{4}-){6}[" LETTERS "]{4}$" options:NSRegularExpressionSearch].length) {
		_token = t;
		_on = [c[@"on"] isEqual:@YES];
		if (goodUser(c[@"user"]))
			_user = c[@"user"];
		if ([c[@"key"] isKindOfClass:[NSString class]] && [c[@"cert"] isKindOfClass:[NSString class]]) {
			_key = c[@"key"];
			_cert = c[@"cert"];
		}
	}
	[self start];
	return self;
}

#pragma mark the switch

/* apart from config.json: nothing sent to the app can switch it on */
- (NSString *)file { return [_store.folder stringByAppendingPathComponent:@"remote.json"]; }
- (NSString *)token { @synchronized (_open) { return _token; } }
- (NSString *)user { @synchronized (_open) { return _user; } }
- (NSString *)pin { return _identity.pin; }
- (NSString *)problem { return !_on ? nil : _making ? @"Preparing the key\u2026" : _problem; }

/* nil when the system gives nothing random */
static NSString *fresh(void)
{
	NSMutableString *s = [NSMutableString new];
	FILE *f = fopen("/dev/urandom", "r");
	int c;
	if (!f)
		return nil;
	while (s.length < 34 && (c = fgetc(f)) != EOF) {
		if (c >= 31 * 8)        /* each letter as likely as the others */
			continue;
		[s appendFormat:@"%c", s.length % 5 == 4 ? '-' : LETTERS[c % 31]];
	}
	fclose(f);
	return s.length == 34 ? s : nil;
}

BOOL savePrivately(NSData *d, NSString *file)
{
	NSString *new = [file stringByAppendingString:@".new"];
	unlink(new.fileSystemRepresentation);
	int f = open(new.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL, 0600);
	BOOL ok = f >= 0 && write(f, d.bytes, d.length) == (ssize_t)d.length && !fsync(f);
	if (f >= 0)
		close(f);
	return ok && !rename(new.fileSystemRepresentation, file.fileSystemRepresentation);
}

- (void)save
{
	NSData *d = [NSJSONSerialization dataWithJSONObject:@{@"on": _on ? @YES : @NO, @"token": self.token, @"user": self.user, @"key": _key ?: @"", @"cert": _cert ?: @""} options:0 error:NULL];
	if (!savePrivately(d, self.file))
		[_store log:@"remote control: the setting could not be saved"];
}

- (void)setOn:(BOOL)on
{
	if (on && !self.token) {
		NSString *t = fresh();
		if (!t)
			return;
		@synchronized (_open) { _token = t; }
	}
	_on = on;
	_broken = NO;
	_problem = nil;
	if (self.token)
		[self save];
	if (on) {
		[self start];
	} else {
		[self stop];
		_identity = nil;
	}
}

- (BOOL)rename:(NSString *)user
{
	if (!goodUser(user))
		return NO;
	@synchronized (_open) { _user = [user copy]; }
	if (self.token)
		[self save];
	return YES;
}

- (void)renew
{
	NSString *t = fresh();
	if (!t)
		return;
	@synchronized (_open) { _token = t; }
	[self save];
	[self hangUp];
}

- (void)start
{
	if (!_on || _listening || _making || _broken)
		return;
	if (_identity)
		return [self listen];
	_making = YES;                  /* not on the main thread: it takes an old device a while */
	NSData *key = [[NSData alloc] initWithBase64EncodedString:_key ?: @"" options:0], *cert = [[NSData alloc] initWithBase64EncodedString:_cert ?: @"" options:0];
	dispatch_async(_queue, ^{
		Identity *i = [[Identity alloc] initWithKey:key cert:cert] ?: [Identity fresh];
		dispatch_async(dispatch_get_main_queue(), ^{ [self ready:i]; });
	});
}

- (void)ready:(Identity *)i
{
	_making = NO;
	if (i) {
		NSString *key = [i.key base64EncodedStringWithOptions:0];
		if (![key isEqual:_key]) {      /* kept also if it was switched off meanwhile */
			_key = key;
			_cert = [i.cert base64EncodedStringWithOptions:0];
			[self save];
		}
		if (_on) {
			_identity = i;
			[self listen];
		}
	} else {
		_broken = YES;                  /* until it is switched on again; never without encryption */
		_problem = @"This device cannot make a key for HTTPS";
		[_store log:@"remote control: no key for HTTPS"];
	}
	[[NSNotificationCenter defaultCenter] postNotificationName:StoreChanged object:_store];
}

- (void)listen
{
	struct sockaddr_in a = {.sin_len = sizeof a, .sin_family = AF_INET, .sin_port = htons(_port), .sin_addr.s_addr = htonl(INADDR_ANY)};
#ifdef SCREENS
	a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);     /* a simulator is on the Mac's network */
#endif
	/* no IPv6: there a home network is often open to the internet */
	int s = socket(AF_INET, SOCK_STREAM, 0), yes = 1;
	if (s >= 0)
		setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof yes);
	if (s < 0 || bind(s, (struct sockaddr *)&a, sizeof a) || listen(s, ALL)) {
		if (!_problem)
			[_store log:[NSString stringWithFormat:@"remote control: port %d is in use", _port]];
		_problem = [NSString stringWithFormat:@"Port %d is in use by another app", _port];
		if (s >= 0)
			close(s);
		return;
	}
	_problem = nil;
	fcntl(s, F_SETFL, O_NONBLOCK);
	fcntl(s, F_SETFD, FD_CLOEXEC);
	int now = _listening = ++_times;
	dispatch_semaphore_t closed = _closed = dispatch_semaphore_create(0);
	_accept = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, s, 0, _queue);
	Identity *i = _identity;
	dispatch_source_set_event_handler(_accept, ^{ [self accept:s for:now with:i]; });
	dispatch_source_set_cancel_handler(_accept, ^{ close(s); dispatch_semaphore_signal(closed); });
	dispatch_resume(_accept);
}

- (void)stop
{
	if (_listening) {
		_listening = 0;
		dispatch_source_cancel(_accept);
		_accept = nil;
		/* the port is closed when this returns; accepting never waits */
		dispatch_semaphore_wait(_closed, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC));
	}
	[self hangUp];
}

- (void)hangUp { @synchronized (_open) { [_open makeObjectsPerformSelector:@selector(hangUp)]; } }

+ (NSString *)address
{
	struct ifaddrs *all, *i;
	NSString *any = nil, *home = nil;
	if (getifaddrs(&all))
		return nil;
	for (i = all; i; i = i->ifa_next) {
		char b[INET_ADDRSTRLEN];
		if (!i->ifa_addr || i->ifa_addr->sa_family != AF_INET || !(i->ifa_flags & IFF_UP) || i->ifa_flags & IFF_LOOPBACK ||
		    !inet_ntop(AF_INET, &((struct sockaddr_in *)i->ifa_addr)->sin_addr, b, sizeof b))
			continue;
		any = @(b);
		if (!home && !strncmp(i->ifa_name, "en", 2))    /* rather than a mobile network or a VPN */
			home = any;
	}
	freeifaddrs(all);
	return home ?: any;
}

#pragma mark connections

- (void)accept:(int)s for:(int)now with:(Identity *)i
{
	struct sockaddr_in a;
	socklen_t n = sizeof a;
	int fd = accept(s, (struct sockaddr *)&a, &n), yes = 1;
	if (fd < 0) {
		if (errno == EAGAIN || errno == EINTR || errno == ECONNABORTED)
			return;
		if (errno == EMFILE || errno == ENFILE) {
			usleep(200000);
			return;
		}
		dispatch_async(dispatch_get_main_queue(), ^{    /* the system took the port away: again at the next tick */
			if (self->_listening == now)
				[self stop];
		});
		usleep(200000);
		return;
	}
	fcntl(fd, F_SETFL, O_NONBLOCK);
	fcntl(fd, F_SETFD, FD_CLOEXEC);
	setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof yes);
	char b[INET_ADDRSTRLEN] = "";
	inet_ntop(AF_INET, &a.sin_addr, b, sizeof b);
	Connection *c = [Connection new];
	c->fd = fd;
	c->peer = @(b);
	c->until = uptime() + READ_TIME;
	@synchronized (_open) {
		NSMutableArray *list = [NSMutableArray new];
		for (Connection *o in _open)
			[list addObject:@[o->peer, @(o->stage)]];
		NSInteger old = makesRoom(list, c->peer);
		if (old == -2) {
			close(fd);
			return;
		}
		if (old >= 0) {
			[_open[old] hangUp];
			[_open removeObjectAtIndex:old];
		}
		[_open addObject:c];
	}
	dispatch_async(_talk, ^{ @autoreleasepool { [self talk:c for:now with:i]; } });
}

- (void)talk:(Connection *)c for:(int)now with:(Identity *)i
{
	Answer *a = nil;
	@try {
		a = [c encrypt:i] ? [self answer:c for:now] : nil;
	} @catch (NSException *e) {     /* never a reason for the frame to stop */
		[_store log:[@"remote control: " stringByAppendingString:e.name]];
		a = no(500, @"that did not work");
	}
	c->until = uptime() + TIME;
	if (a && [c write:a.head] && [c write:a->body]) {
		/* closing with something unread would throw the answer away */
		char b[4096];
		c->until = uptime() + 1;
		SSLClose(c->tls);
		shutdown(c->fd, SHUT_WR);
		for (int n = 0; n < BODY / 4096 && [c receive:b max:sizeof b] > 0; n++);
	}
	@synchronized (_open) {         /* nobody hangs up a number that is another's by now */
		[_open removeObject:c];
		close(c->fd);
		c->fd = -1;
	}
	if (a && a->restart)
		dispatch_async(dispatch_get_main_queue(), ^{ [self->_frame restart]; });
}

#pragma mark requests

/* the lines up to the empty one, and in rest what came after it; nil: *a has the answer, if any */
static NSArray *head(Connection *c, NSMutableData *rest, Answer **a)
{
	NSMutableData *all = [NSMutableData new];
	char b[2048];
	for (;;) {
		size_t n = [c read:b max:sizeof b];
		if (!n)
			return nil;
		[all appendBytes:b length:n];
		const char *p = all.bytes;
		NSMutableArray *lines = [NSMutableArray new];
		NSUInteger from = 0, max = MIN(all.length, (NSUInteger)HEAD);
		for (NSUInteger i = 0; i < max; i++) {
			if (p[i] != '\n')
				continue;
			NSUInteger to = i > from && p[i - 1] == '\r' ? i - 1 : i;
			if (to == from) {
				[rest appendBytes:p + i + 1 length:all.length - i - 1];
				return lines;
			}
			[lines addObject:[[NSString alloc] initWithBytes:p + from length:to - from encoding:NSISOLatin1StringEncoding]];
			from = i + 1;
		}
		if (all.length >= HEAD) {
			*a = no(431, @"the request's headers are too long");
			return nil;
		}
	}
}

static NSString *trim(NSString *s) { return [s stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t"]]; }

- (Answer *)answer:(Connection *)c for:(int)now
{
	Answer *early = nil;
	NSMutableData *body = [NSMutableData new];
	NSArray *lines = head(c, body, &early);
	if (!lines)
		return early;
	NSMutableDictionary *h = [NSMutableDictionary new];
	NSArray *first = [lines.firstObject componentsSeparatedByString:@" "];
	if (first.count != 3 || !like(first[0], @"[A-Z]{1,20}") || !like(first[1], @"/[\\x21-\\x7e]*") || !like(first[2], @"HTTP/1\\.[01]"))
		return no(400, @"that is no HTTP request");
	for (NSString *l in [lines subarrayWithRange:NSMakeRange(1, lines.count - 1)]) {
		NSRange colon = [l rangeOfString:@":"];
		NSString *k = colon.length ? [l substringToIndex:colon.location].lowercaseString : nil;
		if (!k || h[k] || !like(l, @"[!-~]+:[\\t -~\\x80-\\xff]*"))
			return no(400, @"that is no HTTP request");
		h[k] = trim([l substringFromIndex:NSMaxRange(colon)]);
	}
	/* another web page, in the browser of somebody at home */
	if (h[@"origin"] && ![[h[@"origin"] lowercaseString] isEqual:[@"https://" stringByAppendingString:[h[@"host"] lowercaseString] ?: @""]])
		return no(403, @"not from another web page");
	if ([first[0] isEqual:@"GET"] && [first[1] isEqual:@"/"])
		return page() ?: no(404, @"there is no such path");
	NSString *given = h[@"authorization"], *ask = @"WWW-Authenticate: Bearer\r\n";
	if (!given)
		return with(no(401, @"needs the header Authorization: Bearer TOKEN"), ask);
	BOOL good = NO;
	if ([given.lowercaseString hasPrefix:@"bearer "]) {
		good = same(trim([given substringFromIndex:7]), self.token);
	} else if ([given.lowercaseString hasPrefix:@"basic "]) {       /* the web page's login; asking for it would open the browser's own */
		NSString *both = [NSString stringWithFormat:@"%@:%@", self.user, self.token];
		good = same(trim([given substringFromIndex:6]), [[both dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0]);
	}
	if (!good) {
		@synchronized (_open) { c->stage = WRONG; }
		usleep(WRONG_TIME * 1000000);
		return with(no(401, @"wrong token or user name"), ask);
	}
	@synchronized (_open) { c->stage = GOOD; }

	BOOL post = [first[0] isEqual:@"POST"];
	NSString *path = first[1];
	if ([path rangeOfString:@"?"].length)
		return no(400, @"nothing can be given in the address");
	NSString *may = like(path, @"/api/(settings|mqtt)") ? @"GET, POST" : like(path, @"/api/(state|log)") ? @"GET"
		: like(path, @"/api/(next|previous|pause|resume|show|check|restart|purge|home)") ? @"POST" : nil;
	if (!may)
		return no(404, @"there is no such path");
	if (![[may componentsSeparatedByString:@", "] containsObject:first[0]])
		return with(no(405, [@"use " stringByAppendingString:[may stringByReplacingOccurrencesOfString:@", " withString:@" or "]]),
			    [NSString stringWithFormat:@"Allow: %@\r\n", may]);

	NSString *length = h[@"content-length"];
	if (h[@"transfer-encoding"] || (length && !like(length, @"[0-9]{1,18}")))
		return no(400, @"needs a Content-Length");
	long long size = length.longLongValue;
	if (size > BODY)
		return no(413, [NSString stringWithFormat:@"more than %d bytes", BODY]);
	if (size > (long long)body.length && [[h[@"expect"] lowercaseString] isEqual:@"100-continue"])
		[c write:[@"HTTP/1.1 100 Continue\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding]];
	while ((long long)body.length < size) {
		char b[4096];
		size_t n = [c read:b max:sizeof b];
		if (!n)
			return nil;
		[body appendBytes:b length:n];
	}
	body.length = (NSUInteger)size;
	return [self route:[path substringFromIndex:5] post:post body:body for:now];
}

/* on the main thread, unless it is busy for long, or the remote control was switched off meanwhile */
- (Answer *)onMain:(int)now do:(Answer *(^)(void))f
{
	dispatch_semaphore_t sem = dispatch_semaphore_create(0);
	NSObject *lock = [NSObject new];
	__block BOOL started = NO, late = NO;
	__block Answer *a = nil;
	dispatch_async(dispatch_get_main_queue(), ^{
		@synchronized (lock) {
			if (late)
				return;
			started = YES;
		}
		Answer *r = nil;
		@try {
			r = self->_listening == now ? f() : no(503, @"switched off");
		} @catch (NSException *e) {
			[self->_store log:[@"remote control: " stringByAppendingString:e.name]];
			r = no(500, @"that did not work");
		}
		@synchronized (lock) { a = r; }
		dispatch_semaphore_signal(sem);
	});
	dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, MAIN_TIME * NSEC_PER_SEC));
	@synchronized (lock) {
		late = !started;
		return a ?: no(503, @"the frame is busy");
	}
}

/* NSJSONSerialization runs out of stack on thousands of brackets */
static BOOL deep(NSData *json)
{
	const char *b = json.bytes;
	BOOL text = NO;
	int depth = 0;
	for (NSUInteger i = 0; i < json.length; i++) {
		if (text && b[i] == '\\')
			i++;
		else if (b[i] == '"')
			text = !text;
		else if (!text && (b[i] == '[' || b[i] == '{') && ++depth > 50)
			return YES;
		else if (!text && (b[i] == ']' || b[i] == '}'))
			depth--;
	}
	return NO;
}

static NSDictionary *object(NSData *body)
{
	/* NSJSONSerialization would take other encodings too */
	NSString *s = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
	id o = s.length && !deep(body) ? [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL] : nil;
	return [o isKindOfClass:[NSDictionary class]] ? o : nil;
}

/* the most recent part of app.log */
- (Answer *)log
{
	NSMutableData *all = [NSMutableData new];
	for (NSString *n in @[@"app.log.old", @"app.log"])
		[all appendData:[NSData dataWithContentsOfFile:[_store.folder stringByAppendingPathComponent:n]] ?: [NSData data]];
	const char *b = all.bytes;
	NSUInteger from = all.length > LOG ? all.length - LOG : 0;
	while (from && from < all.length && b[from - 1] != '\n')
		from++;
	Answer *a = [Answer new];
	a->code = 200;
	a->type = @"text/plain";
	a->body = [all subdataWithRange:NSMakeRange(from, all.length - from)];
	return a;
}

- (NSDictionary *)state
{
	NSMutableDictionary *d = [[_frame remoteState] mutableCopy];
	NSMutableArray *all = [NSMutableArray new];
	NSString *now = _store.showing;
	for (NSString *c in _store.choices)
		[all addObject:@{@"id": c, @"name": [_store nameOf:c]}];
	d[@"showing"] = @{@"id": now, @"name": [_store nameOf:now], @"default": [now isEqual:[_store usable:_store.showDefault]] ? @YES : @NO};
	d[@"albums"] = all;
	d[@"checking"] = _store.syncing ? @YES : @NO;
	d[@"storage"] = _store.storageState;
	d[@"sources"] = _store.sourceStates;
	return d;
}

NSString *showAlbum(Store *store, id<RemoteFrame> frame, NSString *album)
{
	store.showNow = [album isEqual:[store usable:store.showDefault]] ? nil : album;
	return [frame press:@"album"];
}

- (Answer *)route:(NSString *)what post:(BOOL)post body:(NSData *)body for:(int)now
{
	Store *store = _store;
	id<RemoteFrame> frame = _frame;
	if ([what isEqual:@"log"])
		return [self log];
	if ([what isEqual:@"state"])
		return [self onMain:now do:^{ return json(200, self.state); }];
	if ([what isEqual:@"settings"]) {
		NSDictionary *some = post ? object(body) : @{};
		if (!some)
			return no(400, @"needs a JSON object: {...}");
		return [self onMain:now do:^{
			NSString *wrong = some.count ? [store change:some] : nil;
			if (wrong)
				return no(400, wrong);
			if (some.count) {
				[store log:@"remote control: settings changed"];
				[frame press:@"settings"];
			}
			return json(200, store.settings);
		}];
	}
	if ([what isEqual:@"show"]) {
		NSDictionary *d = object(body);
		id album = d[@"album"];
		if (!d)
			return no(400, @"needs a JSON object: {...}");
		if (d.count != 1 || !([album isKindOfClass:[NSString class]] || [album isEqual:[NSNull null]]))
			return no(400, @"needs {\"album\": \"its id or name\"}, or null for the default");
		return [self onMain:now do:^{
			NSString *to = nil;
			for (NSString *c in store.choices)      /* an id counts before a name */
				if ([c isEqual:album] || (!to && [[store nameOf:c] isEqual:album]))
					to = c;
			if (!to && ![album isEqual:[NSNull null]])
				return no(400, @"there is no such album or mix, or it is off");
			return done(showAlbum(store, frame, to));
		}];
	}
	if ([what isEqual:@"mqtt"]) {
		NSDictionary *some = post ? object(body) : @{};
		Mqtt *mqtt = self.mqtt;
		if (!some)
			return no(400, @"needs a JSON object: {...}");
		return [self onMain:now do:^{
			NSString *wrong = some.count ? [mqtt change:some byNetwork:YES] : nil;
			if (some.count && !wrong)
				[store log:@"remote control: mqtt changed"];
			return wrong ? no(400, wrong) : json(200, mqtt.settings ?: @{});
		}];
	}
	if ([what isEqual:@"purge"]) {
		NSDictionary *d = object(body);
		if (!d || d.count != 1 || ![d[@"source"] isKindOfClass:[NSString class]])
			return no(400, @"needs {\"source\": \"its id\"}");
		return [self onMain:now do:^{
			for (Source *s in store.sources)
				if ([s.sid isEqual:d[@"source"]]) {
					[store purge:s];
					[store log:@"remote control: photos removed"];
					return done([frame press:@"settings"]);
				}
			return no(400, @"there is no such source");
		}];
	}
	if ([what isEqual:@"home"]) {
		NSDictionary *d = object(body);
		id on = d[@"on"];
		if (!d || d.count != 1 || (on != (id)kCFBooleanTrue && on != (id)kCFBooleanFalse))
			return no(400, @"needs {\"on\": true} or false");
		return [self onMain:now do:^{ return done([frame beHome:[on boolValue]]); }];
	}
	if ([what isEqual:@"restart"])
		return [self onMain:now do:^{
			Answer *a = done([frame cannotRestart]);
			if ((a->restart = a->code == 200))
				[store log:@"remote control: restart"];
			return a;
		}];
	return [self onMain:now do:^{ return done([frame press:what]); }];
}
@end

#pragma mark the last end

NSDictionary *lastEnd(double beat, BOOL inFront, BOOL byRemote, double boot, double started, NSString *keeperLog, NSString *reports)
{
	NSString *why = @"unknown";
	if (beat <= 0)
		return nil;
	if (byRemote) {
		why = @"remote";
	} else if (boot > beat) {
		why = @"reboot";
	} else {
		/* the background job writes when it ends an app that hangs */
		for (NSString *l in [[NSString stringWithContentsOfFile:keeperLog encoding:NSUTF8StringEncoding error:NULL] componentsSeparatedByString:@"\n"]) {
			struct tm tm = {.tm_isdst = -1};
			if ([l rangeOfString:@": no beat for "].length && strptime(l.UTF8String, "%Y-%m-%d %H:%M:%S", &tm)) {
				double t = mktime(&tm);
				if (t >= beat - 1 && t <= started + 1)
					why = @"hang";
			}
		}
		/* iOS files a report of a crash, and when it ran out of memory; it can come a little later */
		NSFileManager *fm = [NSFileManager defaultManager];
		for (NSString *f in [why isEqual:@"unknown"] ? [fm contentsOfDirectoryAtPath:reports error:NULL] : nil) {
			BOOL crash = [f hasPrefix:@"ImmichFrame_"] || [f hasPrefix:@"ImmichFrame-"];
			if (!crash && ![f hasPrefix:@"JetsamEvent"])
				continue;
			double t = [fm attributesOfItemAtPath:[reports stringByAppendingPathComponent:f] error:NULL].fileModificationDate.timeIntervalSince1970;
			if (t >= beat - 6 && t <= started + 60 && ![why isEqual:@"crash"])
				why = crash ? @"crash" : @"memory";
		}
	}
	return @{@"why": why, @"at": iso(beat), @"detail": inFront ? [NSNull null] : @"it was in the background"};
}
