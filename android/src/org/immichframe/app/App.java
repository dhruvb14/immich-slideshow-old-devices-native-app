package org.immichframe.app;

import android.app.Application;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;

public class App extends Application {
    Store store;

    @Override public void onCreate() {
        super.onCreate();
        Handler main = new Handler(Looper.getMainLooper());
        if (Build.VERSION.SDK_INT < 24)
            Store.ssl = Certs.withLetsEncrypt(this);
        store = new Store(getFilesDir(), main::post);
        store.log("started");
        Keeper.watch(this);
    }
}
