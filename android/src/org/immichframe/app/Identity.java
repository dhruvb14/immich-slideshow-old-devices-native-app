package org.immichframe.app;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.math.BigInteger;
import java.net.Socket;
import java.security.GeneralSecurityException;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.security.Principal;
import java.security.PrivateKey;
import java.security.SecureRandom;
import java.security.Signature;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.PKCS8EncodedKeySpec;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import javax.net.ssl.KeyManager;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLEngine;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;
import javax.net.ssl.TrustManager;
import javax.net.ssl.TrustManagerFactory;
import javax.net.ssl.X509ExtendedKeyManager;
import javax.net.ssl.X509TrustManager;

/** This device's own key and self-signed certificate, and TLS under a connection.  As
    src/Tls.m does for iOS.  Nothing of Android in here. */
final class Identity {
    final String key, cert;             /* as kept in the file: PKCS 8 and DER, in hex */
    final String pin;                   /* as curl --pinnedpubkey takes it */
    private final SSLContext context;

    /** Fails when they are no good. */
    Identity(String key, String cert) throws GeneralSecurityException {
        this.key = key;
        this.cert = cert;
        final PrivateKey k = KeyFactory.getInstance("EC").generatePrivate(new PKCS8EncodedKeySpec(bytes(key)));
        final X509Certificate c = (X509Certificate) CertificateFactory.getInstance("X.509").generateCertificate(new ByteArrayInputStream(bytes(cert)));
        /* the certificate has to be this key's */
        Signature s = Signature.getInstance("SHA256withECDSA");
        s.initSign(k);
        s.update((byte) 1);
        byte[] signed = s.sign();
        s.initVerify(c.getPublicKey());
        s.update((byte) 1);
        if (!s.verify(signed))
            throw new GeneralSecurityException("not a pair");
        pin = "sha256//" + base64(MessageDigest.getInstance("SHA-256").digest(c.getPublicKey().getEncoded()));
        context = SSLContext.getInstance("TLS");
        context.init(new KeyManager[] {new X509ExtendedKeyManager() {
            private String[] mine(String type) { return type.startsWith("EC") ? new String[] {"frame"} : null; }
            private String first(String type) { return type.startsWith("EC") ? "frame" : null; }
            @Override public String[] getServerAliases(String type, Principal[] by) { return mine(type); }
            @Override public String chooseServerAlias(String type, Principal[] by, Socket s) { return first(type); }
            @Override public String chooseEngineServerAlias(String type, Principal[] by, SSLEngine e) { return first(type); }
            @Override public String[] getClientAliases(String type, Principal[] by) { return null; }
            @Override public String chooseClientAlias(String[] types, Principal[] by, Socket s) { return null; }
            @Override public X509Certificate[] getCertificateChain(String alias) { return new X509Certificate[] {c}; }
            @Override public PrivateKey getPrivateKey(String alias) { return k; }
        }}, null, null);
        context.getServerSessionContext().setSessionCacheSize(8);       /* the default keeps thousands */
        context.getServerSessionContext().setSessionTimeout(600);
    }

    static Identity fresh() throws GeneralSecurityException {
        KeyPairGenerator g = KeyPairGenerator.getInstance("EC");
        g.initialize(new ECGenParameterSpec("secp256r1"), new SecureRandom());
        KeyPair p = g.generateKeyPair();
        return new Identity(hex(p.getPrivate().getEncoded()), hex(certificate(p)));
    }

    /** A server's side of a connection; closing it leaves the socket open.  What is no TLS
        1.2 or newer, such as plain HTTP, fails here. */
    SSLSocket server(Socket s, String peer) throws java.io.IOException {
        SSLSocket t = (SSLSocket) context.getSocketFactory().createSocket(s, peer, s.getPort(), false);
        t.setUseClientMode(false);
        t.setEnabledProtocols(only(t.getSupportedProtocols(), "TLSv1\\.[23]"));
        t.setEnabledCipherSuites(only(t.getSupportedCipherSuites(), "TLS_ECDHE_ECDSA_WITH_AES_.*_GCM_.*|TLS_(AES|CHACHA20)_.*"));
        t.startHandshake();
        return t;
    }

    static String[] only(String[] all, String good) {
        List<String> a = new ArrayList<>();
        for (String s : all)
            if (s.matches(good))
                a.add(s);
        return a.toArray(new String[0]);
    }

    /* ---- the certificate ---- */

    private static byte[] der(int tag, byte[]... parts) {
        ByteArrayOutputStream in = new ByteArrayOutputStream(), out = new ByteArrayOutputStream();
        for (byte[] p : parts)
            in.write(p, 0, p.length);
        int n = in.size();
        out.write(tag);
        if (n > 255) { out.write(0x82); out.write(n >> 8); }
        else if (n > 127) out.write(0x81);
        out.write(n);
        out.write(in.toByteArray(), 0, n);
        return out.toByteArray();
    }

    private static byte[] ascii(String s) { return s.getBytes(java.nio.charset.Charset.forName("US-ASCII")); }

    private static byte[] certificate(KeyPair p) throws GeneralSecurityException {
        byte[] kind = der(0x30, bytes("06082a8648ce3d040302")), zero = {0}, pub = p.getPublic().getEncoded();        /* ECDSA with SHA-256 */
        byte[] name = der(0x30, der(0x31, der(0x30, bytes("0603550403"), der(12, ascii("photo-frame")))));
        byte[] serial = Arrays.copyOf(MessageDigest.getInstance("SHA-256").digest(pub), 16);
        serial[0] = (byte) (serial[0] & 0x3f | 0x40);           /* positive, and no zero in front */
        /* for as long as can be: the clock of an old device is often wrong */
        byte[] time = der(0x30, der(23, ascii("000101000000Z")), der(23, ascii("491231235959Z")));
        byte[] alt = der(0x30, bytes("0603551d11"), der(4, der(0x30, der(0x82, ascii("photo-frame")))));
        byte[] body = der(0x30, der(0xa0, bytes("020102")), der(2, serial), kind, name, time, name, pub, der(0xa3, der(0x30, alt)));
        Signature s = Signature.getInstance("SHA256withECDSA");
        s.initSign(p.getPrivate());
        s.update(body);
        return der(0x30, body, kind, der(3, zero, s.sign()));
    }

    /* ---- text: Android has java.util.Base64 only since 8 ---- */

    private static String hex(byte[] b) { return String.format("%0" + b.length * 2 + "x", new BigInteger(1, b)); }

    private static byte[] bytes(String hex) throws GeneralSecurityException {
        if (!hex.matches("([0-9a-f]{2})+"))
            throw new GeneralSecurityException("no key");
        byte[] b = new byte[hex.length() / 2];
        for (int i = 0; i < b.length; i++)
            b[i] = (byte) Integer.parseInt(hex.substring(2 * i, 2 * i + 2), 16);
        return b;
    }

    /** Who is trusted: these, or null for those of the system. */
    static X509TrustManager trust(KeyStore k) throws GeneralSecurityException {
        TrustManagerFactory f = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
        f.init(k);
        for (TrustManager m : f.getTrustManagers())
            if (m instanceof X509TrustManager)
                return (X509TrustManager) m;
        throw new GeneralSecurityException();
    }

    /** It remembers no connection, so that a certificate is judged each time. */
    static SSLSocketFactory asking(X509TrustManager m) throws GeneralSecurityException {
        SSLContext s = SSLContext.getInstance("TLS");
        s.init(null, new TrustManager[] {m}, null);
        return s.getSocketFactory();
    }

    static String base64(byte[] b) {
        String letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        StringBuilder s = new StringBuilder();
        for (int i = 0; i < b.length; i += 3) {
            int n = (b[i] & 255) << 16 | (i + 1 < b.length ? (b[i + 1] & 255) << 8 : 0) | (i + 2 < b.length ? b[i + 2] & 255 : 0);
            for (int j = 0; j < 4; j++)
                s.append(j > b.length - i ? '=' : letters.charAt(n >> 18 - 6 * j & 63));
        }
        return s.toString();
    }
}
