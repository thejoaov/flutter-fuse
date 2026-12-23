package com.thejoaov.fuse_native;

import android.app.Activity;
import android.content.Context;
import android.content.ContextWrapper;
import androidx.annotation.Nullable;

/** The application context, with the activity that shows Flutter. */
public final class NativeContext extends ContextWrapper {
  @Nullable private Activity activity;

  NativeContext(Context application) {
    super(application);
  }

  /** The current activity, or null while the app has none on screen. */
  @Nullable
  public Activity getActivity() {
    return activity;
  }

  void setActivity(@Nullable Activity activity) {
    this.activity = activity;
  }
}
