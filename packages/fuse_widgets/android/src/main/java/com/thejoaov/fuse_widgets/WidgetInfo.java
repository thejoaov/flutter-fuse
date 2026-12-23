package com.thejoaov.fuse_widgets;

import android.content.ComponentName;
import android.content.Context;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.os.Bundle;
import java.io.File;

/** A widget as the prebuild declared it in the manifest. */
final class WidgetInfo {
  final ComponentName receiver;
  final String name;
  final String[] sizes;
  final CharSequence title;
  final String placeholder;

  /** Whether the Fuse config has a sample for the widget picker. */
  final boolean hasPreview;

  private WidgetInfo(Context context, ActivityInfo info) {
    Bundle data = info.metaData;
    receiver = new ComponentName(context, info.name);
    name = data.getString("fuse_widgets.name");
    sizes = data.getString("fuse_widgets.sizes", "small").split(",");
    title = info.loadLabel(context.getPackageManager());
    placeholder =
        data.getString("fuse_widgets.placeholder", "Open the app to see this widget.");
    hasPreview = data.getBoolean("fuse_widgets.preview");
  }

  /** Returns the widget called {@code name}, or null when Android has none. */
  static WidgetInfo named(Context context, String name) {
    try {
      PackageInfo app =
          context
              .getPackageManager()
              .getPackageInfo(
                  context.getPackageName(),
                  PackageManager.GET_RECEIVERS | PackageManager.GET_META_DATA);
      if (app.receivers == null) return null;
      for (ActivityInfo info : app.receivers) {
        if (info.metaData != null && name.equals(info.metaData.getString("fuse_widgets.name"))) {
          return new WidgetInfo(context, info);
        }
      }
      return null;
    } catch (PackageManager.NameNotFoundException error) {
      throw new IllegalStateException(error);
    }
  }

  static WidgetInfo of(Context context, ComponentName receiver) {
    try {
      return new WidgetInfo(
          context,
          context.getPackageManager().getReceiverInfo(receiver, PackageManager.GET_META_DATA));
    } catch (PackageManager.NameNotFoundException error) {
      throw new IllegalStateException(error);
    }
  }

  /** Drawings can hold personal data, so they stay out of backups. */
  File folder(Context context) {
    return new File(context.getNoBackupFilesDir(), "fuse_widgets/" + name);
  }
}
