import java.awt.image.BufferedImage;
import java.io.File;
import javax.imageio.ImageIO;

/** java ShotDiff.java WANTED NEW DIFF: compares two pictures as test/shotdiff.m does. */
public class ShotDiff {
    public static void main(String[] v) throws Exception {
        BufferedImage a = ImageIO.read(new File(v[0])), b = ImageIO.read(new File(v[1]));
        int w = a.getWidth(), h = a.getHeight(), n = 0;
        if (w != b.getWidth() || h != b.getHeight()) {
            System.out.println("another size");
            System.exit(1);
        }
        BufferedImage d = new BufferedImage(w, h, BufferedImage.TYPE_INT_RGB);
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++) {
                int p = a.getRGB(x, y), q = b.getRGB(x, y), most = 0;
                for (int s = 0; s < 24; s += 8)
                    most = Math.max(most, Math.abs((p >> s & 255) - (q >> s & 255)));
                int gray = (q >> 8 & 255) / 3;
                d.setRGB(x, y, most > 40 ? 0xff0000 : gray << 16 | gray << 8 | gray);
                if (most > 40) n++;
            }
        System.out.println(n + " pixels differ");
        if (n > 8) {            /* one changed digit is about 25 */
            ImageIO.write(d, "png", new File(v[2]));
            System.exit(1);
        }
    }
}
