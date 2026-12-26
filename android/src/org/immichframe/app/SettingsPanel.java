package org.immichframe.app;

import android.content.ActivityNotFoundException;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Typeface;
import android.provider.Settings;
import android.widget.TextView;
import java.text.SimpleDateFormat;
import java.util.Collections;
import java.util.Date;
import java.util.List;
import java.util.Locale;

/** As src/Settings.m does for iOS. */
final class SettingsPanel extends Panel {
    private TextView storageRow, remoteRow, stayingRow;
    private boolean sure;                       /* about a new token */
    private final Runnable limitSet, build = this::rebuild;

    SettingsPanel(FrameActivity f) {
        super(f, "Photo Frame", null);
        limitSet = f::syncNow;
    }

    /* Progress comes in several times a second.  Drawn as part of a frame, or a finger could
       come down between the new rows being made and being laid out, and hit none. */
    @Override void refresh() {
        super.refresh();
        scroll.removeCallbacks(build);
        if (child == null)
            scroll.postOnAnimationDelayed(build, 400);
    }

    @Override void rebuild() {
        /* not under a finger: the tap would be lost.  "Pressed" alone is too late, that takes
           0.1 s, but it lasts until the tap is done */
        if (touched || pressed(scroll))
            scroll.postOnAnimationDelayed(build, 400);
        else
            super.rebuild();
    }

    private static boolean pressed(android.view.View v) {
        if (v.isPressed())
            return true;
        if (v instanceof android.view.ViewGroup)
            for (int i = 0; i < ((android.view.ViewGroup) v).getChildCount(); i++)
                if (pressed(((android.view.ViewGroup) v).getChildAt(i)))
                    return true;
        return false;
    }

    void toStorage() { scrollTo(() -> storageRow); }
    void toRemote() { scrollTo(() -> remoteRow); }
    void toStaying() { scrollTo(() -> stayingRow); }

    private interface Row { TextView get(); }       /* as it is by then */
    private void scrollTo(Row r) {
        scroll.postDelayed(() -> {
            if (!r.get().isLaidOut()) {     /* just drawn again: it is nowhere yet */
                scrollTo(r);
                return;
            }
            int[] row = new int[2], top = new int[2];
            r.get().getLocationInWindow(row);
            scroll.getLocationInWindow(top);
            scroll.scrollBy(0, row[1] - top[1] - dp(48));
        }, 600);
    }

    /* to be read off the screen */
    private void code(String s, String what) {
        TextView t = row(s, what, null, null);
        t.setTypeface(Typeface.MONOSPACE);
        t.setTextSize(14);
    }

    private void homeAssistant() {
        final Mqtt m = frame.app().mqtt;
        String host = (String) m.settings().get("host");
        section("Home Assistant");
        toggle("Show in Home Assistant", m.status(), m.on(), v -> {
            if (m.change(Collections.<String, Object>singletonMap("on", v != 0), false) != null)
                new BrokerPanel(this, true).show();             /* no broker yet */
            refresh();
        }, null);
        row("Broker and name\u2026", host.isEmpty() ? null : Cert.refused(m.settings()) ? host + " \u00b7 look at its certificate" : host, null, () -> new BrokerPanel(this, false).show());
        footer("Shows this frame in Home Assistant through an MQTT broker, with the albums to pick from and buttons to page, pause and check for new photos.");
    }

    private void remote() {
        final Remote r = frame.app().remote;
        section("Remote control");
        remoteRow = toggle("Control over the network", r.problem(), r.on(), v -> {
            r.set(v != 0);
            sure = false;
            refresh();
        }, null);
        if (r.on()) {
            String ip = Remote.address();
            code(Store.fixedDates ? "https://192.0.2.10:8181" : ip == null ? "No network" : "https://" + ip + ":" + Remote.PORT, "Address");
            row(r.user(), "User name for the web page at that address. The token is its password.", null, () -> new UserPanel(this).show());
            code(Store.fixedDates ? "fake-fake-fake-fake-fake-fake-fake" : r.token(), "Token");
            code(Store.fixedDates ? "sha256//ZmFrZS1mYWtlLWZha2UtZmFrZS1mYWtlLWZha2UtZmE=" : r.pin() == null ? "\u2026" : r.pin(), "Key of this device, for clients to check");
            row(sure ? "Tap again: the old token stops working" : "New token\u2026", null, null, () -> {
                if (sure)
                    r.renew();
                sure = !sure;
                rebuild();
            });
        }
        footer("Lets a computer in your home network that has the token control this frame and change its settings. Encrypted with a key made on this device, so programs have to be told to accept that key. For the home network only: never open it to the internet.");
    }

    private static String time(double m) { return String.format(Locale.US, "%02d:%02d", (int) m / 60, (int) m % 60); }

    @Override void fill() {
        section("Photo sources");
        for (final Object[] r : store.rows(false)) {
            final Store.Source s = (Store.Source) r[0];
            if (r.length > 1) {
                final Store.Album a = (Store.Album) r[1];
                indent(toggle(a.name, store.statusOf(s, a), s.has(a), v -> {
                    s.set(a, v != 0);
                    store.save();
                    if (v != 0)
                        frame.syncNow();
                    refresh();
                }, null));
                continue;
            }
            toggle(s.name, android.net.Uri.parse(s.url).getHost() + " \u00b7 " + store.statusOf(s), s.on, v -> {
                s.on = v != 0;
                store.save();
                if (s.on)
                    frame.syncNow();
                refresh();
            }, () -> new SourcePanel(this, s).show());
        }
        row("Add a source\u2026", null, null, () -> new SourcePanel(this, null).show());
        footer("The address of an immich-slideshow server, as you would open it in a browser. Tap a source to change or delete it. One that is off is neither shown nor checked."
                + (store.rows(false).size() > store.sources.size() ? " Below a server that offers several albums are its albums: switch off those this frame should not have." : ""));

        section("Album to show");
        String def = store.usable(store.showDefault);
        for (final String c : store.choices()) {
            final Store.Mix m = store.mix(c);
            TextView change = null;
            if (m != null) {
                change = text("Change", 15, BLUE);
                change.setPadding(dp(16), dp(8), 0, dp(8));
                change.setFocusable(true);
                change.setOnClickListener(v -> new MixPanel(this, m).show());
            }
            String note = store.noteOf(c);
            row(store.nameOf(c), c.equals(def) ? "\u2713 default" + (note == null ? "" : " \u00b7 " + note) : note, change, () -> {
                store.showDefault = c;
                store.showNow = null;
                store.save();
                rebuild();
            });
        }
        row("New mix\u2026", null, null, () -> new MixPanel(this, null).show());
        footer("The default, also after a restart. To show another one just for now, tap the photo, then Albums. A mix combines several.");

        section("Storage");
        stepper("Limit for saved photos", Math.ceil(store.limitMB / 1000), 0, 1000, 1, false, v -> v == 0 ? "automatic" : (int) v + " GB", v -> {
            store.limitMB = v * 1000;
            store.save();
            /* once it stays put: 1 GB on the way to 10 must not delete anything */
            frame.later(limitSet, 3000);
        });
        storageRow = row(store.streaming() ? "Streaming ahead" : "Whole albums saved", store.storageText(), null, null);
        String streaming = store.streamingText();
        footer(streaming != null ? streaming : "Automatic uses the free space but leaves 2 GB. Albums that do not fit are streamed ahead: a part of each is kept here and replaced as it is shown.");

        section("Slideshow");
        stepper("Show each photo for", store.seconds, 3, 3600, 1, false, v -> (int) v + " seconds", v -> { store.seconds = v; store.save(); });
        stepper("Crossfade", store.fade, 0, 5, 0.5, false, v -> String.format(Locale.US, "%.1f seconds", v), v -> { store.fade = v; store.save(); });
        toggle("Shuffle", null, store.shuffle, v -> { store.shuffle = v != 0; store.save(); }, null);
        footer("A photo comes back only after all the others were shown.");

        section("New photos");
        stepper("Check for new photos", store.syncMinutes, 5, 1440, 5, false, v -> "every " + (int) v + " minutes", v -> { store.syncMinutes = (int) v; store.save(); });
        row(store.syncing() && !Store.fixedDates ? "Checking\u2026" : "Check now", null, null, () -> { frame.syncNow(); refresh(); });
        toggle("Show \u201cServer offline\u201d", null, store.offlineBanner, v -> { store.offlineBanner = v != 0; store.save(); }, null);
        footer("After 15 minutes without a server, a red line at the top says so. Turn it off to use the frame where the server is never available; saved photos keep playing.");

        section("Dark at night");
        toggle("Black screen at night", null, store.night, v -> { store.night = v != 0; store.save(); }, null);
        stepper("From", store.nightStart, 0, 1410, 30, true, SettingsPanel::time, v -> { store.nightStart = (int) v; store.save(); });
        stepper("Until", store.nightEnd, 0, 1410, 30, true, SettingsPanel::time, v -> { store.nightEnd = (int) v; store.save(); });

        section("Staying on screen");
        boolean on = Keeper.homeEnabled(frame), home = Keeper.isHome(frame);
        stayingRow = toggle("Be the home screen", !on ? null : home ? "\u2713 it is" : "Not picked in Android yet: tap here", on, v -> {
            Keeper.enableHome(frame, v != 0);
            if (v != 0) {
                Keeper.comeBack(frame);
                pickHome();
            }
            refresh();
        }, on && !home ? this::pickHome : null);
        if (home && !Keeper.launchers(frame).isEmpty()) {
            ResolveInfo r = Keeper.launcher(frame);
            row("Go back to Android's home screen", r == null ? "Android asks which one" : "Opens " + Keeper.name(frame, r), null, () -> Keeper.giveHomeBack(frame));
        }
        row("Open another app\u2026", null, null, this::otherApp);
        long until = Keeper.awayUntil(frame);
        if (until != 0)
            row("Bring the frame back as usual", until == Store.FOR_GOOD ? "Until then nothing opens it by itself, not even a restart"
                    : "The frame stays away until " + new SimpleDateFormat("HH:mm", Locale.US).format(new Date(until)) + " once you press Home", null, () -> {
                Keeper.comeBack(frame);
                if (Keeper.homeEnabled(frame) != on)     /* it was the home screen before */
                    pickHome();
                rebuild();
            });
        else {
            String back = home ? "Goes back to Android's home screen until then" : null;
            if (Keeper.canOpenItself())
                row("Stay away for 30 minutes", back, null, () -> { Keeper.stayAway(frame, System.currentTimeMillis() + 1800000); rebuild(); });
            if (Keeper.canOpenItself() || home)
                row("Stay away until I switch it back on", back, null, () -> { Keeper.stayAway(frame, Store.FOR_GOOD); rebuild(); });
        }
        footer(until == Store.FOR_GOOD ? "The app still opens from its icon. That does not switch this off."
                : home ? "The frame opens after a restart, a crash and with the Home button. To see Android's own just once, use \u201cOpen another app\u2026\u201d."
                : Keeper.canOpenItself() ? "The frame comes back after a restart or a crash, and 5 minutes after you leave it. As the home screen it is there at once."
                : "This version of Android does not let an app open itself. As the home screen, the frame opens after a restart and a crash.");
        homeAssistant();
        remote();
    }

    private void pickHome() {
        Keeper.remember(frame);
        try {
            frame.startActivity(new Intent(Settings.ACTION_HOME_SETTINGS));
        } catch (ActivityNotFoundException e) {         /* then Android asks when Home is pressed */
            frame.startActivity(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME));
        }
    }

    private void otherApp() {
        final PackageManager pm = frame.getPackageManager();
        List<ResolveInfo> apps = pm.queryIntentActivities(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0);
        Collections.sort(apps, new ResolveInfo.DisplayNameComparator(pm));
        Panel p = new Panel(frame, "Open another app", null);
        p.section(null);
        if (Keeper.isHome(frame))
            for (final ResolveInfo r : Keeper.launchers(frame))
                p.row(Keeper.name(frame, r), "Home screen, just this once", null, () -> Keeper.openLauncher(frame, r));
        for (final ResolveInfo r : apps)
            if (!r.activityInfo.packageName.equals(frame.getPackageName()))
                p.row(r.loadLabel(pm).toString(), null, null, () -> {
                    try {
                        frame.startActivity(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                .setComponent(new ComponentName(r.activityInfo.packageName, r.activityInfo.name)));
                    } catch (ActivityNotFoundException | SecurityException e) {
                        store.log("could not open " + r.activityInfo.packageName);
                    }
                });
        open(p);
    }
}
