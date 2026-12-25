package org.immichframe.app;

import android.content.Context;
import java.io.InputStream;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.security.cert.CertificateException;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import javax.net.ssl.X509TrustManager;

/** Android before 7.1 does not know Let's Encrypt's root certificate, so the app brings
    it.  Everything the system trusts stays trusted, everything else stays refused. */
final class Certs {
    /** null: the system's own certificates then */
    static X509TrustManager withLetsEncrypt(Context c) {
        try (InputStream in = c.getResources().openRawResource(R.raw.isrg_root_x1)) {
            KeyStore own = KeyStore.getInstance(KeyStore.getDefaultType());
            own.load(null, null);
            own.setCertificateEntry("isrg", CertificateFactory.getInstance("X.509").generateCertificate(in));
            final X509TrustManager system = Identity.trust(null), extra = Identity.trust(own);
            return new X509TrustManager() {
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
            };
        } catch (GeneralSecurityException | java.io.IOException e) {
            return null;
        }
    }
}
