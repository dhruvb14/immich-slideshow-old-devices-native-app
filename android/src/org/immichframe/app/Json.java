package org.immichframe.app;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** Just enough JSON, so that Store runs the same on a tablet and in a test on a computer. */
final class Json {
    private final String s;
    private int i;

    private Json(String s) { this.s = s; }

    /** Map, List, String, Double, Boolean or null; also null when it is no JSON. */
    static Object parse(String text) {
        if (text == null)
            return null;
        try {
            Json j = new Json(text);
            Object v = j.value(0);
            j.space();
            return j.i == text.length() ? v : null;
        } catch (RuntimeException e) {
            return null;
        }
    }

    private void space() {
        while (i < s.length() && " \t\r\n\ufeff".indexOf(s.charAt(i)) >= 0)
            i++;
    }

    private void need(char c) {
        space();
        if (s.charAt(i++) != c)
            throw new IllegalArgumentException();
    }

    private boolean more(char end) {
        space();
        char c = s.charAt(i++);
        if (c != ',' && c != end)
            throw new IllegalArgumentException();
        return c == ',';
    }

    private Object value(int depth) {
        if (depth > 50)
            throw new IllegalArgumentException();
        space();
        char c = s.charAt(i);
        if (c == '{') {
            Map<String, Object> m = new LinkedHashMap<>();
            i++;
            space();
            if (s.charAt(i) == '}') { i++; return m; }
            do {
                space();
                String k = string();
                need(':');
                m.put(k, value(depth + 1));
            } while (more('}'));
            return m;
        }
        if (c == '[') {
            List<Object> l = new ArrayList<>();
            i++;
            space();
            if (s.charAt(i) == ']') { i++; return l; }
            do l.add(value(depth + 1)); while (more(']'));
            return l;
        }
        if (c == '"')
            return string();
        int from = i;
        while (i < s.length() && ",]} \t\r\n".indexOf(s.charAt(i)) < 0)
            i++;
        String w = s.substring(from, i);
        if (w.equals("true")) return true;
        if (w.equals("false")) return false;
        if (w.equals("null")) return null;
        if (!w.matches("-?[0-9]+(\\.[0-9]+)?([eE][-+]?[0-9]+)?"))
            throw new IllegalArgumentException();
        return Double.valueOf(w);
    }

    private String string() {
        StringBuilder b = new StringBuilder();
        if (s.charAt(i++) != '"')
            throw new IllegalArgumentException();
        for (;;) {
            char c = s.charAt(i++);
            if (c == '"')
                return b.toString();
            if (c != '\\') { b.append(c); continue; }
            c = s.charAt(i++);
            switch (c) {
            case 'n': b.append('\n'); break;
            case 't': b.append('\t'); break;
            case 'r': b.append('\r'); break;
            case 'b': b.append('\b'); break;
            case 'f': b.append('\f'); break;
            case 'u': b.append((char) Integer.parseInt(s.substring(i, i + 4), 16)); i += 4; break;
            case '"': case '\\': case '/': b.append(c); break;
            default: throw new IllegalArgumentException();
            }
        }
    }

    static String write(Object v) {
        StringBuilder b = new StringBuilder();
        write(v, b);
        return b.append('\n').toString();
    }

    private static void write(Object v, StringBuilder b) {
        if (v instanceof Map) {
            String sep = "{";
            for (Map.Entry<?, ?> e : ((Map<?, ?>) v).entrySet()) {
                b.append(sep);
                write(e.getKey().toString(), b);
                b.append(": ");
                write(e.getValue(), b);
                sep = ",\n";
            }
            b.append(sep.equals("{") ? "{}" : "}");
        } else if (v instanceof Iterable) {
            String sep = "[";
            for (Object o : (Iterable<?>) v) {
                b.append(sep);
                write(o, b);
                sep = ", ";
            }
            b.append(sep.equals("[") ? "[]" : "]");
        } else if (v instanceof Number) {
            double d = ((Number) v).doubleValue();
            if (d == Math.rint(d) && Math.abs(d) < 1e15) b.append((long) d);
            else b.append(d);
        } else if (v == null || v instanceof Boolean) {
            b.append(v);
        } else {
            b.append('"');
            for (char c : v.toString().toCharArray()) {
                if (c == '"' || c == '\\') b.append('\\').append(c);
                else if (c < 32) b.append(String.format("\\u%04x", (int) c));
                else b.append(c);
            }
            b.append('"');
        }
    }
}
