package com.hlconv.alarm;

import android.content.Context;
import android.content.SharedPreferences;
import java.util.List;
import java.util.TimeZone;

/** Stores all saved alarms in SharedPreferences. */
public final class AlarmStore {
    private static final String PREFS_NAME = "minimal_alarm_prefs";
    private static final String KEY_ALARMS = "alarms_v1";
    private static final String KEY_NEXT_ID = "next_id";

    private static final String KEY_LEGACY_ENABLED = "enabled";
    private static final String KEY_LEGACY_HOUR = "hour";
    private static final String KEY_LEGACY_MINUTE = "minute";
    private static final String KEY_LEGACY_TRIGGER_MS = "trigger_ms";

    private AlarmStore() {}

    private static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
    }

    /** Load all saved alarms, migrating old single-alarm prefs if present. */
    public static synchronized List<AlarmItem> loadAll(Context context) {
        SharedPreferences p = prefs(context);
        if (p.contains(KEY_ALARMS)) {
            return AlarmList.deserialize(p.getString(KEY_ALARMS, ""));
        }
        if (p.contains(KEY_LEGACY_ENABLED)) {
            boolean enabled = p.getBoolean(KEY_LEGACY_ENABLED, false);
            int hour = p.getInt(KEY_LEGACY_HOUR, 7);
            int minute = p.getInt(KEY_LEGACY_MINUTE, 0);
            long triggerMs = p.getLong(KEY_LEGACY_TRIGGER_MS, 0L);
            List<AlarmItem> migrated = AlarmList.migrateLegacy(enabled, hour, minute, triggerMs);
            int nextId = AlarmList.nextId(migrated, 1);
            p.edit()
                    .putString(KEY_ALARMS, AlarmList.serialize(migrated))
                    .putInt(KEY_NEXT_ID, nextId)
                    .remove(KEY_LEGACY_ENABLED)
                    .remove(KEY_LEGACY_HOUR)
                    .remove(KEY_LEGACY_MINUTE)
                    .remove(KEY_LEGACY_TRIGGER_MS)
                    .apply();
            return migrated;
        }
        return AlarmList.deserialize("");
    }

    /** Sort and save the full alarm list. */
    public static synchronized List<AlarmItem> saveAll(Context context, List<AlarmItem> alarms) {
        SharedPreferences p = prefs(context);
        List<AlarmItem> sorted = AlarmList.sortByTime(alarms);
        int nextId = AlarmList.nextId(sorted, p.getInt(KEY_NEXT_ID, 1));
        p.edit()
                .putString(KEY_ALARMS, AlarmList.serialize(sorted))
                .putInt(KEY_NEXT_ID, nextId)
                .apply();
        return sorted;
    }

    /** Create and save a new enabled alarm. */
    public static synchronized AlarmItem add(
            Context context,
            int hour,
            int minute,
            String label,
            long triggerAtMillis) {
        SharedPreferences p = prefs(context);
        List<AlarmItem> current = loadAll(context);
        int id = AlarmList.nextId(current, p.getInt(KEY_NEXT_ID, 1));
        AlarmItem created = new AlarmItem(id, hour, minute, true, triggerAtMillis, label);
        List<AlarmItem> updated = AlarmList.upsert(current, created);
        p.edit()
                .putString(KEY_ALARMS, AlarmList.serialize(updated))
                .putInt(KEY_NEXT_ID, id + 1)
                .apply();
        return created;
    }

    /** Turn one alarm on or off and save the list. */
    public static synchronized AlarmItem setEnabled(
            Context context,
            int id,
            boolean enabled,
            long triggerAtMillis) {
        List<AlarmItem> current = loadAll(context);
        AlarmItem existing = AlarmList.findById(current, id);
        if (existing == null) {
            return null;
        }
        AlarmItem updatedItem = existing.withEnabled(enabled, enabled ? triggerAtMillis : 0L);
        saveAll(context, AlarmList.upsert(current, updatedItem));
        return updatedItem;
    }

    /** Turn off only the alarm that just fired. */
    public static synchronized void markFired(Context context, int id) {
        List<AlarmItem> current = loadAll(context);
        saveAll(context, AlarmList.markFired(current, id));
    }

    /** Turn off every saved alarm. */
    public static synchronized List<AlarmItem> disableAll(Context context) {
        List<AlarmItem> updated = AlarmList.disableAll(loadAll(context));
        return saveAll(context, updated);
    }

    /** Delete one alarm by id. */
    public static synchronized void remove(Context context, int id) {
        List<AlarmItem> current = loadAll(context);
        saveAll(context, AlarmList.removeById(current, id));
    }

    /** Merge parsed journal alarms with saved alarms and store the result. */
    public static synchronized JournalAlarmReconciler.ReconcileResult applyJournalAlarms(
            Context context,
            List<JournalAlarmParser.ParsedAlarm> parsedAlarms,
            long nowMillis,
            TimeZone timeZone) {
        SharedPreferences p = prefs(context);
        List<AlarmItem> current = loadAll(context);
        int storedNextId = p.getInt(KEY_NEXT_ID, 1);
        JournalAlarmReconciler.ReconcileResult result = JournalAlarmReconciler.reconcile(
                current,
                parsedAlarms,
                storedNextId,
                nowMillis,
                timeZone);
        p.edit()
                .putString(KEY_ALARMS, AlarmList.serialize(result.mergedAlarms))
                .putInt(KEY_NEXT_ID, result.nextId)
                .apply();
        return result;
    }
}
