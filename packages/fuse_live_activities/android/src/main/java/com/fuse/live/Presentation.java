package com.fuse.live;

import android.app.Notification;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.SystemClock;
import android.widget.RemoteViews;
import androidx.core.app.NotificationCompat;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

final class Presentation {
    static PendingIntent open(Context context, JSONObject state) throws JSONException {
        Intent intent = new Intent(Intent.ACTION_VIEW, Uri.parse(state.getString("link")))
                .setPackage(context.getPackageName())
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        return PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_IMMUTABLE);
    }

    private static PendingIntent event(Context context, JSONObject state, String action) throws JSONException {
        Uri.Builder uri = new Uri.Builder().scheme("fuselive")
                .authority(action == null ? "dismiss" : "action")
                .appendPath(state.getString("id")).appendPath(state.getString("revision"));
        if (action != null) uri.appendPath(action);
        Intent intent = new Intent(context, LiveReceiver.class).setData(uri.build());
        return PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_IMMUTABLE);
    }

    static Notification build(Context context, JSONObject state) throws Exception {
        long now = System.currentTimeMillis();
        long deadline = state.optLong("deadline");
        boolean running = deadline > now;
        NotificationCompat.Builder builder = new NotificationCompat.Builder(context, LiveStore.CARDS)
                .setSmallIcon(R.drawable.fuse_live_icon)
                .setContentTitle(state.getString("title"))
                .setContentIntent(open(context, state)).setDeleteIntent(event(context, state, null))
                .setOnlyAlertOnce(true).setSilent(true).setOngoing(true).setShowWhen(running && !state.optBoolean("custom"));
        if (state.has("idle")) builder.setTimeoutAfter(Math.max(1, LiveStore.hideAt(state) - now));
        if (running) {
            if (!state.optBoolean("custom")) builder.setWhen(deadline).setUsesChronometer(true).setChronometerCountDown(true);
            JSONArray actions = state.getJSONArray("actions");
            for (int i = 0; i < actions.length(); i++) {
                JSONObject action = actions.getJSONObject(i);
                builder.addAction(0, action.getString("label"), event(context, state, action.getString("id")));
            }
        }
        JSONObject layout = state.optJSONObject("layout");
        if (state.optBoolean("custom")) {
            RemoteViews compact = new RemoteViews(context.getPackageName(), R.layout.fuse_live_row);
            compact.removeAllViews(R.id.fuse_live_group);
            compact.addView(R.id.fuse_live_group, text(context, state.getString("title")));
            if (running) append(context, compact, new JSONObject().put("type", "countdown"), deadline);
            else if (state.has("compact")) {
                compact.addView(R.id.fuse_live_group, text(context, state.getString("compact")));
            }
            builder.setStyle(new NotificationCompat.DecoratedCustomViewStyle())
                    .setCustomContentView(compact)
                    .setCustomBigContentView(custom(context, state, layout));
        } else {
            List<String> text = new ArrayList<>();
            if (layout != null) flatten(layout, text, builder);
            String summary = android.text.TextUtils.join(" · ", text);
            builder.setContentText(summary).setStyle(new NotificationCompat.BigTextStyle().bigText(summary))
                    .setRequestPromotedOngoing(true);
            if (!running && state.has("compact")) builder.setShortCriticalText(state.getString("compact"));
        }
        return builder.build();
    }

    private static String label(JSONObject item) {
        switch (item.optString("type")) {
            case "metric": return item.optString("text") + " " + item.optString("value");
            case "icon": return item.optString("value");
            default: return item.optString("text");
        }
    }

    private static void flatten(JSONObject item, List<String> text, NotificationCompat.Builder builder)
            throws JSONException {
        JSONArray children = item.optJSONArray("children");
        if (children != null) {
            for (int i = 0; i < children.length(); i++) flatten(children.getJSONObject(i), text, builder);
        } else if (item.has("progress")) {
            builder.setProgress(100, (int) Math.round(item.getDouble("progress") * 100), false);
        } else if (!label(item).trim().isEmpty()) text.add(label(item));
    }

    private static RemoteViews custom(Context context, JSONObject state, JSONObject layout) throws Exception {
        try {
            Class<?> renderer = Class.forName("com.fuse.live.FuseLiveRenderer");
            return (RemoteViews) renderer.getMethod("render", Context.class, JSONObject.class)
                    .invoke(null, context, state);
        } catch (ClassNotFoundException useDefault) {
            RemoteViews root = new RemoteViews(context.getPackageName(), R.layout.fuse_live_column);
            root.removeAllViews(R.id.fuse_live_group);
            root.addView(R.id.fuse_live_group, text(context, state.getString("title")));
            if (layout != null) append(context, root, layout, state.optLong("deadline"));
            return root;
        }
    }

    private static RemoteViews text(Context context, String label) {
        RemoteViews view = new RemoteViews(context.getPackageName(), R.layout.fuse_live_text);
        view.setTextViewText(R.id.fuse_live_label, label);
        return view;
    }

    private static void append(Context context, RemoteViews parent, JSONObject item, long deadline)
            throws JSONException {
        RemoteViews child;
        String pkg = context.getPackageName();
        switch (item.getString("type")) {
            case "column":
            case "row":
                child = new RemoteViews(pkg, item.getString("type").equals("row") ?
                        R.layout.fuse_live_row : R.layout.fuse_live_column);
                child.removeAllViews(R.id.fuse_live_group);
                JSONArray items = item.getJSONArray("children");
                for (int i = 0; i < items.length(); i++) append(context, child, items.getJSONObject(i), deadline);
                break;
            case "progress":
                child = new RemoteViews(pkg, R.layout.fuse_live_progress);
                child.setProgressBar(R.id.fuse_live_bar, 100, (int) Math.round(item.getDouble("progress") * 100), false);
                break;
            case "countdown":
                long remaining = deadline - System.currentTimeMillis();
                if (remaining <= 0) return;
                child = new RemoteViews(pkg, R.layout.fuse_live_timer);
                child.setChronometerCountDown(R.id.fuse_live_clock, true);
                child.setChronometer(R.id.fuse_live_clock, SystemClock.elapsedRealtime() + remaining, null, true);
                break;
            default: child = text(context, label(item));
        }
        parent.addView(R.id.fuse_live_group, child);
    }
}
