/* Home Assistant, over MQTT 3.1.1: one connection out to a broker, off until switched on
   (docs/remote-control.md).  Foundation only, so that test/run.sh can run it on a Mac. */
#import "Remote.h"

@interface Mqtt : NSObject
/* second: how long one lasts, for tests in a hurry */
- (instancetype)initWithStore:(Store *)store frame:(id<RemoteFrame>)frame second:(double)second;
/* all on the main thread */
@property(readonly) BOOL on;
@property(readonly) NSString *status;           /* what the connection is doing; nil when off */
@property(readonly) NSDictionary *settings;     /* all but the password; certificate: the one last shown, and who trusts it */
/* Some of them, and password; nil, or what is wrong, and then nothing was changed.
   accepted: the fingerprint of the one certificate to trust although the system does not, or null.
   byNetwork: a new address or certificate does not get the password that was meant for the old one. */
- (NSString *)change:(NSDictionary *)some byNetwork:(BOOL)net;
- (void)start;                                  /* connects, when it is on and does not yet */
- (void)stop;                                   /* until start; says that the frame is away */
- (void)changed:(BOOL)now;                      /* something was; now: the user is waiting for it */
@end
