/* shotdiff OLD.png NEW.png DIFF.png: exit 1 when they differ; DIFF has the changes in red */
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>

static CGContextRef load(const char *file, int *w, int *h)
{
	CGImageSourceRef s = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:@(file)], NULL);
	CGImageRef g = s ? CGImageSourceCreateImageAtIndex(s, 0, NULL) : NULL;
	if (!g)
		return NULL;
	*w = (int)CGImageGetWidth(g);
	*h = (int)CGImageGetHeight(g);
	CGContextRef c = CGBitmapContextCreate(NULL, *w, *h, 8, *w * 4, CGColorSpaceCreateWithName(kCGColorSpaceSRGB), (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
	CGContextDrawImage(c, CGRectMake(0, 0, *w, *h), g);
	return c;
}

int main(int argc, char **argv)
{
	int w, h, w2, h2;
	CGContextRef a = argc == 4 ? load(argv[1], &w, &h) : NULL, b = a ? load(argv[2], &w2, &h2) : NULL;
	if (!b)
		return printf("cannot read\n"), 2;
	if (w != w2 || h != h2)
		return printf("size %dx%d, was %dx%d\n", w2, h2, w, h), 1;
	uint8_t *p = CGBitmapContextGetData(a), *q = CGBitmapContextGetData(b);
	long n = 0;
	for (long i = 0; i < (long)w * h; i++, p += 4, q += 4) {
		if (abs(p[0] - q[0]) > 40 || abs(p[1] - q[1]) > 40 || abs(p[2] - q[2]) > 40) {
			n++;
			q[0] = 255; q[1] = q[2] = 0;
		} else {
			q[0] /= 3; q[1] /= 3; q[2] /= 3;
		}
	}
	/* one changed digit is about 25 pixels; the same app gives the same picture */
	double part = 100.0 * n / ((double)w * h);
	printf("%.3f%% differs\n", part);
	if (n <= 8)
		return 0;
	CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:@(argv[3])], CFSTR("public.png"), 1, NULL);
	CGImageDestinationAddImage(d, CGBitmapContextCreateImage(b), NULL);
	CGImageDestinationFinalize(d);
	return 1;
}
