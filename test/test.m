#import "Store.h"
#import "Remote.h"
#include "bars.h"
#include "keeper.h"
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
static NSString *key(NSString *p) { return [NSString stringWithFormat:@"%@/%@", p.pathComponents[p.pathComponents.count - 3], p.lastPathComponent]; }
static NSString *last;          /* the last one shown */
static void showAll(Store *s) { for (NSString *p in [s photosForSize:L]) { [s shown:p]; last = key(p); } }
/* Shows n photos, asking anew for each, as after a turn.  How many different ones; 0
   when one came twice in a row. */
static int play(Store *s, int n) {
	NSMutableSet *all = [NSMutableSet new];
	for (int i = 0; i < n; i++) {
		NSString *p = [s photosForSize:i % 2 ? CGSizeMake(L.height, L.width) : L].firstObject;
		if (!p || [key(p) isEqual:last]) return 0;
		[s shown:p]; [all addObject:last = key(p)];
	}
	return (int)all.count;
}
static NSDate *at(int h, int m) {
	time_t t = time(NULL); struct tm tm; localtime_r(&t, &tm); tm.tm_hour = h; tm.tm_min = m; return [NSDate dateWithTimeIntervalSince1970:mktime(&tm)];
}
@interface Store (Test)
- (void)forget:(NSString *)sid;
@end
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
	[s forget:nil];
	OK([s photosForSize:T].count == 18, "turned: the other side's photos until its own are here");
	NSString *one = [s photosForSize:L][0], *w = [one.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent stringByAppendingFormat:@"/%dx%d", (int)T.width, (int)T.height];
	[[NSFileManager defaultManager] createDirectoryAtPath:w withIntermediateDirectories:YES attributes:nil error:NULL];
	[[NSFileManager defaultManager] copyItemAtPath:one toPath:[w stringByAppendingPathComponent:one.lastPathComponent] error:NULL];
	[s forget:nil];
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
	/* a round: every photo once */
	NSString *base = [NSString stringWithFormat:@"http://127.0.0.1:%@/frame/?album_id=a1", port], *seen = [dir stringByAppendingString:@"/seen.json"];
	[s.sources removeAllObjects];
	Source *p6 = [s addSourceNamed:@"Six" url:base], *p2 = [s addSourceNamed:@"Two" url:[base stringByAppendingString:@"&n=2"]];
	check(s);
	NSData *saved = [NSData dataWithContentsOfFile:seen];
	OK(play(s, 5) == 5 && (saved == nil || [saved isEqual:[NSData dataWithContentsOfFile:seen]]), "5 of 8 shown: not written for each");
	[s saveSeen];
	[s save]; s = [[Store alloc] initWithFolder:dir]; p6 = s.sources[0]; p2 = s.sources[1];
	OK(count(s) == 3 && [s photosForSize:T].count == 3 && [s countForSize:L] == 8, "the other 3 are left, also after a restart and a turn");
	s.showNow = p2.sid;
	showAll(s);
	s.showNow = p6.sid;
	NSUInteger left = count(s);
	s.showNow = nil;
	OK(left && count(s) == left, "what was shown in one album is not repeated in all albums");
	p2.url = [base stringByAppendingString:@"&n=3"]; check(s);
	OK(count(s) == left + 1, "a photo that arrives meanwhile still gets its turn");
	showAll(s);
	OK(count(s) == 9, "all shown: a new round with all");
	int rounds = 0;
	showAll(s);
	for (int i = 0; i < 20; i++) rounds += play(s, 9) == 9;
	OK(rounds == 20, "20 rounds: each has every photo once, none twice in a row");
	s.showDefault = p2.sid;
	p2.url = [base stringByAppendingString:@"&n=2"]; for (int i = 0; i < 3; i++) check(s);
	showAll(s);
	int same = 0;
	for (int i = 0; i < 20; i++) {
		NSString *last = nil;
		for (NSString *p in [s photosForSize:L]) [s shown:last = p];
		[s saveSeen]; [s save]; s = [[Store alloc] initWithFolder:dir];
		same += [key([s photosForSize:T][0]) isEqual:key(last)];
	}
	OK(count(s) == 2 && !same, "a round does not begin with the last of the one before, also after a restart and a turn");
	p6 = s.sources[0]; p2 = s.sources[1];
	p2.url = [base stringByAppendingString:@"&n=1"]; for (int i = 0; i < 3; i++) check(s);
	showAll(s);
	OK(count(s) == 1, "a single photo comes again");
	s.showDefault = p6.sid; s.shuffle = NO;
	showAll(s);
	NSMutableArray *order = [NSMutableArray new];
	for (int i = 0; i < 6; i++) { NSString *p = [s photosForSize:L][0]; [order addObject:p.lastPathComponent]; [s shown:p]; last = key(p); }
	OK([order isEqual:[order sortedArrayUsingSelector:@selector(compare:)]] && count(s) == 6, "without shuffle: in order");
	s.shuffle = YES;
	[[NSString stringWithFormat:@"{\"%@\": [\"photo-000\", \"photo-004\"], \"gone\": [\"x\"]}", p6.sid] writeToFile:seen atomically:YES encoding:4 error:NULL];
	[s save]; s = [[Store alloc] initWithFolder:dir]; last = nil;           /* it does not say which was the last */
	OK(count(s) == 4 && play(s, 4) == 4 && count(s) == 6, "seen.json of an older version");

	/* one album streamed ahead, with a whole one */
	[s.sources removeAllObjects];
	s.showDefault = ShowAll;
	[s addSourceNamed:@"Big" url:[base stringByAppendingString:@"&n=40"]]; [s addSourceNamed:@"Small" url:[base stringByAppendingString:@"&n=2"]];
	s.limitMB = 0.101;
	check(s);
	OK(s.streaming && count(s) == 10, "8 of 40 photos and 2 of 2 are here");
	for (int r = 1; r < 3; r++) {
		NSMutableSet *all = [NSMutableSet new];
		for (int i = 0; i < 42; i++) {
			NSString *p = [s photosForSize:L][0];
			[s shown:p]; [all addObject:key(p)];
			if (i % 2) check(s);
			if (i == 21) { [s saveSeen]; [s save]; s = [[Store alloc] initWithFolder:dir]; }
		}
		OK(all.count == 42, "round %d: all 42 once, those that made room do not come back in it", r);
	}
	set(@"down=1"); count(s);
	OK(play(s, 4) == 4, "server down");
	[s saveSeen]; [s save]; s = [[Store alloc] initWithFolder:dir];
	OK(!check(s) && count(s) == 6 && play(s, 6) == 6 && count(s) == 10, "the 10 that are here make a round, also after a restart");
	set(@"down=0");

	/* streaming ahead: a fake photo is 5004 bytes, so 0.101 MB holds 10 in both orientations */
	[s.sources removeAllObjects];
	s.showDefault = ShowAll;
	Source *big = [s addSourceNamed:@"Big" url:[base stringByAppendingString:@"&n=40"]];
	s.limitMB = 0.101;
	OK(check(s) && count(s) == 10 && [s photosForSize:T].count == 10 && s.streaming, "40 photos, room for 10: streams ahead (%s)", [s statusOf:big].UTF8String);
	OK(s.streamingText.length && [s.storageText rangeOfString:@"0 MB"].length, "and says so (%s)", s.storageText.UTF8String);
	NSArray *before = [s photosForSize:L];
	OK(!s.wantsMore, "nothing shown yet, nothing to fetch");
	for (int i = 0; i < 4; i++) [s shown:before[i]];
	OK([s photosForSize:L].count == 6 && count(s) == 6 && [s countForSize:L] == 10 && s.wantsMore, "4 shown: the other 6 come first");
	OK(check(s) && [s countForSize:L] == 10 && count(s) == 10 && !there(before[0]) && !there(before[3]) && there(before[4]) && !s.wantsMore, "4 new ones took their place");
	NSMutableSet *ever = [NSMutableSet new];
	for (int i = 0; i < 4; i++) [ever addObject:[before[i] lastPathComponent]];
	for (int i = 0; i < 9; i++) {
		for (NSString *p in [[s photosForSize:L] subarrayWithRange:NSMakeRange(0, 4)]) { [ever addObject:p.lastPathComponent]; [s shown:p]; }
		check(s);
	}
	OK(ever.count == 40 && !s.wantsMore, "all 40 come by, each once");
	showAll(s);
	set(@"down=1");
	OK(!check(s) && count(s) == 10 && there([s photosForSize:L][9]), "server down, all shown: they start over, none is deleted");
	[s save]; s = [[Store alloc] initWithFolder:dir]; big = s.sources[0];
	OK(count(s) == 10 && s.streaming && s.limitMB == 0.101, "the same after a restart");
	OK(!s.offlineText, "15 minutes offline before the banner");
	check(s); s.offlineMinutes = 0;
	OK([s.offlineText isEqual:@"Server offline"], "then the banner");
	s.offlineBanner = NO;
	[s save]; s = [[Store alloc] initWithFolder:dir]; big = s.sources[0]; check(s);
	OK(!s.offlineBanner && !s.offlineText, "switched off for good: no banner, also after a restart");
	s.offlineBanner = YES;
	set(@"down=0");
	OK(check(s) && !s.offlineText && count(s) == 10, "server back: banner gone, new photos in");
	__block int lost = 0;
	[s probe:^{ lost++; }]; [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
	OK(!lost && !s.offlineText, "a quick look finds the server up");
	set(@"down=1");
	[s probe:^{ lost++; }]; [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
	OK(lost == 1 && s.offlineText.length, "and down");
	set(@"down=0");
	Source *two = [s addSourceNamed:@"Two" url:[base stringByAppendingString:@"&n=30"]];
	OK(check(s) && [s photosForSize:L].count == 10 && [[s statusOf:big] hasPrefix:@"5 of 40"] && [[s statusOf:two] hasPrefix:@"5 of 30"], "a second album: 5 each");
	Source *small = [s addSourceNamed:@"Small" url:[base stringByAppendingString:@"&n=2"]];
	OK(check(s) && [[s statusOf:big] hasPrefix:@"4 of 40"] && [[s statusOf:small] hasPrefix:@"2 photos"], "a small one is whole, the others share the rest");
	[s purge:two]; [s purge:small];
	OK(check(s) && !there([dir stringByAppendingFormat:@"/cache/%@", two.sid]) && [[s statusOf:two] isEqual:@"Off"] && count(s) == 10, "purged: off, photos gone, the room goes to the rest");
	s.limitMB = 0;
	OK(check(s) && count(s) == 40 && !s.streaming && !s.streamingText, "limit raised: the whole album");
	s.limitMB = 0.051;
	OK(check(s) && count(s) == 5 && s.streaming, "limit lowered: cut to it");
	big.enabled = NO;
	OK([[s statusOf:big] isEqual:@"Off \u00b7 5 photos kept"], "off: its photos are kept");
	s.limitMB = 0;
	s.night = YES; s.nightStart = 22 * 60; s.nightEnd = 7 * 60;
	OK([s isNightAt:at(23, 0)] && [s isNightAt:at(6, 59)] && ![s isNightAt:at(7, 0)] && ![s isNightAt:at(12, 0)], "night past midnight");
	s.nightStart = 60; s.nightEnd = 120;
	OK([s isNightAt:at(1, 30)] && ![s isNightAt:at(2, 0)] && ![s isNightAt:at(0, 30)], "night within a day");
	[@"{broken" writeToFile:[dir stringByAppendingString:@"/config.json"] atomically:YES encoding:4 error:NULL];
	OK([[Store alloc] initWithFolder:dir].seconds == 10, "a broken config falls back to defaults");
	NSString *hand = [dir stringByAppendingString:@"-hand"];
	[[NSFileManager defaultManager] createDirectoryAtPath:hand withIntermediateDirectories:YES attributes:nil error:NULL];
	OK([[NSFileManager defaultManager] copyItemAtPath:@"sources.example.json" toPath:[hand stringByAppendingPathComponent:@"config.json"] error:NULL], "sources.example.json");
	s = [[Store alloc] initWithFolder:hand];
	OK(s.sources.count == 3 && s.mixes.count == 1 && s.mixes[0].sids.count == 2 && [[s nameOf:s.showing] isEqual:@"Everyone"], "names, a mix and the default from a file written by hand");
	NSString *mid = s.showing;
	s = [[Store alloc] initWithFolder:hand];
	OK([s.showing isEqual:mid] && s.mixes[0].sids.count == 2, "the same after a restart");

	/* a server that says which albums it offers */
	set(@"manifest=1&down=0&n=8&bad=&trunc=");
	NSString *many = [dir stringByAppendingString:@"-albums"], *url = [NSString stringWithFormat:@"http://127.0.0.1:%@/frame/?album_id=a1", port];
	s = [[Store alloc] initWithFolder:many];
	x = [s addSourceNamed:@"" url:url];
	NSString *dogs = [x.sid stringByAppendingString:@"/d1"], *cats = [x.sid stringByAppendingString:@"/tag:Cats"], *sid = x.sid;
#define CHOICES(...) [s.choices isEqual:@[@"all", __VA_ARGS__]]
#define SHOWN(c) (s.showNow = c, count(s))
	OK((check(s) && count(s) == 8 && CHOICES(sid) && ![s listsAlbums:x]), "an older server: one album, as before");
	set(@"albums=d1.Dogs.0.5_tag:Cats.Cats.4.8");
	OK((check(s) && [s albumsOf:x].count == 2 && CHOICES(dogs, cats) && [[s nameOf:dogs] isEqual:@"Dogs"]), "it says its albums: there to pick, by name, without setting anything up");
	OK(SHOWN(dogs) == 5 && SHOWN(cats) == 4 && SHOWN(nil) == 8 && [s countForSize:L] == 8, "each shows its own photos, one that is in both comes once in all");
	OK(([[s statusOf:[s albumsOf:x][1] in:x] isEqual:@"4 photos"] && [s.sourceStates[0][@"albums"][1] isEqual:(@{@"id": cats, @"name": @"Cats", @"enabled": @YES, @"photos": @4, @"failed": @NO})]), "and what is told about one");
	OK((![s change:@{@"mixes": @[@{@"id": @"M", @"name": @"Mix", @"sources": @[cats]}], @"show": dogs}] && [s.showing isEqual:dogs] && SHOWN(@"M") == 4), "an album in a mix, and as the default");
	s.showNow = nil;
	s = [[Store alloc] initWithFolder:many]; x = s.sources[0];
	OK([s.showing isEqual:dogs] && count(s) == 5 && s.mixes.count == 1, "all that after a restart, without the server");
	showAll(s); s.showNow = cats; [s shown:[s photosForSize:L][0]]; s.showNow = nil;
	OK(count(s) == 5 && SHOWN(cats) >= 2 && SHOWN(cats) <= 3, "a new round of one album leaves the round of the other");
	s.showNow = nil;

	set(@"fail=d1");
	for (int i = 0; i < 30; i++) check(s);
	OK((count(s) == 5 && CHOICES(dogs, cats, @"M") && [[s nameOf:dogs] isEqual:@"Dogs"] && [[s statusOf:x] hasSuffix:@"the server cannot load Dogs now"]), "an album that cannot be loaded, 30 checks long: its photos stay");
	s = [[Store alloc] initWithFolder:many]; x = s.sources[0];
	OK(check(s) && count(s) == 5, "also across a restart");
	set(@"fail=&albums=d1.Dogs.0.3_tag:Cats.Cats.4.8");
	check(s);
	OK(count(s) == 3 && [s.sourceStates[0][@"photos"] intValue] == 8 && ![[s statusOf:x] hasSuffix:@"now"], "back, with 2 photos less: those are no longer shown");
	check(s); check(s);
	OK([s.sourceStates[0][@"photos"] intValue] == 7, "and deleted after 3 checks, but not the one that is in the other album");

	set(@"albums=tag:Cats.Cats.6.8");      /* 5 of 7 go */
	check(s);
	OK((CHOICES(cats, @"M") || CHOICES(sid, @"M")), "an album switched off on the server is no longer offered");
	OK([s.showing isEqual:@"all"] && [s.showDefault isEqual:dogs], "its place is taken by all");
	check(s); check(s);
	OK([s.sourceStates[0][@"photos"] intValue] == 4, "its photos are gone after 3 checks, also when they were most; an album that shrank keeps its for longer");
	set(@"albums=d1.Dogs.0.3_tag:Cats.Cats.4.8");
	OK(check(s) && [s.showing isEqual:dogs] && count(s) == 3, "back on the server: the default again");

	[s album:[s albumsOf:x][0] of:x on:NO]; [s save];
	OK((CHOICES(cats, @"M") && [s.showing isEqual:@"all"] && count(s) <= 4 && [s countForSize:L] == 4), "switched off on this frame: not shown at once");
	s = [[Store alloc] initWithFolder:many]; x = s.sources[0];
	check(s); check(s); check(s);
	OK(([x.albumsOff isEqual:@[@"d1"]] && [s.sourceStates[0][@"photos"] intValue] == 4 && [[s statusOf:[s albumsOf:x][0] in:x] isEqual:@"Off"]), "and its photos go");
	[s album:[s albumsOf:x][0] of:x on:YES];
	OK(check(s) && count(s) == 3, "and on again");
	[s moveSource:x to:[url stringByAppendingString:@"&x=1"]];
	OK(([s.showDefault isEqual:[x.sid stringByAppendingString:@"/d1"]] && [s.mixes[0].sids isEqual:@[[x.sid stringByAppendingString:@"/tag:Cats"]]] && check(s) && count(s) == 3), "another address: the same album stays picked");
	y = [s addSourceNamed:@"Old" url:[url stringByAppendingString:@"&albums=&n=2"]];
	OK(check(s) && s.choices.count == 6 && SHOWN(y.sid) == 2 && SHOWN(@"all") == 9 && SHOWN(x.sid) == 7, "with a second server: each as a whole too");
	OK(([[s noteOf:x.sid] isEqual:@"All its albums, new ones too"] && [[s noteOf:@"all"] isEqual:@"New albums too"] && ![s noteOf:y.sid] && ![s noteOf:[x.sid stringByAppendingString:@"/d1"]]), "and the lists say what takes in new albums");
	s.showNow = nil; s.showDefault = x.sid; [s save];
	set(@"n=12&albums=d1.Dogs.0.3_tag:Cats.Cats.4.8_n1.New.8.12");
	OK(check(s) && [s.showing isEqual:x.sid] && count(s) == 11, "a whole server picked: an album added there comes in by itself");
	set(@"n=8&albums=d1.Dogs.0.3_tag:Cats.Cats.4.8");
	[s removeSource:x];
	OK(!s.mixes.count && [s.showing isEqual:@"all"], "a source that goes takes its albums from the mixes");

	NSString *part = [dir stringByAppendingString:@"-part"];
	set(@"albums=d1.Dogs.0.30_c1.Cats.30.60");
	s = [[Store alloc] initWithFolder:part];
	x = [s addSourceNamed:@"" url:url];
	s.limitMB = 0.101;
	OK(check(s) && s.streaming && [s countForSize:L] == 10, "more than fits: streaming ahead");
	s.showNow = [x.sid stringByAppendingString:@"/c1"];
	OK(s.wantsMore && check(s) && [s countForSize:L] == 10 && !s.wantsMore, "an album just picked, of which nothing was here: it comes");
	int got = 0;
	for (int i = 0; i < 3; i++) { got += play(s, 10); check(s); }
	OK(got == 30, "and all of its 30 photos come by, none of the others' (%d)", got);
	set(@"albums=");

	/* staying away, and what the keeper does */
	double now = 1700000000;
	OK(paused_until("1700001800\n", now) == now + 1800 && !paused_until("1699999999\n", now) && !paused_until("", now), "away for 30 minutes, as older versions wrote it");
	OK(!paused_until("1700090000\n", now) && !paused_until("inf", now) && !paused_until("nan", now), "a wrong clock does not pause for ever");
	OK(paused_until(FOR_GOOD, now) == -1 && paused_until(FOR_GOOD, 0) == -1 && paused_until(FOR_GOOD, 4e9) == -1, "away until switched back on, whatever the clock says");
	OK(strtod(FOR_GOOD, NULL) == 0, "which older versions read as no pause");
	OK(decide(0, 1, 'f', 5, 900, 900, 900) == FINE && decide(0, 1, 'f', 60, 900, 900, 900) == HUNG && decide(0, 1, 0, 0, 900, 900, 900) == HUNG, "in front: a hang ends");
	OK(decide(0, 1, 'f', 999, 44, 40, 900) == NOTHING, "just opened: time to start");
	OK(decide(0, 1, 'b', 299, 900, 900, 900) == NOTHING && decide(0, 1, 'b', 300, 900, 900, 900) == BRING_BACK, "left: back after 5 minutes");
	OK(decide(0, 1, 'b', 5, 900, 5, 5) == BRING_BACK, "or at once when the keeper just started");
	OK(decide(0, 0, 'f', 5, 5, 5, 900) == OPEN && decide(0, 0, 'b', 5, 900, 900, 900) == OPEN && decide(0, 0, 0, 0, 900, 0, 0) == OPEN, "gone: opened");
	OK(decide(1, 1, 'f', 60, 900, 900, 900) == HUNG && decide(1, 1, 'f', 5, 900, 900, 900) == NOTHING, "away, but open: a hang still ends");
	OK(decide(1, 1, 'f', 86400, 900, 5, 900) == NOTHING, "away, and opened after a crash: its last beat is an old one");
	int opened = 0;
	for (int running = 0; running < 2; running++) for (int st = 0; st < 3; st++) for (long age = 0; age < 100000; age += 50) for (long up = 0; up < 200; up += 5) {
		int d = decide(1, running, "fb"[st], age, 900, up, up);
		opened += d != NOTHING && !(running && st == 0 && d == HUNG);
	}
	OK(!opened, "away: never opened after it was left, crashed or the iPad restarted");
	{ NSArray *r = @[@"a", @(READING)], *w = @[@"a", @(WRONG)], *g = @[@"a", @(GOOD)], *o = @[@"b", @(READING)], *v = @[@"b", @(WRONG)], *k = @[@"b", @(GOOD)];
	OK(makesRoom(@[], @"a") == -1 && makesRoom(@[g, g, g], @"a") == -1 && makesRoom(@[g, g, g, g], @"b") == -1, "connections: room");
	OK(makesRoom(@[g, r, w, r], @"a") == 1 && makesRoom(@[g, g, w, g], @"a") == -2, "4 for each address: its oldest that has not said who it is goes, or the new one");
	OK(makesRoom(@[k, v, o, w, g, r, g, k], @"c") == 2 && makesRoom(@[k, v, v, w, g, g, g, k], @"c") == 1 && makesRoom(@[k, k, k, k, g, g, g, g], @"c") == -2, "8 in all: the same, then one with a wrong token, never one with the right one"); }
	NSString *logs = [dir stringByAppendingString:@"-ends"], *klog = [logs stringByAppendingPathComponent:@"keeper.log"];
	[[NSFileManager defaultManager] createDirectoryAtPath:logs withIntermediateDirectories:YES attributes:nil error:NULL];
#define WHY(remote, boot) lastEnd(1000000, YES, remote, boot, 1000060, klog, logs)[@"why"]
	OK(!lastEnd(0, YES, NO, 1, 2, klog, logs) && [WHY(NO, 1) isEqual:@"unknown"] && [WHY(YES, 1) isEqual:@"remote"] && [WHY(NO, 1000010) isEqual:@"reboot"], "why it ended: the first start, unknown, asked to, a restart");
	NSDateFormatter *df = [NSDateFormatter new];
	df.dateFormat = @"yyyy-MM-dd HH:mm:ss";
	[[[df stringFromDate:[NSDate dateWithTimeIntervalSince1970:900000]] stringByAppendingString:@": no beat for 60 s"] writeToFile:klog atomically:YES encoding:4 error:NULL];
	OK([WHY(NO, 1) isEqual:@"unknown"], "a hang long ago is not it");
	[[[df stringFromDate:[NSDate dateWithTimeIntervalSince1970:1000050]] stringByAppendingString:@": no beat for 60 s"] writeToFile:klog atomically:YES encoding:4 error:NULL];
	OK([WHY(NO, 1) isEqual:@"hang"], "a hang");
	[[NSFileManager defaultManager] removeItemAtPath:klog error:NULL];
	for (NSString *f in @[@"JetsamEvent-x.ips", @"ImmichFrame_x.ips"]) {
		NSString *path = [logs stringByAppendingPathComponent:f];
		[@"x" writeToFile:path atomically:YES encoding:4 error:NULL];
		[[NSFileManager defaultManager] setAttributes:@{NSFileModificationDate: [NSDate dateWithTimeIntervalSince1970:1000002]} ofItemAtPath:path error:NULL];
		OK([WHY(NO, 1) isEqual:[f hasPrefix:@"J"] ? @"memory" : @"crash"], "out of memory, a crash");
	}
	printf("%d failed\n", bad);
	return bad != 0;
} }
