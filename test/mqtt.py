"""Both apps' MQTT client against a small broker; as test/frame.py says"""
from frame import *
from broker import Broker
import random
from certs import *
SECOND = 0.1                    # how long one lasts for the app here
photos_url = "http://127.0.0.1:%s/frame/?album_id=a1" % photos

def until(f, seconds=8):
    t = time.time()
    while time.time() - t < seconds:
        try:
            if f(): return True
        except (KeyError, IndexError): pass
        time.sleep(0.02)
    return False
class Frame(App):
    def __init__(self, folder, port=None): super().__init__(folder, port, [str(SECOND)])
    def mqtt(self, **some):
        r = self.do("mqtt " + json.dumps(some))
        if self.get()["id"]: self.id = self.get()["id"]; self.base = "photoframe/" + self.id; self.config = "homeassistant/device/photoframe_%s/config" % self.id
        return r
    def get(self): return json.loads(self.do("mqtt"))
    def status(self, s): return until(lambda: self.get()["status"] == s) or print("     it says", self.get()["status"])
    def cpu(self):
        try:        # Linux: its ps says whole seconds only
            with open("/proc/%d/stat" % self.p.pid) as f: t = f.read().rsplit(")", 1)[1].split()
            return (int(t[11]) + int(t[12])) / os.sysconf("SC_CLK_TCK")
        except FileNotFoundError: pass
        t = subprocess.run(["ps", "-o", "time=", "-p", str(self.p.pid)], capture_output=True, text=True).stdout.strip().replace("-", ":").split(":")
        return sum(float(x) * 60 ** i for i, x in enumerate(reversed(t)))

# off, and its settings
a = Frame(folder + "/a")
d = a.get()
ok(d == {"on": False, "host": "", "port": 1883, "user": "", "passwordSet": False, "tls": False, "prefix": "homeassistant", "name": "Photo Frame", "accepted": None, "certificate": None, "id": None, "status": None} and not a.file("mqtt.json"), "off at first, and no broker")
b = Broker()
ok(a.mqtt(on=True) == "host: is needed to switch it on", "not without a broker")
for some, why in (({"host": "mqtt://192.0.2.20"}, "host: has to be a name or an address, such as 192.0.2.20, without mqtt:// or a port"), ({"host": "a b"}, "host: has to be a name or an address, such as 192.0.2.20, without mqtt:// or a port"),
    ({"host": 5}, "host: has to be a name or an address, such as 192.0.2.20, without mqtt:// or a port"), ({"port": 0}, "port: has to be a whole number from 1 to 65535"), ({"port": 65536}, "port: has to be a whole number from 1 to 65535"),
    ({"port": "1883"}, "port: has to be a whole number from 1 to 65535"), ({"port": True}, "port: has to be a whole number from 1 to 65535"), ({"port": 1.5}, "port: has to be a whole number from 1 to 65535"),
    ({"tls": 1}, "tls: has to be true or false"), ({"on": "yes"}, "on: has to be true or false"), ({"prefix": "a/#"}, "prefix: has to be 1 to 100 letters, digits, - and _"), ({"prefix": ""}, "prefix: has to be 1 to 100 letters, digits, - and _"),
    ({"name": " "}, "name: has to be a text of 1 to 100 characters"), ({"name": "a\nb"}, "name: has to be a text of 1 to 100 characters"), ({"password": "x" * 201}, "password: has to be a text of at most 200 characters"),
    ({"user": None}, "user: has to be a text of at most 200 characters"), ({"id": "0" * 16}, "there is no setting id"), ({"certificate": None}, "there is no setting certificate"),
    ({"accepted": True}, "accepted: has to be the SHA-256 fingerprint of the broker's certificate, 64 digits and letters a to f, or null"), ({"accepted": ""}, "accepted: has to be the SHA-256 fingerprint of the broker's certificate, 64 digits and letters a to f, or null"), ({"accepted": "a" * 63}, "accepted: has to be the SHA-256 fingerprint of the broker's certificate, 64 digits and letters a to f, or null"), ({"accepted": "all"}, "accepted: has to be the SHA-256 fingerprint of the broker's certificate, 64 digits and letters a to f, or null"), ({"status": "x"}, "there is no setting status"), ({"port": 1, "x\ny": 1}, "there is no setting with that name")):
    r = a.mqtt(**some)
    if r != why: ok(False, "%s: %s" % (some, r))
ok(a.get() == d and not b.connects, "wrong ones are refused, and nothing changed")

# connecting, and what Home Assistant gets
a.on()
ask(a, "POST", "/api/settings", {"sources": [{"id": "A", "name": "Dogs", "url": photos_url + "&n=6"}, {"id": "B", "url": photos_url + "&n=4"}, {"id": "C", "name": "Dogs", "url": photos_url + "&n=3", "enabled": True}],
    "mixes": [{"id": "M", "name": "K\u00e4tzchen", "sources": ["A", "B"]}]})
ok(a.mqtt(on=True, host="127.0.0.1", port=b.port, name="Hall") == "ok" and a.status("Connected"), "switched on: connects")
c = b.connects[0]
ok((c["name"], c["level"], c["flags"], c["keep"], c["user"]) == ("MQTT", 4, 0x26, 90, None) and c["id"] == "photoframe-" + a.id and (c["topic"], c["will"]) == (a.base + "/status", "offline"), "as MQTT 3.1.1, with a last will, without a password")
ok(re.fullmatch("[0-9a-f]{16}", a.id) and json.loads(a.file("mqtt.json"))["id"] == a.id, "an id of its own")
if not command[0].endswith("java"): ok(stat.S_IMODE(os.stat(a.folder + "/mqtt.json").st_mode) == 0o600, "its file is for this app only")
ok(sorted(t for t, _ in b.subs) == ["homeassistant/status", a.base + "/set/+"], "listens to its own commands and Home Assistant's start only")
def news(): return json.loads(b.kept[a.config])
def state(): return json.loads(b.kept[a.base + "/state"])
n = news(); all_ = n["cmps"]
ok(b.kept[a.base + "/status"] == b"online" and [t for t, _, _ in b.got][:3] == [a.config, a.base + "/state", a.base + "/status"] and all(f == 0x31 for _, _, f in b.got), "tells what there is, how it is, and that it is there; the broker keeps it")
ok(n["dev"] == {"ids": "photoframe_" + a.id, "name": "Hall", "mdl": "Test 1", "sw": "1.2.3"} and n["o"]["name"] == "Photo Frame" and n["avty_t"] == a.base + "/status", "one device")
ok({k: x["p"] for k, x in all_.items()} == {"album": "select", "playing": "switch", "next": "button", "previous": "button", "check": "button", "restart": "button",
    "version": "sensor", "checked": "sensor", "photos": "sensor", "storage": "sensor"} and len({x["uniq_id"] for x in all_.values()}) == 10, "with 10 entities")
ok(all(x["cmd_t"] == a.base + "/set/press" and x["pl_prs"] == k for k, x in all_.items() if x["p"] == "button") and all_["album"]["cmd_t"] == a.base + "/set/album" and all_["playing"]["cmd_t"] == a.base + "/set/playing"
   and all(x["stat_t"] == a.base + "/state" and x["val_tpl"] == "{{ value_json.%s }}" % k for k, x in all_.items() if x["p"] != "button"), "their topics")
ok(all_["album"]["ops"] == ["All albums", "Dogs", "Album 2", "Dogs (2)", "K\u00e4tzchen"], "the albums by the names they were given; one without has its server's, which is not told")
s = state()
ok(sorted(s) == ["album", "checked", "photos", "playing", "storage", "version"] and s["album"] == "All albums" and s["playing"] == "ON" and s["version"] == "1.2.3" and s["checked"] is None, "the state")

# commands
def tell(what, p, keep=0): b.publish(a.base + "/set/" + what, p.encode(), keep, 0x30)
tell("album", "K\u00e4tzchen"); ok(until(lambda: state()["album"] == "K\u00e4tzchen") and ask(a, "GET", "/api/state")[1]["showing"]["id"] == "M", "show a mix")
tell("album", "Dogs (2)"); ok(until(lambda: state()["album"] == "Dogs (2)") and ask(a, "GET", "/api/state")[1]["showing"]["id"] == "C", "one of two with the same name")
tell("album", "All albums"); ok(until(lambda: state()["album"] == "All albums"), "and all again")
tell("playing", "OFF"); ok(until(lambda: state()["playing"] == "OFF") and ask(a, "GET", "/api/state")[1]["paused"], "pause")
tell("playing", "ON"); ok(until(lambda: state()["playing"] == "ON"), "go on")
count = len(b.got)
tell("press", "next"); ok(until(lambda: ask(a, "GET", "/api/state")[1]["photo"]["id"] == "photo-002"), "next")
tell("press", "previous"); ok(until(lambda: ask(a, "GET", "/api/state")[1]["photo"]["id"] == "photo-001"), "previous")
time.sleep(0.3); ok(len(b.got) == count + 2, "another photo is not told")
for w, p in (("album", "nobody"), ("album", "A"), ("album", ""), ("playing", "on"), ("playing", "PAUSE"), ("press", "reboot"), ("press", ""), ("settings", "{}"), ("token", "x"), ("album", "x" * 5000)): tell(w, p)
b.publish(a.base + "/set/album", b"\xff\xfe", 0, 0x30)
time.sleep(0.5); d = ask(a, "GET", "/api/state")[1]
ok(d["showing"]["id"] == "all" and not d["paused"] and d["photo"]["id"] == "photo-001" and a.get()["status"] == "Connected", "what is no command is not done")
tell("press", "check"); ok(until(lambda: state()["photos"] == 13 and state()["checked"], 20) and state()["storage"] >= 0, "check for new photos: the numbers follow")
ok(len([1 for t, _, _ in b.got if t == a.base + "/state"]) < 14, "but not with each photo")
r = a.p.stdout; tell("press", "restart"); ok(r.readline().strip() == "restart", "restart")

# Home Assistant starts
count = len(b.got); b.publish("homeassistant/status", b"offline"); time.sleep(1.2); ok(len(b.got) == count + 1, "Home Assistant ends: nothing to say")
b.publish("homeassistant/status", b"online"); ok(until(lambda: [t for t, _, _ in b.got[count + 2:]] == [a.config, a.base + "/state"], 3), "it starts: told again, a moment later")

# changes
ask(a, "POST", "/api/settings", {"mixes": []}); ok(until(lambda: news()["cmps"]["album"]["ops"][-1] == "Dogs (2)"), "a mix that is gone cannot be picked any more")
a.do("stuck"); a.do("changed"); ok(until(lambda: news()["cmps"]["restart"] == {"p": "button"}, 9), "no button for a restart that would not come back")
tell("press", "restart"); ok(a.do("token") == a.token, "and no such command")
t = time.time(); before = a.cpu(); p = b.pings; count = len(b.got)
time.sleep(10); ok(len(b.got) == count and b.pings - p in (1, 2) and a.cpu() - before < 0.5, "nothing happens: only a ping a minute (%d in 100 s, %.2f s of CPU)" % (b.pings - p, a.cpu() - before))

# a broker that goes, and comes back
b.publish(a.base + "/set/playing", b"OFF", 1, 0x31); until(lambda: state()["playing"] == "OFF"); tell("playing", "ON"); until(lambda: state()["playing"] == "ON")
n = len(b.connects); b.drop()
ok(until(lambda: b.ends[-1:] == ["lost"] and len(b.connects) > n) and a.status("Connected") and b.kept[a.base + "/status"] == b"online", "the connection breaks: it comes back")
time.sleep(0.5); ok(state()["playing"] == "ON", "a command that the broker kept is not repeated")
del b.kept[a.base + "/set/playing"]
port = b.port; b.end(); ok(a.status("No broker answers at that address"), "a broker that is away")
time.sleep(3); b2 = Broker(port); seen = b.seen; b = b2
ok(until(lambda: b.connects, 12) and a.status("Connected") and until(lambda: a.config in b.kept), "is back, empty: told everything again")
a.do("away"); ok(until(lambda: b.kept.get(a.base + "/status") == b"offline" and b.ends == ["clean"]) and a.config in b.kept, "the app goes to the background: offline, still in Home Assistant")
a.do("start"); ok(a.status("Connected"), "and is back")
b.publish(a.base + "/state", b"", 1); a.do("changed")

# another name, prefix; off
n = len(b.connects); a.mqtt(name="Kitchen"); ok(until(lambda: len(b.connects) > n and news()["dev"]["name"] == "Kitchen"), "another name")
a.mqtt(prefix="other"); ok(until(lambda: "other/device/photoframe_%s/config" % a.id in b.kept) and a.config not in b.kept and sorted(t for t, _ in b.subs)[:2] == ["homeassistant/status", "other/status"], "another prefix: gone from the old one")
a.mqtt(prefix="homeassistant"); until(lambda: a.config in b.kept)
a.mqtt(on=False); ok(until(lambda: not b.kept and b.ends[-1] == "clean") and a.get()["status"] is None, "switched off: the broker keeps nothing of it")
n = len(b.connects); time.sleep(1.5); ok(len(b.connects) == n, "and no connection any more")
seen += b.seen

# passwords
secret = "correct horse \u00e4"
b.end(); b = Broker(user="frame", password=secret)
a.mqtt(on=True, port=b.port, user="frame", password="wrong"); ok(a.status("The broker refuses the user name or the password"), "a wrong password: says so")
time.sleep(4); n = len(b.connects); ok(2 <= n <= 5, "and tries again ever more rarely (%d times in 40 s)" % n)
a.mqtt(password=secret); ok(a.status("Connected") and b.connects[-1]["password"] == secret, "the right one")
d = a.get(); ok(d["passwordSet"] is True and secret not in json.dumps(d, ensure_ascii=False) and "password" not in d, "it is not given out")
code, d = ask(a, "GET", "/api/mqtt"); ok(code == 200 and d == a.get() and ask(a, "GET", "/api/mqtt", token="")[0] == 401, "read over HTTPS, with the token")
ok(ask(a, "POST", "/api/mqtt", {"port": "x"}) == (400, {"error": "port: has to be a whole number from 1 to 65535"}) and ask(a, "GET", "/api/mqtt")[1] == d, "wrong ones there: refused")
code, d = ask(a, "POST", "/api/mqtt", {"name": "Hall"}); ok(code == 200 and d["name"] == "Hall" and d["passwordSet"], "changed there; the password stays")
evil = Broker(); code, d = ask(a, "POST", "/api/mqtt", {"port": evil.port}); ok(d["passwordSet"] is False and until(lambda: evil.connects) and evil.connects[0]["password"] is None, "another broker given there does not get the password of the old one")
code, d = ask(a, "POST", "/api/mqtt", {"port": b.port, "password": secret}); ok(d["passwordSet"] and a.status("Connected"), "unless it is sent along")
ok(ask(a, "POST", "/api/mqtt", {"on": False})[1]["on"] is False and until(lambda: not b.kept), "switched off there")
seen += evil.seen; evil.end()

# brokers that do not behave
a.mqtt(user="")
for mode, why in (("silent", "The broker does not answer"), ("garbage", None), ("http", "What answers there is no MQTT broker"), ("huge", "The broker sends too much"), ("length", "What answers there is no MQTT broker"),
                  ("short", "What answers there is no MQTT broker"), ("flood", "The broker sends too much"), ("no pong", "The broker went silent")):
    x = Broker(mode=mode); before = a.cpu(); a.mqtt(on=True, port=x.port)
    said = set()
    good = until(lambda: said.add(a.get()["status"]) or (why in said if why else said - {None, "Connecting\u2026"}), 12)
    time.sleep(1); used = a.cpu() - before
    r, t = timed(a.do, "token")
    ok(good and t < 0.5 and len(x.connects) < 8 and used < 2, "%s: %s (%.2f s of CPU)" % (mode, why or "noticed", used)); 
    if not good: print("     it said", said)
    a.mqtt(on=False); x.end()
s = socket.socket(); s.bind(("127.0.0.1", 0)); s.listen(1)
a.mqtt(on=True, port=s.getsockname()[1]); ok(a.status("The broker does not answer"), "one that says nothing at all")
a.mqtt(on=False); s.close(); b.mode = None; b.user = b.password = None
t = time.time(); a.mqtt(on=True, port=b.port); ok(a.status("Connected") and time.time() - t < 6, "then a good one again")
seen += b.seen

# what a certificate says
rsa, ec = Key(folder, "rsa"), Key(folder, "ec", "ec")
hall = [("CN", "Hall"), ("O", "Example")]
def told(*all):
    with open(folder + "/certs.json", "w") as f: json.dump([base64.b64encode(c).decode() for c in all], f)
    return json.loads(a.do("certs " + folder + "/certs.json"))
def info(c, **more): return dict(dict(fingerprint=print_of(c), subject="Hall, Example", issuer="Hall, Example", own=True, names=["hall.example"], more=0, forHost=True,
    **{"from": "2020-01-01T12:00:00Z"}, until="2049-12-31T12:00:00Z", flaw="It vouches for itself."), **more)
c1 = make(rsa, hall, ["hall.example"]); c2 = make(ec, [("CN", "Hall")], ["a.example", "*.example.org", (0x87, bytes([192, 0, 2, 20])), (0x87, bytes.fromhex("20010db8" + "0" * 22 + "01")), (0x81, b"mail@example.org"), (0x87, b"abc")], by=(rsa, hall))
c3 = make(ec, hall, ["*.example"], "19700101000000Z", "20270115080000Z"); c4 = make(ec, [("C", "XX"), ("L", "Nowhere")], (), "20270115080001Z", "99991231235959Z")
r = told(c1, c2, c3, c4)
ok(r[0] == info(c1), "a certificate: who, for what, until when, and its fingerprint")
ok(r[1] == info(c2, subject="Hall", own=False, forHost=False, names=["a.example", "*.example.org", "192.0.2.20", "2001:db8:0:0:0:0:0:1"], flaw="It is for another address."), "one that somebody else made, for addresses")
ok(r[2] == info(c3, forHost=False, names=["*.example"], **{"from": "1970-01-01T00:00:00Z"}, until="2027-01-15T08:00:00Z", flaw="It is for another address. It vouches for itself."), "one that ends this second; a star for all of .example is for nobody")
ok(r[3] == info(c4, subject="XX, Nowhere", issuer="XX, Nowhere", names=[], forHost=False, **{"from": "2027-01-15T08:00:01Z"}, until="9999-12-31T23:59:59Z", flaw="It is not valid yet. It does not say which address it is for, as many home-made ones. It vouches for itself."), "one that begins the next, for no name")
ok(told(make(ec, hall, ["hall.example"], end="20270115075959Z"))[0]["flaw"] == "It has expired. It vouches for itself.", "one that ended")
nasty = "a\u202eb\u0000c\nd\u200be\u2066f\u00adg\ufeffh\U000e0041i\u061cj"
r = told(make(ec, [("CN", nasty), ("O", "x" * 5000), ("OU", b"\xff\xe4", 12), ("OU", b"\x04\x1f\xd8\x00\x20\x2e", 30), ("CN", "\U0001f431")], [nasty, "y" * 3000]), make(ec, [("CN", "n%d" % n) for n in range(300)], ["h%d.example" % n for n in range(999)] + ["hall.example"]))
clean = "a\ufffdb\ufffdc\ufffdd\ufffde\ufffdf\ufffdg\ufffdh\ufffdi\ufffdj"
ok(r[0]["subject"] == ", ".join([clean, "x" * 100 + "\u2026", "\xff\xe4", "\u041f\ufffd\ufffd", "\U0001f431"]), "nothing that turns or hides the text, and no endless one")
ok(r[0]["names"] in ([clean, "y" * 100 + "\u2026"], [clean.encode().decode("latin-1")]), "in its names neither")
ok(r[1]["subject"] == ", ".join("n%d" % n for n in range(8)) and len(r[1]["names"]) == 20 and r[1]["more"] == 980 and r[1]["forHost"], "a thousand names: 20 of them, and how many more")
random.seed(5); broken = [c2[:n] for n in range(len(c2))]
for _ in range(4000):
    m = bytearray(random.choice((c1, c2, c4)))
    for _ in range(random.choice((1, 1, 2, 8))): m[random.randrange(len(m) if random.random() < 0.3 else 300)] = random.choice((0, 1, 0x7f, 0x80, 0x82, 0x83, 0x84, 0xff, random.randrange(256)))
    broken.append(bytes(m))
r, t = timed(told, *broken, b"\x30\x80" * 500, b"\x30\x84\xff\xff\xff\xff", b"\x30\x83\xff\xff\xff", b"\x30" * 5000)
def harmless(x): return x is None or not x["subject"] and x["names"] is None and x["flaw"] == "This device cannot read what it says." or len(x["subject"]) <= 8 * 104 and len(x["names"]) <= 20 and not re.search("[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]", x["subject"] + x["issuer"] + "".join(x["names"]))
ok(len(r) == len(broken) + 4 and all(map(harmless, r)) and not any(x and x["subject"] for x in r[:len(c2) - 300]) and t < 10, "4000 broken ones: read or not, never more than is there (%d still readable, %.1f s)" % (sum(1 for x in r if x and x["subject"]), t))

# encryption
no, changed, only = "The broker's certificate is not trusted by this device", "The broker's certificate has changed, and the new one is not trusted by this device", "The broker does not answer with TLS 1.2 or newer"
def broker(c, key=rsa, user="frame", password=secret, **k): return Broker(cert=(save(folder, "x%d" % random.randrange(10 ** 9), c), key.file), user=user, password=password, **k)
def shown(f, c, trusted): x = f.get()["certificate"]; return x and (x["fingerprint"], x["trusted"]) == (print_of(c), trusted)
home = make(rsa, hall, ["localhost"])
t = broker(home)
a.mqtt(host="localhost", port=t.port, tls=True, user="frame", password=secret)
ok(a.status(no) and not t.connects and not t.seen, "a certificate that nobody vouches for: refused, and nothing was sent")
d = a.get(); del d["certificate"]["trusted"]; ok(d["certificate"] == {k: v for k, v in info(home, names=["localhost"]).items() if k != "flaw"} and d["accepted"] is None, "and what it says can be read")
ok(a.mqtt(accepted=print_of(c1)) == "ok" and a.status(changed) and shown(a, home, None) and not t.connects, "another one accepted: still refused")
colons = ":".join(re.findall("..", print_of(home))).upper()
ok(a.mqtt(accepted=colons) == "ok" and a.status("Connected") and t.connects[0]["password"] == secret and shown(a, home, "accepted") and a.get()["accepted"] == print_of(home), "accepted by its fingerprint: connects")
a.end(); ok(json.loads(a.file("mqtt.json"))["accepted"] == print_of(home), "kept"); n = len(t.connects)
a = Frame(folder + "/a", a.port); ok(a.status("Connected") and len(t.connects) == n + 1 and shown(a, home, "accepted"), "after a restart: still connects"); a.ready()
port = t.port; t.end(); twin = make(rsa, hall, ["localhost"], serial=2); evil = broker(twin, port=port)
ok(until(lambda: a.get()["status"] == changed, 20) and shown(a, twin, None) and not evil.connects and not evil.seen and a.get()["accepted"] == print_of(home), "another one with the same names and key: refused as changed, and shown")
time.sleep(2); ok(not evil.connects and a.get()["status"] == changed, "and not accepted by itself")
ok(a.mqtt(accepted=print_of(home)) == "ok" and a.get()["accepted"] == print_of(home) and not evil.connects, "accepting the one that was on the screen does not accept the new one")
a.mqtt(accepted=print_of(twin)); ok(a.status("Connected") and shown(a, twin, "accepted"), "the new one accepted")
a.mqtt(accepted=None); n = len(evil.connects); ok(a.status(no) and shown(a, twin, None) and a.get()["accepted"] is None and len(evil.connects) == n, "forgotten: refused again")

# over the network
code, d = ask(a, "POST", "/api/mqtt", {"accepted": print_of(twin)}); n = len(evil.connects)
ok(code == 200 and d["accepted"] == print_of(twin) and d["passwordSet"] is False and until(lambda: len(evil.connects) > n - 1 and evil.connects[-1]["password"] is None), "accepted there without the password: it is forgotten")
code, d = ask(a, "POST", "/api/mqtt", {"accepted": None}); ok(code == 200 and d["accepted"] is None and a.status(no), "forgotten there")
code, d = ask(a, "POST", "/api/mqtt", {"accepted": print_of(twin), "password": secret}); ok(d["passwordSet"] and until(lambda: evil.connects[-1]["password"] == secret), "with the password: connects with it")
code, d = ask(a, "POST", "/api/mqtt", {"accepted": print_of(twin), "name": "Hall"}); ok(d["passwordSet"], "the same one again: nothing is forgotten")
ok(ask(a, "POST", "/api/mqtt", {"accepted": "all"})[0] == 400 and ask(a, "GET", "/api/mqtt")[1]["certificate"]["trusted"] == "accepted", "one at a time, by its fingerprint only")
code, d = ask(a, "POST", "/api/mqtt", {"accepted": None}); ok(d["passwordSet"], "to forget one needs no password")
a.mqtt(accepted=print_of(twin)); a.status("Connected")
t = broker(home); a.mqtt(port=t.port); d = a.get(); ok(d["accepted"] is None and d["passwordSet"] and a.status(no) and not t.connects, "another port: nothing is accepted there")
a.mqtt(accepted=print_of(home)); a.status("Connected"); a.mqtt(host="127.0.0.1"); ok(a.get()["accepted"] is None and a.status(no), "another host: neither")
ok(a.get()["certificate"]["forHost"] is False, "and this one is for another address")
a.mqtt(accepted=print_of(home)); ok(a.status("Connected"), "accepted: also for another address")
a.mqtt(tls=False); ok(a.get()["certificate"] is None, "without encryption there is none to show"); a.mqtt(tls=True, accepted=None); t.end(); seen += evil.seen; evil.end()
for what, c, key in (("expired", make(rsa, hall, ["localhost"], end="20210101000000Z"), rsa), ("not valid yet", make(ec, hall, ["localhost"], "20480101000000Z"), ec), ("with an elliptic key, by somebody unknown", make(ec, hall, ["localhost"], by=(rsa, [("CN", "Nobody")])), ec)):
    t = broker(c, key); a.mqtt(host="localhost", port=t.port); first = a.status(no) and not t.connects
    a.mqtt(accepted=print_of(c)); ok(first and a.status("Connected"), "one that is %s: refused, then accepted" % what); t.end()

# who has the certificate, but not its key
class Thief(Broker):
    honest = False
    def talk(self, c):
        try:
            hello = c.recv(5000); mine = os.urandom(32); share = b"\3\0\x17\x41" + ec.public[-65:]
            signed = rsa.sign(hello[11:43] + mine + share) if self.honest else os.urandom(256)
            def record(kind, b): return b"\x16\x03\x03" + (len(b) + 4).to_bytes(2, "big") + bytes([kind]) + len(b).to_bytes(3, "big") + b
            chain = len(home).to_bytes(3, "big") + home
            c.sendall(record(2, b"\x03\x03" + mine + b"\0\xc0\x2f\0") + record(11, len(chain).to_bytes(3, "big") + chain) + record(12, share + b"\4\1\1\0" + signed) + record(14, b""))
            while True:
                b = c.recv(5000)
                if not b: return
                self.seen += b
        except OSError: pass
t = Thief(); a.mqtt(port=t.port, accepted=print_of(home)); ok(until(lambda: a.get()["status"] in ("Encryption with the broker failed", only)) and secret.encode() not in t.seen and b"MQTT" not in t.seen, "the accepted certificate without its key: refused"); t.end()
Thief.honest = True; t = Thief(); a.mqtt(port=t.port, accepted=print_of(home)); ok(until(lambda: b"\x16\x03\x03\0\x46\x10" in t.seen), "with it the frame goes on"); t.end()
a.mqtt(port=b.port); ok(a.status(only), "a broker without encryption: refused")
x = Broker(cert=(save(folder, "old", home), rsa.file), mode="tls1.1"); a.mqtt(port=x.port, accepted=print_of(home)); ok(a.status(only) and not x.connects, "one with TLS 1.1 only: refused, also with an accepted certificate"); x.end()

# what the system trusts
ca = [("CN", "Test Authority")]; root = make(rsa, ca, authority=True); save(folder, "root", root); now = time.time(); os.environ["TRUSTED"] = folder + "/root.der"
if command[0].endswith("java"):
    subprocess.run(["keytool", "-importcert", "-noprompt", "-alias", "x", "-file", folder + "/root.pem", "-keystore", folder + "/trust", "-storepass", "changeit"], capture_output=True, check=True)
    command[1:1] = ["-Djavax.net.ssl.trustStore=" + folder + "/trust", "-Djavax.net.ssl.trustStorePassword=changeit"]
good = make(ec, [("CN", "Broker")], ["localhost"], now - 86400, now + 86400 * 90, by=(rsa, ca)); old = make(ec, [("CN", "Broker")], ["localhost"], now - 86400 * 9, now - 86400, by=(rsa, ca))
t = broker(good, ec, None, None); e = Frame(folder + "/e"); e.mqtt(on=True, host="localhost", port=t.port, tls=True)
ok(e.status("Connected") and shown(e, good, "system") and e.get()["accepted"] is None, "a certificate that the system trusts: connects, with nothing to accept")
e.mqtt(accepted=print_of(home)); ok(e.status("Connected"), "also when another was accepted")
n = len(t.connects); e.mqtt(host="127.0.0.1"); ok(e.status(no) and len(t.connects) == n and shown(e, good, None), "but not when it is for another address"); t.end()
t = broker(old, ec, None, None); e.mqtt(host="localhost", port=t.port); ok(e.status(no) and not t.connects, "nor when it has expired")
e.mqtt(accepted=print_of(old)); ok(e.status("Connected") and shown(e, old, "accepted"), "unless it is accepted"); e.end(); t.end()
del os.environ["TRUSTED"]; a.mqtt(on=False)

# restarts, another frame
a.mqtt(on=True, host="127.0.0.1", port=b.port, tls=False, user="", name="Hall"); a.status("Connected"); id = a.id
a.end(); ok(until(lambda: b.kept.get(a.base + "/status") == b"offline"), "the app ends without a word: the broker says so")
a = Frame(folder + "/a", a.port); ok(a.status("Connected") and a.get()["id"] == id, "after a restart: there again, as the same")
x = Frame(folder + "/x"); x.mqtt(on=True, host="127.0.0.1", port=b.port); ok(x.status("Connected") and x.id != id and len([k for k in b.kept if k.endswith("/config")]) == 2, "another frame is another device")
x.end(); b.end(); time.sleep(0.5); a.mqtt(on=False)
ok(until(lambda: "The broker was not there to remove the frame" in a.file("app.log")), "switched off while the broker is away: tried once, and noted")

# nothing private
seen += b.seen; text = seen.decode("utf-8", "replace").replace("\\/", "/").replace("https://github.com/dhruvb14/", "")
keys = json.loads(a.file("remote.json"))
ok(len(seen) > 20000 and not any(x in text for x in ("127.0.0.1", "http", "album_id", "localhost", a.file("remote.json")[:0] or keys["token"], keys["key"])), "no address of a source, no token in all that was sent (%d KB)" % (len(seen) // 1024))
ok(not Broker.odd, "only packets as they should be")
log = a.file("app.log")
ok("mqtt: Connected" in log and not any(x in log for x in (secret, "frame\"", "localhost", "wrong", print_of(home), "Hall")), "neither password nor broker in the log")
a.end()
done()
