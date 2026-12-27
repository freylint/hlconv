package com.hlconv.alarm;

import android.app.AlarmManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.os.Build;

/** Schedules and cancels the alarm with AlarmManager. */
public final class AlarmScheduler {
    public static final String EXTRA_ALARM_TIME = "alarm_time";
    private static final int REQUEST_ALARM = 1001;
    private static final int REQUEST_SHOW = 1002;

    private AlarmScheduler() {}

    /** Schedule an alarm and return true when exact alarm scheduling was used. */
    public static boolean schedule(Context context, long triggerAtMillis, int hour, int minute) {
        AlarmManager am = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
        if (am == null) {
            return false;
        }

        String formatted = AlarmSchedule.formatTime(hour, minute);
        PendingIntent fireIntent = buildFireIntent(context, formatted);
        boolean exact = Build.VERSION.SDK_INT < 31 || am.canScheduleExactAlarms();

        if (exact) {
            Intent showIntent = new Intent(context, MainActivity.class);
            PendingIntent showPending = PendingIntent.getActivity(
                    context,
                    REQUEST_SHOW,
                    showIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
            AlarmManager.AlarmClockInfo info =
                    new AlarmManager.AlarmClockInfo(triggerAtMillis, showPending);
            am.setAlarmClock(info, fireIntent);
        } else {
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, fireIntent);
        }
        return exact;
    }

    public static void cancel(Context context) {
        AlarmManager am = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
        if (am == null) {
            return;
        }
        PendingIntent fireIntent = buildFireIntent(context, "");
        am.cancel(fireIntent);
        fireIntent.cancel();
    }

    private static PendingIntent buildFireIntent(Context context, String formattedTime) {
        Intent intent = new Intent(context, AlarmReceiver.class);
        intent.putExtra(EXTRA_ALARM_TIME, formattedTime);
        return PendingIntent.getBroadcast(
                context,
                REQUEST_ALARM,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }
}
