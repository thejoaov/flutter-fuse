package com.fuse.fuse_widgets;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;

/** Reloads the widgets when data scheduled with {@code later} starts. */
public final class FuseWidgetDataReceiver extends BroadcastReceiver {
  @Override
  public void onReceive(Context context, Intent intent) {
    Uri data = intent.getData();
    if (data == null) return;
    FuseWidgetData widget = new FuseWidgetData(context, data.getSchemeSpecificPart());
    widget.reload();
    // Schedules the entry after this one, even when no widget is on the home screen.
    widget.read();
  }
}
