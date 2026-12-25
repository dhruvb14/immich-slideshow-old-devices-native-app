#import "Cert.h"
#import "Store.h"
#include <CommonCrypto/CommonDigest.h>
#include <arpa/inet.h>

/* It comes from the network, from somebody nobody vouches for: each length is checked
   against what is there, texts are short, and nothing in them can turn or hide others. */
#define LONGEST  100            /* characters of one text */
#define TEXTS    8              /* in a name such as "Hall, Example" */
#define NAMES    20             /* it is for */
#define LARGEST  65536          /* bytes */

typedef struct { const uint8_t *p, *end; } Der;

/* the next element of d: its tag, and what is in it */
static BOOL take(Der *d, int *tag, Der *in)
{
	size_t left = d->end - d->p, n, at = 2;
	if (left < 2)
		return NO;
	*tag = d->p[0];
	n = d->p[1];
	if ((*tag & 31) == 31)
		return NO;
	if (n > 127) {
		size_t k = n & 127;
		if (!k || k > 3 || left < 2 + k)
			return NO;
		for (n = 0; k--; )
			n = n << 8 | d->p[at++];
	}
	if (n > left - at)
		return NO;
	in->p = d->p + at;
	d->p = in->end = in->p + n;
	return YES;
}
static BOOL takeA(Der *d, int want, Der *in) { int tag; return take(d, &tag, in) && tag == want; }
static BOOL is(Der d, const char *bytes, size_t n) { return (size_t)(d.end - d.p) == n && !memcmp(d.p, bytes, n); }

/* controls, and what is invisible or turns the direction of writing */
static BOOL harmful(uint32_t c)
{
	return c < 0x20 || (c >= 0x7f && c < 0xa0) || c == 0xad || c == 0x61c || c == 0x180e || (c >= 0x200b && c <= 0x200f) || (c >= 0x2028 && c <= 0x202e)
		|| (c >= 0x2060 && c <= 0x206f) || (c >= 0xd800 && c <= 0xdfff) || c == 0xfeff || (c >= 0xfff9 && c <= 0xffff) || (c >= 0xe0000 && c <= 0xe0fff);
}

static NSString *text(int tag, Der d)
{
	size_t n = d.end - d.p, count = 0;
	NSMutableString *raw = [NSMutableString new], *s = [NSMutableString new];
	if (tag == 30) {                /* two bytes each */
		for (size_t i = 0; i + 1 < n && i < 4 * LONGEST + 4; i += 2) {
			unichar c = d.p[i] << 8 | d.p[i + 1];
			[raw appendString:[NSString stringWithCharacters:&c length:1]];
		}
	} else {
		NSData *b = [NSData dataWithBytes:d.p length:n];
		[raw setString:[[NSString alloc] initWithData:b encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:b encoding:NSISOLatin1StringEncoding] ?: @""];
	}
	for (NSUInteger i = 0; i < raw.length; i++) {
		uint32_t c = [raw characterAtIndex:i];
		unichar low = c >= 0xd800 && c < 0xdc00 && i + 1 < raw.length ? [raw characterAtIndex:i + 1] : 0;
		if (count++ == LONGEST) {
			[s appendString:@"\u2026"];
			break;
		}
		if (low >= 0xdc00 && low < 0xe000) {
			c = 0x10000 + ((c - 0xd800) << 10) + (low - 0xdc00);
			i++;
		}
		if (harmful(c))
			[s appendString:@"\ufffd"];
		else
			[s appendString:[raw substringWithRange:NSMakeRange(c > 0xffff ? i - 1 : i, c > 0xffff ? 2 : 1)]];
	}
	return s;
}

/* its names and organizations; only when it has none, the rest */
static NSString *who(Der name)
{
	NSMutableArray *a = [NSMutableArray new], *other = [NSMutableArray new];
	Der set, pair, oid, value;
	int tag;
	while (name.p < name.end) {
		if (!takeA(&name, 0x31, &set))
			return nil;
		while (set.p < set.end) {
			if (!takeA(&set, 0x30, &pair) || !takeA(&pair, 6, &oid) || !take(&pair, &tag, &value))
				return nil;
			NSMutableArray *to = is(oid, "\x55\x04\x03", 3) || is(oid, "\x55\x04\x0a", 3) || is(oid, "\x55\x04\x0b", 3) ? a : other;
			if (to.count < TEXTS)
				[to addObject:text(tag, value)];
		}
	}
	return [a.count ? a : other componentsJoinedByString:@", "];
}

/* as iso() writes it; not with timegm: on an iPad 2 time ends in 2038 */
static NSString *when(Der d, int tag)
{
	size_t n = d.end - d.p, years = tag == 0x17 ? 2 : 4;
	int v[6] = {0}, at = 0;
	if ((tag != 0x17 && tag != 0x18) || n != years + 11 || d.p[n - 1] != 'Z')
		return nil;
	for (size_t i = 0; i < n - 1; i++) {
		if (d.p[i] < '0' || d.p[i] > '9')
			return nil;
		v[at] = v[at] * 10 + d.p[i] - '0';
		if (i + 1 >= years && !((i + 1 - years) % 2))
			at++;
	}
	if (v[1] < 1 || v[1] > 12 || v[2] < 1 || v[2] > 31 || v[3] > 23 || v[4] > 59 || v[5] > 60)
		return nil;
	return [NSString stringWithFormat:@"%04d-%02d-%02dT%02d:%02d:%02dZ", years == 4 ? v[0] : v[0] + (v[0] < 50 ? 2000 : 1900), v[1], v[2], v[3], v[4], v[5]];
}

/* one of the names, for the person who looks: whether to trust it the system decides */
static BOOL fits(int tag, Der d, NSString *host)
{
	uint8_t ip[16];
	int n = inet_pton(AF_INET, host.UTF8String, ip) == 1 ? 4 : inet_pton(AF_INET6, host.UTF8String, ip) == 1 ? 16 : 0;
	if (n || tag == 0x87)
		return n && tag == 0x87 && is(d, (const char *)ip, n);
	NSString *name = [[[NSString alloc] initWithBytes:d.p length:d.end - d.p encoding:NSISOLatin1StringEncoding] lowercaseString];
	host = host.lowercaseString;
	if (![name hasPrefix:@"*."])
		return [name isEqual:host];
	NSUInteger dot = [host rangeOfString:@"."].location;
	return dot != NSNotFound && dot && [name rangeOfString:@"." options:0 range:NSMakeRange(2, name.length - 2)].length && [[name substringFromIndex:1] isEqual:[host substringFromIndex:dot]];
}

static BOOL names(Der all, NSString *host, NSMutableDictionary *d)
{
	NSMutableArray *a = [NSMutableArray new];
	NSUInteger more = 0;
	Der seq, one;
	int tag;
	if (!takeA(&all, 0x30, &seq))
		return NO;
	while (seq.p < seq.end) {
		if (!take(&seq, &tag, &one))
			return NO;
		size_t n = one.end - one.p;
		if (tag != 0x82 && (tag != 0x87 || (n != 4 && n != 16)))
			continue;               /* mail addresses and such */
		if (fits(tag, one, host))
			d[@"forHost"] = @YES;
		if (a.count == NAMES) {
			more++;
			continue;
		}
		if (tag == 0x82) {
			[a addObject:text(22, one)];
			continue;
		}
		NSMutableArray *parts = [NSMutableArray new];
		for (size_t i = 0; i < n; i += n == 4 ? 1 : 2)
			[parts addObject:n == 4 ? [NSString stringWithFormat:@"%d", one.p[i]] : [NSString stringWithFormat:@"%x", one.p[i] << 8 | one.p[i + 1]]];
		[a addObject:[parts componentsJoinedByString:n == 4 ? @"." : @":"]];
	}
	d[@"names"] = a;
	d[@"more"] = @(more);
	return YES;
}

static BOOL parse(NSData *der, NSString *host, NSMutableDictionary *d)
{
	Der all = {der.bytes, (const uint8_t *)der.bytes + der.length}, c, tbs, x, issuer, subject, dates, one;
	int tag;
	if (der.length > LARGEST || !takeA(&all, 0x30, &c) || !takeA(&c, 0x30, &tbs) || !take(&tbs, &tag, &x))
		return NO;
	if (tag == 0xa0 && !take(&tbs, &tag, &x))               /* the version comes first */
		return NO;
	if (tag != 2 || !takeA(&tbs, 0x30, &x) || !takeA(&tbs, 0x30, &issuer) || !takeA(&tbs, 0x30, &dates) || !takeA(&tbs, 0x30, &subject) || !takeA(&tbs, 0x30, &x))
		return NO;
	for (NSString *k in @[@"from", @"until"]) {
		NSString *t = take(&dates, &tag, &one) ? when(one, tag) : nil;
		if (!t)
			return NO;
		d[k] = t;
	}
	if (!(d[@"subject"] = who(subject)) || !(d[@"issuer"] = who(issuer)))
		return NO;
	d[@"own"] = is(subject, (const char *)issuer.p, issuer.end - issuer.p) ? @YES : @NO;
	while (tbs.p < tbs.end) {
		if (!take(&tbs, &tag, &x))
			return NO;
		if (tag != 0xa3)
			continue;
		Der list, e, oid, value;
		if (!takeA(&x, 0x30, &list))
			return NO;
		while (list.p < list.end) {
			if (!takeA(&list, 0x30, &e) || !takeA(&e, 6, &oid) || !take(&e, &tag, &value) || (tag == 1 && !take(&e, &tag, &value)) || tag != 4)
				return NO;
			if (is(oid, "\x55\x1d\x11", 3) && !names(value, host, d))
				return NO;
		}
	}
	return YES;
}

NSDictionary *certificateInfo(NSData *der, NSString *host)
{
	uint8_t hash[CC_SHA256_DIGEST_LENGTH];
	NSMutableString *hex = [NSMutableString new];
	CC_SHA256(der.bytes, (CC_LONG)der.length, hash);
	for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++)
		[hex appendFormat:@"%02x", hash[i]];
	NSMutableDictionary *d = [@{@"names": @[], @"more": @0, @"forHost": @NO} mutableCopy];
	if (!parse(der, host, d)) {
		d = [@{@"forHost": @NO} mutableCopy];
		for (NSString *k in @[@"subject", @"issuer", @"own", @"names", @"more", @"from", @"until"])
			d[k] = [NSNull null];
	}
	d[@"fingerprint"] = hex;
	return d;
}

NSString *fingerprint(NSString *hex)
{
	NSMutableString *s = [NSMutableString new];
	for (NSUInteger i = 0; i + 1 < hex.length; i += 2)
		[s appendFormat:@"%@%@", i ? i % 16 ? @":" : @"\n" : @"", [[hex substringWithRange:NSMakeRange(i, 2)] uppercaseString]];
	return s;
}

NSString *certificateFlaw(NSDictionary *info, double now)
{
	NSMutableArray *a = [NSMutableArray new];
	if (info[@"subject"] == [NSNull null])
		return @"This device cannot read what it says.";
	/* as texts they sort like the times they are */
	NSString *today = iso(now);
	if ([today compare:info[@"until"]] > 0)
		[a addObject:@"It has expired."];
	if ([today compare:info[@"from"]] < 0)
		[a addObject:@"It is not valid yet."];
	if (![info[@"forHost"] boolValue])
		[a addObject:[info[@"names"] count] ? @"It is for another address." : @"It does not say which address it is for, as many home-made ones."];
	if ([info[@"own"] boolValue])
		[a addObject:@"It vouches for itself."];
	return a.count ? [a componentsJoinedByString:@" "] : nil;
}

NSString *certificateDay(NSString *t)
{
	NSArray *months = @[@"Jan", @"Feb", @"Mar", @"Apr", @"May", @"Jun", @"Jul", @"Aug", @"Sep", @"Oct", @"Nov", @"Dec"];
	return [NSString stringWithFormat:@"%@ %d, %@, %@ UTC", months[[t substringWithRange:NSMakeRange(5, 2)].intValue - 1], [t substringWithRange:NSMakeRange(8, 2)].intValue,
		[t substringToIndex:4], [t substringWithRange:NSMakeRange(11, 5)]];
}

BOOL certificateRefused(NSDictionary *m)
{
	return m[@"certificate"] && m[@"certificate"] != [NSNull null] && m[@"certificate"][@"trusted"] == [NSNull null];
}

NSString *certificateState(NSDictionary *m)
{
	BOOL accepted = m[@"accepted"] && m[@"accepted"] != [NSNull null];
	if (![m[@"tls"] boolValue])
		return nil;
	if (certificateRefused(m))
		return accepted ? @"It has changed, and the new one is not trusted" : @"Not trusted by this device";
	if (!m[@"certificate"] || m[@"certificate"] == [NSNull null])
		return accepted ? @"You accepted one, which the broker did not show yet" : nil;
	return [m[@"certificate"][@"trusted"] isEqual:@"system"] ? @"Trusted by this device" : @"Trusted, because you accepted it";
}
