package org.immichframe.app;

import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.Charset;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.cert.CertificateEncodingException;
import java.security.cert.X509Certificate;
import java.text.SimpleDateFormat;
import java.util.*;

/** What a broker's certificate says, for somebody to read before they trust it.  A port of
    src/Cert.m, which has to say the same.  It comes from the network, from somebody nobody
    vouches for: texts are short, and nothing in them can turn or hide others. */
final class Cert {
    private static final int LONGEST = 100;     /* characters of one text */
    private static final int TEXTS = 8;         /* in a name such as "Hall, Example" */
    private static final int NAMES = 20;        /* it is for */
    private static final int LARGEST = 65536;   /* bytes */

    private static final class Bad extends Exception {
        private static final long serialVersionUID = 1;
        Bad() { super(null, null, false, false); }
    }

    /** some bytes; each length is checked against what is there */
    private static final class Der {
        final byte[] b;
        int p, tag;
        final int end;
        Der(byte[] b, int p, int end, int tag) { this.b = b; this.p = p; this.end = end; this.tag = tag; }
        boolean more() { return p < end; }

        Der take() throws Bad {
            int left = end - p, at = 2;
            if (left < 2 || (b[p] & 31) == 31)
                throw new Bad();
            int n = b[p + 1] & 255;
            if (n > 127) {
                int k = n & 127;
                if (k == 0 || k > 3 || left < 2 + k)
                    throw new Bad();
                for (n = 0; k-- > 0; )
                    n = n << 8 | b[p + at++] & 255;
            }
            if (n > left - at)
                throw new Bad();
            Der in = new Der(b, p + at, p + at + n, b[p] & 255);
            p = in.end;
            return in;
        }
        Der take(int want) throws Bad {
            Der d = take();
            if (d.tag != want)
                throw new Bad();
            return d;
        }
        byte[] bytes() { return Arrays.copyOfRange(b, p, end); }
    }

    /* controls, and what is invisible or turns the direction of writing */
    private static boolean harmful(int c) {
        return c < 0x20 || c >= 0x7f && c < 0xa0 || c == 0xad || c == 0x61c || c == 0x180e || c >= 0x200b && c <= 0x200f || c >= 0x2028 && c <= 0x202e
                || c >= 0x2060 && c <= 0x206f || c >= 0xd800 && c <= 0xdfff || c == 0xfeff || c >= 0xfff9 && c <= 0xffff || c >= 0xe0000 && c <= 0xe0fff;
    }

    private static String latin(byte[] b) { return new String(b, Charset.forName("ISO-8859-1")); }

    private static String text(Der d) {
        String raw;
        if (d.tag == 30) {              /* two bytes each */
            StringBuilder s = new StringBuilder();
            for (int i = d.p; i + 1 < d.end && i < d.p + 4 * LONGEST + 4; i += 2)
                s.append((char) ((d.b[i] & 255) << 8 | d.b[i + 1] & 255));
            raw = s.toString();
        } else {
            try {
                raw = Charset.forName("UTF-8").newDecoder().decode(ByteBuffer.wrap(d.bytes())).toString();
            } catch (CharacterCodingException e) {
                raw = latin(d.bytes());
            }
        }
        StringBuilder s = new StringBuilder();
        for (int i = 0, c, count = 0; i < raw.length(); i += Character.charCount(c)) {
            c = raw.codePointAt(i);
            if (count++ == LONGEST)
                return s.append('\u2026').toString();
            s.appendCodePoint(harmful(c) ? 0xfffd : c);
        }
        return s.toString();
    }

    /* its names and organizations; only when it has none, the rest */
    private static String who(byte[] der) throws Bad {
        List<String> a = new ArrayList<>(), other = new ArrayList<>();
        Der name = new Der(der, 0, der.length, 0).take(0x30);
        while (name.more()) {
            Der set = name.take(0x31);
            while (set.more()) {
                Der pair = set.take(0x30), oid = pair.take(6), value = pair.take();
                byte[] o = oid.bytes();
                List<String> to = o.length == 3 && o[0] == 0x55 && o[1] == 4 && (o[2] == 3 || o[2] == 10 || o[2] == 11) ? a : other;
                if (to.size() < TEXTS)
                    to.add(text(value));
            }
        }
        return join(a.isEmpty() ? other : a, ", ");
    }

    private static String join(List<String> a, String by) {
        StringBuilder s = new StringBuilder();
        for (int i = 0; i < a.size(); i++)
            s.append(i == 0 ? "" : by).append(a.get(i));
        return s.toString();
    }

    private static byte[] address(String host) {
        try {
            if (host.indexOf(':') >= 0)         /* then no name is looked up */
                return java.net.InetAddress.getByName(host).getAddress();
        } catch (java.net.UnknownHostException e) { return null; }
        String[] p = host.split("\\.", -1);
        byte[] b = new byte[4];
        for (int i = 0; i < 4; i++) {
            if (p.length != 4 || !p[i].matches("[0-9]{1,3}") || Integer.parseInt(p[i]) > 255)
                return null;
            b[i] = (byte) Integer.parseInt(p[i]);
        }
        return b;
    }

    /* one of the names, for the person who looks: whether to trust it the system decides */
    private static boolean fits(Der d, String host) {
        byte[] ip = address(host);
        if (ip != null || d.tag == 0x87)
            return ip != null && d.tag == 0x87 && Arrays.equals(ip, d.bytes());
        String name = latin(d.bytes()).toLowerCase(Locale.US);
        host = host.toLowerCase(Locale.US);
        if (!name.startsWith("*."))
            return name.equals(host);
        int dot = host.indexOf('.');
        return dot > 0 && name.indexOf('.', 2) >= 0 && name.substring(1).equals(host.substring(dot));
    }

    private static void names(byte[] extension, String host, Map<String, Object> d) throws Bad {
        List<Object> a = new ArrayList<>();
        int more = 0;
        Der all = new Der(extension, 0, extension.length, 0).take(4).take(0x30);
        while (all.more()) {
            Der one = all.take();
            int n = one.end - one.p;
            if (one.tag != 0x82 && (one.tag != 0x87 || n != 4 && n != 16))
                continue;               /* mail addresses and such */
            if (fits(one, host))
                d.put("forHost", true);
            if (a.size() == NAMES) {
                more++;
                continue;
            }
            if (one.tag == 0x82) {
                a.add(text(one));
                continue;
            }
            StringBuilder s = new StringBuilder();
            for (int i = one.p; i < one.end; i += n == 4 ? 1 : 2)
                s.append(i == one.p ? "" : n == 4 ? "." : ":").append(n == 4 ? String.valueOf(one.b[i] & 255) : Integer.toHexString((one.b[i] & 255) << 8 | one.b[i + 1] & 255));
            a.add(s.toString());
        }
        d.put("names", a);
        d.put("more", more);
    }

    private static String time(Date t) {
        SimpleDateFormat f = new SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US);
        f.setTimeZone(TimeZone.getTimeZone("UTC"));
        return f.format(t);
    }

    static byte[] der(X509Certificate c) {
        try {
            return c.getEncoded();
        } catch (CertificateEncodingException e) { return new byte[0]; }
    }

    /** SHA-256 of all of it */
    static String hash(byte[] der) {
        StringBuilder s = new StringBuilder();
        try {
            for (byte x : MessageDigest.getInstance("SHA-256").digest(der))
                s.append(String.format("%02x", x));
        } catch (NoSuchAlgorithmException e) { throw new IllegalStateException(e); }
        return s.toString();
    }

    /** fingerprint; subject, issuer, own (nobody else vouches for it), names and more (how many
        of them are left out), from, until: null when it cannot be read; forHost */
    static Map<String, Object> info(X509Certificate c, String host) {
        Map<String, Object> d = new LinkedHashMap<>();
        byte[] der = der(c);
        String print = hash(der);
        try {
            if (der.length > LARGEST)
                throw new Bad();
            byte[] subject = c.getSubjectX500Principal().getEncoded(), issuer = c.getIssuerX500Principal().getEncoded(), names = c.getExtensionValue("2.5.29.17");
            d.put("forHost", false);
            d.put("subject", who(subject));
            d.put("issuer", who(issuer));
            d.put("own", Arrays.equals(subject, issuer));
            d.put("names", new ArrayList<>());
            d.put("more", 0);
            d.put("from", time(c.getNotBefore()));
            d.put("until", time(c.getNotAfter()));
            if (names != null)
                names(names, host, d);
        } catch (Bad | RuntimeException e) {
            d.clear();
            d.put("forHost", false);
            for (String k : new String[] {"subject", "issuer", "own", "names", "more", "from", "until"})
                d.put(k, null);
        }
        d.put("fingerprint", print);
        return d;
    }

    /** as openssl prints it, in 4 lines */
    static String fingerprint(String hex) {
        StringBuilder s = new StringBuilder();
        for (int i = 0; i + 1 < hex.length(); i += 2)
            s.append(i == 0 ? "" : i % 16 == 0 ? "\n" : ":").append(hex.substring(i, i + 2).toUpperCase(Locale.US));
        return s.toString();
    }

    /** what is wrong with it, in words for the person who looks at it; null: nothing */
    static String flaw(Map<String, Object> info, long now) {
        List<String> a = new ArrayList<>();
        if (info.get("subject") == null)
            return "This device cannot read what it says.";
        String today = time(new Date(now));     /* as texts they sort like the times they are */
        if (today.compareTo((String) info.get("until")) > 0)
            a.add("It has expired.");
        if (today.compareTo((String) info.get("from")) < 0)
            a.add("It is not valid yet.");
        if (!Boolean.TRUE.equals(info.get("forHost")))
            a.add(((List<?>) info.get("names")).isEmpty() ? "It does not say which address it is for, as many home-made ones." : "It is for another address.");
        if (Boolean.TRUE.equals(info.get("own")))
            a.add("It vouches for itself.");
        return a.isEmpty() ? null : join(a, " ");
    }

    /** from or until, for reading */
    static String day(String t) {
        String[] months = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};
        return months[Integer.parseInt(t.substring(5, 7)) - 1] + " " + Integer.parseInt(t.substring(8, 10)) + ", " + t.substring(0, 4) + ", " + t.substring(11, 16) + " UTC";
    }

    static boolean refused(Map<String, Object> mqtt) {
        Map<?, ?> c = (Map<?, ?>) mqtt.get("certificate");
        return c != null && c.get("trusted") == null;
    }

    /** of the settings of Mqtt: how it is with the certificate; null: there is none */
    static String state(Map<String, Object> mqtt) {
        Map<?, ?> c = (Map<?, ?>) mqtt.get("certificate");
        boolean accepted = mqtt.get("accepted") != null;
        if (!Boolean.TRUE.equals(mqtt.get("tls")))
            return null;
        if (refused(mqtt))
            return accepted ? "It has changed, and the new one is not trusted" : "Not trusted by this device";
        if (c == null)
            return accepted ? "You accepted one, which the broker did not show yet" : null;
        return "system".equals(c.get("trusted")) ? "Trusted by this device" : "Trusted, because you accepted it";
    }
}
