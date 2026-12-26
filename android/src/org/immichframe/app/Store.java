package org.immichframe.app;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.text.SimpleDateFormat;
import java.util.*;
import java.util.concurrent.Executor;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLSocketFactory;

/** Settings, the local photo cache and syncing.  A port of src/Store.m, which has to
    behave the same (docs/features.md).  Nothing of Android in here, so that
    android/test/run.sh can run it on a computer. */
final class Store {
    static final String ALL = "all";
    /* A photo is deleted only after this many checks in a row did not list it: the
       server answers with a shorter list, not an error, when one album fails. */
    private static final int GONE_CHECKS = 3, GONE_CHECKS_MANY = 24;    /* when more than half would go at once */
    static int checkSpacing = 240;              /* seconds between checks that count */
    static boolean fixedDates;                  /* pictures for a test must not change with the clock */
    static SSLSocketFactory ssl;                /* null: the system's */
    private static final String EMPTY = "the server lists no photos";
    private static final double KEEP_FREE = 500 << 20;          /* never fill the disk beyond this */
    private static final double RESERVE = 2147483648.0;         /* what an automatic limit leaves */
    private static final double TYPICAL = 150000;               /* bytes in a photo, until there are some to measure */

    static final class Source {
        String id, name, url;
        boolean on = true;
        List<String> albumsOff = new ArrayList<>();     /* ids of its albums this frame leaves out */

        String choice(Album a) { return id + "/" + a.id; }      /* no source has a slash in its id */
        boolean has(Album a) { return !albumsOff.contains(a.id); }
        void set(Album a, boolean on) {
            albumsOff.remove(a.id);
            if (!on)
                albumsOff.add(a.id);
        }
    }

    /** One of the albums a server offers, as it says itself.  Not changed once it is in albums. */
    static final class Album {
        String id, name;
        Set<String> photos;                     /* null: never told, it could not be loaded so far */
        boolean failed;                         /* the server could not load it: photos are those from before */
    }

    /** A saved combination of sources */
    static final class Mix {
        String id, name;
        List<String> sources = new ArrayList<>();       /* and albums of them */
    }

    interface Done { void done(boolean ok); }

    /* settings: main thread only; call save after a change */
    final List<Source> sources = new ArrayList<>();
    final List<Mix> mixes = new ArrayList<>();
    double seconds, fade, limitMB, offlineMinutes;
    int syncMinutes, nightStart, nightEnd;      /* minutes after midnight */
    boolean shuffle, night, offlineBanner;
    String showDefault = ALL, showNow;          /* showNow: for the moment, not saved */
    Runnable listener;                          /* on the main thread, after a change */

    final File folder;
    private final File cache;
    private final Executor main;
    private final ExecutorService queue = Executors.newSingleThreadExecutor();

    /* synchronized (state) guards these */
    private final Map<String, Map<String, Object>> state = new HashMap<>();     /* id -> listed, lastOK, error, missing, quota, cursor */
    private final Map<String, Set<String>> seen = new HashMap<>();              /* shown in this round, also when no longer here */
    private String last;                        /* the last one shown, as "id/photo" */
    private final Map<String, Long> down = new HashMap<>();                     /* when it stopped answering */
    private Set<String> live = new HashSet<>();
    private final Map<String, List<Album>> albums = new HashMap<>();    /* source -> what its server offers */
    private double need, room, used;
    private boolean seenChanged;

    private final Map<String, Set<String>> names = new HashMap<>();             /* "id/WxH" -> photos on disk; guards itself */
    private final Map<String, String> lastLog = new HashMap<>();
    private double left;                        /* bytes this sync may still add; queue only */
    private boolean overflow, guessed;
    private volatile boolean syncing;

    Store(File folder, Executor main) {
        this.folder = folder;
        this.main = main;
        cache = new File(folder, "cache");
        cache.mkdirs();
        load();
    }

    void close() { queue.shutdown(); }

    /* Staying away: until a time, or FOR_GOOD, until switched back on.  Not a time far away:
       with a wrong clock one more than an hour ahead does not count. */
    static final long FOR_GOOD = -1;

    /** saved, or 0 when it is over */
    static long awayUntil(long saved, long now) { return saved == FOR_GOOD || saved > now && saved < now + 3600000 ? saved : 0; }

    synchronized void log(String line) {
        File f = new File(folder, "app.log");
        if (f.length() > 256 * 1024)
            f.renameTo(new File(folder, "app.log.old"));
        try (FileOutputStream o = new FileOutputStream(f, true)) {
            o.write((new SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(new Date()) + " " + line + "\n").getBytes("UTF-8"));
        } catch (IOException e) { /* a full disk must not stop the frame */ }
    }

    /* ---- settings ---- */

    static String read(File f) {
        try (InputStream in = new FileInputStream(f)) {
            return new String(all(in, Long.MAX_VALUE), "UTF-8");
        } catch (IOException e) {
            return null;
        }
    }

    private static byte[] all(InputStream in, long until) throws IOException {
        ByteArrayOutputStream o = new ByteArrayOutputStream();
        byte[] b = new byte[16384];
        for (int n; (n = in.read(b)) > 0; ) {
            o.write(b, 0, n);
            if (System.nanoTime() > until)
                throw new IOException("the server is too slow");
        }
        return o.toByteArray();
    }

    static boolean write(File f, byte[] data) {
        File t = new File(f.getPath() + ".new");
        try (FileOutputStream o = new FileOutputStream(t)) {
            o.write(data);
            o.getFD().sync();
        } catch (IOException e) {
            t.delete();
            return false;
        }
        return t.renameTo(f);
    }

    private void write(String name, Object json) {
        try {
            write(new File(folder, name), Json.write(json).getBytes("UTF-8"));
        } catch (IOException e) { throw new AssertionError(e); }
    }

    @SuppressWarnings("unchecked")
    private static Map<String, Object> map(Object o) { return o instanceof Map ? (Map<String, Object>) o : new HashMap<String, Object>(); }
    private static List<?> list(Object o) { return o instanceof List ? (List<?>) o : Collections.emptyList(); }
    private static String text(Object o) { return o instanceof String ? (String) o : null; }
    private static int integer(Object o) { return o instanceof Number ? ((Number) o).intValue() : 0; }

    /* Settings that came over the network: what does not fit in one of these refuses all.
       In a file, the rest still counts. */
    private Set<String> strict = Collections.emptySet();
    private String wrong;

    private void wrong(String setting, String why) {
        if (wrong == null && strict.contains(setting))
            wrong = setting + ": " + why;
    }

    private double num(Map<String, Object> d, String k, double def, double lo, double hi) {
        Object n = d.get(k);
        double v = n instanceof Number ? ((Number) n).doubleValue() : n instanceof Boolean ? ((Boolean) n ? 1 : 0) : def;
        if (d.containsKey(k) && !(n instanceof Number && v >= lo && v <= hi))
            wrong(k, "has to be a number from " + (long) lo + " to " + (long) hi);
        return Math.max(lo, Math.min(hi, v));
    }

    private int whole(Map<String, Object> d, String k, double def, double lo, double hi) {
        double v = num(d, k, def, lo, hi);
        if (v != Math.rint(v))
            wrong(k, "has to be a whole number");
        return (int) v;
    }

    private boolean flag(String setting, Map<String, Object> d, String k, boolean def) {
        Object n = d.get(k);
        double v = n instanceof Number ? ((Number) n).doubleValue() : n instanceof Boolean ? ((Boolean) n ? 1 : 0) : def ? 1 : 0;
        if (d.containsKey(k) && !(n instanceof Boolean || n instanceof Number && (v == 0 || v == 1)))
            wrong(setting, (setting.equals(k) ? "" : k + " ") + "has to be true or false");
        return v > 0;
    }

    /* the entries of sources or mixes */
    private List<Map<String, Object>> entries(Map<String, Object> c, String setting, List<String> keys) {
        List<Map<String, Object>> a = new ArrayList<>();
        if (c.containsKey(setting) && !(c.get(setting) instanceof List))
            wrong(setting, "has to be a list");
        for (Object o : list(c.get(setting))) {
            if (!(o instanceof Map) || !keys.containsAll(map(o).keySet()))
                wrong(setting, "each has to be {" + keys.toString().replaceAll("[\\[\\]]", "") + "}");
            a.add(map(o));
        }
        return a;
    }

    /* an album's id, also "tag:Family", or its name: any short text of one line */
    private static boolean isLine(Object o) {
        return o instanceof String && ((String) o).matches("[^\\p{Cntrl}\\x{80}-\\x{9f}\\x{2028}\\x{2029}]{1,200}");
    }

    /* a name, or null */
    private String name(String setting, Map<String, Object> d) {
        String n = text(d.get("name"));
        if (d.containsKey("name") && (n == null || !n.matches("[^\\x00-\\x1f\\x7f]{1,200}") || !java.nio.charset.Charset.forName("UTF-8").newEncoder().canEncode(n)))
            wrong(setting, "a name has to be a text of 1 to 200 characters");
        return n;
    }

    /* an id, or null */
    private String id(String setting, Map<String, Object> d, Set<String> used) {
        String i = text(d.get("id"));
        if (d.containsKey("id") && (i == null || !i.matches("[A-Za-z0-9_-]{1,100}") || i.equals(ALL)))
            wrong(setting, "an id has to be letters, digits, - and _");
        if (i != null && !used.add(i))
            wrong(setting, "two have the same id");
        return i;
    }

    private static String fresh() { return UUID.randomUUID().toString(); }
    private static String host(String url) {
        try { return new URL(url).getHost(); } catch (IOException e) { return ""; }
    }

    /* A source as config.json has it: by id, or by name in a file written by hand */
    private Source sourceFor(String idOrName) {
        Source found = source(idOrName);
        for (Source s : sources)
            if (found == null && s.name.equals(idOrName))
                found = s;
        return found;
    }

    /* The id of a choice, by id, or by name in a file written by hand; null when there is
       none.  An album its server no longer offers keeps its place: it may come back. */
    private String choiceFor(String idOrName) {
        Source found = sourceFor(idOrName);
        if (found != null)
            return found.id;
        if (idOrName == null)
            return null;
        if (idOrName.contains("/") && source(idOrName.substring(0, idOrName.indexOf('/'))) != null)
            return idOrName;
        for (Source s : sources)
            for (Album a : albumsOf(s))
                if (a.name.equals(idOrName))
                    return s.choice(a);
        return null;
    }

    private void load() {
        for (Map.Entry<String, Object> e : map(Json.parse(read(new File(folder, "state.json")))).entrySet())
            if (e.getValue() instanceof Map)
                state.put(e.getKey(), map(e.getValue()));
        Map<String, Object> old = map(Json.parse(read(new File(folder, "seen.json"))));
        last = text(old.remove("/last"));
        for (Map.Entry<String, Object> e : old.entrySet()) {
            Set<String> s = new HashSet<>();
            for (Object o : list(e.getValue()))
                if (o instanceof String)
                    s.add((String) o);
            seen.put(e.getKey(), s);
        }
        for (Map.Entry<String, Object> e : map(Json.parse(read(new File(folder, "albums.json")))).entrySet()) {
            List<Album> l = new ArrayList<>();
            for (Object o : list(e.getValue())) {
                Map<String, Object> d = map(o);
                Album a = new Album();
                a.id = text(d.get("id"));
                a.name = text(d.get("name"));
                a.failed = Boolean.TRUE.equals(d.get("failed"));
                if (d.get("photos") instanceof List) {
                    a.photos = new HashSet<>();
                    for (Object i : list(d.get("photos")))
                        a.photos.add(String.valueOf(i));
                }
                if (a.id != null && a.name != null)
                    l.add(a);
            }
            if (!l.isEmpty())
                albums.put(e.getKey(), l);
        }
        configure(read(new File(folder, "config.json")));
    }

    /* call it with state locked */
    private void saveAlbums() {
        Map<String, Object> all = new TreeMap<>();
        for (Map.Entry<String, List<Album>> e : albums.entrySet()) {
            List<Object> l = new ArrayList<>();
            for (Album a : e.getValue()) {
                Map<String, Object> d = new LinkedHashMap<>();
                d.put("id", a.id);
                d.put("name", a.name);
                d.put("failed", a.failed);
                if (a.photos != null)
                    d.put("photos", new ArrayList<>(new TreeSet<>(a.photos)));
                l.add(d);
            }
            all.put(e.getKey(), l);
        }
        if (!all.equals(map(Json.parse(read(new File(folder, "albums.json"))))))        /* flash wears out */
            write("albums.json", all);
    }

    /** Takes over a config.json, also one written by hand (sources.example.json). */
    void configure(String json) { take(map(Json.parse(json))); }

    /** Takes over some settings, as in config.json: all of them, or none.  Returns null, or what is wrong. */
    String change(Map<String, Object> some) {
        Map<String, Object> c = settings();
        Map<String, String> was = new HashMap<>();
        for (Source s : sources)
            was.put(s.id, s.url);
        for (String k : some.keySet())
            if (!c.containsKey(k))
                return "there is no setting " + (k.matches("[A-Za-z0-9_-]{1,40}") ? k : "with that name");
        c.putAll(some);
        strict = some.keySet();
        take(c);
        strict = Collections.emptySet();
        if (wrong != null)
            return wrong;
        for (Source s : sources) {
            String old = was.get(s.id), url = s.url;
            if (old != null && !old.equals(url)) {      /* other photos: a cache of its own */
                s.url = old;
                move(s, url);
            }
        }
        if (some.containsKey("show"))
            showNow = null;
        save();
        return null;
    }

    private void take(Map<String, Object> c) {
        List<Source> hadSources = new ArrayList<>(sources);
        List<Mix> hadMixes = new ArrayList<>(mixes);
        String hadDefault = showDefault;
        Set<String> used = new HashSet<>();
        boolean changed = false;

        wrong = null;
        sources.clear();
        mixes.clear();
        for (Map<String, Object> d : entries(c, "sources", Arrays.asList("id", "name", "url", "enabled", "albumsOff"))) {
            Source s = new Source();
            s.url = cleanURL(text(d.get("url")));
            if (s.url == null) {
                wrong("sources", "each needs a url that begins with https:// or http://");
                continue;
            }
            s.name = name("sources", d);
            if (s.name == null)
                s.name = host(s.url);
            s.id = id("sources", d, used);
            if (s.id == null || !s.id.matches("[A-Za-z0-9_-]+")) {      /* it becomes a folder */
                s.id = fresh();
                changed = true;
            }
            s.on = flag("sources", d, "enabled", true);
            if (d.containsKey("albumsOff") && !(d.get("albumsOff") instanceof List))
                wrong("sources", "albumsOff has to be a list of ids");
            for (Object i : list(d.get("albumsOff"))) {
                if (!isLine(i))
                    wrong("sources", "albumsOff has to be a list of ids");
                else if (!s.albumsOff.contains(i))
                    s.albumsOff.add((String) i);
            }
            sources.add(s);
        }
        for (Map<String, Object> d : entries(c, "mixes", Arrays.asList("id", "name", "sources"))) {
            Mix m = new Mix();
            m.id = id("mixes", d, used);
            m.name = name("mixes", d);
            if (m.name == null)
                m.name = "Mix";
            for (Object i : list(d.get("sources"))) {
                String s = choiceFor(text(i));
                if (s == null)
                    wrong("mixes", "one names a source that is not there");
                else if (!m.sources.contains(s))
                    m.sources.add(s);
            }
            if (m.id == null || m.id.isEmpty()) {
                m.id = fresh();
                changed = true;
            }
            if (m.sources.isEmpty())
                wrong("mixes", "each needs at least one source");
            else
                mixes.add(m);
        }
        showDefault = text(c.get("show"));
        if (showDefault == null) {
            if (c.containsKey("show"))
                wrong("show", "has to be the id or name of an album or mix, or all");
            showDefault = ALL;
        }
        if (!showDefault.equals(ALL) && mix(showDefault) == null && !showDefault.equals(choiceFor(showDefault))) {
            String named = choiceFor(showDefault);
            for (Mix m : mixes)
                if (named == null && m.name.equals(showDefault))
                    named = m.id;
            if (named == null)
                wrong("show", "there is no such album or mix");
            showDefault = named == null ? ALL : named;
            changed = true;
        }
        double sec = num(c, "seconds", 10, 3, 3600), cross = num(c, "fade", 1, 0, 5), limit = num(c, "limitMB", 0, 0, 1e7), off = num(c, "offlineMinutes", 15, 0, 1440);
        int every = whole(c, "syncMinutes", 15, 5, 1440), from = whole(c, "nightStart", 22 * 60, 0, 1439), to = whole(c, "nightEnd", 7 * 60, 0, 1439);
        boolean banner = flag("offlineBanner", c, "offlineBanner", true), mixed = flag("shuffle", c, "shuffle", true), dark = flag("night", c, "night", false);
        if (wrong != null) {            /* as if nothing had come */
            sources.clear();
            sources.addAll(hadSources);
            mixes.clear();
            mixes.addAll(hadMixes);
            showDefault = hadDefault;
            return;
        }
        seconds = sec;
        fade = cross;
        syncMinutes = every;
        limitMB = limit;
        offlineBanner = banner;
        offlineMinutes = off;
        shuffle = mixed;
        night = dark;
        nightStart = from;
        nightEnd = to;
        updateLive();
        if (changed)
            save();
    }

    private void updateLive() {
        Set<String> on = new HashSet<>();
        for (Source s : sources)
            if (s.on)
                on.add(s.id);
        synchronized (state) { live = on; }
    }

    private boolean isLive(String id) { synchronized (state) { return live.contains(id); } }

    /** as config.json has them */
    Map<String, Object> settings() {
        List<Object> a = new ArrayList<>(), b = new ArrayList<>();
        for (Source s : sources) {
            Map<String, Object> d = new LinkedHashMap<>();
            d.put("id", s.id);
            d.put("name", s.name);
            d.put("url", s.url);
            d.put("enabled", s.on);
            if (!s.albumsOff.isEmpty())
                d.put("albumsOff", new ArrayList<>(s.albumsOff));
            a.add(d);
        }
        for (Mix m : mixes) {
            Map<String, Object> d = new LinkedHashMap<>();
            d.put("id", m.id);
            d.put("name", m.name);
            d.put("sources", new ArrayList<>(m.sources));
            b.add(d);
        }
        Map<String, Object> c = new LinkedHashMap<>();
        c.put("sources", a);
        c.put("mixes", b);
        c.put("show", showDefault);
        c.put("seconds", seconds);
        c.put("fade", fade);
        c.put("syncMinutes", syncMinutes);
        c.put("shuffle", shuffle);
        c.put("night", night);
        c.put("nightStart", nightStart);
        c.put("nightEnd", nightEnd);
        c.put("limitMB", limitMB);
        c.put("offlineBanner", offlineBanner);
        c.put("offlineMinutes", offlineMinutes);
        return c;
    }

    void save() {
        updateLive();
        write("config.json", settings());
    }

    boolean isNight(Calendar c) {
        int m = c.get(Calendar.HOUR_OF_DAY) * 60 + c.get(Calendar.MINUTE);
        if (!night || nightStart == nightEnd)
            return false;
        return nightStart < nightEnd ? m >= nightStart && m < nightEnd : m >= nightStart || m < nightEnd;
    }

    /** null when it is not one */
    static String cleanURL(String typed) {
        String s = typed == null ? "" : typed.trim();
        if (s.isEmpty() || Pattern.compile("\\s").matcher(s).find())
            return null;
        if (!s.contains("://"))
            s = "https://" + s;
        try {
            URL u = new URL(s);
            String p = u.getProtocol().toLowerCase(Locale.US);
            if (u.getHost().isEmpty() || !(p.equals("https") || p.equals("http")))
                return null;
            return p + "://" + u.getAuthority() + (u.getPath().isEmpty() ? "/" : u.getPath()) + (u.getQuery() == null ? "" : "?" + u.getQuery());
        } catch (IOException e) {
            return null;
        }
    }

    Source add(String name, String url) {
        Source s = new Source();
        s.id = fresh();
        s.url = url;
        s.name = name.isEmpty() ? host(url) : name;
        sources.add(s);
        return s;
    }

    /* the source itself, or an album of it */
    private static boolean isOf(String choice, String id) { return choice != null && (choice.equals(id) || choice.startsWith(id + "/")); }

    void remove(Source source) {
        sources.remove(source);
        for (Mix m : new ArrayList<>(mixes)) {
            for (String i : new ArrayList<>(m.sources))
                if (isOf(i, source.id))
                    m.sources.remove(i);
            if (m.sources.isEmpty())
                mixes.remove(m);
        }
    }

    /** switch it off and delete its saved photos */
    void purge(Source source) {
        final String id = source.id;
        source.on = false;
        save();
        queue.execute(() -> {
            erase(new File(cache, id));
            forget(id);
            synchronized (state) {
                Map<String, Object> st = state.get(id);
                if (st != null)
                    st.keySet().removeAll(Arrays.asList("quota", "cursor", "missing"));
                seen.remove(id);
            }
            changed();
        });
    }

    /** keeps its place in mixes */
    void move(Source source, String url) {
        if (url.equals(source.url))
            return;
        String old = source.id;
        source.url = url;
        source.id = fresh();            /* other photos: a cache of its own */
        for (Mix m : mixes)
            for (int i = 0; i < m.sources.size(); i++)
                if (isOf(m.sources.get(i), old))
                    m.sources.set(i, source.id + m.sources.get(i).substring(old.length()));
        if (isOf(showDefault, old))
            showDefault = source.id + showDefault.substring(old.length());
        if (isOf(showNow, old))
            showNow = source.id + showNow.substring(old.length());
    }

    /* ---- what to show: ALL, a source's id, one of its albums (Source.choice) or a mix's id ---- */

    private Source source(String id) {
        for (Source s : sources)
            if (s.id.equals(id))
                return s;
        return null;
    }

    Mix mix(String id) {
        for (Mix m : mixes)
            if (m.id.equals(id))
                return m;
        return null;
    }

    /** What the server of a source offers; none from an older server, which does not say. */
    List<Album> albumsOf(Source s) {
        synchronized (state) {
            List<Album> l = albums.get(s.id);
            return l == null ? new ArrayList<Album>() : new ArrayList<>(l);
        }
    }

    /** there is something to choose between */
    boolean listsAlbums(Source s) { return albumsOf(s).size() > (s.albumsOff.isEmpty() ? 1 : 0); }

    /** That a choice takes in new albums; null where albums are not told apart */
    String noteOf(String choice) {
        for (Source s : sources)
            if (choice.equals(s.id) && listsAlbums(s))
                return s.albumsOff.isEmpty() ? "All its albums, new ones too" : "Its albums that are on, new ones too";
            else if (choice.equals(ALL) && s.on && listsAlbums(s))
                return "New albums too";
        return null;
    }

    /** The sources, each followed by its albums if there is a choice: {source} or {source, album} */
    List<Object[]> rows(boolean alsoOff) {
        List<Object[]> l = new ArrayList<>();
        for (Source s : sources) {
            l.add(new Object[] {s});
            if (listsAlbums(s) && (alsoOff || s.on))
                for (Album a : albumsOf(s))
                    l.add(new Object[] {s, a});
        }
        return l;
    }

    private int here(Album a, Set<String> photos) {
        Set<String> l = new HashSet<>(photos);
        l.retainAll(a.photos == null ? Collections.<String>emptySet() : a.photos);
        return l.size();
    }

    String statusOf(Source s, Album a) {
        return !s.has(a) ? "Off" : here(a, photosOf(s.id)) + " photos" + (a.failed ? " \u00b7 the server cannot load it now" : "");
    }

    /* a choice that means all of a source */
    private boolean isAllOf(String choice, Source s) {
        Mix m = mix(choice);
        return ALL.equals(choice) || s.id.equals(choice) || m != null && m.sources.contains(s.id);
    }

    /* the albums of a source that a choice names, of those that are on */
    private List<Album> albumsIn(String choice, Source s) {
        List<Album> l = new ArrayList<>();
        Mix m = mix(choice);
        for (Album a : albumsOf(s))
            if (s.has(a) && (s.choice(a).equals(choice) || m != null && m.sources.contains(s.choice(a))))
                l.add(a);
        return l;
    }

    /* the sources behind a choice that are on */
    private List<Source> sourcesOf(String choice) {
        List<Source> a = new ArrayList<>();
        for (Source s : sources)
            if (s.on && (isAllOf(choice, s) || !albumsIn(choice, s).isEmpty()))
                a.add(s);
        return a;
    }

    private static Set<String> photosIn(Collection<Album> albums) {
        Set<String> l = new HashSet<>();
        for (Album a : albums)
            if (a.photos != null)
                l.addAll(a.photos);
        return l;
    }

    /* the photos that are only in albums this frame leaves out */
    private static Set<String> leftOut(List<Album> albums, List<String> off) {
        List<Album> out = new ArrayList<>(), in = new ArrayList<>();
        for (Album a : albums)
            (off.contains(a.id) ? out : in).add(a);
        Set<String> l = photosIn(out);
        l.removeAll(photosIn(in));
        return l;
    }

    /* the photos a choice means, of a source it is about; null: all but those left out */
    private Set<String> only(String choice, Source s) { return isAllOf(choice, s) ? null : photosIn(albumsIn(choice, s)); }

    /* takes the photos away that a choice does not mean */
    private void narrow(Set<String> photos, String choice, Source s) {
        Set<String> only = only(choice, s);
        if (only != null)
            photos.retainAll(only);
        else if (!s.albumsOff.isEmpty())
            photos.removeAll(leftOut(albumsOf(s), s.albumsOff));
    }

    /** those with a source that is on */
    List<String> choices() {
        List<String> a = new ArrayList<>();
        a.add(ALL);
        int on = sourcesOf(ALL).size();
        for (Source s : sources) {
            if (!s.on)
                continue;
            List<String> of = new ArrayList<>();
            if (listsAlbums(s))
                for (Album b : albumsOf(s))
                    if (s.has(b))
                        of.add(s.choice(b));
            /* the source as a whole, unless "All albums" or its only album says the same */
            if (of.isEmpty() || on > 1 && of.size() > 1 || s.id.equals(showDefault))
                a.add(s.id);
            a.addAll(of);
        }
        for (Mix m : mixes)
            if (!sourcesOf(m.id).isEmpty())
                a.add(m.id);
        return a;
    }

    String nameOf(String choice) {
        Source s = source(choice);
        Mix m = mix(choice);
        if (s != null) {        /* without a name of its own, the server's only album names it */
            List<Album> l = albumsOf(s);
            return l.size() == 1 && s.name.equals(host(s.url)) ? l.get(0).name : s.name;
        }
        for (Source x : sources)
            if (isOf(choice, x.id))
                for (Album a : albumsOf(x))
                    if (x.choice(a).equals(choice))
                        return a.name;
        return m != null ? m.name : "All albums";
    }

    /** itself, or ALL when it is gone or off */
    String usable(String choice) { return sourcesOf(choice).isEmpty() ? ALL : choice; }
    String showing() { return usable(showNow != null ? showNow : showDefault); }

    /* ---- cache ---- */

    private static String[] ls(File dir) {
        String[] l = dir.list();
        return l == null ? new String[0] : l;
    }

    private static void erase(File f) {
        for (String n : ls(f))
            erase(new File(f, n));
        f.delete();
    }

    private static String size(int w, int h) { return w + "x" + h; }
    private File file(String id, String size, String photo) { return new File(cache, id + "/" + size + "/" + photo + ".jpg"); }

    /* photos on disk for one size, from memory: there can be tens of thousands */
    private Set<String> namesOf(String id, String size) {
        String k = id + "/" + size;
        synchronized (names) {
            Set<String> s = names.get(k);
            if (s == null) {
                s = new HashSet<>();
                for (String f : ls(new File(cache, k)))
                    if (f.endsWith(".jpg"))
                        s.add(f.substring(0, f.length() - 4));
                names.put(k, s);
            }
            return new HashSet<>(s);
        }
    }

    private int count(String id, String size) {
        synchronized (names) {
            Set<String> s = names.get(id + "/" + size);
            if (s != null)
                return s.size();
        }
        return namesOf(id, size).size();
    }

    void forget(String id) {
        synchronized (names) {
            for (String k : new ArrayList<>(names.keySet()))
                if (id == null || k.startsWith(id + "/"))
                    names.remove(k);
        }
    }

    private String[] sizesOf(String id) { return ls(new File(cache, id)); }

    private Set<String> photosOf(String id) {
        Set<String> all = new HashSet<>();
        for (String n : sizesOf(id))
            all.addAll(namesOf(id, n));
        return all;
    }

    private void unname(String id, String size, String photo) {
        synchronized (names) {
            Set<String> s = names.get(id + "/" + size);
            if (s != null)
                s.remove(photo);
        }
    }

    /* deletes one photo in all sizes; returns the bytes that frees */
    private double delete(String id, String photo) {
        double freed = 0;
        for (String n : sizesOf(id)) {
            File f = file(id, n, photo);
            freed += f.length();
            f.delete();
            unname(id, n, photo);
        }
        return freed;
    }

    private static String photo(File f) { return f.getName().replaceFirst("\\.jpg$", ""); }

    /** one of them is damaged: fetch it again */
    void drop(String path) {
        File f = new File(path), size = f.getParentFile();
        f.delete();
        unname(size.getParentFile().getName(), size.getName(), photo(f));
    }

    private Integer quota(String id) {
        Map<String, Object> st = state.get(id);
        Object q = st == null ? null : st.get("quota");
        return q instanceof Number ? ((Number) q).intValue() : null;
    }

    /* "id/photo", the same for both orientations */
    private static String key(String path) {
        File f = new File(path);
        return f.getParentFile().getParentFile().getName() + "/" + photo(f);
    }

    /** one of them was on screen: not again until all the others were */
    void shown(String path) {
        File f = new File(path);
        String id = f.getParentFile().getParentFile().getName();
        synchronized (state) {
            if (!seen.containsKey(id))
                seen.put(id, new HashSet<String>());
            seen.get(id).add(photo(f));
            last = key(path);
            seenChanged = true;
        }
    }

    /** enough were shown to be worth a sync */
    boolean wantsMore() {
        synchronized (state) {
            String showing = showing();
            for (Source s : sourcesOf(showing)) {
                Integer q = quota(s.id);
                if (q == null)
                    continue;
                Set<String> only = only(showing, s), have = photosOf(s.id), v = seen.containsKey(s.id) ? new HashSet<>(seen.get(s.id)) : new HashSet<String>();
                narrow(v, showing, s);
                narrow(have, showing, s);
                int all = have.size(), listed = only != null ? only.size() : integer(state.get(s.id).get("listed"));
                /* an album just picked, of which little is here */
                if (only != null && all * 4 < Math.min(q, listed) && !down.containsKey(s.id))
                    return true;
                if (v.size() * 4 < Math.max(q, 4) || v.size() >= listed)
                    continue;
                have.retainAll(v);
                /* and some are neither here nor shown */
                if (have.size() * 4 >= Math.max(q, 4) && all + v.size() - have.size() < listed)
                    return true;
            }
        }
        return false;
    }

    /* in order, beginning after the cursor: with a quota the oldest come first */
    private static List<String> after(String cursor, Collection<String> photos) {
        List<String> a = new ArrayList<>(photos);
        Collections.sort(a);
        int n = 0;
        while (cursor != null && n < a.size() && a.get(n).compareTo(cursor) <= 0)
            n++;
        Collections.rotate(a, -n);
        return a;
    }

    /* which orientation's photos to use: just turned, all of the other one's until half
       of this one's are here */
    private String best(String id, int w, int h) {
        return count(id, size(w, h)) * 2 < count(id, size(h, w)) ? size(h, w) : size(w, h);
    }

    int countFor(int w, int h) {
        int c = 0;
        String showing = showing();
        for (Source s : sourcesOf(showing)) {
            String n = best(s.id, w, h);
            if (s.albumsOff.isEmpty() && isAllOf(showing, s)) {
                c += count(s.id, n);
                continue;
            }
            Set<String> l = namesOf(s.id, n);
            narrow(l, showing, s);
            c += l.size();
        }
        return c;
    }

    /** Cached photos of what is showing, for a screen size, as file paths, in the order to
        show them: those not shown yet in this round.  When there are none, a new round
        begins with all. */
    List<String> photosFor(int w, int h) {
        List<String> a = unseen(w, h);
        if (a.isEmpty()) {
            synchronized (state) {
                for (Source s : sourcesOf(showing())) {
                    Set<String> only = only(showing(), s), v = seen.get(s.id);
                    if (v == null)
                        continue;
                    if (only != null)           /* the round of its other albums goes on */
                        v.removeAll(only);
                    else
                        seen.remove(s.id);
                    seenChanged = true;
                }
            }
            a = unseen(w, h);
        }
        if (shuffle)
            Collections.shuffle(a);
        if (a.size() > 1 && key(a.get(0)).equals(last))
            Collections.swap(a, 0, a.size() - 1);
        return a;
    }

    private List<String> unseen(int w, int h) {
        List<String> a = new ArrayList<>();
        String showing = showing();
        for (Source s : sourcesOf(showing)) {
            String n = best(s.id, w, h), cursor = null;
            Set<String> all = namesOf(s.id, n);
            narrow(all, showing, s);
            synchronized (state) {
                if (quota(s.id) != null)
                    cursor = text(state.get(s.id).get("cursor"));
                if (seen.containsKey(s.id))
                    all.removeAll(seen.get(s.id));
            }
            for (String i : after(cursor, all))
                a.add(file(s.id, n, i).getPath());
        }
        return a;
    }

    String statusOf(Source source) {
        Map<String, Object> st;
        Integer q;
        synchronized (state) {
            Map<String, Object> now = state.get(source.id);
            st = now == null ? new HashMap<String, Object>() : new HashMap<>(now);
            q = quota(source.id);
        }
        int files = 0, photos = 0, listed = integer(st.get("listed"));
        for (String n : sizesOf(source.id)) {
            int c = count(source.id, n);
            files += c;
            photos = Math.max(photos, c);
        }
        if (!source.on)
            return photos > 0 ? "Off \u00b7 " + photos + " photos kept" : "Off";
        int all = (q != null ? q : listed) * 2;         /* two orientations */
        String r = q != null ? photos + " of " + listed + " photos here" : photos + " photos on this device", error = text(st.get("error"));
        if (syncing && error == null && files < all - (q != null ? all / 20 : 0))
            return r + " \u00b7 downloading, " + files * 100L / all + "%";
        if (error != null)
            return r + " \u00b7 " + error;
        if (q != null)
            return r + " \u00b7 streaming ahead";
        if (st.get("lastOK") instanceof Number)
            return r + " \u00b7 checked " + (fixedDates ? "Jan 1, 12:00" : new SimpleDateFormat("MMM d, HH:mm", Locale.US)
                    .format(new Date(((Number) st.get("lastOK")).longValue() * 1000)));
        return r + " \u00b7 not checked yet";
    }

    /** for the remote control, whose key takes a while */
    void tell() { if (listener != null) listener.run(); }

    /** the time in seconds, for the remote control; null for 0 */
    static String iso(double t) {
        if (t <= 0)
            return null;
        SimpleDateFormat f = new SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US);
        f.setTimeZone(TimeZone.getTimeZone("UTC"));
        return f.format(new Date((long) (t * 1000)));
    }

    /** what the remote control tells: no addresses, those are settings */
    List<Object> sourceStates() {
        List<Object> a = new ArrayList<>();
        for (Source s : sources) {
            Map<String, Object> d = new LinkedHashMap<>();
            int photos = 0;
            for (String n : sizesOf(s.id))
                photos = Math.max(photos, count(s.id, n));
            d.put("id", s.id);
            d.put("name", s.name);
            d.put("enabled", s.on);
            d.put("photos", photos);
            synchronized (state) {
                Map<String, Object> st = map(state.get(s.id));
                d.put("listed", st.get("listed"));
                d.put("checked", iso(st.get("lastOK") instanceof Number ? ((Number) st.get("lastOK")).doubleValue() : 0));
                d.put("error", st.get("error"));
                d.put("offline", down.containsKey(s.id));
            }
            List<Object> l = new ArrayList<>();
            Set<String> all = photosOf(s.id);
            for (Album b : albumsOf(s)) {
                Map<String, Object> x = new LinkedHashMap<>();
                x.put("id", s.choice(b));
                x.put("name", b.name);
                x.put("enabled", s.has(b));
                x.put("photos", here(b, all));
                x.put("failed", b.failed);
                l.add(x);
            }
            d.put("albums", l);
            a.add(d);
        }
        return a;
    }

    Map<String, Object> storageState() {
        Map<String, Object> d = new LinkedHashMap<>();
        boolean streaming = streaming();
        synchronized (state) {          /* bytes; null: not measured yet */
            d.put("used", room > 0 ? (Object) Math.rint(used) : null);
            d.put("limit", room > 0 ? (Object) Math.rint(room) : null);
        }
        d.put("streaming", streaming);
        return d;
    }

    /* ---- storage ---- */

    private static String bytes(double b) {
        return b >= 1e9 ? String.format(Locale.US, "%.1f GB", b / 1e9) : String.format(Locale.US, "%.0f MB", b / 1e6);
    }

    /** The albums that are on do not fit in the limit: each keeps an equal share, and
        photos that were shown make room for the next. */
    boolean streaming() {
        synchronized (state) {
            for (String id : live)
                if (quota(id) != null)
                    return true;
        }
        return false;
    }

    String storageText() {
        synchronized (state) {
            /* while streaming it depends on which photos are here just now */
            return room > 0 ? bytes(fixedDates && streaming() ? 0 : used) + " used of " + bytes(room) : "Not measured yet";
        }
    }

    /** null when everything fits */
    String streamingText() {
        if (!streaming())
            return null;
        synchronized (state) {
            return "Your albums need about " + (need > 0 ? bytes(need) : "more space") + ", which is more than fits. The frame streams ahead: it keeps an equal part of every album and swaps photos it has shown for new ones. To keep whole albums, raise the limit, or tap a source to remove its photos.";
        }
    }

    /* average size of a saved photo of one source, from a sample */
    private double average(String id) {
        double sum = 0;
        int n = 0;
        for (String size : sizesOf(id)) {
            List<String> l = new ArrayList<>(namesOf(id, size));
            for (int i = 0; i < l.size(); i += Math.max(1, l.size() / 50), n++)
                sum += file(id, size, l.get(i)).length();
        }
        if (sum > 0)
            return sum / n;
        guessed = true;
        return TYPICAL;
    }

    private double files(String id) {
        double n = 0;
        for (String s : sizesOf(id))
            n += count(id, s);
        return n;
    }

    /* Decides who may keep how much: sets or clears every source's quota. */
    private void plan(List<Source> todo, double limit) {
        final Map<String, Double> avg = new HashMap<>(), want = new HashMap<>();
        Set<String> on = new HashSet<>(), everyone;
        double inUse = 0, off = 0, total = 0, least = 0;

        guessed = false;
        for (Source t : todo)
            on.add(t.id);
        everyone = new HashSet<>(on);
        everyone.addAll(Arrays.asList(ls(cache)));
        for (String id : everyone) {
            double a = average(id), files = files(id);
            inUse += files * a;
            if (!on.contains(id)) {
                off += files * a;
                continue;
            }
            avg.put(id, a);
            synchronized (state) {
                want.put(id, Math.max(state.containsKey(id) ? integer(state.get(id).get("listed")) * 2.0 : 0, files) * a);
            }
            total += want.get(id);
        }
        double all = Math.max(0, inUse + folder.getUsableSpace() - RESERVE);
        if (limit > 0)
            all = Math.min(all, limit);
        /* a frame with nothing to show helps nobody */
        int few = limit > 0 && limit < 1e8 ? 1 : 20;
        boolean stream = total > (streaming() ? 0.9 : 1) * (all - off);         /* not to and fro */
        double share = Math.max(0, all - off);
        List<String> order = new ArrayList<>(want.keySet());
        Collections.sort(order, (x, y) -> Double.compare(want.get(x), want.get(y)));
        int n = order.size();

        for (String id : order) {
            double part = share / n--, w = want.get(id), one = 2 * avg.get(id);
            synchronized (state) {
                Map<String, Object> st = stateOf(id);
                if (stream && w > part && w > few * one) {
                    double q = Math.max(few, Math.floor(part / one));
                    st.put("quota", q);
                    w = q * one;
                } else {
                    st.remove("quota");
                    st.remove("cursor");
                }
            }
            least += w;
            share = Math.max(0, share - w);
        }
        left = Math.max(all - inUse, least + off - inUse);
        overflow = false;
        synchronized (state) {
            need = total + off;
            room = all;
            used = inUse;
        }
    }

    /* call it with state locked */
    private Map<String, Object> stateOf(String id) {
        if (!state.containsKey(id))
            state.put(id, new HashMap<String, Object>());
        return state.get(id);
    }

    /* What one source still gets in this round */
    private static final class Work {
        List<String> next = new ArrayList<>();  /* photos to have */
        Set<String> fresh = new HashSet<>();    /* the new ones among them */
        LinkedList<String> old = new LinkedList<>();    /* shown, can go: one for each new one */
        String cursor;                          /* the last new one that came */
    }

    /* With a quota: which photos to have next, none twice in a round.  Without: all.  When
       only some albums of the source are showing, they are what comes, and the others can go. */
    private Work choose(List<String> ids, String id, Set<String> only, Set<String> out) {
        Work k = new Work();
        Set<String> have = photosOf(id), shown, skip;
        Integer quota;
        String cursor;
        if (ids == null)
            ids = Collections.emptyList();
        synchronized (state) {
            quota = quota(id);
            cursor = text(stateOf(id).get("cursor"));
            shown = seen.containsKey(id) ? new HashSet<>(seen.get(id)) : new HashSet<String>();
        }
        if (quota == null) {
            k.next.addAll(ids);
            return k;
        }
        skip = new HashSet<>(shown);
        shown.retainAll(have);
        Set<String> unseen = new HashSet<>(have), idle = new HashSet<>(have);
        List<String> wanted = new ArrayList<>(ids);
        if (only != null)
            wanted.retainAll(only);
        if (only != null && !wanted.isEmpty()) {
            ids = wanted;
            idle.removeAll(only);
        } else {
            idle.retainAll(out);
        }
        shown.removeAll(idle);
        unseen.removeAll(shown);
        unseen.removeAll(idle);
        List<String> keep = after(cursor, unseen);
        k.old.addAll(after(cursor, idle));
        k.old.addAll(after(cursor, shown));
        /* over the quota, a little is fine: what was shown goes first, then the last to come */
        if (have.size() > quota + quota / 20) {
            while (!k.old.isEmpty() && have.size() > quota) {
                have.remove(k.old.getFirst());
                left += delete(id, k.old.removeFirst());
            }
            if (keep.size() > quota) {
                for (String i : keep.subList(quota, keep.size()))
                    left += delete(id, i);
                keep = new ArrayList<>(keep.subList(0, quota));
                cursor = keep.get(keep.size() - 1);
                synchronized (state) { stateOf(id).put("cursor", cursor); }
            }
            have = photosOf(id);
        }
        skip.addAll(have);
        k.next.addAll(keep);
        for (String i : after(cursor, ids)) {
            if (k.next.size() >= quota)
                break;
            if (skip.contains(i))
                continue;
            k.next.add(i);
            k.fresh.add(i);
        }
        k.next.retainAll(new HashSet<>(ids));   /* photos no longer listed count as kept, but cannot be fetched */
        return k;
    }

    /* ---- the server ---- */

    static String endpoint(String base, String file, String query) {
        try {
            URL u = new URL(base);
            String p = u.getPath().isEmpty() ? "/" : u.getPath(), last = p.substring(p.lastIndexOf('/') + 1);
            if (last.contains("."))
                p = p.substring(0, p.length() - last.length());
            if (!p.endsWith("/"))
                p += "/";
            String q = query != null ? query : u.getQuery();
            return u.getProtocol() + "://" + u.getAuthority() + p + file + (q == null ? "" : "?" + q);
        } catch (IOException e) {
            return base;
        }
    }

    private static final class Answer {
        int code;               /* 0: no connection */
        byte[] body;            /* only with code 200 */
        String error;
    }

    private static Answer get(String url) {
        Answer a = new Answer();
        HttpURLConnection c = null;
        long until = System.nanoTime() + 90_000_000_000L;
        try {
            for (int hop = 0; ; hop++) {
                c = (HttpURLConnection) new URL(url).openConnection();
                c.setConnectTimeout(30000);
                c.setReadTimeout(30000);
                c.setUseCaches(false);
                c.setInstanceFollowRedirects(false);    /* it would not go from http to https */
                if (ssl != null && c instanceof HttpsURLConnection)
                    ((HttpsURLConnection) c).setSSLSocketFactory(ssl);
                int code = c.getResponseCode();
                String to = c.getHeaderField("Location");
                if (code / 100 == 3 && to != null && hop < 5) {
                    url = new URL(new URL(url), to).toString();
                    c.disconnect();
                    continue;
                }
                if (code < 100)
                    throw new IOException("that is no web server");
                InputStream in = code < 400 ? c.getInputStream() : c.getErrorStream();
                byte[] body = in == null ? new byte[0] : all(in, until);
                a.code = code;
                if (code == 200)
                    a.body = body;
                else
                    a.error = "server answered " + code;
                return a;
            }
        } catch (IOException | RuntimeException e) {
            a.code = 0;
            a.error = explain(e);
            if (c != null)
                c.disconnect();
            return a;
        }
    }

    private static String explain(Exception e) {
        if (e instanceof java.net.UnknownHostException) return "address not found";
        if (e instanceof java.net.SocketTimeoutException) return "the server does not answer";
        if (e instanceof java.net.ConnectException) return "could not connect to the server";
        if (e instanceof java.net.SocketException || e instanceof java.io.EOFException) return "the connection was lost";
        if (e instanceof javax.net.ssl.SSLException) return "secure connection failed (certificate or date)";
        return e.getMessage() == null ? e.getClass().getSimpleName() : e.getMessage();
    }

    /** from a manifest or page; null if neither */
    static List<String> photoIDsIn(byte[] data) {
        if (data == null)
            return null;
        String page;
        try { page = new String(data, "UTF-8"); } catch (IOException e) { throw new AssertionError(e); }
        Object d = Json.parse(page), l = null;
        if (d instanceof Map) {
            l = map(d).get("photos");
        } else {                /* a server without manifest.php: the page carries the list */
            Matcher m = Pattern.compile("photos:\\s*(\\[[^\\]]*\\])").matcher(page);
            if (m.find())
                l = Json.parse(m.group(1));
        }
        if (!(l instanceof List))
            return null;
        Set<String> ids = new LinkedHashSet<>();
        for (Object p : (List<?>) l) {
            String i = text(map(p).get("id"));
            if (i != null && i.matches("[A-Za-z0-9_-]{1,100}"))         /* they become file names */
                ids.add(i);
        }
        return new ArrayList<>(ids);
    }

    /** of a manifest; null when it has none */
    static List<Album> albumsIn(byte[] data) {
        List<String> ids = photoIDsIn(data);
        if (ids == null)
            return null;
        Map<String, Object> d;
        try { d = map(Json.parse(new String(data, "UTF-8"))); } catch (IOException e) { throw new AssertionError(e); }
        Set<String> good = new HashSet<>(ids);
        Map<String, Album> all = new LinkedHashMap<>();
        Map<String, Set<String>> in = new HashMap<>();
        for (Object o : list(d.get("albums"))) {
            Map<String, Object> x = map(o);
            if (!isLine(x.get("id")) || all.containsKey(x.get("id")))
                continue;
            Album a = new Album();
            a.id = text(x.get("id"));
            a.name = isLine(x.get("name")) ? text(x.get("name")) : a.id;
            a.failed = Boolean.TRUE.equals(x.get("error"));
            in.put(a.id, new HashSet<String>());
            all.put(a.id, a);
        }
        for (Object p : all.isEmpty() ? Collections.emptyList() : list(d.get("photos")))
            if (good.contains(map(p).get("id")))
                for (Object a : list(map(p).get("albums")))
                    if (in.containsKey(a))
                        in.get(a).add(text(map(p).get("id")));
        for (Album a : all.values())
            a.photos = a.failed ? null : in.get(a.id);
        return all.isEmpty() ? null : new ArrayList<>(all.values());
    }

    /* Takes over what a server says about its albums.  One it could not load keeps the
       photos it had.  Returns those of albums that it no longer offers. */
    private Set<String> takeAlbums(List<Album> now, String id) {
        synchronized (state) {
            List<Album> gone = new ArrayList<>(), old = albums.get(id);
            for (Album was : old == null ? new ArrayList<Album>() : old) {
                Album is = null;
                if (now != null)
                    for (Album a : now)
                        if (a.id.equals(was.id))
                            is = a;
                if (is == null && now != null)
                    gone.add(was);
                if (is != null && is.failed) {
                    is.photos = was.photos;
                    if (is.name.equals(is.id))
                        is.name = was.name;
                }
            }
            if (now != null)
                albums.put(id, now);
            else
                albums.remove(id);
            saveAlbums();
            Set<String> photos = photosIn(gone);
            if (now != null)
                photos.removeAll(photosIn(now));
            return photos;
        }
    }

    private static boolean isImage(byte[] b) {
        int n = b.length;
        if (n < 1000)
            return false;
        if ((b[0] & 255) == 0xff && (b[1] & 255) == 0xd8) {     /* JPEG, whole: its end marker is near the end */
            for (int i = n - 2; i > n - 64; i--)
                if ((b[i] & 255) == 0xff && (b[i + 1] & 255) == 0xd9)
                    return true;
            return false;
        }
        return (b[0] & 255) == 0x89 && b[1] == 'P' && b[2] == 'N' && b[3] == 'G';
    }

    /* what the server has now; null and an error when it did not say */
    private static List<String> listOf(String url, List<Album> albums, String[] error) {
        Answer a = get(endpoint(url, "manifest.php", null));
        List<String> ids = photoIDsIn(a.body);
        List<Album> offered = albumsIn(a.body);
        if (offered != null)
            albums.addAll(offered);
        error[0] = a.error;
        if (ids == null && a.code != 0) {       /* 0: no connection, the page will not load either */
            a = get(url);
            ids = photoIDsIn(a.body);
            error[0] = a.body != null && ids == null ? "no photo list there" : a.error;
        }
        if (ids != null && ids.isEmpty()) {
            error[0] = EMPTY;
            return null;
        }
        return ids;
    }

    /* ---- offline ---- */

    private void answered(boolean yes, String id) {
        synchronized (state) {
            if (yes)
                down.remove(id);
            else if (!down.containsKey(id))
                down.put(id, System.nanoTime());        /* the clock can jump */
        }
    }

    /** null when there is nothing to say */
    String offlineText() {
        StringBuilder b = new StringBuilder();
        int on = 0, gone = 0;
        if (!offlineBanner)
            return null;
        for (Source s : sources) {
            if (!s.on)
                continue;
            on++;
            synchronized (state) {
                Long since = down.get(s.id);
                if (since == null || System.nanoTime() - since < offlineMinutes * 60e9)
                    continue;
            }
            b.append(gone++ > 0 ? ", " : "").append(s.name);
        }
        return gone == 0 ? null : gone == on ? "Server offline" : "Server offline: " + b;
    }

    /** a quick look; lost runs when a server stopped answering */
    void probe(final Runnable lost) {
        final Map<String, String> ask = new LinkedHashMap<>();
        for (Source s : sources)
            synchronized (state) {
                if (s.on && !down.containsKey(s.id))
                    ask.put(s.id, s.url);
            }
        new Thread(() -> {
            boolean any = false;
            for (Map.Entry<String, String> e : ask.entrySet()) {
                /* proxy.php without a photo: a short "bad request" from a server that is up */
                int code = get(endpoint(e.getValue(), "proxy.php", null)).code;
                if (code == 0 || code == 404 || code >= 500) {
                    answered(false, e.getKey());
                    any = true;
                }
            }
            if (any)
                main.execute(lost);
        }, "probe").start();
    }

    /* ---- sync ---- */

    private void changed() {
        main.execute(() -> { if (listener != null) listener.run(); });
    }

    /* With state locked.  sure: photos that are meant to go, however many they are */
    private int deleteGone(Set<String> listed, Set<String> sure, String id, Map<String, Object> st) {
        Set<String> have = photosOf(id), absent = new HashSet<>(have);
        Map<String, Object> was = map(st.get("missing")), missing = new HashMap<>();
        double now = System.currentTimeMillis() / 1000, last = st.get("lastCount") instanceof Number ? ((Number) st.get("lastCount")).doubleValue() : 0;
        boolean count = now - last >= checkSpacing || now < last;
        int gone = 0;

        absent.removeAll(listed);
        int needed = absent.size() * 2 > have.size() ? GONE_CHECKS_MANY : GONE_CHECKS;
        for (String i : absent) {
            int c = integer(was.get(i)) + (count ? 1 : 0);
            if (count && sure.contains(i))      /* as if the first checks were behind it */
                c = Math.max(c, needed - GONE_CHECKS + 1);
            if (c < needed) {
                missing.put(i, c);
                continue;
            }
            delete(id, i);
            if (seen.containsKey(id))
                seen.get(id).remove(i);
            gone++;
        }
        if (count)
            st.put("lastCount", now);
        st.put("missing", missing);
        return gone;
    }

    /* The photos in k that are not here yet, for one orientation.  A new one takes the
       place of an old one.  Returns why it stopped early; photos the server could not
       give go into failed. */
    private String fetch(Work k, String id, String url, int w, int h, boolean first, Set<String> failed, int[] added) {
        String size = size(w, h);
        Set<String> here = namesOf(id, size);

        new File(cache, id + "/" + size).mkdirs();
        for (String i : k.next) {
            if (here.contains(i))
                continue;
            if (overflow || !isLive(id))
                return null;
            if (folder.getUsableSpace() < KEEP_FREE)
                return "this device is nearly full";
            Answer a = get(endpoint(url, "proxy.php", "asset=" + i + "&width=" + w + "&height=" + h));
            if (a.code == 0) {          /* the network went away: the rest can wait */
                failed.add(i);
                return a.error;
            }
            boolean isNew = first && k.fresh.contains(i);
            if (isNew)
                k.cursor = i;
            if (a.body == null || !isImage(a.body)) {
                failed.add(i);
                continue;
            }
            if (isNew && !k.old.isEmpty())
                left += delete(id, k.old.removeFirst());
            double room;
            synchronized (state) { room = this.room; }
            if (a.body.length > left + room * 0.03) {   /* larger than thought: plan again */
                overflow = true;
                return null;
            }
            if (!write(file(id, size, i), a.body)) {
                failed.add(i);
                continue;
            }
            left -= a.body.length;
            synchronized (names) {
                Set<String> s = names.get(id + "/" + size);
                if (s != null)
                    s.add(i);
            }
            if (++added[0] == 1 || added[0] % 10 == 0)
                changed();
        }
        return null;
    }

    /* of these albums, as the server says now; null for no albums */
    private Set<String> photosNow(List<Album> some, String id) {
        if (some.isEmpty())
            return null;
        Set<String> photos = new HashSet<>();
        synchronized (state) {
            for (Album a : albums.containsKey(id) ? albums.get(id) : some)
                for (Album b : some)
                    if (a.id.equals(b.id) && a.photos != null)
                        photos.addAll(a.photos);
        }
        return photos;
    }

    /* All photos of all sources, or as many as fit, for both orientations: first the
       one in use, so that every album can be shown soon, then the other, so that a
       turn needs no server. */
    private boolean syncAll(List<Source> todo, Map<String, List<Album>> showing, int w, int h, double limit) {
        Map<String, String> partly = new HashMap<>();
        Map<String, Set<String>> without = new HashMap<>();
        Map<String, List<String>> lists = new HashMap<>();
        Map<String, String> errors = new HashMap<>();
        Map<String, Set<String>> failed = new HashMap<>();
        Map<String, int[]> added = new HashMap<>();
        boolean ok = true;

        for (Source t : todo) {
            String[] error = {null};
            List<Album> offered = new ArrayList<>();
            List<String> ids = listOf(t.url, offered, error);
            added.put(t.id, new int[1]);
            failed.put(t.id, new HashSet<String>());
            answered(ids != null || EMPTY.equals(error[0]), t.id);
            if (ids == null) {
                errors.put(t.id, error[0] == null ? "no answer" : error[0]);
                continue;
            }
            Set<String> sure = takeAlbums(offered.isEmpty() ? null : offered, t.id), out = leftOut(offered, t.albumsOff), listed = new HashSet<>(ids);
            StringBuilder failing = new StringBuilder();
            boolean unknown = false;
            ids.removeAll(out);
            sure.addAll(out);
            for (Album a : offered)
                if (a.failed && t.has(a)) {
                    failing.append(failing.length() > 0 ? ", " : "").append(a.name);
                    unknown |= a.photos == null;
                    if (a.photos != null)
                        listed.addAll(a.photos);
                }
            listed.removeAll(out);
            if (failing.length() > 0)
                partly.put(t.id, "the server cannot load " + failing + " now");
            without.put(t.id, out);
            lists.put(t.id, ids);
            int gone;
            synchronized (state) {
                Map<String, Object> st = stateOf(t.id);
                /* unknown: those not listed may be of the album that failed */
                gone = unknown ? 0 : deleteGone(listed, sure, t.id, st);
                st.remove("error");
                st.put("listed", ids.size());
                st.put("lastOK", System.currentTimeMillis() / 1000);
                write("state.json", state);
            }
            if (gone > 0)
                log("removed " + gone + " photos no longer on the server");
        }
        for (int round = 0; round < 3; round++) {
            Map<String, Work> work = new HashMap<>();
            plan(todo, limit);
            for (Source t : todo)
                work.put(t.id, choose(lists.get(t.id), t.id, photosNow(showing.get(t.id), t.id), without.containsKey(t.id) ? without.get(t.id) : new HashSet<String>()));
            changed();
            for (int turn = 0; turn < 2; turn++)
                for (Source t : todo) {
                    Work k = work.get(t.id);
                    if (!lists.containsKey(t.id) || errors.containsKey(t.id))
                        continue;
                    String error = fetch(k, t.id, t.url, turn == 0 ? w : h, turn == 0 ? h : w, turn == 0, failed.get(t.id), added.get(t.id));
                    if (error != null)
                        errors.put(t.id, error);
                    if (turn == 0 && k.cursor != null)
                        synchronized (state) {
                            if (quota(t.id) != null)
                                stateOf(t.id).put("cursor", k.cursor);
                            write("state.json", state);
                        }
                }
            if (!overflow && !(guessed && streaming()))         /* sizes are known now: plan again */
                break;
        }
        for (Source t : todo) {
            String error = errors.get(t.id);
            int bad = failed.get(t.id).size();
            if (error == null && bad > 0)
                error = bad + " photos failed, will retry";
            if (error != null)
                ok = false;
            else                /* no reason to ask again sooner: the server answers */
                error = partly.get(t.id);
            synchronized (state) {
                if (error != null)
                    stateOf(t.id).put("error", error);
                else
                    stateOf(t.id).remove("error");
                write("state.json", state);
            }
            String line = host(t.url) + ": " + (lists.containsKey(t.id) ? lists.get(t.id).size() : 0) + " listed, " + added.get(t.id)[0] + " added" + (error == null ? "" : ", " + error);
            if (error == null || !line.equals(lastLog.get(t.id)))       /* a server away for days: once is enough */
                log(line);
            lastLog.put(t.id, line);
        }
        measure();
        return ok;
    }

    /* after a sync: what is used now */
    private void measure() {
        double sum = 0;
        for (String id : ls(cache))
            sum += files(id) * average(id);
        synchronized (state) {
            used = sum;
        }
        writeSeen();
    }

    private void writeSeen() {
        synchronized (state) {
            if (!seenChanged)
                return;
            Map<String, Object> all = new HashMap<>(seen);
            if (last != null)
                all.put("/last", last);    /* no source has a slash in its id */
            write("seen.json", all);
            seenChanged = false;
        }
    }

    /** now and then, not for every photo: flash wears out.  Does not wait for a sync, which can
        take hours. */
    void saveSeen() { new Thread(this::writeSeen, "seen").start(); }

    boolean syncing() { return syncing; }

    /** one sync at a time; done runs on the main thread, ok = every source worked */
    void sync(final int w, final int h, final Done done) {
        if (syncing)
            return;
        syncing = true;
        updateLive();
        final double limit = limitMB * 1e6;
        final List<Source> todo = new ArrayList<>();
        final Set<String> known = new HashSet<>();
        final Map<String, List<Album>> showing = new HashMap<>();       /* the albums of a source that are showing; none for all */
        for (Source s : sources) {
            known.add(s.id);
            if (!s.on)
                continue;
            Source t = new Source();            /* the main thread may change its own */
            t.id = s.id;
            t.url = s.url;
            t.albumsOff = new ArrayList<>(s.albumsOff);
            todo.add(t);
            showing.put(s.id, isAllOf(showing(), s) ? new ArrayList<Album>() : albumsIn(showing(), s));
        }
        queue.execute(() -> {
            boolean ok = false;
            try {
                /* photos of sources that were deleted or given another address */
                for (String id : ls(cache))
                    if (!known.contains(id))
                        erase(new File(cache, id));
                forget(null);           /* look at the disk again, once in a while */
                synchronized (state) {
                    seen.keySet().retainAll(known);
                    state.keySet().retainAll(known);
                    albums.keySet().retainAll(known);
                    saveAlbums();
                }
                ok = syncAll(todo, showing, w, h, limit);
            } catch (RuntimeException e) {
                log("checking failed: " + e);
            }
            final boolean good = ok;
            main.execute(() -> {
                syncing = false;
                if (listener != null)
                    listener.run();
                if (done != null)
                    done.done(good);
            });
        });
    }
}
