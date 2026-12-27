package com.fuse.live;

import android.app.Activity;
import android.app.Application;
import android.os.Bundle;
import android.os.Build;
import android.content.pm.PackageManager;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.PluginRegistry;
import java.util.WeakHashMap;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodChannel;
import org.json.JSONObject;

public final class FuseLiveActivitiesPlugin implements FlutterPlugin, ActivityAware,
        PluginRegistry.RequestPermissionsResultListener {
    private static final int REQUEST = 49531;
    private ActivityPluginBinding host;
    private MethodChannel.Result pending;
    private LiveStore store;

    @Override public void onAttachedToActivity(ActivityPluginBinding activity) {
        host = activity;
        host.addRequestPermissionsResultListener(this);
    }

    @Override public void onDetachedFromActivityForConfigChanges() {
        if (host != null) host.removeRequestPermissionsResultListener(this);
        host = null;
    }

    @Override public void onReattachedToActivityForConfigChanges(ActivityPluginBinding activity) {
        onAttachedToActivity(activity);
    }

    @Override public void onDetachedFromActivity() {
        onDetachedFromActivityForConfigChanges();
        if (pending != null) pending.error("detached", "Activity closed", null);
        pending = null;
    }

    @Override public boolean onRequestPermissionsResult(int code, String[] permissions, int[] results) {
        if (code != REQUEST || pending == null) return false;
        MethodChannel.Result result = pending;
        pending = null;
        try {
            result.success(store.call("availability", new JSONObject()).toString());
        } catch (Exception error) {
            result.error("activity", error.toString(), null);
        }
        return true;
    }

    private MethodChannel channel;
    private static final WeakHashMap<Activity, Boolean> resumed = new WeakHashMap<>();
    static boolean foreground() { return !resumed.isEmpty(); }

    private static final Application.ActivityLifecycleCallbacks lifecycle = new Application.ActivityLifecycleCallbacks() {
        public void onActivityResumed(Activity activity) { resumed.put(activity, true); }
        public void onActivityPaused(Activity activity) { resumed.remove(activity); }
        public void onActivityCreated(Activity activity, Bundle state) {}
        public void onActivityStarted(Activity activity) {}
        public void onActivityStopped(Activity activity) {}
        public void onActivitySaveInstanceState(Activity activity, Bundle state) {}
        public void onActivityDestroyed(Activity activity) { resumed.remove(activity); }
    };
    private static boolean registered;


    @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
        if (!registered) {
            ((Application) binding.getApplicationContext()).registerActivityLifecycleCallbacks(lifecycle);
            registered = true;
        }
        store = new LiveStore(binding.getApplicationContext());
        channel = new MethodChannel(binding.getBinaryMessenger(), "fuse_live_activities");
        channel.setMethodCallHandler((call, result) -> {
            try {
                String method = call.method;
                if (method.equals("requestNotifications")) {
                    String permission = "android.permission.POST_NOTIFICATIONS";
                    if (Build.VERSION.SDK_INT >= 33 && binding.getApplicationContext().checkSelfPermission(permission)
                            != PackageManager.PERMISSION_GRANTED) {
                        if (host == null || pending != null) {
                            result.error("activity", "Need a resumed activity and no pending request", null);
                            return;
                        }
                        pending = result;
                        host.getActivity().requestPermissions(new String[]{permission}, REQUEST);
                        return;
                    }
                    method = "availability";
                }
                result.success(store.call(method, new JSONObject((String) call.arguments)).toString());
            } catch (LiveStore.Conflict error) {
                result.error("conflict", "Read the current checkpoint before saving.", null);
            } catch (Exception error) {
                result.error("activity", error.toString(), null);
            }
        });
    }

    @Override public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
    }
}
