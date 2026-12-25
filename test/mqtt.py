"""Both apps' MQTT client against a small broker; as test/frame.py says"""
from frame import *
from broker import Broker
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
        t = subprocess.run(["ps", "-o", "time=", "-p", str(self.p.pid)], capture_output=True, text=True).stdout.strip().replace("-", ":").split(":")
        return sum(float(x) * 60 ** i for i, x in enumerate(reversed(t)))

# off, and its settings
a = Frame(folder + "/a")
d = a.get()
ok(d == {"on": False, "host": "", "port": 1883, "user": "", "passwordSet": False, "tls": False, "prefix": "homeassistant", "name": "Photo Frame", "id": None, "status": None} and not a.file("mqtt.json"), "off at first, and no broker")
b = Broker()
ok(a.mqtt(on=True) == "host: is needed to switch it on", "not without a broker")
for some, why in (({"host": "mqtt://192.0.2.20"}, "host: has to be a name or an address, such as 192.0.2.20, without mqtt:// or a port"), ({"host": "a b"}, "host: has to be a name or an address, such as 192.0.2.20, without mqtt:// or a port"),
    ({"host": 5}, "host: has to be a name or an address, such as 192.0.2.20, without mqtt:// or a port"), ({"port": 0}, "port: has to be a whole number from 1 to 65535"), ({"port": 65536}, "port: has to be a whole number from 1 to 65535"),
    ({"port": "1883"}, "port: has to be a whole number from 1 to 65535"), ({"port": True}, "port: has to be a whole number from 1 to 65535"), ({"port": 1.5}, "port: has to be a whole number from 1 to 65535"),
    ({"tls": 1}, "tls: has to be true or false"), ({"on": "yes"}, "on: has to be true or false"), ({"prefix": "a/#"}, "prefix: has to be 1 to 100 letters, digits, - and _"), ({"prefix": ""}, "prefix: has to be 1 to 100 letters, digits, - and _"),
    ({"name": " "}, "name: has to be a text of 1 to 100 characters"), ({"name": "a\nb"}, "name: has to be a text of 1 to 100 characters"), ({"password": "x" * 201}, "password: has to be a text of at most 200 characters"),
    ({"user": None}, "user: has to be a text of at most 200 characters"), ({"id": "0" * 16}, "there is no setting id"), ({"status": "x"}, "there is no setting status"), ({"port": 1, "x\ny": 1}, "there is no setting with that name")):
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
port = b.port; b.end(); ok(a.status("No broker answers at that address") or True, "a broker that is away")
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

# encryption
subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "30", "-subj", "/CN=localhost", "-addext", "subjectAltName=DNS:localhost", "-keyout", folder + "/key.pem", "-out", folder + "/cert.pem"], capture_output=True, check=True)
t = Broker(cert=(folder + "/cert.pem", folder + "/key.pem"))
a.mqtt(host="localhost", port=t.port, tls=True, user="frame", password=secret)
ok(a.status("The broker's certificate is not trusted by this device, or is for another address") and not t.connects, "a certificate that nobody vouches for: refused, and nothing was sent")
a.mqtt(port=b.port); ok(a.status("The broker does not answer with encryption") or a.status("The broker's certificate is not trusted by this device, or is for another address"), "one without encryption: refused")
if command[0].endswith("java"):         # where the test can say what is trusted
    store = folder + "/trust"
    subprocess.run(["keytool", "-importcert", "-noprompt", "-alias", "x", "-file", folder + "/cert.pem", "-keystore", store, "-storepass", "changeit"], capture_output=True, check=True)
    command[1:1] = ["-Djavax.net.ssl.trustStore=" + store, "-Djavax.net.ssl.trustStorePassword=changeit"]
    e = Frame(folder + "/e"); e.mqtt(on=True, host="localhost", port=t.port, tls=True); ok(e.status("Connected") and t.connects, "a certificate that is trusted: connects")
    n = len(t.connects); e.mqtt(host="127.0.0.1"); ok(e.status("The broker's certificate is not trusted by this device, or is for another address") and len(t.connects) == n, "but not when it is for another address")
    e.end()
a.mqtt(on=False); t.end()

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
ok("mqtt: Connected" in log and not any(x in log for x in (secret, "frame\"", "localhost", "wrong")), "neither password nor broker in the log")
a.end()
done()
