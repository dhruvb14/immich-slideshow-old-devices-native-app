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
    static Mqtt mqtt;
    static int photo = 1;
    static boolean paused, stuck;

    static void say(String s) { System.out.println(s); System.out.flush(); }

    static final Remote.Frame frame = new Remote.Frame() {
        public Map<String, Object> state() {
            Map<String, Object> d = new LinkedHashMap<>(), p = new HashMap<>();
            d.put("version", "1.2.3"); d.put("system", "Test 1"); d.put("started", Store.iso(1e9)); d.put("uptime", 5); d.put("ended", null);
            d.put("home", null); d.put("onScreen", true); d.put("paused", paused); d.put("night", false);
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
            if (b.matches("album|settings")) mqtt.changed(true);
            if (b.equals("check")) store.sync(1024, 768, null);
            return null;
        }
        public String cannotRestart() { return stuck ? "it would not come back" : null; }
        public String beHome(boolean on) { return "no home screen to choose"; }
        public void restart() { say("restart"); }
    };

    /* what Java itself does not take for one is null */
    static List<Object> certs(String file) {
        List<Object> a = new ArrayList<>();
        for (Object s : (List<?>) Json.parse(Store.read(new File(file)))) {
            Map<String, Object> d = null;
            try {
                java.security.cert.X509Certificate c = (java.security.cert.X509Certificate) java.security.cert.CertificateFactory.getInstance("X.509")
                        .generateCertificate(new ByteArrayInputStream(Base64.getDecoder().decode((String) s)));
                d = Cert.info(c, "hall.example");
                d.put("flaw", Cert.flaw(d, 1800000000000L));
            } catch (java.security.cert.CertificateException e) { }
            a.add(d);
        }
        return a;
    }

    /* Java's own verifier says no to everything; on Android it is the real one */
    static boolean isFor(String host, javax.net.ssl.SSLSession s) {
        try {
            return Boolean.TRUE.equals(Cert.info((java.security.cert.X509Certificate) s.getPeerCertificates()[0], host).get("forHost"));
        } catch (javax.net.ssl.SSLPeerUnverifiedException e) { return false; }
    }

    static void run(String l) {
        switch (l) {
        case "on": remote.set(true); break;
        case "off": remote.set(false); break;
        case "renew": remote.renew(); break;
        case "stuck": stuck = true; break;
        case "away": mqtt.stop(); break;
        case "start": mqtt.start(); break;
        case "changed": mqtt.changed(false); break;
        case "mqtt": say(Json.write(mqtt.settings()).replace("\n", " ")); return;
        case "token": say(remote.token() == null ? "none" : remote.token()); return;
        case "pin": say(remote.pin() == null ? "none" : remote.pin()); return;
        }
        if (l.startsWith("user ")) {
            say(remote.rename(l.substring(5)) ? "ok" : "no");
            return;
        }
        if (l.startsWith("certs ")) {
            say(Json.write(certs(l.substring(6))).replace("\n", " "));
            return;
        }
        if (l.startsWith("mqtt ")) {
            @SuppressWarnings("unchecked") Map<String, Object> some = (Map<String, Object>) Json.parse(l.substring(5));
            String wrong = mqtt.change(some, false);
            say(wrong == null ? "ok" : wrong);
            return;
        }
        say("ok");
        if (l.startsWith("hang "))
            try { Thread.sleep(Integer.parseInt(l.substring(5)) * 1000); } catch (InterruptedException e) { }
    }

    public static void main(String[] v) throws Exception {
        Mqtt.names = RemoteTest::isFor;
        store = new Store(new File(v[1]), main::add);
        remote = new Remote(store, main::add, frame, Integer.parseInt(v[0]));
        remote.mqtt = mqtt = new Mqtt(store, main::add, frame, v.length > 2 ? Double.parseDouble(v[2]) : 1);
        mqtt.start();
        store.listener = () -> mqtt.changed(false);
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
