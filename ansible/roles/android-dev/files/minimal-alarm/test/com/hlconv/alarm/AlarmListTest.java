package com.hlconv.alarm;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Calendar;
import java.util.List;
import java.util.Locale;
import java.util.TimeZone;

/** Pure Java unit tests for AlarmItem and AlarmList. */
public final class AlarmListTest {
    private static int passed = 0;

    public static void main(String[] args) {
        testAlarmItemValidationAndLabel();
        testSortAndUpsert();
        testNextId();
        testRemoveById();
        testMarkFiredLeavesOthersArmed();
        testDisableAll();
        testNextEnabledAlarmAndCount();
        testRescheduleEnabled();
        testSerializeDeserializeRoundTrip();
        testDeserializeSkipsMalformedAndDuplicateIds();
        testDeserializeV1AndSourceKeys();
        testMigrateLegacy();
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

    private static void assertNull(Object actual, String name) {
        if (actual != null) {
            throw new AssertionError(name + ": expected null, got " + actual);
        }
        passed++;
    }

    private static void testAlarmItemValidationAndLabel() {
        AlarmItem item = new AlarmItem(1, 7, 5, true, 1000L, "  Wake\nup\rnow  ");
        assertEquals("07:05", item.formattedTime(), "testAlarmItem_formattedTime");
        assertEquals("Wake up now", item.label, "testAlarmItem_normalizedLabel");

        AlarmItem nullLabel = new AlarmItem(2, 0, 0, false, 0L, null);
        assertEquals("", nullLabel.label, "testAlarmItem_nullLabel");

        int[][] badValues = {
                {0, 7, 0, 0},
                {-1, 7, 0, 0},
                {1, -1, 0, 0},
                {1, 24, 0, 0},
                {1, 7, -1, 0},
                {1, 7, 60, 0},
                {1, 7, 0, -1}
        };
        for (int[] bad : badValues) {
            boolean threw = false;
            try {
                new AlarmItem(bad[0], bad[1], bad[2], true, bad[3], "");
            } catch (IllegalArgumentException e) {
                threw = true;
            }
            assertTrue(threw, "testAlarmItem_badArg_" + bad[0] + "_" + bad[1] + "_" + bad[2]);
        }
    }

    private static void testSortAndUpsert() {
        AlarmItem a = new AlarmItem(3, 8, 30, true, 3000L, "Work");
        AlarmItem b = new AlarmItem(1, 6, 45, true, 1000L, "Early");
        AlarmItem c = new AlarmItem(2, 6, 45, false, 0L, "Backup");

        List<AlarmItem> list = new ArrayList<>();
        list = AlarmList.upsert(list, a);
        list = AlarmList.upsert(list, b);
        list = AlarmList.upsert(list, c);

        assertEquals(3, list.size(), "testSortAndUpsert_size");
        assertEquals(1, list.get(0).id, "testSortAndUpsert_first");
        assertEquals(2, list.get(1).id, "testSortAndUpsert_second");
        assertEquals(3, list.get(2).id, "testSortAndUpsert_third");

        AlarmItem updated = b.withTime(9, 0, true, 5000L);
        list = AlarmList.upsert(list, updated);
        assertEquals(3, list.size(), "testSortAndUpsert_replaceSize");
        assertEquals(2, list.get(0).id, "testSortAndUpsert_afterMove0");
        assertEquals(3, list.get(1).id, "testSortAndUpsert_afterMove1");
        assertEquals(1, list.get(2).id, "testSortAndUpsert_afterMove2");
    }

    private static void testNextId() {
        assertEquals(1, AlarmList.nextId(new ArrayList<>(), 1), "testNextId_empty");
        List<AlarmItem> items = Arrays.asList(
                new AlarmItem(2, 7, 0, true, 100L, ""),
                new AlarmItem(5, 8, 0, true, 200L, ""));
        assertEquals(6, AlarmList.nextId(items, 3), "testNextId_beatsStored");
        assertEquals(10, AlarmList.nextId(items, 10), "testNextId_honorsStored");
    }

    private static void testRemoveById() {
        List<AlarmItem> items = Arrays.asList(
                new AlarmItem(1, 7, 0, true, 100L, "One"),
                new AlarmItem(2, 8, 0, true, 200L, "Two"));
        List<AlarmItem> afterMissing = AlarmList.removeById(items, 99);
        assertEquals(2, afterMissing.size(), "testRemoveById_missing");

        List<AlarmItem> afterRemove = AlarmList.removeById(items, 1);
        assertEquals(1, afterRemove.size(), "testRemoveById_size");
        assertEquals(2, afterRemove.get(0).id, "testRemoveById_remaining");
    }

    private static void testMarkFiredLeavesOthersArmed() {
        List<AlarmItem> items = Arrays.asList(
                new AlarmItem(1, 7, 0, true, 1000L, "First"),
                new AlarmItem(2, 8, 0, true, 2000L, "Second"));
        List<AlarmItem> after = AlarmList.markFired(items, 1);

        assertEquals(2, after.size(), "testMarkFired_keepsCount");
        assertTrue(!after.get(0).enabled, "testMarkFired_firstDisabled");
        assertEquals(0L, after.get(0).triggerAtMillis, "testMarkFired_firstTriggerCleared");
        assertTrue(after.get(1).enabled, "testMarkFired_secondStillEnabled");
        assertEquals(2000L, after.get(1).triggerAtMillis, "testMarkFired_secondTriggerIntact");
    }

    private static void testDisableAll() {
        List<AlarmItem> items = Arrays.asList(
                new AlarmItem(1, 7, 0, true, 1000L, "One"),
                new AlarmItem(2, 8, 0, false, 0L, "Two"));
        List<AlarmItem> after = AlarmList.disableAll(items);

        assertEquals(2, after.size(), "testDisableAll_keepsCount");
        assertEquals(0, AlarmList.countEnabled(after), "testDisableAll_zeroEnabled");
        assertEquals(0L, after.get(0).triggerAtMillis, "testDisableAll_triggerCleared");
    }

    private static void testNextEnabledAlarmAndCount() {
        List<AlarmItem> items = Arrays.asList(
                new AlarmItem(1, 6, 0, false, 0L, "Off"),
                new AlarmItem(2, 9, 0, true, 5000L, "Later"),
                new AlarmItem(3, 7, 30, true, 3000L, "Sooner"),
                new AlarmItem(4, 7, 30, true, 3000L, "Tie"));

        assertEquals(3, AlarmList.countEnabled(items), "testNextEnabled_count");
        AlarmItem next = AlarmList.nextEnabledAlarm(items);
        assertTrue(next != null, "testNextEnabled_nonNull");
        assertEquals(3, next.id, "testNextEnabled_tieBreakById");

        assertNull(
                AlarmList.nextEnabledAlarm(AlarmList.disableAll(items)),
                "testNextEnabled_noneEnabled");
    }

    private static void testRescheduleEnabled() {
        TimeZone utc = TimeZone.getTimeZone("UTC");
        Calendar nowCal = Calendar.getInstance(utc, Locale.US);
        nowCal.set(2026, Calendar.APRIL, 10, 8, 0, 0);
        nowCal.set(Calendar.MILLISECOND, 0);
        long now = nowCal.getTimeInMillis();

        List<AlarmItem> items = Arrays.asList(
                new AlarmItem(1, 7, 0, true, 10L, "Tomorrow"),
                new AlarmItem(2, 9, 30, true, 20L, "Today"),
                new AlarmItem(3, 12, 0, false, 0L, "Off"));

        List<AlarmItem> updated = AlarmList.rescheduleEnabled(items, now, utc);
        assertEquals(
                AlarmSchedule.nextTriggerMillis(7, 0, now, utc),
                AlarmList.findById(updated, 1).triggerAtMillis,
                "testReschedule_pastRollsTomorrow");
        assertEquals(
                AlarmSchedule.nextTriggerMillis(9, 30, now, utc),
                AlarmList.findById(updated, 2).triggerAtMillis,
                "testReschedule_futureToday");
        assertTrue(!AlarmList.findById(updated, 3).enabled, "testReschedule_offStaysOff");
        assertEquals(0L, AlarmList.findById(updated, 3).triggerAtMillis, "testReschedule_offZero");
    }

    private static void testSerializeDeserializeRoundTrip() {
        List<AlarmItem> empty = new ArrayList<>();
        String emptyText = AlarmList.serialize(empty);
        assertEquals(0, AlarmList.deserialize(emptyText).size(), "testRoundTrip_empty");

        List<AlarmItem> items = Arrays.asList(
                new AlarmItem(2, 7, 15, true, 1770000000000L, "Tea | Coffee \\ Café"),
                new AlarmItem(1, 6, 0, false, 0L, "Gym"));
        String encoded = AlarmList.serialize(items);
        List<AlarmItem> decoded = AlarmList.deserialize(encoded);

        assertEquals(2, decoded.size(), "testRoundTrip_size");
        assertEquals(1, decoded.get(0).id, "testRoundTrip_firstId");
        assertEquals("Gym", decoded.get(0).label, "testRoundTrip_firstLabel");
        assertTrue(!decoded.get(0).enabled, "testRoundTrip_firstDisabled");
        assertEquals(2, decoded.get(1).id, "testRoundTrip_secondId");
        assertEquals("Tea | Coffee \\ Café", decoded.get(1).label, "testRoundTrip_pipeAndSlash");
        assertEquals(1770000000000L, decoded.get(1).triggerAtMillis, "testRoundTrip_trigger");
    }

    private static void testDeserializeSkipsMalformedAndDuplicateIds() {
        String corrupt = ""
                + "v1\n"
                + "\n"
                + "not-enough-fields\n"
                + "0|7|0|1|100|bad-id\n"
                + "1|25|0|1|100|bad-hour\n"
                + "1|7|0|9|100|bad-enabled\n"
                + "2|7|30|1|12345|Good\n"
                + "2|8|30|1|99999|Duplicate\n"
                + "3|9|0|0|0|AlsoGood|extraPipe\n";

        List<AlarmItem> parsed = AlarmList.deserialize(corrupt);
        assertEquals(2, parsed.size(), "testCorrupt_size");
        assertEquals("Good", parsed.get(0).label, "testCorrupt_firstKept");
        assertEquals("AlsoGood|extraPipe", parsed.get(1).label, "testCorrupt_pipeKept");
    }

    private static void testDeserializeV1AndSourceKeys() {
        String v1Text = "v1\n1|6|30|1|5000|Legacy | Pipe";
        List<AlarmItem> v1Decoded = AlarmList.deserialize(v1Text);
        assertEquals(1, v1Decoded.size(), "testV1_size");
        assertEquals("", v1Decoded.get(0).sourceKey, "testV1_emptySourceKey");
        assertEquals("Legacy | Pipe", v1Decoded.get(0).label, "testV1_label");

        List<AlarmItem> withSource = Arrays.asList(
                new AlarmItem(1, 7, 0, true, 1000L, "Tea | Coffee", "journal:07:00:tea | coffee"),
                new AlarmItem(2, 8, 0, false, 0L, "Local", ""));
        String v2Text = AlarmList.serialize(withSource);
        List<AlarmItem> v2Decoded = AlarmList.deserialize(v2Text);

        assertEquals(2, v2Decoded.size(), "testV2_size");
        assertTrue(v2Decoded.get(0).isFromJournal(), "testV2_isFromJournal");
        assertEquals("journal:07:00:tea | coffee", v2Decoded.get(0).sourceKey, "testV2_sourceKey");
        assertEquals("Tea | Coffee", v2Decoded.get(0).label, "testV2_labelWithPipe");
        assertTrue(!v2Decoded.get(1).isFromJournal(), "testV2_localNotJournal");
        assertEquals("", v2Decoded.get(1).sourceKey, "testV2_localEmptySourceKey");
    }

    private static void testMigrateLegacy() {
        List<AlarmItem> active = AlarmList.migrateLegacy(true, 6, 45, 5555L);
        assertEquals(1, active.size(), "testMigrate_activeSize");
        assertEquals(1, active.get(0).id, "testMigrate_activeId");
        assertEquals(6, active.get(0).hour, "testMigrate_activeHour");
        assertEquals(45, active.get(0).minute, "testMigrate_activeMinute");
        assertEquals(5555L, active.get(0).triggerAtMillis, "testMigrate_activeTrigger");

        assertEquals(0, AlarmList.migrateLegacy(false, 6, 45, 5555L).size(), "testMigrate_disabled");
        assertEquals(0, AlarmList.migrateLegacy(true, 99, 0, 5555L).size(), "testMigrate_badHour");
    }
}
