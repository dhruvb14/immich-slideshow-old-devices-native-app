#import "Store.h"

NSString *const StoreChanged = @"StoreChanged";

/* A photo is deleted only after this many checks in a row did not list it: the
   server answers with a shorter list, not an error, when one album fails. */
#define GONE_CHECKS      3
#define GONE_CHECKS_MANY 24     /* when more than half would go at once */
#ifndef CHECK_SPACING
#define CHECK_SPACING    240    /* seconds between checks that count */
#endif
#define KEEP_FREE        (500ULL << 20)

NSString *const ShowAll = @"all";

@implementation Source
@end
@implementation Mix
@end

@implementation Store {
	NSMutableDictionary *_state;    /* sid -> {listed, lastOK, lastTry, error, missing} */
	dispatch_queue_t _queue;
	NSURLSession *_session;
}

- (instancetype)initWithFolder:(NSString *)folder
{
	if (!(self = [super init]))
		return nil;
	_folder = [folder copy];
	_sources = [NSMutableArray new];
	_mixes = [NSMutableArray new];
	_queue = dispatch_queue_create("sync", DISPATCH_QUEUE_SERIAL);
	NSURLSessionConfiguration *c = [NSURLSessionConfiguration ephemeralSessionConfiguration];
	c.timeoutIntervalForRequest = 30;
	c.timeoutIntervalForResource = 90;
	c.URLCache = nil;
	_session = [NSURLSession sessionWithConfiguration:c];
	[[NSFileManager defaultManager] createDirectoryAtPath:[self path:@"cache"]
		withIntermediateDirectories:YES attributes:nil error:NULL];
	[self load];
	return self;
}

- (NSString *)path:(NSString *)name { return [_folder stringByAppendingPathComponent:name]; }

- (void)log:(NSString *)line
{
	@synchronized (self) {
		NSString *p = [self path:@"app.log"];
		NSFileManager *fm = [NSFileManager defaultManager];
		if ([fm attributesOfItemAtPath:p error:NULL].fileSize > 256 * 1024) {
			[fm removeItemAtPath:[p stringByAppendingString:@".old"] error:NULL];
			[fm moveItemAtPath:p toPath:[p stringByAppendingString:@".old"] error:NULL];
		}
		FILE *f = fopen(p.fileSystemRepresentation, "a");
		if (!f)
			return;
		char when[32];
		time_t now = time(NULL);
		strftime(when, sizeof when, "%Y-%m-%d %H:%M:%S", localtime(&now));
		fprintf(f, "%s %s\n", when, line.UTF8String);
		fclose(f);
	}
}

#pragma mark settings

static id kind(id v, Class c) { return [v isKindOfClass:c] ? v : nil; }

static double num(NSDictionary *d, NSString *k, double def, double lo, double hi)
{
	NSNumber *n = kind(d[k], [NSNumber class]);
	double v = n ? n.doubleValue : def;
	return v < lo ? lo : v > hi ? hi : v;
}

- (NSDictionary *)json:(NSString *)name
{
	NSData *d = [NSData dataWithContentsOfFile:[self path:name]];
	return d ? kind([NSJSONSerialization JSONObjectWithData:d options:0 error:NULL], [NSDictionary class]) : nil;
}

- (void)write:(NSDictionary *)d to:(NSString *)name
{
	NSData *j = [NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingPrettyPrinted error:NULL];
	[j writeToFile:[self path:name] atomically:YES];
}

- (void)load
{
	NSDictionary *c = [self json:@"config.json"] ?: @{};
	BOOL fresh = NO;

	for (id o in kind(c[@"sources"], [NSArray class])) {
		NSDictionary *d = kind(o, [NSDictionary class]);
		NSString *url = [Store cleanURL:kind(d[@"url"], [NSString class])];
		if (!url)
			continue;
		Source *s = [Source new];
		s.url = url;
		s.name = kind(d[@"name"], [NSString class]) ?: [NSURL URLWithString:url].host;
		s.sid = kind(d[@"id"], [NSString class]);
		if (!s.sid.length || [s.sid rangeOfString:@"/"].length || [s.sid hasPrefix:@"."]) {
			s.sid = [NSUUID UUID].UUIDString;
			fresh = YES;
		}
		s.enabled = num(d, @"enabled", 1, 0, 1) != 0;
		[_sources addObject:s];
	}
	for (id o in kind(c[@"mixes"], [NSArray class])) {
		NSDictionary *d = kind(o, [NSDictionary class]);
		Mix *m = [Mix new];
		m.mid = kind(d[@"id"], [NSString class]);
		m.name = kind(d[@"name"], [NSString class]) ?: @"Mix";
		NSMutableArray *sids = [NSMutableArray new];
		for (id i in kind(d[@"sources"], [NSArray class]))
			if ([self source:kind(i, [NSString class])])
				[sids addObject:i];
		m.sids = sids;
		if (m.mid.length && sids.count)
			[_mixes addObject:m];
	}
	_showDefault = kind(c[@"show"], [NSString class]) ?: ShowAll;
	_seconds = num(c, @"seconds", 10, 3, 3600);
	_fade = num(c, @"fade", 1, 0, 5);
	_syncMinutes = num(c, @"syncMinutes", 15, 5, 1440);
	_shuffle = num(c, @"shuffle", 1, 0, 1) != 0;
	_night = num(c, @"night", 0, 0, 1) != 0;
	_nightStart = num(c, @"nightStart", 22 * 60, 0, 1439);
	_nightEnd = num(c, @"nightEnd", 7 * 60, 0, 1439);

	_state = [NSMutableDictionary new];
	NSDictionary *st = [self json:@"state.json"];
	for (NSString *k in st)
		if (kind(st[k], [NSDictionary class]))
			_state[k] = st[k];
	if (fresh)
		[self save];
}

- (void)save
{
	NSMutableArray *a = [NSMutableArray new];
	for (Source *s in _sources)
		[a addObject:@{@"id": s.sid, @"name": s.name, @"url": s.url, @"enabled": @(s.enabled)}];
	NSMutableArray *mixes = [NSMutableArray new];
	for (Mix *m in _mixes)
		[mixes addObject:@{@"id": m.mid, @"name": m.name, @"sources": m.sids}];
	[self write:@{@"sources": a, @"mixes": mixes, @"show": _showDefault ?: ShowAll, @"seconds": @(_seconds), @"fade": @(_fade), @"syncMinutes": @(_syncMinutes),
		      @"shuffle": @(_shuffle), @"night": @(_night), @"nightStart": @(_nightStart),
		      @"nightEnd": @(_nightEnd)} to:@"config.json"];
}

- (BOOL)isNightAt:(NSDate *)date
{
	if (!_night || _nightStart == _nightEnd)
		return NO;
	time_t t = (time_t)date.timeIntervalSince1970;
	struct tm tm;
	localtime_r(&t, &tm);
	int m = tm.tm_hour * 60 + tm.tm_min;
	return _nightStart < _nightEnd ? m >= _nightStart && m < _nightEnd : m >= _nightStart || m < _nightEnd;
}

+ (NSString *)cleanURL:(NSString *)typed
{
	NSString *s = [typed stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if (!s.length)
		return nil;
	if (![s rangeOfString:@"://"].length)
		s = [@"https://" stringByAppendingString:s];
	NSURLComponents *c = [NSURLComponents componentsWithString:s];
	NSString *scheme = c.scheme.lowercaseString;
	if (!c.host.length || !([scheme isEqual:@"https"] || [scheme isEqual:@"http"]))
		return nil;
	c.fragment = nil;
	if (!c.path.length)
		c.path = @"/";
	return c.URL.absoluteString;
}

- (Source *)addSourceNamed:(NSString *)name url:(NSString *)url
{
	Source *s = [Source new];
	s.sid = [NSUUID UUID].UUIDString;
	s.url = url;
	s.name = name.length ? name : [NSURL URLWithString:url].host;
	s.enabled = YES;
	[_sources addObject:s];
	return s;
}

- (void)removeSource:(Source *)source
{
	[_sources removeObject:source];
	for (Mix *m in [_mixes copy]) {
		NSMutableArray *s = [m.sids mutableCopy];
		[s removeObject:source.sid];
		m.sids = s;
		if (!s.count)
			[_mixes removeObject:m];
	}
}

- (void)moveSource:(Source *)source to:(NSString *)url
{
	if ([url isEqual:source.url])
		return;
	NSString *old = source.sid, *new = [NSUUID UUID].UUIDString;    /* other photos: a cache of its own */
	source.url = url;
	source.sid = new;
	for (Mix *m in _mixes) {
		NSMutableArray *s = [m.sids mutableCopy];
		NSUInteger i = [s indexOfObject:old];
		if (i != NSNotFound)
			s[i] = new;
		m.sids = s;
	}
	if ([_showDefault isEqual:old])
		self.showDefault = new;
	if ([_showNow isEqual:old])
		self.showNow = new;
}

#pragma mark what to show

- (Source *)source:(NSString *)sid
{
	for (Source *s in _sources)
		if ([s.sid isEqual:sid])
			return s;
	return nil;
}

- (Mix *)mix:(NSString *)mid
{
	for (Mix *m in _mixes)
		if ([m.mid isEqual:mid])
			return m;
	return nil;
}

/* the sources behind a choice that are on; nil when there are none */
- (NSArray<Source *> *)sourcesOf:(NSString *)choice
{
	NSMutableArray *a = [NSMutableArray new];
	Mix *m = [self mix:choice];
	for (Source *s in _sources)
		if (s.enabled && ([choice isEqual:ShowAll] || [choice isEqual:s.sid] || [m.sids containsObject:s.sid]))
			[a addObject:s];
	return a.count ? a : nil;
}

- (NSArray<NSString *> *)choices
{
	NSMutableArray *a = [NSMutableArray arrayWithObject:ShowAll];
	for (Source *s in _sources)
		if (s.enabled)
			[a addObject:s.sid];
	for (Mix *m in _mixes)
		if ([self sourcesOf:m.mid])
			[a addObject:m.mid];
	return a;
}

- (NSString *)nameOf:(NSString *)choice
{
	return [self source:choice].name ?: [self mix:choice].name ?: @"All albums";
}

- (NSString *)usable:(NSString *)choice { return choice && [self sourcesOf:choice] ? choice : ShowAll; }
- (NSString *)showing { return [self usable:_showNow ?: _showDefault]; }

#pragma mark cache

static NSString *sizeName(CGSize s) { return [NSString stringWithFormat:@"%dx%d", (int)s.width, (int)s.height]; }

- (NSString *)cacheOf:(NSString *)sid { return [[self path:@"cache"] stringByAppendingPathComponent:sid]; }

- (NSArray *)jpegsIn:(NSString *)dir
{
	NSMutableArray *a = [NSMutableArray new];
	for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL])
		if ([f.pathExtension isEqual:@"jpg"])
			[a addObject:f];
	return [a sortedArrayUsingSelector:@selector(compare:)];
}

- (NSArray<NSString *> *)photosForSize:(CGSize)size
{
	NSMutableArray *a = [NSMutableArray new];
	for (Source *s in [self sourcesOf:self.showing]) {
		NSString *dir = [[self cacheOf:s.sid] stringByAppendingPathComponent:sizeName(size)];
		NSString *turned = [[self cacheOf:s.sid] stringByAppendingPathComponent:sizeName(CGSizeMake(size.height, size.width))];
		NSArray *f = [self jpegsIn:dir], *g = [self jpegsIn:turned];
		/* just turned: all of the other orientation's, until half of this one's are here */
		if (f.count * 2 < g.count) {
			dir = turned;
			f = g;
		}
		for (NSString *n in f)
			[a addObject:[dir stringByAppendingPathComponent:n]];
	}
	return a;
}

- (NSString *)statusOf:(Source *)source
{
	NSDictionary *st;
	@synchronized (_state) { st = [_state[source.sid] copy]; }
	if (!source.enabled)
		return @"Off";
	NSMutableSet *ids = [NSMutableSet new];
	NSString *dir = [self cacheOf:source.sid];
	NSUInteger files = 0, all = [st[@"listed"] unsignedIntegerValue] * 2;     /* two orientations */
	for (NSString *n in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL]) {
		NSArray *f = [self jpegsIn:[dir stringByAppendingPathComponent:n]];
		[ids addObjectsFromArray:f];
		files += f.count;
	}
	NSString *r = [NSString stringWithFormat:@"%lu photos on this iPad", (unsigned long)ids.count];
	if (_syncing && !st[@"error"] && files < all)
		return [r stringByAppendingFormat:@" \u00b7 downloading, %lu%%", (unsigned long)(files * 100 / all)];
	if (st[@"error"])
		return [r stringByAppendingFormat:@" \u00b7 %@", st[@"error"]];
	if (st[@"lastOK"]) {
		char when[32];
		time_t t = [st[@"lastOK"] longValue];
		strftime(when, sizeof when, "%b %e, %H:%M", localtime(&t));
		return [r stringByAppendingFormat:@" \u00b7 checked %s", when];
	}
	return [r stringByAppendingString:@" \u00b7 not checked yet"];
}

#pragma mark sync

+ (NSArray<NSString *> *)photoIDsIn:(NSData *)data
{
	id list = nil;
	NSDictionary *d = data ? kind([NSJSONSerialization JSONObjectWithData:data options:0 error:NULL], [NSDictionary class]) : nil;

	if (d) {
		list = d[@"photos"];
	} else if (data) {      /* a server without manifest.php: the page carries the list */
		NSString *page = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
		NSRange a = page ? [page rangeOfString:@"photos:\\s*\\[" options:NSRegularExpressionSearch] : NSMakeRange(NSNotFound, 0);
		if (a.location != NSNotFound) {
			NSUInteger from = NSMaxRange(a) - 1;
			NSRange b = [page rangeOfString:@"]" options:0 range:NSMakeRange(from, page.length - from)];
			if (b.length) {
				NSString *j = [page substringWithRange:NSMakeRange(from, NSMaxRange(b) - from)];
				list = [NSJSONSerialization JSONObjectWithData:[j dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
			}
		}
	}
	if (!(list = kind(list, [NSArray class])))
		return nil;
	/* ids become file names */
	NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:
		@"0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ-_"].invertedSet;
	NSMutableOrderedSet *ids = [NSMutableOrderedSet new];
	for (id p in list) {
		NSString *i = kind([kind(p, [NSDictionary class]) objectForKey:@"id"], [NSString class]);
		if (i.length && i.length <= 100 && ![i rangeOfCharacterFromSet:bad].length)
			[ids addObject:i];
	}
	return ids.array;
}

static NSURL *endpoint(NSString *base, NSString *file, NSString *query)
{
	NSURLComponents *c = [NSURLComponents componentsWithString:base];
	NSString *p = c.path.length ? c.path : @"/";
	if (![p hasSuffix:@"/"])
		p = p.pathExtension.length ? [p stringByDeletingLastPathComponent] : p;
	if (![p hasSuffix:@"/"])
		p = [p stringByAppendingString:@"/"];
	c.path = [p stringByAppendingString:file];
	if (query)
		c.query = query;
	return c.URL;
}

- (NSData *)get:(NSURL *)url code:(NSInteger *)code error:(NSString **)error
{
	dispatch_semaphore_t sem = dispatch_semaphore_create(0);
	__block NSData *body = nil;
	__block NSInteger status = 0;
	__block NSError *failed = nil;

	[[_session dataTaskWithURL:url completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
		body = d;
		failed = e;
		if ([r isKindOfClass:[NSHTTPURLResponse class]])
			status = ((NSHTTPURLResponse *)r).statusCode;
		dispatch_semaphore_signal(sem);
	}] resume];
	dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
	*code = status;
	if (failed || status != 200) {
		*error = failed ? failed.localizedDescription : [NSString stringWithFormat:@"server answered %ld", (long)status];
		return nil;
	}
	return body;
}

static BOOL isImage(NSData *d)
{
	const unsigned char *b = d.bytes;
	NSUInteger n = d.length;
	if (n < 1000)
		return NO;
	if (b[0] == 0xff && b[1] == 0xd8) {     /* JPEG, whole: its end marker is near the end */
		for (NSUInteger i = n - 2; i > n - 64; i--)
			if (b[i] == 0xff && b[i + 1] == 0xd9)
				return YES;
		return NO;
	}
	return b[0] == 0x89 && b[1] == 'P' && b[2] == 'N' && b[3] == 'G';
}

- (void)changed
{
	dispatch_async(dispatch_get_main_queue(), ^{
		[[NSNotificationCenter defaultCenter] postNotificationName:StoreChanged object:self];
	});
}

- (void)deleteGone:(NSSet *)listed state:(NSMutableDictionary *)st cache:(NSString *)cache
{
	NSFileManager *fm = [NSFileManager defaultManager];
	NSArray *sizes = [fm contentsOfDirectoryAtPath:cache error:NULL];
	NSMutableSet *have = [NSMutableSet new];
	NSMutableDictionary *missing = [kind(st[@"missing"], [NSDictionary class]) mutableCopy] ?: [NSMutableDictionary new];
	double now = [NSDate date].timeIntervalSince1970, last = [st[@"lastCount"] doubleValue];
	BOOL count = now - last >= CHECK_SPACING || now < last;
	NSUInteger gone = 0;

	for (NSString *n in sizes)
		for (NSString *f in [self jpegsIn:[cache stringByAppendingPathComponent:n]])
			[have addObject:f.stringByDeletingPathExtension];
	for (NSString *i in missing.allKeys)
		if ([listed containsObject:i] || ![have containsObject:i])
			[missing removeObjectForKey:i];
	NSMutableSet *absent = [have mutableCopy];
	[absent minusSet:listed];
	int needed = absent.count * 2 > have.count ? GONE_CHECKS_MANY : GONE_CHECKS;
	for (NSString *i in absent) {
		int c = [missing[i] intValue] + (count ? 1 : 0);
		missing[i] = @(c);
		if (c < needed)
			continue;
		for (NSString *n in sizes)
			[fm removeItemAtPath:[NSString stringWithFormat:@"%@/%@/%@.jpg", cache, n, i] error:NULL];
		[missing removeObjectForKey:i];
		gone++;
	}
	if (count)
		st[@"lastCount"] = @(now);
	st[@"missing"] = missing;
	if (gone)
		[self log:[NSString stringWithFormat:@"removed %lu photos no longer on the server", (unsigned long)gone]];
}

/* The photos in ids that are not here yet, for one orientation.  Returns why it
   stopped early; photos the server could not give go into failed. */
- (NSString *)fetch:(NSArray *)ids of:(NSString *)sid url:(NSString *)url size:(CGSize)size failed:(NSMutableSet *)failed added:(NSUInteger *)added
{
	NSFileManager *fm = [NSFileManager defaultManager];
	NSString *dir = [[self cacheOf:sid] stringByAppendingPathComponent:sizeName(size)];

	[fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
	for (NSString *i in ids) {
		@autoreleasepool {
			NSString *file = [dir stringByAppendingFormat:@"/%@.jpg", i], *why = nil;
			NSInteger code = 0;
			if ([fm fileExistsAtPath:file])
				continue;
			if ([[fm attributesOfFileSystemForPath:_folder error:NULL][NSFileSystemFreeSize] unsignedLongLongValue] < KEEP_FREE)
				return @"the iPad is nearly full";
			NSString *q = [NSString stringWithFormat:@"asset=%@&width=%d&height=%d", i, (int)size.width, (int)size.height];
			NSData *d = [self get:endpoint(url, @"proxy.php", q) code:&code error:&why];
			if (d && isImage(d) && [d writeToFile:file atomically:YES]) {
				if (++*added == 1 || *added % 10 == 0)
					[self changed];
				continue;
			}
			[failed addObject:i];
			if (!code)      /* the network went away: the rest can wait */
				return why;
		}
	}
	return nil;
}

- (void)note:(NSString *)sid state:(NSDictionary *)st
{
	@synchronized (_state) {
		_state[sid] = st;
		[self write:_state to:@"state.json"];
	}
}

/* what the server has now; nil and an error when it did not say */
- (NSArray *)listOf:(NSString *)url error:(NSString **)error
{
	NSInteger code = 0;
	NSArray *ids = [Store photoIDsIn:[self get:endpoint(url, @"manifest.php", nil) code:&code error:error]];
	if (!ids && code) {     /* 0: no connection, the page will not load either */
		*error = nil;
		NSData *page = [self get:[NSURL URLWithString:url] code:&code error:error];
		ids = [Store photoIDsIn:page];
		if (page && !ids)
			*error = @"no photo list there";
	}
	if (ids && !ids.count)
		*error = @"the server lists no photos";
	return ids.count ? ids : nil;
}

/* All photos of all sources for both orientations: first the one in use, so that
   every album can be shown soon, then the other, so that a turn needs no server. */
- (BOOL)syncSources:(NSArray *)todo size:(CGSize)size
{
	NSMutableDictionary *lists = [NSMutableDictionary new], *errors = [NSMutableDictionary new], *failed = [NSMutableDictionary new];
	CGSize sizes[2] = {size, CGSizeMake(size.height, size.width)};
	NSUInteger added[todo.count + 1];
	BOOL ok = YES;

	for (int turn = 0; turn < 2; turn++)
		for (NSUInteger n = 0; n < todo.count; n++)
			@autoreleasepool {
				NSString *sid = todo[n][0], *url = todo[n][1], *error = nil;
				NSMutableDictionary *st;
				@synchronized (_state) { st = [_state[sid] mutableCopy] ?: [NSMutableDictionary new]; }
				if (!turn) {
					added[n] = 0;
					failed[sid] = [NSMutableSet new];
					NSArray *ids = [self listOf:url error:&error];
					if (ids) {
						error = nil;
						lists[sid] = ids;
						[self deleteGone:[NSSet setWithArray:ids] state:st cache:[self cacheOf:sid]];
						[st removeObjectForKey:@"error"];
						st[@"listed"] = @(ids.count);
						st[@"lastOK"] = @((long)time(NULL));
						[self note:sid state:st];
					}
				}
				if (lists[sid] && !errors[sid])
					error = [self fetch:lists[sid] of:sid url:url size:sizes[turn] failed:failed[sid] added:&added[n]];
				if (error)
					errors[sid] = error;
				if (!turn && !errors[sid])
					continue;
				NSUInteger bad = [failed[sid] count];
				if (!(error = errors[sid]) && bad)
					error = [NSString stringWithFormat:@"%lu photos failed, will retry", (unsigned long)bad];
				if (error) {
					ok = NO;
					st[@"error"] = error;
				} else {        /* iOS 9: no nil through [] */
					[st removeObjectForKey:@"error"];
				}
				[self note:sid state:st];
				if (turn)
					[self log:[NSString stringWithFormat:@"%@: %lu listed, %lu added%@%@", [NSURL URLWithString:url].host,
						   (unsigned long)[lists[sid] count], (unsigned long)added[n], error ? @", " : @"", error ?: @""]];
			}
	return ok;
}

- (void)syncForSize:(CGSize)size done:(void (^)(BOOL))done
{
	if (_syncing)
		return;
	_syncing = YES;
	NSMutableArray *todo = [NSMutableArray new];
	NSMutableSet *known = [NSMutableSet new];
	for (Source *s in _sources) {
		[known addObject:s.sid];
		if (s.enabled)
			[todo addObject:@[s.sid, s.url]];
	}
	dispatch_async(_queue, ^{
		NSFileManager *fm = [NSFileManager defaultManager];
		/* photos of sources that were deleted or given another address */
		for (NSString *sid in [fm contentsOfDirectoryAtPath:[self path:@"cache"] error:NULL])
			if (![known containsObject:sid])
				[fm removeItemAtPath:[self cacheOf:sid] error:NULL];
		@synchronized (self->_state) {
			for (NSString *sid in self->_state.allKeys)
				if (![known containsObject:sid])
					[self->_state removeObjectForKey:sid];
		}
		BOOL ok = [self syncSources:todo size:size];
		dispatch_async(dispatch_get_main_queue(), ^{
			self->_syncing = NO;
			[[NSNotificationCenter defaultCenter] postNotificationName:StoreChanged object:self];
			if (done)
				done(ok);
		});
	});
}
@end
