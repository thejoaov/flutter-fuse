package com.fuse.fuse_widgets;

import android.app.AlarmManager;
import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.concurrent.CopyOnWriteArrayList;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Data that the app shares with the widgets, saved with {@code FuseWidgetData} in Dart.
 *
 * <p>In a Glance composition, read it with {@code fuseWidgetData(name)} instead of {@link #read}, so
 * the widget follows the changes.
 */
public final class FuseWidgetData {
  /** Changes the data in place. */
  public interface Change {
    void apply(@NonNull JSONObject data) throws JSONException;
  }

  /** Hears about the data of every name. */
  interface Listener {
    void onData(String name);

    void onAction(String name);
  }

  /** Ten minutes, the shortest window Android 12 keeps for apps without exact alarms. */
  private static final long WINDOW = 10 * 60 * 1000;

  /** The app and its widgets share one process, so one lock covers every write. */
  private static final Object LOCK = new Object();

  private static final List<Listener> LISTENERS = new CopyOnWriteArrayList<>();

  /** Keeps taps of the same millisecond in order. */
  private static long lastStamp;

  private final Context context;
  private final String name;

  /** Refers to the data called {@code name} in the Fuse config. */
  public FuseWidgetData(@NonNull Context context, @NonNull String name) {
    this.context = context.getApplicationContext();
    this.name = name;
  }

  /** Returns a copy of the current data, or null before the first update and after a clear. */
  @Nullable
  public JSONObject read() {
    synchronized (LOCK) {
      JSONObject saved = load(file());
      if (saved == null) return null;
      try {
        JSONArray entries = saved.getJSONArray("entries");
        // Alarms do not survive a restart of the device, and the widgets read again after it.
        schedule(entries);
        return entries.getJSONObject(current(entries)).getJSONObject("data");
      } catch (JSONException error) {
        return null;
      }
    }
  }

  /**
   * Changes the current data and reloads the widgets that read it, for example to show the result of
   * a tap before the app opens. The next update from the app replaces it.
   *
   * @return false when there is no data to change.
   */
  public boolean change(@NonNull Change change) {
    synchronized (LOCK) {
      JSONObject saved = load(file());
      if (saved == null) return false;
      try {
        JSONArray entries = saved.getJSONArray("entries");
        change.apply(entries.getJSONObject(current(entries)).getJSONObject("data"));
        save(file(), saved);
      } catch (JSONException error) {
        throw new IllegalArgumentException("fuse_widgets: could not change " + name, error);
      }
    }
    reload();
    return true;
  }

  /** Sends an action without values. See {@link #send(String, Map)}. */
  public boolean send(@NonNull String action) {
    return send(action, Collections.emptyMap());
  }

  /**
   * Keeps an action until the app handles it. The app gets it at once when it runs, or when it opens.
   *
   * @param values what JSON can hold.
   * @return false when there is no data, because nobody is signed in to act on it.
   */
  public boolean send(@NonNull String action, @NonNull Map<String, ?> values) {
    synchronized (LOCK) {
      JSONObject saved = load(file());
      if (saved == null) return false;
      String id = UUID.randomUUID().toString();
      long time = System.currentTimeMillis();
      lastStamp = Math.max(time * 1000, lastStamp + 1);
      try {
        save(
            new File(actions(), String.format(Locale.ROOT, "%018d-%s.json", lastStamp, id)),
            new JSONObject()
                .put("id", id)
                .put("name", action)
                .put("time", time)
                .put("session", saved.getString("session"))
                .put("values", new JSONObject(values)));
      } catch (JSONException error) {
        throw new IllegalArgumentException("fuse_widgets: could not send " + action, error);
      }
    }
    for (Listener listener : LISTENERS) listener.onAction(name);
    return true;
  }

  /**
   * Calls {@code onChange} after each change, on any thread, until the returned function runs.
   */
  @NonNull
  public Runnable observe(@NonNull Runnable onChange) {
    Listener listener =
        new Listener() {
          @Override
          public void onData(String changed) {
            if (changed.equals(name)) onChange.run();
          }

          @Override
          public void onAction(String changed) {}
        };
    LISTENERS.add(listener);
    return () -> LISTENERS.remove(listener);
  }

  static void addListener(Listener listener) {
    LISTENERS.add(listener);
  }

  static void removeListener(Listener listener) {
    LISTENERS.remove(listener);
  }

  /** Whether the Fuse config has a widget that reads this data. */
  boolean isRead() {
    return !WidgetInfo.reading(context, name).isEmpty();
  }

  /** Replaces the data. {@code entries} start at their {@code from}, in order. */
  void update(String entries) {
    synchronized (LOCK) {
      JSONObject saved = load(file());
      String session = saved == null ? "" : saved.optString("session");
      if (session.isEmpty()) session = UUID.randomUUID().toString();
      try {
        JSONArray list = new JSONArray(entries);
        save(file(), new JSONObject().put("session", session).put("entries", list));
        schedule(list);
      } catch (JSONException error) {
        throw new IllegalArgumentException(error);
      }
    }
    reload();
  }

  /** Removes the data and the actions of its session. */
  void clear() {
    synchronized (LOCK) {
      file().delete();
      for (File action : pending()) action.delete();
      alarms().cancel(refresh());
    }
    reload();
  }

  /** The oldest action that waits, as JSON. */
  @Nullable
  String next() {
    synchronized (LOCK) {
      JSONObject saved = load(file());
      for (File file : pending()) {
        JSONObject action = load(file);
        if (action != null
            && saved != null
            && Objects.equals(action.optString("session"), saved.optString("session"))) {
          return action.toString();
        }
        file.delete();
      }
      return null;
    }
  }

  void remove(String id) {
    synchronized (LOCK) {
      for (File file : pending()) {
        if (file.getName().endsWith(id + ".json")) file.delete();
      }
    }
  }

  /** Asks every widget that reads this data to draw again. */
  void reload() {
    for (Listener listener : LISTENERS) listener.onData(name);
    AppWidgetManager manager = AppWidgetManager.getInstance(context);
    for (ComponentName receiver : WidgetInfo.reading(context, name)) {
      int[] ids = manager.getAppWidgetIds(receiver);
      if (ids.length == 0) continue;
      context.sendBroadcast(
          new Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE)
              .setComponent(receiver)
              .putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids));
    }
  }

  /** The last entry that has started. The first one always has. */
  private static int current(JSONArray entries) throws JSONException {
    int current = 0;
    for (int i = 1; i < entries.length(); i++) {
      if (entries.getJSONObject(i).getLong("from") <= System.currentTimeMillis()) current = i;
    }
    return current;
  }

  /** Asks for a reload when the next entry starts. Android can delay it to save battery. */
  private void schedule(JSONArray entries) throws JSONException {
    PendingIntent refresh = refresh();
    for (int i = 0; i < entries.length(); i++) {
      long from = entries.getJSONObject(i).getLong("from");
      if (from > System.currentTimeMillis()) {
        alarms().setWindow(AlarmManager.RTC, from, WINDOW, refresh);
        return;
      }
    }
    alarms().cancel(refresh);
  }

  private AlarmManager alarms() {
    return (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
  }

  private PendingIntent refresh() {
    return PendingIntent.getBroadcast(
        context,
        0,
        new Intent(context, FuseWidgetDataReceiver.class)
            .setData(Uri.fromParts("fuse-widget-data", name, null)),
        PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
  }

  /** The data can be personal, so it stays out of backups. */
  private File folder() {
    return new File(context.getNoBackupFilesDir(), "fuse_widgets_data/" + name);
  }

  private File file() {
    return new File(folder(), "data.json");
  }

  private File actions() {
    return new File(folder(), "actions");
  }

  /** The files of the actions, oldest first. */
  private File[] pending() {
    File[] files = actions().listFiles((directory, file) -> file.endsWith(".json"));
    if (files == null) return new File[0];
    Arrays.sort(files);
    return files;
  }

  /** Writes to a draft first, so nobody reads half a file. */
  private static void save(File file, JSONObject json) {
    File draft = new File(file.getPath() + ".draft");
    file.getParentFile().mkdirs();
    try (FileOutputStream output = new FileOutputStream(draft)) {
      output.write(json.toString().getBytes(StandardCharsets.UTF_8));
      output.getFD().sync();
    } catch (IOException error) {
      throw new IllegalStateException("fuse_widgets: could not save " + file, error);
    }
    if (!draft.renameTo(file)) {
      throw new IllegalStateException("fuse_widgets: could not save " + file);
    }
  }

  @Nullable
  static JSONObject load(File file) {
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
