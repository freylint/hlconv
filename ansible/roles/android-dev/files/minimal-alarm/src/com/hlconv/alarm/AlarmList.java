package com.hlconv.alarm;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.TimeZone;

/** Pure Java helpers for sorting, updating, and saving alarm lists. */
public final class AlarmList {
    private static final String FORMAT_VERSION_V1 = "v1";
    private static final String FORMAT_VERSION_V2 = "v2";

    private static final Comparator<AlarmItem> BY_TIME_THEN_ID = (a, b) -> {
        if (a.hour != b.hour) {
            return Integer.compare(a.hour, b.hour);
        }
        if (a.minute != b.minute) {
            return Integer.compare(a.minute, b.minute);
        }
        return Integer.compare(a.id, b.id);
    };

    private AlarmList() {}

    /** Return a new list sorted by hour, minute, and id. */
    public static List<AlarmItem> sortByTime(List<AlarmItem> alarms) {
        List<AlarmItem> copy = new ArrayList<>();
        if (alarms != null) {
            copy.addAll(alarms);
        }
        Collections.sort(copy, BY_TIME_THEN_ID);
        return copy;
    }

    /** Pick the next unused positive alarm id. */
    public static int nextId(List<AlarmItem> alarms, int storedNextId) {
        int maxId = 0;
        if (alarms != null) {
            for (AlarmItem item : alarms) {
                if (item.id > maxId) {
                    maxId = item.id;
                }
            }
        }
        return Math.max(1, Math.max(storedNextId, maxId + 1));
    }

    /** Find one alarm by id, or return null. */
    public static AlarmItem findById(List<AlarmItem> alarms, int id) {
        if (alarms == null) {
            return null;
        }
        for (AlarmItem item : alarms) {
            if (item.id == id) {
                return item;
            }
        }
        return null;
    }

    /** Replace an alarm with the same id or add it, then sort by time. */
    public static List<AlarmItem> upsert(List<AlarmItem> alarms, AlarmItem item) {
        if (item == null) {
            throw new IllegalArgumentException("item must not be null");
        }
        List<AlarmItem> out = new ArrayList<>();
        boolean replaced = false;
        if (alarms != null) {
            for (AlarmItem existing : alarms) {
                if (existing.id == item.id) {
                    out.add(item);
                    replaced = true;
                } else {
                    out.add(existing);
                }
            }
        }
        if (!replaced) {
            out.add(item);
        }
        return sortByTime(out);
    }

    /** Remove the alarm with the given id and return a sorted list. */
    public static List<AlarmItem> removeById(List<AlarmItem> alarms, int id) {
        List<AlarmItem> out = new ArrayList<>();
        if (alarms != null) {
            for (AlarmItem item : alarms) {
                if (item.id != id) {
                    out.add(item);
                }
            }
        }
        return sortByTime(out);
    }

    /** Turn off only the alarm that just fired. */
    public static List<AlarmItem> markFired(List<AlarmItem> alarms, int id) {
        List<AlarmItem> out = new ArrayList<>();
        if (alarms != null) {
            for (AlarmItem item : alarms) {
                if (item.id == id) {
                    out.add(item.withEnabled(false, 0L));
                } else {
                    out.add(item);
                }
            }
        }
        return sortByTime(out);
    }

    /** Turn off all alarms while keeping them in the list. */
    public static List<AlarmItem> disableAll(List<AlarmItem> alarms) {
        List<AlarmItem> out = new ArrayList<>();
        if (alarms != null) {
            for (AlarmItem item : alarms) {
                out.add(item.withEnabled(false, 0L));
            }
        }
        return sortByTime(out);
    }

    /** Count how many alarms are turned on. */
    public static int countEnabled(List<AlarmItem> alarms) {
        if (alarms == null) {
            return 0;
        }
        int count = 0;
        for (AlarmItem item : alarms) {
            if (item.enabled) {
                count++;
            }
        }
        return count;
    }

    /** Return the enabled alarm with the earliest positive trigger time, or null. */
    public static AlarmItem nextEnabledAlarm(List<AlarmItem> alarms) {
        if (alarms == null) {
            return null;
        }
        AlarmItem best = null;
        for (AlarmItem item : alarms) {
            if (!item.enabled || item.triggerAtMillis <= 0L) {
                continue;
            }
            if (best == null
                    || item.triggerAtMillis < best.triggerAtMillis
                    || (item.triggerAtMillis == best.triggerAtMillis && item.id < best.id)) {
                best = item;
            }
        }
        return best;
    }

    /** Recompute trigger times for all enabled alarms after a reboot. */
    public static List<AlarmItem> rescheduleEnabled(
            List<AlarmItem> alarms,
            long nowMillis,
            TimeZone timeZone) {
        if (timeZone == null) {
            throw new IllegalArgumentException("timeZone must not be null");
        }
        List<AlarmItem> out = new ArrayList<>();
        if (alarms != null) {
            for (AlarmItem item : alarms) {
                if (item.enabled) {
                    long nextTrigger = AlarmSchedule.nextTriggerMillis(
                            item.hour,
                            item.minute,
                            nowMillis,
                            timeZone);
                    out.add(item.withEnabled(true, nextTrigger));
                } else {
                    out.add(item.withEnabled(false, 0L));
                }
            }
        }
        return sortByTime(out);
    }

    /** Convert old single-alarm prefs into a multi-alarm list. */
    public static List<AlarmItem> migrateLegacy(
            boolean enabled,
            int hour,
            int minute,
            long triggerAtMillis) {
        if (!enabled || hour < 0 || hour > 23 || minute < 0 || minute > 59 || triggerAtMillis < 0) {
            return new ArrayList<>();
        }
        List<AlarmItem> out = new ArrayList<>();
        out.add(new AlarmItem(1, hour, minute, true, triggerAtMillis, ""));
        return out;
    }

    /** Encode alarms as versioned plain text lines. */
    public static String serialize(List<AlarmItem> alarms) {
        List<AlarmItem> sorted = sortByTime(alarms);
        StringBuilder sb = new StringBuilder();
        sb.append(FORMAT_VERSION_V2);
        for (AlarmItem item : sorted) {
            sb.append('\n')
                    .append(item.id).append('|')
                    .append(item.hour).append('|')
                    .append(item.minute).append('|')
                    .append(item.enabled ? '1' : '0').append('|')
                    .append(item.triggerAtMillis).append('|')
                    .append(escapeSource(item.sourceKey)).append('|')
                    .append(escapeLabel(item.label));
        }
        return sb.toString();
    }

    /** Decode alarms from text, skipping any bad or duplicate lines. */
    public static List<AlarmItem> deserialize(String raw) {
        List<AlarmItem> out = new ArrayList<>();
        if (raw == null || raw.trim().isEmpty()) {
            return out;
        }
        String[] lines = raw.split("\n", -1);
        Set<Integer> seenIds = new HashSet<>();
        boolean checkedHeader = false;
        boolean hasSourceField = false;
        for (String rawLine : lines) {
            String line = rawLine.endsWith("\r")
                    ? rawLine.substring(0, rawLine.length() - 1)
                    : rawLine;
            if (line.trim().isEmpty()) {
                continue;
            }
            if (!checkedHeader) {
                checkedHeader = true;
                String header = line.trim();
                if (FORMAT_VERSION_V2.equals(header)) {
                    hasSourceField = true;
                    continue;
                }
                if (FORMAT_VERSION_V1.equals(header)) {
                    hasSourceField = false;
                    continue;
                }
            }
            AlarmItem parsed = parseLine(line, hasSourceField);
            if (parsed != null && seenIds.add(parsed.id)) {
                out.add(parsed);
            }
        }
        return sortByTime(out);
    }

    private static AlarmItem parseLine(String line, boolean hasSourceField) {
        int fieldSepCount = hasSourceField ? 6 : 5;
        int[] sep = new int[fieldSepCount];
        int pos = 0;
        for (int i = 0; i < fieldSepCount; i++) {
            int idx = line.indexOf('|', pos);
            if (idx < 0) {
                return null;
            }
            sep[i] = idx;
            pos = idx + 1;
        }

        String idStr = line.substring(0, sep[0]);
        String hourStr = line.substring(sep[0] + 1, sep[1]);
        String minuteStr = line.substring(sep[1] + 1, sep[2]);
        String enabledStr = line.substring(sep[2] + 1, sep[3]);
        String triggerStr = line.substring(sep[3] + 1, sep[4]);
        String escapedSource = hasSourceField ? line.substring(sep[4] + 1, sep[5]) : "";
        String escapedLabel = hasSourceField
                ? line.substring(sep[5] + 1)
                : line.substring(sep[4] + 1);

        boolean enabled;
        if ("1".equals(enabledStr)) {
            enabled = true;
        } else if ("0".equals(enabledStr)) {
            enabled = false;
        } else {
            return null;
        }

        try {
            int id = Integer.parseInt(idStr);
            int hour = Integer.parseInt(hourStr);
            int minute = Integer.parseInt(minuteStr);
            long triggerMs = Long.parseLong(triggerStr);
            String sourceKey = unescapeSource(escapedSource);
            String label = unescapeLabel(escapedLabel);
            return new AlarmItem(id, hour, minute, enabled, triggerMs, label, sourceKey);
        } catch (IllegalArgumentException ignored) {
            return null;
        }
    }

    private static String escapeSource(String source) {
        if (source == null || source.isEmpty()) {
            return "";
        }
        StringBuilder sb = new StringBuilder(source.length());
        for (int i = 0; i < source.length(); i++) {
            char c = source.charAt(i);
            if (c == '\\') {
                sb.append("\\\\");
            } else if (c == '|') {
                sb.append("\\p");
            } else if (c == '\n') {
                sb.append("\\n");
            } else if (c == '\r') {
                sb.append("\\r");
            } else {
                sb.append(c);
            }
        }
        return sb.toString();
    }

    private static String unescapeSource(String escaped) {
        if (escaped == null || escaped.isEmpty()) {
            return "";
        }
        StringBuilder sb = new StringBuilder(escaped.length());
        for (int i = 0; i < escaped.length(); i++) {
            char c = escaped.charAt(i);
            if (c == '\\' && i + 1 < escaped.length()) {
                char next = escaped.charAt(i + 1);
                if (next == '\\') {
                    sb.append('\\');
                    i++;
                } else if (next == 'p') {
                    sb.append('|');
                    i++;
                } else if (next == 'n') {
                    sb.append('\n');
                    i++;
                } else if (next == 'r') {
                    sb.append('\r');
                    i++;
                } else {
                    sb.append(c);
                }
            } else {
                sb.append(c);
            }
        }
        return sb.toString();
    }

    private static String escapeLabel(String label) {
        if (label == null || label.isEmpty()) {
            return "";
        }
        StringBuilder sb = new StringBuilder(label.length());
        for (int i = 0; i < label.length(); i++) {
            char c = label.charAt(i);
            if (c == '\\') {
                sb.append("\\\\");
            } else if (c == '\n') {
                sb.append("\\n");
            } else if (c == '\r') {
                sb.append("\\r");
            } else {
                sb.append(c);
            }
        }
        return sb.toString();
    }

    private static String unescapeLabel(String escaped) {
        if (escaped == null || escaped.isEmpty()) {
            return "";
        }
        StringBuilder sb = new StringBuilder(escaped.length());
        for (int i = 0; i < escaped.length(); i++) {
            char c = escaped.charAt(i);
            if (c == '\\' && i + 1 < escaped.length()) {
                char next = escaped.charAt(i + 1);
                if (next == '\\') {
                    sb.append('\\');
                    i++;
                } else if (next == 'n') {
                    sb.append('\n');
                    i++;
                } else if (next == 'r') {
                    sb.append('\r');
                    i++;
                } else {
                    sb.append(c);
                }
            } else {
                sb.append(c);
            }
        }
        return sb.toString();
    }
}
