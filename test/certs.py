"""Makes certificates for the tests, also such as no tool would.  Needs openssl for the keys."""
import hashlib, os, subprocess, time

def der(tag, *parts):
    b = b"".join(parts); n = len(b)
    return bytes([tag]) + (bytes([n]) if n < 128 else bytes([128 + (n.bit_length() + 7) // 8]) + n.to_bytes((n.bit_length() + 7) // 8, "big")) + b
def oid(s): return der(6, bytes.fromhex(s))
OIDS = {"CN": "550403", "O": "55040a", "OU": "55040b", "C": "550406", "L": "550407"}
SHA256 = {"rsa": der(0x30, oid("2a864886f70d01010b"), der(5)), "ec": der(0x30, oid("2a8648ce3d040302"))}

class Key:
    def __init__(self, folder, name, kind="rsa"):
        self.kind, self.file = kind, os.path.join(folder, name + ".key")
        how = ["genrsa", "-out", self.file, "2048"] if kind == "rsa" else ["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", self.file]
        subprocess.run(["openssl", *how], check=True, capture_output=True)
        self.public = subprocess.run(["openssl", "pkey", "-in", self.file, "-pubout", "-outform", "DER"], check=True, capture_output=True).stdout
    def sign(self, b): return subprocess.run(["openssl", "dgst", "-sha256", "-sign", self.file, "-binary"], input=b, check=True, capture_output=True).stdout

def name(all):          # [("CN", "text")], or (kind, bytes, tag)
    return der(0x30, *(der(0x31, der(0x30, oid(OIDS[k[0]]), der(k[2], k[1]) if len(k) > 2 else der(12, k[1].encode()))) for k in all))
def when(t):
    s = t if isinstance(t, str) else time.strftime("%Y%m%d%H%M%SZ", time.gmtime(t))
    return der(0x17, s[2:].encode()) if "1950" <= s[:4] < "2050" else der(0x18, s.encode())
def make(key, subject, names=(), start="20200101120000Z", end="20491231120000Z", by=None, authority=False, serial=1):
    """by: (key, subject) of who vouches for it; names: texts, or (tag, bytes)"""
    signer, issuer = by or (key, subject)
    more = [der(0x30, oid("551d13"), der(1, b"\xff"), der(4, der(0x30, der(1, b"\xff"))))] if authority else [der(0x30, oid("551d25"), der(4, der(0x30, oid("2b06010505070301"))))]
    if names: more.append(der(0x30, oid("551d11"), der(4, der(0x30, *(der(0x82, n.encode()) if isinstance(n, str) else der(*n) for n in names)))))
    tbs = der(0x30, der(0xa0, der(2, b"\2")), der(2, bytes([serial])), SHA256[signer.kind], name(issuer), der(0x30, when(start), when(end)), name(subject), key.public, der(0xa3, der(0x30, *more)))
    return der(0x30, tbs, SHA256[signer.kind], der(3, b"\0", signer.sign(tbs)))
def save(folder, file, cert):
    """as ssl.load_cert_chain takes it"""
    import base64
    p = os.path.join(folder, file + ".pem")
    with open(p, "w") as f: f.write("-----BEGIN CERTIFICATE-----\n" + base64.encodebytes(cert).decode() + "-----END CERTIFICATE-----\n")
    with open(p[:-3] + "der", "wb") as f: f.write(cert)
    return p
def print_of(cert): return hashlib.sha256(cert).hexdigest()
