package com.fuse.live;

import android.app.AlarmManager;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import android.util.AtomicFile;
import androidx.core.app.NotificationCompat;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.Objects;
import java.util.UUID;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/** Channel and receiver both run on the application's main looper. */
final class LiveStore {
    static final String CARDS = "fuse.live.cards";
    static final String ALERTS = "fuse.live.alerts";
    static final int CARD = 1, ALERT = 2;
    static final class Conflict extends Exception {}
    private final Context context;
    private final NotificationManager notifications;
    private final AlarmManager alarms;

    LiveStore(Context context) {
        this.context = context;
        notifications = context.getSystemService(NotificationManager.class);
        alarms = context.getSystemService(AlarmManager.class);
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationChannel cards = new NotificationChannel(CARDS, "Live activities",
                    NotificationManager.IMPORTANCE_LOW);
            cards.setSound(null, null);
            notifications.createNotificationChannel(cards);
            notifications.createNotificationChannel(new NotificationChannel(ALERTS, "Timer alerts",
                    NotificationManager.IMPORTANCE_DEFAULT));
        }
    }

    private boolean enabled(String channel) {
        return notifications.areNotificationsEnabled() && (Build.VERSION.SDK_INT < 26 ||
                notifications.getNotificationChannel(channel).getImportance() != NotificationManager.IMPORTANCE_NONE);
    }

    private AtomicFile file(String id) {
        if (!id.matches("[a-zA-Z0-9_-]{1,100}")) throw new IllegalArgumentException("Invalid session");
        return new AtomicFile(new File(context.getNoBackupFilesDir(), "fuse.live." + id));
    }

    private JSONObject read(String id) throws Exception {
        AtomicFile source = file(id);
        try {
            return new JSONObject(new String(source.readFully(), StandardCharsets.UTF_8));
        } catch (java.io.FileNotFoundException absent) {
            return null;
        }
    }

    private void write(JSONObject state) throws Exception {
        AtomicFile target = file(state.getString("id"));
        FileOutputStream stream = target.startWrite();
        try {
            stream.write(state.toString().getBytes(StandardCharsets.UTF_8));
            target.finishWrite(stream);
        } catch (IOException error) {
            target.failWrite(stream);
            throw error;
        }
    }

    static long hideAt(JSONObject state) {
        return !state.has("idle") ? Long.MAX_VALUE :
                Math.max(state.optLong("last"), state.optLong("deadline")) + state.optLong("idle");
    }

    private static boolean visible(JSONObject state) {
        return state.optBoolean("visible") && !state.optBoolean("dismissed")
                && hideAt(state) > System.currentTimeMillis();
    }

    JSONObject call(String method, JSONObject args) throws Exception {
        if ("availability".equals(method)) {
            return new JSONObject().put("cards", enabled(CARDS)).put("alerts", enabled(ALERTS))
                    .put("actions", enabled(CARDS)).put("promotion", enabled(CARDS) &&
                            Build.VERSION.SDK_INT >= 36 && notifications.canPostPromotedNotifications());
        }
        String id = args.getString("id");
        JSONObject old = read(id);
        String tag = "fuse.live." + id;
        switch (method) {
            case "read":
                if (old == null) return new JSONObject();
                boolean posted = false;
                for (android.service.notification.StatusBarNotification n : notifications.getActiveNotifications()) {
                    if (tag.equals(n.getTag()) && n.getId() == CARD) posted = true;
                }
                return old.put("presented", posted).put("inactive", hideAt(old) <= System.currentTimeMillis());
            case "end":
                file(id).delete();
                cancel(id);
                notifications.cancel(tag, CARD);
                return new JSONObject();
            case "save":
                if (!Objects.equals(args.optString("expected", null), old == null ? null : old.getString("revision"))) {
                    throw new Conflict();
                }
                args.remove("expected");
                args.put("dismissed", old != null && old.optBoolean("dismissed"));
                args.put("revision", UUID.randomUUID().toString());
                publish(args);
                return args.put("inactive", hideAt(args) <= System.currentTimeMillis());
            default: throw new IllegalArgumentException(method);
        }
    }

    private PendingIntent alarm(String id, String kind) {
        Intent intent = new Intent(context, LiveReceiver.class)
                .setData(new Uri.Builder().scheme("fuselive").authority(kind).appendPath(id).build());
        return PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_IMMUTABLE);
    }

    private void cancel(String id) {
        alarms.cancel(alarm(id, "deadline"));
        alarms.cancel(alarm(id, "hide"));
        notifications.cancel("fuse.live." + id, ALERT);
    }

    private void publish(JSONObject state) throws Exception {
        String id = state.getString("id");
        boolean show = visible(state) && enabled(CARDS);
        state.put("presented", show);
        write(state);
        cancel(id);
        long deadline = state.optLong("deadline");
        if (deadline > System.currentTimeMillis() && (show || state.has("reminder"))) {
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, deadline, alarm(id, "deadline"));
        }
        if (Build.VERSION.SDK_INT < 26 && show && state.has("idle")) {
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, hideAt(state), alarm(id, "hide"));
        }
        render(state);
    }

    private void render(JSONObject state) throws Exception {
        String tag = "fuse.live." + state.getString("id");
        if (visible(state) && enabled(CARDS)) {
            notifications.notify(tag, CARD, Presentation.build(context, state));
        } else {
            notifications.cancel(tag, CARD);
        }
    }

    void receive(Intent intent) throws Exception {
        Uri uri = intent.getData();
        String id = uri.getPathSegments().get(0);
        JSONObject state = read(id);
        if (state == null) return;
        String kind = uri.getAuthority();
        if ("hide".equals(kind)) {
            if (!visible(state)) notifications.cancel("fuse.live." + id, CARD);
            return;
        }
        if ("deadline".equals(kind)) {
            // Re-read the current deadline. A late broadcast cannot fire a replacement early.
            long end = state.optLong("deadline");
            if (end == 0 || end > System.currentTimeMillis() || state.optBoolean("fired")) return;
            state.put("fired", true);
            write(state);
            if (state.has("reminder") && enabled(ALERTS) &&
                    !FuseLiveActivitiesPlugin.foreground()) {
                notifications.notify("fuse.live." + id, ALERT,
                        new NotificationCompat.Builder(context, ALERTS)
                        .setSmallIcon(R.drawable.fuse_live_icon)
                        .setContentTitle(state.getString("reminder"))
                        .setContentIntent(Presentation.open(context, state)).setAutoCancel(true).build());
            }
            render(state);
            return;
        }
        if (!state.getString("revision").equals(uri.getPathSegments().get(1))) return;
        if ("dismiss".equals(kind)) {
            state.put("dismissed", true).put("presented", false).put("revision", UUID.randomUUID().toString());
            write(state);
        } else if ("action".equals(kind) && apply(state, uri.getLastPathSegment(), System.currentTimeMillis())) {
            publish(state);
        }
    }

    static boolean apply(JSONObject state, String action, long now) throws JSONException {
        long end = state.optLong("deadline");
        if (end <= now || !state.optBoolean("presented") || !visible(state)) return false;
        JSONArray actions = state.getJSONArray("actions");
        for (int i = 0; i < actions.length(); i++) {
            JSONObject item = actions.getJSONObject(i);
            if (!item.getString("id").equals(action)) continue;
            long delta = item.getLong("delta");
            if (delta == 0) state.remove("deadline");
            else state.put("deadline", end + delta);
            state.put("last", now).put("action", action).put("revision", UUID.randomUUID().toString());
            return true;
        }
        return false;
    }
}
