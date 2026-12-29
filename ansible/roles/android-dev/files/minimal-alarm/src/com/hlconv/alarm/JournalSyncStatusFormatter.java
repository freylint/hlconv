package com.hlconv.alarm;

/** Formats sync status text for alarms and reminders. */
public final class JournalSyncStatusFormatter {
    private JournalSyncStatusFormatter() {}

    /** Format the alarm count part of the journal sync status line. */
    public static String formatAlarmSummary(
            String repoSlug,
            int totalJournalCount,
            int addedCount,
            int removedCount) {
        if (totalJournalCount == 0) {
            return "No alarms in " + repoSlug;
        }
        return "Pulled " + totalJournalCount
                + (totalJournalCount == 1 ? " alarm" : " alarms")
                + " (+" + addedCount + ", -" + removedCount + ")";
    }

    /** Format the reminder part of the journal sync status line. */
    public static String formatReminderPart(
            String remindersPath,
            boolean skipped,
            boolean success,
            int statusCode,
            String statusMessage,
            int activeCount,
            int notifiedCount) {
        if (skipped) {
            return "reminders skipped";
        }
        if (!success) {
            if (statusCode == 404) {
                return remindersPath + " not found (404)";
            }
            return statusMessage == null ? "" : statusMessage;
        }
        return activeCount
                + (activeCount == 1 ? " reminder" : " reminders")
                + (notifiedCount > 0 ? (" (" + notifiedCount + " new)") : "");
    }

    /** Build the status text saved after syncing reminders. */
    public static String buildReminderStatus(
            int activeCount,
            int newCount,
            int notifiedCount,
            boolean permissionBlocked) {
        if (activeCount == 0) {
            return "0 active";
        }
        String base = activeCount + " active";
        if (notifiedCount > 0) {
            return base + ", " + notifiedCount + " notified";
        }
        if (newCount > 0 && permissionBlocked) {
            return base + " (notifications blocked)";
        }
        return base + ", 0 new";
    }
}
