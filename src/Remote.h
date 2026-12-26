/* The remote control: a small HTTPS server, off until switched on
   (docs/remote-control.md).  Foundation only, so that test/run.sh can run it on a Mac. */
#import "Store.h"
#define REMOTE_PORT 8181

/* The slideshow; all of it is called on the main thread. */
@protocol RemoteFrame
- (NSDictionary *)remoteState;
/* next, previous, pause, resume, check; album, settings: they changed.  Returns nil, or why not */
- (NSString *)press:(NSString *)button;
- (NSString *)cannotRestart;            /* why the app could not open again; nil when it can */
- (void)restart;
- (NSString *)beHome:(BOOL)on;          /* the home screen of the device; nil, or why not */
@end

@class Mqtt;

@interface Remote : NSObject
- (instancetype)initWithStore:(Store *)store frame:(id<RemoteFrame>)frame port:(int)port;
/* main thread */
@property(nonatomic) BOOL on;           /* kept, as is the token */
@property(readonly) NSString *token;    /* made when it is first switched on */
@property(readonly) NSString *user;     /* who may log in on the web page, with the token as the password */
- (BOOL)rename:(NSString *)user;        /* NO: 1 to 32 letters, digits, ., - and _ are needed */
@property(readonly) NSString *problem;  /* nil when all is well */
@property(readonly) NSString *pin;      /* of this device's key, which is made then too; nil until it is there */
- (void)renew;                          /* a new token; the old one stops working at once */
- (void)start;                          /* listens, when it is on and does not yet */
- (void)stop;                           /* closes the port and every connection */
@property(weak) Mqtt *mqtt;             /* whose settings can be read and changed here too */
+ (NSString *)address;                  /* this device's in the home network, or nil */
@end

/* for now: an id of the store's choices, or nil for the default.  Returns nil, or why not */
NSString *showAlbum(Store *store, id<RemoteFrame> frame, NSString *album);
/* for no other app; NO when that fails */
BOOL savePrivately(NSData *d, NSString *file);

/* Which connection makes room for a new one: its place in the list, -1 when there is
   room, -2 when the new one has to go.  Each in the list is {peer, stage}, oldest first. */
enum { READING, WRONG, GOOD };          /* WRONG: waits before it hears so */
NSInteger makesRoom(NSArray<NSArray *> *open, NSString *peer);

/* Why and when the app ended last time, as far as iOS tells: beat, the last sign of life
   then; started, this time; both in seconds.  nil when there was no last time. */
NSDictionary *lastEnd(double beat, BOOL inFront, BOOL byRemote, double boot, double started, NSString *keeperLog, NSString *reports);
