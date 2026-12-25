package org.immichframe.app;

/** The server pads a photo with black to the size asked for: width of those bars,
    the same on opposite sides.  As src/bars.h does for iOS. */
final class Bars {
    interface Pixels { int at(int x, int y); }

    private static boolean black(int p) {
        return (p >> 16 & 255) <= 20 && (p >> 8 & 255) <= 20 && (p & 255) <= 20;
    }

    private static boolean row(Pixels p, int y, int w) {
        for (int x = 0; x < w; x++)
            if (!black(p.at(x, y)))
                return false;
        return true;
    }

    private static boolean column(Pixels p, int x, int h) {
        for (int y = 0; y < h; y++)
            if (!black(p.at(x, y)))
                return false;
        return true;
    }

    /** {x, y} */
    static int[] find(Pixels p, int w, int h) {
        int x = 0, y = 0;
        while (y < h / 2 && row(p, y, w) && row(p, h - 1 - y, w))
            y++;
        while (x < w / 2 && column(p, x, h) && column(p, w - 1 - x, h))
            x++;
        return y >= h / 2 || x >= w / 2 ? new int[] {0, 0} : new int[] {x, y};   /* all black: leave it */
    }
}
