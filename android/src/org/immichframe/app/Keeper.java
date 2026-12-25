package org.immichframe.app;

import android.app.AlarmManager;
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
import android.os.SystemClock;
import java.io.PrintWriter;
import java.io.StringWriter;
import java.util.ArrayList;
import java.util.List;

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

    static void openIn(Context c, long ms) {
        if (canOpenItself() && !isHome(c))
            ((AlarmManager) c.getSystemService(Context.ALARM_SERVICE)).setExact(AlarmManager.ELAPSED_REALTIME_WAKEUP, SystemClock.elapsedRealtime() + ms, open(c));
    }

    static void cancel(Context c) { ((AlarmManager) c.getSystemService(Context.ALARM_SERVICE)).cancel(open(c)); }

    static long awayUntil(Context c) {
        long t = prefs(c).getLong("awayUntil", 0), now = System.currentTimeMillis();
        return t > now && t < now + 3600000 ? t : 0;
    }

    static void stayAway(Context c, boolean on) {
        prefs(c).edit().putLong("awayUntil", on ? System.currentTimeMillis() + 1800000 : 0).apply();
    }

    /** Called every minute: when Android ends the app without a word, the alarm set last opens it. */
    static void expect(Context c) { openIn(c, 100000); }

    static void left(Context c) {
        openIn(c, Math.max(300000, awayUntil(c) - System.currentTimeMillis()));
    }

    /* ---- crashes and hangs ---- */

    static void watch(final App c) {
        Thread.setDefaultUncaughtExceptionHandler((t, e) -> {
            StringWriter w = new StringWriter();
            e.printStackTrace(new PrintWriter(w));
            restart(c, "crashed: " + w);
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
                restart(c, s.toString());
            }
        }, "watchdog");
        t.setDaemon(true);
        t.start();
    }

    private static synchronized void restart(App c, String why) {
        try {
            c.store.log(why);
            /* one that crashes over and over must not lock anybody out of the device */
            SharedPreferences p = prefs(c);
            long now = System.currentTimeMillis();
            int n = Math.abs(now - p.getLong("lastCrash", 0)) < 60000 ? p.getInt("crashes", 0) + 1 : 1;
            p.edit().putLong("lastCrash", now).putInt("crashes", n).commit();
            if (n >= 5 && homeEnabled(c)) {
                c.store.log("5 crashes in a row: no longer the home screen");
                enableHome(c, false);
            }
            openIn(c, n >= 5 ? 60000 : 2000);
        } catch (Throwable e) { /* going down anyway */ }
        Process.killProcess(Process.myPid());
        System.exit(10);
    }
}
