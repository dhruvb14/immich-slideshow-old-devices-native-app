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
        for (final Store.Source s : store.sources)
            row((picked.contains(s.id) ? "\u2713 " : "") + s.name, null, null, () -> {
                if (!picked.remove(s.id))
                    picked.add(s.id);
                rebuild();
            });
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

    @Override void save() {
        List<String> ids = new ArrayList<>();
        StringBuilder names = new StringBuilder();
        for (Store.Source s : store.sources)
            if (picked.contains(s.id)) {
                ids.add(s.id);
                names.append(names.length() > 0 ? " + " : "").append(s.name);
            }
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
