package org.immichframe.app;

import android.app.ActivityManager;
import android.app.AlarmManager;
import android.app.ApplicationExitInfo;
import android.app.PendingIntent;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.os.Build;
import android.os.Looper;
import android.os.Process;
import android.provider.Settings;
import android.os.SystemClock;
import java.io.PrintWriter;
import java.io.StringWriter;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** Brings the frame back after a crash, a hang, or when it was left.  As the home screen,
    Android does that by itself; it is the only way on Android 10 and newer, which do not
    let an app open itself. */
final class Keeper {
    private static final int HANG = 60000;
    static volatile long beat;          /* uptime of the main thread's last sign of life; 0: not on screen */

    static boolean canOpenItself() { return Build.VERSION.SDK_INT < 29; }

    static Intent frame(Context c) {
        return new Intent(c, FrameActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
    }

    private static SharedPreferences prefs(Context c) { return c.getSharedPreferences("keeper", 0); }

    /* ---- home screen ---- */

    private static final Intent HOME = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME);

    private static ComponentName alias(Context c) { return new ComponentName(c, "org.immichframe.app.Home"); }

    static boolean homeEnabled(Context c) {
        return c.getPackageManager().getComponentEnabledSetting(alias(c)) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED;
    }

    static void enableHome(Context c, boolean on) {
        if (on)
            remember(c);
        c.getPackageManager().setComponentEnabledSetting(alias(c), on ? PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                : PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP);
    }

    /** switched on here, and also picked in Android */
    static boolean isHome(Context c) {
        ResolveInfo r = c.getPackageManager().resolveActivity(HOME, PackageManager.MATCH_DEFAULT_ONLY);
        return homeEnabled(c) && r != null && r.activityInfo.packageName.equals(c.getPackageName());
    }

    /** the other home screens on this device */
    static List<ResolveInfo> launchers(Context c) {
        List<ResolveInfo> l = new ArrayList<>();
        for (ResolveInfo r : c.getPackageManager().queryIntentActivities(HOME, PackageManager.MATCH_DEFAULT_ONLY))
            if (!r.activityInfo.packageName.equals(c.getPackageName()) && !r.activityInfo.name.endsWith(".FallbackHome"))     /* Android's, while it starts */
                l.add(r);
        return l;
    }

    /** Android does not tell later which one was used before this app */
    static void remember(Context c) {
        ResolveInfo now = c.getPackageManager().resolveActivity(HOME, PackageManager.MATCH_DEFAULT_ONLY);
        for (ResolveInfo r : launchers(c))
            if (now != null && r.activityInfo.packageName.equals(now.activityInfo.packageName))
                prefs(c).edit().putString("launcher", r.activityInfo.packageName).apply();
    }

    /** the one used before, or the only one; null: not known */
    static ResolveInfo launcher(Context c) {
        List<ResolveInfo> l = launchers(c);
        String was = prefs(c).getString("launcher", null);
        for (ResolveInfo r : l)
            if (r.activityInfo.packageName.equals(was))
                return r;
        return l.size() == 1 ? l.get(0) : null;
    }

    /** as Android's list of home screens has it */
    static String name(Context c, ResolveInfo r) {
        PackageManager pm = c.getPackageManager();
        return (Build.VERSION.SDK_INT < 29 ? r.loadLabel(pm) : r.activityInfo.applicationInfo.loadLabel(pm)).toString();
    }

    /** null: the one Android has now, or it asks */
    static void openLauncher(Context c, ResolveInfo r) {
        c.startActivity(new Intent(HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK).setPackage(r == null ? null : r.activityInfo.packageName));
    }

    static void giveHomeBack(Context c) {
        ResolveInfo r = launcher(c);
        enableHome(c, false);
        openLauncher(c, r);
    }

    /* ---- coming back ---- */

    private static PendingIntent open(Context c) {
        return PendingIntent.getActivity(c, 1, frame(c), PendingIntent.FLAG_UPDATE_CURRENT | (Build.VERSION.SDK_INT >= 23 ? PendingIntent.FLAG_IMMUTABLE : 0));
    }

    /** when it may: while it stays away not before that ends */
    static void openIn(Context c, long ms) {
        long until = awayUntil(c);
        if (until == Store.FOR_GOOD)
            cancel(c);
        else
            alarm(c, Math.max(ms, until - System.currentTimeMillis()));
    }

    private static void alarm(Context c, long ms) {
        if (canOpenItself() && !isHome(c))
            ((AlarmManager) c.getSystemService(Context.ALARM_SERVICE)).setExact(AlarmManager.ELAPSED_REALTIME_WAKEUP, SystemClock.elapsedRealtime() + ms, open(c));
    }

    static void cancel(Context c) { ((AlarmManager) c.getSystemService(Context.ALARM_SERVICE)).cancel(open(c)); }

    /** 0: it does not stay away, Store.FOR_GOOD: until switched back on */
    static long awayUntil(Context c) { return Store.awayUntil(prefs(c).getLong("awayUntil", 0), System.currentTimeMillis()); }

    /** As the home screen it gives that up meanwhile, or Home and a restart would open it. */
    static void stayAway(Context c, long until) {
        boolean home = isHome(c);
        prefs(c).edit().putLong("awayUntil", until).putBoolean("wasHome", home).apply();
        if (home)
            giveHomeBack(c);
        expect(c);
    }

    static void comeBack(Context c) {
        prefs(c).edit().putLong("awayUntil", 0).apply();
        expect(c);
    }

    /** Called every minute: when Android ends the app without a word, the alarm set last opens it. */
    static void expect(Context c) {
        if (awayUntil(c) == 0 && prefs(c).getBoolean("wasHome", false)) {
            prefs(c).edit().remove("wasHome").apply();
            enableHome(c, true);
        }
        openIn(c, 100000);
    }

    static void left(Context c) { openIn(c, 300000); }

    /* ---- crashes and hangs ---- */

    static void watch(final App c) {
        Thread.setDefaultUncaughtExceptionHandler((t, e) -> {
            StringWriter w = new StringWriter();
            e.printStackTrace(new PrintWriter(w));
            restart(c, "crash", "crashed: " + w, false);
        });
        Thread t = new Thread(() -> {
            for (;;) {
                SystemClock.sleep(5000);
                long b = beat;
                if (b == 0 || SystemClock.uptimeMillis() - b < HANG)
                    continue;
                StringBuilder s = new StringBuilder("hung for 60 seconds, at:");
                for (StackTraceElement x : Looper.getMainLooper().getThread().getStackTrace())
                    s.append("\n\tat ").append(x);
                restart(c, "hang", s.toString(), inFront());
            }
        }, "watchdog");
        t.setDaemon(true);
        t.start();
    }

    /* one that hangs does not notice that it was left */
    private static boolean inFront() {
        ActivityManager.RunningAppProcessInfo i = new ActivityManager.RunningAppProcessInfo();
        ActivityManager.getMyMemoryState(i);
        return i.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND;
    }

    /** inUse: open it again also while it stays away */
    private static synchronized void restart(App c, String kind, String why, boolean inUse) {
        try {
            c.store.log(why);
            remember(c, kind, why.split("\n")[0]);
            /* one that crashes over and over must not lock anybody out of the device */
            SharedPreferences p = prefs(c);
            long now = System.currentTimeMillis();
            int n = Math.abs(now - p.getLong("lastCrash", 0)) < 60000 ? p.getInt("crashes", 0) + 1 : 1;
            p.edit().putLong("lastCrash", now).putInt("crashes", n).commit();
            if (n >= 5 && homeEnabled(c)) {
                c.store.log("5 crashes in a row: no longer the home screen");
                enableHome(c, false);
            }
            /* Android opens again by itself what was in front when it died */
            if (!inUse && awayUntil(c) != 0)
                for (ActivityManager.AppTask t : ((ActivityManager) c.getSystemService(Context.ACTIVITY_SERVICE)).getAppTasks())
                    t.finishAndRemoveTask();
            if (inUse)
                alarm(c, n >= 5 ? 60000 : 2000);
            else
                openIn(c, n >= 5 ? 60000 : 2000);
        } catch (Throwable e) { /* going down anyway */ }
        Process.killProcess(Process.myPid());
        System.exit(10);
    }

    /** as the remote control asks: comes back as after a crash, but is none */
    static synchronized void restart(App c) {
        remember(c, "remote", null);
        openIn(c, 2000);
        Process.killProcess(Process.myPid());
    }

    /* ---- the last end, for the remote control ---- */

    private static void remember(Context c, String why, String detail) {
        prefs(c).edit().putString("endWhy", why).putString("endDetail", detail).putLong("endAt", System.currentTimeMillis()).commit();
    }

    /** Why and when the app ended last time, as far as Android tells; null: there was no
        last time.  Called once, at the start. */
    static Map<String, Object> lastEnd(Context c) {
        SharedPreferences p = prefs(c);
        long now = System.currentTimeMillis(), before = p.getLong("started", 0), at = p.getLong("endAt", 0);
        String why = p.getString("endWhy", null), detail = p.getString("endDetail", null);
        /* a count of the restarts, or on older versions when it was: that moves with the clock */
        long boot = Build.VERSION.SDK_INT >= 24 ? Settings.Global.getInt(c.getContentResolver(), Settings.Global.BOOT_COUNT, 0)
                : (now - SystemClock.elapsedRealtime()) / 1000;
        boolean rebooted = Math.abs(boot - p.getLong("boot", 0)) > (Build.VERSION.SDK_INT >= 24 ? 0 : 120);
        p.edit().putLong("started", now).putLong("boot", boot).remove("endWhy").remove("endDetail").remove("endAt").apply();
        if (before == 0)
            return null;
        Map<String, Object> d = new LinkedHashMap<>();
        d.put("why", why != null ? why : rebooted ? "reboot" : "unknown");
        d.put("at", Store.iso(at / 1000.0));
        d.put("detail", detail);
        if (why == null && Build.VERSION.SDK_INT >= 30)
            Exits.look(c, before, rebooted, d);
        return d;
    }

    /** Android 11 and newer keep a list; a class of its own, as older ones do not know the type */
    private static final class Exits {
        static void look(Context c, long since, boolean rebooted, Map<String, Object> d) {
            for (ApplicationExitInfo e : ((ActivityManager) c.getSystemService(Context.ACTIVITY_SERVICE)).getHistoricalProcessExitReasons(null, 0, 1)) {
                if (e.getTimestamp() < since)
                    return;
                int r = e.getReason();
                d.put("at", Store.iso(e.getTimestamp() / 1000.0));
                d.put("detail", e.getDescription());
                if (!rebooted)
                    d.put("why", r == ApplicationExitInfo.REASON_CRASH || r == ApplicationExitInfo.REASON_CRASH_NATIVE ? "crash"
                            : r == ApplicationExitInfo.REASON_ANR ? "hang" : r == ApplicationExitInfo.REASON_LOW_MEMORY ? "memory"
                            : r == ApplicationExitInfo.REASON_USER_REQUESTED || r == ApplicationExitInfo.REASON_USER_STOPPED ? "user" : "system");
            }
        }
    }
}
