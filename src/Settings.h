#import "UIKitMini.h"
#import "Store.h"
@interface SettingsController : UITableViewController
- (instancetype)initWithStore:(Store *)store;
@property(copy) void (^syncNow)(void);
@property(copy) void (^closed)(void);
@end
