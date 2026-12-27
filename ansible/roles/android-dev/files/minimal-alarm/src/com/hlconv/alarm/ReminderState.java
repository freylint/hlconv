package com.hlconv.alarm;

import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

/** Pure Java helpers for serializing reminder state and building notification IDs. */
public final class ReminderState {
    private static final String FORMAT_VERSION = "v1";
    private static final int NOTIF_ID_BASE = 20000;
    private static final int NOTIF_ID_SPAN = 1000000;

    private ReminderState() {}

    /** Return a positive deterministic notification ID outside the alarm ID range. */
    public static int notificationIdFor(String reminderId) {
        String key = reminderId == null ? "" : reminderId;
        return NOTIF_ID_BASE + Math.floorMod(key.hashCode(), NOTIF_ID_SPAN);
    }

    /** Encode delivered reminder IDs as versioned newline-delimited text. */
    public static String serializeIds(List<String> ids) {
        StringBuilder sb = new StringBuilder();
        sb.append(FORMAT_VERSION);
        if (ids != null) {
            for (String id : ids) {
                if (id != null && !id.isEmpty()) {
                    sb.append('\n').append(escapeField(id));
                }
            }
        }
        return sb.toString();
    }

    /** Decode delivered reminder IDs from versioned text. */
    public static List<String> deserializeIds(String raw) {
        if (raw == null || raw.trim().isEmpty()) {
            return Collections.emptyList();
        }
        String[] lines = raw.split("\n", -1);
        Set<String> out = new LinkedHashSet<>();
        boolean checkedHeader = false;
        for (String rawLine : lines) {
            String line = stripCr(rawLine);
            if (line.trim().isEmpty()) {
                continue;
            }
            if (!checkedHeader) {
                checkedHeader = true;
                if (FORMAT_VERSION.equals(line.trim())) {
                    continue;
                }
            }
            String id = unescapeField(line);
            if (!id.isEmpty()) {
                out.add(id);
            }
        }
        return new ArrayList<>(out);
    }

    /** Encode active reminders as versioned pipe-delimited lines. */
    public static String serializeReminders(List<JournalReminderParser.ParsedReminder> reminders) {
        StringBuilder sb = new StringBuilder();
        sb.append(FORMAT_VERSION);
        if (reminders != null) {
            for (JournalReminderParser.ParsedReminder item : reminders) {
                if (item != null) {
                    sb.append('\n')
                            .append(escapeField(item.id)).append('|')
                            .append(escapeField(item.timestamp)).append('|')
                            .append(escapeField(item.message));
                }
            }
        }
        return sb.toString();
    }

    /** Decode active reminders from versioned pipe-delimited lines. */
    public static List<JournalReminderParser.ParsedReminder> deserializeReminders(String raw) {
        if (raw == null || raw.trim().isEmpty()) {
            return Collections.emptyList();
        }
        String[] lines = raw.split("\n", -1);
        List<JournalReminderParser.ParsedReminder> out = new ArrayList<>();
        boolean checkedHeader = false;
        for (String rawLine : lines) {
            String line = stripCr(rawLine);
            if (line.trim().isEmpty()) {
                continue;
            }
            if (!checkedHeader) {
                checkedHeader = true;
                if (FORMAT_VERSION.equals(line.trim())) {
                    continue;
                }
            }
            JournalReminderParser.ParsedReminder parsed = parseReminderLine(line);
            if (parsed != null) {
                out.add(parsed);
            }
        }
        return out;
    }

    private static JournalReminderParser.ParsedReminder parseReminderLine(String line) {
        int firstPipe = line.indexOf('|');
        if (firstPipe < 0) {
            return null;
        }
        int secondPipe = line.indexOf('|', firstPipe + 1);
        String timestamp;
        String message;
        if (secondPipe < 0) {
            timestamp = unescapeField(line.substring(0, firstPipe));
            message = unescapeField(line.substring(firstPipe + 1));
        } else {
            timestamp = unescapeField(line.substring(firstPipe + 1, secondPipe));
            message = unescapeField(line.substring(secondPipe + 1));
        }
        if (message.trim().isEmpty()) {
            return null;
        }
        return new JournalReminderParser.ParsedReminder(timestamp, message, true);
    }

    private static String stripCr(String raw) {
        return raw.endsWith("\r") ? raw.substring(0, raw.length() - 1) : raw;
    }

    private static String escapeField(String raw) {
        if (raw == null || raw.isEmpty()) {
            return "";
        }
        StringBuilder sb = new StringBuilder(raw.length());
        for (int i = 0; i < raw.length(); i++) {
            char c = raw.charAt(i);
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

    private static String unescapeField(String escaped) {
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
}
