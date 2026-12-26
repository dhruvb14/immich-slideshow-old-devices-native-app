#include "bars.h"
#import "UIKitMini.h"
#import "Store.h"
#import "Settings.h"
#include <sys/stat.h>
#include <sys/sysctl.h>

#ifndef DATA            /* test/screens.sh has its own */
#define DATA @"/var/mobile/Library/ImmichFrame"
#endif
#define BEAT       DATA @"/heartbeat"
#define RESTARTING DATA @"/restarting"      /* the remote control ended the app */

NSData *UIImagePNGRepresentation(UIImage *image);
@interface UIView (Snapshot)
- (BOOL)drawViewHierarchyInRect:(CGRect)r afterScreenUpdates:(BOOL)u;
@end

@interface FrameController : UIViewController <RemoteFrame>
- (instancetype)initWithStore:(Store *)store;
@property(strong) Remote *remote;
@property(strong) Mqtt *mqtt;
- (void)start;
- (void)stop;
@end

/* One cut for the other orientation, decoded, without its black bars: they would
   leave a wide photo small in the middle of a wide screen. */
static UIImage *trimmed(UIImage *raw)
{
	int w = (int)raw.size.width, h = (int)raw.size.height, x, y;
	CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
	CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, w * 4, rgb, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
	CGColorSpaceRelease(rgb);
	if (!c)
		return raw;
	CGContextDrawImage(c, CGRectMake(0, 0, w, h), raw.CGImage);
	bars(CGBitmapContextGetData(c), w, h, w * 4, &x, &y);
	CGImageRef all = CGBitmapContextCreateImage(c), part = CGImageCreateWithImageInRect(all, CGRectMake(x, y, w - 2 * x, h - 2 * y));
	UIImage *r = part ? [UIImage imageWithCGImage:part] : raw;
	CGImageRelease(part);
	CGImageRelease(all);
	CGContextRelease(c);
	return r;
}

@implementation FrameController {
	Store *_store;
	UIImageView *_front, *_back;
	UIView *_dark, *_bar;
	UILabel *_message, *_info, *_offline, *_away;
	UIButton *_pauseButton;
	NSMutableArray<NSString *> *_queue;     /* still to show in this round */
	NSMutableArray<NSString *> *_shown;     /* for going back */
	NSTimer *_tick, *_next;
	NSDate *_nextSync, *_awakeUntil, *_barUntil, *_settingsUntil, *_lastSync, *_lastProbe, *_lastSave;
	CGSize _size;
	BOOL _paused, _loading, _decoding, _asleep, _running, _syncAgain;
	BOOL _fresh;                            /* once this photo is in: the first of another album */
	int _again;                             /* and then so many photos on, or back */
	dispatch_queue_t _decode;
	double _beat, _started, _startedUp;     /* the last sign of life before this start */
	BOOL _wasInFront, _byRemote;
}

- (instancetype)initWithStore:(Store *)store
{
	if ((self = [super init])) {
		_store = store;
		_queue = [NSMutableArray new];
		_shown = [NSMutableArray new];
		_decode = dispatch_queue_create("decode", DISPATCH_QUEUE_SERIAL);
		struct stat st;
		if (!stat(BEAT.fileSystemRepresentation, &st))
			_beat = st.st_mtime;
		_wasInFront = [[NSString stringWithContentsOfFile:BEAT encoding:NSUTF8StringEncoding error:NULL] hasPrefix:@"fg"];
		_byRemote = !unlink(RESTARTING.fileSystemRepresentation);
		_started = [NSDate date].timeIntervalSince1970;
		_startedUp = [NSProcessInfo processInfo].systemUptime;
	}
	return self;
}

- (BOOL)prefersStatusBarHidden { return YES; }
- (NSUInteger)supportedInterfaceOrientations
{
#ifdef SCREENS
	return getenv("LANDSCAPE") ? 1 << 3 : 1 << 1;
#endif
	return UIInterfaceOrientationMaskAll;
}

- (UIImageView *)photoView
{
	UIImageView *v = [[UIImageView alloc] initWithFrame:self.view.bounds];
	v.autoresizingMask = UIFlexWidth | UIFlexHeight;
	v.contentMode = UIViewContentModeScaleAspectFit;
	[self.view addSubview:v];
	return v;
}

- (UIButton *)button:(NSString *)title action:(SEL)action at:(int)i
{
	UIButton *b = [UIButton buttonWithType:0];
	b.frame = CGRectMake(10 + i * 108, 10, 106, 50);
	[b setTitle:title forState:UIControlStateNormal];
	[b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
	b.titleLabel.font = [UIFont systemFontOfSize:22];
	[b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
	[_bar addSubview:b];
	return b;
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	UIView *v = self.view;
	CGRect r = v.bounds;

	v.backgroundColor = [UIColor blackColor];
	_back = [self photoView];
	_front = [self photoView];
	_message = [[UILabel alloc] initWithFrame:r];
	_message.autoresizingMask = UIFlexWidth | UIFlexHeight;
	_message.textAlignment = UITextAlignmentCenter;
	_message.numberOfLines = 0;
	_message.textColor = [UIColor grayColor];
	_message.font = [UIFont systemFontOfSize:24];
	[v addSubview:_message];

	_bar = [[UIView alloc] initWithFrame:CGRectMake(0, r.size.height - 70, r.size.width, 70)];
	_bar.autoresizingMask = UIFlexWidth | UIFlexTop;
	_bar.backgroundColor = [UIColor colorWithWhite:0 alpha:0.65];
	_bar.hidden = YES;
	[self button:@"Previous" action:@selector(previous) at:0];
	_pauseButton = [self button:@"Pause" action:@selector(togglePause) at:1];
	[self button:@"Next" action:@selector(next) at:2];
	[self button:@"Albums" action:@selector(pickAlbum) at:3];
	[self button:@"Settings" action:@selector(openSettings) at:4];
	_info = [[UILabel alloc] initWithFrame:CGRectMake(560, 10, r.size.width - 580, 50)];
	_info.autoresizingMask = UIFlexWidth;
	_info.textColor = [UIColor whiteColor];
	_info.font = [UIFont systemFontOfSize:15];
	_info.numberOfLines = 2;
	[_bar addSubview:_info];
	[v addSubview:_bar];

	_offline = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, r.size.width, 28)];
	_offline.autoresizingMask = UIFlexWidth;
	_offline.backgroundColor = [UIColor colorWithRed:0.8 green:0 blue:0 alpha:0.6];
	_offline.textColor = [UIColor whiteColor];
	_offline.textAlignment = UITextAlignmentCenter;
	_offline.font = [UIFont systemFontOfSize:15];
	_offline.hidden = YES;
	[v addSubview:_offline];

	_away = [[UILabel alloc] initWithFrame:CGRectMake(0, 28, r.size.width, 28)];
	_away.autoresizingMask = UIFlexWidth;
	_away.text = @"This frame will not come back by itself. Settings can change that.";
	_away.backgroundColor = [UIColor colorWithWhite:0 alpha:0.4];
	_away.textColor = [UIColor whiteColor];
	_away.textAlignment = UITextAlignmentCenter;
	_away.font = [UIFont systemFontOfSize:14];
	_away.hidden = YES;
	[v addSubview:_away];

	_dark = [[UIView alloc] initWithFrame:r];
	_dark.autoresizingMask = UIFlexWidth | UIFlexHeight;
	_dark.backgroundColor = [UIColor blackColor];
	_dark.hidden = YES;
	_dark.userInteractionEnabled = NO;
	[v addSubview:_dark];

	[v addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)]];
	UISwipeGestureRecognizer *s = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(next)];
	s.direction = UISwipeLeft;
	[v addGestureRecognizer:s];
	s = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(previous)];
	s.direction = UISwipeRight;
	[v addGestureRecognizer:s];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(storeChanged) name:StoreChanged object:_store];
}

- (void)viewDidLayoutSubviews
{
	CGSize s = self.view.bounds.size;
	if (CGSizeEqualToSize(s, _size))
		return;
	_size = s;
	[_queue removeAllObjects];
	[_shown removeAllObjects];
	_nextSync = nil;        /* photos cut for this orientation */
	if (_running)
		[self startOver];
}

#pragma mark running

- (void)start
{
	if (_running)
		return;
	_running = YES;
	_nextSync = nil;
	[_tick invalidate];
	_tick = [NSTimer scheduledTimerWithTimeInterval:5 target:self selector:@selector(tick) userInfo:nil repeats:YES];
	[self tick];
	[self show:0];
	[self hintAway];
}

- (void)stop
{
	_running = NO;
	[_tick invalidate];
	[_next invalidate];
	_tick = _next = nil;
	[_store saveSeen];
	[self wake];
}

- (void)tick
{
	NSDate *now = [NSDate date];

	/* on the main thread on purpose: a hung app stops beating */
	[@"fg" writeToFile:BEAT atomically:YES encoding:NSUTF8StringEncoding error:NULL];

	if (_barUntil && [now compare:_barUntil] > 0)
		[self hideBar];
	if (_settingsUntil && [now compare:_settingsUntil] > 0) {
		_settingsUntil = nil;
		if (self.presentedViewController)
			[self dismissViewControllerAnimated:YES completion:nil];
	}
	BOOL sleep = [_store isNightAt:now] && !(_awakeUntil && [now compare:_awakeUntil] < 0) && !self.presentedViewController;
	if (sleep && !_asleep)
		[self sleepNow];
	else if (!sleep && _asleep)
		[self wake];

	/* the clock can jump at boot: never wait longer than one interval */
	if (!_nextSync || [_nextSync timeIntervalSinceDate:now] <= 0 || [_nextSync timeIntervalSinceDate:now] > _store.syncMinutes * 60)
		[self sync];
	/* streaming ahead: make room for the next ones before the usual check */
	else if (-[_lastSync timeIntervalSinceNow] > 120 && _store.wantsMore)
		[self sync];
	/* notice a lost server soon, also when checks for photos are hours apart */
	if (_store.offlineBanner && !_store.syncing && (!_lastProbe || fabs([_lastProbe timeIntervalSinceNow]) > 300)) {
		_lastProbe = now;
		[_store probe:^{ self->_nextSync = nil; }];
	}
	if (!_lastSave || fabs([_lastSave timeIntervalSinceNow]) > 60) {
		_lastSave = now;
		dispatch_async(dispatch_get_global_queue(0, 0), ^{ [self->_store saveSeen]; });
	}
	[self updateOffline];
	[_remote start];        /* iOS can take the port away */
	[_mqtt start];
	if (!_asleep && !_paused && !_loading && !_next.isValid)
		[self show:0];
	[self snapshotIfAsked];
}

/* for some seconds only: it must not burn in */
- (void)hintAway
{
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideAway) object:nil];
	_away.hidden = ![SettingsController awayForGood:_store];
	[self performSelector:@selector(hideAway) withObject:nil afterDelay:10];
}
- (void)hideAway { _away.hidden = YES; }

- (void)updateOffline
{
	NSString *t = _store.offlineText;
	_offline.hidden = !t;
	_offline.text = t;
}

- (void)sync
{
	if (_store.syncing || !_size.width)
		return;
	CGSize size = _size;
	_lastSync = [NSDate date];
	_nextSync = [NSDate dateWithTimeIntervalSinceNow:_store.syncMinutes * 60];
	[_store syncForSize:size done:^(BOOL ok) {
		if (!CGSizeEqualToSize(size, self->_size))
			self->_nextSync = nil;
		else if (!ok)
			self->_nextSync = [NSDate dateWithTimeIntervalSinceNow:120];
		if (self->_syncAgain) { /* an album was added meanwhile: do not let it wait */
			self->_syncAgain = NO;
			[self sync];
		}
	}];
	[self updateMessage];
}

- (void)storeChanged
{
	[_mqtt changed:NO];
	[self updateMessage];
	[self updateOffline];
	if (_running && !_front.image && !_loading)
		[self show:0];
}

- (void)sleepNow
{
	UIScreen *s = [UIScreen mainScreen];
	_asleep = YES;
	[_next invalidate];
	[self hideBar];
	_dark.hidden = NO;
	/* auto-brightness dims a dark room by itself, and learns from every change
	   an app makes: leave it alone */
	Boolean known = false;
	if (CFPreferencesGetAppBooleanValue(CFSTR("BKEnableALS"), CFSTR("com.apple.backboardd"), &known) && known)
		return [_store log:@"night: black, brightness left to iOS"];
	[_store log:@"night: black, brightness down"];
	/* kept on disk: a crash at night must not leave the day dark */
	if (s.brightness > 0.02)
		[[NSUserDefaults standardUserDefaults] setDouble:s.brightness forKey:@"dayBrightness"];
	[[NSUserDefaults standardUserDefaults] synchronize];
	s.brightness = 0;
}

- (void)wake
{
	double b = [[NSUserDefaults standardUserDefaults] doubleForKey:@"dayBrightness"];
	if (b > 0) {
		[UIScreen mainScreen].brightness = b;
		[[NSUserDefaults standardUserDefaults] removeObjectForKey:@"dayBrightness"];
		[[NSUserDefaults standardUserDefaults] synchronize];
	}
	_asleep = NO;
	_dark.hidden = YES;
}

#pragma mark photos

- (NSString *)takeNext
{
	if (!_queue.count)
		[_queue addObjectsFromArray:[_store photosForSize:_size]];
	while (_queue.count) {
		NSString *p = _queue[0];
		[_queue removeObjectAtIndex:0];
		if ([[NSFileManager defaultManager] fileExistsAtPath:p])        /* or it made room for another */
			return p;
		[_store drop:p];
	}
	return nil;
}

/* what was shown and pressed before counts no more */
- (void)startOver
{
	_again = 0;
	_fresh = _loading;
	[self show:0];
}

- (void)show:(int)back
{
	NSString *path = nil;

	[_next invalidate];
	if (_loading)
		return;
	if (_asleep || !_size.width) {
		_again = 0;
		return;
	}
	if (back) {
		if (_shown.count < 2) {
			_again = 0;
			return [self schedule];
		}
		[_queue insertObject:_shown.lastObject atIndex:0];
		[_shown removeLastObject];
		path = _shown.lastObject;
		[_shown removeLastObject];
	} else {
		path = [self takeNext];
	}
	if (!path) {
		_again = 0;
		return [self updateMessage];
	}
	_loading = _decoding = YES;
	BOOL wide = _size.width > _size.height;
	dispatch_async(_decode, ^{
		UIImage *ready = nil;
		@autoreleasepool {
			UIImage *raw = [UIImage imageWithContentsOfFile:path];
			if (raw.size.width >= 1 && raw.size.height >= 1 && (raw.size.width > raw.size.height) != wide) {
				ready = trimmed(raw);
			} else if (raw.size.width >= 1 && raw.size.height >= 1) {
				/* decode here, not on the main thread in the crossfade */
				UIGraphicsBeginImageContextWithOptions(raw.size, YES, 1);
				[raw drawAtPoint:CGPointZero];
				ready = UIGraphicsGetImageFromCurrentImageContext();
				UIGraphicsEndImageContext();
			} else if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
				[self->_store drop:path];       /* damaged: fetched again */
			}
		}
		dispatch_async(dispatch_get_main_queue(), ^{ [self display:ready path:path]; });
	});
}

- (void)display:(UIImage *)image path:(NSString *)path
{
	_loading = _decoding = NO;
	if (!_running) {
		_again = 0;
		return;
	}
	if (!image) {           /* deleted meanwhile, or damaged: the next one, soon */
		if ([[NSFileManager defaultManager] fileExistsAtPath:path])
			[_store shown:path];    /* no memory for it: the round must end all the same */
		_next = [NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(advance) userInfo:nil repeats:NO];
		return;
	}
	[_shown addObject:path];
	[_store shown:path];
	if (_shown.count > 50)
		[_shown removeObjectAtIndex:0];

	UIImageView *new = _back, *old = _front;
	new.image = image;
	new.alpha = 0;
	_front = new;
	_back = old;
	_loading = YES;
	[UIView animateWithDuration:_fresh || _again ? 0 : _store.fade animations:^{
		new.alpha = 1;
		old.alpha = 0;
	} completion:^(BOOL done) {
		old.image = nil;        /* one photo in memory between slides */
		self->_loading = NO;
		if (self->_fresh) {
			self->_fresh = NO;
			[self->_shown removeAllObjects];
			return [self show:0];
		}
		if (self->_again) {
			int back = self->_again < 0;
			self->_again += back ? 1 : -1;
			return [self show:back];
		}
		[self schedule];
	}];
	[self updateMessage];
}

- (void)schedule
{
	[_next invalidate];
	if (_running && !_paused && !_asleep)
		_next = [NSTimer scheduledTimerWithTimeInterval:_store.seconds target:self selector:@selector(advance) userInfo:nil repeats:NO];
}

- (void)advance { [self show:0]; }

- (void)updateMessage
{
	NSUInteger on = 0;
	for (Source *s in _store.sources)
		on += s.enabled;
	if (_front.image)
		_message.text = nil;
	else if (!on)
		_message.text = @"No photo sources yet.\nTap the screen, then Settings, to add one.";
	else if (_store.syncing)
		_message.text = @"Getting photos\u2026";
	else {
		NSMutableString *m = [NSMutableString stringWithString:@"No photos yet, trying again soon.\n"];
		for (Source *s in _store.sources)
			if (s.enabled)
				[m appendFormat:@"\n%@: %@", s.name, [_store statusOf:s]];
		_message.text = m;
	}
}

#pragma mark touch

- (void)hideBar { _bar.hidden = _away.hidden = YES; _barUntil = nil; }

- (void)tapped
{
	if ([_store isNightAt:[NSDate date]])
		_awakeUntil = [NSDate dateWithTimeIntervalSinceNow:120];
	if (_asleep) {
		[self wake];
		[self show:0];
	}
	if (!_bar.hidden)
		return [self hideBar];
	_info.text = [NSString stringWithFormat:@"%@: %lu photos%@", [_store nameOf:_store.showing],
		      (unsigned long)[_store countForSize:_size],
		      _store.syncing ? @"\nchecking for new ones\u2026" : _store.streaming ? @"\nstreaming ahead" : @""];
	_bar.hidden = NO;
	[self hintAway];
	_barUntil = [NSDate dateWithTimeIntervalSinceNow:10];
}

- (void)next { [self show:0]; }
- (void)previous { [self show:1]; }

- (void)togglePause
{
	_paused = !_paused;
	[_pauseButton setTitle:_paused ? @"Play" : @"Pause" forState:UIControlStateNormal];
	if (_paused)
		[_next invalidate];
	else
		[self show:0];
	[_mqtt changed:YES];
}

/* another album or mix: from its photos at once */
- (void)albumChanged
{
	[_queue removeAllObjects];
	[_shown removeAllObjects];
	if (![_store countForSize:_size])
		_front.image = nil;
	[self startOver];
	[self updateMessage];
	[_mqtt changed:YES];
}

- (void)pickAlbum
{
	if (self.presentedViewController)
		return;
	[self hideBar];
	_settingsUntil = [NSDate dateWithTimeIntervalSinceNow:60];
	NSString *def = [_store usable:_store.showDefault];
	UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Show for now"
		message:@"Until you pick another or the frame restarts. Settings has the default." preferredStyle:UIAlertControllerStyleAlert];
	for (NSString *c in _store.choices) {
		NSString *t = [NSString stringWithFormat:@"%@%@%@", [c isEqual:_store.showing] ? @"\u2713 " : @"",
			       [_store nameOf:c], [c isEqual:def] ? @" (default)" : @""];
		[a addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
			self->_store.showNow = [c isEqual:def] ? nil : c;
			[self albumChanged];
		}]];
	}
	[a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	[self presentViewController:a animated:YES completion:nil];
}

- (void)syncNow
{
	_syncAgain = _store.syncing;
	[self sync];
}

- (void)openSettings
{
	if (self.presentedViewController)
		return;
	[self hideBar];
	_settingsUntil = [NSDate dateWithTimeIntervalSinceNow:600];
	SettingsController *s = [[SettingsController alloc] initWithStore:_store];
	s.remote = _remote;
	s.mqtt = _mqtt;
	s.syncNow = ^{ [self syncNow]; };
	s.closed = ^{           /* or a mix opened on top of it: the time limit stays */
		[self albumChanged];
		[self hintAway];
		self->_nextSync = nil;
	};
	UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:s];
	n.modalPresentationStyle = UIModalPresentationFormSheet;
	[self presentViewController:n animated:YES completion:nil];
}

#pragma mark remote control

- (NSDictionary *)remoteState
{
	NSArray *p = [_front.image ? _shown.lastObject : nil pathComponents];
	NSString *sid = p.count > 3 ? p[p.count - 3] : @"";
	int mib[2] = {CTL_KERN, KERN_BOOTTIME};
	struct timeval boot = {0};
	size_t n = sizeof boot;
	sysctl(mib, 2, &boot, &n, NULL, 0);
	NSDictionary *ended = lastEnd(_beat, _wasInFront, _byRemote, boot.tv_sec, _started, @"/var/log/immichframe-keeper.log", @"/var/mobile/Library/Logs/CrashReporter");
	return @{@"version": [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"",
		 @"system": [@"iOS " stringByAppendingString:[UIDevice currentDevice].systemVersion],
		 @"started": iso(_started), @"uptime": @(floor([NSProcessInfo processInfo].systemUptime - _startedUp)), @"ended": ended ?: [NSNull null],
		 @"home": [NSNull null],
		 @"onScreen": _running ? @YES : @NO, @"paused": _paused ? @YES : @NO, @"night": _asleep ? @YES : @NO,
		 @"photo": p.count > 3 ? @{@"id": [p.lastObject stringByDeletingPathExtension], @"source": sid} : [NSNull null]};
}

- (NSString *)press:(NSString *)button
{
	BOOL next = [button isEqual:@"next"], pause = [button isEqual:@"pause"];
	if (!_running)
		return @"the frame is not on screen";
	if (next || [button isEqual:@"previous"]) {
		if (_asleep)
			return @"the screen is black for the night";
		if (![_store countForSize:_size])
			return @"there are no photos yet";
		/* while another photo comes in, presses wait for it and add up */
		if (!next && (NSInteger)(_fresh ? 1 : _shown.count + _decoding) + _again < 2)
			return @"there is no photo before this one";
		if (_loading && ABS(_again + (next ? 1 : -1)) > 10)
			return @"10 presses are still waiting";
		if (_loading)
			_again += next ? 1 : -1;
		else
			[self show:!next];
	} else if (pause || [button isEqual:@"resume"]) {
		if (_paused != pause)
			[self togglePause];
	} else if ([button isEqual:@"check"]) {
		[self syncNow];
	} else if ([button isEqual:@"album"]) {
		[self albumChanged];
	} else {        /* settings: as when their screen is closed, which shows the old ones */
		if ([self.presentedViewController isKindOfClass:[UINavigationController class]])
			[self dismissViewControllerAnimated:NO completion:nil];
		else
			[self albumChanged];
		[self syncNow];
	}
	return nil;
}

- (NSString *)beHome:(BOOL)on { return @"an iPad has no home screen to choose"; }

/* the background job opens the app again, unless it was told to wait */
- (NSString *)cannotRestart
{
	if (access("/Library/LaunchDaemons/org.immichframe.keeper.plist", F_OK))
		return @"the background job that opens the app again is not installed";
	if ([SettingsController away:_store])
		return @"the frame was told to stay away, and would not come back by itself";
	return nil;
}

- (void)restart
{
	[@"" writeToFile:RESTARTING atomically:YES encoding:NSUTF8StringEncoding error:NULL];
	_exit(0);
}

/* For looking at the frame from a computer: `echo screen > snapshot-request`
   (or `bar`, `settings`, `storage`, `staying`, `mix`, `albums`) in DATA; the picture appears as snapshot.png. */
- (void)snapshotIfAsked
{
	NSString *req = DATA @"/snapshot-request";
	NSString *what = [NSString stringWithContentsOfFile:req encoding:NSUTF8StringEncoding error:NULL];
	if (!what)
		return;
	if ([what hasPrefix:@"landscape"] || [what hasPrefix:@"portrait"]) {     /* turn, until the iPad itself is moved */
		[[NSFileManager defaultManager] removeItemAtPath:req error:NULL];
		[[UIDevice currentDevice] setValue:@([what hasPrefix:@"landscape"] ? 3 : 1) forKey:@"orientation"];
		return;
	}
	if ([what hasPrefix:@"bar"] && _bar.hidden)
		return [self tapped];
	BOOL albums = [what hasPrefix:@"albums"], mix = [what hasPrefix:@"mix"], storage = [what hasPrefix:@"storage"], staying = [what hasPrefix:@"staying"], sheet = albums || mix || storage || staying || [what hasPrefix:@"settings"];
	SEL section = staying ? @selector(showStaying) : storage ? @selector(showStorage) : NULL;
#ifdef SCREENS                  /* only there: it has the token on it */
	if ([what hasPrefix:@"remote"] || [what hasPrefix:@"broker"] || [what hasPrefix:@"certificate"]) {
		sheet = YES;
		section = [what hasPrefix:@"broker"] ? @selector(editBroker) : [what hasPrefix:@"certificate"] ? @selector(showCertificate) : @selector(showRemote);
	}
#endif
	static BOOL drawn;
	if (sheet && !self.presentedViewController) {
		drawn = NO;
		if (albums)
			[self pickAlbum];
		else
			[self openSettings];
#ifdef SCREENS
		if (!albums)    /* it comes and goes */
			((UITableViewController *)((UINavigationController *)self.presentedViewController).viewControllers[0]).tableView.showsVerticalScrollIndicator = NO;
#endif
		if (section)
			[(SettingsController *)((UINavigationController *)self.presentedViewController).viewControllers[0] performSelector:section withObject:nil afterDelay:1];
		if (mix)
			[(SettingsController *)((UINavigationController *)self.presentedViewController).viewControllers[0] editMix:nil];
		return;         /* taken at a later tick, when it is up */
	}
	if (sheet && !drawn) {  /* when opening took longer than a tick, it scrolls only now: let it draw that */
		drawn = YES;
		[self performSelector:@selector(snapshotIfAsked) withObject:nil afterDelay:1];
		return;
	}
	[[NSFileManager defaultManager] removeItemAtPath:req error:NULL];
	UIView *w = self.view.window;
	UIGraphicsBeginImageContextWithOptions(w.bounds.size, YES, 1);
	[w drawViewHierarchyInRect:w.bounds afterScreenUpdates:NO];
	[UIImagePNGRepresentation(UIGraphicsGetImageFromCurrentImageContext()) writeToFile:DATA @"/snapshot.png" atomically:YES];
	UIGraphicsEndImageContext();
	if (sheet)
		[self dismissViewControllerAnimated:NO completion:nil];
}
@end

@interface AppDelegate : UIResponder
@property(strong) UIWindow *window;
@end

@implementation AppDelegate {
	FrameController *_frame;
}
- (BOOL)application:(id)app didFinishLaunchingWithOptions:(NSDictionary *)options
{
#ifdef SCREENS
	[UIView setAnimationsEnabled:NO];       /* no picture of a window halfway up on a slow Mac */
#endif
	Store *store = [[Store alloc] initWithFolder:DATA];
	[store log:@"started"];
	_frame = [[FrameController alloc] initWithStore:store];
	int port = REMOTE_PORT;
#ifdef SCREENS
	port = atoi(getenv("REMOTE_PORT") ?: "0");
#endif
	_frame.remote = [[Remote alloc] initWithStore:store frame:_frame port:port];
	_frame.remote.mqtt = _frame.mqtt = [[Mqtt alloc] initWithStore:store frame:_frame second:1];
	self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
	self.window.rootViewController = _frame;
	[self.window makeKeyAndVisible];
	[UIApplication sharedApplication].idleTimerDisabled = YES;
	[_frame start];
	return YES;
}
- (void)applicationDidEnterBackground:(id)app
{
	[_frame stop];
	[_frame.remote stop];           /* until it is in front again: iOS lets nothing run */
	[_frame.mqtt stop];
	[@"bg" writeToFile:BEAT atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}
- (void)applicationWillEnterForeground:(id)app
{
	[UIApplication sharedApplication].idleTimerDisabled = YES;
	[_frame start];
}
@end

int main(int argc, char **argv)
{
	@autoreleasepool {
		return UIApplicationMain(argc, argv, nil, @"AppDelegate");
	}
}
