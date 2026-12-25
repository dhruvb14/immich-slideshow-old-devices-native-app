#import "UIKitMini.h"
#import "Remote.h"
@interface SettingsController : UITableViewController
- (instancetype)initWithStore:(Store *)store;
@property(strong) Remote *remote;
@property(copy) void (^syncNow)(void);
@property(copy) void (^closed)(void);
- (void)showStorage;            /* scroll there */
- (void)showRemote;
- (void)editMix:(Mix *)mix;       /* nil: a new one */
@end
