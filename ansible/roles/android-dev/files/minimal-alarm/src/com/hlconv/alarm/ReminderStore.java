package com.hlconv.alarm;

import android.content.Context;
import android.content.SharedPreferences;
import java.util.List;

/** Stores delivered reminder IDs, active reminders, and reminder sync status. */
public final class ReminderStore {
    private static final String PREFS_NAME = "minimal_alarm_reminders_prefs";
    private static final String KEY_DELIVERED_IDS = "delivered_ids_v1";
    private static final String KEY_ACTIVE_REMINDERS = "active_reminders_v1";
    private static final String KEY_LAST_STATUS = "last_reminder_status";

    private ReminderStore() {}

    private static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
    }

    /** Load the list of reminder IDs already shown as notifications. */
    public static synchronized List<String> loadDeliveredIds(Context context) {
        return ReminderState.deserializeIds(prefs(context).getString(KEY_DELIVERED_IDS, ""));
    }

    /** Save the list of delivered reminder IDs. */
    public static synchronized void saveDeliveredIds(Context context, List<String> ids) {
        prefs(context).edit()
                .putString(KEY_DELIVERED_IDS, ReminderState.serializeIds(ids))
                .apply();
    }

    /** Load the latest active reminders pulled from GitHub. */
    public static synchronized List<JournalReminderParser.ParsedReminder> loadActiveReminders(
            Context context) {
        return ReminderState.deserializeReminders(
                prefs(context).getString(KEY_ACTIVE_REMINDERS, ""));
    }

    /** Save the latest active reminders pulled from GitHub. */
    public static synchronized void saveActiveReminders(
            Context context,
            List<JournalReminderParser.ParsedReminder> reminders) {
        prefs(context).edit()
                .putString(KEY_ACTIVE_REMINDERS, ReminderState.serializeReminders(reminders))
                .apply();
    }

    /** Read the last reminder sync status line, or an empty string. */
    public static synchronized String loadLastStatus(Context context) {
        return prefs(context).getString(KEY_LAST_STATUS, "");
    }

    /** Save the latest reminder sync status line. */
    public static synchronized void saveLastStatus(Context context, String status) {
        prefs(context).edit()
                .putString(KEY_LAST_STATUS, status == null ? "" : status)
                .apply();
    }
}
