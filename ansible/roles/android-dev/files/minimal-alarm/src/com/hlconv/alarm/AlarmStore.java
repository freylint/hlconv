package com.hlconv.alarm;

import android.content.Context;
import android.content.SharedPreferences;

/** Stores the active one-shot alarm in SharedPreferences. */
public final class AlarmStore {
    private static final String PREFS_NAME = "minimal_alarm_prefs";
    private static final String KEY_ENABLED = "enabled";
    private static final String KEY_HOUR = "hour";
    private static final String KEY_MINUTE = "minute";
    private static final String KEY_TRIGGER_MS = "trigger_ms";

    private AlarmStore() {}

    public static final class SavedAlarm {
        public final boolean enabled;
        public final int hour;
        public final int minute;
        public final long triggerAtMillis;

        public SavedAlarm(boolean enabled, int hour, int minute, long triggerAtMillis) {
            this.enabled = enabled;
            this.hour = hour;
            this.minute = minute;
            this.triggerAtMillis = triggerAtMillis;
        }
    }

    private static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
    }

    public static void save(Context context, int hour, int minute, long triggerAtMillis) {
        prefs(context)
                .edit()
                .putBoolean(KEY_ENABLED, true)
                .putInt(KEY_HOUR, hour)
                .putInt(KEY_MINUTE, minute)
                .putLong(KEY_TRIGGER_MS, triggerAtMillis)
                .apply();
    }

    public static void clear(Context context) {
        prefs(context).edit().clear().apply();
    }

    public static SavedAlarm load(Context context) {
        SharedPreferences p = prefs(context);
        boolean enabled = p.getBoolean(KEY_ENABLED, false);
        int hour = p.getInt(KEY_HOUR, 7);
        int minute = p.getInt(KEY_MINUTE, 0);
        long triggerMs = p.getLong(KEY_TRIGGER_MS, 0L);
        return new SavedAlarm(enabled, hour, minute, triggerMs);
    }
}
