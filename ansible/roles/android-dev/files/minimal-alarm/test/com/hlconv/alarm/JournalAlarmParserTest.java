package com.hlconv.alarm;

import java.util.List;

/** Pure Java unit tests for JournalAlarmParser. */
public final class JournalAlarmParserTest {
    private static int passed = 0;

    public static void main(String[] args) {
        testSectionFormatsAndCheckboxes();
        testQuartoHeadingAndSubheadings();
        testTwelveHourAndSeparators();
        testFencedCodeBlocksAndTimestampsIgnored();
        testInlineTagAndExcludedSections();
        testDeduplicationAndSorting();
        testCurrentJournalStyleEmptyResult();
        System.out.println("PASS: " + passed + " of " + passed + " tests passed");
    }

    private static void assertTrue(boolean cond, String name) {
        if (!cond) {
            throw new AssertionError(name + ": expected true");
        }
        passed++;
    }

    private static void assertEquals(long expected, long actual, String name) {
        if (expected != actual) {
            throw new AssertionError(name + ": expected " + expected + ", got " + actual);
        }
        passed++;
    }

    private static void assertEquals(String expected, String actual, String name) {
        if (!expected.equals(actual)) {
            throw new AssertionError(name + ": expected '" + expected + "', got '" + actual + "'");
        }
        passed++;
    }

    private static void testSectionFormatsAndCheckboxes() {
        String md = ""
                + "## Alarms\n"
                + "- 07:00 Wake up\n"
                + "* [ ] 8:15 Coffee\n"
                + "+ [x] 09:30 Standup\n"
                + "- [X] 21:05 Stretch\n"
                + "- alarm: 22:00 Sleep\n"
                + "- 06:30\n"
                + "\n"
                + "## TODO\n"
                + "- 10:00 Not an alarm\n";

        List<JournalAlarmParser.ParsedAlarm> alarms = JournalAlarmParser.parse(md);
        assertEquals(6, alarms.size(), "testSection_count");

        assertEquals(6, alarms.get(0).hour, "testSection_0_hour");
        assertEquals(30, alarms.get(0).minute, "testSection_0_min");
        assertTrue(alarms.get(0).enabled, "testSection_0_enabled");
        assertEquals("", alarms.get(0).label, "testSection_0_emptyLabel");

        assertEquals(7, alarms.get(1).hour, "testSection_1_hour");
        assertEquals("Wake up", alarms.get(1).label, "testSection_1_label");

        assertEquals(8, alarms.get(2).hour, "testSection_2_hour");
        assertEquals(15, alarms.get(2).minute, "testSection_2_min");
        assertTrue(alarms.get(2).enabled, "testSection_2_enabled");

        assertEquals(9, alarms.get(3).hour, "testSection_3_hour");
        assertTrue(!alarms.get(3).enabled, "testSection_3_xDisabled");
        assertEquals("Standup", alarms.get(3).label, "testSection_3_label");

        assertEquals(21, alarms.get(4).hour, "testSection_4_hour");
        assertTrue(!alarms.get(4).enabled, "testSection_4_XDisabled");

        assertEquals(22, alarms.get(5).hour, "testSection_5_hour");
        assertEquals("Sleep", alarms.get(5).label, "testSection_5_label");
    }

    private static void testQuartoHeadingAndSubheadings() {
        String md = ""
                + "## Alarms {#sec-alarms}\n"
                + "### Morning\n"
                + "- 06:45 Run\n"
                + "### Evening\n"
                + "- 19:00 Read\n"
                + "## Journal\n"
                + "- 20:00 Outside alarms section\n";

        List<JournalAlarmParser.ParsedAlarm> alarms = JournalAlarmParser.parse(md);
        assertEquals(2, alarms.size(), "testQuarto_count");
        assertEquals("Run", alarms.get(0).label, "testQuarto_morning");
        assertEquals("Read", alarms.get(1).label, "testQuarto_evening");
    }

    private static void testTwelveHourAndSeparators() {
        String md = ""
                + "### Alarm\n"
                + "- 12:00 am - Midnight\n"
                + "- 12:30 PM | Lunch\n"
                + "- 7:05 a.m. — Early call\n"
                + "- 9:45pm: Wind down\n"
                + "- 25:00 Bad hour\n"
                + "- 12:60 Bad minute\n"
                + "- 13:00 pm Bad 12h\n";

        List<JournalAlarmParser.ParsedAlarm> alarms = JournalAlarmParser.parse(md);
        assertEquals(4, alarms.size(), "test12h_count");

        assertEquals(0, alarms.get(0).hour, "test12h_midnightHour");
        assertEquals("Midnight", alarms.get(0).label, "test12h_midnightLabel");

        assertEquals(7, alarms.get(1).hour, "test12h_amHour");
        assertEquals("Early call", alarms.get(1).label, "test12h_amLabel");

        assertEquals(12, alarms.get(2).hour, "test12h_noonHour");
        assertEquals("Lunch", alarms.get(2).label, "test12h_noonLabel");

        assertEquals(21, alarms.get(3).hour, "test12h_pmHour");
        assertEquals(45, alarms.get(3).minute, "test12h_pmMin");
        assertEquals("Wind down", alarms.get(3).label, "test12h_pmLabel");
    }

    private static void testFencedCodeBlocksAndTimestampsIgnored() {
        String md = ""
                + "## Alarms\n"
                + "````text\n"
                + "- 05:15 Fake inside four-backtick fence\n"
                + "```\n"
                + "- 06:00 Still inside outer fence\n"
                + "```\n"
                + "- 06:15 Still inside outer fence\n"
                + "````\n"
                + "~~~\n"
                + "- 07:00 Inside tilde fence\n"
                + "~~~\n"
                + "- 05:15:33 Timestamp with seconds\n"
                + "- 08:30 Real alarm\n";

        List<JournalAlarmParser.ParsedAlarm> alarms = JournalAlarmParser.parse(md);
        assertEquals(1, alarms.size(), "testFences_count");
        assertEquals(8, alarms.get(0).hour, "testFences_hour");
        assertEquals(30, alarms.get(0).minute, "testFences_min");
        assertEquals("Real alarm", alarms.get(0).label, "testFences_label");
    }

    private static void testInlineTagAndExcludedSections() {
        String md = ""
                + "## TODO\n"
                + "- [alarm] 14:30 Dentist\n"
                + "- [AI:O] 15:00 Not tagged\n"
                + "## Completed\n"
                + "- [alarm] 16:00 Done already\n"
                + "### Execution Logs\n"
                + "- [alarm] 17:00 Log line\n"
                + "## Journal\n"
                + "- [alarm] 18:15 Dinner\n";

        List<JournalAlarmParser.ParsedAlarm> alarms = JournalAlarmParser.parse(md);
        assertEquals(2, alarms.size(), "testInline_count");
        assertEquals(14, alarms.get(0).hour, "testInline_firstHour");
        assertEquals("Dentist", alarms.get(0).label, "testInline_firstLabel");
        assertEquals(18, alarms.get(1).hour, "testInline_secondHour");
        assertEquals("Dinner", alarms.get(1).label, "testInline_secondLabel");
    }

    private static void testDeduplicationAndSorting() {
        String md = ""
                + "## Alarms\n"
                + "- 09:00 Walk\n"
                + "- [x] 09:00 walk\n"
                + "- 07:00 Stretch\n";

        List<JournalAlarmParser.ParsedAlarm> alarms = JournalAlarmParser.parse(md);
        assertEquals(2, alarms.size(), "testDedup_count");
        assertEquals(7, alarms.get(0).hour, "testDedup_sortedFirst");
        assertEquals(9, alarms.get(1).hour, "testDedup_sortedSecond");
        assertTrue(alarms.get(1).enabled, "testDedup_keepsFirstEnabledState");
    }

    private static void testCurrentJournalStyleEmptyResult() {
        String md = ""
                + "---\n"
                + "title: \"Journal\"\n"
                + "---\n"
                + "## TODO {#sec-todo}\n"
                + "- [AI:R] Remind me to schedule my appointments\n"
                + "## In-Progress {#sec-inprogress}\n"
                + "- [AI:O] Pull alarms from this journal through the GitHub API in the alarms app.\n"
                + "## Completed {#sec-complete}\n"
                + "- [AI:X] Add multi alarm support to the alarm app\n";

        List<JournalAlarmParser.ParsedAlarm> alarms = JournalAlarmParser.parse(md);
        assertEquals(0, alarms.size(), "testEmptyJournal_count");
    }
}
