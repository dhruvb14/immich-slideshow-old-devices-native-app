/* Settings, the local photo cache and syncing.  Foundation only, so that
   test/run.sh can run it on a Mac. */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

extern NSString *const StoreChanged;   /* posted on the main thread */

@interface Source : NSObject
@property(copy) NSString *sid, *name, *url;
@property BOOL enabled;
@end

/* A saved combination of sources */
@interface Mix : NSObject
@property(copy) NSString *mid, *name;
@property(copy) NSArray<NSString *> *sids;
@end

@interface Store : NSObject
- (instancetype)initWithFolder:(NSString *)folder;
@property(readonly) NSString *folder;

/* settings: main thread only; call save after a change */
@property(readonly) NSMutableArray<Source *> *sources;
@property(readonly) NSMutableArray<Mix *> *mixes;
@property double seconds, fade;
@property int syncMinutes, nightStart, nightEnd;    /* minutes after midnight */
@property BOOL shuffle, night;
@property double limitMB;               /* for saved photos; 0: all but the last 2 GB */
@property BOOL offlineBanner;
@property double offlineMinutes;        /* without a server before offlineText says so */
- (void)save;
- (NSDictionary *)settings;             /* as config.json has them */
/* Takes over some settings, as in config.json: all of them, or none.  Returns nil, or what is wrong. */
- (NSString *)change:(NSDictionary *)some;
- (BOOL)isNightAt:(NSDate *)date;
- (Source *)addSourceNamed:(NSString *)name url:(NSString *)url;
- (void)removeSource:(Source *)source;
- (void)purge:(Source *)source;     /* switch it off and delete its saved photos */
- (void)moveSource:(Source *)source to:(NSString *)url;     /* keeps its place in mixes */

/* What to show: ShowAll, a source's sid or a mix's mid.  showNow is for the
   moment, nil = the default, and is not saved. */
extern NSString *const ShowAll;
@property(copy) NSString *showDefault, *showNow;
- (NSArray<NSString *> *)choices;           /* those with a source that is on */
- (NSString *)nameOf:(NSString *)choice;
- (NSString *)usable:(NSString *)choice;    /* itself, or ShowAll when it is gone or off */
- (NSString *)showing;
+ (NSString *)cleanURL:(NSString *)typed;           /* nil when it is not one */

/* Cached photos of what is showing, for a screen size, as file paths, in the order to
   show them: those not shown yet in this round.  When there are none, a new round
   begins with all. */
- (NSArray<NSString *> *)photosForSize:(CGSize)size;
- (NSUInteger)countForSize:(CGSize)size;
- (void)shown:(NSString *)path;         /* one of them was on screen: not again until all the others were */
- (void)saveSeen;                       /* now and then, not for every photo: flash wears out */
- (void)drop:(NSString *)path;          /* one of them is damaged: fetch it again */
- (NSString *)statusOf:(Source *)source;

/* When the albums that are on do not fit in the limit, the store streams ahead:
   each keeps an equal share, and photos that were shown make room for the next. */
@property(readonly) BOOL streaming;
@property(readonly) BOOL wantsMore;     /* enough were shown to be worth a sync */
- (NSString *)storageText;
- (NSString *)streamingText;            /* nil when everything fits */
- (NSString *)offlineText;              /* nil when there is nothing to say */
- (void)probe:(void (^)(void))lost;     /* a quick look; lost runs when a server stopped answering */

/* one sync at a time; done runs on the main thread, ok = every source worked */
@property(readonly) BOOL syncing;
- (void)syncForSize:(CGSize)size done:(void (^)(BOOL ok))done;
- (void)log:(NSString *)line;

/* what the remote control tells: no addresses, those are settings */
- (NSArray *)sourceStates;
- (NSDictionary *)storageState;
id iso(double t);                       /* the time in seconds; null for 0 */

+ (NSArray<NSString *> *)photoIDsIn:(NSData *)data; /* manifest or page; nil if neither */
@end
