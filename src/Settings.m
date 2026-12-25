#import "Settings.h"

#define PAUSE_FILE @"/pause-until"

enum { SOURCES, SHOW, STORAGE, SLIDESHOW, SYNC, NIGHT, LEAVE, HOME, REMOTE, SECTIONS };
/* control tags; a source's switch is SOURCE_TAG + its row */
enum { T_SECONDS = 1, T_FADE, T_SHUFFLE, T_SYNC, T_NIGHT, T_FROM, T_TO, T_LIMIT, T_OFFLINE, T_REMOTE, T_HOME, SOURCE_TAG = 1000 };

/* Name and sources of one mix */
@interface MixController : UITableViewController
- (instancetype)initWithStore:(Store *)store mix:(Mix *)mix;
@end
@implementation MixController {
	Store *_store;
	Mix *_mix;
	NSMutableSet *_picked;
	UITextField *_name;
	BOOL _new;
}
- (instancetype)initWithStore:(Store *)store mix:(Mix *)mix
{
	if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
		_store = store;
		_new = !mix;
		_mix = mix ?: [Mix new];
		_picked = [NSMutableSet setWithArray:mix.sids ?: @[]];
		_name = [[UITextField alloc] initWithFrame:CGRectMake(20, 0, 480, 44)];
		_name.placeholder = @"Name, for example Everyone";
		_name.text = mix.name;
		_name.clearButtonMode = 1;
	}
	return self;
}
- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = _new ? @"New mix" : @"Change mix";
	((UINavigationItem *)self.navigationItem).rightBarButtonItem =
		[[UIBarButtonItem alloc] initWithBarButtonSystemItem:3 /* save */ target:self action:@selector(store)];
}
- (void)close { [self.navigationController popViewControllerAnimated:YES]; }
- (void)store
{
	NSMutableArray *sids = [NSMutableArray new], *names = [NSMutableArray new];
	for (Source *s in _store.sources)
		if ([_picked containsObject:s.sid]) {
			[sids addObject:s.sid];
			[names addObject:s.name];
		}
	if (!sids.count) {
		UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Pick at least one album" message:nil preferredStyle:UIAlertControllerStyleAlert];
		[a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
		return [self presentViewController:a animated:YES completion:nil];
	}
	_mix.name = _name.text.length ? _name.text : [names componentsJoinedByString:@" + "];
	_mix.sids = sids;
	if (_new) {
		_mix.mid = [NSUUID UUID].UUIDString;
		[_store.mixes addObject:_mix];
	}
	[_store save];
	[self close];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return _new ? 2 : 3; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 1 ? _store.sources.count : 1; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return s == 0 ? @"Name" : s == 1 ? @"Albums in this mix" : nil; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p
{
	UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:0 reuseIdentifier:nil];
	if (p.section == 0) {
		c.selectionStyle = UITableViewCellSelectionStyleNone;
		[c.contentView addSubview:_name];
	} else if (p.section == 1) {
		Source *s = _store.sources[p.row];
		c.textLabel.text = s.name;
		c.accessoryType = [_picked containsObject:s.sid] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
	} else {
		c.textLabel.text = @"Delete this mix";
		c.textLabel.textColor = [UIColor redColor];
	}
	return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p
{
	[t deselectRowAtIndexPath:p animated:YES];
	if (p.section == 1) {
		NSString *sid = _store.sources[p.row].sid;
		if ([_picked containsObject:sid])
			[_picked removeObject:sid];
		else
			[_picked addObject:sid];
		[t reloadData];
	} else if (p.section == 2) {
		[_store.mixes removeObject:_mix];
		[_store save];
		[self close];
	}
}
@end

/* The broker for Home Assistant, and what the frame is called there */
@interface BrokerController : UITableViewController
- (instancetype)initWithMqtt:(Mqtt *)mqtt on:(BOOL)on;
@end
@implementation BrokerController {
	Mqtt *_mqtt;
	NSArray<UITextField *> *_fields;
	UISwitch *_tls;
	BOOL _on;               /* switch it on once there is one */
}
static NSString *const brokerKeys[] = {@"host", @"port", @"user", @"password", @"name", @"prefix"};
- (instancetype)initWithMqtt:(Mqtt *)mqtt on:(BOOL)on
{
	if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
		NSDictionary *c = mqtt.settings;
#ifdef SCREENS                          /* the same in every picture */
		c = @{@"host": @"192.0.2.20", @"port": @1883, @"user": @"frame", @"passwordSet": @YES, @"name": @"Photo Frame", @"prefix": @"homeassistant"};
#endif
		NSArray *hints = @[@"For example 192.0.2.20", @"1883", @"None", [c[@"passwordSet"] boolValue] ? @"Kept. Type to change it" : @"None", @"Photo Frame", @"homeassistant"];
		NSMutableArray *all = [NSMutableArray new];
		_mqtt = mqtt;
		_on = on;
		for (int i = 0; i < 6; i++) {
			UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(20, 0, 480, 44)];
			f.placeholder = hints[i];
			f.text = i == 3 ? @"" : [NSString stringWithFormat:@"%@", c[brokerKeys[i]]];
			f.clearButtonMode = 1;
			f.autocorrectionType = 1;                               /* no */
			f.autocapitalizationType = i == 4 ? 1 : 0;              /* words, none */
			f.keyboardType = i == 0 ? UIKeyboardTypeURL : i == 1 ? 4 /* digits */ : 0;
			f.secureTextEntry = i == 3;
			[all addObject:f];
		}
		_fields = all;
		_tls = [[UISwitch alloc] initWithFrame:CGRectZero];
		_tls.on = [c[@"tls"] boolValue];
	}
	return self;
}
- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = @"Home Assistant";
	((UINavigationItem *)self.navigationItem).rightBarButtonItem =
		[[UIBarButtonItem alloc] initWithBarButtonSystemItem:3 /* save */ target:self action:@selector(store)];
}
- (void)store
{
	NSMutableDictionary *d = [@{@"tls": _tls.on ? @YES : @NO} mutableCopy];
	for (int i = 0; i < 6; i++) {
		NSString *t = _fields[i].text ?: @"";
		if (i != 3)
			t = [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
		if (i == 1)
			d[@"port"] = @(t.length ? t.intValue : 1883);
		else if (i != 3 || t.length)            /* an empty password: as it is */
			d[brokerKeys[i]] = t;
	}
	if (_on)
		d[@"on"] = @YES;
	NSString *wrong = [_mqtt change:d byNetwork:NO];
	if (!wrong) {
		[self.navigationController popViewControllerAnimated:YES];
		return;
	}
	UIAlertController *a = [UIAlertController alertControllerWithTitle:@"That does not look right" message:wrong preferredStyle:UIAlertControllerStyleAlert];
	[a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
	[self presentViewController:a animated:YES completion:nil];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 6; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 1 ? 2 : 1; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s
{
	return @[@"MQTT broker", @"Port", @"User name", @"Password", @"Name of this frame", @"Discovery prefix"][s];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s
{
	return s == 1 ? @"Without encryption, whoever can listen in your network can read the password. With it, often on port 8883, the broker needs a certificate this device trusts."
		: s == 5 ? @"Leave it as it is, unless you changed it in Home Assistant." : nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p
{
	UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:0 reuseIdentifier:nil];
	c.selectionStyle = UITableViewCellSelectionStyleNone;
	if (p.row) {
		c.textLabel.text = @"Encrypted (TLS)";
		c.accessoryView = _tls;
	} else {
		[c.contentView addSubview:_fields[p.section]];
	}
	return c;
}
@end

@implementation SettingsController {
	Store *_store;
	NSMutableDictionary<NSNumber *, UILabel *> *_values;
	BOOL _sure;             /* about a new token */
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
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self refresh]; }
- (void)showStorage
{
	[self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:STORAGE] atScrollPosition:1 animated:NO];
}
- (void)showRemote
{
	for (int i = 0; i < 2; i++) {   /* the first time it only guesses how high the rows are */
		[self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:REMOTE] atScrollPosition:1 animated:NO];
		[self.tableView layoutIfNeeded];
	}
}
- (void)editBroker { [self editBroker:NO]; }
- (void)editBroker:(BOOL)on
{
	[self.navigationController pushViewController:[[BrokerController alloc] initWithMqtt:_mqtt on:on] animated:YES];
}
- (void)editMix:(Mix *)mix
{
	[self.navigationController pushViewController:[[MixController alloc] initWithStore:_store mix:mix] animated:YES];
}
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
	case T_LIMIT:   return _store.limitMB ? [NSString stringWithFormat:@"%.0f GB", ceil(_store.limitMB / 1000)] : @"automatic";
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
	case T_LIMIT:
		_store.limitMB = s.value * 1000;
		/* once it stays put: 1 GB on the way to 10 must not delete anything */
		[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(limitSet) object:nil];
		[self performSelector:@selector(limitSet) withObject:nil afterDelay:3];
		break;
	case T_FROM:    _store.nightStart = s.value; break;
	case T_TO:      _store.nightEnd = s.value; break;
	}
	_values[@(s.tag)].text = [[self textFor:s.tag] stringByAppendingString:@"   "];
	[_store save];
}

- (void)limitSet
{
	if (self.syncNow)
		self.syncNow();
}

- (void)switched:(UISwitch *)s
{
	NSInteger row = s.tag - SOURCE_TAG;
	if (s.tag == T_SHUFFLE)
		_store.shuffle = s.on;
	else if (s.tag == T_OFFLINE)
		_store.offlineBanner = s.on;
	else if (s.tag == T_NIGHT)
		_store.night = s.on;
	else if (s.tag == T_REMOTE) {
		_remote.on = s.on;
		_sure = NO;
		[self performSelector:@selector(refresh) withObject:nil afterDelay:0.4];
		return;
	} else if (s.tag == T_HOME) {
		if ([_mqtt change:@{@"on": s.on ? @YES : @NO} byNetwork:NO])    /* no broker yet */
			[self editBroker:YES];
		[self performSelector:@selector(refresh) withObject:nil afterDelay:0.4];
		return;
	} else if (row >= 0 && row < (NSInteger)_store.sources.count) {
		_store.sources[row].enabled = s.on;
		if (s.on && self.syncNow)
			self.syncNow();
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
	case SHOW:      return _store.choices.count + 1;
	case STORAGE:   return 2;
	case SLIDESHOW: return 3;
	case SYNC:      return 3;
	case NIGHT:     return 3;
	case HOME:      return 2;
	case REMOTE:    return _remote.on ? 5 : 1;
	default:        return 1;
	}
}

- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s
{
	switch (s) {
	case SOURCES:   return @"Photo sources";
	case SHOW:      return @"Album to show";
	case STORAGE:   return @"Storage";
	case SLIDESHOW: return @"Slideshow";
	case SYNC:      return @"New photos";
	case NIGHT:     return @"Dark at night";
	case HOME:      return @"Home Assistant";
	case REMOTE:    return @"Remote control";
	default:        return @"Use this iPad for something else";
	}
}

- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s
{
	if (s == SOURCES)
		return @"The address of an immich-slideshow server, as you would open it in Safari. Tap a source to change or delete it. One that is off is neither shown nor checked.";
	if (s == SHOW)
		return @"The default, also after a restart. To show another one just for now, tap the photo, then Albums. A mix combines several.";
	if (s == STORAGE)
		return _store.streamingText ?: @"Automatic uses the free space but leaves 2 GB. Albums that do not fit are streamed ahead: a part of each is kept here and replaced as it is shown.";
	if (s == SYNC)
		return @"After 15 minutes without a server, a red line at the top says so. Turn it off to use the frame where the server is never available; photos on this iPad keep playing.";
	if (s == HOME)
		return @"Shows this frame in Home Assistant through an MQTT broker, with the albums to pick from and buttons to page, pause and check for new photos.";
	if (s == REMOTE)
		return @"Lets a computer in your home network that has the token control this frame and change its settings. Encrypted with a key made on this device, so programs have to be told to accept that key. For the home network only: never open it to the internet.";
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
	case SHOW: {
		NSArray *all = _store.choices;
		if (r >= (NSInteger)all.count)
			return [self cell:@"New mix\u2026" detail:nil toggle:0 on:NO];
		BOOL on = [all[r] isEqual:[_store usable:_store.showDefault]];
		UITableViewCell *c = [self cell:[_store nameOf:all[r]] detail:on ? @"\u2713 default" : nil toggle:0 on:NO];
		if ([self mixAt:r])
			c.accessoryType = UITableViewCellAccessoryDetailButton;
		return c;
	}
	case STORAGE:
		if (r == 0)
			return [self cell:@"Limit for saved photos" step:T_LIMIT value:ceil(_store.limitMB / 1000) from:0 to:1000 by:1];
		return [self cell:_store.streaming ? @"Streaming ahead" : @"Whole albums saved" detail:_store.storageText toggle:0 on:NO];
	case SLIDESHOW:
		if (r == 0)
			return [self cell:@"Show each photo for" step:T_SECONDS value:_store.seconds from:3 to:3600 by:1];
		if (r == 1)
			return [self cell:@"Crossfade" step:T_FADE value:_store.fade from:0 to:5 by:0.5];
		return [self cell:@"Shuffle" detail:nil toggle:T_SHUFFLE on:_store.shuffle];
	case SYNC:
		if (r == 0)
			return [self cell:@"Check for new photos" step:T_SYNC value:_store.syncMinutes from:5 to:1440 by:5];
		if (r == 2)
			return [self cell:@"Show \u201cServer offline\u201d" detail:nil toggle:T_OFFLINE on:_store.offlineBanner];
		return [self cell:_store.syncing ? @"Checking\u2026" : @"Check now" detail:nil toggle:0 on:NO];
	case NIGHT:
		if (r == 0)
			return [self cell:@"Black screen at night" detail:nil toggle:T_NIGHT on:_store.night];
		if (r == 1)
			return [self cell:@"From" step:T_FROM value:_store.nightStart from:0 to:1410 by:30];
		return [self cell:@"Until" step:T_TO value:_store.nightEnd from:0 to:1410 by:30];
	case HOME:
		if (r == 0)
			return [self cell:@"Show in Home Assistant" detail:_mqtt.status toggle:T_HOME on:_mqtt.on];
		return [self cell:@"Broker and name\u2026" detail:[_mqtt.settings[@"host"] length] ? _mqtt.settings[@"host"] : nil toggle:0 on:NO];
	case REMOTE: {
		NSString *ip = [Remote address], *token = _remote.token, *pin = _remote.pin ?: @"\u2026", *address = ip ? [NSString stringWithFormat:@"https://%@:%d", ip, REMOTE_PORT] : @"No network";
#ifdef SCREENS                          /* the same in every picture */
		address = @"https://192.0.2.10:8181";
		token = @"fake-fake-fake-fake-fake-fake-fake";
		pin = @"sha256//ZmFrZS1mYWtlLWZha2UtZmFrZS1mYWtlLWZha2UtZmE=";
#endif
		if (r == 0)
			return [self cell:@"Control over the network" detail:_remote.problem toggle:T_REMOTE on:_remote.on];
		if (r == 4)
			return [self cell:_sure ? @"Tap again: the old token stops working" : @"New token\u2026" detail:nil toggle:0 on:NO];
		UITableViewCell *c = [self cell:r == 1 ? address : r == 2 ? token : pin detail:r == 1 ? @"Address" : r == 2 ? @"Token" : @"Key of this device, for clients to check" toggle:0 on:NO];
		c.textLabel.font = [UIFont fontWithName:@"Menlo" size:14];
		c.selectionStyle = UITableViewCellSelectionStyleNone;
		return c;
	}
	default: {
		time_t until = [self pausedUntil];
		char when[16];
		strftime(when, sizeof when, "%H:%M", localtime(&until));
		return [self cell:until ? @"Bring the frame back as usual" : @"Stay away for 30 minutes"
			   detail:until ? [NSString stringWithFormat:@"The frame stays away until %s once you press Home", when] : nil toggle:0 on:NO];
	}
	}
}

- (Mix *)mixAt:(NSInteger)row
{
	NSArray *all = _store.choices;
	for (Mix *m in _store.mixes)
		if (row < (NSInteger)all.count && [m.mid isEqual:all[row]])
			return m;
	return nil;
}

- (void)tableView:(UITableView *)t accessoryButtonTappedForRowWithIndexPath:(NSIndexPath *)p
{
	[self editMix:[self mixAt:p.row]];
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p
{
	[t deselectRowAtIndexPath:p animated:YES];
	if (p.section == SHOW) {
		NSArray *all = _store.choices;
		if (p.row >= (NSInteger)all.count)
			return [self editMix:nil];
		_store.showDefault = all[p.row];
		_store.showNow = nil;
		[_store save];
		[self refresh];
	} else if (p.section == SOURCES) {
		[self edit:p.row < (NSInteger)_store.sources.count ? _store.sources[p.row] : nil];
	} else if (p.section == SYNC && p.row == 1) {
		if (self.syncNow)
			self.syncNow();
		[self refresh];
	} else if (p.section == HOME && p.row == 1) {
		[self editBroker:NO];
	} else if (p.section == REMOTE && p.row == 4) {
		if (_sure)
			[_remote renew];
		_sure = !_sure;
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
			[self->_store moveSource:s to:u];
			s.name = n.length ? n : [NSURL URLWithString:u].host;
		}
		[self saved];
	}]];
	if (s)
		[a addAction:[UIAlertAction actionWithTitle:@"Switch off and remove its photos" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
			[self->_store purge:s];
			[self saved];
		}]];
	if (s)
		[a addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
			[self->_store removeSource:s];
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
