package com.hlconv.alarm;

import android.app.AlarmManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import java.util.List;

/** Schedules and cancels alarms with AlarmManager. */
public final class AlarmScheduler {
    public static final String EXTRA_ALARM_ID = "alarm_id";
    public static final String EXTRA_ALARM_TIME = "alarm_time";
    public static final String EXTRA_ALARM_LABEL = "alarm_label";
    public static final String ACTION_ALARMS_CHANGED = "com.hlconv.alarm.ACTION_ALARMS_CHANGED";

    private static final int REQUEST_SHOW = 1002;
    private static final int REQUEST_ALARM_BASE = 10000;

    private AlarmScheduler() {}

    /** Schedule one alarm and return true when exact alarm scheduling was used. */
    public static boolean schedule(Context context, AlarmItem alarm) {
        AlarmManager am = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
        if (am == null || alarm == null) {
            return false;
        }

        PendingIntent fireIntent = buildFireIntent(
                context,
                alarm.id,
                alarm.formattedTime(),
                alarm.label,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        boolean exact = Build.VERSION.SDK_INT < 31 || am.canScheduleExactAlarms();

        if (exact) {
            Intent showIntent = new Intent(context, MainActivity.class);
            PendingIntent showPending = PendingIntent.getActivity(
                    context,
                    REQUEST_SHOW,
                    showIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
            AlarmManager.AlarmClockInfo info =
                    new AlarmManager.AlarmClockInfo(alarm.triggerAtMillis, showPending);
            am.setAlarmClock(info, fireIntent);
        } else {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, alarm.triggerAtMillis, fireIntent);
        }
        return exact;
    }

    /** Cancel one scheduled alarm by id. */
    public static void cancel(Context context, int alarmId) {
        AlarmManager am = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
        if (am == null) {
            return;
        }
        PendingIntent fireIntent = buildFireIntent(
                context,
                alarmId,
                "",
                "",
                PendingIntent.FLAG_NO_CREATE | PendingIntent.FLAG_IMMUTABLE);
        if (fireIntent != null) {
            am.cancel(fireIntent);
            fireIntent.cancel();
        }
    }

    /** Cancel every alarm in the list. */
    public static void cancelAll(Context context, List<AlarmItem> alarms) {
        if (alarms == null) {
            return;
        }
        for (AlarmItem alarm : alarms) {
            cancel(context, alarm.id);
        }
    }

    /** Tell the open activity that alarm state changed. */
    public static void notifyAlarmsChanged(Context context) {
        Intent intent = new Intent(ACTION_ALARMS_CHANGED);
        intent.setPackage(context.getPackageName());
        context.sendBroadcast(intent);
    }

    private static PendingIntent buildFireIntent(
            Context context,
            int alarmId,
            String formattedTime,
            String label,
            int flags) {
        Intent intent = new Intent(context, AlarmReceiver.class);
        intent.setData(Uri.parse("alarm://com.hlconv.alarm/" + alarmId));
        intent.putExtra(EXTRA_ALARM_ID, alarmId);
        intent.putExtra(EXTRA_ALARM_TIME, formattedTime);
        intent.putExtra(EXTRA_ALARM_LABEL, label);
        return PendingIntent.getBroadcast(
                context,
                REQUEST_ALARM_BASE + alarmId,
                intent,
                flags);
    }
}
