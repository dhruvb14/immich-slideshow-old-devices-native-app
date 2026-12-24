/* Settings, the local photo cache and syncing.  Foundation only, so that
   test/run.sh can run it on a Mac. */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

extern NSString *const StoreChanged;   /* posted on the main thread */

@interface Source : NSObject
@property(copy) NSString *sid, *name, *url;
@property BOOL enabled;
@end

@interface Store : NSObject
- (instancetype)initWithFolder:(NSString *)folder;
@property(readonly) NSString *folder;

/* settings: main thread only; call save after a change */
@property(readonly) NSMutableArray<Source *> *sources;
@property double seconds, fade;
@property int syncMinutes, nightStart, nightEnd;    /* minutes after midnight */
@property BOOL shuffle, night;
- (void)save;
- (BOOL)isNightAt:(NSDate *)date;
- (Source *)addSourceNamed:(NSString *)name url:(NSString *)url;
+ (NSString *)cleanURL:(NSString *)typed;           /* nil when it is not one */

/* cached photos of the enabled sources for a screen size, as file paths */
- (NSArray<NSString *> *)photosForSize:(CGSize)size;
- (NSString *)statusOf:(Source *)source;

/* one sync at a time; done runs on the main thread, ok = every source worked */
@property(readonly) BOOL syncing;
- (void)syncForSize:(CGSize)size done:(void (^)(BOOL ok))done;
- (void)log:(NSString *)line;

+ (NSArray<NSString *> *)photoIDsIn:(NSData *)data; /* manifest or page; nil if neither */
@end
