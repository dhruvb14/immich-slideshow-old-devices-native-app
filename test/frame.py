"""For test/remote.py and test/mqtt.py: the app's own code around a made-up slideshow, and requests to it.
   ....py PHOTO-SERVER-PORT FOLDER COMMAND...    COMMAND is test/remote.m or android/test/RemoteTest.java"""
import base64, hashlib, json, os, re, socket, ssl, stat, subprocess, sys, threading, time, warnings
warnings.simplefilter("ignore")         # that TLS 1.1 is old: the reason to try it
photos, folder, command = sys.argv[1], sys.argv[2], sys.argv[3:]
bad = 0
def ok(c, what):
    global bad
    print(("ok   " if c else "FAIL ") + what, flush=True)
    bad += not c

class App:
    def __init__(self, folder, port=None, more=()):
        if not port:
            with socket.socket() as s: s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]
        os.makedirs(folder, exist_ok=True)
        self.folder, self.port = folder, port
        self.p = subprocess.Popen(command + [str(port), folder, *more], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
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

def done(): print("%d failed" % bad); sys.exit(bad != 0)
