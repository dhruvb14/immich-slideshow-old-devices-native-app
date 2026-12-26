package org.immichframe.app;

import android.graphics.Typeface;
import java.util.Collections;
import java.util.List;
import java.util.Map;

/** The broker's certificate, to look at before trusting it.  What is accepted is the one
    shown here, whatever the broker shows meanwhile. */
final class CertPanel extends Panel {
    private final Mqtt mqtt;
    private final Map<String, Object> all;

    CertPanel(FrameActivity f, Map<String, Object> settings) {
        super(f, "Certificate", null);
        mqtt = f.app().mqtt;
        all = settings;
    }

    @Override void fill() {
        @SuppressWarnings("unchecked") Map<String, Object> c = (Map<String, Object>) all.get("certificate");
        final String print = (String) (c == null ? all.get("accepted") : c.get("fingerprint"));
        section(Cert.state(all));
        if (c != null && c.get("subject") != null) {
            StringBuilder names = new StringBuilder();
            for (Object n : (List<?>) c.get("names"))
                names.append(names.length() == 0 ? "" : "\n").append(n);
            int more = ((Number) c.get("more")).intValue();
            row(or(c.get("subject"), "Nobody"), "Issued to", null, null);
            row(or(c.get("issuer"), "Nobody"), "Issued by", null, null);
            row(or(names, "No address given") + (more > 0 ? "\nand " + more + " more" : ""), "Is for", null, null);
            row(Cert.day((String) c.get("from")), "Valid from", null, null);
            row(Cert.day((String) c.get("until")), "Valid until", null, null);
        }
        if (c != null && Cert.flaw(c, System.currentTimeMillis()) != null)
            footer(Cert.flaw(c, System.currentTimeMillis()));
        section("SHA-256 fingerprint");
        android.widget.TextView t = row(Cert.fingerprint(print), null, null, null);
        t.setTypeface(Typeface.MONOSPACE);
        t.setTextSize(14);
        if (Cert.refused(all)) {
            footer("Whoever pretends to be your broker has another fingerprint. Compare it with the one on the broker, and only then trust it below.");
            section(null);
            row("Trust this certificate", null, null, () -> accept(print)).setTextColor(BLUE);
            footer("Only exactly this one is trusted, also when it has expired or is for another address.");
        } else if (c == null || "accepted".equals(c.get("trusted"))) {
            section(null);
            row("Stop trusting it", null, null, () -> accept(null)).setTextColor(RED);
        }
    }

    private static String or(Object text, String none) { return text.toString().isEmpty() ? none : text.toString(); }

    private void accept(String print) {
        mqtt.change(Collections.<String, Object>singletonMap("accepted", print), false);
        dismiss();
    }
}
