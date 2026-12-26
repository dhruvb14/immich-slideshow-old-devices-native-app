package org.immichframe.app;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.EOFException;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.net.URI;
import java.net.UnknownHostException;
import java.nio.charset.Charset;
import java.security.SecureRandom;
import java.util.*;
import java.util.concurrent.Executor;
import java.util.concurrent.ScheduledThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.security.GeneralSecurityException;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import javax.net.ssl.HostnameVerifier;
import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLException;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.X509TrustManager;

/** Home Assistant, over MQTT 3.1.1: one connection out to a broker, off until switched on
    (docs/remote-control.md).  A port of src/Mqtt.m, which has to say the same.  Nothing of
    Android in here, so that android/test/run.sh can run it on a computer. */
final class Mqtt {
    /* seconds */
    private static final int ANSWER = 15;       /* for connecting, with encryption and the broker's welcome */
    private static final int PING = 60, PONG = 20;
    private static final int KEEP = 90;         /* the broker says "offline" after 1.5 times this in silence */
    private static final int SOON = 60;         /* between two messages about what nobody waits for */
    private static final int FIRST_WAIT = 5, LAST_WAIT = 300;
    private static final int PACKET = 8192;     /* bytes; what is meant for the frame is far shorter */
    private static final int PACKETS = 500;     /* in 10 seconds */
    private static final String BIRTH = "homeassistant/status";
    private static final int STAY = 0, BYE = 1, REMOVE = 2;     /* REMOVE: and takes the frame out of Home Assistant */
    private static final Charset UTF8 = Charset.forName("UTF-8");
    private static final byte[] NONE = {};

    static X509TrustManager trust;      /* null: the system's */
    static HostnameVerifier names = HttpsURLConnection.getDefaultHostnameVerifier();
    private final Store store;
    private final Executor main;
    private final Remote.Frame frame;
    private final File file;
    private final double second;
    private Map<String, Object> c = new LinkedHashMap<>();      /* as in the file */
    private Session session;            /* null: not now */
    private Thread before;              /* one session after the other */
    private String status;
    private Map<String, Object> shown;  /* the broker's certificate */
    private boolean known;              /* the system trusts it */
    private double told;
    private boolean soon;
    private ScheduledThreadPoolExecutor timer;
    private final AtomicInteger pending = new AtomicInteger();  /* commands on their way to the main thread */

    /** second: how long one lasts, for tests in a hurry */
    Mqtt(Store store, Executor main, Remote.Frame frame, double second) {
        this.store = store;
        this.main = main;
        this.frame = frame;
        this.second = second;
        file = new File(store.folder, "mqtt.json");
        c.put("on", false);
        c.put("host", "");
        c.put("port", 1883);
        c.put("user", "");
        c.put("password", "");
        c.put("tls", false);
        c.put("prefix", "homeassistant");
        c.put("name", "Photo Frame");
        c.put("accepted", "");
        Object o = Json.parse(Store.read(file));
        if (o instanceof Map) {
            Map<String, Object> s = new LinkedHashMap<>();
            for (Map.Entry<?, ?> e : ((Map<?, ?>) o).entrySet())
                s.put(String.valueOf(e.getKey()), e.getValue());
            Object id = s.remove("id");
            if (wrong(s) == null && id instanceof String && ((String) id).matches("[0-9a-f]{16}")) {
                c.putAll(s);
                c.put("port", port(c));
                c.put("id", id);
            }
        }
    }

    /* ---- the switch and its settings: main thread ---- */

    boolean on() { return Boolean.TRUE.equals(c.get("on")); }
    /** what the connection is doing; null when off */
    String status() { return !on() ? null : status == null ? "Connecting\u2026" : status; }

    /** all but the password; certificate: the one last shown, and who trusts it */
    Map<String, Object> settings() {
        Map<String, Object> d = new LinkedHashMap<>(c);
        d.remove("password");
        d.put("passwordSet", !text(c, "password").isEmpty());
        d.put("id", c.get("id"));
        d.put("status", status());
        String accepted = text(c, "accepted");
        d.put("accepted", accepted.isEmpty() ? null : accepted);
        Map<String, Object> s = shown == null ? null : new LinkedHashMap<>(shown);
        if (s != null)
            s.put("trusted", known ? "system" : accepted.equals(s.get("fingerprint")) ? "accepted" : null);
        d.put("certificate", s);
        return d;
    }

    private static String text(Map<String, Object> c, String k) { return (String) c.get(k); }
    private static int port(Map<String, Object> c) { return ((Number) c.get("port")).intValue(); }

    /* null when all of these are good */
    private static String wrong(Map<String, Object> some) {
        String line = "[^\\x00-\\x1f\\x7f]";
        for (String k : new TreeSet<>(some.keySet())) {
            Object v = some.get(k);
            String good, say;
            switch (k) {
            case "on": case "tls":
                if (!(v instanceof Boolean))
                    return k + ": has to be true or false";
                continue;
            case "port":
                double p = v instanceof Number ? ((Number) v).doubleValue() : 0;
                if (!(p >= 1 && p <= 65535) || p != Math.floor(p))
                    return "port: has to be a whole number from 1 to 65535";
                continue;
            case "host": good = "([A-Za-z0-9._:-]{1,253})?"; say = "has to be a name or an address, such as 192.0.2.20, without mqtt:// or a port"; break;
            case "user": case "password": good = line + "{0,200}"; say = "has to be a text of at most 200 characters"; break;
            case "prefix": good = "[A-Za-z0-9_-]{1,100}"; say = "has to be 1 to 100 letters, digits, - and _"; break;
            case "name": good = "(?=.*\\S)" + line + "{1,100}"; say = "has to be a text of 1 to 100 characters"; break;
            case "accepted": good = "([0-9a-f]{64})?"; say = "has to be the SHA-256 fingerprint of the broker's certificate, 64 digits and letters a to f, or null"; break;
            default: return k.matches("[A-Za-z0-9]{1,30}") ? "there is no setting " + k : "there is no setting with that name";
            }
            if (!(v instanceof String) || !((String) v).matches(good))
                return k + ": " + say;
        }
        return null;
    }

    /** Some of them, and password; null, or what is wrong, and then nothing was changed.
        accepted: the fingerprint of the one certificate to trust although the system does not, or null.
        byNetwork: a new address or certificate does not get the password that was meant for the old one. */
    String change(Map<String, Object> some, boolean byNetwork) {
        boolean says = some.containsKey("accepted");
        if (says) {                             /* also as openssl prints it */
            Object a = some.get("accepted");
            some = new LinkedHashMap<>(some);
            some.put("accepted", a == null ? "" : !(a instanceof String) || a.equals("") ? "?" : ((String) a).replace(":", "").toLowerCase(Locale.US));
        }
        String wrong = wrong(some);
        if (wrong != null)
            return wrong;
        Map<String, Object> n = new LinkedHashMap<>(c);
        n.putAll(some);
        n.put("port", port(n));
        boolean on = Boolean.TRUE.equals(n.get("on"));
        if (on && text(n, "host").isEmpty())
            return "host: is needed to switch it on";
        boolean moved = !n.get("host").equals(c.get("host")) || !n.get("port").equals(c.get("port"));
        if (moved && !says)
            n.put("accepted", "");
        String was = text(c, "accepted"), is = text(n, "accepted");
        boolean other = !is.isEmpty() && !is.equals(was);
        if (byNetwork && !some.containsKey("password") && (moved || other || !(Boolean) n.get("tls") && (Boolean) c.get("tls")))
            n.put("password", "");
        if (text(n, "user").isEmpty())
            n.put("password", "");              /* MQTT has none without the other */
        if (on && n.get("id") == null) {
            StringBuilder id = new StringBuilder();
            byte[] b = new byte[8];
            new SecureRandom().nextBytes(b);
            for (byte x : b)
                id.append(String.format("%02x", x));
            n.put("id", id.toString());
        }
        if (n.equals(c))
            return null;
        /* out of where Home Assistant would keep it for ever */
        end(!on || moved || !n.get("prefix").equals(c.get("prefix")) ? REMOVE : BYE);
        if (other || is.isEmpty() && !was.isEmpty())
            store.log(other ? "mqtt: a certificate was accepted" : "mqtt: the accepted certificate is forgotten");
        if (moved || !(Boolean) n.get("tls")) {
            shown = null;
            known = false;
        }
        c = n;
        if (!Store.write(file, Json.write(c).getBytes(UTF8)))
            store.log("mqtt: the setting could not be saved");
        start();
        return null;
    }

    private void end(int how) {
        Session s = session;
        if (s == null)
            return;
        synchronized (s) {
            s.end = how;
            s.notifyAll();
        }
        session = null;
        status = null;
        if (timer != null)
            timer.shutdownNow();
        timer = null;
        soon = false;
    }

    /** Connects, when it is on and does not yet. */
    void start() {
        if (!on() || session != null)
            return;
        Session s = session = new Session(new LinkedHashMap<>(c));
        status = null;
        tell();
        Thread old = before;
        before = new Thread(() -> {
            try {
                if (old != null)
                    old.join();
                s.run();
            } catch (InterruptedException e) { /* nobody does */ }
        }, "mqtt");
        before.setDaemon(true);
        before.start();
    }

    /** Until start; says that the frame is away. */
    void stop() { end(BYE); }

    private void look(Map<String, Object> certificate, boolean trusted, Session s) {
        if (s != session || trusted == known && certificate.equals(shown))
            return;
        shown = certificate;
        known = trusted;
        store.tell();
    }

    private void heard(String why, Session s) {
        String now = why == null ? "Connected" : why;
        if (s == session ? now.equals(status) : why == null)
            return;
        store.log("mqtt: " + now);
        if (s != session)
            return;
        status = now;
        store.tell();
    }

    /* ---- what is told ---- */

    /* As Home Assistant shows them, in the order of the store's choices.  A source without a
       name of its own has its server's; that one stays here. */
    private List<String> names(List<String> choices) {
        List<String> a = new ArrayList<>(), hosts = new ArrayList<>();
        for (Store.Source s : store.sources)
            try {
                String h = URI.create(s.url).getHost();
                if (h != null)
                    hosts.add(h.toLowerCase(Locale.US));
            } catch (IllegalArgumentException e) { /* then it is no name either */ }
        for (String x : choices) {
            String n = store.nameOf(x);
            if (n.length() > 200)
                n = n.substring(0, Character.isLowSurrogate(n.charAt(200)) ? 199 : 200);
            for (String h : hosts)
                if (n.toLowerCase(Locale.US).contains(h))
                    n = "Album " + a.size();
            String one = n;
            for (int i = 2; a.contains(one); i++)
                one = n + " (" + i + ")";
            a.add(one);
        }
        return a;
    }

    private static Map<String, Object> map(Object... all) {
        Map<String, Object> d = new LinkedHashMap<>();
        for (int i = 0; i < all.length; i += 2)
            d.put((String) all[i], all[i + 1]);
        return d;
    }

    private void add(Map<String, Object> all, String key, String kind, String name, Object... more) {
        String base = "photoframe/" + c.get("id");
        Map<String, Object> d = map("p", kind, "name", name, "uniq_id", "photoframe_" + c.get("id") + "_" + key);
        if (kind.equals("button")) {
            d.put("cmd_t", base + "/set/press");
            d.put("pl_prs", key);
        } else {
            d.put("stat_t", base + "/state");
            d.put("val_tpl", "{{ value_json." + key + " }}");
            if (!kind.equals("sensor"))
                d.put("cmd_t", base + "/set/" + key);
        }
        d.putAll(map(more));
        all.put(key, d);
    }

    private byte[] news(Map<String, Object> now) {
        Object version = now.get("version");
        Map<String, Object> all = new LinkedHashMap<>();
        add(all, "album", "select", "Album", "ops", names(store.choices()), "ic", "mdi:image-album");
        add(all, "playing", "switch", "Playing", "ic", "mdi:play-pause");
        add(all, "next", "button", "Next photo", "ic", "mdi:skip-next");
        add(all, "previous", "button", "Previous photo", "ic", "mdi:skip-previous");
        add(all, "check", "button", "Check for new photos", "ic", "mdi:image-sync", "ent_cat", "config");
        if (frame.cannotRestart() != null)
            all.put("restart", map("p", "button"));             /* removes it */
        else
            add(all, "restart", "button", "Restart the app", "dev_cla", "restart", "ent_cat", "config");
        add(all, "version", "sensor", "Version", "ent_cat", "diagnostic", "ic", "mdi:tag");
        add(all, "checked", "sensor", "Last check", "ent_cat", "diagnostic", "dev_cla", "timestamp");
        add(all, "photos", "sensor", "Photos", "ent_cat", "diagnostic", "unit_of_meas", "photos", "stat_cla", "measurement", "ic", "mdi:image-multiple");
        add(all, "storage", "sensor", "Storage used", "ent_cat", "diagnostic", "dev_cla", "data_size", "unit_of_meas", "MB", "stat_cla", "measurement");
        return Json.write(map("dev", map("ids", "photoframe_" + c.get("id"), "name", c.get("name"), "mdl", now.get("system"), "sw", version),
                "o", map("name", "Photo Frame", "sw", version, "url", "https://github.com/dhruvb14/immich-slideshow-old-devices-native-app"),
                "avty_t", "photoframe/" + c.get("id") + "/status", "cmps", all)).getBytes(UTF8);
    }

    private byte[] state(Map<String, Object> now) {
        List<String> choices = store.choices();         /* once: a check can change them */
        int at = choices.indexOf(store.showing());
        long photos = 0;
        String checked = null;
        for (Object o : store.sourceStates()) {
            Map<?, ?> s = (Map<?, ?>) o;
            if (!Boolean.TRUE.equals(s.get("enabled")))
                continue;
            photos += ((Number) s.get("photos")).longValue();
            String t = (String) s.get("checked");
            if (t != null && (checked == null || checked.compareTo(t) < 0))
                checked = t;
        }
        Object used = store.storageState().get("used");
        return Json.write(map("album", at < 0 ? null : names(choices).get(at), "playing", Boolean.TRUE.equals(now.get("paused")) ? "OFF" : "ON", "version", now.get("version"),
                "checked", checked, "photos", photos, "storage", used == null ? null : (long) (((Number) used).doubleValue() / 1e6))).getBytes(UTF8);
    }

    private static double uptime() { return System.nanoTime() / 1e9; }

    private void tell() {
        Session s = session;
        if (s == null)
            return;
        Map<String, Object> now = frame.state();
        byte[] news = news(now), state = state(now);
        synchronized (s) {
            s.news = news;
            s.state = state;
            s.notifyAll();
        }
        told = uptime();
    }

    /** Something was; now: the user is waiting for it. */
    void changed(boolean now) {
        double left = told + SOON * second - uptime();
        if (session == null)
            return;
        if (now || left <= 0) {
            tell();
        } else if (!soon) {
            soon = true;
            final Session s = session;
            timer = new ScheduledThreadPoolExecutor(1, r -> {
                Thread t = new Thread(r, "mqtt later");
                t.setDaemon(true);
                return t;
            });
            timer.schedule(() -> main.execute(() -> {
                if (s != session)
                    return;
                soon = false;
                timer.shutdown();
                timer = null;
                tell();
            }), (long) (left * 1000), TimeUnit.MILLISECONDS);
        }
    }

    /* ---- commands ---- */

    /* on the session's thread */
    private void take(String what, String payload, Session s) {
        if (pending.incrementAndGet() > 8) {    /* the main thread is busy, or somebody plays */
            pending.decrementAndGet();
            return;
        }
        main.execute(() -> {
            pending.decrementAndGet();
            if (s == session)
                obey(what, payload);
        });
    }

    private void obey(String what, String p) {
        List<String> choices = store.choices();
        int at = what.equals("album") ? names(choices).indexOf(p) : -1;
        if (at >= 0) {
            Remote.showAlbum(store, frame, choices.get(at));
        } else if (what.equals("playing") && p.matches("ON|OFF")) {
            frame.press(p.equals("ON") ? "resume" : "pause");
        } else if (what.equals("press") && p.matches("next|previous|check")) {
            frame.press(p);
        } else if (what.equals("press") && p.equals("restart") && frame.cannotRestart() == null) {
            store.log("mqtt: restart");
            frame.restart();
        } else {
            store.log("mqtt: a command that is not possible");
            return;
        }
        changed(true);
    }

    /* ---- one time that it is on ---- */

    /** why a connection ended, for the user */
    private static final class Lost extends IOException {
        private static final long serialVersionUID = 1;
        Lost(String why) { super(why); }
    }

    /** Two threads, one that sends and one that reads, which sleep until there is something to do. */
    private final class Session {
        final Map<String, Object> c;
        final String base, config, own;
        /* guarded by this */
        int end = STAY;
        byte[] news, state;                     /* for Home Assistant: what there is, and how it is */
        private double resend, pong;
        private String broken;                  /* what the reader ran into */
        private boolean accepted;
        private OutputStream out;

        Session(Map<String, Object> c) {
            this.c = c;
            base = "photoframe/" + c.get("id");
            config = c.get("prefix") + "/device/photoframe_" + c.get("id") + "/config";
            own = c.get("prefix") + "/status";
        }

        private int ms(double s) { return (int) Math.max(1, s * second * 1000); }
        private synchronized int ending() { return end; }
        private void say(String why) { main.execute(() -> heard(why, this)); }

        void run() throws InterruptedException {
            double wait = FIRST_WAIT;
            while (ending() != BYE) {
                boolean last = ending() == REMOVE;
                double from = uptime();
                String why = talk();
                if (why == null)
                    return;                     /* as asked */
                if (ending() != BYE)
                    say(last ? "The broker was not there to remove the frame" : why);
                if (last)
                    return;
                if (accepted && uptime() - from > 60 * second)
                    wait = FIRST_WAIT;
                double until = uptime() + wait * second * (1 + Math.random() / 5);      /* not all frames at once */
                synchronized (this) {
                    for (double left; end == STAY && (left = until - uptime()) > 0; )
                        wait((long) (left * 1000) + 1);
                }
                wait = Math.min(LAST_WAIT, wait * 2);
            }
        }

        /* Returns why it ended, null when it was asked to. */
        private String talk() throws InterruptedException {
            Socket raw = new Socket(), s = raw;
            Thread reader = null;
            synchronized (this) {
                accepted = false;
                broken = null;
                resend = pong = 0;
            }
            String doing = "No broker answers at that address";
            try {
                raw.connect(new InetSocketAddress(Mqtt.text(c, "host"), port(c)), ms(ANSWER));
                raw.setSoTimeout(ms(ANSWER));
                raw.setTcpNoDelay(true);
                doing = NO_TLS;
                if ((Boolean) c.get("tls"))
                    s = encrypt(raw);
                doing = "The broker hung up";
                final InputStream in = new BufferedInputStream(s.getInputStream(), 2048);
                out = s.getOutputStream();
                hello();
                int first = in.read(), n = in.read();
                if (first < 0 || n < 0)
                    throw new EOFException();
                if (first != 0x20 || n != 2)
                    throw new Lost(NO_BROKER);
                in.read();
                int code = in.read();
                if (code != 0)
                    throw new Lost(code < 0 ? doing : code == 4 || code == 5 ? "The broker refuses the user name or the password" : "The broker refuses the frame");
                accepted = true;
                doing = "The connection was lost";
                s.setSoTimeout(ms(PING + PONG + 5));    /* it answers a ping before that */
                reader = new Thread(() -> read(in), "mqtt read");
                reader.setDaemon(true);
                reader.start();
                serve(s);
                raw.shutdownOutput();
                reader.join(ms(2));                     /* until the broker has read it all */
                return null;
            } catch (UnknownHostException e) {
                return "There is no such address";
            } catch (Lost e) {
                return e.getMessage();
            } catch (SocketTimeoutException e) {
                return doing.startsWith("The broker hung") ? "The broker does not answer" : doing;
            } catch (IOException | RuntimeException e) {
                return doing;
            } finally {
                try { raw.close(); } catch (IOException e) { /* gone */ }
                if (reader != null)
                    reader.join();
            }
        }

        /* The system checks the certificate, and that it is for this address.  What it refuses is
           good only when it is the very one that the user accepted.  Else nothing is sent. */
        private Socket encrypt(Socket raw) throws IOException {
            final String host = Mqtt.text(c, "host"), accepted = Mqtt.text(c, "accepted");
            final X509Certificate[] leaf = {null};
            final boolean[] good = {false};
            boolean done = false;
            SSLSocket t;
            try {
                final X509TrustManager system = trust != null ? trust : Identity.trust(null);
                t = (SSLSocket) Identity.asking(new X509TrustManager() {
                    @Override public void checkClientTrusted(X509Certificate[] chain, String type) throws CertificateException { throw new CertificateException(); }
                    @Override public void checkServerTrusted(X509Certificate[] chain, String type) throws CertificateException {
                        leaf[0] = chain[0];
                        try {
                            system.checkServerTrusted(chain, type);
                            good[0] = true;
                        } catch (CertificateException | RuntimeException e) {
                            if (!Cert.hash(Cert.der(chain[0])).equals(accepted))
                                throw new CertificateException("not trusted");
                        }
                    }
                    @Override public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
                }).createSocket(raw, host, port(c), true);
            } catch (GeneralSecurityException e) {
                throw new Lost("This device cannot encrypt");
            }
            t.setEnabledProtocols(Identity.only(t.getSupportedProtocols(), "TLSv1\\.[23]"));
            try {
                t.startHandshake();
                done = true;
            } catch (SSLException e) {
                if (leaf[0] == null)
                    throw new Lost(NO_TLS);
            }
            final Map<String, Object> info = Cert.info(leaf[0], host);
            final boolean mine = accepted.equals(info.get("fingerprint")), known = done && good[0] && names.verify(host, t.getSession());
            main.execute(() -> look(info, known, this));
            if (!done && (good[0] || mine))
                throw new Lost("Encryption with the broker failed");
            if (!known && !mine)
                throw new Lost(accepted.isEmpty() ? "The broker's certificate is not trusted by this device"
                        : "The broker's certificate has changed, and the new one is not trusted by this device");
            return t;
        }

        /* sends what there is to send, until asked to end */
        private void serve(Socket s) throws IOException, InterruptedException {
            byte[] sentNews = null, sentState = null;
            boolean greeted = false;
            double ping = 0;
            subscribe();
            for (;;) {
                double now = uptime();
                int asked;
                byte[] n, st;
                boolean beat;
                synchronized (this) {
                    if (broken != null)
                        throw new Lost(broken);
                    asked = end;
                    if (resend != 0 && now >= resend) {
                        resend = 0;
                        sentNews = sentState = null;
                    }
                    n = news;
                    st = state;
                    if (pong != 0 && now >= pong)
                        throw new Lost("The broker went silent");
                    beat = greeted && now >= ping;
                    if (beat)
                        pong = now + PONG * second;
                }
                if (asked != STAY) {
                    if (asked == REMOVE) {
                        tell(config, NONE);
                        tell(base + "/state", NONE);
                    }
                    tell(base + "/status", asked == REMOVE ? NONE : "offline".getBytes(UTF8));
                    send(0xe0, NONE);
                    return;
                }
                if (!Arrays.equals(n, sentNews))
                    tell(config, sentNews = n);
                if (!Arrays.equals(st, sentState))
                    tell(base + "/state", sentState = st);
                if (!greeted) {
                    tell(base + "/status", "online".getBytes(UTF8));
                    greeted = true;
                    ping = now + PING * second;
                    say(null);
                }
                if (beat) {
                    send(0xc0, NONE);
                    ping = now + PING * second;
                }
                synchronized (this) {
                    double next = Math.min(ping, pong != 0 ? pong : ping);
                    next = resend != 0 ? Math.min(next, resend) : next;
                    double left = next - uptime();
                    if (broken == null && end == STAY && n == news && st == state && left > 0)
                        wait((long) (left * 1000) + 1);
                }
            }
        }

        /* ---- packets ---- */

        private static final String NO_BROKER = "What answers there is no MQTT broker", NO_TLS = "The broker does not answer with TLS 1.2 or newer", TOO_MUCH = "The broker sends too much";

        private byte[] text(String s) {
            byte[] b = s.getBytes(UTF8);
            return join(new byte[] {(byte) (b.length >> 8), (byte) b.length}, b);
        }

        private byte[] join(byte[]... all) {
            ByteArrayOutputStream b = new ByteArrayOutputStream();
            for (byte[] p : all)
                b.write(p, 0, p.length);
            return b.toByteArray();
        }

        private void send(int first, byte[] body) throws IOException {
            ByteArrayOutputStream b = new ByteArrayOutputStream();
            int n = body.length;
            b.write(first);
            do {
                b.write(n % 128 | (n > 127 ? 128 : 0));
                n /= 128;
            } while (n > 0);
            b.write(body, 0, body.length);
            out.write(b.toByteArray());
            out.flush();
        }

        /* the broker keeps it, for when Home Assistant starts; an empty one is forgotten */
        private void tell(String topic, byte[] d) throws IOException { send(0x31, join(text(topic), d)); }

        private void hello() throws IOException {
            String user = Mqtt.text(c, "user"), password = Mqtt.text(c, "password");
            int flags = 2 /* nothing left over */ | 4 | 32 /* a last will, kept */ | (user.isEmpty() ? 0 : 128 | (password.isEmpty() ? 0 : 64));
            send(0x10, join(text("MQTT"), new byte[] {4, (byte) flags, 0, KEEP}, text("photoframe-" + c.get("id")), text(base + "/status"), text("offline"),
                    user.isEmpty() ? NONE : text(user), password.isEmpty() ? NONE : text(password)));
        }

        private void subscribe() throws IOException {
            byte[] qos = {0};
            send(0x82, join(new byte[] {0, 1}, text(base + "/set/+"), qos, text(BIRTH), qos, own.equals(BIRTH) ? NONE : join(text(own), qos)));
        }

        private void read(InputStream in) {
            String why;
            try {
                double window = 0;
                for (int packets = 0; ; ) {
                    int first = in.read(), n = 0, b, shift = 0;
                    if (first < 0)
                        throw new EOFException();
                    do {
                        if (shift > 21)
                            throw new Lost(NO_BROKER);
                        if ((b = in.read()) < 0)
                            throw new EOFException();
                        n |= (b & 127) << shift;
                        shift += 7;
                    } while (b > 127);
                    if (n > PACKET)
                        throw new Lost(TOO_MUCH);
                    if (uptime() - window > 10 * second) {
                        window = uptime();
                        packets = 0;
                    }
                    if (++packets > PACKETS)
                        throw new Lost(TOO_MUCH);
                    byte[] body = new byte[n];
                    for (int at = 0, r; at < n; at += r)
                        if ((r = in.read(body, at, n - at)) < 0)
                            throw new EOFException();
                    took(first, body);
                }
            } catch (Lost e) {
                why = e.getMessage();
            } catch (SocketTimeoutException e) {
                why = "The broker went silent";
            } catch (IOException | RuntimeException e) {
                why = "The connection was lost";
            }
            synchronized (this) {
                broken = why;
                notifyAll();
            }
        }

        private void took(int first, byte[] b) throws Lost {
            int kind = first >> 4;
            if (kind == 9)              /* subscribed, or not: then it only reports */
                return;
            if (kind == 13) {
                synchronized (this) { pong = 0; }
                return;
            }
            int t = b.length < 2 ? 0 : (b[0] & 255) << 8 | b[1] & 255;
            if (kind != 3 || b.length < t + 2)
                throw new Lost(NO_BROKER);
            /* an old one that the broker kept is not repeated; none with a receipt was asked for */
            if ((first & 7) != 0)
                return;
            String topic = new String(b, 2, t, UTF8), payload = new String(b, t + 2, b.length - t - 2, UTF8), set = base + "/set/";
            if ((topic.equals(BIRTH) || topic.equals(own)) && payload.equals("online"))
                synchronized (this) {   /* it started: a while later, as all devices answer */
                    resend = uptime() + (1 + Math.random() * 9) * second;
                    notifyAll();
                }
            if (topic.startsWith(set))
                take(topic.substring(set.length()), payload, this);
        }
    }
}
