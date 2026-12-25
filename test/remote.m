/* The app's own remote control around a made-up slideshow, for test/remote.py: it steers
   this through lines on stdin, and gets one line back for each. */
#import "Mqtt.h"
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
	return @{@"version": @"1.2.3", @"system": @"Test 1", @"started": iso(1e9), @"uptime": @5, @"ended": [NSNull null], @"onScreen": @YES,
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
- (void)restart { say(@"restart"); }
@end
static void run(NSString *l) {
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
