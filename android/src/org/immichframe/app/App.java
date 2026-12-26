package org.immichframe.app;

import android.app.Application;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import java.util.LinkedHashMap;
import java.util.Map;

public class App extends Application implements Remote.Frame {
    Store store;
    Remote remote;
    Mqtt mqtt;
    FrameActivity screen;               /* null when there is none */
    private final double started = System.currentTimeMillis() / 1000;
    private final long startedUp = SystemClock.elapsedRealtime();
    private Map<String, Object> ended;

    @Override public void onCreate() {
        super.onCreate();
        Handler main = new Handler(Looper.getMainLooper());
        if (Build.VERSION.SDK_INT < 24)
            try {
                Mqtt.trust = Certs.withLetsEncrypt(this);
                Store.ssl = Mqtt.trust == null ? null : Identity.asking(Mqtt.trust);
            } catch (java.security.GeneralSecurityException e) { /* the system's then */ }
        store = new Store(getFilesDir(), main::post);
        store.log("started");
        Keeper.watch(this);
        ended = Keeper.lastEnd(this);
        remote = new Remote(store, main::post, this, Remote.PORT);
        mqtt = remote.mqtt = new Mqtt(store, main::post, this, 1);
    }

    /* ---- for the remote control ---- */

    @Override public Map<String, Object> state() {
        Map<String, Object> d = new LinkedHashMap<>();
        String version = "";
        try {
            version = getPackageManager().getPackageInfo(getPackageName(), 0).versionName;
        } catch (android.content.pm.PackageManager.NameNotFoundException e) { /* itself? */ }
        d.put("version", version);
        d.put("system", "Android " + Build.VERSION.RELEASE);
        d.put("started", Store.iso(started));
        d.put("uptime", (SystemClock.elapsedRealtime() - startedUp) / 1000);
        d.put("ended", ended);
        d.put("onScreen", false);
        d.put("paused", false);
        d.put("night", false);
        d.put("photo", null);
        if (screen != null)
            screen.tell(d);
        return d;
    }

    @Override public String press(String button) {
        if (screen != null)
            return screen.press(button);
        return button.matches("album|settings") ? null : "the frame is not on screen";
    }

    @Override public String cannotRestart() {
        return screen == null || !screen.running() ? "the frame is not on screen, and could not open itself again"
                : Keeper.isHome(this) ? null
                : Keeper.awayUntil(this) != 0 ? "the frame was told to stay away, and would not come back by itself"
                : Keeper.canOpenItself() ? null
                : "this version of Android does not let the app open itself again, as it is not the home screen";
    }

    @Override public void restart() {
        store.saveSeen();
        new Handler().postDelayed(() -> Keeper.restart(this), 300);
    }
}
