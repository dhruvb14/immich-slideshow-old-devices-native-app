/* The app's own remote control around a made-up slideshow, for test/remote.py: it steers
   this through lines on stdin, and gets one line back for each. */
#import "Cert.h"
#import "Mqtt.h"
#import <Security/Security.h>
#include <dlfcn.h>
#include <sys/mman.h>
@interface Frame : NSObject <RemoteFrame>
@end
static Store *store;
static Remote *remote;
static Mqtt *mqtt;
static Frame *frame;
static int port, photo = 1;
static BOOL paused, stuck;
static void say(NSString *s) { printf("%s\n", s.UTF8String); fflush(stdout); }
@implementation Frame
- (NSDictionary *)remoteState {
	return @{@"version": @"1.2.3", @"system": @"Test 1", @"started": iso(1e9), @"uptime": @5, @"ended": [NSNull null], @"home": [NSNull null], @"onScreen": @YES,
		 @"paused": paused ? @YES : @NO, @"night": @NO, @"photo": @{@"id": [NSString stringWithFormat:@"photo-%03d", photo], @"source": @"x"}};
}
- (NSString *)press:(NSString *)b {
	if ([b isEqual:@"next"]) photo++;
	if ([b isEqual:@"previous"] && photo == 1) return @"there is no photo before this one";
	if ([b isEqual:@"previous"]) photo--;
	if ([b isEqual:@"pause"]) paused = YES;
	if ([b isEqual:@"resume"]) paused = NO;
	if ([b isEqual:@"album"] || [b isEqual:@"settings"]) [mqtt changed:YES];
	if ([b isEqual:@"check"]) [store syncForSize:CGSizeMake(1024, 768) done:nil];
	return nil;
}
- (NSString *)cannotRestart { return stuck ? @"it would not come back" : nil; }
- (NSString *)beHome:(BOOL)on { return @"no home screen to choose"; }
- (void)restart { say(@"restart"); }
@end
/* The system as it is, and also trusting the authority in $TRUSTED: only here, in the test. */
OSStatus SecTrustEvaluate(SecTrustRef t, SecTrustResultType *r) {
	NSData *d = getenv("TRUSTED") ? [NSData dataWithContentsOfFile:@(getenv("TRUSTED"))] : nil;
	SecCertificateRef c = d ? SecCertificateCreateWithData(NULL, (__bridge CFDataRef)d) : NULL;
	if (c) { SecTrustSetAnchorCertificates(t, (__bridge CFArrayRef)@[(__bridge id)c]); SecTrustSetAnchorCertificatesOnly(t, false); CFRelease(c); }
	return ((OSStatus (*)(SecTrustRef, SecTrustResultType *))dlsym(RTLD_NEXT, "SecTrustEvaluate"))(t, r);
}
/* each with the end of its memory right behind it: reading past it ends the test */
static NSArray *certs(NSString *file) {
	NSMutableArray *a = [NSMutableArray new];
	for (NSString *s in [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:file] options:0 error:NULL]) {
		NSData *d = [[NSData alloc] initWithBase64EncodedString:s options:0];
		size_t page = getpagesize(), n = (d.length + page - 1) / page * page;
		uint8_t *m = mmap(NULL, n + page, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
		mprotect(m + n, page, PROT_NONE);
		memcpy(m + n - d.length, d.bytes, d.length);
		NSMutableDictionary *i = [certificateInfo([NSData dataWithBytesNoCopy:m + n - d.length length:d.length freeWhenDone:NO], @"hall.example") mutableCopy];
		i[@"flaw"] = certificateFlaw(i, 1.8e9) ?: [NSNull null];
		[a addObject:i];
		munmap(m, n + page);
	}
	return a;
}
static void run(NSString *l) {
	if ([l hasPrefix:@"certs "])
		return say([[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:certs([l substringFromIndex:6]) options:0 error:NULL] encoding:4]);
	if ([l isEqual:@"on"]) remote.on = YES;
	if ([l isEqual:@"off"]) remote.on = NO;
	if ([l isEqual:@"renew"]) [remote renew];
	if ([l isEqual:@"stuck"]) stuck = YES;
	if ([l isEqual:@"away"]) [mqtt stop];
	if ([l isEqual:@"start"]) [mqtt start];
	if ([l isEqual:@"changed"]) [mqtt changed:NO];
	if ([l hasPrefix:@"mqtt "])
		return say([mqtt change:[NSJSONSerialization JSONObjectWithData:[[l substringFromIndex:5] dataUsingEncoding:4] options:0 error:NULL] byNetwork:NO] ?: @"ok");
	if ([l isEqual:@"mqtt"])
		return say([[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:mqtt.settings options:0 error:NULL] encoding:4]);
	if ([l hasPrefix:@"user "]) return say([remote rename:[l substringFromIndex:5]] ? @"ok" : @"no");
	if ([l isEqual:@"token"]) return say(remote.token ?: @"none");
	if ([l isEqual:@"pin"]) return say(remote.pin ?: @"none");
	say(@"ok");
	if ([l hasPrefix:@"hang "]) sleep([l substringFromIndex:5].intValue);
}
int main(int c, char **v) { @autoreleasepool {
	port = atoi(v[1]);
	store = [[Store alloc] initWithFolder:@(v[2])];
	frame = [Frame new];
	remote = [[Remote alloc] initWithStore:store frame:frame port:port];
	remote.mqtt = mqtt = [[Mqtt alloc] initWithStore:store frame:frame second:c > 3 ? atof(v[3]) : 1];
	[mqtt start];
	[[NSNotificationCenter defaultCenter] addObserverForName:StoreChanged object:store queue:nil usingBlock:^(id n) { [mqtt changed:NO]; }];
	dispatch_async(dispatch_get_global_queue(0, 0), ^{
		char b[4096];
		while (fgets(b, sizeof b, stdin)) {
			NSString *l = [@(b) stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]];
			dispatch_async(dispatch_get_main_queue(), ^{ run(l); });
		}
		exit(0);
	});
	[[NSRunLoop currentRunLoop] run];
	for (;;) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate distantFuture]];
} }
