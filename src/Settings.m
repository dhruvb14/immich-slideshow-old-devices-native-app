#import "Settings.h"

#define PAUSE_FILE @"/pause-until"

enum { SOURCES, SLIDESHOW, SYNC, NIGHT, LEAVE, SECTIONS };
/* control tags; a source's switch is SOURCE_TAG + its row */
enum { T_SECONDS = 1, T_FADE, T_SHUFFLE, T_SYNC, T_NIGHT, T_FROM, T_TO, SOURCE_TAG = 1000 };

@implementation SettingsController {
	Store *_store;
	NSMutableDictionary<NSNumber *, UILabel *> *_values;
}

- (instancetype)initWithStore:(Store *)store
{
	if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
		_store = store;
		_values = [NSMutableDictionary new];
	}
	return self;
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = @"Photo Frame";
	((UINavigationItem *)self.navigationItem).rightBarButtonItem =
		[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:StoreChanged object:_store];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (void)refresh { [self.tableView reloadData]; }
- (void)done { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)viewDidDisappear:(BOOL)a
{
	[super viewDidDisappear:a];
	if (self.closed)
		self.closed();
}

#pragma mark values

static NSString *hhmm(int m) { return [NSString stringWithFormat:@"%02d:%02d", m / 60, m % 60]; }

- (NSString *)textFor:(NSInteger)tag
{
	switch (tag) {
	case T_SECONDS: return [NSString stringWithFormat:@"%.0f seconds", _store.seconds];
	case T_FADE:    return [NSString stringWithFormat:@"%.1f seconds", _store.fade];
	case T_SYNC:    return [NSString stringWithFormat:@"every %d minutes", _store.syncMinutes];
	case T_FROM:    return hhmm(_store.nightStart);
	case T_TO:      return hhmm(_store.nightEnd);
	}
	return nil;
}

- (void)stepped:(UIStepper *)s
{
	switch (s.tag) {
	case T_SECONDS: _store.seconds = s.value; break;
	case T_FADE:    _store.fade = s.value; break;
	case T_SYNC:    _store.syncMinutes = s.value; break;
	case T_FROM:    _store.nightStart = s.value; break;
	case T_TO:      _store.nightEnd = s.value; break;
	}
	_values[@(s.tag)].text = [[self textFor:s.tag] stringByAppendingString:@"   "];
	[_store save];
}

- (void)switched:(UISwitch *)s
{
	NSInteger row = s.tag - SOURCE_TAG;
	if (s.tag == T_SHUFFLE)
		_store.shuffle = s.on;
	else if (s.tag == T_NIGHT)
		_store.night = s.on;
	else if (row >= 0 && row < (NSInteger)_store.sources.count) {
		_store.sources[row].enabled = s.on;
		[self performSelector:@selector(refresh) withObject:nil afterDelay:0.4];
	}
	[_store save];
}

- (UITableViewCell *)cell:(NSString *)title step:(NSInteger)tag value:(double)v from:(double)lo to:(double)hi by:(double)by
{
	UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
	UIStepper *s = [[UIStepper alloc] initWithFrame:CGRectZero];
	s.tag = tag;
	s.minimumValue = lo;
	s.maximumValue = hi;
	s.stepValue = by;
	s.wraps = tag == T_FROM || tag == T_TO;
	s.value = v;
	[s addTarget:self action:@selector(stepped:) forControlEvents:UIControlEventValueChanged];
	c.textLabel.text = title;
	c.detailTextLabel.text = [[self textFor:tag] stringByAppendingString:@"   "];
	c.accessoryView = s;
	c.selectionStyle = UITableViewCellSelectionStyleNone;
	_values[@(tag)] = c.detailTextLabel;
	return c;
}

- (UITableViewCell *)cell:(NSString *)title detail:(NSString *)detail toggle:(NSInteger)tag on:(BOOL)on
{
	UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
	c.textLabel.text = title;
	c.detailTextLabel.text = detail;
	c.detailTextLabel.textColor = [UIColor grayColor];
	if (tag) {
		UISwitch *s = [[UISwitch alloc] initWithFrame:CGRectZero];
		s.tag = tag;
		s.on = on;
		[s addTarget:self action:@selector(switched:) forControlEvents:UIControlEventValueChanged];
		c.accessoryView = s;
	}
	return c;
}

- (double)pausedUntil
{
	NSString *s = [NSString stringWithContentsOfFile:[_store.folder stringByAppendingString:PAUSE_FILE]
						encoding:NSUTF8StringEncoding error:NULL];
	double t = s.doubleValue;
	return t > [NSDate date].timeIntervalSince1970 ? t : 0;
}

#pragma mark table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return SECTIONS; }

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s
{
	switch (s) {
	case SOURCES:   return _store.sources.count + 1;
	case SLIDESHOW: return 3;
	case SYNC:      return 2;
	case NIGHT:     return 3;
	default:        return 1;
	}
}

- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s
{
	switch (s) {
	case SOURCES:   return @"Photo sources";
	case SLIDESHOW: return @"Slideshow";
	case SYNC:      return @"New photos";
	case NIGHT:     return @"Dark at night";
	default:        return @"Use this iPad for something else";
	}
}

- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s
{
	if (s == SOURCES)
		return @"The address of an immich-slideshow server, as you would open it in Safari. Tap a source to change or delete it.";
	if (s == LEAVE)
		return @"Otherwise the photo frame comes back 5 minutes after you press Home.";
	return nil;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p
{
	NSInteger r = p.row;
	switch (p.section) {
	case SOURCES:
		if (r < (NSInteger)_store.sources.count) {
			Source *s = _store.sources[r];
			return [self cell:s.name detail:[NSString stringWithFormat:@"%@ \u00b7 %@", [NSURL URLWithString:s.url].host, [_store statusOf:s]]
				   toggle:SOURCE_TAG + r on:s.enabled];
		}
		return [self cell:@"Add a source\u2026" detail:nil toggle:0 on:NO];
	case SLIDESHOW:
		if (r == 0)
			return [self cell:@"Show each photo for" step:T_SECONDS value:_store.seconds from:3 to:3600 by:1];
		if (r == 1)
			return [self cell:@"Crossfade" step:T_FADE value:_store.fade from:0 to:5 by:0.5];
		return [self cell:@"Shuffle" detail:nil toggle:T_SHUFFLE on:_store.shuffle];
	case SYNC:
		if (r == 0)
			return [self cell:@"Check for new photos" step:T_SYNC value:_store.syncMinutes from:5 to:1440 by:5];
		return [self cell:_store.syncing ? @"Checking\u2026" : @"Check now" detail:nil toggle:0 on:NO];
	case NIGHT:
		if (r == 0)
			return [self cell:@"Black screen at night" detail:nil toggle:T_NIGHT on:_store.night];
		if (r == 1)
			return [self cell:@"From" step:T_FROM value:_store.nightStart from:0 to:1410 by:30];
		return [self cell:@"Until" step:T_TO value:_store.nightEnd from:0 to:1410 by:30];
	default: {
		time_t until = [self pausedUntil];
		char when[16];
		strftime(when, sizeof when, "%H:%M", localtime(&until));
		return [self cell:until ? @"Bring the frame back as usual" : @"Stay away for 30 minutes"
			   detail:until ? [NSString stringWithFormat:@"The frame stays away until %s once you press Home", when] : nil toggle:0 on:NO];
	}
	}
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p
{
	[t deselectRowAtIndexPath:p animated:YES];
	if (p.section == SOURCES) {
		[self edit:p.row < (NSInteger)_store.sources.count ? _store.sources[p.row] : nil];
	} else if (p.section == SYNC && p.row == 1) {
		if (self.syncNow)
			self.syncNow();
		[self refresh];
	} else if (p.section == LEAVE) {
		NSString *f = [_store.folder stringByAppendingString:PAUSE_FILE];
		if ([self pausedUntil])
			[[NSFileManager defaultManager] removeItemAtPath:f error:NULL];
		else
			[[NSString stringWithFormat:@"%.0f\n", [NSDate date].timeIntervalSince1970 + 1800]
				writeToFile:f atomically:YES encoding:NSUTF8StringEncoding error:NULL];
		[self refresh];
	}
}

#pragma mark sources

- (void)edit:(Source *)s { [self edit:s name:s.name url:s.url problem:nil]; }

- (void)edit:(Source *)s name:(NSString *)name url:(NSString *)url problem:(NSString *)problem
{
	UIAlertController *a = [UIAlertController alertControllerWithTitle:s ? @"Change source" : @"Add a source"
		message:problem ?: @"For example https://photos.example.com/" preferredStyle:UIAlertControllerStyleAlert];
	__weak UIAlertController *weak = a;

	[a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Name"; f.text = name; }];
	[a addTextFieldWithConfigurationHandler:^(UITextField *f) {
		f.placeholder = @"https://";
		f.text = url;
		f.keyboardType = UIKeyboardTypeURL;
		f.autocorrectionType = 1;       /* no */
		f.autocapitalizationType = 0;   /* none */
	}];
	[a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
		NSString *n = weak.textFields[0].text, *typed = weak.textFields[1].text, *u = [Store cleanURL:typed];
		if (!u)
			return [self edit:s name:n url:typed problem:@"That address does not look right."];
		if (!s)
			[self->_store addSourceNamed:n url:u];
		else {
			if (![u isEqual:s.url])
				s.sid = [NSUUID UUID].UUIDString;       /* other photos: a cache of its own */
			s.url = u;
			s.name = n.length ? n : [NSURL URLWithString:u].host;
		}
		[self saved];
	}]];
	if (s)
		[a addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
			[self->_store.sources removeObject:s];
			[self saved];
		}]];
	[a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	[self presentViewController:a animated:YES completion:nil];
}

- (void)saved
{
	[_store save];
	if (self.syncNow)
		self.syncNow();
	[self refresh];
}
@end
