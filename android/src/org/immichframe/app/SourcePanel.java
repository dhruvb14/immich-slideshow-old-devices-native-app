package org.immichframe.app;

import android.text.InputType;
import android.widget.EditText;

/** Name and address of one source */
final class SourcePanel extends Panel {
    private final SettingsPanel settings;
    private final Store.Source source;
    private EditText name, url;
    private boolean wrong;

    SourcePanel(SettingsPanel s, Store.Source o) {
        super(s.frame, o == null ? "Add a source" : "Change source", "Save");
        settings = s;
        source = o;
    }

    @Override public void show() {
        if (settings.child == this) super.show();
        else settings.open(this);
    }

    @Override void fill() {
        String n = name != null ? name.getText().toString() : source != null ? source.name : "";
        String u = url != null ? url.getText().toString() : source != null ? source.url : "";
        section("Name");
        name = field("Name", n, InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
        section("Address");
        url = field("https://", u, InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        footer(wrong ? "That address does not look right." : "For example https://photos.example.com/");
        if (source == null)
            return;
        section(null);
        row("Switch off and remove its photos", null, null, () -> { store.purge(source); saved(); }).setTextColor(RED);
        row("Delete", null, null, () -> { store.remove(source); saved(); }).setTextColor(RED);
    }

    @Override void save() {
        String u = Store.cleanURL(url.getText().toString()), n = name.getText().toString().trim();
        if (u == null) {
            wrong = true;
            rebuild();
            return;
        }
        if (source == null) {
            store.add(n, u);
        } else {
            store.move(source, u);
            source.name = n.isEmpty() ? android.net.Uri.parse(u).getHost() : n;
        }
        saved();
    }

    private void saved() {
        store.save();
        frame.syncNow();
        dismiss();
    }
}
