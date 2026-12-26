package org.immichframe.app;

import android.app.Dialog;
import android.graphics.Color;
import android.graphics.Rect;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.content.res.ColorStateList;
import android.os.Bundle;
import android.util.DisplayMetrics;
import android.os.Build;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.TouchDelegate;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.view.accessibility.AccessibilityNodeInfo;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

/** A sheet with a title and sections of rows, looking the same on every Android. */
class Panel extends Dialog {
    interface Text { String of(double v); }
    interface Change { void to(double v); }

    static final int MATCH = ViewGroup.LayoutParams.MATCH_PARENT, WRAP = ViewGroup.LayoutParams.WRAP_CONTENT;
    static final int BLUE = 0xff007aff, GRAY = 0xff8a8a8e, RED = 0xffd70015;
    final FrameActivity frame;
    final Store store;
    Runnable onDismiss;
    Panel child;                /* opened on top of this one */
    private final String title, action;
    private final LinearLayout list;
    final ScrollView scroll;
    private LinearLayout card;
    boolean touched;            /* a finger is on it */

    /** action: the button at the top right; null: Done */
    Panel(FrameActivity f, String title, String action) {
        super(f, R.style.Sheet);
        frame = f;
        store = f.store;
        this.title = title;
        this.action = action;
        list = new LinearLayout(f);
        list.setOrientation(LinearLayout.VERTICAL);
        list.setPadding(0, 0, 0, dp(24));
        scroll = new ScrollView(f);
        scroll.addView(list);
    }

    int dp(float v) { return frame.dp(v); }
    void save() { dismiss(); }

    @Override public boolean dispatchTouchEvent(MotionEvent e) {
        int a = e.getActionMasked();
        touched = a != MotionEvent.ACTION_UP && a != MotionEvent.ACTION_CANCEL;
        return super.dispatchTouchEvent(e);
    }

    void fill() { }

    void refresh() {
        if (child != null)
            child.refresh();
    }

    void rebuild() {
        list.removeAllViews();  /* the scroll view keeps its place */
        fill();
    }

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        final DisplayMetrics real = new DisplayMetrics();
        frame.getWindowManager().getDefaultDisplay().getRealMetrics(real);
        LinearLayout head = new LinearLayout(frame), all = new LinearLayout(frame) {
            /* room for Android's bars above and below, there or not, however long the list is */
            @Override protected void onMeasure(int w, int h) {
                super.onMeasure(w, MeasureSpec.makeMeasureSpec(Math.min(MeasureSpec.getSize(h), real.heightPixels - dp(80)), MeasureSpec.getMode(h)));
            }
        };
        all.setOrientation(LinearLayout.VERTICAL);
        head.setGravity(Gravity.CENTER_VERTICAL);
        head.addView(top(action == null ? "" : "Cancel", this::dismiss), new LinearLayout.LayoutParams(dp(90), dp(56)));
        TextView t = text(title, 18, Color.BLACK);
        t.setTypeface(null, 1);
        t.setGravity(Gravity.CENTER);
        head.addView(t, new LinearLayout.LayoutParams(0, WRAP, 1));
        TextView done = top(action == null ? "Done" : action, this::save);
        done.setTypeface(null, 1);
        head.addView(done, new LinearLayout.LayoutParams(dp(90), dp(56)));
        all.addView(head, MATCH, WRAP);
        all.addView(scroll, new LinearLayout.LayoutParams(MATCH, 0, 1));
        all.setFocusableInTouchMode(true);      /* no keyboard before a field is tapped */
        setContentView(all);
        setCanceledOnTouchOutside(true);
        fill();
    }

    @Override public void show() {
        Window win = getWindow();
        GradientDrawable g = new GradientDrawable();
        DisplayMetrics m = new DisplayMetrics();
        frame.getWindowManager().getDefaultDisplay().getMetrics(m);
        g.setColor(0xfff2f2f7);
        /* drivers draw round corners differently, too much so for pictures in a test */
        g.setCornerRadius(Store.fixedDates ? 0 : dp(10));
        win.setBackgroundDrawable(g);
        win.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
        /* without focus while it opens, or Android's bars come back */
        win.addFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE);
        if (Build.VERSION.SDK_INT >= 30) {      /* the same place whether or not Android's bars are there */
            WindowManager.LayoutParams a = win.getAttributes();
            a.setFitInsetsTypes(WindowInsets.Type.ime());
            win.setAttributes(a);
        }
        super.show();
        win.setLayout(Math.min(dp(560), m.widthPixels - dp(16)), WRAP);
        FrameActivity.hideSystemBars(win);
        win.clearFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE);
        setOnDismissListener(d -> { if (onDismiss != null) onDismiss.run(); });
    }

    void closeAll() {
        if (child != null)
            child.closeAll();
        dismiss();
    }

    void open(Panel p) {
        child = p;
        p.onDismiss = () -> { child = null; rebuild(); };
        p.show();
    }

    TextView text(CharSequence s, int sp, int color) {
        TextView t = new TextView(frame);
        t.setText(s);
        t.setTextSize(sp);
        t.setTextColor(color);
        return t;
    }

    private void tappable(View v, final Runnable r) {
        v.setBackground(new RippleDrawable(ColorStateList.valueOf(0x22000000), null, new android.graphics.drawable.ColorDrawable(Color.WHITE)));
        v.setClickable(true);
        v.setFocusable(true);
        v.setOnClickListener(x -> r.run());
    }

    private TextView top(String s, Runnable r) {
        TextView t = text(s, 17, BLUE);
        t.setGravity(Gravity.CENTER);
        if (!s.isEmpty())
            tappable(t, r);
        return t;
    }

    void section(String name) {
        TextView t = text(name == null ? "" : name.toUpperCase(java.util.Locale.US), 13, GRAY);
        t.setPadding(dp(20), dp(name == null ? 4 : 24), dp(20), dp(6));
        list.addView(t, MATCH, WRAP);
        card = new LinearLayout(frame);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackgroundColor(Color.WHITE);
        list.addView(card, MATCH, WRAP);
    }

    void footer(String s) {
        TextView t = text(s, 13, GRAY);
        t.setPadding(dp(20), dp(8), dp(20), 0);
        list.addView(t, MATCH, WRAP);
    }

    private void put(View v) {
        if (card.getChildCount() > 0) {
            View line = new View(frame);
            line.setBackgroundColor(0xffdcdce0);
            LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(MATCH, Math.max(1, dp(0.5f)));
            p.leftMargin = dp(20);
            card.addView(line, p);
        }
        card.addView(v, MATCH, WRAP);
    }

    /** The title's view, for another colour */
    TextView row(String name, String detail, View right, Runnable tap) {
        LinearLayout r = new LinearLayout(frame), words = new LinearLayout(frame);
        TextView t = text(name, 17, Color.BLACK);
        r.setGravity(Gravity.CENTER_VERTICAL);
        r.setMinimumHeight(dp(48));
        r.setPadding(dp(20), dp(7), dp(16), dp(7));
        words.setOrientation(LinearLayout.VERTICAL);
        words.addView(t, MATCH, WRAP);
        if (detail != null)
            words.addView(text(detail, 13, GRAY), MATCH, WRAP);
        r.addView(words, new LinearLayout.LayoutParams(0, WRAP, 1));
        if (right != null)
            r.addView(right, WRAP, WRAP);
        if (tap != null)
            tappable(r, tap);
        put(r);
        return t;
    }

    /** An album below its source, by the view of its title */
    void indent(TextView title) { ((View) title.getParent()).setPadding(dp(20), 0, 0, 0); }

    /** Tapped anywhere it switches. If the row has something to open, only the end with the switch does. */
    TextView toggle(String name, String detail, boolean on, final Change c, final Runnable tap) {
        final android.widget.Switch s = new android.widget.Switch(getContext());
        s.setChecked(on);
        s.setContentDescription(name);
        s.setPadding(dp(16), dp(6), 0, dp(6));
        s.setOnCheckedChangeListener((v, is) -> c.to(is ? 1 : 0));
        TextView title = row(name, detail, s, tap != null ? tap : s::toggle);
        View r = (View) s.getParent();
        r.addOnLayoutChangeListener((v, left, top, right, bottom, a, b, d, e) ->
                v.setTouchDelegate(new TouchDelegate(new Rect(Math.min(s.getLeft(), right - left - dp(72)), 0, right - left, bottom - top), s)));
        if (tap == null) {                      /* one switch to a screen reader and a keyboard, not two */
            s.setFocusable(false);
            s.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            r.setContentDescription(detail == null ? name : name + ", " + detail);
            r.setAccessibilityDelegate(new View.AccessibilityDelegate() {
                @Override public void onInitializeAccessibilityNodeInfo(View v, AccessibilityNodeInfo i) {
                    super.onInitializeAccessibilityNodeInfo(v, i);
                    i.setClassName(android.widget.Switch.class.getName());
                    i.setCheckable(true);
                    i.setChecked(s.isChecked());
                }
            });
        }
        return title;
    }

    /** minus and plus; holding one goes on, faster with time */
    void stepper(String name, final double value, final double lo, final double hi, final double by, final boolean wraps, final Text text, final Change c) {
        LinearLayout r = new LinearLayout(frame);
        final TextView shown = text(text.of(value), 16, GRAY);
        final double[] v = {value};
        r.setGravity(Gravity.CENTER_VERTICAL);
        shown.setPadding(dp(8), 0, dp(10), 0);
        r.addView(shown);
        for (final int way : new int[] {-1, 1}) {
            final TextView b = text(way < 0 ? "\u2212" : "+", 22, Color.BLACK);
            final Runnable step = () -> {
                double n = v[0] + way * by;
                v[0] = wraps ? n < lo ? hi : n > hi ? lo : n : Math.max(lo, Math.min(hi, n));
                shown.setText(text.of(v[0]));
                c.to(v[0]);
            };
            GradientDrawable g = new GradientDrawable();
            g.setColor(0xffeeeeef);
            g.setCornerRadius(dp(8));
            b.setBackground(new RippleDrawable(ColorStateList.valueOf(0x33000000), g, null));
            b.setGravity(Gravity.CENTER);
            b.setContentDescription(name + (way < 0 ? ": less" : ": more"));
            b.setFocusable(true);
            b.setOnClickListener(x -> step.run());
            b.setOnLongClickListener(x -> {
                x.post(new Runnable() {
                    int n;
                    @Override public void run() {
                        if (!x.isPressed() || !x.isAttachedToWindow())
                            return;
                        for (int i = 0; i < (n > 60 ? 20 : n > 20 ? 5 : 1); i++)
                            step.run();
                        n++;
                        x.postDelayed(this, 100);
                    }
                });
                return true;
            });
            LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(dp(46), dp(36));
            p.leftMargin = dp(way < 0 ? 0 : 2);
            r.addView(b, p);
        }
        row(name, null, r, null);
    }

    EditText field(String hint, String value, int type) {
        EditText e = new EditText(getContext());
        e.setHint(hint);
        e.setText(value);
        e.setTextSize(17);
        e.setSingleLine();
        e.setInputType(type);
        e.setBackground(null);
        e.setPadding(dp(20), dp(12), dp(16), dp(12));
        put(e);
        return e;
    }
}
