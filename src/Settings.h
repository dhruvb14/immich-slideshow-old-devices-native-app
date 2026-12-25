#import "UIKitMini.h"
#import "Store.h"
@interface SettingsController : UITableViewController
- (instancetype)initWithStore:(Store *)store;
@property(copy) void (^syncNow)(void);
@property(copy) void (^closed)(void);
+ (BOOL)awayForGood:(Store *)store;     /* "Stay away until I switch it back on" */
- (void)showStorage;            /* scroll there */
- (void)showStaying;
- (void)editMix:(Mix *)mix;       /* nil: a new one */
@end
