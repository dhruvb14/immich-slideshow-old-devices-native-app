#define __STDC_WANT_LIB_EXT1__ 1        /* memset_s */
#import "Tls.h"
#include <CommonCrypto/CommonDigest.h>
#include <dlfcn.h>
#include <string.h>
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

/* iOS 9 has these but does not declare them; what is missing makes the remote control
   say so and stay off.  The first four are in CommonCrypto/CommonECCryptor.h, the others
   in Security's SecECKey.h and SecIdentityPriv.h, all in Apple's published sources. */
static int32_t (*ecPair)(size_t bits, void **pub, void **priv);
static int32_t (*ecExport)(uint32_t format, void *out, size_t *len, uint32_t type, void *key);
static int32_t (*ecSign)(void *key, const void *hash, size_t n, void *out, size_t *len);
static void (*ecRelease)(void *key);
static SecKeyRef (*secKey)(CFAllocatorRef a, const uint8_t *key, CFIndex n, uint32_t encoding);
static SecIdentityRef (*secIdentity)(CFAllocatorRef a, SecCertificateRef c, SecKeyRef k);
#define EXPORT_BINARY 0
#define EXPORT_PRIVATE 1
#define ENCODING_BYTES 7

static BOOL look(void)
{
	static BOOL all;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		*(void **)&ecPair = dlsym(RTLD_DEFAULT, "CCECCryptorGeneratePair");
		*(void **)&ecExport = dlsym(RTLD_DEFAULT, "CCECCryptorExportKey");
		*(void **)&ecSign = dlsym(RTLD_DEFAULT, "CCECCryptorSignHash");
		*(void **)&ecRelease = dlsym(RTLD_DEFAULT, "CCECCryptorRelease");
		*(void **)&secKey = dlsym(RTLD_DEFAULT, "SecKeyCreateECPrivateKey");
		*(void **)&secIdentity = dlsym(RTLD_DEFAULT, "SecIdentityCreate");
		all = ecPair && ecExport && ecSign && ecRelease && secKey && secIdentity;
	});
	return all;
}

#pragma mark the certificate

static NSData *der(int tag, NSArray<NSData *> *parts)
{
	NSMutableData *in = [NSMutableData new], *out = [NSMutableData new];
	for (NSData *p in parts)
		[in appendData:p];
	NSUInteger n = in.length;
	uint8_t h[4] = {tag, n}, len = 2;
	if (n > 255) { h[1] = 0x82; h[2] = n >> 8; h[3] = n; len = 4; }
	else if (n > 127) { h[1] = 0x81; h[2] = n; len = 3; }
	[out appendBytes:h length:len];
	[out appendData:in];
	return out;
}
#define BYTES(...) ({ static const uint8_t b_[] = {__VA_ARGS__}; [NSData dataWithBytes:b_ length:sizeof b_]; })
static NSData *ascii(NSString *s) { return [s dataUsingEncoding:NSASCIIStringEncoding]; }

/* what a pin is made of: the public key with its kind, P-256 */
static NSData *publicKey(NSData *key)
{
	NSData *kind = BYTES(6, 7, 0x2a, 0x86, 0x48, 0xce, 0x3d, 2, 1), *curve = BYTES(6, 8, 0x2a, 0x86, 0x48, 0xce, 0x3d, 3, 1, 7);
	NSData *bits = der(3, @[BYTES(0), [key subdataWithRange:NSMakeRange(0, 65)]]);
	return der(0x30, @[der(0x30, @[kind, curve]), bits]);
}

static NSData *certificate(NSData *key, NSData *(^sign)(NSData *))
{
	NSData *kind = der(0x30, @[BYTES(6, 8, 0x2a, 0x86, 0x48, 0xce, 0x3d, 4, 3, 2)]);       /* ECDSA with SHA-256 */
	NSData *cn = BYTES(6, 3, 0x55, 4, 3), *san = BYTES(6, 3, 0x55, 0x1d, 0x11), *v3 = BYTES(2, 1, 2);
	NSData *name = der(0x30, @[der(0x31, @[der(0x30, @[cn, der(12, @[ascii(@"photo-frame")])])])]);
	uint8_t hash[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256(key.bytes, 65, hash);
	hash[0] = (hash[0] & 0x3f) | 0x40;      /* the serial number: positive, and no zero in front */
	/* for as long as can be: the clock of an old device is often wrong */
	NSData *time = der(0x30, @[der(23, @[ascii(@"000101000000Z")]), der(23, @[ascii(@"491231235959Z")])]);
	NSData *alt = der(0x30, @[san, der(4, @[der(0x30, @[der(0x82, @[ascii(@"photo-frame")])])])]);
	NSData *body = der(0x30, @[der(0xa0, @[v3]), der(2, @[[NSData dataWithBytes:hash length:16]]), kind, name, time, name,
				   publicKey(key), der(0xa3, @[der(0x30, @[alt])])]);
	NSData *signature = sign(body);
	return signature ? der(0x30, @[body, kind, der(3, @[BYTES(0), signature])]) : nil;
}

@implementation Identity

+ (instancetype)fresh
{
	void *pub = NULL, *priv = NULL;
	uint8_t b[256];
	size_t n = sizeof b;
	NSData *key = nil, *cert = nil;
	if (!look() || ecPair(256, &pub, &priv))
		return nil;
	if (!ecExport(EXPORT_BINARY, b, &n, EXPORT_PRIVATE, priv) && n == 97) {
		key = [NSData dataWithBytes:b length:n];
		cert = certificate(key, ^NSData *(NSData *body) {
			uint8_t hash[CC_SHA256_DIGEST_LENGTH], s[128];
			size_t len = sizeof s;
			CC_SHA256(body.bytes, (CC_LONG)body.length, hash);
			return ecSign(priv, hash, sizeof hash, s, &len) ? nil : [NSData dataWithBytes:s length:len];
		});
	}
	memset_s(b, sizeof b, 0, sizeof b);
	ecRelease(pub);
	ecRelease(priv);
	return cert ? [[self alloc] initWithKey:key cert:cert] : nil;
}

- (instancetype)initWithKey:(NSData *)key cert:(NSData *)cert
{
	if (!(self = [super init]) || key.length != 97 || !cert || !look())
		return nil;
	/* the certificate has to be this key's */
	NSData *p = publicKey(key);
	if (![cert rangeOfData:p options:0 range:NSMakeRange(0, cert.length)].length)
		return nil;
	SecCertificateRef c = SecCertificateCreateWithData(NULL, (__bridge CFDataRef)cert);
	SecKeyRef k = secKey(NULL, key.bytes, key.length, ENCODING_BYTES);
	SecIdentityRef i = c && k ? secIdentity(NULL, c, k) : NULL;
	if (i)
		_certs = @[(__bridge id)i];
	if (i) CFRelease(i);
	if (k) CFRelease(k);
	if (c) CFRelease(c);
	if (!_certs)
		return nil;
	uint8_t hash[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256(p.bytes, (CC_LONG)p.length, hash);
	_pin = [@"sha256//" stringByAppendingString:[[NSData dataWithBytes:hash length:sizeof hash] base64EncodedStringWithOptions:0]];
	_key = [key copy];
	_cert = [cert copy];
	return self;
}
@end

#pragma mark connections

SSLContextRef tlsServer(Identity *i, SSLConnectionRef c, SSLReadFunc read, SSLWriteFunc write)
{
	static const SSLCipherSuite good[] = {TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256, TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384, TLS_ECDHE_ECDSA_WITH_AES_128_CBC_SHA256};
#ifdef __arm__          /* as in iOS: a Mac's can be larger */
	_Static_assert(sizeof(SSLCipherSuite) == 2, "SSLCipherSuite");
#endif
	SSLContextRef s = SSLCreateContext(NULL, kSSLServerSide, kSSLStreamType);
	if (s && !SSLSetIOFuncs(s, read, write) && !SSLSetConnection(s, c) && !SSLSetProtocolVersionMin(s, kTLSProtocol12) &&
	    !SSLSetEnabledCiphers(s, good, sizeof good / sizeof *good) && !SSLSetCertificate(s, (__bridge CFArrayRef)i.certs) && !SSLHandshake(s))
		return s;
	if (s)
		CFRelease(s);
	return NULL;
}
