#import "Mqtt.h"
#import "Cert.h"
#import "Tls.h"
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <netdb.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>
#pragma clang diagnostic ignored "-Wdeprecated-declarations"    /* SecureTransport: iOS 9 has nothing newer */

/* seconds */
#define ANSWER     15           /* for connecting, with encryption and the broker's welcome */
#define PING       60
#define PONG       20
#define KEEP       90           /* the broker says "offline" after 1.5 times this in silence */
#define SOON       60           /* between two messages about what nobody waits for */
#define FIRST_WAIT 5
#define LAST_WAIT  300
#define PACKET     8192         /* bytes; what is meant for the frame is far shorter */
#define PACKETS    500          /* in 10 seconds */
#define BIRTH      "homeassistant/status"

enum { STAY, BYE, REMOVE };     /* REMOVE: and takes the frame out of Home Assistant */

static double uptime(void) { return [NSProcessInfo processInfo].systemUptime; }
static NSData *utf8(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }

#pragma mark one time that it is on

/* On a thread of its own, which sleeps until there is something to do. */
@interface Session : NSObject { @public
	NSDictionary *c;
	NSString *base, *config;        /* topics */
	double second;
	int wake[2];
	/* these three guarded by itself */
	int end;
	NSData *news, *state;           /* for Home Assistant: what there is, and how it is */
	void (^say)(NSString *why);     /* nil: connected */
	void (^command)(NSString *what, NSString *payload);
	void (^shown)(NSDictionary *certificate, BOOL trusted);
}
@end
@implementation Session {
	int _fd;
	SSLContextRef _tls;
	double _until;
	BOOL _waits, _accepted, _failed;
	NSMutableData *_in;
	double _resend, _pong, _window;
	int _packets;
}

- (instancetype)init
{
	if ((self = [super init])) {
		_fd = wake[0] = wake[1] = -1;
		if (pipe(wake))
			return nil;
		for (int i = 0; i < 2; i++) {
			fcntl(wake[i], F_SETFL, O_NONBLOCK);
			fcntl(wake[i], F_SETFD, FD_CLOEXEC);
		}
	}
	return self;
}
- (void)dealloc { close(wake[0]); close(wake[1]); }
- (void)nudge { write(wake[1], "", 1); }
- (int)ending { @synchronized (self) { return end; } }

- (void)run
{
	double wait = FIRST_WAIT * second;
	while (self.ending != BYE) {
		BOOL last = self.ending == REMOVE;
		double from = uptime();
		NSString *why = [self talk];
		[self hangUp];
		if (!why)
			return;                 /* as asked */
		if (self.ending != BYE)
			say(last ? @"The broker was not there to remove the frame" : why);
		if (last)
			return;
		if (_accepted && uptime() - from > 60 * second)
			wait = FIRST_WAIT * second;
		[self rest:wait * (1 + arc4random_uniform(200) / 1000.0)];      /* not all frames at once */
		wait = MIN(LAST_WAIT * second, wait * 2);
	}
}

- (void)drain { char b[64]; while (read(wake[0], b, sizeof b) > 0); }

- (void)rest:(double)s
{
	double until = uptime() + s;
	while (!self.ending && uptime() < until) {
		struct pollfd p = {wake[0], POLLIN, 0};
		poll(&p, 1, (int)((until - uptime()) * 1000) + 1);
		[self drain];
	}
}

- (void)hangUp
{
	if (_tls) CFRelease(_tls);
	_tls = NULL;
	if (_fd >= 0) close(_fd);
	_fd = -1;
}

#pragma mark bytes

- (BOOL)wait:(short)what
{
	struct pollfd p = {_fd, what, 0};
	for (;;) {
		double left = _until - uptime();
		if (left <= 0)
			return NO;
		int n = poll(&p, 1, (int)(left * 1000) + 1);
		if (n > 0)
			return YES;
		if (n < 0 && errno != EINTR)
			return NO;
	}
}

static OSStatus readRaw(SSLConnectionRef ref, void *b, size_t *len)
{
	Session *s = (__bridge Session *)ref;
	size_t at = 0, all = *len;
	OSStatus e = noErr;
	while (at < all) {
		ssize_t n = recv(s->_fd, (char *)b + at, all - at, 0);
		if (n > 0) {
			at += n;
		} else if (n < 0 && errno == EINTR) {
			continue;
		} else if (n < 0 && errno == EAGAIN) {
			if (s->_waits && [s wait:POLLIN])
				continue;
			e = s->_waits ? errSSLClosedAbort : errSSLWouldBlock;
			break;
		} else {
			e = errSSLClosedAbort;
			break;
		}
	}
	if (e == errSSLClosedAbort)
		s->_failed = YES;
	*len = at;
	return e;
}
static OSStatus writeRaw(SSLConnectionRef ref, const void *b, size_t *len)
{
	Session *s = (__bridge Session *)ref;
	size_t at = 0, all = *len;
	while (at < all && [s wait:POLLOUT]) {
		ssize_t n = send(s->_fd, (const char *)b + at, all - at, 0);
		if (n > 0)
			at += n;
		else if (errno != EAGAIN && errno != EINTR)
			break;
	}
	*len = at;
	if (at == all)
		return noErr;
	s->_failed = YES;
	return errSSLClosedAbort;
}

- (BOOL)send:(NSData *)d
{
	size_t n = d.length;
	_until = uptime() + ANSWER * second;
	return !(_tls ? SSLWrite(_tls, d.bytes, n, &n) : writeRaw((__bridge SSLConnectionRef)self, d.bytes, &n));
}

/* what is there, at most what fits; -1 when the connection is gone */
- (ssize_t)receive:(void *)b max:(size_t)max
{
	size_t n = 0;
	if (_tls) {
		OSStatus e = SSLRead(_tls, b, max, &n);
		return n ? (ssize_t)n : !e || e == errSSLWouldBlock ? 0 : -1;
	}
	ssize_t r = recv(_fd, b, max, 0);
	return r > 0 ? r : r < 0 && (errno == EAGAIN || errno == EINTR) ? 0 : -1;
}

/* nil, or why not */
- (NSString *)connect
{
	struct addrinfo hint = {.ai_socktype = SOCK_STREAM}, *all = NULL;
	NSString *host = c[@"host"];
	if (getaddrinfo(host.UTF8String, [c[@"port"] stringValue].UTF8String, &hint, &all))
		return @"There is no such address";
	for (struct addrinfo *a = all; a && _fd < 0 && !self.ending; a = a->ai_next) {
		int s = socket(a->ai_family, SOCK_STREAM, 0), yes = 1, e = 0;
		socklen_t n = sizeof e;
		if (s < 0)
			continue;
		fcntl(s, F_SETFL, O_NONBLOCK);
		fcntl(s, F_SETFD, FD_CLOEXEC);
		setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof yes);
		_fd = s;
		_until = uptime() + ANSWER * second;
		if ((connect(s, a->ai_addr, a->ai_addrlen) && errno != EINPROGRESS) || ![self wait:POLLOUT] || getsockopt(s, SOL_SOCKET, SO_ERROR, &e, &n) || e) {
			close(s);
			_fd = -1;
		}
	}
	freeaddrinfo(all);
	if (_fd < 0)
		return @"No broker answers at that address";
	return [c[@"tls"] boolValue] ? [self encrypt:host] : nil;
}

/* The system checks the certificate, and that it is for this address.  What it refuses is
   good only when it is the very one that the user accepted.  nil, or why not: then the
   handshake is not finished, and nothing was sent. */
- (NSString *)judge:(NSString *)host
{
	NSString *why = @"The broker's certificate cannot be read";
	SecTrustRef trust = NULL;
	SecPolicyRef policy = SecPolicyCreateSSL(true, (__bridge CFStringRef)host);
	SecTrustResultType result = kSecTrustResultInvalid;
	if (!SSLCopyPeerTrust(_tls, &trust) && trust && policy && !SecTrustSetPolicies(trust, policy)) {
		OSStatus e = SecTrustEvaluate(trust, &result);
		BOOL good = !e && (result == kSecTrustResultProceed || result == kSecTrustResultUnspecified);
		SecCertificateRef leaf = SecTrustGetCertificateCount(trust) > 0 ? SecTrustGetCertificateAtIndex(trust, 0) : NULL;
		NSData *der = leaf ? CFBridgingRelease(SecCertificateCopyData(leaf)) : nil;
		if (der.length) {
			NSDictionary *info = certificateInfo(der, host);
			NSString *accepted = c[@"accepted"];
			shown(info, good);
			why = good || [accepted isEqual:info[@"fingerprint"]] ? nil
				: accepted.length ? @"The broker's certificate has changed, and the new one is not trusted by this device"
				: @"The broker's certificate is not trusted by this device";
		}
	}
	if (trust) CFRelease(trust);
	if (policy) CFRelease(policy);
	return why;
}

- (NSString *)encrypt:(NSString *)host
{
	_tls = SSLCreateContext(NULL, kSSLClientSide, kSSLStreamType);
	_waits = YES;
	_failed = NO;
	_until = uptime() + ANSWER * second;
	NSData *name = utf8(host);
	OSStatus e = !_tls ? errSecAllocate : SSLSetIOFuncs(_tls, readRaw, writeRaw) ?: SSLSetConnection(_tls, (__bridge SSLConnectionRef)self)
		?: SSLSetPeerDomainName(_tls, name.bytes, name.length) ?: SSLSetProtocolVersionMin(_tls, kTLSProtocol12)
		?: SSLSetSessionOption(_tls, kSSLSessionOptionBreakOnServerAuth, true) ?: SSLHandshake(_tls);
	NSString *why = @"The broker does not answer with TLS 1.2 or newer";
	if (e == errSSLServerAuthCompleted && !(why = [self judge:host])) {     /* it always stops there, to ask */
		_until = uptime() + ANSWER * second;
		why = SSLHandshake(_tls) ? @"Encryption with the broker failed" : nil;
	}
	_waits = NO;
	return why;
}

#pragma mark packets

static NSData *text(NSString *s)
{
	NSData *d = utf8(s);
	NSMutableData *m = [NSMutableData new];
	uint8_t n[2] = {d.length >> 8, d.length};
	[m appendBytes:n length:2];
	[m appendData:d];
	return m;
}

static NSData *packet(int first, NSArray<NSData *> *parts)
{
	NSMutableData *m = [NSMutableData new];
	NSUInteger n = 0;
	for (NSData *p in parts)
		n += p.length;
	uint8_t b = first;
	[m appendBytes:&b length:1];
	do {
		b = n % 128 | (n > 127 ? 128 : 0);
		[m appendBytes:&b length:1];
		n /= 128;
	} while (n);
	for (NSData *p in parts)
		[m appendData:p];
	return m;
}

/* the broker keeps it, for when Home Assistant starts; an empty one is forgotten */
- (BOOL)tell:(NSString *)topic data:(NSData *)d { return [self send:packet(0x31, @[text(topic), d])]; }
- (NSString *)topic:(NSString *)t { return [base stringByAppendingString:t]; }

- (BOOL)hello
{
	NSString *user = c[@"user"], *password = c[@"password"];
	uint8_t head[4] = {4, 2 /* nothing left over */ | 4 | 32 /* a last will, kept */, 0, KEEP};
	if (user.length) head[1] |= 128 | (password.length ? 64 : 0);
	NSMutableArray *p = [@[text(@"MQTT"), [NSData dataWithBytes:head length:4], text([@"photoframe-" stringByAppendingString:c[@"id"]]),
			       text([self topic:@"/status"]), text(@"offline")] mutableCopy];
	if (user.length) [p addObject:text(user)];
	if (user.length && password.length) [p addObject:text(password)];
	return [self send:packet(0x10, p)];
}

- (NSArray *)births
{
	NSString *own = [c[@"prefix"] stringByAppendingString:@"/status"];
	return [own isEqual:@BIRTH] ? @[own] : @[@BIRTH, own];
}

- (BOOL)subscribe
{
	uint8_t id[2] = {0, 1}, qos = 0;
	NSMutableArray *p = [@[[NSData dataWithBytes:id length:2]] mutableCopy];
	for (NSString *t in [@[[self topic:@"/set/+"]] arrayByAddingObjectsFromArray:self.births])
		[p addObjectsFromArray:@[text(t), [NSData dataWithBytes:&qos length:1]]];
	return [self send:packet(0x82, p)];
}

/* nil, or why this is the end */
- (NSString *)take:(int)first body:(const uint8_t *)b length:(NSUInteger)n
{
	NSString *no = @"What answers there is no MQTT broker";
	if (!_accepted) {
		if (b[1])
			return b[1] == 4 || b[1] == 5 ? @"The broker refuses the user name or the password" : @"The broker refuses the frame";
		_accepted = YES;
		return nil;
	}
	switch (first >> 4) {
	case 9:         /* subscribed, or not: then it only reports */
		return nil;
	case 13:
		_pong = 0;
		return nil;
	case 3: {
		NSUInteger t = n < 2 ? n : b[0] << 8 | b[1];
		if (n < 2 || t + 2 > n)
			return no;
		/* an old one that the broker kept is not repeated; none with a receipt was asked for */
		if (first & 7)
			return nil;
		NSString *topic = [[NSString alloc] initWithBytes:b + 2 length:t encoding:NSUTF8StringEncoding];
		NSString *payload = [[NSString alloc] initWithBytes:b + 2 + t length:n - 2 - t encoding:NSUTF8StringEncoding];
		NSString *set = [self topic:@"/set/"];
		if (!topic || !payload)
			return nil;
		if ([self.births containsObject:topic] && [payload isEqual:@"online"])  /* it started: a while later, as all devices answer */
			_resend = uptime() + (1 + arc4random_uniform(9000) / 1000.0) * second;
		if ([topic hasPrefix:set])
			command([topic substringFromIndex:set.length], payload);
		return nil;
	}
	}
	return no;
}

- (NSString *)read
{
	uint8_t b[2048];
	for (int i = 0; i < 16; i++) {
		ssize_t got = [self receive:b max:sizeof b];
		if (got < 0)
			return _accepted ? @"The connection was lost" : @"The broker hung up";
		if (!got)
			break;
		[_in appendBytes:b length:got];
		for (;;) {
			const uint8_t *p = _in.bytes;
			NSUInteger have = _in.length, n = 0, at = 1;
			BOOL more = YES;
			for (int shift = 0; more && at < have && at < 5; shift += 7) {
				n |= (NSUInteger)(p[at] & 127) << shift;
				more = p[at++] & 128;
			}
			if (more && at >= 5)
				return @"What answers there is no MQTT broker";
			if (more)
				break;
			if (!_accepted && (p[0] != 0x20 || n != 2))
				return @"What answers there is no MQTT broker";
			if (n > PACKET)
				return @"The broker sends too much";
			if (at + n > have)
				break;
			if (uptime() - _window > 10 * second) {
				_window = uptime();
				_packets = 0;
			}
			if (++_packets > PACKETS)
				return @"The broker sends too much";
			NSString *why = [self take:p[0] body:p + at length:n];
			if (why)
				return why;
			[_in replaceBytesInRange:NSMakeRange(0, at + n) withBytes:NULL length:0];
		}
	}
	return nil;
}

/* Returns why it ended, nil when it was asked to. */
- (NSString *)talk
{
	NSData *none = [NSData data], *sentNews = nil, *sentState = nil;
	NSString *why = nil, *lost = @"The connection was lost";
	double ping = 0;
	BOOL greeted = NO;
	_accepted = NO;
	_in = [NSMutableData new];
	_resend = _pong = _window = 0;
	if ((why = [self connect]))
		return why;
	if (![self hello])
		return @"The broker hung up";
	double welcome = uptime() + ANSWER * second;
	for (;;) {
		double now = uptime(), next = welcome;
		int asked;
		NSData *n, *s;
		@synchronized (self) {
			asked = end;
			n = news;
			s = state;
		}
		if (_accepted) {
			if (!greeted && ![self subscribe])
				return lost;
			if (asked) {
				if (asked == REMOVE)
					[self tell:config data:none];
				if (asked == REMOVE)
					[self tell:[self topic:@"/state"] data:none];
				[self tell:[self topic:@"/status"] data:asked == REMOVE ? none : utf8(@"offline")];
				[self send:packet(0xe0, @[])];
				/* until the broker has read it all */
				if (_tls) SSLClose(_tls);
				shutdown(_fd, SHUT_WR);
				_until = uptime() + 2 * second;
				char b[512];
				while ([self wait:POLLIN] && recv(_fd, b, sizeof b, 0) > 0);
				return nil;
			}
			if (_resend && now >= _resend) {
				_resend = 0;
				sentNews = sentState = nil;
			}
			if (![n isEqual:sentNews] && ![self tell:config data:sentNews = n])
				return lost;
			if (![s isEqual:sentState] && ![self tell:[self topic:@"/state"] data:sentState = s])
				return lost;
			if (!greeted) {
				if (![self tell:[self topic:@"/status"] data:utf8(@"online")])
					return lost;
				greeted = YES;
				ping = now + PING * second;
				say(nil);
			}
			if (_pong && now >= _pong)
				return @"The broker went silent";
			if (now >= ping) {
				if (![self send:packet(0xc0, @[])])
					return lost;
				ping = now + PING * second;
				_pong = now + PONG * second;
			}
			next = MIN(ping, _pong ?: ping);
			next = MIN(next, _resend ?: next);
		} else if (asked == BYE) {
			return nil;
		} else if (now >= welcome) {
			return @"The broker does not answer";
		}
		struct pollfd p[2] = {{_fd, POLLIN, 0}, {wake[0], POLLIN, 0}};
		poll(p, 2, MAX(0, (int)((next - now) * 1000) + 1));
		if (p[1].revents)
			[self drain];
		if (p[0].revents && (why = [self read]))
			return why;
	}
}
@end

#pragma mark the switch and its settings

@implementation Mqtt {
	Store *_store;
	__weak id<RemoteFrame> _frame;
	double _second;
	dispatch_queue_t _queue;        /* one session after the other */
	Session *_session;              /* nil: not now */
	NSMutableDictionary *_c;        /* as in the file */
	NSString *_status;
	NSDictionary *_shown;           /* the broker's certificate */
	BOOL _known;                    /* the system trusts it */
	double _told;
	BOOL _soon;
	int _pending;                   /* commands on their way to the main thread; guarded by _lock */
	NSObject *_lock;
}

- (instancetype)initWithStore:(Store *)store frame:(id<RemoteFrame>)frame second:(double)second
{
	if (!(self = [super init]))
		return nil;
	_store = store;
	_frame = frame;
	_second = second;
	_lock = [NSObject new];
	_queue = dispatch_queue_create("mqtt", DISPATCH_QUEUE_SERIAL);
	_c = [@{@"on": @NO, @"host": @"", @"port": @1883, @"user": @"", @"password": @"", @"tls": @NO, @"prefix": @"homeassistant", @"name": @"Photo Frame", @"accepted": @""} mutableCopy];
	NSData *d = [NSData dataWithContentsOfFile:self.file];
	NSDictionary *saved = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
	if ([saved isKindOfClass:[NSDictionary class]]) {
		NSMutableDictionary *s = [saved mutableCopy];
		NSString *id = s[@"id"];
		[s removeObjectForKey:@"id"];
		if (![self wrong:s] && [id isKindOfClass:[NSString class]] && [id rangeOfString:@"^[0-9a-f]{16}$" options:NSRegularExpressionSearch].length) {
			[_c addEntriesFromDictionary:s];
			_c[@"id"] = id;
		}
	}
	return self;
}

- (NSString *)file { return [_store.folder stringByAppendingPathComponent:@"mqtt.json"]; }
- (BOOL)on { return [_c[@"on"] boolValue]; }
- (NSString *)status { return self.on ? _status ?: @"Connecting\u2026" : nil; }
- (NSDictionary *)settings
{
	NSMutableDictionary *d = [_c mutableCopy];
	[d removeObjectForKey:@"password"];
	d[@"passwordSet"] = [_c[@"password"] length] ? @YES : @NO;
	d[@"id"] = _c[@"id"] ?: [NSNull null];
	d[@"status"] = self.status ?: [NSNull null];
	NSString *accepted = d[@"accepted"];
	if (!accepted.length)
		d[@"accepted"] = [NSNull null];
	NSMutableDictionary *shown = [_shown mutableCopy];
	shown[@"trusted"] = _known ? @"system" : [accepted isEqual:shown[@"fingerprint"]] ? @"accepted" : [NSNull null];
	d[@"certificate"] = shown ?: [NSNull null];
	return d;
}

/* nil when all of these are good */
- (NSString *)wrong:(NSDictionary *)some
{
	NSDictionary *say = @{
		@"host": @"has to be a name or an address, such as 192.0.2.20, without mqtt:// or a port",
		@"user": @"has to be a text of at most 200 characters", @"password": @"has to be a text of at most 200 characters",
		@"prefix": @"has to be 1 to 100 letters, digits, - and _",
		@"name": @"has to be a text of 1 to 100 characters",
		@"accepted": @"has to be the SHA-256 fingerprint of the broker's certificate, 64 digits and letters a to f, or null"};
	NSDictionary *good = @{@"host": @"^([A-Za-z0-9._:-]{1,253})?$", @"user": @"^[^\\x00-\\x1f\\x7f]{0,200}$", @"password": @"^[^\\x00-\\x1f\\x7f]{0,200}$",
			       @"prefix": @"^[A-Za-z0-9_-]{1,100}$", @"name": @"^(?=.*\\S)[^\\x00-\\x1f\\x7f]{1,100}$", @"accepted": @"^([0-9a-f]{64})?$"};
	for (NSString *k in [some.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
		id v = some[k];
		if ([k isEqual:@"on"] || [k isEqual:@"tls"]) {
			if (CFGetTypeID((__bridge CFTypeRef)v) != CFBooleanGetTypeID())
				return [k stringByAppendingString:@": has to be true or false"];
		} else if ([k isEqual:@"port"]) {
			double p = [v isKindOfClass:[NSNumber class]] && CFGetTypeID((__bridge CFTypeRef)v) != CFBooleanGetTypeID() ? [v doubleValue] : 0;
			if (!(p >= 1 && p <= 65535) || p != floor(p))
				return @"port: has to be a whole number from 1 to 65535";
		} else if (!good[k]) {
			return [k rangeOfString:@"^[A-Za-z0-9]{1,30}$" options:NSRegularExpressionSearch].length
				? [@"there is no setting " stringByAppendingString:k] : @"there is no setting with that name";
		} else if (![v isKindOfClass:[NSString class]] || [v rangeOfString:good[k] options:NSRegularExpressionSearch].location == NSNotFound) {
			return [NSString stringWithFormat:@"%@: %@", k, say[k]];
		}
	}
	return nil;
}

- (NSString *)change:(NSDictionary *)some byNetwork:(BOOL)net
{
	id accepted = some[@"accepted"];
	if (accepted) {                 /* also as openssl prints it */
		NSMutableDictionary *s = [some mutableCopy];
		s[@"accepted"] = accepted == [NSNull null] ? @"" : ![accepted isKindOfClass:[NSString class]] || ![accepted length] ? @"?"
			: [[accepted stringByReplacingOccurrencesOfString:@":" withString:@""] lowercaseString];
		some = s;
	}
	NSString *wrong = [self wrong:some];
	if (wrong)
		return wrong;
	NSMutableDictionary *c = [_c mutableCopy];
	[c addEntriesFromDictionary:some];
	if ([c[@"on"] boolValue] && ![c[@"host"] length])
		return @"host: is needed to switch it on";
	BOOL moved = ![c[@"host"] isEqual:_c[@"host"]] || ![c[@"port"] isEqual:_c[@"port"]];
	if (moved && !accepted)
		c[@"accepted"] = @"";
	BOOL other = [c[@"accepted"] length] && ![c[@"accepted"] isEqual:_c[@"accepted"]];
	if (net && !some[@"password"] && (moved || other || (![c[@"tls"] boolValue] && [_c[@"tls"] boolValue])))
		c[@"password"] = @"";
	if (![c[@"user"] length])
		c[@"password"] = @"";           /* MQTT has none without the other */
	if ([c[@"on"] boolValue] && !c[@"id"]) {
		uint8_t b[8];
		arc4random_buf(b, sizeof b);
		c[@"id"] = [NSString stringWithFormat:@"%02x%02x%02x%02x%02x%02x%02x%02x", b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]];
	}
	if ([c isEqual:_c])
		return nil;
	/* out of where Home Assistant would keep it for ever */
	[self end:![c[@"on"] boolValue] || moved || ![c[@"prefix"] isEqual:_c[@"prefix"]] ? REMOVE : BYE];
	if (other || ([_c[@"accepted"] length] && ![c[@"accepted"] length]))
		[_store log:other ? @"mqtt: a certificate was accepted" : @"mqtt: the accepted certificate is forgotten"];
	if (moved || ![c[@"tls"] boolValue]) {
		_shown = nil;
		_known = NO;
	}
	_c = c;
	if (!savePrivately([NSJSONSerialization dataWithJSONObject:_c options:0 error:NULL], self.file))
		[_store log:@"mqtt: the setting could not be saved"];
	[self start];
	return nil;
}

- (void)end:(int)how
{
	Session *s = _session;
	if (!s)
		return;
	@synchronized (s) { s->end = how; }
	[s nudge];
	_session = nil;
	_status = nil;
}

- (void)start
{
	if (!self.on || _session)
		return;
	Session *s = [Session new];
	if (!s)
		return;
	s->c = [_c copy];
	s->second = _second;
	s->base = [@"photoframe/" stringByAppendingString:_c[@"id"]];
	s->config = [NSString stringWithFormat:@"%@/device/photoframe_%@/config", _c[@"prefix"], _c[@"id"]];
	__weak Mqtt *me = self;
	__weak Session *its = s;
	s->say = ^(NSString *why) {
		dispatch_async(dispatch_get_main_queue(), ^{ [me heard:why from:its]; });
	};
	s->shown = ^(NSDictionary *certificate, BOOL trusted) {
		dispatch_async(dispatch_get_main_queue(), ^{ [me look:certificate trusted:trusted from:its]; });
	};
	s->command = ^(NSString *what, NSString *payload) { [me take:what payload:payload from:its]; };
	_session = s;
	_status = nil;
	[self tell];
	dispatch_async(_queue, ^{ [s run]; });
}

- (void)stop { [self end:BYE]; }

- (void)look:(NSDictionary *)certificate trusted:(BOOL)trusted from:(Session *)s
{
	if (!s || s != _session || (trusted == _known && [certificate isEqual:_shown]))
		return;
	_shown = certificate;
	_known = trusted;
	[[NSNotificationCenter defaultCenter] postNotificationName:StoreChanged object:_store];
}

- (void)heard:(NSString *)why from:(Session *)s
{
	NSString *new = why ?: @"Connected";
	if (s && s == _session ? [new isEqual:_status] : !why)
		return;
	[_store log:[@"mqtt: " stringByAppendingString:new]];
	if (!s || s != _session)
		return;
	_status = new;
	[[NSNotificationCenter defaultCenter] postNotificationName:StoreChanged object:_store];
}

#pragma mark what is told

/* As Home Assistant shows them, in the order of the store's choices.  A source without a
   name of its own has its server's; that one stays here. */
- (NSArray *)names:(NSArray<NSString *> *)choices
{
	NSMutableArray *a = [NSMutableArray new], *hosts = [NSMutableArray new];
	for (Source *s in _store.sources)
		if ([NSURL URLWithString:s.url].host.length)
			[hosts addObject:[NSURL URLWithString:s.url].host];
	for (NSString *c in choices) {
		NSString *n = [_store nameOf:c];
		if (n.length > 200)
			n = [n substringToIndex:[n rangeOfComposedCharacterSequenceAtIndex:200].location];
		for (NSString *h in hosts)
			if ([n rangeOfString:h options:NSCaseInsensitiveSearch].length)
				n = [NSString stringWithFormat:@"Album %lu", (unsigned long)a.count];
		NSString *one = n;
		for (int i = 2; [a containsObject:one]; i++)
			one = [NSString stringWithFormat:@"%@ (%d)", n, i];
		[a addObject:one];
	}
	return a;
}

static NSData *json(NSDictionary *d) { return [NSJSONSerialization dataWithJSONObject:d options:0 error:NULL]; }

- (NSData *)newsWith:(NSDictionary *)now
{
	NSString *own = [@"photoframe_" stringByAppendingString:_c[@"id"]], *base = [@"photoframe/" stringByAppendingString:_c[@"id"]], *version = now[@"version"];
	NSMutableDictionary *all = [NSMutableDictionary new];
	void (^add)(NSString *, NSString *, NSString *, NSDictionary *) = ^(NSString *key, NSString *kind, NSString *name, NSDictionary *more) {
		NSMutableDictionary *d = [@{@"p": kind, @"name": name, @"uniq_id": [NSString stringWithFormat:@"%@_%@", own, key]} mutableCopy];
		if ([kind isEqual:@"button"]) {
			d[@"cmd_t"] = [base stringByAppendingString:@"/set/press"];
			d[@"pl_prs"] = key;
		} else {
			d[@"stat_t"] = [base stringByAppendingString:@"/state"];
			d[@"val_tpl"] = [NSString stringWithFormat:@"{{ value_json.%@ }}", key];
			if (![kind isEqual:@"sensor"])
				d[@"cmd_t"] = [NSString stringWithFormat:@"%@/set/%@", base, key];
		}
		[d addEntriesFromDictionary:more];
		all[key] = d;
	};
	add(@"album", @"select", @"Album", @{@"ops": [self names:_store.choices], @"ic": @"mdi:image-album"});
	add(@"playing", @"switch", @"Playing", @{@"ic": @"mdi:play-pause"});
	add(@"next", @"button", @"Next photo", @{@"ic": @"mdi:skip-next"});
	add(@"previous", @"button", @"Previous photo", @{@"ic": @"mdi:skip-previous"});
	add(@"check", @"button", @"Check for new photos", @{@"ic": @"mdi:image-sync", @"ent_cat": @"config"});
	if ([_frame cannotRestart])
		all[@"restart"] = @{@"p": @"button"};           /* removes it */
	else
		add(@"restart", @"button", @"Restart the app", @{@"dev_cla": @"restart", @"ent_cat": @"config"});
	add(@"version", @"sensor", @"Version", @{@"ent_cat": @"diagnostic", @"ic": @"mdi:tag"});
	add(@"checked", @"sensor", @"Last check", @{@"ent_cat": @"diagnostic", @"dev_cla": @"timestamp"});
	add(@"photos", @"sensor", @"Photos", @{@"ent_cat": @"diagnostic", @"unit_of_meas": @"photos", @"stat_cla": @"measurement", @"ic": @"mdi:image-multiple"});
	add(@"storage", @"sensor", @"Storage used", @{@"ent_cat": @"diagnostic", @"dev_cla": @"data_size", @"unit_of_meas": @"MB", @"stat_cla": @"measurement"});
	return json(@{@"dev": @{@"ids": own, @"name": _c[@"name"], @"mdl": now[@"system"], @"sw": version},
		      @"o": @{@"name": @"Photo Frame", @"sw": version, @"url": @"https://github.com/dhruvb14/immich-slideshow-old-devices-native-app"},
		      @"avty_t": [base stringByAppendingString:@"/status"], @"cmps": all});
}

- (NSData *)stateWith:(NSDictionary *)now
{
	NSArray *choices = _store.choices;              /* once: a check can change them */
	NSUInteger at = [choices indexOfObject:_store.showing], photos = 0;
	id checked = [NSNull null], used = _store.storageState[@"used"];
	for (NSDictionary *s in _store.sourceStates)
		if ([s[@"enabled"] boolValue]) {
			photos += [s[@"photos"] unsignedIntegerValue];
			if (s[@"checked"] != [NSNull null] && (checked == [NSNull null] || [checked compare:s[@"checked"]] < 0))
				checked = s[@"checked"];
		}
	return json(@{@"album": at == NSNotFound ? [NSNull null] : [self names:choices][at], @"playing": [now[@"paused"] boolValue] ? @"OFF" : @"ON", @"version": now[@"version"],
		      @"checked": checked, @"photos": @(photos), @"storage": used == [NSNull null] ? used : @(floor([used doubleValue] / 1e6))});
}

- (void)tell
{
	Session *s = _session;
	id<RemoteFrame> frame = _frame;
	if (!s || !frame)
		return;
	NSDictionary *now = [frame remoteState];
	NSData *news = [self newsWith:now], *state = [self stateWith:now];
	@synchronized (s) {
		s->news = news;
		s->state = state;
	}
	[s nudge];
	_told = uptime();
}

- (void)changed:(BOOL)now
{
	double left = _told + SOON * _second - uptime();
	if (!_session)
		return;
	if (now || left <= 0)
		return [self tell];
	if (_soon)
		return;
	_soon = YES;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(left * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		self->_soon = NO;
		[self tell];
	});
}

#pragma mark commands

/* on the session's thread */
- (void)take:(NSString *)what payload:(NSString *)payload from:(Session *)s
{
	@synchronized (_lock) {
		if (_pending >= 8)              /* the main thread is busy, or somebody plays */
			return;
		_pending++;
	}
	dispatch_async(dispatch_get_main_queue(), ^{
		@synchronized (self->_lock) { self->_pending--; }
		if (s && s == self->_session)
			[self obey:what payload:payload];
	});
}

- (void)obey:(NSString *)what payload:(NSString *)p
{
	id<RemoteFrame> frame = _frame;
	NSArray *choices = _store.choices;
	NSUInteger at = [what isEqual:@"album"] ? [[self names:choices] indexOfObject:p] : NSNotFound;
	if (at != NSNotFound) {
		showAlbum(_store, frame, choices[at]);
	} else if ([what isEqual:@"playing"] && ([p isEqual:@"ON"] || [p isEqual:@"OFF"])) {
		[frame press:[p isEqual:@"ON"] ? @"resume" : @"pause"];
	} else if ([what isEqual:@"press"] && [@[@"next", @"previous", @"check"] containsObject:p]) {
		[frame press:p];
	} else if ([what isEqual:@"press"] && [p isEqual:@"restart"] && ![frame cannotRestart]) {
		[_store log:@"mqtt: restart"];
		[frame restart];
	} else {
		return [_store log:@"mqtt: a command that is not possible"];
	}
	[self changed:YES];
}
@end
