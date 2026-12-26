package org.immichframe.app;

import java.io.*;
import java.net.URL;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.*;

/** The same checks as test/test.m, against the same server. */
public class StoreTest {
    static int bad;
    static String port;
    static final int W = 1024, H = 768;
    static final BlockingQueue<Runnable> main = new LinkedBlockingQueue<>();
    static final List<Store> stores = new ArrayList<>();

    static void ok(boolean c, String what) {
        System.out.println((c ? "ok   " : "FAIL ") + what);
        if (!c) bad++;
    }
    static void set(String q) throws IOException {
        try (InputStream in = new URL("http://127.0.0.1:" + port + "/set?" + q).openStream()) { while (in.read() >= 0); }
    }
    static Store open(File dir) { Store s = new Store(dir, main::add); stores.add(s); return s; }
    static boolean check(Store s) throws Exception {
        Boolean[] r = {null};
        s.sync(W, H, good -> r[0] = good);
        while (r[0] == null) main.take().run();
        return r[0];
    }
    static void run(int ms) throws Exception {
        long end = System.nanoTime() + ms * 1000000L;
        for (Runnable r; (r = main.poll(Math.max(0, end - System.nanoTime()), TimeUnit.NANOSECONDS)) != null; ) r.run();
    }
    static boolean there(String p) { return new File(p).exists(); }
    static int count(Store s) { return s.photosFor(W, H).size(); }
    static int turned(Store s) { return s.photosFor(H, W).size(); }
    static String key(String p) { File f = new File(p); return f.getParentFile().getParentFile().getName() + "/" + f.getName(); }
    static void showAll(Store s) { for (String p : s.photosFor(W, H)) { s.shown(p); last = key(p); } }
    static Store again(Store s) throws Exception {      /* a restart */
        s.saveSeen(); run(100); s.save();
        return open(s.folder);
    }
    /** Shows n photos, asking anew for each, as after a turn.  How many different ones; 0
        when one came twice in a row. */
    static int play(Store s, int n) {
        Set<String> all = new HashSet<>();
        for (int i = 0; i < n; i++) {
            List<String> l = i % 2 == 0 ? s.photosFor(W, H) : s.photosFor(H, W);
            if (l.isEmpty() || key(l.get(0)).equals(last)) return 0;
            s.shown(l.get(0)); all.add(last = key(l.get(0)));
        }
        return all.size();
    }
    static int shown(Store s, String choice) { s.showNow = choice; return count(s); }
    static int here(Store s) { return ((Number) ((Map<?, ?>) s.sourceStates().get(0)).get("photos")).intValue(); }
    static String last;
    static Calendar at(int h, int m) { Calendar c = Calendar.getInstance(); c.set(Calendar.HOUR_OF_DAY, h); c.set(Calendar.MINUTE, m); return c; }
    static byte[] utf(String s) { return s.getBytes(java.nio.charset.StandardCharsets.UTF_8); }

    static int room(String peers, String peer, Integer... stages) {
        List<String> p = new ArrayList<>();
        for (char c : peers.toCharArray()) p.add("" + c);
        return Remote.makesRoom(p, Arrays.asList(stages), peer);
    }

    @SuppressWarnings({"unchecked", "rawtypes"})
    public static void main(String[] v) throws Exception {
        port = v[0];
        File dir = new File(v[1]);
        Store.checkSpacing = 0;
        String base = "http://127.0.0.1:" + port + "/frame/?album_id=a1";
        int[] b = Bars.find((x, y) -> 0, 30, 40);
        ok(b[0] == 0 && b[1] == 0, "an all black photo is left alone");
        b = Bars.find((x, y) -> y >= 10 && y < 30 ? 0x00c800 : 0, 30, 40);
        ok(b[0] == 0 && b[1] == 10, "black bars above and below a wide photo found");
        ok("{\"a\": [1, 2.5, \"\\\"\\u0001\u00e9\", null, true]}\n".equals(Json.write(Json.parse("{\"a\":[1,2.5,\"\\\"\\u0001\\u00e9\",null,true]}"))), "JSON there and back");
        ok(Json.parse("{\"a\":1") == null && Json.parse("[1] x") == null && Json.parse("") == null, "broken JSON is refused");

        long now = 1700000000000L;
        ok(Store.awayUntil(now + 1800000, now) == now + 1800000 && Store.awayUntil(now - 1, now) == 0 && Store.awayUntil(0, now) == 0, "away for 30 minutes, and no longer");
        ok(Store.awayUntil(now + 7200000, now) == 0, "a wrong clock does not keep it away for ever");
        ok(Store.awayUntil(Store.FOR_GOOD, now) == Store.FOR_GOOD && Store.awayUntil(Store.FOR_GOOD, 0) == Store.FOR_GOOD, "away until switched back on, whatever the clock says");

        Store s = open(dir);
        ok(s.sources.isEmpty() && s.seconds == 10, "defaults without a config");
        ok(Store.cleanURL("  ") == null && Store.cleanURL("ftp://x/") == null && Store.cleanURL("https://") == null && Store.cleanURL("a b") == null, "bad addresses refused");
        ok("https://photos.example.com/".equals(Store.cleanURL(" photos.example.com ")), "https:// added");
        ok("http://h/x/proxy.php?a=1".equals(Store.endpoint("http://h/x/index.php?b=2", "proxy.php", "a=1")) && "http://h/x/manifest.php?b=2".equals(Store.endpoint("http://h/x?b=2", "manifest.php", null)), "addresses of the server's files");
        Store.Source a = s.add("", Store.cleanURL(base));
        s.save();
        String cache = dir + "/cache/" + a.id;
        ok(a.name.equals("127.0.0.1"), "name falls back to the host");
        ok(check(s) && count(s) == 5, "manifest.php, with its query and folder: 5 photos");
        set("manifest=0&n=7");
        ok(check(s) && count(s) == 7, "older server, list taken from the page: 7 photos");
        set("down=1");
        ok(!check(s) && count(s) == 7, "server down: photos stay (" + s.statusOf(a) + ")");
        set("down=0&n=0");
        ok(!check(s) && count(s) == 7, "empty list is an error, photos stay");
        set("n=5");
        check(s); check(s);
        ok(count(s) == 7, "2 photos missing from 2 checks: kept");
        set("n=7"); check(s); set("n=5"); check(s); check(s);
        ok(count(s) == 7, "listed again in between: counting starts over");
        s = open(dir);
        ok(s.sources.size() == 1 && s.sources.get(0).id.equals(a.id), "settings survive a restart");
        check(s);
        ok(count(s) == 5, "missing from the 3rd check in a row, across a restart: removed");
        set("n=1");
        for (int i = 0; i < 23; i++) check(s);
        ok(count(s) == 5, "most photos gone for 23 checks: kept");
        check(s);
        ok(count(s) == 1, "24 checks: removed");
        set("n=6&bad=photo-003&trunc=photo-004");
        ok(!check(s) && count(s) == 4, "a failing and a cut-off photo are skipped, the rest arrive");
        set("bad=&trunc=");
        ok(check(s) && count(s) == 6, "and are fetched at the next check");
        s.sources.get(0).on = false;
        ok(count(s) == 0, "a source that is off is not shown");
        ok(check(s) && there(cache), "its photos are kept");
        s.sources.clear(); check(s);
        ok(!there(cache), "a deleted source's photos are removed");
        ok(Store.photoIDsIn(utf("{\"photos\":[{\"id\":\"../../x\"},{\"id\":\"good-1\"},7]}")).size() == 1, "ids that are no file names are dropped");
        ok(Store.photoIDsIn(utf("<html>login</html>")) == null, "a login page is no list");

        set("n=6");
        Store.Source x = s.add("X", Store.cleanURL(base)), y = s.add("Y", x.url), z = s.add("Z", x.url);
        ok(check(s) && count(s) == 18 && s.showing().equals(Store.ALL), "all albums by default: 3 x 6 photos");
        ok(turned(s) == 18 && s.photosFor(H, W).get(0).contains("768x1024"), "adding fetches every photo for both orientations at once");
        for (Store.Source o : s.sources)
            for (File f : new File(dir, "cache/" + o.id + "/768x1024").listFiles()) f.delete();
        s.forget(null);
        ok(turned(s) == 18, "turned: the other side's photos until its own are here");
        File one = new File(s.photosFor(W, H).get(0));
        Files.copy(one.toPath(), new File(one.getParentFile().getParentFile(), "768x1024/" + one.getName()).toPath());
        s.forget(null);
        ok(turned(s) == 18, "turned: one of its own is no reason to show only that one");
        s.showDefault = x.id;
        ok(count(s) == 6 && s.photosFor(W, H).get(0).contains(x.id), "pinned to one");
        Store.Mix m = new Store.Mix(); m.id = "m1"; m.name = "X + Y"; m.sources.addAll(Arrays.asList(x.id, y.id)); s.mixes.add(m);
        s.showNow = "m1";
        ok(count(s) == 12 && s.nameOf(s.showing()).equals("X + Y") && s.choices().size() == 5, "a mix of two, for now");
        s.save(); s = open(dir); x = s.sources.get(0); y = s.sources.get(1); z = s.sources.get(2);
        ok(s.showing().equals(x.id) && s.mixes.size() == 1 && count(s) == 6, "after a restart: the default again, the mix kept");
        x.on = false;
        ok(s.showing().equals(Store.ALL) && count(s) == 12 && s.choices().size() == 4, "default switched off: all the others");
        x.on = true; s.showNow = "m1";
        ok(count(s) == 12, "switched on again");
        String was = x.id; s.move(x, x.url + "&b=1");
        ok(!x.id.equals(was) && s.showDefault.equals(x.id) && s.mixes.get(0).sources.get(0).equals(x.id), "new address: still the default and in the mix");
        s.remove(x);
        ok(s.showing().equals("m1") && count(s) == 6, "deleted source leaves the mix");
        s.remove(y);
        ok(s.mixes.isEmpty() && s.showing().equals(Store.ALL) && count(s) == 6, "an empty mix goes, all albums instead");

        /* a round: every photo once */
        s.sources.clear();
        Store.Source p6 = s.add("Six", base), p2 = s.add("Two", base + "&n=2");
        check(s);
        File seen = new File(dir, "seen.json");
        String saved = Store.read(seen);
        ok(play(s, 5) == 5 && Objects.equals(saved, Store.read(seen)), "5 of 8 shown: not written for each");
        s = again(s); p6 = s.sources.get(0); p2 = s.sources.get(1);
        ok(count(s) == 3 && turned(s) == 3 && s.countFor(W, H) == 8, "the other 3 are left, also after a restart and a turn");
        s.showNow = p2.id;
        showAll(s);
        s.showNow = p6.id;
        int left = count(s);
        s.showNow = null;
        ok(left > 0 && count(s) == left, "what was shown in one album is not repeated in all albums");
        p2.url = base + "&n=3"; check(s);
        ok(count(s) == left + 1, "a photo that arrives meanwhile still gets its turn");
        showAll(s);
        ok(count(s) == 9, "all shown: a new round with all");
        int rounds = 0;
        showAll(s);
        for (int i = 0; i < 20; i++) if (play(s, 9) == 9) rounds++;
        ok(rounds == 20, "20 rounds: each has every photo once, none twice in a row");
        s.showDefault = p2.id;
        p2.url = base + "&n=2"; for (int i = 0; i < 3; i++) check(s);
        showAll(s);
        int same = 0;
        for (int i = 0; i < 20; i++) {
            String end = null;
            for (String p : s.photosFor(W, H)) s.shown(end = p);
            s = again(s);
            if (key(s.photosFor(H, W).get(0)).equals(key(end))) same++;
        }
        ok(count(s) == 2 && same == 0, "a round does not begin with the last of the one before, also after a restart and a turn");
        p6 = s.sources.get(0); p2 = s.sources.get(1);
        p2.url = base + "&n=1"; for (int i = 0; i < 3; i++) check(s);
        showAll(s);
        ok(count(s) == 1, "a single photo comes again");
        s.showDefault = p6.id; s.shuffle = false;
        showAll(s);
        List<String> order = new ArrayList<>();
        for (int i = 0; i < 6; i++) { String p = s.photosFor(W, H).get(0); order.add(new File(p).getName()); s.shown(p); last = key(p); }
        List<String> sorted = new ArrayList<>(order); Collections.sort(sorted);
        ok(order.equals(sorted) && count(s) == 6, "without shuffle: in order");
        s.shuffle = true;
        s.saveSeen(); run(100); s.save();
        Files.write(seen.toPath(), utf("{\"" + p6.id + "\": [\"photo-000\", \"photo-004\"], \"gone\": [\"x\"]}"));
        s = open(dir); last = null;             /* it does not say which was the last */
        ok(count(s) == 4 && play(s, 4) == 4 && count(s) == 6, "seen.json of an older version");

        /* one album streamed ahead, with a whole one */
        s.sources.clear();
        s.showDefault = Store.ALL;
        s.add("Big", base + "&n=40"); s.add("Small", base + "&n=2");
        s.limitMB = 0.101;
        check(s);
        ok(s.streaming() && count(s) == 10, "8 of 40 photos and 2 of 2 are here");
        for (int r = 1; r < 3; r++) {
            Set<String> all = new HashSet<>();
            for (int i = 0; i < 42; i++) {
                String p = s.photosFor(W, H).get(0);
                s.shown(p); all.add(key(p));
                if (i % 2 == 1) check(s);
                if (i == 21) s = again(s);
            }
            ok(all.size() == 42, "round " + r + ": all 42 once, those that made room do not come back in it");
        }
        set("down=1"); count(s);
        ok(play(s, 4) == 4, "server down");
        s = again(s);
        ok(!check(s) && count(s) == 6 && play(s, 6) == 6 && count(s) == 10, "the 10 that are here make a round, also after a restart");
        set("down=0");

        /* streaming ahead: a fake photo is 5004 bytes, so 0.101 MB holds 10 in both orientations */
        s.sources.clear();
        s.showDefault = Store.ALL;
        Store.Source big = s.add("Big", base + "&n=40");
        s.limitMB = 0.101;
        ok(check(s) && count(s) == 10 && turned(s) == 10 && s.streaming(), "40 photos, room for 10: streams ahead (" + s.statusOf(big) + ")");
        ok(s.streamingText() != null && s.storageText().contains("0 MB"), "and says so (" + s.storageText() + ")");
        List<String> before = s.photosFor(W, H);
        ok(!s.wantsMore(), "nothing shown yet, nothing to fetch");
        for (int i = 0; i < 4; i++) s.shown(before.get(i));
        ok(turned(s) == 6 && count(s) == 6 && s.countFor(W, H) == 10 && s.wantsMore(), "4 shown: the other 6 come first");
        ok(check(s) && s.countFor(W, H) == 10 && count(s) == 10 && !there(before.get(0)) && !there(before.get(3)) && there(before.get(4)) && !s.wantsMore(), "4 new ones took their place");
        Set<String> ever = new HashSet<>();
        for (int i = 0; i < 4; i++) ever.add(new File(before.get(i)).getName());
        for (int i = 0; i < 9; i++) {
            for (String p : s.photosFor(W, H).subList(0, 4)) { ever.add(new File(p).getName()); s.shown(p); }
            check(s);
        }
        ok(ever.size() == 40 && !s.wantsMore(), "all 40 come by, each once");
        showAll(s);
        set("down=1");
        ok(!check(s) && count(s) == 10 && there(s.photosFor(W, H).get(9)), "server down, all shown: they start over, none is deleted");
        s.save(); s = open(dir); big = s.sources.get(0);
        ok(count(s) == 10 && s.streaming() && s.limitMB == 0.101, "the same after a restart");
        ok(s.offlineText() == null, "15 minutes offline before the banner");
        check(s); s.offlineMinutes = 0;
        ok("Server offline".equals(s.offlineText()), "then the banner");
        s.offlineBanner = false;
        s.save(); s = open(dir); big = s.sources.get(0); check(s);
        ok(!s.offlineBanner && s.offlineText() == null, "switched off for good: no banner, also after a restart");
        s.offlineBanner = true;
        set("down=0");
        ok(check(s) && s.offlineText() == null && count(s) == 10, "server back: banner gone, new photos in");
        int[] lost = {0};
        s.probe(() -> lost[0]++); run(300);
        ok(lost[0] == 0 && s.offlineText() == null, "a quick look finds the server up");
        set("down=1");
        s.probe(() -> lost[0]++); run(300);
        ok(lost[0] == 1 && s.offlineText() != null, "and down");
        set("down=0");
        Store.Source two = s.add("Two", base + "&n=30");
        ok(check(s) && count(s) == 10 && s.statusOf(big).startsWith("5 of 40") && s.statusOf(two).startsWith("5 of 30"), "a second album: 5 each");
        Store.Source small = s.add("Small", base + "&n=2");
        ok(check(s) && s.statusOf(big).startsWith("4 of 40") && s.statusOf(small).startsWith("2 photos"), "a small one is whole, the others share the rest");
        s.purge(two); s.purge(small);
        ok(check(s) && !there(dir + "/cache/" + two.id) && s.statusOf(two).equals("Off") && count(s) == 10, "purged: off, photos gone, the room goes to the rest");
        s.limitMB = 0;
        ok(check(s) && s.countFor(W, H) == 40 && !s.streaming() && s.streamingText() == null, "limit raised: the whole album");
        s.limitMB = 0.051;
        ok(check(s) && count(s) == 5 && s.streaming(), "limit lowered: cut to it");
        big.on = false;
        ok(s.statusOf(big).equals("Off \u00b7 5 photos kept"), "off: its photos are kept");
        s.night = true; s.nightStart = 22 * 60; s.nightEnd = 7 * 60;
        ok(s.isNight(at(23, 0)) && s.isNight(at(6, 59)) && !s.isNight(at(7, 0)) && !s.isNight(at(12, 0)), "night past midnight");
        s.nightStart = 60; s.nightEnd = 120;
        ok(s.isNight(at(1, 30)) && !s.isNight(at(2, 0)) && !s.isNight(at(0, 30)), "night within a day");
        Files.write(new File(dir, "config.json").toPath(), utf("{broken"));
        ok(open(dir).seconds == 10, "a broken config falls back to defaults");

        File hand = new File(dir + "-hand");
        hand.mkdirs();
        Files.copy(Paths.get("sources.example.json"), new File(hand, "config.json").toPath());
        s = open(hand);
        ok(s.sources.size() == 3 && s.mixes.size() == 1 && s.mixes.get(0).sources.size() == 2 && s.nameOf(s.showing()).equals("Everyone"), "names, a mix and the default from sources.example.json");
        String mid = s.showing();
        s = open(hand);
        ok(s.showing().equals(mid) && s.mixes.get(0).sources.size() == 2, "the same after a restart");
        /* a server that says which albums it offers */
        set("manifest=1&down=0&n=8&bad=&trunc=");
        File many = new File(dir + "-albums");
        String url = "http://127.0.0.1:" + port + "/frame/?album_id=a1";
        s = open(many);
        Store.Source h = s.add("", url);
        String sid = h.id, dogs = sid + "/d1", cats = sid + "/tag:Cats";
        ok(check(s) && count(s) == 8 && s.choices().equals(Arrays.asList("all", sid)) && !s.listsAlbums(h), "an older server: one album, as before");
        set("albums=d1.Dogs.0.5_tag:Cats.Cats.4.8");
        ok(check(s) && s.albumsOf(h).size() == 2 && s.choices().equals(Arrays.asList("all", dogs, cats)) && s.nameOf(dogs).equals("Dogs"), "it says its albums: there to pick, by name, without setting anything up");
        ok(shown(s, dogs) == 5 && shown(s, cats) == 4 && shown(s, null) == 8 && s.countFor(1024, 768) == 8, "each shows its own photos, one that is in both comes once in all");
        ok(s.statusOf(h, s.albumsOf(h).get(1)).equals("4 photos"), "and what is told about one");
        ok(s.change((Map) Json.parse("{\"mixes\": [{\"id\": \"M\", \"name\": \"Mix\", \"sources\": [\"" + cats + "\"]}], \"show\": \"" + dogs + "\"}")) == null && s.showing().equals(dogs) && shown(s, "M") == 4, "an album in a mix, and as the default");
        s.showNow = null;
        s = open(many); h = s.sources.get(0);
        ok(s.showing().equals(dogs) && count(s) == 5 && s.mixes.size() == 1, "all that after a restart, without the server");
        showAll(s); s.showNow = cats; s.shown(s.photosFor(1024, 768).get(0)); s.showNow = null;
        ok(count(s) == 5 && shown(s, cats) >= 2 && shown(s, cats) <= 3, "a new round of one album leaves the round of the other");
        s.showNow = null;

        set("fail=d1");
        for (int i = 0; i < 30; i++) check(s);
        ok(count(s) == 5 && s.choices().equals(Arrays.asList("all", dogs, cats, "M")) && s.nameOf(dogs).equals("Dogs") && s.statusOf(h).endsWith("the server cannot load Dogs now"), "an album that cannot be loaded, 30 checks long: its photos stay");
        s = open(many); h = s.sources.get(0);
        ok(check(s) && count(s) == 5, "also across a restart");
        set("fail=&albums=d1.Dogs.0.3_tag:Cats.Cats.4.8");
        check(s);
        ok(count(s) == 3 && here(s) == 8 && !s.statusOf(h).endsWith("now"), "back, with 2 photos less: those are no longer shown");
        check(s); check(s);
        ok(here(s) == 7, "and deleted after 3 checks, but not the one that is in the other album");

        set("albums=tag:Cats.Cats.6.8");        /* 5 of 7 go */
        check(s);
        ok(!s.choices().contains(dogs) && s.showing().equals("all") && s.showDefault.equals(dogs), "an album switched off on the server is no longer offered: all take its place");
        check(s); check(s);
        ok(here(s) == 4, "its photos are gone after 3 checks, also when they were most; an album that shrank keeps its for longer");
        set("albums=d1.Dogs.0.3_tag:Cats.Cats.4.8");
        ok(check(s) && s.showing().equals(dogs) && count(s) == 3, "back on the server: the default again");

        h.set(s.albumsOf(h).get(0), false); s.save();
        ok(s.choices().equals(Arrays.asList("all", cats, "M")) && s.showing().equals("all") && count(s) <= 4 && s.countFor(1024, 768) == 4, "switched off on this frame: not shown at once");
        s = open(many); h = s.sources.get(0);
        check(s); check(s); check(s);
        ok(h.albumsOff.equals(Arrays.asList("d1")) && here(s) == 4 && s.statusOf(h, s.albumsOf(h).get(0)).equals("Off"), "and its photos go");
        h.set(s.albumsOf(h).get(0), true);
        ok(check(s) && count(s) == 3, "and on again");
        s.move(h, url + "&x=1");
        ok(s.showDefault.equals(h.id + "/d1") && s.mixes.get(0).sources.equals(Arrays.asList(h.id + "/tag:Cats")) && check(s) && count(s) == 3, "another address: the same album stays picked");
        Store.Source old = s.add("Old", url + "&albums=&n=2");
        ok(check(s) && s.choices().size() == 6 && shown(s, old.id) == 2 && shown(s, "all") == 9 && shown(s, h.id) == 7, "with a second server: each as a whole too");
        ok("All its albums, new ones too".equals(s.noteOf(h.id)) && "New albums too".equals(s.noteOf("all")) && s.noteOf(old.id) == null && s.noteOf(h.id + "/d1") == null, "and the lists say what takes in new albums");
        s.showNow = null; s.showDefault = h.id; s.save();
        set("n=12&albums=d1.Dogs.0.3_tag:Cats.Cats.4.8_n1.New.8.12");
        ok(check(s) && s.showing().equals(h.id) && count(s) == 11, "a whole server picked: an album added there comes in by itself");
        set("n=8&albums=d1.Dogs.0.3_tag:Cats.Cats.4.8");
        s.remove(h);
        ok(s.mixes.isEmpty() && s.showing().equals("all"), "a source that goes takes its albums from the mixes");

        set("albums=d1.Dogs.0.30_c1.Cats.30.60");
        s = open(new File(dir + "-part"));
        h = s.add("", url);
        s.limitMB = 0.101;
        ok(check(s) && s.streaming() && s.countFor(1024, 768) == 10, "more than fits: streaming ahead");
        s.showNow = h.id + "/c1";
        ok(s.wantsMore() && check(s) && s.countFor(1024, 768) == 10 && !s.wantsMore(), "an album just picked, of which nothing was here: it comes");
        int got = 0;
        for (int i = 0; i < 3; i++) { got += play(s, 10); check(s); }
        ok(got == 30, "and all of its 30 photos come by, none of the others' (" + got + ")");
        set("albums=");

        final int R = Remote.READING, W = Remote.WRONG, G = Remote.GOOD;
        ok(room("", "a") == -1 && room("aaa", "a", G, G, G) == -1 && room("aaaa", "b", G, G, G, G) == -1, "connections: room");
        ok(room("aaaa", "a", G, R, W, R) == 1 && room("aaaa", "a", G, G, W, G) == -2, "4 for each address: its oldest that has not said who it is goes, or the new one");
        ok(room("bbbaaaab", "c", G, W, R, W, G, R, G, G) == 2 && room("bbbaaaab", "c", G, W, W, W, G, G, G, G) == 1 && room("bbbbaaaa", "c", G, G, G, G, G, G, G, G) == -2, "8 in all: the same, then one with a wrong token, never one with the right one");
        for (Store o : stores) o.close();
        System.out.println(bad + " failed");
        System.exit(bad > 0 ? 1 : 0);
    }
}
