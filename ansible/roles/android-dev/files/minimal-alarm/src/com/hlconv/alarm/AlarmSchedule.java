package com.hlconv.alarm;

import java.util.Calendar;
import java.util.Locale;
import java.util.TimeZone;

/** Pure Java alarm time math. */
public final class AlarmSchedule {
    private AlarmSchedule() {}

    /** Return the next trigger time in epoch ms strictly after nowMillis. */
    public static long nextTriggerMillis(int hour, int minute, long nowMillis, TimeZone timeZone) {
        if (hour < 0 || hour > 23) {
            throw new IllegalArgumentException("hour must be 0..23: " + hour);
        }
        if (minute < 0 || minute > 59) {
            throw new IllegalArgumentException("minute must be 0..59: " + minute);
        }
        if (timeZone == null) {
            throw new IllegalArgumentException("timeZone must not be null");
        }

        Calendar cal = Calendar.getInstance(timeZone, Locale.US);
        cal.setTimeInMillis(nowMillis);
        cal.set(Calendar.HOUR_OF_DAY, hour);
        cal.set(Calendar.MINUTE, minute);
        cal.set(Calendar.SECOND, 0);
        cal.set(Calendar.MILLISECOND, 0);

        if (cal.getTimeInMillis() <= nowMillis) {
            cal.add(Calendar.DAY_OF_MONTH, 1);
        }
        return cal.getTimeInMillis();
    }

    /** Format hour and minute as zero-padded HH:MM. */
    public static String formatTime(int hour, int minute) {
        if (hour < 0 || hour > 23 || minute < 0 || minute > 59) {
            throw new IllegalArgumentException("invalid time: " + hour + ":" + minute);
        }
        return String.format(Locale.US, "%02d:%02d", hour, minute);
    }
}
