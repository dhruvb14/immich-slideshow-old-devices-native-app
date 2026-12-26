package org.immichframe.app;

import android.text.InputType;
import android.widget.EditText;

/** Who may log in on the web page */
final class UserPanel extends Panel {
    private final SettingsPanel settings;
    private EditText name;
    private boolean wrong;

    UserPanel(SettingsPanel s) {
        super(s.frame, "User name", "Save");
        settings = s;
    }

    @Override public void show() {
        if (settings.child == this) super.show();
        else settings.open(this);
    }

    @Override void fill() {
        String n = name != null ? name.getText().toString() : frame.app().remote.user();
        section("For the web page");
        name = field("photoframe", n, InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD);
        footer(wrong ? "It has to be 1 to 32 letters, digits, dots, - and _." : "The password is the token.");
    }

    @Override void save() {
        String n = name.getText().toString().trim();
        wrong = !frame.app().remote.rename(n.isEmpty() ? "photoframe" : n);
        if (wrong)
            rebuild();
        else
            dismiss();
    }
}
