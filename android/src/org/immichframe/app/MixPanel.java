package org.immichframe.app;

import android.text.InputType;
import android.widget.EditText;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.UUID;

/** Name and sources of one mix */
final class MixPanel extends Panel {
    private final SettingsPanel settings;
    private final Store.Mix mix;
    private final Set<String> picked = new LinkedHashSet<>();
    private EditText name;

    MixPanel(SettingsPanel s, Store.Mix m) {
        super(s.frame, m == null ? "New mix" : "Change mix", "Save");
        settings = s;
        mix = m;
        if (m != null)
            picked.addAll(m.sources);
    }

    @Override public void show() {
        if (settings.child == this) super.show();
        else settings.open(this);
    }

    @Override void fill() {
        String typed = name != null ? name.getText().toString() : mix != null ? mix.name : "";
        section("Name");
        name = field("Name, for example Everyone", typed, InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
        section("Albums in this mix");
        for (final Object[] r : store.rows(true)) {
            android.widget.TextView title = row((picked.contains(choice(r)) ? "\u2713 " : "") + name(r), r.length > 1 ? null : store.noteOf(choice(r)), null, () -> {
                if (!picked.remove(choice(r))) {
                    /* a whole source or some of its albums, not both */
                    for (Object[] o : store.rows(true))
                        if (o[0] == r[0] && o.length != r.length)
                            picked.remove(choice(o));
                    picked.add(choice(r));
                }
                rebuild();
            });
            if (r.length > 1)
                indent(title);
        }
        if (picked.isEmpty())
            footer("Tap the albums to combine.");
        if (mix != null) {
            section(null);
            row("Delete this mix", null, null, () -> {
                store.mixes.remove(mix);
                store.save();
                dismiss();
            }).setTextColor(RED);
        }
    }

    private static String choice(Object[] row) {
        Store.Source s = (Store.Source) row[0];
        return row.length > 1 ? s.choice((Store.Album) row[1]) : s.id;
    }
    private static String name(Object[] row) { return row.length > 1 ? ((Store.Album) row[1]).name : ((Store.Source) row[0]).name; }

    @Override void save() {
        List<String> ids = new ArrayList<>();
        StringBuilder names = new StringBuilder();
        for (Object[] r : store.rows(true))
            if (picked.contains(choice(r))) {
                ids.add(choice(r));
                names.append(names.length() > 0 ? " + " : "").append(name(r));
            }
        if (mix != null)                /* albums the server does not offer now: they may come back */
            for (String i : mix.sources)
                if (picked.contains(i) && !ids.contains(i))
                    ids.add(i);
        if (ids.isEmpty())
            return;                     /* the line below the list says what to do */
        Store.Mix m = mix != null ? mix : new Store.Mix();
        String n = name.getText().toString().trim();
        m.name = n.isEmpty() ? names.toString() : n;
        m.sources = ids;
        if (mix == null) {
            m.id = UUID.randomUUID().toString();
            store.mixes.add(m);
        }
        store.save();
        dismiss();
    }
}
