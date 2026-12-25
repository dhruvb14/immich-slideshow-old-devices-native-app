"""The same requests to the remote control of both apps (docs/remote-control.md).
   remote.py PHOTO-SERVER-PORT FOLDER COMMAND...    COMMAND is test/remote.m or android/test/RemoteTest.java"""
import base64, hashlib, json, os, re, socket, ssl, stat, subprocess, sys, threading, time, warnings
warnings.simplefilter("ignore")         # that TLS 1.1 is old: the reason to try it
photos, folder, command = sys.argv[1], sys.argv[2], sys.argv[3:]
bad = 0
def ok(c, what):
    global bad
    print(("ok   " if c else "FAIL ") + what, flush=True)
    bad += not c

class App:
    def __init__(self, folder, port=None):
        if not port:
            with socket.socket() as s: s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]
        os.makedirs(folder, exist_ok=True)
        self.folder, self.port = folder, port
        self.p = subprocess.Popen(command + [str(port), folder], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    def do(self, line):
        self.p.stdin.write(line + "\n"); self.p.stdin.flush()
        return self.p.stdout.readline().strip()
    def on(self):
        self.do("on"); self.ready()
    def ready(self):
        for _ in range(100):
            self.pin = self.do("pin")
            if self.pin != "none": break
            time.sleep(0.1)
        self.token = self.do("token")
    def end(self): self.p.stdin.close(); self.p.wait(10)
    def file(self, name):
        try: return open(os.path.join(self.folder, name), encoding="utf-8").read()
        except FileNotFoundError: return ""

def bare(a, seconds=15): return socket.create_connection(("127.0.0.1", a.port), seconds)
def tls(a, seconds=15, max=None):
    c = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT); c.check_hostname = False; c.verify_mode = ssl.CERT_NONE
    if max: c.minimum_version = ssl.TLSVersion.MINIMUM_SUPPORTED; c.maximum_version = max; c.set_ciphers("ALL:@SECLEVEL=0")
    s = bare(a, seconds)
    try: return c.wrap_socket(s)
    except BaseException: s.close(); raise
def rest(s):
    b = b""
    try:
        while True:
            d = s.recv(65536)
            if not d: break
            b += d
    except (OSError, ssl.SSLError): pass
    s.close()
    return b
def raw(a, data, **k):
    """what comes back for these bytes: the code, headers and body; 0 when nothing does"""
    s = tls(a, **k)
    try: s.sendall(data)
    except OSError: pass
    b = rest(s)
    if not b.startswith(b"HTTP/1.1 "): return 0, "", b
    h, _, body = b.partition(b"\r\n\r\n")
    if h.startswith(b"HTTP/1.1 100"): h, _, body = body.partition(b"\r\n\r\n")
    return int(h[9:12]), h.decode(), body
def ask(a, method, path, body=None, token=None, more=""):
    data = b"" if body is None else body if isinstance(body, bytes) else json.dumps(body).encode()
    auth = "Authorization: Bearer %s\r\n" % (token or a.token) if token != "" else ""
    code, head, out = raw(a, ("%s %s HTTP/1.1\r\nHost: frame\r\n%s%s%s\r\n" % (method, path, auth, more, "Content-Length: %d\r\n" % len(data) if data else "")).encode() + data)
    try: return code, json.loads(out)
    except ValueError: return code, out.decode("utf-8", "replace")
def timed(f, *p, **k): t = time.time(); r = f(*p, **k); return r, time.time() - t
def closed(a):
    try: bare(a).close(); return False
    except ConnectionRefusedError: return True

a = App(folder + "/a")
a.do("token")
ok(closed(a) and not a.file("remote.json"), "off by default: nothing listens, and there is no key or token")
a.on()
code, d = ask(a, "GET", "/api/state")
ok(code == 200, "switched on: answers")
ok(re.fullmatch("([a-hjkmnp-z2-9]{4}-){6}[a-hjkmnp-z2-9]{4}", a.token), "the token has 28 letters and digits that are easy to tell apart")
if not command[0].endswith("java"): ok(stat.S_IMODE(os.stat(a.folder + "/remote.json").st_mode) == 0o600, "its file is for this app only")
s = tls(a); cert = s.getpeercert(True); version = s.version(); s.close()
def spki(cert):
    p = subprocess.run(["openssl", "x509", "-inform", "der", "-pubkey", "-noout"], input=cert, capture_output=True).stdout.decode()
    return "sha256//" + base64.b64encode(hashlib.sha256(base64.b64decode("".join(p.split("\n")[1:-2]))).digest()).decode()
ok(version in ("TLSv1.2", "TLSv1.3") and spki(cert) == a.pin, "%s, and the key Settings shows" % version)
p = subprocess.run(["openssl", "x509", "-inform", "der", "-noout", "-text"], input=cert, capture_output=True).stdout.decode()
ok("2049" in p and "2000" in p and "DNS:photo-frame" in p, "a certificate from 2000 to 2049")
pem = a.folder + "/cert.pem"; open(pem, "w").write(ssl.DER_cert_to_PEM_cert(cert))
ok(b"OK" in subprocess.run(["openssl", "verify", "-CAfile", pem, pem], capture_output=True).stdout, "signed by itself")
def curl(pin, *more): return subprocess.run(["curl", "-sk", "-m", "10", "--pinnedpubkey", pin, "-H", "Authorization: Bearer " + a.token, "https://127.0.0.1:%d/api/state" % a.port, *more], capture_output=True)
ok(b'"version"' in curl(a.pin).stdout and curl("sha256//" + "A" * 43 + "=").returncode == 90, "curl accepts this key and no other")
try: tls(a, max=ssl.TLSVersion.TLSv1_1).close(); r = "connected"
except (OSError, ValueError) as e: r = str(e)
ok(r != "connected", "TLS 1.1 is refused")

# who may
ok(ask(a, "GET", "/api/state", token="")[0] == 401 and ask(a, "GET", "/nothing", token="")[0] == 401, "without a token: refused, whatever the path")
(r, t) = timed(ask, a, "GET", "/api/state", token="wrong")
ok(r[0] == 401 and t > 1.9, "a wrong token: refused, after a while")
ok(ask(a, "GET", "/api/state", token=a.token[:-1])[0] == 401 and ask(a, "GET", "/api/state", token=a.token + "x")[0] == 401, "a part of it, or more than it: refused")
ok(ask(a, "GET", "/api/state?token=" + a.token, token="")[0] == 401 and ask(a, "GET", "/api/state?token=" + a.token)[0] == 400, "never in the address")
ok(ask(a, "GET", "/api/state", more="Origin: http://frame\r\n")[0] == 403 and ask(a, "GET", "/api/state", more="Origin: null\r\n")[0] == 403, "nothing for a web page")
code, head, _ = raw(a, ("OPTIONS /api/state HTTP/1.1\r\nAuthorization: Bearer %s\r\n\r\n" % a.token).encode())
ok(code == 405 and "access-control" not in head.lower(), "and no leave to ask")
go = [threading.Thread(target=ask, args=(a, "GET", "/api/state"), kwargs=dict(token="wrong")) for _ in range(3)]
[x.start() for x in go]; time.sleep(0.5)
r, t = timed(ask, a, "GET", "/api/state")
ok(r[0] == 200 and t < 1, "the right token does not wait for the wrong ones")
[x.join() for x in go]

# the state and the slideshow
code, d = ask(a, "GET", "/api/state")
ok(sorted(d) == sorted("version system started uptime ended onScreen paused night photo showing albums checking storage sources".split()), "state: " + " ".join(sorted(d)))
ok(d["started"] == "2001-09-09T01:46:40Z" and d["paused"] is False and d["sources"] == [] and d["storage"] == {"used": None, "limit": None, "streaming": False}
   and d["showing"] == {"id": "all", "name": "All albums", "default": True}, "of a new frame")
ok(ask(a, "POST", "/api/previous") == (409, {"error": "there is no photo before this one"}), "nothing before the first: says so")
ok(ask(a, "POST", "/api/next") == (200, {"ok": True}) and ask(a, "GET", "/api/state")[1]["photo"]["id"] == "photo-002", "next")
ok(ask(a, "POST", "/api/previous")[0] == 200 and ask(a, "GET", "/api/state")[1]["photo"]["id"] == "photo-001", "previous")
ok(ask(a, "POST", "/api/pause")[0] == 200 and ask(a, "GET", "/api/state")[1]["paused"] is True, "pause")
ok(ask(a, "POST", "/api/resume")[0] == 200 and ask(a, "GET", "/api/state")[1]["paused"] is False, "resume")

# settings
url = "http://127.0.0.1:%s/frame/?album_id=a1" % photos
code, d = ask(a, "GET", "/api/settings")
ok(code == 200 and sorted(d) == sorted("sources mixes show seconds fade syncMinutes shuffle night nightStart nightEnd limitMB offlineBanner offlineMinutes".split())
   and d["seconds"] == 10 and d["shuffle"] is True and d["night"] is False, "settings: " + " ".join(sorted(d)))
code, d = ask(a, "POST", "/api/settings", {"sources": [{"id": "A", "name": "Dogs", "url": url + "&n=6"}, {"name": "K\u00e4tzchen \"2\"", "url": url + "&n=4", "enabled": False}],
    "mixes": [{"name": "Everyone", "sources": ["Dogs", "K\u00e4tzchen \"2\""]}], "show": "Everyone", "seconds": 20, "fade": 0.5, "night": True})
ok(code == 200 and [s["name"] for s in d["sources"]] == ["Dogs", "K\u00e4tzchen \"2\""] and d["mixes"][0]["sources"] == ["A", d["sources"][1]["id"]] and d["show"] == d["mixes"][0]["id"]
   and d["seconds"] == 20 and d["fade"] == 0.5 and d["night"] is True and d["syncMinutes"] == 15, "sources, a mix and more in one go; the rest stays")
ok(json.loads(a.file("config.json")) == d == ask(a, "GET", "/api/settings")[1], "and saved")
before, file = d, a.file("config.json")
two = d["sources"]
wrong = [({"seconds": 2}, "seconds: has to be a number from 3 to 3600"), ({"seconds": "10"}, "seconds: has to be a number from 3 to 3600"), ({"seconds": None}, "seconds: has to be a number from 3 to 3600"),
    ({"fade": True}, "fade: has to be a number from 0 to 5"), ({"syncMinutes": 7.5}, "syncMinutes: has to be a whole number"), ({"limitMB": 1e300}, "limitMB: has to be a number from 0 to 10000000"),
    ({"shuffle": "no"}, "shuffle: has to be true or false"), ({"night": 2}, "night: has to be true or false"), ({"nightStart": 1440}, "nightStart: has to be a number from 0 to 1439"),
    ({"seconds": 30, "secnods": 5}, "there is no setting secnods"), ({"remote": True}, "there is no setting remote"), ({"token": "x"}, "there is no setting token"), ({"on": True}, "there is no setting on"),
    ({"a\nb": 1}, "there is no setting with that name"), ({"seconds": 30, "fade": 9}, "fade: has to be a number from 0 to 5"),
    ({"sources": {}}, "sources: has to be a list"), ({"sources": [7]}, "sources: each has to be {id, name, url, enabled}"), ({"sources": [{"url": url, "ulr": 1}]}, "sources: each has to be {id, name, url, enabled}"),
    ({"sources": [{"name": "X"}]}, "sources: each needs a url that begins with https:// or http://"), ({"sources": [{"url": "ftp://x/"}]}, "sources: each needs a url that begins with https:// or http://"),
    ({"sources": [{"url": url, "name": ""}]}, "sources: a name has to be a text of 1 to 200 characters"), ({"sources": [{"url": url, "name": "a\nb"}]}, "sources: a name has to be a text of 1 to 200 characters"),
    ({"sources": [{"url": url, "id": "../x"}]}, "sources: an id has to be letters, digits, - and _"), ({"sources": [{"url": url, "id": "all"}]}, "sources: an id has to be letters, digits, - and _"),
    ({"sources": [{"url": url, "id": "x"}, {"url": url, "id": "x"}]}, "sources: two have the same id"), ({"sources": [{"url": url, "enabled": "yes"}]}, "sources: enabled has to be true or false"),
    ({"mixes": [{"name": "M", "sources": ["nobody"]}]}, "mixes: one names a source that is not there"), ({"mixes": [{"name": "M", "sources": []}]}, "mixes: each needs at least one source"),
    ({"mixes": "all"}, "mixes: has to be a list"), ({"show": "nobody"}, "show: there is no such album or mix"), ({"show": 1}, "show: has to be the id or name of an album or mix, or all"),
    ({"sources": [], "seconds": 1}, "seconds: has to be a number from 3 to 3600")]
for some, why in wrong:
    r = ask(a, "POST", "/api/settings", some)
    if r != (400, {"error": why}): ok(False, "%s: %s" % (some, r))
ok(ask(a, "GET", "/api/settings")[1] == before and a.file("config.json") == file, "%d wrong ones: each refused with the reason, and nothing changed" % len(wrong))
for body in (b"", b"[1]", b"{\"seconds\": 30", b"{\"seconds\": 30} x", b"\xff\xfe{\0}\0", b"{\"a\": \"\xff\"}", b"[" * 60000, b"{\"a\":" * 10000, "{\"seconds\": 30}".encode("utf-16")):
    r = ask(a, "POST", "/api/settings", body)
    if r != (400, {"error": "needs a JSON object: {...}"}): ok(False, "%r: %s" % (body[:20], r))
ok(ask(a, "GET", "/api/settings")[1] == before, "what is no JSON object: refused")
ok(ask(a, "POST", "/api/settings", {"sources": [{"url": url, "name": "x"}]}, more="Expect: 100-continue\r\n")[0] == 200, "a client that asks before it sends")
r = ask(a, "GET", "/api/settings")[1]
ok(r["mixes"] == [] and r["show"] == "all" and len(r["sources"]) == 1, "a source that goes leaves the mix and the default")
code, d = ask(a, "POST", "/api/settings", {"sources": two, "mixes": before["mixes"], "show": before["show"], "limitMB": 5000})
ok(code == 200 and d["sources"] == two and d["mixes"] == before["mixes"], "all back, with their ids")
moved = [dict(two[0], url=url + "&n=5"), dict(two[1], enabled=True)]
code, d = ask(a, "POST", "/api/settings", {"sources": moved})
ok(code == 200 and d["sources"][0]["id"] != "A" and d["sources"][1]["id"] == two[1]["id"] and d["sources"][0]["id"] in d["mixes"][0]["sources"] and d["show"] == before["show"],
   "another address: other photos, so a new id, still in the mix")

# albums, and checking
dogs = d["sources"][0]["id"]
ok(ask(a, "POST", "/api/show", {"album": "Dogs"})[0] == 200 and ask(a, "GET", "/api/state")[1]["showing"] == {"id": dogs, "name": "Dogs", "default": False}, "show an album, by name")
ok(ask(a, "GET", "/api/settings")[1]["show"] == before["show"], "for now only")
ok(ask(a, "POST", "/api/show", {"album": "nobody"})[0] == 400 and ask(a, "POST", "/api/show", {})[0] == 400 and ask(a, "POST", "/api/show", b"")[0] == 400 and ask(a, "GET", "/api/state")[1]["showing"]["name"] == "Dogs", "one that is not there: refused")
ok(ask(a, "POST", "/api/show", {"album": None})[0] == 200 and ask(a, "GET", "/api/state")[1]["showing"]["default"], "back to the default")
ok(ask(a, "POST", "/api/check")[0] == 200, "check now")
for _ in range(100):
    d = ask(a, "GET", "/api/state")[1]
    if not d["checking"]: break
    time.sleep(0.2)
ok([(s["name"], s["photos"], s["listed"], s["error"], s["offline"]) for s in d["sources"]] == [("Dogs", 5, 5, None, False), ("K\u00e4tzchen \"2\"", 4, 4, None, False)]
   and d["sources"][0]["checked"].startswith("20") and d["storage"]["used"] > 0, "photos arrive, and the state says so")
ok([x["name"] for x in d["albums"]] == ["All albums", "Dogs", "K\u00e4tzchen \"2\"", "Everyone"], "the albums to choose from")
text = json.dumps(d)
ok("http" not in text and "127.0.0.1" not in text and a.token not in text, "no address of a source in the state")

# the log
code, d = ask(a, "GET", "/api/log")
ok(code == 200 and "5 listed, 10 added" in d and "remote control: settings changed" in d, "app.log" + ("" if code == 200 else " %d" % code))
keys = json.loads(a.file("remote.json"))
everything = a.file("app.log") + json.dumps(ask(a, "GET", "/api/settings")[1]) + text
ok(all(k not in everything for k in (a.token, keys["key"], keys["cert"])) and "album_id" not in a.file("app.log") and "http://" not in a.file("app.log"), "neither the token, the key nor an address in it")

# what is no proper request
ok(ask(a, "GET", "/api/nothing")[0] == 404 and ask(a, "GET", "/")[0] == 404 and ask(a, "GET", "/api/state/")[0] == 404, "no such path")
ok(ask(a, "GET", "/api/next")[0] == 405 and ask(a, "POST", "/api/state")[0] == 405 and ask(a, "PUT", "/api/settings", {})[0] == 405 and ask(a, "GET", "/api/state")[1]["photo"]["id"] == "photo-001", "only GET to read and POST to change")
auth = ("Authorization: Bearer %s\r\n" % a.token).encode()
r = [timed(ask, a, "POST", "/api/settings", b"{}" + b" " * n) for n in (3000, 5000, 16000, 17000, 40000, 65534)]
ok(all(x[0][0] == 200 and x[1] < 2 for x in r), "bodies of every size are read at once")
ok(raw(a, b"GET /api/state HTTP/1.1\r\n" + auth + b"X: " + b"x" * 9000 + b"\r\n\r\n")[0] == 431, "headers too long")
ok(raw(a, b"POST /api/settings HTTP/1.1\r\n" + auth + b"Content-Length: 65537\r\n\r\n")[0] == 413 and raw(a, b"POST /api/settings HTTP/1.1\r\n" + auth + b"Content-Length: 999999999999999999\r\n\r\n")[0] == 413, "body too long")
for r in (b"\r\n\r\n", b"GET\r\n\r\n", b"GET /api/state\r\n\r\n", b"GET  /api/state HTTP/1.1\r\n\r\n", b"get /api/state HTTP/1.1\r\n\r\n", b"GET http://x/api/state HTTP/1.1\r\n\r\n", b"GET /api/state HTTP/2\r\n\r\n",
          b"GET /api/state HTTP/1.1\r\nNo colon\r\n\r\n", b"GET /api/state HTTP/1.1\r\n folded: x\r\n\r\n", b"GET /api/state HTTP/1.1\r\n: x\r\n\r\n", b"GET /api/state HTTP/1.1\r\n" + auth + auth + b"\r\n", b"GET /\0 HTTP/1.1\r\n\r\n",
          b"POST /api/settings HTTP/1.1\r\n" + auth + b"Content-Length: -1\r\n\r\n", b"POST /api/settings HTTP/1.1\r\n" + auth + b"Content-Length: 0x10\r\n\r\n", b"POST /api/settings HTTP/1.1\r\n" + auth + b"Transfer-Encoding: chunked\r\n\r\n2\r\n{}\r\n0\r\n\r\n",
          b"\0" * 20 + b"\n\n", bytes(range(256)) + b"\n\n"):
    code = raw(a, r)[0]
    if code != 400: ok(False, "%r: %d" % (r[:60], code))
ok(ask(a, "GET", "/api/state")[0] == 200, "malformed ones: refused, and it goes on")
for data in (b"GET /api/state HTTP/1.1\r\n" + auth + b"\r\n", b"\x16\x03\x01\x02\0" + os.urandom(512), b"\x16\x03\x01\xff\xff" + b"x" * 70000, os.urandom(3000), b"\0" * 100):
    s = bare(a)
    try: s.sendall(data); s.shutdown(socket.SHUT_WR)
    except OSError: pass
    b = rest(s)
    if b"HTTP" in b or a.token.encode() in b or b"version" in b: ok(False, "plain: %r" % b[:60])
ok(ask(a, "GET", "/api/state")[0] == 200, "plain HTTP and garbage: no answer, and it goes on")
def plain(data): s = bare(a); s.sendall(data); return rest(s)
r = [timed(plain, x) for x in (b"GET /api/state HTTP/1.1\r\n" + auth + b"\r\n", b"POST /api/next HTTP/1.1\r\n\r\n", b"\0" * 100)]
ok(all(b"HTTP" not in x[0] and x[1] < 1 for x in r), "and dropped at once, not held until the time is up")
silent = [bare(a) for _ in range(8)]
r = timed(ask, a, "GET", "/api/state")
ok(r[0][0] == 200 and r[1] < 1, "8 silent connections do not keep the right one waiting")
[x.close() for x in silent]
try: s = socket.create_connection(("::1", a.port), 5); s.sendall(b"x"); r = rest(s)
except OSError: r = b""
ok(r == b"", "nothing over IPv6")

# slow, and many
s, u, t = bare(a), tls(a), time.time()
u.sendall(b"GET /api/state HTTP/1.1\r\n")
r = timed(ask, a, "GET", "/api/state")
ok(r[0][0] == 200 and r[1] < 1.5, "one stalls before TLS and one after: others are served")
def drip():
    try:
        while True: u.sendall(b"X"); time.sleep(0.3)
    except OSError: pass
threading.Thread(target=drip, daemon=True).start()
rest(s); one = time.time() - t; rest(u); two_ = time.time() - t
ok(4 < one < 7 and two_ < 7, "both are cut off after 5 seconds, also one that sends a byte now and then (%.1f, %.1f)" % (one, two_))
many = []
for _ in range(30):
    try: many.append(bare(a))
    except OSError: pass
r = [ask(a, "GET", "/api/state")[0] for _ in range(3)]
ok(r == [200] * 3, "30 connections that do nothing are in nobody's way")
[x.close() for x in many]
s = tls(a); s.sendall(b"GET /api/log HTTP/1.1\r\n" + auth + b"\r\n"); s.close()
ok(ask(a, "GET", "/api/state")[0] == 200, "one that leaves without waiting for its answer")

# a main thread that is busy
before = ask(a, "GET", "/api/state")[1]["photo"]["id"]
a.do("hang 7"); t = time.time()
r = ask(a, "POST", "/api/next"); u = time.time() - t
ok(r == (503, {"error": "the frame is busy"}) and u < 6.5 and ask(a, "GET", "/api/log")[0] == 200, "the app is busy: says so after 5 seconds, and the log can be read")
a.do("wait")
ok(ask(a, "GET", "/api/state")[1]["photo"]["id"] == before, "and what was refused is not done later")

# restart
ok(ask(a, "POST", "/api/restart") == (200, {"ok": True}) and a.p.stdout.readline().strip() == "restart", "restart: after the answer")
a.do("stuck")
ok(ask(a, "POST", "/api/restart") == (409, {"error": "it would not come back"}), "one that could not come back is not ended")
ok(a.do("token") == a.token, "really not")

# the switch, the token, the key
s = tls(a)
a.do("off")
ok(closed(a), "switched off: the port is closed at once")
t = time.time(); rest(s)
ok(time.time() - t < 1, "and so is every connection")
a.on()
ok(ask(a, "GET", "/api/state")[0] == 200 and json.loads(a.file("remote.json")) == keys, "on again: the same token and key")
old = a.token, a.pin
a.do("renew"); a.ready()
ok(a.token != old[0] and a.pin == old[1] and ask(a, "GET", "/api/state", token=old[0])[0] == 401 and ask(a, "GET", "/api/state")[0] == 200, "a new token: the old one is refused, the key stays")
old = a.token, a.pin
a.end(); a = App(folder + "/a", a.port); a.ready()
ok((a.token, a.pin) == old and ask(a, "GET", "/api/state")[0] == 200, "after a restart: on, with the same token and key")
a.do("off"); a.end(); a = App(folder + "/a", a.port); a.do("token")
ok(closed(a), "or off, when it was")
b = App(folder + "/b"); b.on()
ok(b.pin != old[1] and b.token != old[0] and ask(b, "GET", "/api/state")[0] == 200, "another device has a key and token of its own")
c = App(folder + "/c", b.port); c.do("on")
for _ in range(50):
    if "is in use" in c.file("app.log"): break
    time.sleep(0.1)
ok("port %d is in use" % b.port in c.file("app.log"), "a port that is taken: noted, no crash")
j = json.loads(b.file("remote.json")); b.end(); c.end()
j["key"], pin = "00" * 60, b.pin; open(folder + "/b/remote.json", "w").write(json.dumps(j))
b = App(folder + "/b", b.port); b.ready()
ok(b.pin != pin and b.token == j["token"] and ask(b, "GET", "/api/state")[0] == 200, "a damaged key: a new one")
b.end(); a.end()
print("%d failed" % bad)
sys.exit(bad != 0)
