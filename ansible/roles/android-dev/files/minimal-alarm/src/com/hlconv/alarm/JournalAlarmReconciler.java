package com.hlconv.alarm;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.TimeZone;

/** Merges parsed journal alarms into the saved alarm list. */
public final class JournalAlarmReconciler {
    private JournalAlarmReconciler() {}

    /** Result of merging journal alarms with local alarms. */
    public static final class ReconcileResult {
        public final List<AlarmItem> mergedAlarms;
        public final int nextId;
        public final List<Integer> canceledAlarmIds;
        public final List<AlarmItem> alarmsToSchedule;
        public final int addedCount;
        public final int updatedCount;
        public final int removedCount;
        public final int totalJournalCount;

        public ReconcileResult(
                List<AlarmItem> mergedAlarms,
                int nextId,
                List<Integer> canceledAlarmIds,
                List<AlarmItem> alarmsToSchedule,
                int addedCount,
                int updatedCount,
                int removedCount,
                int totalJournalCount) {
            this.mergedAlarms = mergedAlarms;
            this.nextId = nextId;
            this.canceledAlarmIds = canceledAlarmIds;
            this.alarmsToSchedule = alarmsToSchedule;
            this.addedCount = addedCount;
            this.updatedCount = updatedCount;
            this.removedCount = removedCount;
            this.totalJournalCount = totalJournalCount;
        }
    }

    /** Keep local alarms, update matching journal alarms, and drop removed ones. */
    public static ReconcileResult reconcile(
            List<AlarmItem> existingAlarms,
            List<JournalAlarmParser.ParsedAlarm> parsedAlarms,
            int storedNextId,
            long nowMillis,
            TimeZone timeZone) {
        if (timeZone == null) {
            throw new IllegalArgumentException("timeZone must not be null");
        }

        List<AlarmItem> merged = new ArrayList<>();
        Map<String, AlarmItem> existingJournalByKey = new LinkedHashMap<>();
        if (existingAlarms != null) {
            for (AlarmItem item : existingAlarms) {
                if (item.isFromJournal()) {
                    existingJournalByKey.put(item.sourceKey, item);
                } else {
                    merged.add(item);
                }
            }
        }

        int nextId = AlarmList.nextId(existingAlarms, storedNextId);
        List<Integer> canceledIds = new ArrayList<>();
        List<AlarmItem> toSchedule = new ArrayList<>();
        int added = 0;
        int updated = 0;
        int totalJournal = 0;

        if (parsedAlarms != null) {
            for (JournalAlarmParser.ParsedAlarm parsed : parsedAlarms) {
                totalJournal++;
                AlarmItem existing = existingJournalByKey.remove(parsed.sourceKey);
                long triggerAt = parsed.enabled
                        ? AlarmSchedule.nextTriggerMillis(
                                parsed.hour,
                                parsed.minute,
                                nowMillis,
                                timeZone)
                        : 0L;

                if (existing == null) {
                    AlarmItem created = new AlarmItem(
                            nextId++,
                            parsed.hour,
                            parsed.minute,
                            parsed.enabled,
                            triggerAt,
                            parsed.label,
                            parsed.sourceKey);
                    merged.add(created);
                    added++;
                    if (created.enabled) {
                        toSchedule.add(created);
                    }
                } else {
                    boolean changed = existing.enabled != parsed.enabled
                            || existing.hour != parsed.hour
                            || existing.minute != parsed.minute
                            || !existing.label.equals(parsed.label);
                    if (changed) {
                        updated++;
                    }
                    AlarmItem nextItem = new AlarmItem(
                            existing.id,
                            parsed.hour,
                            parsed.minute,
                            parsed.enabled,
                            triggerAt,
                            parsed.label,
                            parsed.sourceKey);
                    merged.add(nextItem);
                    if (nextItem.enabled) {
                        toSchedule.add(nextItem);
                    } else if (existing.enabled) {
                        canceledIds.add(existing.id);
                    }
                }
            }
        }

        int removed = existingJournalByKey.size();
        for (AlarmItem removedItem : existingJournalByKey.values()) {
            if (removedItem.enabled) {
                canceledIds.add(removedItem.id);
            }
        }

        return new ReconcileResult(
                AlarmList.sortByTime(merged),
                nextId,
                canceledIds,
                toSchedule,
                added,
                updated,
                removed,
                totalJournal);
    }
}
