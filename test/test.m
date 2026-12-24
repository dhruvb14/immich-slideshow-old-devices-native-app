#import "Store.h"
#include "bars.h"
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
	static uint8_t px[40][30][4];
	int bx, by;
	bars(px[0][0], 30, 40, 120, &bx, &by);
	OK(bx == 0 && by == 0, "an all black photo is left alone");
	for (int i = 10; i < 30; i++) for (int j = 0; j < 30; j++) px[i][j][1] = 200;
	bars(px[0][0], 30, 40, 120, &bx, &by);
	OK(bx == 0 && by == 10, "black bars above and below a wide photo found");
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
	set(@"n=6");
	Source *x = [s addSourceNamed:@"X" url:[Store cleanURL:[NSString stringWithFormat:@"http://127.0.0.1:%@/frame/?album_id=a1", port]]];
	Source *y = [s addSourceNamed:@"Y" url:x.url], *z = [s addSourceNamed:@"Z" url:x.url];
	OK(check(s) && count(s) == 18 && [s.showing isEqual:ShowAll], "all albums by default: 3 x 6 photos");
	CGSize T = CGSizeMake(L.height, L.width);
	OK([s photosForSize:T].count == 18 && [[s photosForSize:T][0] rangeOfString:@"768x1024"].length, "adding fetches every photo for both orientations at once");
	for (Source *o in s.sources)
		[[NSFileManager defaultManager] removeItemAtPath:[dir stringByAppendingFormat:@"/cache/%@/768x1024", o.sid] error:NULL];
	OK([s photosForSize:T].count == 18, "turned: the other side's photos until its own are here");
	NSString *one = [s photosForSize:L][0], *w = [one.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent stringByAppendingFormat:@"/%dx%d", (int)T.width, (int)T.height];
	[[NSFileManager defaultManager] createDirectoryAtPath:w withIntermediateDirectories:YES attributes:nil error:NULL];
	[[NSFileManager defaultManager] copyItemAtPath:one toPath:[w stringByAppendingPathComponent:one.lastPathComponent] error:NULL];
	OK([s photosForSize:T].count == 18, "turned: one of its own is no reason to show only that one");
	s.showDefault = x.sid;
	OK(count(s) == 6 && [[s photosForSize:L][0] rangeOfString:x.sid].length, "pinned to one");
	Mix *m = [Mix new]; m.mid = @"m1"; m.name = @"X + Y"; m.sids = @[x.sid, y.sid]; [s.mixes addObject:m];
	s.showNow = @"m1";
	OK(count(s) == 12 && [[s nameOf:s.showing] isEqual:@"X + Y"] && s.choices.count == 5, "a mix of two, for now");
	[s save]; s = [[Store alloc] initWithFolder:dir]; x = s.sources[0]; y = s.sources[1]; z = s.sources[2];
	OK([s.showing isEqual:x.sid] && s.mixes.count == 1 && count(s) == 6, "after a restart: the default again, the mix kept");
	x.enabled = NO;
	OK([s.showing isEqual:ShowAll] && count(s) == 12 && s.choices.count == 4, "default switched off: all the others");
	x.enabled = YES; s.showNow = @"m1";
	OK(count(s) == 12, "switched on again");
	NSString *was = x.sid; [s moveSource:x to:[x.url stringByAppendingString:@"&b=1"]];
	OK(![x.sid isEqual:was] && [s.showDefault isEqual:x.sid] && [s.mixes[0].sids[0] isEqual:x.sid], "new address: still the default and in the mix");
	[s removeSource:x];
	OK([s.showing isEqual:@"m1"] && count(s) == 6, "deleted source leaves the mix");
	[s removeSource:y];
	OK(!s.mixes.count && [s.showing isEqual:ShowAll] && count(s) == 6, "an empty mix goes, all albums instead");
	(void)z;
	s.night = YES; s.nightStart = 22 * 60; s.nightEnd = 7 * 60;
	OK([s isNightAt:at(23, 0)] && [s isNightAt:at(6, 59)] && ![s isNightAt:at(7, 0)] && ![s isNightAt:at(12, 0)], "night past midnight");
	s.nightStart = 60; s.nightEnd = 120;
	OK([s isNightAt:at(1, 30)] && ![s isNightAt:at(2, 0)] && ![s isNightAt:at(0, 30)], "night within a day");
	[@"{broken" writeToFile:[dir stringByAppendingString:@"/config.json"] atomically:YES encoding:4 error:NULL];
	OK([[Store alloc] initWithFolder:dir].seconds == 10, "a broken config falls back to defaults");
	printf("%d failed\n", bad);
	return bad != 0;
} }
