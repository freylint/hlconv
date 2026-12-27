package com.hlconv.alarm;

import java.util.Objects;

/** One saved alarm entry. */
public final class AlarmItem {
    public static final String SOURCE_JOURNAL_PREFIX = "journal:";

    public final int id;
    public final int hour;
    public final int minute;
    public final boolean enabled;
    public final long triggerAtMillis;
    public final String label;
    public final String sourceKey;

    public AlarmItem(
            int id,
            int hour,
            int minute,
            boolean enabled,
            long triggerAtMillis,
            String label) {
        this(id, hour, minute, enabled, triggerAtMillis, label, "");
    }

    public AlarmItem(
            int id,
            int hour,
            int minute,
            boolean enabled,
            long triggerAtMillis,
            String label,
            String sourceKey) {
        if (id <= 0) {
            throw new IllegalArgumentException("id must be positive: " + id);
        }
        if (hour < 0 || hour > 23) {
            throw new IllegalArgumentException("hour must be 0..23: " + hour);
        }
        if (minute < 0 || minute > 59) {
            throw new IllegalArgumentException("minute must be 0..59: " + minute);
        }
        if (triggerAtMillis < 0) {
            throw new IllegalArgumentException("triggerAtMillis must not be negative: " + triggerAtMillis);
        }

        this.id = id;
        this.hour = hour;
        this.minute = minute;
        this.enabled = enabled;
        this.triggerAtMillis = triggerAtMillis;
        this.label = normalizeLabel(label);
        this.sourceKey = normalizeSourceKey(sourceKey);
    }

    private static String normalizeLabel(String raw) {
        if (raw == null) {
            return "";
        }
        return raw.replace('\r', ' ').replace('\n', ' ').trim();
    }

    private static String normalizeSourceKey(String raw) {
        if (raw == null) {
            return "";
        }
        return raw.replace('\r', ' ').replace('\n', ' ').trim();
    }

    /** Return true when this alarm came from the GitHub journal. */
    public boolean isFromJournal() {
        return sourceKey.startsWith(SOURCE_JOURNAL_PREFIX);
    }

    /** Return zero-padded HH:MM time text. */
    public String formattedTime() {
        return AlarmSchedule.formatTime(hour, minute);
    }

    public AlarmItem withEnabled(boolean nextEnabled, long nextTriggerAtMillis) {
        return new AlarmItem(id, hour, minute, nextEnabled, nextTriggerAtMillis, label, sourceKey);
    }

    public AlarmItem withTime(int nextHour, int nextMinute, boolean nextEnabled, long nextTriggerAtMillis) {
        return new AlarmItem(id, nextHour, nextMinute, nextEnabled, nextTriggerAtMillis, label, sourceKey);
    }

    public AlarmItem withLabel(String nextLabel) {
        return new AlarmItem(id, hour, minute, enabled, triggerAtMillis, nextLabel, sourceKey);
    }

    @Override
    public boolean equals(Object other) {
        if (this == other) {
            return true;
        }
        if (!(other instanceof AlarmItem)) {
            return false;
        }
        AlarmItem that = (AlarmItem) other;
        return id == that.id
                && hour == that.hour
                && minute == that.minute
                && enabled == that.enabled
                && triggerAtMillis == that.triggerAtMillis
                && label.equals(that.label)
                && sourceKey.equals(that.sourceKey);
    }

    @Override
    public int hashCode() {
        return Objects.hash(id, hour, minute, enabled, triggerAtMillis, label, sourceKey);
    }

    @Override
    public String toString() {
        return "AlarmItem{id=" + id
                + ", time=" + formattedTime()
                + ", enabled=" + enabled
                + ", triggerAtMillis=" + triggerAtMillis
                + ", label='" + label + '\''
                + ", sourceKey='" + sourceKey + "'}";
    }
}
