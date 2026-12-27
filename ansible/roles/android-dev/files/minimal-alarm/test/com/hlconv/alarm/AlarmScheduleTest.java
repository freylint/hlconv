package com.hlconv.alarm;

import java.util.Calendar;
import java.util.Locale;
import java.util.TimeZone;

/** Pure Java unit tests for AlarmSchedule. */
public final class AlarmScheduleTest {
    private static int passed = 0;

    public static void main(String[] args) {
        testFutureTimeToday();
        testPastTimeMovesToTomorrow();
        testExactSameMinuteRollsToTomorrow();
        testMidnightWrap();
        testMonthRollover();
        testNonUtcTimeZone();
        testFormatTime();
        testInvalidArguments();
        System.out.println("PASS: " + passed + " of " + passed + " tests passed");
    }

    private static long utcMillis(int year, int month, int day, int hour, int minute, int second) {
        Calendar cal = Calendar.getInstance(TimeZone.getTimeZone("UTC"), Locale.US);
        cal.set(Calendar.YEAR, year);
        cal.set(Calendar.MONTH, month);
        cal.set(Calendar.DAY_OF_MONTH, day);
        cal.set(Calendar.HOUR_OF_DAY, hour);
        cal.set(Calendar.MINUTE, minute);
        cal.set(Calendar.SECOND, second);
        cal.set(Calendar.MILLISECOND, 123);
        return cal.getTimeInMillis();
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

    private static void testFutureTimeToday() {
        TimeZone utc = TimeZone.getTimeZone("UTC");
        long now = utcMillis(2026, Calendar.MARCH, 15, 8, 30, 45);
        long actual = AlarmSchedule.nextTriggerMillis(9, 15, now, utc);

        Calendar expected = Calendar.getInstance(utc, Locale.US);
        expected.setTimeInMillis(0);
        expected.set(2026, Calendar.MARCH, 15, 9, 15, 0);
        assertEquals(expected.getTimeInMillis(), actual, "testFutureTimeToday");
    }

    private static void testPastTimeMovesToTomorrow() {
        TimeZone utc = TimeZone.getTimeZone("UTC");
        long now = utcMillis(2026, Calendar.MARCH, 15, 10, 0, 1);
        long actual = AlarmSchedule.nextTriggerMillis(9, 15, now, utc);

        Calendar expected = Calendar.getInstance(utc, Locale.US);
        expected.setTimeInMillis(0);
        expected.set(2026, Calendar.MARCH, 16, 9, 15, 0);
        assertEquals(expected.getTimeInMillis(), actual, "testPastTimeMovesToTomorrow");
    }

    private static void testExactSameMinuteRollsToTomorrow() {
        TimeZone utc = TimeZone.getTimeZone("UTC");
        long now = utcMillis(2026, Calendar.MARCH, 15, 9, 15, 0);
        long actual = AlarmSchedule.nextTriggerMillis(9, 15, now, utc);

        Calendar expected = Calendar.getInstance(utc, Locale.US);
        expected.setTimeInMillis(0);
        expected.set(2026, Calendar.MARCH, 16, 9, 15, 0);
        assertEquals(expected.getTimeInMillis(), actual, "testExactSameMinuteRollsToTomorrow");
    }

    private static void testMidnightWrap() {
        TimeZone utc = TimeZone.getTimeZone("UTC");
        long now = utcMillis(2026, Calendar.MARCH, 15, 23, 50, 0);
        long actual = AlarmSchedule.nextTriggerMillis(0, 10, now, utc);

        Calendar expected = Calendar.getInstance(utc, Locale.US);
        expected.setTimeInMillis(0);
        expected.set(2026, Calendar.MARCH, 16, 0, 10, 0);
        assertEquals(expected.getTimeInMillis(), actual, "testMidnightWrap");
    }

    private static void testMonthRollover() {
        TimeZone utc = TimeZone.getTimeZone("UTC");
        long now = utcMillis(2026, Calendar.JANUARY, 31, 22, 0, 0);
        long actual = AlarmSchedule.nextTriggerMillis(7, 0, now, utc);

        Calendar expected = Calendar.getInstance(utc, Locale.US);
        expected.setTimeInMillis(0);
        expected.set(2026, Calendar.FEBRUARY, 1, 7, 0, 0);
        assertEquals(expected.getTimeInMillis(), actual, "testMonthRollover");
    }

    private static void testNonUtcTimeZone() {
        TimeZone ny = TimeZone.getTimeZone("America/New_York");
        Calendar nowCal = Calendar.getInstance(ny, Locale.US);
        nowCal.set(2026, Calendar.JUNE, 10, 6, 0, 30);
        nowCal.set(Calendar.MILLISECOND, 500);
        long actual = AlarmSchedule.nextTriggerMillis(6, 30, nowCal.getTimeInMillis(), ny);

        Calendar expected = Calendar.getInstance(ny, Locale.US);
        expected.setTimeInMillis(0);
        expected.set(2026, Calendar.JUNE, 10, 6, 30, 0);
        assertEquals(expected.getTimeInMillis(), actual, "testNonUtcTimeZone");
    }

    private static void testFormatTime() {
        assertEquals("00:05", AlarmSchedule.formatTime(0, 5), "testFormatTime_zeroPad");
        assertEquals("23:59", AlarmSchedule.formatTime(23, 59), "testFormatTime_max");
    }

    private static void testInvalidArguments() {
        TimeZone utc = TimeZone.getTimeZone("UTC");
        int[][] badTimes = {{-1, 0}, {24, 0}, {12, -1}, {12, 60}};
        for (int[] bad : badTimes) {
            boolean threw = false;
            try {
                AlarmSchedule.nextTriggerMillis(bad[0], bad[1], 1000L, utc);
            } catch (IllegalArgumentException e) {
                threw = true;
            }
            if (!threw) {
                throw new AssertionError("expected IllegalArgumentException for " + bad[0] + ":" + bad[1]);
            }
            passed++;
        }
    }
}
