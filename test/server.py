"""A fake immich-slideshow server; test.m steers it through GET /set?key=value."""
import sys, json, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs
S = dict(n="5", manifest="1", down="0", bad="", trunc="")
JPEG = b"\xff\xd8" + b"x" * 5000 + b"\xff\xd9"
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
            return self.out(200, ('{"photos":%s}' % photos).encode(), "application/json")
        if u.path == "/frame/": return self.out(200, ("<html>initSlideshow({\n photos: %s,\n duration: 5 })" % photos).encode())
        if u.path == "/frame/proxy.php":
            if "asset" not in q: return self.out(400, b"Missing asset")
            assert (q["width"], q["height"]) in (("1024", "768"), ("768", "1024"))
            if q["asset"] == S["bad"]: return self.out(500, b"no")
            return self.out(200, JPEG[:3000] if q["asset"] == S["trunc"] else JPEG, "image/jpeg")
        self.out(404, b"File not found.")
srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
print(srv.server_port, flush=True)
threading.Timer(60, lambda: srv.shutdown()).start()
srv.serve_forever()
