#import "Store.h"
static int bad;
#define OK(c, ...) do { if (c) printf("ok   "); else { printf("FAIL "); bad++; } printf(__VA_ARGS__); puts(""); } while (0)
static NSString *port;
static CGSize L = {1024, 768};
static void set(NSString *q) {
	[NSData dataWithContentsOfURL:[NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%@/set?%@", port, q]]];
}
static BOOL check(Store *s) {
	__block int r = -1;
	[s syncForSize:L done:^(BOOL ok) { r = ok; }];
	while (r < 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
	return r;
}
static BOOL there(NSString *p) { return [[NSFileManager defaultManager] fileExistsAtPath:p]; }
static NSUInteger count(Store *s) { return [s photosForSize:L].count; }
static NSDate *at(int h, int m) {
	time_t t = time(NULL); struct tm tm; localtime_r(&t, &tm); tm.tm_hour = h; tm.tm_min = m; return [NSDate dateWithTimeIntervalSince1970:mktime(&tm)];
}
int main(int c, char **v) { @autoreleasepool {
	port = @(v[1]);
	NSString *dir = @(v[2]);
	Store *s = [[Store alloc] initWithFolder:dir];
	OK(s.sources.count == 0 && s.seconds == 10, "defaults without a config");
	OK(![Store cleanURL:@"  "] && ![Store cleanURL:@"ftp://x/"] && ![Store cleanURL:@"https://"], "bad addresses refused");
	OK([[Store cleanURL:@" photos.example.com "] isEqual:@"https://photos.example.com/"], "https:// added");
	Source *a = [s addSourceNamed:@"" url:[Store cleanURL:[NSString stringWithFormat:@"http://127.0.0.1:%@/frame/?album_id=a1", port]]];
	[s save];
	NSString *cache = [dir stringByAppendingFormat:@"/cache/%@", a.sid];
	OK([a.name isEqual:@"127.0.0.1"], "name falls back to the host");
	OK(check(s) && count(s) == 5, "manifest.php, with its query and folder: 5 photos");
	set(@"manifest=0&n=7");
	OK(check(s) && count(s) == 7, "older server, list taken from the page: 7 photos");
	set(@"down=1");
	OK(!check(s) && count(s) == 7, "server down: photos stay (%s)", [s statusOf:a].UTF8String);
	set(@"down=0&n=0");
	OK(!check(s) && count(s) == 7, "empty list is an error, photos stay");
	set(@"n=5");
	check(s); check(s);
	OK(count(s) == 7, "2 photos missing from 2 checks: kept");
	set(@"n=7"); check(s); set(@"n=5"); check(s); check(s);
	OK(count(s) == 7, "listed again in between: counting starts over");
	s = [[Store alloc] initWithFolder:dir];
	OK(s.sources.count == 1 && [s.sources[0].sid isEqual:a.sid], "settings survive a restart");
	check(s);
	OK(count(s) == 5, "missing from the 3rd check in a row, across a restart: removed");
	set(@"n=1");
	for (int i = 0; i < 23; i++) check(s);
	OK(count(s) == 5, "most photos gone for 23 checks: kept");
	check(s);
	OK(count(s) == 1, "24 checks: removed");
	set(@"n=6&bad=photo-003&trunc=photo-004");
	OK(!check(s) && count(s) == 4, "a failing and a cut-off photo are skipped, the rest arrive");
	set(@"bad=&trunc=");
	OK(check(s) && count(s) == 6, "and are fetched at the next check");
	OK([s photosForSize:CGSizeMake(768, 1024)].count == 6, "turned iPad shows the other orientation until synced");
	s.sources[0].enabled = NO;
	OK(count(s) == 0, "a source that is off is not shown");
	OK(check(s) && there(cache), "its photos are kept");
	[s.sources removeAllObjects]; check(s);
	OK(!there(cache), "a deleted source's photos are removed");
	OK([Store photoIDsIn:[@"{\"photos\":[{\"id\":\"../../x\"},{\"id\":\"good-1\"},7]}" dataUsingEncoding:4]].count == 1, "ids that are no file names are dropped");
	OK(![Store photoIDsIn:[@"<html>login</html>" dataUsingEncoding:4]], "a login page is no list");
	s.night = YES; s.nightStart = 22 * 60; s.nightEnd = 7 * 60;
	OK([s isNightAt:at(23, 0)] && [s isNightAt:at(6, 59)] && ![s isNightAt:at(7, 0)] && ![s isNightAt:at(12, 0)], "night past midnight");
	s.nightStart = 60; s.nightEnd = 120;
	OK([s isNightAt:at(1, 30)] && ![s isNightAt:at(2, 0)] && ![s isNightAt:at(0, 30)], "night within a day");
	[@"{broken" writeToFile:[dir stringByAppendingString:@"/config.json"] atomically:YES encoding:4 error:NULL];
	OK([[Store alloc] initWithFolder:dir].seconds == 10, "a broken config falls back to defaults");
	printf("%d failed\n", bad);
	return bad != 0;
} }
