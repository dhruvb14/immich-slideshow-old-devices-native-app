"""The same requests to the remote control of both apps (docs/remote-control.md); as test/frame.py says"""
from frame import *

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
ok(all(ask(a, "GET", "/api/state", more="Origin: %s\r\n" % o)[0] == 403 for o in ("http://frame", "https://frame.evil", "https://evil", "https://frame:1", "")) and ask(a, "GET", "/api/state", more="Origin: null\r\n")[0] == 403, "nothing for another web page")
ok(ask(a, "GET", "/api/state", more="Origin: https://frame\r\n")[0] == 200, "only for the frame's own")
code, head, page = raw(a, b"GET / HTTP/1.1\r\nHost: frame\r\n\r\n")
ok(code == 200 and page == open("web/page.html", "rb").read() and "text/html" in head and "frame-ancestors 'none'" in head, "the web page, before the login")
ok(all(x not in page.decode() for x in (a.token, a.pin)), "with nothing of this frame in it")
def basic(user, token): return ask(a, "GET", "/api/state", token="", more="Authorization: Basic %s\r\n" % base64.b64encode((user + ":" + token).encode()).decode())[0]
ok(basic("photoframe", a.token) == 200, "its login: the user name and the token")
ok([basic(*x) for x in (("admin", a.token), ("", a.token), ("photoframe", a.token[:-1]), ("photoframe", ""), ("Photoframe", a.token))] == [401] * 5, "another user name or token: refused")
ok("basic" not in raw(a, b"GET /api/state HTTP/1.1\r\n\r\n")[1].lower(), "the browser's own login does not open")
ok([a.do("user " + x) for x in ("", "a b", "a:b", "x" * 33, "k\u00e4te")] == ["no"] * 5 and a.do("user kitchen.1") == "ok" and basic("photoframe", a.token) == 401 and basic("kitchen.1", a.token) == 200, "another user name: only that one from then on")
code, head, _ = raw(a, ("OPTIONS /api/state HTTP/1.1\r\nAuthorization: Bearer %s\r\n\r\n" % a.token).encode())
ok(code == 405 and "access-control" not in head.lower(), "and no leave to ask")
go = [threading.Thread(target=ask, args=(a, "GET", "/api/state"), kwargs=dict(token="wrong")) for _ in range(3)]
[x.start() for x in go]; time.sleep(0.5)
r, t = timed(ask, a, "GET", "/api/state")
ok(r[0] == 200 and t < 1, "the right token does not wait for the wrong ones")
[x.join() for x in go]

# the state and the slideshow
code, d = ask(a, "GET", "/api/state")
ok(sorted(d) == sorted("version system home started uptime ended onScreen paused night photo showing albums checking storage sources".split()), "state: " + " ".join(sorted(d)))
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
    ({"sources": {}}, "sources: has to be a list"), ({"sources": [7]}, "sources: each has to be {id, name, url, enabled, albumsOff}"), ({"sources": [{"url": url, "ulr": 1}]}, "sources: each has to be {id, name, url, enabled, albumsOff}"),
    ({"sources": [{"name": "X"}]}, "sources: each needs a url that begins with https:// or http://"), ({"sources": [{"url": "ftp://x/"}]}, "sources: each needs a url that begins with https:// or http://"),
    ({"sources": [{"url": url, "name": ""}]}, "sources: a name has to be a text of 1 to 200 characters"), ({"sources": [{"url": url, "name": "a\nb"}]}, "sources: a name has to be a text of 1 to 200 characters"),
    ({"sources": [{"url": url, "id": "../x"}]}, "sources: an id has to be letters, digits, - and _"), ({"sources": [{"url": url, "id": "all"}]}, "sources: an id has to be letters, digits, - and _"),
    ({"sources": [{"url": url, "id": "x"}, {"url": url, "id": "x"}]}, "sources: two have the same id"), ({"sources": [{"url": url, "enabled": "yes"}]}, "sources: enabled has to be true or false"),
    ({"sources": [{"url": url, "albumsOff": "x"}]}, "sources: albumsOff has to be a list of ids"), ({"sources": [{"url": url, "albumsOff": [""]}]}, "sources: albumsOff has to be a list of ids"),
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

# a server with several albums
had = ask(a, "GET", "/api/settings")[1]
several = [{"id": "S", "name": "House", "url": url + "&albums=d1.Dogs.0.3_tag:Cats.Cats.3.5"}]
def state(until):
    for _ in range(100):
        d = ask(a, "GET", "/api/state")[1]
        if until(d): break
        time.sleep(0.1)
    return d
ask(a, "POST", "/api/settings", {"sources": had["sources"] + several}); ask(a, "POST", "/api/check")
d = state(lambda d: not d["checking"] and len(d["albums"]) > 5)
ok([(x["id"], x["name"]) for x in d["albums"]][3:] == [("S", "House"), ("S/d1", "Dogs"), ("S/tag:Cats", "Cats"), (had["mixes"][0]["id"], "Everyone")], "its albums are there to pick, without setting them up")
ok(d["sources"][2]["albums"] == [{"id": "S/d1", "name": "Dogs", "enabled": True, "photos": 3, "failed": False}, {"id": "S/tag:Cats", "name": "Cats", "enabled": True, "photos": 2, "failed": False}] and d["sources"][0]["albums"] == [], "and in the state")
ok(ask(a, "POST", "/api/show", {"album": "Cats"})[0] == 200 and ask(a, "GET", "/api/state")[1]["showing"]["id"] == "S/tag:Cats", "show one")
off = [dict(several[0], albumsOff=["tag:Cats"])]
code, d = ask(a, "POST", "/api/settings", {"sources": had["sources"] + off, "mixes": had["mixes"] + [{"id": "N", "name": "Some", "sources": ["S/d1", "S/gone"]}], "show": "S/d1"})
ok(code == 200 and d["sources"][2]["albumsOff"] == ["tag:Cats"] and "albumsOff" not in d["sources"][0] and d["mixes"][1]["sources"] == ["S/d1", "S/gone"] and d["show"] == "S/d1", "one off on this frame, one in a mix and as the default")
ok([x["id"] for x in ask(a, "GET", "/api/state")[1]["albums"]][3:] == ["S/d1", had["mixes"][0]["id"], "N"], "the one that is off cannot be picked")
ok(ask(a, "POST", "/api/settings", {k: had[k] for k in ("sources", "mixes", "show")}) == (200, had), "all as before")

# the photos of one source, and the home screen
ok(ask(a, "POST", "/api/purge", {})[0] == 400 and ask(a, "POST", "/api/purge", {"source": "nobody"})[0] == 400 and ask(a, "POST", "/api/purge", {"source": 1})[0] == 400, "purge: which source?")
ok(ask(a, "POST", "/api/purge", {"source": two[1]["id"]}) == (200, {"ok": True}), "purge")
for _ in range(100):
    s = ask(a, "GET", "/api/state")[1]["sources"][1]
    if s["photos"] == 0: break
    time.sleep(0.1)
ok(s["photos"] == 0 and s["enabled"] is False and ask(a, "GET", "/api/state")[1]["sources"][0]["photos"] == 5, "it is off and its photos are gone, the others stay")
ok(ask(a, "POST", "/api/home", {"on": 1})[0] == 400 and ask(a, "POST", "/api/home", {"on": True}) == (409, {"error": "no home screen to choose"}), "home screen: as the app says")

# the log
code, d = ask(a, "GET", "/api/log")
ok(code == 200 and "5 listed, 10 added" in d and "remote control: settings changed" in d, "app.log" + ("" if code == 200 else " %d" % code))
keys = json.loads(a.file("remote.json"))
everything = a.file("app.log") + json.dumps(ask(a, "GET", "/api/settings")[1]) + text
ok(all(k not in everything for k in (a.token, keys["key"], keys["cert"])) and "album_id" not in a.file("app.log") and "http://" not in a.file("app.log"), "neither the token, the key nor an address in it")

# what is no proper request
ok(ask(a, "GET", "/api/nothing")[0] == 404 and ask(a, "GET", "/page.html")[0] == 404 and ask(a, "GET", "/?x")[0] == 400 and ask(a, "POST", "/")[0] == 404 and ask(a, "GET", "/api/state/")[0] == 404, "no such path")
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
ok(json.loads(a.file("remote.json"))["user"] == "kitchen.1" and (a.token, a.pin) == old and ask(a, "GET", "/api/state")[0] == 200, "after a restart: on, with the same token and key")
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
done()
