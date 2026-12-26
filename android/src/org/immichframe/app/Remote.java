package org.immichframe.app;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.Inet4Address;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.Charset;
import java.security.SecureRandom;
import java.util.*;
import java.util.concurrent.Callable;
import java.util.concurrent.Executor;
import java.util.concurrent.FutureTask;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.ScheduledThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/** The remote control: a small HTTPS server, off until switched on (docs/remote-control.md).
    A port of src/Remote.m, which has to answer the same.  Nothing of Android in here, so
    that android/test/run.sh can run it on a computer. */
final class Remote {
    static final int PORT = 8181;
    private static final int HEAD = 8192, BODY = 65536, LOG = 512 * 1024;       /* bytes */
    private static final int READ_TIME = 5, TIME = 20, WRONG_TIME = 2, MAIN_TIME = 5;   /* seconds; READ_TIME: from connecting to the end of the request */
    private static final int EACH = 4, ALL = 8;        /* connections of one address, and of all */
    private static final Charset UTF8 = Charset.forName("UTF-8");
    /* no i, l, o, 0 and 1: it is read off the screen and typed */
    private static final String LETTERS = "abcdefghjkmnpqrstuvwxyz23456789";
    private static final String TOKEN = "([" + LETTERS + "]{4}-){6}[" + LETTERS + "]{4}";       /* 138 bits */

    private static final String USER = "[A-Za-z0-9._-]{1,32}";

    /** The slideshow; all of it is called on the main thread. */
    interface Frame {
        Map<String, Object> state();
        /** next, previous, pause, resume, check; album, settings: they changed.  Returns null, or why not */
        String press(String button);
        String cannotRestart();         /* why the app could not open again; null when it can */
        void restart();
        String beHome(boolean on);      /* the home screen of the device; null, or why not */
    }

    Mqtt mqtt;                  /* whose settings can be read and changed here too */
    private final Store store;
    private final Executor main;
    private final Frame frame;
    private final File file;            /* apart from config.json: nothing sent to the app can switch it on */
    private final int port;
    private final List<Connection> open = new ArrayList<>();    /* oldest first; guards itself */
    private ScheduledThreadPoolExecutor timer;
    private volatile ServerSocket server;
    private volatile String token, user = "photoframe";
    private boolean on, making, broken;
    private String problem, key = "", cert = "";        /* as in the file */
    private Identity identity;          /* while it is on */

    Remote(Store store, Executor main, Frame frame, int port) {
        this.store = store;
        this.main = main;
        this.frame = frame;
        this.port = port;
        file = new File(store.folder, "remote.json");
        Object o = Json.parse(Store.read(file));
        Object t = o instanceof Map ? ((Map<?, ?>) o).get("token") : null;
        if (t instanceof String && ((String) t).matches(TOKEN)) {
            token = (String) t;
            on = Boolean.TRUE.equals(((Map<?, ?>) o).get("on"));
            Object u = ((Map<?, ?>) o).get("user");
            if (u instanceof String && ((String) u).matches(USER))
                user = (String) u;
            key = String.valueOf(((Map<?, ?>) o).get("key"));
            cert = String.valueOf(((Map<?, ?>) o).get("cert"));
        }
        start();
    }

    /* ---- the switch: main thread ---- */

    boolean on() { return on; }
    String token() { return token; }
    /** who may log in on the web page, with the token as the password */
    String user() { return user; }
    /** false: 1 to 32 letters, digits, ., - and _ are needed */
    boolean rename(String s) {
        if (!s.matches(USER))
            return false;
        user = s;
        if (token != null)
            save();
        return true;
    }
    /** null when all is well */
    String problem() { return !on ? null : making ? "Preparing the key\u2026" : problem; }
    /** of this device's key, which is made when it is first switched on; null until it is there */
    String pin() { return identity == null ? null : identity.pin; }

    void set(boolean on) {
        this.on = on;
        broken = false;
        problem = null;
        if (on && token == null)
            token = fresh();
        save();
        if (on) {
            start();
        } else {
            stop();
            identity = null;
        }
    }

    /** the old one stops working at once */
    void renew() {
        token = fresh();
        save();
        hangUp();
    }

    private static String fresh() {
        SecureRandom r = new SecureRandom();
        StringBuilder b = new StringBuilder();
        while (b.length() < 34) {
            int n = r.nextInt(LETTERS.length());        /* each as likely as the others */
            b.append(b.length() % 5 == 4 ? '-' : LETTERS.charAt(n));
        }
        return b.toString();
    }

    private void save() {
        Map<String, Object> d = new LinkedHashMap<>();
        d.put("on", on);
        d.put("token", token);
        d.put("user", user);
        d.put("key", key);
        d.put("cert", cert);
        if (!Store.write(file, Json.write(d).getBytes(UTF8)))
            store.log("remote control: the setting could not be saved");
    }

    /** Listens, when it is on and does not yet. */
    void start() {
        if (!on || server != null || making || broken)
            return;
        if (identity != null) {
            listen();
            return;
        }
        making = true;                  /* not on the main thread: it takes an old device a while */
        final String key = this.key, cert = this.cert;
        daemon(() -> {
            Identity i = null;
            String why = null;
            try {
                i = new Identity(key, cert);
            } catch (Exception e) {
                try {
                    i = Identity.fresh();
                } catch (Exception x) { why = x.getClass().getSimpleName(); }
            }
            final Identity got = i;
            final String failed = why;
            main.execute(() -> ready(got, failed));
        }, "remote key").start();
    }

    private void ready(Identity i, String why) {
        making = false;
        if (i == null) {
            broken = true;              /* until it is switched on again; never without encryption */
            problem = "This device cannot make a key for HTTPS";
            store.log("remote control: no key for HTTPS, " + why);
        } else {
            if (!i.key.equals(key)) {   /* kept also if it was switched off meanwhile */
                key = i.key;
                cert = i.cert;
                save();
            }
            if (on) {
                identity = i;
                listen();
            }
        }
        store.tell();
    }

    private void listen() {
        final Identity i = identity;
        final ServerSocket s;
        try {
            s = new ServerSocket();
        } catch (IOException e) {
            problem = "no network";
            return;
        }
        try {
            s.setReuseAddress(true);
            s.bind(new InetSocketAddress(port), ALL);
        } catch (IOException e) {
            if (problem == null)
                store.log("remote control: port " + port + " is in use");
            problem = "Port " + port + " is in use by another app";
            try { s.close(); } catch (IOException x) { /* never opened */ }
            return;
        }
        problem = null;
        if (timer == null) {
            timer = new ScheduledThreadPoolExecutor(1, r -> daemon(r, "remote timer"));
            timer.setRemoveOnCancelPolicy(true);
        }
        server = s;
        daemon(() -> serve(s, i), "remote").start();
    }

    private static Thread daemon(Runnable r, String name) {
        Thread t = new Thread(r, name);
        t.setDaemon(true);
        return t;
    }

    /** Closes the port and every connection. */
    void stop() {
        ServerSocket s = server;
        server = null;
        if (s != null)
            try { s.close(); } catch (IOException e) { /* closed is closed */ }
        hangUp();
    }

    private void hangUp() {
        synchronized (open) {
            for (Connection c : open)
                c.close();
        }
    }

    /** this device's in the home network, or null */
    static String address() {
        String any = null;
        try {
            for (NetworkInterface n : Collections.list(NetworkInterface.getNetworkInterfaces()))
                for (java.net.InetAddress a : Collections.list(n.getInetAddresses())) {
                    if (!(a instanceof Inet4Address) || a.isLoopbackAddress())
                        continue;
                    if (n.getName().matches("(wlan|eth|en).*"))         /* rather than a mobile network or a VPN */
                        return a.getHostAddress();
                    any = a.getHostAddress();
                }
        } catch (IOException | RuntimeException e) { /* none, then */ }
        return any;
    }

    /* ---- connections ---- */

    static final int READING = 0, WRONG = 1, GOOD = 2;  /* WRONG: waits before it hears so */

    private final class Connection {
        final Socket socket;
        final String peer;
        javax.net.ssl.SSLSocket tls;
        int stage = READING;            /* guarded by open */
        private ScheduledFuture<?> end;

        Connection(Socket s) {
            socket = s;
            peer = s.getInetAddress().getHostAddress();
        }
        /* the bare one: closing TLS would send something first, and wait */
        void close() {
            try { socket.shutdownInput(); } catch (IOException e) { /* gone */ }
            try { socket.close(); } catch (IOException e) { /* gone */ }
        }
        void endIn(int seconds) {       /* also ends a read or write that waits */
            if (end != null)
                end.cancel(false);
            end = timer.schedule(this::close, seconds, TimeUnit.SECONDS);
        }
    }

    /** Which connection makes room for a new one: its place in the list, -1 when there is
        room, -2 when the new one has to go.  One address can only be in its own way, and
        those with the right token are never cut off. */
    static int makesRoom(List<String> peers, List<Integer> stages, String peer) {
        int same = 0, reading = -1, wrong = -1, own = -1;
        for (int i = peers.size() - 1; i >= 0; i--) {   /* ends at the oldest */
            boolean its = peers.get(i).equals(peer);
            if (its) same++;
            if (stages.get(i) == READING) reading = i;
            if (stages.get(i) == READING && its) own = i;
            if (stages.get(i) == WRONG) wrong = i;
        }
        if (same >= EACH)
            return own >= 0 ? own : -2;
        if (peers.size() < ALL)
            return -1;
        return reading >= 0 ? reading : wrong >= 0 ? wrong : -2;
    }

    private boolean admit(Connection c) {
        synchronized (open) {
            List<String> peers = new ArrayList<>();
            List<Integer> stages = new ArrayList<>();
            for (Connection o : open) {
                peers.add(o.peer);
                stages.add(o.stage);
            }
            int i = makesRoom(peers, stages, c.peer);
            if (i == -2)
                return false;
            if (i >= 0)
                open.remove(i).close();
            return open.add(c);
        }
    }

    private void serve(ServerSocket s, Identity i) {
        try {
            for (;;) {
                Socket k = s.accept();
                try {
                    /* no IPv6: there a home network is often open to the internet */
                    final Connection c = k.getInetAddress() instanceof Inet4Address ? new Connection(k) : null;
                    if (c == null || !admit(c)) {
                        k.close();
                        continue;
                    }
                    daemon(() -> talk(c, s, i), "remote").start();
                } catch (IOException | RuntimeException | OutOfMemoryError e) {
                    k.close();
                    synchronized (open) {
                        for (Iterator<Connection> o = open.iterator(); o.hasNext(); )
                            if (o.next().socket == k)
                                o.remove();
                    }
                }
            }
        } catch (IOException e) { /* closed, by stop or by the system */ }
        try { s.close(); } catch (IOException e) { /* closed is closed */ }
        main.execute(() -> { if (server == s) server = null; });        /* start opens it again */
    }

    private void talk(Connection c, ServerSocket s, Identity i) {
        boolean restart = false;
        try {
            c.endIn(READ_TIME);
            c.tls = i.server(c.socket, c.peer);
            InputStream in = new BufferedInputStream(c.tls.getInputStream());
            Answer a;
            try {
                a = answer(c, in, s);
            } catch (Answer refused) {
                a = refused;
            }
            c.endIn(TIME);
            restart = a.restart;
            OutputStream out = c.tls.getOutputStream();
            out.write(a.head().getBytes(UTF8));
            out.write(a.body);
            out.flush();
            /* closing with something unread would throw the answer away */
            c.endIn(1);
            c.tls.close();
            c.socket.shutdownOutput();
            InputStream rest = c.socket.getInputStream();
            byte[] b = new byte[4096];
            for (int n = 0; n < BODY / 4096 && rest.read(b) >= 0; n++);
        } catch (IOException e) { /* it went away, or took too long */
        } catch (RuntimeException | OutOfMemoryError e) {       /* never a reason for the frame to stop */
            if (c.stage == GOOD)
                store.log("remote control: " + e.getClass().getSimpleName());
        } finally {
            if (c.end != null)
                c.end.cancel(false);
            c.close();
            synchronized (open) { open.remove(c); }
            if (restart)
                main.execute(frame::restart);
        }
    }

    /* ---- requests ---- */

    private static final class Answer extends Exception {
        final int code;
        final String type, more;
        final byte[] body;
        boolean restart;

        Answer(int code, String type, byte[] body, String more) {
            super(null, null, false, false);
            this.code = code;
            this.type = type;
            this.body = body;
            this.more = more;
        }
        Answer(Object json) { this(200, "application/json", Json.write(json).getBytes(UTF8), ""); }
        Answer(int code, String error) { this(code, error, ""); }
        Answer(int code, String error, String more) {
            this(code, "application/json", Json.write(Collections.singletonMap("error", error)).getBytes(UTF8), more);
        }
        String head() {
            return "HTTP/1.1 " + code + " " + (code == 200 ? "OK" : "Refused") + "\r\nContent-Type: " + type + "; charset=utf-8\r\nContent-Length: " + body.length
                    + "\r\nConnection: close\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\n" + more + "\r\n";
        }
    }

    /* the web page, web/page.html: the same for everybody, and without a login of any use to nobody */
    private static Answer page() throws IOException, Answer {
        try (InputStream in = Remote.class.getResourceAsStream("/page.html")) {
            if (in == null)
                throw new Answer(404, "there is no such path");
            ByteArrayOutputStream b = new ByteArrayOutputStream();
            byte[] some = new byte[8192];
            for (int n; (n = in.read(some)) > 0; )
                b.write(some, 0, n);
            return new Answer(200, "text/html", b.toByteArray(), "Content-Security-Policy: frame-ancestors 'none'\r\nX-Frame-Options: DENY\r\nReferrer-Policy: no-referrer\r\n");
        }
    }

    /* in the same time however much of it is right */
    static boolean same(String given, String token) {
        int bad = given.length() ^ token.length();
        for (int i = 0; i < token.length(); i++)
            bad |= token.charAt(i) ^ (given.isEmpty() ? 0 : given.charAt(i % given.length()));
        return bad == 0;
    }

    /* the lines up to the empty one */
    private static List<String> head(InputStream in) throws IOException, Answer {
        List<String> lines = new ArrayList<>();
        StringBuilder b = new StringBuilder();
        for (int n = 0; n < HEAD; n++) {
            int c = in.read();
            if (c < 0)
                throw new IOException();
            if (c != '\n') {
                b.append((char) c);
                continue;
            }
            if (b.length() > 0 && b.charAt(b.length() - 1) == '\r')
                b.setLength(b.length() - 1);
            if (b.length() == 0)
                return lines;
            lines.add(b.toString());
            b.setLength(0);
        }
        throw new Answer(431, "the request's headers are too long");
    }

    private Answer answer(Connection c, InputStream in, ServerSocket s) throws IOException, Answer {
        List<String> lines = head(in);
        Map<String, String> h = new HashMap<>();
        String[] first = lines.isEmpty() ? new String[0] : lines.get(0).split(" ", -1);
        if (first.length != 3 || !first[0].matches("[A-Z]{1,20}") || !first[1].matches("/[\\x21-\\x7e]*") || !first[2].matches("HTTP/1\\.[01]"))
            throw new Answer(400, "that is no HTTP request");
        for (String l : lines.subList(1, lines.size())) {
            int colon = l.indexOf(':');
            if (colon < 0 || !l.matches("[!-~]+:[\\t -~\\x80-\\xff]*") || h.put(l.substring(0, colon).toLowerCase(Locale.US), l.substring(colon + 1).trim()) != null)
                throw new Answer(400, "that is no HTTP request");
        }
        /* another web page, in the browser of somebody at home */
        if (h.containsKey("origin") && !h.get("origin").equalsIgnoreCase("https://" + h.get("host")))
            throw new Answer(403, "not from another web page");
        if (first[0].equals("GET") && first[1].equals("/"))
            return page();
        String given = h.get("authorization"), ask = "WWW-Authenticate: Bearer\r\n";
        if (given == null)
            throw new Answer(401, "needs the header Authorization: Bearer TOKEN", ask);
        /* Basic: the web page's login; asking for it would open the browser's own */
        if (!(given.regionMatches(true, 0, "Bearer ", 0, 7) && same(given.substring(7).trim(), token)
                || given.regionMatches(true, 0, "Basic ", 0, 6) && same(given.substring(6).trim(), Identity.base64((user + ":" + token).getBytes(UTF8))))) {
            synchronized (open) { c.stage = WRONG; }
            c.endIn(TIME);
            try { Thread.sleep(WRONG_TIME * 1000); } catch (InterruptedException e) { throw new IOException(); }
            throw new Answer(401, "wrong token or user name", ask);
        }
        synchronized (open) { c.stage = GOOD; }

        boolean post = first[0].equals("POST");
        String path = first[1];
        if (path.contains("?"))
            throw new Answer(400, "nothing can be given in the address");
        String may = path.matches("/api/(settings|mqtt)") ? "GET, POST" : path.matches("/api/(state|log)") ? "GET"
                : path.matches("/api/(next|previous|pause|resume|show|check|restart|purge|home)") ? "POST" : null;
        if (may == null)
            throw new Answer(404, "there is no such path");
        if (!Arrays.asList(may.split(", ")).contains(first[0]))
            throw new Answer(405, "use " + may.replace(", ", " or "), "Allow: " + may + "\r\n");

        String length = h.get("content-length");
        if (h.containsKey("transfer-encoding") || length != null && !length.matches("[0-9]{1,18}"))
            throw new Answer(400, "needs a Content-Length");
        long size = length == null ? 0 : Long.parseLong(length);
        if (size > BODY)
            throw new Answer(413, "more than " + BODY + " bytes");
        if (size > 0 && "100-continue".equalsIgnoreCase(h.get("expect")))
            c.tls.getOutputStream().write("HTTP/1.1 100 Continue\r\n\r\n".getBytes(UTF8));
        byte[] body = new byte[(int) size];
        for (int n = 0, r; n < size; n += r)
            if ((r = in.read(body, n, (int) size - n)) < 0)
                throw new IOException();
        c.endIn(TIME);
        return route(path.substring(5), post, body, s);
    }

    /* on the main thread, unless it is busy for long, or the remote control was switched off meanwhile */
    private Answer onMain(ServerSocket s, Callable<Answer> f) throws Answer {
        FutureTask<Answer> t = new FutureTask<>(() -> server == s ? f.call() : new Answer(503, "switched off"));
        main.execute(t);
        try {
            return t.get(MAIN_TIME, TimeUnit.SECONDS);
        } catch (java.util.concurrent.TimeoutException | InterruptedException e) {
            t.cancel(false);
            throw new Answer(503, "the frame is busy");
        } catch (java.util.concurrent.ExecutionException e) {
            store.log("remote control: " + e.getCause().getClass().getSimpleName());
            throw new Answer(500, "that did not work");
        }
    }

    @SuppressWarnings("unchecked")
    private static Map<String, Object> json(byte[] body) throws Answer {
        Object o = null;
        try {
            o = Json.parse(UTF8.newDecoder().decode(ByteBuffer.wrap(body)).toString());
        } catch (CharacterCodingException e) { /* nor is that */ }
        if (!(o instanceof Map))
            throw new Answer(400, "needs a JSON object: {...}");
        return (Map<String, Object>) o;
    }

    /* the most recent part of app.log */
    private Answer log() throws IOException {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        for (String n : new String[] {"app.log.old", "app.log"}) {
            String t = Store.read(new File(store.folder, n));
            if (t != null)
                b.write(t.getBytes(UTF8));
        }
        byte[] all = b.toByteArray();
        int from = Math.max(0, all.length - LOG);
        while (from > 0 && from < all.length && all[from - 1] != '\n')
            from++;
        return new Answer(200, "text/plain", Arrays.copyOfRange(all, from, all.length), "");
    }

    private static Answer done(String why) { return why == null ? new Answer(Collections.singletonMap("ok", true)) : new Answer(409, why); }

    private Map<String, Object> state() {
        Map<String, Object> d = new LinkedHashMap<>(frame.state()), show = new LinkedHashMap<>();
        String now = store.showing();
        show.put("id", now);
        show.put("name", store.nameOf(now));
        show.put("default", now.equals(store.usable(store.showDefault)));
        d.put("showing", show);
        List<Object> all = new ArrayList<>();
        for (String c : store.choices()) {
            Map<String, Object> o = new LinkedHashMap<>();
            o.put("id", c);
            o.put("name", store.nameOf(c));
            all.add(o);
        }
        d.put("albums", all);
        d.put("checking", store.syncing());
        d.put("storage", store.storageState());
        d.put("sources", store.sourceStates());
        return d;
    }

    /** for now: an id of the store's choices, or null for the default.  Returns null, or why not */
    static String showAlbum(Store store, Frame frame, String album) {
        store.showNow = store.usable(store.showDefault).equals(album) ? null : album;
        return frame.press("album");
    }

    private Answer route(String what, boolean post, byte[] body, ServerSocket s) throws IOException, Answer {
        if (what.equals("log"))
            return log();
        if (what.equals("state"))
            return onMain(s, () -> new Answer(state()));
        if (what.equals("settings")) {
            final Map<String, Object> some = post ? json(body) : null;
            return onMain(s, () -> {
                String wrong = some == null || some.isEmpty() ? null : store.change(some);
                if (wrong != null)
                    return new Answer(400, wrong);
                if (some != null && !some.isEmpty()) {
                    store.log("remote control: settings changed");
                    frame.press("settings");
                }
                return new Answer(store.settings());
            });
        }
        if (what.equals("mqtt")) {
            final Map<String, Object> some = post ? json(body) : Collections.<String, Object>emptyMap();
            return onMain(s, () -> {
                String wrong = some.isEmpty() ? null : mqtt.change(some, true);
                if (wrong == null && !some.isEmpty())
                    store.log("remote control: mqtt changed");
                return wrong == null ? new Answer(mqtt.settings()) : new Answer(400, wrong);
            });
        }
        if (what.equals("show")) {
            Map<String, Object> d = json(body);
            final Object album = d.get("album");
            if (d.size() != 1 || !d.containsKey("album") || !(album == null || album instanceof String))
                throw new Answer(400, "needs {\"album\": \"its id or name\"}, or null for the default");
            return onMain(s, () -> {
                String to = null;
                for (String c : store.choices())        /* an id counts before a name */
                    if (c.equals(album) || to == null && store.nameOf(c).equals(album))
                        to = c;
                if (album != null && to == null)
                    return new Answer(400, "there is no such album or mix, or it is off");
                return done(showAlbum(store, frame, to));
            });
        }
        if (what.equals("purge")) {
            final Map<String, Object> d = json(body);
            if (d.size() != 1 || !(d.get("source") instanceof String))
                throw new Answer(400, "needs {\"source\": \"its id\"}");
            return onMain(s, () -> {
                for (Store.Source x : store.sources)
                    if (x.id.equals(d.get("source"))) {
                        store.purge(x);
                        store.log("remote control: photos removed");
                        return done(frame.press("settings"));
                    }
                return new Answer(400, "there is no such source");
            });
        }
        if (what.equals("home")) {
            final Map<String, Object> d = json(body);
            if (d.size() != 1 || !(d.get("on") instanceof Boolean))
                throw new Answer(400, "needs {\"on\": true} or false");
            return onMain(s, () -> done(frame.beHome((Boolean) d.get("on"))));
        }
        if (what.equals("restart"))
            return onMain(s, () -> {
                Answer a = done(frame.cannotRestart());
                if (a.restart = a.code == 200)
                    store.log("remote control: restart");
                return a;
            });
        return onMain(s, () -> done(frame.press(what)));
    }
}
