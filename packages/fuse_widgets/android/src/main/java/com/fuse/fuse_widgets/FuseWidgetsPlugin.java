package com.fuse.fuse_widgets;

import android.appwidget.AppWidgetManager;
import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.util.SizeF;
import androidx.annotation.NonNull;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** Tells Dart what to draw, redraws the widgets and carries their data and actions. */
public final class FuseWidgetsPlugin
    implements FlutterPlugin, MethodChannel.MethodCallHandler, FuseWidgetData.Listener {
  /** Sharper images cost memory the launcher does not have to spare. */
  private static final float MAX_PIXEL_RATIO = 3;

  private Context context;
  private MethodChannel channel;

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    context = binding.getApplicationContext();
    channel = new MethodChannel(binding.getBinaryMessenger(), "fuse_widgets");
    channel.setMethodCallHandler(this);
    FuseWidgetData.addListener(this);
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    FuseWidgetData.removeListener(this);
    channel.setMethodCallHandler(null);
  }

  @Override
  public void onData(String name) {}

  /** Taps arrive on the threads of the widgets. */
  @Override
  public void onAction(String name) {
    new Handler(Looper.getMainLooper()).post(() -> channel.invokeMethod("action", name));
  }

  @Override
  public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
    if (call.arguments instanceof Map) {
      onDataCall(call, result);
      return;
    }
    WidgetInfo widget = WidgetInfo.named(context, (String) call.arguments);
    switch (call.method) {
      case "describe":
        result.success(widget == null ? null : describe(widget));
        break;
      case "reload":
        if (widget != null) FuseWidgetProvider.redraw(context, widget.receiver);
        result.success(null);
        break;
      default:
        result.notImplemented();
    }
  }

  private void onDataCall(MethodCall call, MethodChannel.Result result) {
    FuseWidgetData data = new FuseWidgetData(context, call.<String>argument("name"));
    if (!data.isRead()) {
      result.success(null);
      return;
    }
    switch (call.method) {
      case "updateData":
        data.update(call.argument("entries"));
        result.success(null);
        break;
      case "clearData":
        data.clear();
        result.success(null);
        break;
      case "nextAction":
        result.success(data.next());
        break;
      case "removeAction":
        data.remove(call.argument("id"));
        result.success(null);
        break;
      default:
        result.notImplemented();
    }
  }

  private Map<String, Object> describe(WidgetInfo widget) {
    Map<String, Object> host = new HashMap<>();
    float density = context.getResources().getDisplayMetrics().density;
    host.put("folder", widget.folder(context).getPath());
    host.put("pixelRatio", (double) Math.min(density, MAX_PIXEL_RATIO));
    host.put("targets", targets(widget));
    return host;
  }

  /** The widgets on the home screen, plus a typical one for each unused size. */
  private List<Map<String, Object>> targets(WidgetInfo widget) {
    List<Map<String, Object>> targets = new ArrayList<>();
    List<String> used = new ArrayList<>();
    AppWidgetManager manager = AppWidgetManager.getInstance(context);
    for (int id : manager.getAppWidgetIds(widget.receiver)) {
      SizeF size = FuseWidgetProvider.size(context, manager, id);
      if (size == null) continue;
      Map<String, Object> target = target(closest(widget.sizes, size), size);
      used.add((String) target.get("size"));
      if (!targets.contains(target)) targets.add(target);
    }
    for (String name : widget.sizes) {
      if (!used.contains(name)) targets.add(target(name, typical(name)));
    }
    return targets;
  }

  private static Map<String, Object> target(String name, SizeF size) {
    Map<String, Object> target = new HashMap<>();
    target.put("size", name);
    target.put("width", (double) size.getWidth());
    target.put("height", (double) size.getHeight());
    return target;
  }

  /** The largest layout that fits, or the first one. Four cells start at 250dp. */
  private static String closest(String[] sizes, SizeF size) {
    List<String> names = Arrays.asList(sizes);
    boolean wide = size.getWidth() >= 250;
    if (wide && size.getHeight() >= 250 && names.contains("large")) return "large";
    if (wide && names.contains("medium")) return "medium";
    return names.contains("small") ? "small" : sizes[0];
  }

  private static SizeF typical(String name) {
    switch (name) {
      case "medium":
        return new SizeF(350, 170);
      case "large":
        return new SizeF(350, 370);
      default:
        return new SizeF(170, 170);
    }
  }
}
