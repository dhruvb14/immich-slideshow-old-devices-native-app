/* This device's own key and self-signed certificate, and TLS 1.2 under a connection. */
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <Security/SecureTransport.h>

/* All of it stays in memory: the keychain is never touched. */
@interface Identity : NSObject
+ (instancetype)fresh;                  /* nil when this system cannot */
- (instancetype)initWithKey:(NSData *)key cert:(NSData *)cert;  /* nil when they are no good */
@property(readonly) NSData *key, *cert; /* the key: 04, X, Y, private; the certificate: DER */
@property(readonly) NSString *pin;      /* as curl --pinnedpubkey takes it */
@property(readonly) NSArray *certs;     /* for SSLSetCertificate */
@end

/* A server's side of one connection, with functions that wait; NULL when that fails. */
SSLContextRef tlsServer(Identity *i, SSLConnectionRef c, SSLReadFunc read, SSLWriteFunc write) CF_RETURNS_RETAINED;
