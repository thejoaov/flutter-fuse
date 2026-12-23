package com.thejoaov.fuse_widgets;

import android.app.AlarmManager;
import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.appwidget.AppWidgetProviderInfo;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.res.Configuration;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.util.SizeF;
import android.view.View;
import android.widget.RemoteViews;
import androidx.annotation.RequiresApi;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/** Shows the images drawn by {@code FuseWidget}. The prebuild adds a subclass per widget. */
public abstract class FuseWidgetProvider extends AppWidgetProvider {
  private static final String REFRESH = "com.thejoaov.fuse_widgets.REFRESH";

  /** Ten minutes, the shortest window Android 12 keeps for apps without exact alarms. */
  private static final long WINDOW = 10 * 60 * 1000;

  static void redraw(Context context, ComponentName receiver) {
    AppWidgetManager manager = AppWidgetManager.getInstance(context);
    draw(context, manager, receiver, manager.getAppWidgetIds(receiver));
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
      preview(context, manager, receiver);
    }
  }

  /**
   * Shows the drawing in the widget picker instead of the sample of the Fuse config. Without a
   * drawing the sample comes back, so no data is left there after a sign-out.
   */
  @RequiresApi(Build.VERSION_CODES.VANILLA_ICE_CREAM)
  private static void preview(Context context, AppWidgetManager manager, ComponentName receiver) {
    WidgetInfo widget = WidgetInfo.of(context, receiver);
    File folder = widget.folder(context);
    JSONObject manifest = read(new File(folder, "manifest.json"));
    if (manifest == null || !widget.hasPreview) {
      manager.removeWidgetPreview(receiver, AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN);
      return;
    }
    RemoteViews views = new RemoteViews(context.getPackageName(), R.layout.fuse_widget);
    try {
      JSONObject entry = current(manifest.getJSONArray("entries"));
      show(views, manifest, folder, entry, named(entry.getJSONArray("images"), widget.sizes[0]));
    } catch (JSONException error) {
      throw new IllegalStateException(error);
    }
    // Android takes about two previews an hour and returns false for the rest. The last one stays.
    manager.setWidgetPreview(receiver, AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN, views);
  }

  @Override
  public void onReceive(Context context, Intent intent) {
    if (REFRESH.equals(intent.getAction())) {
      redraw(context, new ComponentName(context, getClass()));
    } else {
      super.onReceive(context, intent);
    }
  }

  @Override
  public void onUpdate(Context context, AppWidgetManager manager, int[] ids) {
    draw(context, manager, new ComponentName(context, getClass()), ids);
  }

  @Override
  public void onAppWidgetOptionsChanged(
      Context context, AppWidgetManager manager, int id, Bundle options) {
    onUpdate(context, manager, new int[] {id});
  }

  /** The widget's size in the current orientation, or null when it is not known yet. */
  static SizeF size(Context context, AppWidgetManager manager, int id) {
    Bundle options = manager.getAppWidgetOptions(id);
    boolean landscape =
        context.getResources().getConfiguration().orientation
            == Configuration.ORIENTATION_LANDSCAPE;
    int width =
        options.getInt(
            landscape
                ? AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH
                : AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH);
    int height =
        options.getInt(
            landscape
                ? AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT
                : AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT);
    return width > 0 && height > 0 ? new SizeF(width, height) : null;
  }

  private static void draw(
      Context context, AppWidgetManager manager, ComponentName receiver, int[] ids) {
    if (ids.length == 0) return;
    WidgetInfo widget = WidgetInfo.of(context, receiver);
    File folder = widget.folder(context);
    JSONObject manifest = read(new File(folder, "manifest.json"));
    for (int id : ids) {
      RemoteViews views = new RemoteViews(context.getPackageName(), R.layout.fuse_widget);
      views.setTextViewText(R.id.fuse_widget_title, widget.title);
      views.setTextViewText(R.id.fuse_widget_message, widget.placeholder);
      String url = null;
      if (manifest != null) {
        url = manifest.isNull("url") ? null : manifest.optString("url");
        try {
          JSONObject entry = current(manifest.getJSONArray("entries"));
          SizeF size = size(context, manager, id);
          show(views, manifest, folder, entry, closest(entry.getJSONArray("images"), size));
        } catch (JSONException error) {
          throw new IllegalStateException(error);
        }
      } else {
        clear(views);
      }
      PendingIntent open = open(context, url);
      if (open != null) views.setOnClickPendingIntent(android.R.id.background, open);
      manager.updateAppWidget(id, views);
    }
    if (manifest != null) schedule(context, receiver, manifest);
  }

  /**
   * Launchers apply the new views on top of the old ones, so everything {@link #show} sets has to
   * be undone here. Otherwise the widget keeps the last drawing.
   */
  private static void clear(RemoteViews views) {
    views.setViewVisibility(R.id.fuse_widget_placeholder, View.VISIBLE);
    views.setInt(R.id.fuse_widget_background_light, "setColorFilter", 0xFFFFFFFF);
    views.setInt(R.id.fuse_widget_background_dark, "setColorFilter", 0xFF1C1C1E);
    for (int target : new int[] {R.id.fuse_widget_light, R.id.fuse_widget_dark}) {
      views.setImageViewResource(target, 0);
      views.setContentDescription(target, null);
    }
  }

  private static void show(
      RemoteViews views, JSONObject manifest, File folder, JSONObject entry, JSONObject image)
      throws JSONException {
    JSONObject background = manifest.getJSONObject("background");
    String label = entry.isNull("label") ? null : entry.getString("label");
    views.setViewVisibility(R.id.fuse_widget_placeholder, View.GONE);
    // The layout for night mode shows the dark pair, so the launcher can switch by itself.
    views.setInt(
        R.id.fuse_widget_background_light, "setColorFilter", (int) background.getLong("light"));
    views.setInt(
        R.id.fuse_widget_background_dark, "setColorFilter", (int) background.getLong("dark"));
    int[] targets = {R.id.fuse_widget_light, R.id.fuse_widget_dark};
    String[] files = {image.getString("light"), image.getString("dark")};
    for (int i = 0; i < targets.length; i++) {
      views.setImageViewBitmap(
          targets[i], BitmapFactory.decodeFile(new File(folder, files[i]).getPath()));
      views.setContentDescription(targets[i], label);
    }
  }

  /** The last entry that has started. The first one always has. */
  private static JSONObject current(JSONArray entries) throws JSONException {
    JSONObject current = entries.getJSONObject(0);
    for (int i = 1; i < entries.length(); i++) {
      JSONObject entry = entries.getJSONObject(i);
      if (entry.getLong("from") <= System.currentTimeMillis()) current = entry;
    }
    return current;
  }

  private static JSONObject named(JSONArray images, String size) throws JSONException {
    for (int i = 0; i < images.length(); i++) {
      if (size.equals(images.getJSONObject(i).getString("size"))) return images.getJSONObject(i);
    }
    return images.getJSONObject(0);
  }

  private static JSONObject closest(JSONArray images, SizeF size) throws JSONException {
    JSONObject best = images.getJSONObject(0);
    if (size == null) return best;
    double distance = Double.MAX_VALUE;
    for (int i = 0; i < images.length(); i++) {
      JSONObject image = images.getJSONObject(i);
      double difference =
          Math.abs(image.getDouble("width") - size.getWidth())
              + Math.abs(image.getDouble("height") - size.getHeight());
      if (difference < distance) {
        best = image;
        distance = difference;
      }
    }
    return best;
  }

  /** Asks for a redraw when the next entry starts. Android can delay it to save battery. */
  private static void schedule(Context context, ComponentName receiver, JSONObject manifest) {
    JSONArray entries = manifest.optJSONArray("entries");
    PendingIntent refresh =
        PendingIntent.getBroadcast(
            context,
            0,
            new Intent(REFRESH).setComponent(receiver),
            PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    AlarmManager alarms = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
    alarms.cancel(refresh);
    for (int i = 0; entries != null && i < entries.length(); i++) {
      long from = entries.optJSONObject(i).optLong("from");
      if (from > System.currentTimeMillis()) {
        alarms.setWindow(AlarmManager.RTC, from, WINDOW, refresh);
        return;
      }
    }
  }

  private static PendingIntent open(Context context, String url) {
    Intent intent =
        url == null
            ? context.getPackageManager().getLaunchIntentForPackage(context.getPackageName())
            : new Intent(Intent.ACTION_VIEW, Uri.parse(url)).setPackage(context.getPackageName());
    if (intent == null) return null;
    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
    return PendingIntent.getActivity(
        context, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
  }

  private static JSONObject read(File file) {
    if (!file.exists()) return null;
    try (InputStream input = new FileInputStream(file)) {
      byte[] bytes = new byte[(int) file.length()];
      int length = 0;
      while (length < bytes.length) {
        int count = input.read(bytes, length, bytes.length - length);
        if (count < 0) break;
        length += count;
      }
      return new JSONObject(new String(bytes, 0, length, StandardCharsets.UTF_8));
    } catch (IOException | JSONException error) {
      return null;
    }
  }
}
