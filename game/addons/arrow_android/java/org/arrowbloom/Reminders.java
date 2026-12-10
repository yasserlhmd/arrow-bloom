package org.arrowbloom;

import android.app.AlarmManager;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;

import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Arrow Bloom reminders (game/scripts/reminders.gd plans them).
 * The game calls schedule(context, json) through JavaClassWrapper with a list
 * of {id, at (unix seconds), title, body}. Each one becomes an inexact alarm;
 * when it fires, this receiver posts the notification. The list is kept so
 * the alarms come back after the phone restarts. Copied into the Gradle
 * build by addons/arrow_android (export plugin).
 */
public class Reminders extends BroadcastReceiver {
    static final String PREFS = "arrow_bloom_reminders";
    static final String CHANNEL = "reminders";
    static final String FIRE = "org.arrowbloom.REMINDER";
    static final int MAX = 8;

    /** Replace every planned reminder with this list. */
    public static void schedule(Context ctx, String json) {
        cancelAll(ctx);
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString("plan", json).apply();
        arm(ctx, json);
    }

    public static void cancelAll(Context ctx) {
        AlarmManager am = (AlarmManager) ctx.getSystemService(Context.ALARM_SERVICE);
        for (int i = 0; i < MAX; i++) {
            PendingIntent pi = PendingIntent.getBroadcast(ctx, i, new Intent(ctx, Reminders.class).setAction(FIRE),
                    PendingIntent.FLAG_NO_CREATE | PendingIntent.FLAG_IMMUTABLE);
            if (pi != null) {
                am.cancel(pi);
                pi.cancel();
            }
        }
    }

    /** True when this app may show notifications (switch on, permission given). */
    public static boolean allowed(Context ctx) {
        NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
        return nm != null && nm.areNotificationsEnabled();
    }

    static void arm(Context ctx, String json) {
        try {
            JSONArray a = new JSONArray(json);
            AlarmManager am = (AlarmManager) ctx.getSystemService(Context.ALARM_SERVICE);
            long now = System.currentTimeMillis();
            for (int i = 0; i < a.length() && i < MAX; i++) {
                JSONObject o = a.getJSONObject(i);
                long at = o.getLong("at") * 1000L;
                if (at <= now) continue;
                Intent it = new Intent(ctx, Reminders.class).setAction(FIRE)
                        .putExtra("title", o.optString("title", "Arrow Bloom"))
                        .putExtra("body", o.optString("body", ""));
                PendingIntent pi = PendingIntent.getBroadcast(ctx, i, it,
                        PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
                am.set(AlarmManager.RTC_WAKEUP, at, pi);
            }
        } catch (Exception e) {
            // A bad plan never crashes the game; the next sync replaces it.
        }
    }

    @Override
    public void onReceive(Context ctx, Intent intent) {
        String action = intent.getAction();
        if (Intent.ACTION_BOOT_COMPLETED.equals(action) || Intent.ACTION_MY_PACKAGE_REPLACED.equals(action)) {
            SharedPreferences p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
            arm(ctx, p.getString("plan", "[]"));
            return;
        }
        if (!FIRE.equals(action) || !allowed(ctx)) return;
        NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationChannel ch = new NotificationChannel(CHANNEL, "Reminders", NotificationManager.IMPORTANCE_DEFAULT);
            ch.setDescription("Daily puzzle, streak and event reminders");
            nm.createNotificationChannel(ch);
        }
        Intent open = ctx.getPackageManager().getLaunchIntentForPackage(ctx.getPackageName());
        PendingIntent tap = PendingIntent.getActivity(ctx, 0, open,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        android.app.Notification.Builder b = Build.VERSION.SDK_INT >= 26
                ? new android.app.Notification.Builder(ctx, CHANNEL)
                : new android.app.Notification.Builder(ctx);
        b.setSmallIcon(ctx.getApplicationInfo().icon)
                .setContentTitle(intent.getStringExtra("title"))
                .setContentText(intent.getStringExtra("body"))
                .setStyle(new android.app.Notification.BigTextStyle().bigText(intent.getStringExtra("body")))
                .setContentIntent(tap)
                .setAutoCancel(true);
        nm.notify(7101, b.build());
    }
}
