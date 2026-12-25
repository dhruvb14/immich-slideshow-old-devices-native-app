package org.immichframe.app;

import android.text.InputType;
import android.widget.EditText;
import android.widget.TextView;
import java.util.LinkedHashMap;
import java.util.Map;

/** The broker for Home Assistant, and what the frame is called there. */
final class BrokerPanel extends Panel {
    private static final String[] KEYS = {"host", "port", "user", "password", "name", "prefix"};
    private final SettingsPanel settings;
    private final Mqtt mqtt;
    private final boolean on;           /* switch it on once there is one */
    private final EditText[] fields = new EditText[KEYS.length];
    private boolean tls;
    private String wrong, state;

    BrokerPanel(SettingsPanel s, boolean on) {
        super(s.frame, "Home Assistant", "Save");
        settings = s;
        this.on = on;
        mqtt = s.frame.app().mqtt;
        tls = Boolean.TRUE.equals(mqtt.settings().get("tls"));
    }

    @Override public void show() {
        if (settings.child == this) super.show();
        else settings.open(this);
    }

    /* the same in every picture of a test */
    private Map<String, Object> now() {
        Map<String, Object> c = mqtt.settings();
        if (Store.fixedDates) {
            c.put("host", "192.0.2.20");
            c.put("port", 8883);
            c.put("user", "frame");
            c.put("passwordSet", true);
            c.put("tls", tls = true);
            c.put("accepted", null);
            Map<String, Object> x = new LinkedHashMap<>();
            x.put("subject", "Mosquitto, Example");
            x.put("issuer", "Mosquitto, Example");
            x.put("own", true);
            x.put("names", java.util.Arrays.asList("192.0.2.20", "broker.example"));
            x.put("more", 0);
            x.put("from", "2020-01-01T12:00:00Z");
            x.put("until", "2049-12-31T12:00:00Z");
            x.put("forHost", true);
            x.put("fingerprint", "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef");
            c.put("certificate", x);
        }
        return c;
    }

    void certificate() { open(new CertPanel(frame, now())); }

    /* the certificate comes while this is open */
    @Override void refresh() {
        super.refresh();
        String s = Cert.state(now());
        if (child == null && !(s == null ? state == null : s.equals(state)))
            rebuild();
    }

    @Override void fill() {
        Map<String, Object> c = now();
        state = Cert.state(c);
        if (wrong != null)
            footer("That does not look right. " + wrong);
        put(c, 0, "MQTT broker", "For example 192.0.2.20", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        put(c, 1, "Port", "1883", InputType.TYPE_CLASS_NUMBER);
        toggle("Encrypted (TLS)", null, tls, v -> tls = v != 0, null);
        if (state != null) {
            TextView t = row("Certificate\u2026", state, null, this::certificate);
            if (Cert.refused(c))
                t.setTextColor(RED);
        }
        footer("Without encryption, whoever can listen in your network can read the password. With it, often on port 8883, this device has to trust the broker's certificate, or you accept it here once the broker has shown it.");
        put(c, 2, "User name", "None", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        put(c, 3, "Password", Boolean.TRUE.equals(c.get("passwordSet")) ? "Kept. Type to change it" : "None", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
        put(c, 4, "Name of this frame", "Photo Frame", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_WORDS);
        put(c, 5, "Discovery prefix", "homeassistant", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        footer("Leave it as it is, unless you changed it in Home Assistant.");
    }

    private void put(Map<String, Object> c, int i, String name, String hint, int type) {
        String typed = fields[i] != null ? fields[i].getText().toString() : i == 3 ? "" : String.valueOf(c.get(KEYS[i]));
        section(name);
        fields[i] = field(hint, typed, type);
        if (i == 3)                     /* in the letters of the others */
            fields[i].setTypeface(android.graphics.Typeface.DEFAULT);
    }

    @Override void save() {
        Map<String, Object> d = new LinkedHashMap<>();
        for (int i = 0; i < KEYS.length; i++) {
            String t = fields[i].getText().toString();
            if (i != 3)
                t = t.trim();
            if (i == 1)
                d.put("port", t.isEmpty() ? 1883 : Double.parseDouble(t));
            else if (i != 3 || !t.isEmpty())        /* an empty password: as it is */
                d.put(KEYS[i], t);
        }
        d.put("tls", tls);
        if (on)
            d.put("on", true);
        wrong = mqtt.change(d, false);
        if (wrong != null) {
            rebuild();
            return;
        }
        settings.refresh();
        dismiss();
    }
}
