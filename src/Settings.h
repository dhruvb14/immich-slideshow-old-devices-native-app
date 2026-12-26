#import "UIKitMini.h"
#import "Mqtt.h"
@interface SettingsController : UITableViewController
- (instancetype)initWithStore:(Store *)store;
@property(strong) Mqtt *mqtt;
@property(strong) Remote *remote;
@property(copy) void (^syncNow)(void);
@property(copy) void (^closed)(void);
+ (BOOL)away:(Store *)store;
+ (BOOL)awayForGood:(Store *)store;     /* "Stay away until I switch it back on" */
- (void)showStorage;            /* scroll there */
- (void)showStaying;
- (void)showRemote;
- (void)editMix:(Mix *)mix;       /* nil: a new one */
@end
