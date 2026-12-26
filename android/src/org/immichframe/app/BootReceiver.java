package org.immichframe.app;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

public class BootReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context c, Intent i) {
        if (Intent.ACTION_BOOT_COMPLETED.equals(i.getAction()) && Keeper.canOpenItself() && !Keeper.isHome(c)) {
            if (Keeper.awayUntil(c) == 0)
                c.startActivity(Keeper.frame(c));
            else
                Keeper.openIn(c, 0);            /* once it is over */
        }
    }
}
