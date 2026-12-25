/* The app's own remote control around a made-up slideshow, for test/remote.py: it steers
   this through lines on stdin, and gets one line back for each. */
#import "Remote.h"
@interface Frame : NSObject <RemoteFrame>
@end
static Store *store;
static Remote *remote;
static Frame *frame;
static int port, photo = 1;
static BOOL paused, stuck;
static void say(NSString *s) { printf("%s\n", s.UTF8String); fflush(stdout); }
@implementation Frame
- (NSDictionary *)remoteState {
	return @{@"version": @"1.2.3", @"system": @"Test 1", @"started": iso(1e9), @"uptime": @5, @"ended": [NSNull null], @"onScreen": @YES,
		 @"paused": paused ? @YES : @NO, @"night": @NO, @"photo": @{@"id": [NSString stringWithFormat:@"photo-%03d", photo], @"source": @"x"}};
}
- (NSString *)press:(NSString *)b {
	if ([b isEqual:@"next"]) photo++;
	if ([b isEqual:@"previous"] && photo == 1) return @"there is no photo before this one";
	if ([b isEqual:@"previous"]) photo--;
	if ([b isEqual:@"pause"]) paused = YES;
	if ([b isEqual:@"resume"]) paused = NO;
	if ([b isEqual:@"check"]) [store syncForSize:CGSizeMake(1024, 768) done:nil];
	return nil;
}
- (NSString *)cannotRestart { return stuck ? @"it would not come back" : nil; }
- (void)restart { say(@"restart"); }
@end
static void run(NSString *l) {
	if ([l isEqual:@"on"]) remote.on = YES;
	if ([l isEqual:@"off"]) remote.on = NO;
	if ([l isEqual:@"renew"]) [remote renew];
	if ([l isEqual:@"stuck"]) stuck = YES;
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
	dispatch_async(dispatch_get_global_queue(0, 0), ^{
		char b[200];
		while (fgets(b, sizeof b, stdin)) {
			NSString *l = [@(b) stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]];
			dispatch_async(dispatch_get_main_queue(), ^{ run(l); });
		}
		exit(0);
	});
	[[NSRunLoop currentRunLoop] run];
	for (;;) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate distantFuture]];
} }
