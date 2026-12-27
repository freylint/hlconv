package com.hlconv.alarm;

import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

/** Tracks active reminders and picks only unseen ones to notify. */
public final class JournalReminderReconciler {
    public static final int MAX_DELIVERED_IDS = 200;

    private JournalReminderReconciler() {}

    /** Result of comparing parsed reminders against already delivered IDs. */
    public static final class ReconcileResult {
        public final List<JournalReminderParser.ParsedReminder> activeReminders;
        public final List<JournalReminderParser.ParsedReminder> newReminders;
        public final List<String> nextDeliveredIds;
        public final int totalActiveCount;
        public final int newCount;

        public ReconcileResult(
                List<JournalReminderParser.ParsedReminder> activeReminders,
                List<JournalReminderParser.ParsedReminder> newReminders,
                List<String> nextDeliveredIds,
                int totalActiveCount,
                int newCount) {
            this.activeReminders = activeReminders;
            this.newReminders = newReminders;
            this.nextDeliveredIds = nextDeliveredIds;
            this.totalActiveCount = totalActiveCount;
            this.newCount = newCount;
        }
    }

    /** Filter active reminders and find those not yet delivered. */
    public static ReconcileResult reconcile(
            List<String> previouslyDeliveredIds,
            List<JournalReminderParser.ParsedReminder> parsedReminders) {
        Set<String> seen = new LinkedHashSet<>();
        if (previouslyDeliveredIds != null) {
            for (String id : previouslyDeliveredIds) {
                if (id != null && !id.isEmpty()) {
                    seen.add(id);
                }
            }
        }

        List<JournalReminderParser.ParsedReminder> active = new ArrayList<>();
        List<JournalReminderParser.ParsedReminder> fresh = new ArrayList<>();

        if (parsedReminders != null) {
            for (JournalReminderParser.ParsedReminder item : parsedReminders) {
                if (item == null || !item.active) {
                    continue;
                }
                active.add(item);
                if (!seen.contains(item.id)) {
                    fresh.add(item);
                }
            }
        }

        List<String> nextDelivered = markDelivered(previouslyDeliveredIds, fresh);
        return new ReconcileResult(
                Collections.unmodifiableList(active),
                Collections.unmodifiableList(fresh),
                nextDelivered,
                active.size(),
                fresh.size());
    }

    /** Append delivered reminder IDs and keep at most MAX_DELIVERED_IDS entries. */
    public static List<String> markDelivered(
            List<String> previouslyDeliveredIds,
            List<JournalReminderParser.ParsedReminder> deliveredReminders) {
        Set<String> ordered = new LinkedHashSet<>();
        if (previouslyDeliveredIds != null) {
            for (String id : previouslyDeliveredIds) {
                if (id != null && !id.isEmpty()) {
                    ordered.add(id);
                }
            }
        }
        if (deliveredReminders != null) {
            for (JournalReminderParser.ParsedReminder item : deliveredReminders) {
                if (item != null && !item.id.isEmpty()) {
                    ordered.add(item.id);
                }
            }
        }

        List<String> out = new ArrayList<>(ordered);
        if (out.size() > MAX_DELIVERED_IDS) {
            out = new ArrayList<>(out.subList(out.size() - MAX_DELIVERED_IDS, out.size()));
        }
        return Collections.unmodifiableList(out);
    }
}
