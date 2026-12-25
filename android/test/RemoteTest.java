package org.immichframe.app;

import java.io.*;
import java.util.*;
import java.util.concurrent.*;

/** As test/remote.m: the app's own remote control around a made-up slideshow, steered by
    test/remote.py through stdin. */
public class RemoteTest {
    static final BlockingQueue<Runnable> main = new LinkedBlockingQueue<>();
    static Store store;
    static Remote remote;
    static int photo = 1;
    static boolean paused, stuck;

    static void say(String s) { System.out.println(s); System.out.flush(); }

    static final Remote.Frame frame = new Remote.Frame() {
        public Map<String, Object> state() {
            Map<String, Object> d = new LinkedHashMap<>(), p = new HashMap<>();
            d.put("version", "1.2.3"); d.put("system", "Test 1"); d.put("started", Store.iso(1e9)); d.put("uptime", 5); d.put("ended", null);
            d.put("onScreen", true); d.put("paused", paused); d.put("night", false);
            p.put("id", String.format("photo-%03d", photo)); p.put("source", "x");
            d.put("photo", p);
            return d;
        }
        public String press(String b) {
            if (b.equals("next")) photo++;
            if (b.equals("previous") && photo == 1) return "there is no photo before this one";
            if (b.equals("previous")) photo--;
            if (b.equals("pause")) paused = true;
            if (b.equals("resume")) paused = false;
            if (b.equals("check")) store.sync(1024, 768, null);
            return null;
        }
        public String cannotRestart() { return stuck ? "it would not come back" : null; }
        public void restart() { say("restart"); }
    };

    static void run(String l) {
        switch (l) {
        case "on": remote.set(true); break;
        case "off": remote.set(false); break;
        case "renew": remote.renew(); break;
        case "stuck": stuck = true; break;
        case "token": say(remote.token() == null ? "none" : remote.token()); return;
        case "pin": say(remote.pin() == null ? "none" : remote.pin()); return;
        }
        say("ok");
        if (l.startsWith("hang "))
            try { Thread.sleep(Integer.parseInt(l.substring(5)) * 1000); } catch (InterruptedException e) { }
    }

    public static void main(String[] v) throws Exception {
        store = new Store(new File(v[1]), main::add);
        remote = new Remote(store, main::add, frame, Integer.parseInt(v[0]));
        Thread t = new Thread(() -> {
            try (BufferedReader in = new BufferedReader(new InputStreamReader(System.in))) {
                for (String l; (l = in.readLine()) != null; ) { String x = l; main.add(() -> run(x)); }
            } catch (IOException e) { }
            System.exit(0);
        });
        t.setDaemon(true);
        t.start();
        for (;;) main.take().run();
    }
}
