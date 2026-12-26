package org.immichframe.app;

import android.app.Activity;
import android.app.KeyguardManager;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.util.Base64;
import android.util.DisplayMetrics;
import android.view.GestureDetector;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.io.File;
import java.util.ArrayList;
import java.util.Calendar;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** The slideshow.  As src/main.m does for iOS. */
public class FrameActivity extends Activity {
    private static final int MATCH = ViewGroup.LayoutParams.MATCH_PARENT, WRAP = ViewGroup.LayoutParams.WRAP_CONTENT;
    private static final int MAX_SIDE = 2560;   /* larger photos cost memory and are no better */
    Store store;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService decoder = Executors.newSingleThreadExecutor();
    private ImageView front, back;
    private View dark;
    private LinearLayout bar;
    private TextView message, info, offline, away;
    private Button pause;
    private Panel panel;                        /* Settings or the albums, when open */
    private List<String> queue = new ArrayList<>();             /* still to show */
    private final List<String> shown = new ArrayList<>();       /* for going back */
    private int w, h;                           /* photos are cut to this */
    private boolean running, paused, loading, decoding, asleep, syncAgain, waiting;
    private boolean fresh;                      /* once this photo is in: the first of another album */
    private int again;                          /* and then so many photos on, or back */
    /* uptime in ms; 0: not set */
    private long nextSync, lastSync, lastProbe, awakeUntil, barUntil, panelUntil, lastSave;
    private final Runnable tick = this::tick, advance = () -> { waiting = false; show(false); },
            hideAway = () -> away.setVisibility(View.GONE);

    private static long now() { return SystemClock.elapsedRealtime(); }
    App app() { return (App) getApplication(); }
    boolean running() { return running; }
    int dp(float v) { return Math.round(v * getResources().getDisplayMetrics().density); }

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        store = app().store;
        app().screen = this;
        Window win = getWindow();
        int flags = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON | WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON;
        if (!lockIsFragile())
            flags |= WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED | WindowManager.LayoutParams.FLAG_DISMISS_KEYGUARD;
        win.addFlags(flags);
        if (Build.VERSION.SDK_INT >= 28)
            win.getAttributes().layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;

        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);
        root.addView(back = new ImageView(this), MATCH, MATCH);
        root.addView(front = new ImageView(this), MATCH, MATCH);
        root.addView(message = text(20, Color.GRAY), MATCH, MATCH);
        message.setGravity(Gravity.CENTER);
        message.setPadding(dp(24), dp(24), dp(24), dp(24));

        bar = new LinearLayout(this);
        bar.setOrientation(LinearLayout.VERTICAL);
        bar.setBackgroundColor(0xa6000000);
        bar.setPadding(dp(8), dp(8), dp(8), dp(8));
        bar.setClickable(true);
        bar.setVisibility(View.GONE);
        bar.addView(info = text(14, Color.WHITE), MATCH, WRAP);
        info.setGravity(Gravity.CENTER);
        LinearLayout buttons = new LinearLayout(this);
        bar.addView(buttons, MATCH, WRAP);
        button(buttons, "Previous", () -> show(true));
        pause = button(buttons, "Pause", this::togglePause);
        button(buttons, "Next", () -> show(false));
        button(buttons, "Albums", this::pickAlbum);
        button(buttons, "Settings", this::openSettings);
        root.addView(bar, new FrameLayout.LayoutParams(MATCH, WRAP, Gravity.BOTTOM));

        offline = text(14, Color.WHITE);
        offline.setGravity(Gravity.CENTER);
        offline.setBackgroundColor(0x99cc0000);
        offline.setPadding(dp(8), dp(4), dp(8), dp(4));
        offline.setVisibility(View.GONE);
        root.addView(offline, MATCH, WRAP);

        away = text(14, Color.WHITE);
        away.setText("This frame will not come back by itself. Settings can change that.");
        away.setGravity(Gravity.CENTER);
        away.setBackgroundColor(0x66000000);
        away.setPadding(dp(8), dp(4), dp(8), dp(4));
        away.setVisibility(View.GONE);
        FrameLayout.LayoutParams below = new FrameLayout.LayoutParams(MATCH, WRAP);
        below.topMargin = dp(28);
        root.addView(away, below);

        dark = new View(this);
        dark.setBackgroundColor(Color.BLACK);
        dark.setVisibility(View.GONE);
        root.addView(dark, MATCH, MATCH);

        final GestureDetector g = new GestureDetector(this, new GestureDetector.SimpleOnGestureListener() {
            @Override public boolean onDown(MotionEvent e) { return true; }
            @Override public boolean onSingleTapUp(MotionEvent e) { tapped(); return true; }
            @Override public boolean onFling(MotionEvent a, MotionEvent b, float vx, float vy) {
                if (a == null || Math.abs(b.getX() - a.getX()) < dp(40) || Math.abs(vx) < Math.abs(vy))
                    return false;
                if (asleep) tapped();
                else show(vx > 0);
                return true;
            }
        });
        root.setOnTouchListener((v, e) -> g.onTouchEvent(e));
        setContentView(root);
        measure();
        asked(getIntent());
    }

    private TextView text(int sp, int color) {
        TextView t = new TextView(this);
        t.setTextSize(sp);
        t.setTextColor(color);
        return t;
    }

    private Button button(LinearLayout row, String title, final Runnable r) {
        Button b = new Button(this, null, android.R.attr.borderlessButtonStyle);
        b.setText(title);
        b.setAllCaps(false);
        b.setTextSize(18);
        b.setTextColor(Color.WHITE);
        b.setSingleLine();
        b.setPadding(0, 0, 0, 0);
        b.setOnClickListener(v -> { barUntil = now() + 10000; r.run(); });
        row.addView(b, new LinearLayout.LayoutParams(0, dp(52), 1));
        return b;
    }

    /* ---- from a computer: install.sh and screens.sh ---- */

    @Override protected void onNewIntent(Intent i) {
        super.onNewIntent(i);
        setIntent(i);
        asked(i);
    }

    private void asked(Intent i) {
        String config = i.getStringExtra("config"), open = i.getStringExtra("panel");
        if (i.getBooleanExtra("fixedDates", false))
            Store.fixedDates = true;
        if (config != null && store.sources.isEmpty()) {        /* only a frame without settings takes them */
            try {
                store.configure(new String(Base64.decode(config, Base64.DEFAULT), "UTF-8"));
                store.save();
                albumChanged();
                nextSync = 0;
            } catch (IllegalArgumentException | java.io.UnsupportedEncodingException e) {
                store.log("the settings sent from a computer were not readable");
            }
        }
        if (Build.HARDWARE.matches("goldfish|ranchu")) {        /* for android/test/device.sh, in an emulator only */
            if ("crash".equals(open)) throw new IllegalStateException("on purpose");
            if ("hang".equals(open)) main.postDelayed(() -> SystemClock.sleep(200000), 6000);
        }
        i.removeExtra("config");
        i.removeExtra("panel");
        if (open == null)
            return;
        closePanel();
        if (open.equals("bar")) { hideBar(); tapped(); }
        else if (open.equals("albums")) pickAlbum();
        else if (open.matches("settings|mix|source|storage|staying|remote|broker|certificate")) {
            openSettings();
            if (open.equals("mix")) new MixPanel((SettingsPanel) panel, null).show();
            if (open.equals("source")) new SourcePanel((SettingsPanel) panel, null).show();
            if (open.equals("storage")) ((SettingsPanel) panel).toStorage();
            if (open.equals("staying")) ((SettingsPanel) panel).toStaying();
            if (open.matches("broker|certificate")) {
                BrokerPanel b = new BrokerPanel((SettingsPanel) panel, false);
                b.show();
                if (open.equals("certificate")) b.certificate();
            }
            if (open.equals("remote")) ((SettingsPanel) panel).toRemote();
        }
    }

    /* ---- running ---- */

    static void hideSystemBars(Window win) {
        win.getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY | View.SYSTEM_UI_FLAG_FULLSCREEN | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                | View.SYSTEM_UI_FLAG_LAYOUT_STABLE | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);
    }

    @Override public void onWindowFocusChanged(boolean has) {
        super.onWindowFocusChanged(has);
        if (has)
            hideSystemBars(getWindow());
    }

    /* The size is settled once: the saved photos stay good whatever Android reports later. */
    private void measure() {
        SharedPreferences p = getSharedPreferences("size", 0);
        DisplayMetrics m = new DisplayMetrics();
        getWindowManager().getDefaultDisplay().getRealMetrics(m);
        int small = p.getInt("small", 0), large = p.getInt("large", 0);
        if (small == 0 || large == 0) {
            double f = Math.min(1, (double) MAX_SIDE / Math.max(m.widthPixels, m.heightPixels));
            small = (int) (Math.min(m.widthPixels, m.heightPixels) * f);
            large = (int) (Math.max(m.widthPixels, m.heightPixels) * f);
            p.edit().putInt("small", small).putInt("large", large).apply();
        }
        boolean wide = m.widthPixels > m.heightPixels;
        w = wide ? large : small;
        h = wide ? small : large;
    }

    @Override public void onConfigurationChanged(Configuration c) {
        super.onConfigurationChanged(c);
        int was = w;
        measure();
        if (was == w)
            return;
        queue.clear();
        shown.clear();
        nextSync = 0;                   /* photos cut for this orientation */
        if (running)
            startOver();
    }

    /* Android 8.0 without on-screen buttons: its System UI crashes when anything shows
       above the lock screen.  There the frame asks for the lock to open instead. */
    private boolean lockIsFragile() {
        return Build.VERSION.SDK_INT == 26 && ViewConfiguration.get(this).hasPermanentMenuKey();
    }

    private void openLock() {
        KeyguardManager k = (KeyguardManager) getSystemService(KEYGUARD_SERVICE);
        if (running && k.isKeyguardLocked())
            k.requestDismissKeyguard(this, null);
    }

    @Override protected void onStart() {
        super.onStart();
        if (lockIsFragile())
            main.postDelayed(this::openLock, 1000);     /* it counts only once this is in front */
        running = true;
        app().screen = this;            /* Home and the icon each have one of their own */
        Keeper.expect(this);
        store.listener = this::storeChanged;
        nextSync = 0;
        lastSave = now();
        main.removeCallbacks(tick);
        tick();
        app().mqtt.changed(false);      /* whether it is the home screen now */
        showNow();
        hintAway();
    }

    @Override protected void onStop() {
        super.onStop();
        running = false;
        if (app().screen == this) {     /* or the other one is in front by now */
            Keeper.beat = 0;
            store.listener = null;
        }
        store.saveSeen();
        main.removeCallbacks(tick);
        stopWaiting();
        wake();
        closePanel();
        hideBar();
        /* not when only the screen was switched off */
        if (((PowerManager) getSystemService(POWER_SERVICE)).isInteractive())
            Keeper.left(this);
        else
            Keeper.cancel(this);
    }

    @Override protected void onDestroy() {
        super.onDestroy();
        if (app().screen == this)
            app().screen = null;
        decoder.shutdown();
    }

    private void tick() {
        long t = now();

        /* on the main thread on purpose: a hung app stops beating */
        Keeper.beat = SystemClock.uptimeMillis();
        main.postDelayed(tick, 5000);
        if (barUntil != 0 && t > barUntil)
            hideBar();
        if (panel != null && t > panelUntil)
            closePanel();
        boolean sleep = store.isNight(Calendar.getInstance()) && t >= awakeUntil && panel == null;
        if (sleep && !asleep)
            sleepNow();
        else if (!sleep && asleep)
            wake();
        if (t >= nextSync)
            sync();
        /* streaming ahead: make room for the next ones before the usual check */
        else if (t - lastSync > 120000 && store.wantsMore())
            sync();
        /* notice a lost server soon, also when checks for photos are hours apart */
        if (store.offlineBanner && !store.syncing() && (lastProbe == 0 || t - lastProbe > 300000)) {
            lastProbe = t;
            store.probe(() -> nextSync = 0);
        }
        if (t - lastSave > 60000) {
            lastSave = t;
            store.saveSeen();
            Keeper.expect(this);
        }
        updateOffline();
        app().remote.start();           /* Android can take the port away */
        app().mqtt.start();
        if (!asleep && !paused && !loading && !waiting)
            show(false);
    }

    private void updateOffline() {
        String t = store.offlineText();
        offline.setVisibility(t == null ? View.GONE : View.VISIBLE);
        offline.setText(t);
    }

    /* for some seconds only: it must not burn in */
    private void hintAway() {
        away.setVisibility(Keeper.awayUntil(this) == Store.FOR_GOOD ? View.VISIBLE : View.GONE);
        later(hideAway, 10000);
    }

    /** once it is quiet for that long */
    void later(Runnable r, long ms) {
        main.removeCallbacks(r);
        main.postDelayed(r, ms);
    }

    void syncNow() {
        syncAgain = store.syncing();
        sync();
    }

    private void sync() {
        if (store.syncing())
            return;
        final int width = w;
        lastSync = now();
        nextSync = lastSync + store.syncMinutes * 60000L;
        store.sync(w, h, ok -> {
            if (width != w)
                nextSync = 0;
            else if (!ok)
                nextSync = now() + 120000;
            if (syncAgain) {            /* an album was added meanwhile: do not let it wait */
                syncAgain = false;
                sync();
            }
        });
        updateMessage();
    }

    private void storeChanged() {
        app().mqtt.changed(false);
        updateMessage();
        updateOffline();
        if (panel != null)
            panel.refresh();
        if (running && front.getDrawable() == null && !loading)
            show(false);
    }

    private void brightness(float b) {
        WindowManager.LayoutParams p = getWindow().getAttributes();
        p.screenBrightness = b;         /* only while this window is shown: Android's own setting stays */
        getWindow().setAttributes(p);
    }

    private void sleepNow() {
        asleep = true;
        stopWaiting();
        hideBar();
        dark.setVisibility(View.VISIBLE);
        brightness(0.01f);
        store.log("night: black, brightness down");
    }

    private void wake() {
        if (asleep)
            brightness(WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE);
        asleep = false;
        dark.setVisibility(View.GONE);
    }

    /* ---- photos ---- */

    private String takeNext() {
        if (queue.isEmpty())
            queue = store.photosFor(w, h);
        while (!queue.isEmpty()) {
            String p = queue.remove(0);
            if (new File(p).exists())           /* or it made room for another */
                return p;
            store.drop(p);
        }
        return null;
    }

    private void stopWaiting() {
        waiting = false;
        main.removeCallbacks(advance);
    }

    private void nextIn(long ms) {
        stopWaiting();
        if (!running || paused || asleep)
            return;
        waiting = true;
        main.postDelayed(advance, ms);
    }

    /* also when another one is just coming in */
    private void showNow() {
        if (loading) again = 1;
        else show(false);
    }

    /* what was shown and pressed before counts no more */
    private void startOver() {
        again = 0;
        fresh = loading;
        show(false);
    }

    private void show(boolean previous) {
        final String path;

        if (loading)
            return;
        if (asleep || !running) {
            again = 0;
            return;
        }
        stopWaiting();
        if (previous) {
            if (shown.size() < 2) {
                again = 0;
                nextIn((long) (store.seconds * 1000));
                return;
            }
            queue.add(0, shown.remove(shown.size() - 1));
            path = shown.remove(shown.size() - 1);
        } else {
            path = takeNext();
        }
        if (path == null) {
            again = 0;
            updateMessage();
            return;
        }
        loading = decoding = true;
        final boolean wide = w > h;
        decoder.execute(() -> {
            final Bitmap b = load(path, wide);
            main.post(() -> display(b, path));
        });
    }

    private Bitmap load(String path, boolean wide) {
        try {
            Bitmap b = BitmapFactory.decodeFile(path);
            if (b == null) {
                if (new File(path).exists())
                    store.drop(path);           /* damaged: fetched again */
                return null;
            }
            int bw = b.getWidth(), bh = b.getHeight();
            if (bw > bh == wide)
                return b;
            /* One cut for the other orientation: without its black bars, which would
               leave a wide photo small in the middle of a wide screen. */
            int[] px = new int[bw * bh];
            b.getPixels(px, 0, bw, 0, 0, bw, bh);
            int[] x = Bars.find((i, j) -> px[j * bw + i], bw, bh);
            return Bitmap.createBitmap(b, x[0], x[1], bw - 2 * x[0], bh - 2 * x[1]);
        } catch (OutOfMemoryError e) {
            store.log("not enough memory for a photo");
            return null;
        }
    }

    private void display(Bitmap b, String path) {
        loading = decoding = false;
        if (!running) {
            again = 0;
            return;
        }
        if (b == null) {                /* deleted meanwhile, or damaged: the next one, soon */
            if (new File(path).exists())
                store.shown(path);      /* no memory for it: the round must end all the same */
            stopWaiting();
            waiting = true;
            main.postDelayed(advance, 500);
            return;
        }
        shown.add(path);
        store.shown(path);
        if (shown.size() > 50)
            shown.remove(0);

        final ImageView in = back, out = front;
        long ms = fresh || again != 0 ? 0 : (long) (store.fade * 1000);
        in.setImageBitmap(b);
        in.setAlpha(0f);
        front = in;
        back = out;
        loading = true;
        in.animate().alpha(1).setDuration(ms);
        out.animate().alpha(0).setDuration(ms);
        main.postDelayed(() -> {
            in.animate().cancel();
            out.animate().cancel();
            in.setAlpha(1f);
            out.setImageDrawable(null);         /* one photo in memory between slides */
            loading = false;
            if (fresh) {
                fresh = false;
                shown.clear();
                show(false);
            } else if (again != 0) {
                boolean previous = again < 0;
                again += previous ? 1 : -1;
                show(previous);
            } else {
                nextIn((long) (store.seconds * 1000));
            }
        }, ms + 50);
        updateMessage();
    }

    private void updateMessage() {
        boolean on = false;
        StringBuilder b = new StringBuilder("No photos yet, trying again soon.\n");
        for (Store.Source s : store.sources)
            if (s.on) {
                on = true;
                b.append("\n").append(s.name).append(": ").append(store.statusOf(s));
            }
        message.setText(front.getDrawable() != null ? "" : !on ? "No photo sources yet.\nTap the screen, then Settings, to add one."
                : store.syncing() ? "Getting photos\u2026" : b);
    }

    /* ---- touch, and the keys of a remote control ---- */

    private void hideBar() {
        bar.setVisibility(View.GONE);
        away.setVisibility(View.GONE);
        barUntil = 0;
    }

    private void tapped() {
        if (store.isNight(Calendar.getInstance()))
            awakeUntil = now() + 120000;
        if (asleep) {
            wake();
            show(false);
        }
        if (bar.getVisibility() == View.VISIBLE) {
            hideBar();
            return;
        }
        info.setText(store.nameOf(store.showing()) + ": " + store.countFor(w, h) + " photos"
                + (store.syncing() ? " \u00b7 checking for new ones\u2026" : store.streaming() ? " \u00b7 streaming ahead" : ""));
        bar.setVisibility(View.VISIBLE);
        hintAway();
        barUntil = now() + 10000;
    }

    @Override public boolean onKeyDown(int key, KeyEvent e) {
        if (bar.getVisibility() != View.VISIBLE || asleep)
            switch (key) {
            case KeyEvent.KEYCODE_DPAD_LEFT: show(true); return true;
            case KeyEvent.KEYCODE_DPAD_RIGHT: show(false); return true;
            case KeyEvent.KEYCODE_DPAD_CENTER: case KeyEvent.KEYCODE_ENTER: case KeyEvent.KEYCODE_MENU:
                tapped();
                if (bar.getVisibility() == View.VISIBLE)
                    pause.requestFocus();
                return true;
            }
        return super.onKeyDown(key, e);
    }

    @SuppressWarnings("deprecation")
    @Override public void onBackPressed() {
        if (bar.getVisibility() == View.VISIBLE)
            hideBar();
        else if (!Keeper.isHome(this))
            moveTaskToBack(true);
    }

    private void togglePause() {
        paused = !paused;
        pause.setText(paused ? "Play" : "Pause");
        if (paused)
            stopWaiting();
        else
            show(false);
        app().mqtt.changed(true);
    }

    /* another album or mix: from its photos at once */
    void albumChanged() {
        queue.clear();
        shown.clear();
        if (store.countFor(w, h) == 0)
            front.setImageDrawable(null);
        startOver();
        updateMessage();
        app().mqtt.changed(true);
    }

    private void closePanel() {
        if (panel != null)
            panel.closeAll();
        panel = null;
    }

    private void open(Panel p, long ms) {
        closePanel();
        hideBar();
        panel = p;
        panelUntil = now() + ms;
        p.show();
    }

    private void pickAlbum() {
        final String def = store.usable(store.showDefault);
        final Panel p = new Panel(this, "Show for now", null);
        p.section(null);
        for (final String c : store.choices())
            p.row((c.equals(store.showing()) ? "\u2713 " : "") + store.nameOf(c) + (c.equals(def) ? " (default)" : ""), null, null, () -> {
                store.showNow = c.equals(def) ? null : c;
                closePanel();
                albumChanged();
            });
        p.footer("Until you pick another or the frame restarts. Settings has the default.");
        p.onDismiss = () -> { if (panel == p) panel = null; };
        open(p, 60000);
    }

    private void openSettings() {
        final SettingsPanel p = new SettingsPanel(this);
        p.onDismiss = () -> {
            if (panel == p)
                panel = null;
            if (running) {
                hintAway();
                albumChanged();
                nextSync = 0;
            }
        };
        open(p, 600000);
    }

    /* ---- remote control ---- */

    void tell(Map<String, Object> d) {
        d.put("onScreen", running);
        d.put("paused", paused);
        d.put("night", asleep);
        if (front.getDrawable() != null && !shown.isEmpty()) {
            File f = new File(shown.get(shown.size() - 1));
            Map<String, Object> p = new LinkedHashMap<>();
            p.put("id", f.getName().replaceFirst("\\.jpg$", ""));
            p.put("source", f.getParentFile().getParentFile().getName());
            d.put("photo", p);
        }
    }

    /** null, or why not */
    String press(String button) {
        if (!running && !button.matches("album|settings"))
            return "the frame is not on screen";
        switch (button) {
        case "next": case "previous":
            if (asleep)
                return "the screen is black for the night";
            if (store.countFor(w, h) == 0)
                return "there are no photos yet";
            int step = button.equals("next") ? 1 : -1;
            /* while another photo comes in, presses wait for it and add up */
            if (step < 0 && (fresh ? 1 : shown.size() + (decoding ? 1 : 0)) + again < 2)
                return "there is no photo before this one";
            if (loading && Math.abs(again + step) > 10)
                return "10 presses are still waiting";
            if (loading) again += step;
            else show(step < 0);
            break;
        case "pause": case "resume":
            if (paused != button.equals("pause"))
                togglePause();
            break;
        case "check":
            syncNow();
            break;
        case "album":
            albumChanged();
            break;
        case "settings":                /* as when their screen is closed, which shows the old ones */
            if (panel instanceof SettingsPanel)
                closePanel();
            else
                albumChanged();
            syncNow();
        }
        return null;
    }
}
