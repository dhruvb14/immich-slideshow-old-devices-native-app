"""A small MQTT broker for the tests.
   broker.py FILE [CERTIFICATE KEY]   writes its port to FILE.port and what it hears to FILE;
                                      a line "TOPIC-ENDING TEXT" in FILE.do is a command for the frame
   For a real device: HOST=0.0.0.0 PORT=1883 MQTT_USER=frame MQTT_PASSWORD=... broker.py FILE"""
import os, socket, ssl, sys, threading, time

class Broker:
    """keeps what is to be kept, and speaks a last will; mode: what it does wrong"""
    odd = []            # packets that no client sends
    def __init__(self, port=0, host="127.0.0.1", user=None, password=None, mode=None, cert=None):
        self.user, self.password, self.mode, self.cert = user, password, mode, cert
        self.kept, self.got, self.seen, self.connects, self.subs, self.pings, self.ends, self.socks = {}, [], b"", [], [], 0, [], []
        self.s = socket.socket(); self.s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.s.bind((host, port)); self.s.listen(8); self.port = self.s.getsockname()[1]
        threading.Thread(target=self.serve, daemon=True).start()
    def serve(self):
        while True:
            try: c = self.s.accept()[0]
            except OSError: return
            threading.Thread(target=self.talk, args=(c,), daemon=True).start()
    def packet(self, c):
        def read(n):
            b = b""
            while len(b) < n:
                d = c.recv(n - len(b))
                if not d: raise EOFError
                b += d
            return b
        first, n, shift = read(1)[0], 0, 0
        while True:
            b = read(1)[0]; n |= (b & 127) << shift; shift += 7
            if b < 128: return first, read(n)
    def talk(self, c):
        will, clean = None, False
        self.socks.append(c)
        try:
            if self.cert:
                x = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); x.load_cert_chain(*self.cert)
                if self.mode == "tls1.1": x.set_ciphers("ALL:@SECLEVEL=0"); x.minimum_version = x.maximum_version = ssl.TLSVersion.TLSv1_1
                c = x.wrap_socket(c, server_side=True); self.socks.append(c)
            first, b = self.packet(c)
            def text(at): n = b[at] << 8 | b[at + 1]; return b[at + 2:at + 2 + n].decode(), at + 2 + n
            if first != 0x10: return         # encryption, for one
            self.seen += b
            name, at = text(0); level, flags, keep = b[at], b[at + 1], b[at + 2] << 8 | b[at + 3]
            id, at = text(at + 4); d = dict(name=name, level=level, flags=flags, keep=keep, id=id, user=None, password=None, time=time.time())
            if flags & 4: d["topic"], at = text(at); d["will"], at = text(at); will = d["topic"], d["will"]
            if flags & 128: d["user"], at = text(at)
            if flags & 64: d["password"], at = text(at)
            assert at == len(b)
            self.connects.append(d)
            if self.mode == "silent": time.sleep(60)
            if self.mode == "garbage": c.sendall(os.urandom(3000))
            if self.mode == "http": c.sendall(b"HTTP/1.1 400 Bad Request\r\n\r\n")
            if (self.user, self.password) != (d["user"], d["password"]): will = None; c.sendall(b"\x20\x02\0\x05"); return
            c.sendall(b"\x20\x02\0\0")
            if self.mode == "huge": c.sendall(b"\x30\xff\xff\xff\x7f" + b"x" * 100000)
            if self.mode == "length": c.sendall(b"\x30\xff\xff\xff\xff\xff")
            if self.mode == "short": c.sendall(b"\x30\x01x")
            if self.mode == "flood":
                while True: c.sendall(b"\x30\x05\0\x03abc" * 1000)
            while True:
                first, b = self.packet(c); self.seen += b
                if first >> 4 == 3: self.publish(*text(0)[:1], b[text(0)[1]:], first & 1, first)
                elif first == 0x82:
                    at, n = 2, 0
                    while at < len(b): t, at = text(at); assert b[at] == 0; at += 1; n += 1; self.subs.append((t, c))
                    c.sendall(bytes([0x90, 2 + n]) + b[:2] + b"\0" * n)
                    for t, p in list(self.kept.items()): self.pass_on(t, p, 1)
                elif first == 0xc0:
                    self.pings += 1
                    if self.mode != "no pong": c.sendall(b"\xd0\0")
                elif first == 0xe0: clean = True
                else: Broker.odd.append(first)
        except (OSError, EOFError): pass
        finally:
            self.subs = [x for x in self.subs if x[1] is not c]
            if will and not clean: self.publish(will[0], will[1].encode(), 1, 0)
            if self.connects: self.ends.append("clean" if clean else "lost")
            c.close()
    def publish(self, topic, payload, keep=0, first=0x31):
        if keep: self.kept.pop(topic, 0)
        if keep and payload: self.kept[topic] = payload
        self.got.append((topic, payload, first))
        self.pass_on(topic, payload, 0)
    def pass_on(self, topic, payload, kept):
        for f, c in list(self.subs):
            if f == topic or f.endswith("/+") and topic.rpartition("/")[0] == f[:-2]:
                b = len(topic).to_bytes(2, "big") + topic.encode() + payload; n = len(b)
                try: c.sendall(bytes([0x30 | kept]) + (bytes([n]) if n < 128 else bytes([n % 128 | 128, n // 128])) + b)
                except OSError: pass
    def drop(self):
        for c in self.socks:
            try: c.shutdown(socket.SHUT_RDWR)
            except OSError: pass
        self.socks = []
    def end(self):
        try: self.s.shutdown(socket.SHUT_RDWR)      # or Linux lets one more in, as accept() still waits
        except OSError: pass
        self.s.close(); self.drop()

if __name__ == "__main__":
    file, b = sys.argv[1], Broker(int(os.environ.get("PORT", 0)), os.environ.get("HOST", "127.0.0.1"), os.environ.get("MQTT_USER"), os.environ.get("MQTT_PASSWORD"), cert=sys.argv[2:4] or None)
    with open(file + ".port", "w") as f: f.write(str(b.port))
    told = 0
    while True:
        while told < len(b.got):
            topic, payload, _ = b.got[told]; told += 1
            with open(file, "a", encoding="utf-8") as f: f.write("%s %s\n" % (topic, payload.decode("utf-8", "replace").replace("\n", " ")))
        if os.path.exists(file + ".do"):
            time.sleep(0.2)
            end, text = open(file + ".do", encoding="utf-8").read().strip().split(" ", 1); os.remove(file + ".do")
            b.publish(next(t for t in b.kept if t.endswith("/status") and t.startswith("photoframe/"))[:-6] + end, text.encode(), 0, 0x30)
        time.sleep(0.1)
