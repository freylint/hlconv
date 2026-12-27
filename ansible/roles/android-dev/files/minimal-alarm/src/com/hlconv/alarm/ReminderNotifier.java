package com.hlconv.alarm;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.media.RingtoneManager;
import android.net.Uri;
import android.os.Build;

/** Posts mobile reminder notifications from reminders.md. */
public final class ReminderNotifier {
    public static final String CHANNEL_ID = "reminder_channel";
    private static final int REQUEST_OPEN = 2101;

    private ReminderNotifier() {}

    /** Return true when this app is allowed to post notifications. */
    public static boolean canPostNotifications(Context context) {
        if (Build.VERSION.SDK_INT < 33) {
            return true;
        }
        return context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                == PackageManager.PERMISSION_GRANTED;
    }

    /** Create the reminder notification channel if missing. */
    public static void ensureChannel(Context context) {
        NotificationManager nm =
                (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null || nm.getNotificationChannel(CHANNEL_ID) != null) {
            return;
        }
        NotificationChannel channel = new NotificationChannel(
                CHANNEL_ID,
                context.getString(R.string.reminder_channel_name),
                NotificationManager.IMPORTANCE_HIGH);
        Uri soundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION);
        if (soundUri != null) {
            channel.setSound(soundUri, Notification.AUDIO_ATTRIBUTES_DEFAULT);
        }
        channel.enableVibration(true);
        nm.createNotificationChannel(channel);
    }

    /** Show one reminder notification and return true when posted. */
    public static boolean notifyReminder(
            Context context,
            JournalReminderParser.ParsedReminder reminder) {
        if (reminder == null || !canPostNotifications(context)) {
            return false;
        }
        NotificationManager nm =
                (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null) {
            return false;
        }

        ensureChannel(context);

        Intent openIntent = new Intent(context, MainActivity.class);
        openIntent.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        PendingIntent openPending = PendingIntent.getActivity(
                context,
                REQUEST_OPEN,
                openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        Notification notification = new Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_alarm)
                .setContentTitle(context.getString(R.string.reminder_notif_title))
                .setContentText(reminder.message)
                .setStyle(new Notification.BigTextStyle().bigText(reminder.message))
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_REMINDER)
                .setContentIntent(openPending)
                .build();

        nm.notify(ReminderState.notificationIdFor(reminder.id), notification);
        return true;
    }
}
