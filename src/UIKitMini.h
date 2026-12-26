/*
 * The part of UIKit this app uses.  The Command Line Tools have no iOS SDK, and
 * no current SDK has armv7; Foundation's own headers come from the macOS SDK.
 */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
NS_ASSUME_NONNULL_BEGIN

typedef struct { CGFloat top, left, bottom, right; } UIEdgeInsets;
@class UIView, UIWindow, UIViewController, UINavigationController, UITableView, UITableViewCell, UIFont, UIColor, UIImage;

enum { UIFlexWidth = 1 << 1, UIFlexHeight = 1 << 4, UIFlexLeft = 1 << 0, UIFlexRight = 1 << 2,
       UIFlexTop = 1 << 3, UIFlexBottom = 1 << 5 };
enum { UIControlEventTouchUpInside = 1 << 6, UIControlEventValueChanged = 1 << 12 };
enum { UIControlStateNormal = 0 };
enum { UIViewContentModeScaleAspectFit = 1, UIViewContentModeScaleAspectFill = 2 };
enum { UITextAlignmentCenter = 1 };
enum { UIModalPresentationFormSheet = 2 };
enum { UIAlertControllerStyleAlert = 1 };
enum { UIAlertActionStyleDefault = 0, UIAlertActionStyleCancel = 1, UIAlertActionStyleDestructive = 2 };
enum { UITableViewStyleGrouped = 1 };
enum { UITableViewCellStyleValue1 = 1, UITableViewCellStyleSubtitle = 3 };
enum { UITableViewCellAccessoryNone = 0, UITableViewCellAccessoryDisclosureIndicator = 1,
       UITableViewCellAccessoryCheckmark = 3, UITableViewCellAccessoryDetailButton = 4 };
enum { UITableViewCellSelectionStyleNone = 0 };
enum { UISwipeRight = 1, UISwipeLeft = 2 };
enum { UIKeyboardTypeURL = 3 };
enum { UIBarButtonSystemItemDone = 0 };
enum { UIInterfaceOrientationMaskAll = 30 };

@interface UIResponder : NSObject
@end

@interface UIColor : NSObject
+ (UIColor *)colorWithWhite:(CGFloat)w alpha:(CGFloat)a;
+ (UIColor *)blackColor; + (UIColor *)whiteColor; + (UIColor *)grayColor; + (UIColor *)redColor;
+ (UIColor *)colorWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a;
@end
@interface UIFont : NSObject
+ (UIFont *)systemFontOfSize:(CGFloat)s;
+ (nullable UIFont *)fontWithName:(NSString *)n size:(CGFloat)s;
@end
@interface UIImage : NSObject
+ (nullable UIImage *)imageWithContentsOfFile:(NSString *)p;
+ (UIImage *)imageWithCGImage:(CGImageRef)i;
@property(readonly, nullable) CGImageRef CGImage;
@property(readonly) CGSize size;
- (void)drawAtPoint:(CGPoint)p;
@end
void UIGraphicsBeginImageContextWithOptions(CGSize size, BOOL opaque, CGFloat scale);
UIImage *_Nullable UIGraphicsGetImageFromCurrentImageContext(void);
void UIGraphicsEndImageContext(void);

@interface UIGestureRecognizer : NSObject
- (instancetype)initWithTarget:(nullable id)t action:(nullable SEL)a;
@end
@interface UITapGestureRecognizer : UIGestureRecognizer
@end
@interface UISwipeGestureRecognizer : UIGestureRecognizer
@property NSUInteger direction;
@end

@interface UIView : UIResponder
- (void)layoutIfNeeded;
- (CGSize)sizeThatFits:(CGSize)s;
- (instancetype)initWithFrame:(CGRect)f;
@property CGRect frame; @property CGRect bounds; @property CGPoint center;
@property CGFloat alpha; @property(getter=isHidden) BOOL hidden; @property BOOL clipsToBounds;
@property NSUInteger autoresizingMask; @property NSInteger contentMode; @property NSInteger tag;
@property(copy, nullable) UIColor *backgroundColor;
@property(getter=isUserInteractionEnabled) BOOL userInteractionEnabled;
@property(readonly, nullable) UIWindow *window;
- (void)addSubview:(UIView *)v; - (void)bringSubviewToFront:(UIView *)v; - (void)removeFromSuperview;
- (void)addGestureRecognizer:(UIGestureRecognizer *)g;
+ (void)setAnimationsEnabled:(BOOL)on;
+ (void)animateWithDuration:(NSTimeInterval)d animations:(void (^)(void))a completion:(void (^_Nullable)(BOOL))c;
@end
@interface UIImageView : UIView
@property(strong, nullable) UIImage *image;
@end
@interface UILabel : UIView
@property(copy, nullable) NSString *text; @property(strong) UIFont *font; @property(strong) UIColor *textColor;
@property NSInteger textAlignment; @property NSInteger numberOfLines;
@end
@interface UIControl : UIView
- (void)addTarget:(nullable id)t action:(SEL)a forControlEvents:(NSUInteger)e;
@property(getter=isEnabled) BOOL enabled;
@end
@interface UIButton : UIControl
+ (instancetype)buttonWithType:(NSInteger)t;
- (void)setTitle:(nullable NSString *)t forState:(NSUInteger)s;
- (void)setTitleColor:(nullable UIColor *)c forState:(NSUInteger)s;
@property(readonly, nullable) UILabel *titleLabel;
@end
@interface UISwitch : UIControl
@property(getter=isOn) BOOL on;
@end
@interface UIStepper : UIControl
@property double value, minimumValue, maximumValue, stepValue; @property BOOL wraps;
@end
@interface UITextField : UIControl
@property(copy, nullable) NSString *text, *placeholder;
@property(getter=isSecureTextEntry) BOOL secureTextEntry;
@property NSInteger keyboardType, autocorrectionType, autocapitalizationType, clearButtonMode;
@end

@interface UIViewController : UIResponder
@property(strong) UIView *view; @property(copy, nullable) NSString *title;
@property NSInteger modalPresentationStyle;
@property(readonly, nullable) UIViewController *presentedViewController;
@property(readonly) id navigationItem; @property(readonly, nullable) UINavigationController *navigationController;
- (void)viewDidLoad; - (void)viewDidLayoutSubviews; - (void)viewWillAppear:(BOOL)a; - (void)viewDidDisappear:(BOOL)a;
- (void)presentViewController:(UIViewController *)v animated:(BOOL)a completion:(void (^_Nullable)(void))c;
- (void)dismissViewControllerAnimated:(BOOL)a completion:(void (^_Nullable)(void))c;
@end
@interface UINavigationController : UIViewController
- (instancetype)initWithRootViewController:(UIViewController *)v;
@property(readonly) NSArray<UIViewController *> *viewControllers;
- (void)pushViewController:(UIViewController *)v animated:(BOOL)a;
- (nullable UIViewController *)popViewControllerAnimated:(BOOL)a;
@end
@interface UIBarButtonItem : NSObject
- (instancetype)initWithBarButtonSystemItem:(NSInteger)i target:(nullable id)t action:(nullable SEL)a;
@end
@interface UINavigationItem : NSObject
@property(strong, nullable) UIBarButtonItem *rightBarButtonItem;
@end
@interface UIAlertAction : NSObject
+ (instancetype)actionWithTitle:(NSString *)t style:(NSInteger)s handler:(void (^_Nullable)(UIAlertAction *))h;
@end
@interface UIAlertController : UIViewController
+ (instancetype)alertControllerWithTitle:(nullable NSString *)t message:(nullable NSString *)m preferredStyle:(NSInteger)s;
- (void)addAction:(UIAlertAction *)a;
- (void)addTextFieldWithConfigurationHandler:(void (^_Nullable)(UITextField *))h;
@property(readonly, nullable) NSArray<UITextField *> *textFields;
@end

@interface NSIndexPath (UIKitMini)
+ (NSIndexPath *)indexPathForRow:(NSInteger)r inSection:(NSInteger)s;
@property(readonly) NSInteger section, row;
@end
@interface UITableViewCell : UIView
- (instancetype)initWithStyle:(NSInteger)s reuseIdentifier:(nullable NSString *)r;
@property(readonly, nullable) UILabel *textLabel, *detailTextLabel; @property(readonly) UIView *contentView;
@property(strong, nullable) UIView *accessoryView; @property NSInteger accessoryType, selectionStyle, indentationLevel;
@end
@interface UITableView : UIView
@property BOOL showsVerticalScrollIndicator;
- (void)reloadData;
- (void)scrollToRowAtIndexPath:(NSIndexPath *)p atScrollPosition:(NSInteger)s animated:(BOOL)a; - (void)deselectRowAtIndexPath:(NSIndexPath *)p animated:(BOOL)a;
@end
@interface UITableViewController : UIViewController
- (instancetype)initWithStyle:(NSInteger)s;
@property(strong) UITableView *tableView;
@end

@interface UIDevice : NSObject
+ (UIDevice *)currentDevice;
@property(readonly) NSString *systemVersion;
@end
@interface UIScreen : NSObject
+ (UIScreen *)mainScreen;
@property(readonly) CGRect bounds; @property CGFloat brightness;
@end
@interface UIWindow : UIView
@property(strong, nullable) UIViewController *rootViewController;
- (void)makeKeyAndVisible;
@end
@interface UIApplication : UIResponder
+ (UIApplication *)sharedApplication;
@property(getter=isIdleTimerDisabled) BOOL idleTimerDisabled;
@end
int UIApplicationMain(int argc, char *_Nullable *_Nonnull argv, NSString *_Nullable p, NSString *_Nullable d);
NS_ASSUME_NONNULL_END
