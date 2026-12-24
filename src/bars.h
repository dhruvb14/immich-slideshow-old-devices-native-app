/* The server pads a photo with black to the size asked for.  Width of those bars,
   the same on opposite sides; px is 4 bytes a pixel, the 4th unused. */
#include <stdint.h>
#include <stddef.h>

static int black(const uint8_t *p, size_t step, int n)
{
	for (; n > 0; n--, p += step)
		if (p[0] > 20 || p[1] > 20 || p[2] > 20)
			return 0;
	return 1;
}

static void bars(const uint8_t *px, int w, int h, size_t stride, int *x, int *y)
{
	for (*y = 0; *y < h / 2; ++*y)
		if (!black(px + *y * stride, 4, w) || !black(px + (h - 1 - *y) * stride, 4, w))
			break;
	for (*x = 0; *x < w / 2; ++*x)
		if (!black(px + *x * 4, stride, h) || !black(px + (w - 1 - *x) * 4, stride, h))
			break;
	if (*y >= h / 2 || *x >= w / 2)         /* all black: leave it */
		*x = *y = 0;
}
