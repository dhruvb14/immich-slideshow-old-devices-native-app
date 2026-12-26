/* What a broker's certificate says, for somebody to read before they trust it.  Foundation
   only, so that test/run.sh can run it on a Mac. */
#import <Foundation/Foundation.h>

/* fingerprint: SHA-256 of all of it; subject, issuer, own (nobody else vouches for it), names
   and more (how many of them are left out), from, until: null when it cannot be read; forHost */
NSDictionary *certificateInfo(NSData *der, NSString *host);
NSString *certificateDay(NSString *t);           /* from or until, for reading */
/* of the settings of Mqtt: how it is with the certificate; nil: there is none */
NSString *certificateState(NSDictionary *mqtt);
BOOL certificateRefused(NSDictionary *mqtt);
NSString *fingerprint(NSString *hex);           /* as openssl prints it, in 4 lines */
/* what is wrong with it, in words for the person who looks at it; nil: nothing */
NSString *certificateFlaw(NSDictionary *info, double now);
