package org.immichframe.app;

import android.content.Context;
import java.io.InputStream;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.security.cert.CertificateException;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import javax.net.ssl.*;

/** Android before 7.1 does not know Let's Encrypt's root certificate, so the app brings
    it.  Everything the system trusts stays trusted, everything else stays refused. */
final class Certs {
    static SSLSocketFactory withLetsEncrypt(Context c) {
        try (InputStream in = c.getResources().openRawResource(R.raw.isrg_root_x1)) {
            KeyStore own = KeyStore.getInstance(KeyStore.getDefaultType());
            own.load(null, null);
            own.setCertificateEntry("isrg", CertificateFactory.getInstance("X.509").generateCertificate(in));
            final X509TrustManager system = manager(null), extra = manager(own);
            SSLContext s = SSLContext.getInstance("TLS");
            s.init(null, new TrustManager[] {new X509TrustManager() {
                @Override public void checkClientTrusted(X509Certificate[] chain, String type) throws CertificateException {
                    system.checkClientTrusted(chain, type);
                }
                @Override public void checkServerTrusted(X509Certificate[] chain, String type) throws CertificateException {
                    try {
                        system.checkServerTrusted(chain, type);
                    } catch (CertificateException e) {
                        extra.checkServerTrusted(chain, type);
                    }
                }
                @Override public X509Certificate[] getAcceptedIssuers() { return system.getAcceptedIssuers(); }
            }}, null);
            return s.getSocketFactory();
        } catch (GeneralSecurityException | java.io.IOException e) {
            return null;        /* the system's own certificates then */
        }
    }

    private static X509TrustManager manager(KeyStore k) throws GeneralSecurityException {
        TrustManagerFactory f = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
        f.init(k);
        for (TrustManager m : f.getTrustManagers())
            if (m instanceof X509TrustManager)
                return (X509TrustManager) m;
        throw new GeneralSecurityException();
    }
}
