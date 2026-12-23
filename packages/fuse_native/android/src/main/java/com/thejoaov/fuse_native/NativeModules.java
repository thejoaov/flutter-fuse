package com.thejoaov.fuse_native;

import androidx.annotation.NonNull;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.platform.PlatformViewRegistry;

/** The modules and views of an app. Fuse generates the implementation. */
public interface NativeModules {
  void attach(
      @NonNull NativeContext context,
      @NonNull BinaryMessenger messenger,
      @NonNull PlatformViewRegistry views);

  void detach();
}
