package com.fuse.live;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.util.Log;

/** Receives immutable, explicit intents even in a cold application process. */
public final class LiveReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context context, Intent intent) {
        try {
            new LiveStore(context).receive(intent);
        } catch (Exception error) {
            Log.e("FuseLive", "Could not reconcile local activity", error);
        }
    }
}
