"""A fake immich-slideshow server; test.m steers it through GET /set?key=value."""
import sys, json, threading, zlib, struct
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs
S = dict(n="5", manifest="1", down="0", bad="", trunc="", albums="", fail="")
def listing(spec, fail):
    """As manifest.php lists albums: spec is ID.NAME.FROM.TO, joined by _, and fail an id that could not be loaded."""
    albums, of = [], {}
    for a, name, lo, hi in (x.split(".") for x in spec.split("_")):
        albums.append(dict(id=a, name=name, **({"error": True} if a == fail else {})))
        for i in range(int(lo), int(hi)) if a != fail else (): of.setdefault("photo-%03d" % i, []).append(a)
    return json.dumps(dict(photos=[dict(id=i, orientation="landscape", albums=of[i]) for i in sorted(of)], albums=albums)).encode()
JPEG = b"\xff\xd8" + b"x" * 5000 + b"\xff\xd9"
def picture(asset, w, h):
    """A photo for test/screens.sh: a gradient in a colour of its own, on black like the real server's."""
    n = int(asset[-3:]); c = [(200, 90, 40), (40, 140, 90), (60, 90, 190), (170, 60, 130)][n % 4]
    pw, ph = (w, w * 9 // 16) if n % 2 else (h * 3 // 4, h)
    if pw > w: pw, ph = w, w * 4 // 3
    x0, y0 = (w - pw) // 2, (h - ph) // 2
    rows, full = [], bytes(v * (pw + x) // (2 * pw) for x in range(pw) for v in c)
    for y in range(h):
        if not y0 <= y < y0 + ph: rows.append(bytes(1 + 3 * w)); continue
        line = full.translate(bytes(v * (ph + y - y0) // (2 * ph) for v in range(256)))      # pixel by pixel took so long that the app gave up
        rows.append(b"\0" + bytes(3 * x0) + line + bytes(3 * (w - pw - x0)))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(b"".join(rows), 1)) + chunk(b"IEND", b"")
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def out(self, code, body, t="text/html"):
        self.send_response(code); self.send_header("Content-Type", t)
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        u = urlparse(self.path); q = {k: v[0] for k, v in parse_qs(u.query, keep_blank_values=True).items()}
        if u.path == "/set": S.update(q); return self.out(200, b"ok")
        if S["down"] == "1": return self.out(503, b"down")
        photos = json.dumps([dict(id="photo-%03d" % i, orientation="landscape") for i in range(int(q.get("n", S["n"])))])
        if u.path == "/frame/manifest.php" and S["manifest"] == "1":
            if q.get("album_id") != "a1": return self.out(400, b"{}")
            spec = q.get("albums", S["albums"])
            if spec: return self.out(200, listing(spec, S["fail"]), "application/json")
            return self.out(200, ('{"photos":%s}' % photos).encode(), "application/json")
        if u.path == "/frame/": return self.out(200, ("<html>initSlideshow({\n photos: %s,\n duration: 5 })" % photos).encode())
        if u.path == "/frame/proxy.php":
            if "asset" not in q: return self.out(400, b"Missing asset")
            if S.get("pictures"): return self.out(200, picture(q["asset"], int(q["width"]), int(q["height"])), "image/png")
            assert (q["width"], q["height"]) in (("1024", "768"), ("768", "1024"))
            if q["asset"] == S["bad"]: return self.out(500, b"no")
            return self.out(200, JPEG[:3000] if q["asset"] == S["trunc"] else JPEG, "image/jpeg")
        self.out(404, b"File not found.")
srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
print(srv.server_port, flush=True)
threading.Timer(int(sys.argv[1]) if len(sys.argv) > 1 else 60, lambda: srv.shutdown()).start()
srv.serve_forever()
