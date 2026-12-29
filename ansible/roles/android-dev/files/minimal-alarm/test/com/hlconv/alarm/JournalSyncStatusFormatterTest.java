package com.hlconv.alarm;

/** Pure Java unit tests for JournalSyncStatusFormatter. */
public final class JournalSyncStatusFormatterTest {
    private static int passed = 0;

    public static void main(String[] args) {
        testFormatAlarmSummary();
        testFormatReminderPart();
        testBuildReminderStatus();
        System.out.println("PASS: " + passed + " of " + passed + " tests passed");
    }

    private static void assertEquals(String expected, String actual, String name) {
        if (!expected.equals(actual)) {
            throw new AssertionError(name + ": expected '" + expected + "', got '" + actual + "'");
        }
        passed++;
    }

    private static void testFormatAlarmSummary() {
        assertEquals(
                "No alarms in freylint/journal",
                JournalSyncStatusFormatter.formatAlarmSummary("freylint/journal", 0, 0, 0),
                "formatAlarmSummary_zero");
        assertEquals(
                "Pulled 1 alarm (+1, -0)",
                JournalSyncStatusFormatter.formatAlarmSummary("freylint/journal", 1, 1, 0),
                "formatAlarmSummary_single");
        assertEquals(
                "Pulled 3 alarms (+2, -1)",
                JournalSyncStatusFormatter.formatAlarmSummary("freylint/journal", 3, 2, 1),
                "formatAlarmSummary_plural");
    }

    private static void testFormatReminderPart() {
        assertEquals(
                "reminders skipped",
                JournalSyncStatusFormatter.formatReminderPart(
                        "reminders.md", true, false, 0, "", 0, 0),
                "formatReminderPart_skipped");
        assertEquals(
                "reminders.md not found (404)",
                JournalSyncStatusFormatter.formatReminderPart(
                        "reminders.md", false, false, 404, "Not Found", 0, 0),
                "formatReminderPart_404");
        assertEquals(
                "Network error",
                JournalSyncStatusFormatter.formatReminderPart(
                        "reminders.md", false, false, 500, "Network error", 0, 0),
                "formatReminderPart_error");
        assertEquals(
                "",
                JournalSyncStatusFormatter.formatReminderPart(
                        "reminders.md", false, false, 500, null, 0, 0),
                "formatReminderPart_nullError");
        assertEquals(
                "0 reminders",
                JournalSyncStatusFormatter.formatReminderPart(
                        "reminders.md", false, true, 200, "ok", 0, 0),
                "formatReminderPart_zero");
        assertEquals(
                "1 reminder",
                JournalSyncStatusFormatter.formatReminderPart(
                        "reminders.md", false, true, 200, "ok", 1, 0),
                "formatReminderPart_singleNoNew");
        assertEquals(
                "1 reminder (1 new)",
                JournalSyncStatusFormatter.formatReminderPart(
                        "reminders.md", false, true, 200, "ok", 1, 1),
                "formatReminderPart_singleWithNew");
        assertEquals(
                "4 reminders (2 new)",
                JournalSyncStatusFormatter.formatReminderPart(
                        "reminders.md", false, true, 200, "ok", 4, 2),
                "formatReminderPart_pluralWithNew");
    }

    private static void testBuildReminderStatus() {
        assertEquals(
                "0 active",
                JournalSyncStatusFormatter.buildReminderStatus(0, 0, 0, false),
                "buildReminderStatus_empty");
        assertEquals(
                "2 active, 1 notified",
                JournalSyncStatusFormatter.buildReminderStatus(2, 1, 1, false),
                "buildReminderStatus_notified");
        assertEquals(
                "2 active, 1 notified",
                JournalSyncStatusFormatter.buildReminderStatus(2, 2, 1, true),
                "buildReminderStatus_notifiedTakesPrecedence");
        assertEquals(
                "3 active (notifications blocked)",
                JournalSyncStatusFormatter.buildReminderStatus(3, 2, 0, true),
                "buildReminderStatus_blocked");
        assertEquals(
                "3 active, 0 new",
                JournalSyncStatusFormatter.buildReminderStatus(3, 0, 0, true),
                "buildReminderStatus_blockedWithoutNew");
        assertEquals(
                "3 active, 0 new",
                JournalSyncStatusFormatter.buildReminderStatus(3, 2, 0, false),
                "buildReminderStatus_newNoneNotified");
        assertEquals(
                "1 active, 0 new",
                JournalSyncStatusFormatter.buildReminderStatus(1, 0, 0, false),
                "buildReminderStatus_activeNoNew");
    }
}
