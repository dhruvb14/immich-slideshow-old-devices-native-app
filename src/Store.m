#import "Store.h"

NSString *const StoreChanged = @"StoreChanged";

/* A photo is deleted only after this many checks in a row did not list it: the
   server answers with a shorter list, not an error, when one album fails. */
#define GONE_CHECKS      3
#define GONE_CHECKS_MANY 24     /* when more than half would go at once */
#ifndef CHECK_SPACING
#define CHECK_SPACING    240    /* seconds between checks that count */
#endif
#define EMPTY            @"the server lists no photos"
#define KEEP_FREE        (500ULL << 20)  /* never fill the disk beyond this */
#define RESERVE          2147483648.0   /* what an automatic limit leaves */
#define TYPICAL          150000.0       /* bytes in a photo, until there are some to measure */

NSString *const ShowAll = @"all";

@implementation Source
@end
@implementation Mix
@end
@implementation Album
@end

/* no source has a slash in its id */
NSString *albumChoice(Source *source, Album *album) { return [source.sid stringByAppendingFormat:@"/%@", album.aid]; }

@implementation Store {
	/* @synchronized (_state) guards these */
	NSMutableDictionary *_state;    /* sid -> {listed, lastOK, error, missing, quota, cursor} */
	NSMutableDictionary<NSString *, NSMutableSet *> *_seen;         /* shown in this round, also when no longer here */
	NSString *_last;                /* the last one shown, as "sid/photo" */
	NSMutableDictionary<NSString *, NSNumber *> *_down;             /* uptime when it stopped answering */
	NSSet *_live;                   /* sources that are on */
	NSMutableDictionary<NSString *, NSArray<Album *> *> *_albums;   /* sid -> what its server offers */
	double _need, _room, _used;     /* bytes */
	BOOL _seenChanged;

	NSMutableDictionary<NSString *, NSMutableSet *> *_names;        /* "sid/WxH" -> ids on disk; guards itself */
	NSMutableDictionary *_lastLog;
	double _left;                   /* bytes this sync may still add; _queue only */
	BOOL _overflow, _guessed;
	dispatch_queue_t _queue;
	NSURLSession *_session;
	/* Settings that came over the network: what does not fit in one of these refuses
	   all.  In a file, the rest still counts. */
	NSSet *_strict;
	NSString *_wrong;
}

- (instancetype)initWithFolder:(NSString *)folder
{
	if (!(self = [super init]))
		return nil;
	_folder = [folder copy];
	_sources = [NSMutableArray new];
	_mixes = [NSMutableArray new];
	_names = [NSMutableDictionary new];
	_seen = [NSMutableDictionary new];
	_albums = [NSMutableDictionary new];
	_down = [NSMutableDictionary new];
	_lastLog = [NSMutableDictionary new];
	_queue = dispatch_queue_create("sync", DISPATCH_QUEUE_SERIAL);
	NSURLSessionConfiguration *c = [NSURLSessionConfiguration ephemeralSessionConfiguration];
	c.timeoutIntervalForRequest = 30;
	c.timeoutIntervalForResource = 90;
	c.URLCache = nil;
	_session = [NSURLSession sessionWithConfiguration:c];
	[[NSFileManager defaultManager] createDirectoryAtPath:[self path:@"cache"]
		withIntermediateDirectories:YES attributes:nil error:NULL];
	[self load];
	[self take:[self json:@"config.json"] ?: @{}];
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

- (void)wrong:(NSString *)setting why:(NSString *)why
{
	if (!_wrong && [_strict containsObject:setting])
		_wrong = [NSString stringWithFormat:@"%@: %@", setting, why];
}

static BOOL isBool(id v) { return [v isKindOfClass:[@YES class]]; }

- (double)num:(NSDictionary *)d key:(NSString *)k default:(double)def from:(double)lo to:(double)hi
{
	NSNumber *n = kind(d[k], [NSNumber class]);
	double v = n ? n.doubleValue : def;
	if (d[k] && (!n || isBool(n) || !(v >= lo && v <= hi)))
		[self wrong:k why:[NSString stringWithFormat:@"has to be a number from %.0f to %.0f", lo, hi]];
	return v < lo ? lo : v > hi ? hi : v;
}

- (int)whole:(NSDictionary *)d key:(NSString *)k default:(double)def from:(double)lo to:(double)hi
{
	double v = [self num:d key:k default:def from:lo to:hi];
	if (v != floor(v))
		[self wrong:k why:@"has to be a whole number"];
	return (int)v;
}

- (BOOL)flag:(NSString *)setting of:(NSDictionary *)d key:(NSString *)k default:(BOOL)def
{
	NSNumber *n = kind(d[k], [NSNumber class]);
	double v = n ? n.doubleValue : def;
	if (d[k] && (!n || (v != 0 && v != 1)))
		[self wrong:setting why:[NSString stringWithFormat:@"%@has to be true or false", [setting isEqual:k] ? @"" : [k stringByAppendingString:@" "]]];
	return v > 0;
}

/* the entries of sources or mixes */
- (NSArray<NSDictionary *> *)entries:(NSDictionary *)c of:(NSString *)setting keys:(NSArray *)keys
{
	NSMutableArray *a = [NSMutableArray new];
	if (c[setting] && !kind(c[setting], [NSArray class]))
		[self wrong:setting why:@"has to be a list"];
	for (id o in kind(c[setting], [NSArray class])) {
		NSDictionary *d = kind(o, [NSDictionary class]);
		if (!d || ![[NSSet setWithArray:d.allKeys] isSubsetOfSet:[NSSet setWithArray:keys]])
			[self wrong:setting why:[NSString stringWithFormat:@"each has to be {%@}", [keys componentsJoinedByString:@", "]]];
		if (d)
			[a addObject:d];
	}
	return a;
}

/* a name, or nil */
- (NSString *)name:(NSString *)setting of:(NSDictionary *)d
{
	NSString *n = kind(d[@"name"], [NSString class]);
	NSMutableCharacterSet *bad = [NSMutableCharacterSet characterSetWithRange:NSMakeRange(0, 32)];
	[bad addCharactersInRange:NSMakeRange(127, 1)];
	if (d[@"name"] && (!n.length || n.length > 200 || [n rangeOfCharacterFromSet:bad].length))
		[self wrong:setting why:@"a name has to be a text of 1 to 200 characters"];
	return n;
}

/* an album's: also "tag:Family", so any short text of one line */
static BOOL isAlbumID(id s)
{
	return kind(s, [NSString class]) && [s length] && [s length] <= 200
		&& ![s rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].length && ![s rangeOfCharacterFromSet:[NSCharacterSet newlineCharacterSet]].length;
}

static BOOL isID(NSString *s)
{
	NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:
		@"0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ-_"].invertedSet;
	return s.length && s.length <= 100 && ![s rangeOfCharacterFromSet:bad].length;
}

/* an id, or nil; had: those there already, a file written by hand may have others */
- (NSString *)idFor:(NSString *)setting of:(NSDictionary *)d used:(NSMutableSet *)used had:(NSSet *)had
{
	NSString *i = kind(d[@"id"], [NSString class]);
	if (d[@"id"] && (!i || [i isEqual:ShowAll] || !(isID(i) || [had containsObject:i])))
		[self wrong:setting why:@"an id has to be letters, digits, - and _"];
	if (i && [used containsObject:i])
		[self wrong:setting why:@"two have the same id"];
	if (i)
		[used addObject:i];
	return i;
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

/* A source as config.json has it: by id, or by name in a file written by hand */
- (Source *)sourceFor:(NSString *)idOrName
{
	Source *found = [self source:idOrName];
	for (Source *s in _sources)
		if (!found && [s.name isEqual:idOrName])
			found = s;
	return found;
}

- (void)load
{
	_state = [NSMutableDictionary new];
	NSDictionary *st = [self json:@"state.json"];
	for (NSString *k in st)
		if (kind(st[k], [NSDictionary class]))
			_state[k] = st[k];
	NSDictionary *seen = [self json:@"seen.json"];
	for (NSString *k in seen)
		if (kind(seen[k], [NSArray class]))
			_seen[k] = [NSMutableSet setWithArray:seen[k]];
	_last = kind(seen[@"/last"], [NSString class]);
	NSDictionary *albums = [self json:@"albums.json"];
	for (NSString *k in albums) {
		NSMutableArray *a = [NSMutableArray new];
		for (id o in kind(albums[k], [NSArray class])) {
			NSDictionary *d = kind(o, [NSDictionary class]);
			NSArray *photos = kind(d[@"photos"], [NSArray class]);
			Album *b = [Album new];
			b.aid = kind(d[@"id"], [NSString class]);
			b.name = kind(d[@"name"], [NSString class]);
			b.failed = [kind(d[@"failed"], [NSNumber class]) boolValue];
			b.photos = photos ? [NSSet setWithArray:photos] : nil;
			if (b.aid && b.name)
				[a addObject:b];
		}
		if (a.count)
			_albums[k] = a;
	}
}

/* call it with _state locked */
- (void)saveAlbums
{
	NSMutableDictionary *all = [NSMutableDictionary new];
	for (NSString *sid in _albums) {
		NSMutableArray *a = [NSMutableArray new];
		for (Album *b in _albums[sid]) {
			NSMutableDictionary *d = [@{@"id": b.aid, @"name": b.name, @"failed": @(b.failed)} mutableCopy];
			if (b.photos)
				d[@"photos"] = [b.photos.allObjects sortedArrayUsingSelector:@selector(compare:)];
			[a addObject:d];
		}
		all[sid] = a;
	}
	if (![all isEqual:[self json:@"albums.json"] ?: @{}])   /* flash wears out */
		[self write:all to:@"albums.json"];
}

- (NSString *)change:(NSDictionary *)some
{
	NSMutableDictionary *c = [self.settings mutableCopy], *was = [NSMutableDictionary new];
	for (Source *s in _sources)
		was[s.sid] = s.url;
	for (NSString *k in some)
		if (!c[k])
			return [@"there is no setting " stringByAppendingString:isID(k) && k.length <= 40 ? k : @"with that name"];
	[c addEntriesFromDictionary:some];
	_strict = [NSSet setWithArray:some.allKeys];
	[self take:c];
	_strict = nil;
	if (_wrong)
		return _wrong;
	for (Source *s in [_sources copy]) {
		NSString *old = was[s.sid], *url = s.url;
		if (old && ![old isEqual:url]) {        /* other photos: a cache of its own */
			s.url = old;
			[self moveSource:s to:url];
		}
	}
	if (some[@"show"])
		self.showNow = nil;
	[self save];
	return nil;
}

/* The id of a choice, by id, or by name in a file written by hand; nil when there is none.
   An album its server no longer offers keeps its place: it may come back. */
- (NSString *)choiceFor:(NSString *)idOrName
{
	Source *s = [self sourceFor:idOrName];
	NSUInteger slash = [idOrName rangeOfString:@"/"].location;
	if (s)
		return s.sid;
	if (idOrName && slash != NSNotFound && [self source:[idOrName substringToIndex:slash]])
		return idOrName;
	for (s in _sources)
		for (Album *a in [self albumsOf:s])
			if ([a.name isEqual:idOrName])
				return albumChoice(s, a);
	return nil;
}

/* Takes over settings as config.json has them; nothing, when one in _strict is wrong. */
- (void)take:(NSDictionary *)c
{
	NSArray *hadSources = [_sources copy], *hadMixes = [_mixes copy];
	NSString *hadDefault = _showDefault;
	NSMutableSet *used = [NSMutableSet new];
	NSSet *had = [NSSet setWithArray:[[hadSources valueForKey:@"sid"] arrayByAddingObjectsFromArray:[hadMixes valueForKey:@"mid"]]];
	BOOL fresh = NO;

	_wrong = nil;
	[_sources removeAllObjects];
	[_mixes removeAllObjects];
	for (NSDictionary *d in [self entries:c of:@"sources" keys:@[@"id", @"name", @"url", @"enabled", @"albumsOff"]]) {
		NSString *url = [Store cleanURL:kind(d[@"url"], [NSString class])];
		if (!url) {
			[self wrong:@"sources" why:@"each needs a url that begins with https:// or http://"];
			continue;
		}
		Source *s = [Source new];
		s.url = url;
		s.name = [self name:@"sources" of:d] ?: [NSURL URLWithString:url].host;
		s.sid = [self idFor:@"sources" of:d used:used had:had];
		if (!s.sid.length || [s.sid rangeOfString:@"/"].length || [s.sid hasPrefix:@"."]) {
			s.sid = [NSUUID UUID].UUIDString;
			fresh = YES;
		}
		s.enabled = [self flag:@"sources" of:d key:@"enabled" default:YES];
		NSMutableArray *off = [NSMutableArray new];
		if (d[@"albumsOff"] && !kind(d[@"albumsOff"], [NSArray class]))
			[self wrong:@"sources" why:@"albumsOff has to be a list of ids"];
		for (id i in kind(d[@"albumsOff"], [NSArray class])) {
			if (!isAlbumID(i))
				[self wrong:@"sources" why:@"albumsOff has to be a list of ids"];
			else if (![off containsObject:i])
				[off addObject:i];
		}
		s.albumsOff = off;
		[_sources addObject:s];
	}
	for (NSDictionary *d in [self entries:c of:@"mixes" keys:@[@"id", @"name", @"sources"]]) {
		Mix *m = [Mix new];
		m.mid = [self idFor:@"mixes" of:d used:used had:had];
		m.name = [self name:@"mixes" of:d] ?: @"Mix";
		NSMutableArray *sids = [NSMutableArray new];
		for (id i in kind(d[@"sources"], [NSArray class])) {
			NSString *sid = [self choiceFor:kind(i, [NSString class])];
			if (!sid)
				[self wrong:@"mixes" why:@"one names a source that is not there"];
			else if (![sids containsObject:sid])
				[sids addObject:sid];
		}
		m.sids = sids;
		if (!m.mid.length) {
			m.mid = [NSUUID UUID].UUIDString;
			fresh = YES;
		}
		if (sids.count)
			[_mixes addObject:m];
		else
			[self wrong:@"mixes" why:@"each needs at least one source"];
	}
	_showDefault = kind(c[@"show"], [NSString class]);
	if (!_showDefault) {
		if (c[@"show"])
			[self wrong:@"show" why:@"has to be the id or name of an album or mix, or all"];
		_showDefault = ShowAll;
	}
	if (![_showDefault isEqual:ShowAll] && ![self mix:_showDefault] && ![[self choiceFor:_showDefault] isEqual:_showDefault]) {
		NSString *named = [self choiceFor:_showDefault];
		for (Mix *m in _mixes)
			if (!named && [m.name isEqual:_showDefault])
				named = m.mid;
		if (!named)
			[self wrong:@"show" why:@"there is no such album or mix"];
		_showDefault = named ?: ShowAll;
		fresh = YES;
	}
	double seconds = [self num:c key:@"seconds" default:10 from:3 to:3600], fade = [self num:c key:@"fade" default:1 from:0 to:5];
	double limit = [self num:c key:@"limitMB" default:0 from:0 to:1e7], offline = [self num:c key:@"offlineMinutes" default:15 from:0 to:1440];
	int every = [self whole:c key:@"syncMinutes" default:15 from:5 to:1440];
	int from = [self whole:c key:@"nightStart" default:22 * 60 from:0 to:1439], to = [self whole:c key:@"nightEnd" default:7 * 60 from:0 to:1439];
	BOOL banner = [self flag:@"offlineBanner" of:c key:@"offlineBanner" default:YES];
	BOOL shuffle = [self flag:@"shuffle" of:c key:@"shuffle" default:YES], night = [self flag:@"night" of:c key:@"night" default:NO];
	if (_wrong) {           /* as if nothing had come */
		[_sources setArray:hadSources];
		[_mixes setArray:hadMixes];
		_showDefault = hadDefault;
		return;
	}
	_seconds = seconds;
	_fade = fade;
	_syncMinutes = every;
	_limitMB = limit;
	_offlineBanner = banner;
	_offlineMinutes = offline;
	_shuffle = shuffle;
	_night = night;
	_nightStart = from;
	_nightEnd = to;
	[self updateLive];
	if (fresh)
		[self save];
}

- (void)updateLive
{
	NSMutableSet *on = [NSMutableSet new];
	for (Source *s in _sources)
		if (s.enabled)
			[on addObject:s.sid];
	@synchronized (_state) { _live = on; }
}

- (BOOL)isLive:(NSString *)sid { @synchronized (_state) { return [_live containsObject:sid]; } }

- (NSDictionary *)settings
{
	NSMutableArray *a = [NSMutableArray new];
	for (Source *s in _sources) {
		NSMutableDictionary *d = [@{@"id": s.sid, @"name": s.name, @"url": s.url, @"enabled": @(s.enabled)} mutableCopy];
		if (s.albumsOff.count)
			d[@"albumsOff"] = s.albumsOff;
		[a addObject:d];
	}
	NSMutableArray *mixes = [NSMutableArray new];
	for (Mix *m in _mixes)
		[mixes addObject:@{@"id": m.mid, @"name": m.name, @"sources": m.sids}];
	return @{@"sources": a, @"mixes": mixes, @"show": _showDefault ?: ShowAll, @"seconds": @(_seconds), @"fade": @(_fade), @"syncMinutes": @(_syncMinutes),
		      @"shuffle": @(_shuffle), @"night": @(_night), @"nightStart": @(_nightStart),
		      @"nightEnd": @(_nightEnd), @"limitMB": @(_limitMB),
		      @"offlineBanner": @(_offlineBanner), @"offlineMinutes": @(_offlineMinutes)};
}

- (void)save
{
	[self updateLive];
	[self write:self.settings to:@"config.json"];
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

/* the source itself, or an album of it */
- (BOOL)choice:(NSString *)choice isOf:(NSString *)sid { return [choice isEqual:sid] || [choice hasPrefix:[sid stringByAppendingString:@"/"]]; }

- (void)removeSource:(Source *)source
{
	[_sources removeObject:source];
	for (Mix *m in [_mixes copy]) {
		NSMutableArray *s = [NSMutableArray new];
		for (NSString *i in m.sids)
			if (![self choice:i isOf:source.sid])
				[s addObject:i];
		m.sids = s;
		if (!s.count)
			[_mixes removeObject:m];
	}
}

- (void)purge:(Source *)source
{
	NSString *sid = source.sid;
	source.enabled = NO;
	[self save];
	dispatch_async(_queue, ^{
		[[NSFileManager defaultManager] removeItemAtPath:[self cacheOf:sid] error:NULL];
		[self forget:sid];
		@synchronized (self->_state) {
			NSMutableDictionary *st = [self->_state[sid] mutableCopy];
			[st removeObjectsForKeys:@[@"quota", @"cursor", @"missing"]];
			if (st)
				self->_state[sid] = st;
			[self->_seen removeObjectForKey:sid];
		}
		[self changed];
	});
}

- (void)moveSource:(Source *)source to:(NSString *)url
{
	if ([url isEqual:source.url])
		return;
	NSString *old = source.sid, *new = [NSUUID UUID].UUIDString;    /* other photos: a cache of its own */
	source.url = url;
	source.sid = new;
	for (Mix *m in _mixes) {
		NSMutableArray *s = [NSMutableArray new];
		for (NSString *i in m.sids)
			[s addObject:[self choice:i isOf:old] ? [new stringByAppendingString:[i substringFromIndex:old.length]] : i];
		m.sids = s;
	}
	if ([self choice:_showDefault isOf:old])
		self.showDefault = [new stringByAppendingString:[_showDefault substringFromIndex:old.length]];
	if ([self choice:_showNow isOf:old])
		self.showNow = [new stringByAppendingString:[_showNow substringFromIndex:old.length]];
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

- (NSArray<Album *> *)albumsOf:(Source *)source { @synchronized (_state) { return _albums[source.sid] ?: @[]; } }
- (BOOL)album:(Album *)album isOnIn:(Source *)source { return ![source.albumsOff containsObject:album.aid]; }
- (BOOL)listsAlbums:(Source *)source { return [self albumsOf:source].count > (source.albumsOff.count ? 0 : 1); }

- (NSString *)noteOf:(NSString *)choice
{
	for (Source *s in _sources)
		if ([choice isEqual:s.sid] && [self listsAlbums:s])
			return s.albumsOff.count ? @"Its albums that are on, new ones too" : @"All its albums, new ones too";
		else if ([choice isEqual:@"all"] && s.enabled && [self listsAlbums:s])
			return @"New albums too";
	return nil;
}

- (void)album:(Album *)album of:(Source *)source on:(BOOL)on
{
	NSMutableArray *off = [source.albumsOff ?: @[] mutableCopy];
	[off removeObject:album.aid];
	if (!on)
		[off addObject:album.aid];
	source.albumsOff = off;
}

- (NSString *)statusOf:(Album *)album in:(Source *)source
{
	if (![self album:album isOnIn:source])
		return @"Off";
	NSMutableSet *here = [self idsOf:source.sid];
	[here intersectSet:album.photos ?: [NSSet set]];
	return [NSString stringWithFormat:@"%lu photos%@", (unsigned long)here.count, album.failed ? @" \u00b7 the server cannot load it now" : @""];
}

/* a choice that means all of a source */
- (BOOL)choice:(NSString *)choice isAllOf:(Source *)s
{
	return [choice isEqual:ShowAll] || [choice isEqual:s.sid] || [[self mix:choice].sids containsObject:s.sid];
}

/* the albums of a source that a choice names, of those that are on */
- (NSArray<Album *> *)albumsIn:(NSString *)choice of:(Source *)s
{
	NSMutableArray *a = [NSMutableArray new];
	Mix *m = [self mix:choice];
	for (Album *b in [self albumsOf:s])
		if ([self album:b isOnIn:s] && ([choice isEqual:albumChoice(s, b)] || [m.sids containsObject:albumChoice(s, b)]))
			[a addObject:b];
	return a;
}

/* the sources behind a choice that are on; nil when there are none */
- (NSArray<Source *> *)sourcesOf:(NSString *)choice
{
	NSMutableArray *a = [NSMutableArray new];
	for (Source *s in _sources)
		if (s.enabled && ([self choice:choice isAllOf:s] || [self albumsIn:choice of:s].count))
			[a addObject:s];
	return a.count ? a : nil;
}

static NSSet *photosIn(NSArray<Album *> *albums)
{
	NSMutableSet *a = [NSMutableSet new];
	for (Album *b in albums)
		[a unionSet:b.photos ?: [NSSet set]];
	return a;
}

/* the photos that are only in albums this frame leaves out */
static NSSet *leftOut(NSArray<Album *> *albums, NSArray *off)
{
	NSPredicate *isOff = [NSPredicate predicateWithBlock:^BOOL(Album *b, id x) { return [off containsObject:b.aid]; }];
	if (!off.count)
		return [NSSet set];
	NSMutableSet *a = [photosIn([albums filteredArrayUsingPredicate:isOff]) mutableCopy];
	[a minusSet:photosIn([albums filteredArrayUsingPredicate:[NSCompoundPredicate notPredicateWithSubpredicate:isOff]])];
	return a;
}

/* the photos a choice means, of a source it is about; nil: all but those left out */
- (NSSet *)only:(NSString *)choice of:(Source *)s
{
	return [self choice:choice isAllOf:s] ? nil : photosIn([self albumsIn:choice of:s]);
}

/* takes the photos away that a choice does not mean */
- (void)narrow:(NSMutableSet *)ids to:(NSString *)choice of:(Source *)s
{
	NSSet *only = [self only:choice of:s];
	if (only)
		[ids intersectSet:only];
	else if (s.albumsOff.count)
		[ids minusSet:leftOut([self albumsOf:s], s.albumsOff)];
}

- (NSArray<NSString *> *)choices
{
	NSMutableArray *a = [NSMutableArray arrayWithObject:ShowAll];
	NSUInteger sources = [self sourcesOf:ShowAll].count;
	for (Source *s in _sources) {
		if (!s.enabled)
			continue;
		NSMutableArray *albums = [NSMutableArray new];
		if ([self listsAlbums:s])
			for (Album *b in [self albumsOf:s])
				if ([self album:b isOnIn:s])
					[albums addObject:albumChoice(s, b)];
		/* the source as a whole, unless "All albums" or its only album says the same */
		if (!albums.count || (sources > 1 && albums.count > 1) || [_showDefault isEqual:s.sid])
			[a addObject:s.sid];
		[a addObjectsFromArray:albums];
	}
	for (Mix *m in _mixes)
		if ([self sourcesOf:m.mid])
			[a addObject:m.mid];
	return a;
}

- (NSString *)nameOf:(NSString *)choice
{
	Source *whole = [self source:choice];
	if (whole) {            /* without a name of its own, the server's only album names it */
		NSArray<Album *> *a = [self albumsOf:whole];
		return a.count == 1 && [whole.name isEqual:[NSURL URLWithString:whole.url].host] ? a[0].name : whole.name;
	}
	for (Source *s in _sources)
		if ([self choice:choice isOf:s.sid])
			for (Album *b in [self albumsOf:s])
				if ([choice isEqual:albumChoice(s, b)])
					return b.name;
	return [self mix:choice].name ?: @"All albums";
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
			[a addObject:f.stringByDeletingPathExtension];
	return a;
}

/* ids on disk for one size, from memory: there can be tens of thousands */
- (NSSet *)names:(NSString *)sid size:(NSString *)size
{
	NSString *k = [sid stringByAppendingFormat:@"/%@", size];
	@synchronized (_names) {
		if (!_names[k])
			_names[k] = [NSMutableSet setWithArray:[self jpegsIn:[[self path:@"cache"] stringByAppendingPathComponent:k]]];
		return [_names[k] copy];
	}
}

- (NSUInteger)countOf:(NSString *)sid size:(NSString *)size
{
	NSString *k = [sid stringByAppendingFormat:@"/%@", size];
	@synchronized (_names) {
		if (_names[k])
			return _names[k].count;
	}
	return [self names:sid size:size].count;
}

- (void)forget:(NSString *)sid
{
	@synchronized (_names) {
		for (NSString *k in _names.allKeys)
			if (!sid || [k hasPrefix:[sid stringByAppendingString:@"/"]])
				[_names removeObjectForKey:k];
	}
}

- (NSArray *)sizesOf:(NSString *)sid
{
	return [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self cacheOf:sid] error:NULL] ?: @[];
}

- (NSMutableSet *)idsOf:(NSString *)sid
{
	NSMutableSet *all = [NSMutableSet new];
	for (NSString *n in [self sizesOf:sid])
		[all unionSet:[self names:sid size:n]];
	return all;
}

/* deletes one photo in all sizes; returns the bytes that frees */
- (double)delete:(NSString *)i of:(NSString *)sid
{
	double freed = 0;
	NSFileManager *fm = [NSFileManager defaultManager];
	for (NSString *n in [self sizesOf:sid]) {
		NSString *p = [NSString stringWithFormat:@"%@/%@/%@.jpg", [self cacheOf:sid], n, i];
		freed += [fm attributesOfItemAtPath:p error:NULL].fileSize;
		[fm removeItemAtPath:p error:NULL];
		@synchronized (_names) { [_names[[sid stringByAppendingFormat:@"/%@", n]] removeObject:i]; }
	}
	return freed;
}

- (void)drop:(NSString *)path
{
	NSArray *p = path.pathComponents;
	[[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
	if (p.count > 3)
		@synchronized (_names) {
			[_names[[NSString stringWithFormat:@"%@/%@", p[p.count - 3], p[p.count - 2]]] removeObject:path.lastPathComponent.stringByDeletingPathExtension];
		}
}

/* "sid/photo", the same for both orientations */
static NSString *key(NSString *path)
{
	NSArray *p = path.pathComponents;
	return p.count < 4 ? nil : [p[p.count - 3] stringByAppendingFormat:@"/%@", path.lastPathComponent.stringByDeletingPathExtension];
}

- (void)shown:(NSString *)path
{
	NSString *k = key(path), *sid = k.stringByDeletingLastPathComponent;
	if (!k)
		return;
	@synchronized (_state) {
		if (!_seen[sid])
			_seen[sid] = [NSMutableSet new];
		[_seen[sid] addObject:k.lastPathComponent];
		_last = k;
		_seenChanged = YES;
	}
}

- (BOOL)wantsMore
{
	NSString *showing = self.showing;
	NSArray *sources = [self sourcesOf:showing];
	@synchronized (_state) {
		for (Source *s in sources) {
			NSUInteger q = [_state[s.sid][@"quota"] unsignedIntegerValue];
			if (!q)
				continue;
			NSSet *only = [self only:showing of:s];
			NSMutableSet *seen = [_seen[s.sid] mutableCopy] ?: [NSMutableSet new], *have = [self idsOf:s.sid];
			[self narrow:seen to:showing of:s];
			[self narrow:have to:showing of:s];
			NSUInteger all = have.count, n = seen.count, listed = only ? only.count : [_state[s.sid][@"listed"] unsignedIntegerValue];
			/* an album just picked, of which little is here */
			if (only && all * 4 < MIN(q, listed) && !_down[s.sid])
				return YES;
			if (n * 4 < MAX(q, 4u) || n >= listed)
				continue;
			[have intersectSet:seen];
			/* and some are neither here nor shown */
			if (have.count * 4 >= MAX(q, 4u) && all + n - have.count < listed)
				return YES;
		}
	}
	return NO;
}

/* ids in order, beginning after the cursor: with a quota the oldest come first */
static NSArray *after(NSString *cursor, NSArray *ids)
{
	NSArray *a = [ids sortedArrayUsingSelector:@selector(compare:)];
	if (!cursor)
		return a;
	NSUInteger n = 0;
	while (n < a.count && [a[n] compare:cursor] <= 0)
		n++;
	return [[a subarrayWithRange:NSMakeRange(n, a.count - n)] arrayByAddingObjectsFromArray:[a subarrayWithRange:NSMakeRange(0, n)]];
}

/* which orientation's photos to use: just turned, all of the other one's until half
   of this one's are here */
- (NSString *)bestSize:(CGSize)size of:(NSString *)sid
{
	NSString *n = sizeName(size), *turned = sizeName(CGSizeMake(size.height, size.width));
	return [self countOf:sid size:n] * 2 < [self countOf:sid size:turned] ? turned : n;
}

- (NSUInteger)countForSize:(CGSize)size
{
	NSUInteger c = 0;
	NSString *showing = self.showing;
	for (Source *s in [self sourcesOf:showing]) {
		NSString *n = [self bestSize:size of:s.sid];
		if (!s.albumsOff.count && [self choice:showing isAllOf:s]) {
			c += [self countOf:s.sid size:n];
			continue;
		}
		NSMutableSet *ids = [[self names:s.sid size:n] mutableCopy];
		[self narrow:ids to:showing of:s];
		c += ids.count;
	}
	return c;
}

- (NSArray<NSString *> *)photosForSize:(CGSize)size
{
	NSMutableArray *a = [self unseenForSize:size];
	if (!a.count) {
		@synchronized (_state) {
			for (Source *s in [self sourcesOf:self.showing])
				if (_seen[s.sid]) {
					NSSet *only = [self only:self.showing of:s];
					if (only)       /* the round of its other albums goes on */
						[_seen[s.sid] minusSet:only];
					else
						[_seen removeObjectForKey:s.sid];
					_seenChanged = YES;
				}
		}
		a = [self unseenForSize:size];
	}
	if (_shuffle)
		for (NSUInteger i = a.count; i > 1; i--)
			[a exchangeObjectAtIndex:i - 1 withObjectAtIndex:arc4random_uniform((unsigned)i)];
	if (a.count > 1 && [key(a[0]) isEqual:_last])
		[a exchangeObjectAtIndex:0 withObjectAtIndex:a.count - 1];
	return a;
}

- (NSMutableArray *)unseenForSize:(CGSize)size
{
	NSMutableArray *a = [NSMutableArray new];
	NSString *showing = self.showing;
	for (Source *s in [self sourcesOf:showing]) {
		NSString *n = [self bestSize:size of:s.sid], *cursor = nil;
		NSString *dir = [[self cacheOf:s.sid] stringByAppendingPathComponent:n];
		NSMutableSet *all = [[self names:s.sid size:n] mutableCopy];
		[self narrow:all to:showing of:s];
		@synchronized (_state) {
			if (_state[s.sid][@"quota"])
				cursor = _state[s.sid][@"cursor"];
			[all minusSet:_seen[s.sid] ?: [NSSet set]];
		}
		for (NSString *i in _shuffle ? all.allObjects : after(cursor, all.allObjects))
			[a addObject:[dir stringByAppendingFormat:@"/%@.jpg", i]];
	}
	return a;
}

- (NSString *)statusOf:(Source *)source
{
	NSDictionary *st;
	@synchronized (_state) { st = [_state[source.sid] copy]; }
	NSUInteger files = 0, photos = 0, listed = [st[@"listed"] unsignedIntegerValue];
	NSNumber *quota = st[@"quota"];
	for (NSString *n in [self sizesOf:source.sid]) {
		NSUInteger c = [self countOf:source.sid size:n];
		files += c;
		photos = MAX(photos, c);
	}
	if (!source.enabled)
		return photos ? [NSString stringWithFormat:@"Off \u00b7 %lu photos kept", (unsigned long)photos] : @"Off";
	NSUInteger all = (quota ? quota.unsignedIntegerValue : listed) * 2;     /* two orientations */
	NSString *r = quota ? [NSString stringWithFormat:@"%lu of %lu photos here", (unsigned long)photos, (unsigned long)listed]
			    : [NSString stringWithFormat:@"%lu photos on this iPad", (unsigned long)photos];
	if (_syncing && !st[@"error"] && files < all - (quota ? all / 20 : 0))
		return [r stringByAppendingFormat:@" \u00b7 downloading, %lu%%", (unsigned long)(files * 100 / all)];
	if (st[@"error"])
		return [r stringByAppendingFormat:@" \u00b7 %@", st[@"error"]];
	if (quota)
		return [r stringByAppendingString:@" \u00b7 streaming ahead"];
	if (st[@"lastOK"]) {
		char when[32];
		time_t t = [st[@"lastOK"] longValue];
		strftime(when, sizeof when, "%b %e, %H:%M", localtime(&t));
#ifdef SCREENS
		strcpy(when, "Jan 1, 12:00");  /* pictures must not change with the clock */
#endif
		return [r stringByAppendingFormat:@" \u00b7 checked %s", when];
	}
	return [r stringByAppendingString:@" \u00b7 not checked yet"];
}

/* the time in seconds; null for 0 */
id iso(double t)
{
	char b[32];
	time_t s = (time_t)t;
	struct tm tm;
	if (t <= 0)
		return [NSNull null];
	strftime(b, sizeof b, "%Y-%m-%dT%H:%M:%SZ", gmtime_r(&s, &tm));
	return @(b);
}

- (NSArray *)sourceStates
{
	NSMutableArray *a = [NSMutableArray new];
	for (Source *s in _sources) {
		NSUInteger photos = 0;
		for (NSString *n in [self sizesOf:s.sid])
			photos = MAX(photos, [self countOf:s.sid size:n]);
		NSMutableArray *albums = [NSMutableArray new];
		NSSet *all = [self idsOf:s.sid];
		for (Album *b in [self albumsOf:s]) {
			NSMutableSet *here = [all mutableCopy];
			[here intersectSet:b.photos ?: [NSSet set]];
			[albums addObject:@{@"id": albumChoice(s, b), @"name": b.name, @"enabled": [self album:b isOnIn:s] ? @YES : @NO,
					    @"photos": @(here.count), @"failed": b.failed ? @YES : @NO}];
		}
		@synchronized (_state) {
			NSDictionary *st = _state[s.sid];
			[a addObject:@{@"id": s.sid, @"name": s.name, @"enabled": s.enabled ? @YES : @NO, @"photos": @(photos),
				       @"listed": st[@"listed"] ?: [NSNull null], @"checked": iso([st[@"lastOK"] doubleValue]),
				       @"error": st[@"error"] ?: [NSNull null], @"offline": _down[s.sid] ? @YES : @NO, @"albums": albums}];
		}
	}
	return a;
}

- (NSDictionary *)storageState
{
	BOOL streaming = self.streaming;
	@synchronized (_state) {        /* bytes; null: not measured yet */
		return @{@"used": _room ? @(floor(_used)) : [NSNull null], @"limit": _room ? @(floor(_room)) : [NSNull null],
			 @"streaming": streaming ? @YES : @NO};
	}
}

#pragma mark storage

static NSString *bytes(double b)
{
	return b >= 1e9 ? [NSString stringWithFormat:@"%.1f GB", b / 1e9] : [NSString stringWithFormat:@"%.0f MB", b / 1e6];
}

- (BOOL)streaming
{
	@synchronized (_state) {
		for (NSString *sid in _live)
			if (_state[sid][@"quota"])
				return YES;
	}
	return NO;
}

- (NSString *)storageText
{
	@synchronized (_state) {
		return _room ? [NSString stringWithFormat:@"%@ used of %@", bytes(_used), bytes(_room)] : @"Not measured yet";
	}
}

- (NSString *)streamingText
{
	if (!self.streaming)
		return nil;
	@synchronized (_state) {
		return [NSString stringWithFormat:@"Your albums need about %@, which is more than fits. The frame streams ahead: it keeps an equal part of every album and swaps photos it has shown for new ones. To keep whole albums, raise the limit, or tap a source to remove its photos.", _need ? bytes(_need) : @"more space"];
	}
}

/* average size of a saved photo of one source, from a sample */
- (double)averageOf:(NSString *)sid
{
	double sum = 0;
	int n = 0;
	for (NSString *size in [self sizesOf:sid]) {
		NSArray *ids = [self names:sid size:size].allObjects;
		for (NSUInteger i = 0; i < ids.count; i += MAX(1u, ids.count / 50), n++)
			sum += [[NSFileManager defaultManager] attributesOfItemAtPath:
				[NSString stringWithFormat:@"%@/%@/%@.jpg", [self cacheOf:sid], size, ids[i]] error:NULL].fileSize;
	}
	if (sum)
		return sum / n;
	_guessed = YES;
	return TYPICAL;
}

/* Decides who may keep how much: sets or clears every source's quota. */
- (void)plan:(NSArray *)todo limit:(double)limit
{
	NSMutableDictionary *avg = [NSMutableDictionary new], *need = [NSMutableDictionary new];
	NSMutableSet *on = [NSMutableSet new];
	double used = 0, off = 0, total = 0, least = 0;
	NSString *cache = [self path:@"cache"];

	_guessed = NO;
	for (NSArray *t in todo)
		[on addObject:t[0]];
	for (NSString *sid in [on setByAddingObjectsFromArray:[[NSFileManager defaultManager] contentsOfDirectoryAtPath:cache error:NULL] ?: @[]]) {
		double a = [self averageOf:sid], files = 0;
		for (NSString *n in [self sizesOf:sid])
			files += [self countOf:sid size:n];
		used += files * a;
		if (![on containsObject:sid]) {
			off += files * a;
			continue;
		}
		avg[sid] = @(a);
		@synchronized (_state) { need[sid] = @(MAX([_state[sid][@"listed"] doubleValue] * 2, files) * a); }
		total += [need[sid] doubleValue];
	}
	double free = [[[NSFileManager defaultManager] attributesOfFileSystemForPath:_folder error:NULL][NSFileSystemFreeSize] doubleValue];
	double room = MAX(0, used + free - RESERVE);
	if (limit > 0)
		room = MIN(room, limit);
	/* a frame with nothing to show helps nobody */
	int few = limit > 0 && limit < 1e8 ? 1 : 20;
	BOOL stream = total > (self.streaming ? 0.9 : 1) * (room - off);        /* not to and fro */
	double share = MAX(0, room - off);
	NSUInteger n = need.count;

	for (NSString *sid in [need keysSortedByValueUsingSelector:@selector(compare:)]) {
		double part = share / n--, want = [need[sid] doubleValue], one = 2 * [avg[sid] doubleValue];
		@synchronized (_state) {
			NSMutableDictionary *st = [_state[sid] mutableCopy] ?: [NSMutableDictionary new];
			if (stream && want > part && want > few * one) {
				st[@"quota"] = @((long)MAX(few, floor(part / one)));
				want = [st[@"quota"] doubleValue] * one;
			} else {
				[st removeObjectsForKeys:@[@"quota", @"cursor"]];
			}
			_state[sid] = st;
		}
		least += want;
		share = MAX(0, share - want);
	}
	_left = MAX(room - used, least + off - used);
	_overflow = NO;
	@synchronized (_state) {
		_need = total + off;
		_room = room;
		_used = used;
	}
}

/* With a quota: which photos to have next, none twice in a round, and in old those
   that were shown and can go, one for each new one.  Without: all.  When only some
   albums of the source are showing, they are what comes, and the others can go. */
- (NSArray *)choose:(NSArray *)ids of:(NSString *)sid only:(NSSet *)only without:(NSSet *)out fresh:(NSMutableSet *)fresh old:(NSMutableArray *)old
{
	NSMutableDictionary *st;
	NSMutableSet *have = [self idsOf:sid], *seen, *skip;
	@synchronized (_state) {
		st = [_state[sid] mutableCopy];
		seen = [_seen[sid] mutableCopy] ?: [NSMutableSet new];
	}
	if (!st[@"quota"])
		return ids ?: @[];
	NSUInteger quota = [st[@"quota"] unsignedIntegerValue];
	NSString *cursor = st[@"cursor"];
	skip = [seen mutableCopy];
	[seen intersectSet:have];
	NSMutableSet *unseen = [have mutableCopy], *idle = [have mutableCopy];
	NSArray *wanted = only ? [ids filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF IN %@", only]] : nil;
	if (wanted.count) {
		ids = wanted;
		[idle minusSet:only];
	} else {
		[idle intersectSet:out];
	}
	[seen minusSet:idle];
	[unseen minusSet:seen];
	[unseen minusSet:idle];
	NSArray *keep = after(cursor, unseen.allObjects);

	[old addObjectsFromArray:after(cursor, idle.allObjects)];
	[old addObjectsFromArray:after(cursor, seen.allObjects)];
	/* over the quota, a little is fine: what was shown goes first, then the last to come */
	if (have.count > quota + quota / 20) {
		while (old.count && have.count > quota) {
			_left += [self delete:old[0] of:sid];
			[have removeObject:old[0]];
			[old removeObjectAtIndex:0];
		}
		if (keep.count > quota) {
			for (NSUInteger n = quota; n < keep.count; n++)
				_left += [self delete:keep[n] of:sid];
			keep = [keep subarrayWithRange:NSMakeRange(0, quota)];
			cursor = keep.lastObject;
			@synchronized (_state) {
				st[@"cursor"] = cursor;
				_state[sid] = st;
			}
		}
		have = [self idsOf:sid];
	}
	[skip unionSet:have];
	NSMutableArray *next = [keep mutableCopy];
	for (NSString *i in after(cursor, ids ?: @[])) {
		if (next.count >= quota)
			break;
		if ([skip containsObject:i])
			continue;
		[next addObject:i];
		[fresh addObject:i];
	}
	/* photos no longer listed count as kept, but cannot be fetched */
	NSSet *listed = [NSSet setWithArray:ids ?: @[]];
	return [next filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF IN %@", listed]];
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

#pragma mark offline

- (void)answered:(BOOL)yes source:(NSString *)sid
{
	@synchronized (_state) {
		if (yes)
			[_down removeObjectForKey:sid];
		else if (!_down[sid])
			_down[sid] = @([NSProcessInfo processInfo].systemUptime);       /* the clock can jump */
	}
}

- (NSString *)offlineText
{
	NSMutableArray *names = [NSMutableArray new];
	NSUInteger on = 0;
	double now = [NSProcessInfo processInfo].systemUptime;
	if (!_offlineBanner)
		return nil;
	for (Source *s in _sources) {
		on += s.enabled;
		@synchronized (_state) {
			if (s.enabled && _down[s.sid] && now - _down[s.sid].doubleValue >= _offlineMinutes * 60)
				[names addObject:s.name];
		}
	}
	if (!names.count)
		return nil;
	return names.count == on ? @"Server offline" : [@"Server offline: " stringByAppendingString:[names componentsJoinedByString:@", "]];
}

- (void)probe:(void (^)(void))lost
{
	NSMutableArray *ask = [NSMutableArray new];
	for (Source *s in _sources)
		@synchronized (_state) {
			if (s.enabled && !_down[s.sid])
				[ask addObject:@[s.sid, s.url]];
		}
	dispatch_async(dispatch_get_global_queue(0, 0), ^{
		BOOL any = NO;
		for (NSArray *a in ask) {
			NSInteger code = 0;
			NSString *error = nil;
			/* proxy.php without a photo: a short "bad request" from a server that is up */
			[self get:endpoint(a[1], @"proxy.php", nil) code:&code error:&error];
			if (!code || code == 404 || code >= 500) {
				[self answered:NO source:a[0]];
				any = YES;
			}
		}
		if (any)
			dispatch_async(dispatch_get_main_queue(), lost);
	});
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

+ (NSArray<Album *> *)albumsIn:(NSData *)data
{
	NSDictionary *d = data ? kind([NSJSONSerialization JSONObjectWithData:data options:0 error:NULL], [NSDictionary class]) : nil;
	NSMutableArray *all = [NSMutableArray new];
	NSMutableDictionary<NSString *, NSMutableSet *> *in = [NSMutableDictionary new];
	NSSet *good = [NSSet setWithArray:[self photoIDsIn:data] ?: @[]];

	for (id o in kind(d[@"albums"], [NSArray class])) {
		NSDictionary *a = kind(o, [NSDictionary class]);
		NSString *i = kind(a[@"id"], [NSString class]), *name = kind(a[@"name"], [NSString class]);
		if (!isAlbumID(i) || in[i])
			continue;
		Album *b = [Album new];
		b.aid = i;
		b.name = isAlbumID(name) ? name : i;    /* the same is asked of a name */
		b.failed = [kind(a[@"error"], [NSNumber class]) boolValue];
		in[i] = [NSMutableSet new];
		[all addObject:b];
	}
	for (id p in all.count ? kind(d[@"photos"], [NSArray class]) : nil) {
		NSString *i = kind([kind(p, [NSDictionary class]) objectForKey:@"id"], [NSString class]);
		for (id a in [good containsObject:i ?: @""] ? kind(p[@"albums"], [NSArray class]) : nil)
			[in[kind(a, [NSString class]) ?: @""] addObject:i];
	}
	for (Album *b in all)
		b.photos = b.failed ? nil : in[b.aid];
	return all.count ? all : nil;
}

/* Takes over what a server says about its albums.  One it could not load keeps the
   photos it had.  Returns those of albums that it no longer offers. */
- (NSSet *)take:(NSArray<Album *> *)albums of:(NSString *)sid
{
	@synchronized (_state) {
		NSArray<Album *> *old = _albums[sid];
		NSMutableArray *gone = [NSMutableArray new];
		for (Album *was in old) {
			Album *is = nil;
			for (Album *b in albums)
				if ([b.aid isEqual:was.aid])
					is = b;
			if (!is && albums)
				[gone addObject:was];
			if (is.failed) {
				is.photos = was.photos;
				if ([is.name isEqual:is.aid])
					is.name = was.name;
			}
		}
		if (albums)
			_albums[sid] = albums;
		else
			[_albums removeObjectForKey:sid];
		[self saveAlbums];
		NSMutableSet *photos = [photosIn(gone) mutableCopy];
		[photos minusSet:photosIn(albums)];
		return photos;
	}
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

/* sure: photos that are meant to go, however many they are */
- (void)deleteGone:(NSSet *)listed sure:(NSSet *)sure of:(NSString *)sid state:(NSMutableDictionary *)st
{
	NSMutableSet *have = [self idsOf:sid];
	NSMutableDictionary *missing = [kind(st[@"missing"], [NSDictionary class]) mutableCopy] ?: [NSMutableDictionary new];
	double now = [NSDate date].timeIntervalSince1970, last = [st[@"lastCount"] doubleValue];
	BOOL count = now - last >= CHECK_SPACING || now < last;
	NSUInteger gone = 0;

	for (NSString *i in missing.allKeys)
		if ([listed containsObject:i] || ![have containsObject:i])
			[missing removeObjectForKey:i];
	NSMutableSet *absent = [have mutableCopy];
	[absent minusSet:listed];
	int needed = absent.count * 2 > have.count ? GONE_CHECKS_MANY : GONE_CHECKS;
	for (NSString *i in absent) {
		int c = [missing[i] intValue] + (count ? 1 : 0);
		if (count && [sure containsObject:i])   /* as if the first checks were behind it */
			c = MAX(c, needed - GONE_CHECKS + 1);
		missing[i] = @(c);
		if (c < needed)
			continue;
		[self delete:i of:sid];
		@synchronized (_state) { [_seen[sid] removeObject:i]; }
		[missing removeObjectForKey:i];
		gone++;
	}
	if (count)
		st[@"lastCount"] = @(now);
	st[@"missing"] = missing;
	if (gone)
		[self log:[NSString stringWithFormat:@"removed %lu photos no longer on the server", (unsigned long)gone]];
}

/* The photos in ids that are not here yet, for one orientation.  A new one (in
   fresh) takes the place of one in old.  Returns why it stopped early; photos the
   server could not give go into failed. */
- (NSString *)fetch:(NSArray *)ids of:(NSString *)sid url:(NSString *)url size:(CGSize)size fresh:(NSSet *)fresh old:(NSMutableArray *)old
	     failed:(NSMutableSet *)failed added:(NSUInteger *)added cursor:(NSString **)cursor
{
	NSFileManager *fm = [NSFileManager defaultManager];
	NSString *name = sizeName(size), *dir = [[self cacheOf:sid] stringByAppendingPathComponent:name];
	NSSet *here = [self names:sid size:name];

	[fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
	for (NSString *i in ids) {
		if ([here containsObject:i])
			continue;
		@autoreleasepool {
			NSString *file = [dir stringByAppendingFormat:@"/%@.jpg", i], *why = nil;
			NSInteger code = 0;
			if (_overflow || ![self isLive:sid])
				return nil;
			if ([[fm attributesOfFileSystemForPath:_folder error:NULL][NSFileSystemFreeSize] unsignedLongLongValue] < KEEP_FREE)
				return @"the iPad is nearly full";
			NSString *q = [NSString stringWithFormat:@"asset=%@&width=%d&height=%d", i, (int)size.width, (int)size.height];
			NSData *d = [self get:endpoint(url, @"proxy.php", q) code:&code error:&why];
			if (!d && !code) {      /* the network went away: the rest can wait */
				[failed addObject:i];
				return why;
			}
			if (cursor && [fresh containsObject:i])
				*cursor = i;
			if (!d || !isImage(d)) {
				[failed addObject:i];
				continue;
			}
			if (cursor && [fresh containsObject:i] && old.count) {
				_left += [self delete:old[0] of:sid];
				[old removeObjectAtIndex:0];
			}
			if (d.length > _left + _room * 0.03) {  /* larger than thought: plan again */
				_overflow = YES;
				return nil;
			}
			if (![d writeToFile:file atomically:YES]) {
				[failed addObject:i];
				continue;
			}
			_left -= d.length;
			@synchronized (_names) { [_names[[sid stringByAppendingFormat:@"/%@", name]] addObject:i]; }
			if (++*added == 1 || *added % 10 == 0)
				[self changed];
		}
	}
	return nil;
}

/* changes some of what is kept about a source; nil values are taken out */
- (void)note:(NSString *)sid set:(void (^)(NSMutableDictionary *st))change
{
	@synchronized (_state) {
		NSMutableDictionary *st = [_state[sid] mutableCopy] ?: [NSMutableDictionary new];
		change(st);
		_state[sid] = st;
		[self write:_state to:@"state.json"];
	}
}

/* what the server has now; nil and an error when it did not say */
- (NSArray *)listOf:(NSString *)url albums:(NSArray<Album *> **)albums error:(NSString **)error
{
	NSInteger code = 0;
	NSData *manifest = [self get:endpoint(url, @"manifest.php", nil) code:&code error:error];
	NSArray *ids = [Store photoIDsIn:manifest];
	*albums = [Store albumsIn:manifest];
	if (!ids && code) {     /* 0: no connection, the page will not load either */
		*error = nil;
		NSData *page = [self get:[NSURL URLWithString:url] code:&code error:error];
		ids = [Store photoIDsIn:page];
		if (page && !ids)
			*error = @"no photo list there";
	}
	if (ids && !ids.count)
		*error = EMPTY;
	return ids.count ? ids : nil;
}

/* nil for no albums */
- (NSSet *)photosOf:(NSArray *)aids in:(NSString *)sid
{
	@synchronized (_state) {
		return aids.count ? photosIn([_albums[sid] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"aid IN %@", aids]]) : nil;
	}
}

/* All photos of all sources, or as many as fit, for both orientations: first the
   one in use, so that every album can be shown soon, then the other, so that a
   turn needs no server. */
- (BOOL)syncSources:(NSArray *)todo size:(CGSize)size limit:(double)limit
{
	NSMutableDictionary *partly = [NSMutableDictionary new], *without = [NSMutableDictionary new];
	NSMutableDictionary *lists = [NSMutableDictionary new], *errors = [NSMutableDictionary new], *failed = [NSMutableDictionary new];
	CGSize sizes[2] = {size, CGSizeMake(size.height, size.width)};
	NSUInteger added[todo.count + 1];
	BOOL ok = YES;

	for (NSUInteger n = 0; n < todo.count; n++)
		@autoreleasepool {
			NSString *sid = todo[n][0], *error = nil;
			NSArray<Album *> *albums = nil;
			NSArray *ids = [self listOf:todo[n][1] albums:&albums error:&error], *off = todo[n][2];
			added[n] = 0;
			failed[sid] = [NSMutableSet new];
			[self answered:ids || [error isEqual:EMPTY] source:sid];
			if (!ids) {
				errors[sid] = error ?: @"no answer";
				continue;
			}
			NSMutableSet *sure = [[self take:albums of:sid] mutableCopy];
			NSSet *out = without[sid] = leftOut(albums, off);
			NSMutableSet *listed = [NSMutableSet setWithArray:ids];
			NSMutableArray *bad = [NSMutableArray new];
			BOOL unknown = NO;
			ids = [ids filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"NOT (SELF IN %@)", out]];
			[sure unionSet:out];
			for (Album *b in albums)
				if (b.failed && ![off containsObject:b.aid]) {
					[bad addObject:b.name];
					[listed unionSet:b.photos ?: [NSSet set]];
					unknown |= !b.photos;
				}
			[listed minusSet:out];
			if (bad.count)
				partly[sid] = [NSString stringWithFormat:@"the server cannot load %@ now", [bad componentsJoinedByString:@", "]];
			lists[sid] = ids;
			[self note:sid set:^(NSMutableDictionary *st) {
				if (!unknown)   /* those not listed may be of the album that failed */
					[self deleteGone:listed sure:sure of:sid state:st];
				[st removeObjectForKey:@"error"];
				st[@"listed"] = @(ids.count);
				st[@"lastOK"] = @((long)time(NULL));
			}];
		}
	for (int round = 0; round < 3; round++) {
		NSMutableDictionary *next = [NSMutableDictionary new], *fresh = [NSMutableDictionary new], *old = [NSMutableDictionary new];
		[self plan:todo limit:limit];
		for (NSArray *t in todo) {
			fresh[t[0]] = [NSMutableSet new];
			old[t[0]] = [NSMutableArray new];
			next[t[0]] = [self choose:lists[t[0]] of:t[0] only:[self photosOf:t[3] in:t[0]] without:without[t[0]] ?: [NSSet set] fresh:fresh[t[0]] old:old[t[0]]];
		}
		[self changed];
		for (int turn = 0; turn < 2; turn++)
			for (NSUInteger n = 0; n < todo.count; n++)
				@autoreleasepool {
					NSString *sid = todo[n][0], *cursor = nil;
					if (!lists[sid] || errors[sid])
						continue;
					NSString *error = [self fetch:next[sid] of:sid url:todo[n][1] size:sizes[turn] fresh:fresh[sid] old:old[sid]
							       failed:failed[sid] added:&added[n] cursor:turn ? NULL : &cursor];
					if (error)
						errors[sid] = error;
					if (cursor)
						[self note:sid set:^(NSMutableDictionary *st) {
							if (st[@"quota"])
								st[@"cursor"] = cursor;
						}];
				}
		if (!_overflow && !(_guessed && self.streaming))      /* sizes are known now: plan again */
			break;
	}
	for (NSUInteger n = 0; n < todo.count; n++) {
		NSString *sid = todo[n][0], *error = errors[sid];
		NSUInteger bad = [failed[sid] count];
		if (!error && bad)
			error = [NSString stringWithFormat:@"%lu photos failed, will retry", (unsigned long)bad];
		if (error)
			ok = NO;
		else            /* no reason to ask again sooner: the server answers */
			error = partly[sid];
		[self note:sid set:^(NSMutableDictionary *st) {
			if (error)
				st[@"error"] = error;
			else            /* iOS 9: no nil through [] */
				[st removeObjectForKey:@"error"];
		}];
		NSString *line = [NSString stringWithFormat:@"%@: %lu listed, %lu added%@%@", [NSURL URLWithString:todo[n][1]].host,
				  (unsigned long)[lists[sid] count], (unsigned long)added[n], error ? @", " : @"", error ?: @""];
		if (!error || ![_lastLog[sid] isEqual:line])    /* a server away for days: once is enough */
			[self log:line];
		_lastLog[sid] = line;
	}
	[self measure];
	return ok;
}

/* after a sync: what is used now */
- (void)measure
{
	double used = 0;
	for (NSString *sid in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self path:@"cache"] error:NULL]) {
		NSUInteger files = 0;
		for (NSString *n in [self sizesOf:sid])
			files += [self countOf:sid size:n];
		used += files * [self averageOf:sid];
	}
	@synchronized (_state) { _used = used; }
	[self saveSeen];
}

- (void)saveSeen
{
	@synchronized (_state) {
		if (!_seenChanged)
			return;
		_seenChanged = NO;
		NSMutableDictionary *d = [NSMutableDictionary new];
		for (NSString *sid in _seen)
			d[sid] = _seen[sid].allObjects;
		if (_last)
			d[@"/last"] = _last;    /* no source has a slash in its id */
		[self write:d to:@"seen.json"];
	}
}

- (void)syncForSize:(CGSize)size done:(void (^)(BOOL))done
{
	if (_syncing)
		return;
	_syncing = YES;
	[self updateLive];
	double limit = _limitMB * 1e6;
	NSMutableArray *todo = [NSMutableArray new];
	NSMutableSet *known = [NSMutableSet new];
	NSString *showing = self.showing;
	for (Source *s in _sources) {
		[known addObject:s.sid];
		if (s.enabled)          /* the last: the albums of it that are showing, or none for all */
			[todo addObject:@[s.sid, s.url, s.albumsOff ?: @[], [self choice:showing isAllOf:s] ? @[] : [[self albumsIn:showing of:s] valueForKey:@"aid"]]];
	}
	dispatch_async(_queue, ^{
		NSFileManager *fm = [NSFileManager defaultManager];
		/* photos of sources that were deleted or given another address */
		for (NSString *sid in [fm contentsOfDirectoryAtPath:[self path:@"cache"] error:NULL])
			if (![known containsObject:sid])
				[fm removeItemAtPath:[self cacheOf:sid] error:NULL];
		[self forget:nil];      /* look at the disk again, once in a while */
		@synchronized (self->_state) {
			for (NSString *sid in self->_seen.allKeys)
				if (![known containsObject:sid])
					[self->_seen removeObjectForKey:sid];
			for (NSString *sid in self->_state.allKeys)
				if (![known containsObject:sid])
					[self->_state removeObjectForKey:sid];
			for (NSString *sid in self->_albums.allKeys)
				if (![known containsObject:sid])
					[self->_albums removeObjectForKey:sid];
			[self saveAlbums];
		}
		BOOL ok = [self syncSources:todo size:size limit:limit];
		dispatch_async(dispatch_get_main_queue(), ^{
			self->_syncing = NO;
			[[NSNotificationCenter defaultCenter] postNotificationName:StoreChanged object:self];
			if (done)
				done(ok);
		});
	});
}
@end
