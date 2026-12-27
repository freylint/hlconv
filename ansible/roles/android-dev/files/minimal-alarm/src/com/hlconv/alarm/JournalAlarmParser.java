package com.hlconv.alarm;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;

/** Parses alarm entries from journal Markdown text. */
public final class JournalAlarmParser {
    private static final String INLINE_TAG = "[alarm]";

    private JournalAlarmParser() {}

    /** One alarm entry found in the journal. */
    public static final class ParsedAlarm {
        public final int hour;
        public final int minute;
        public final boolean enabled;
        public final String label;
        public final String sourceKey;

        public ParsedAlarm(int hour, int minute, boolean enabled, String label) {
            if (hour < 0 || hour > 23) {
                throw new IllegalArgumentException("hour must be 0..23: " + hour);
            }
            if (minute < 0 || minute > 59) {
                throw new IllegalArgumentException("minute must be 0..59: " + minute);
            }
            this.hour = hour;
            this.minute = minute;
            this.enabled = enabled;
            this.label = label == null ? "" : label.replace('\r', ' ').replace('\n', ' ').trim();
            this.sourceKey = AlarmItem.SOURCE_JOURNAL_PREFIX
                    + AlarmSchedule.formatTime(hour, minute)
                    + ":"
                    + this.label.toLowerCase(Locale.US);
        }

        @Override
        public boolean equals(Object other) {
            if (this == other) {
                return true;
            }
            if (!(other instanceof ParsedAlarm)) {
                return false;
            }
            ParsedAlarm that = (ParsedAlarm) other;
            return hour == that.hour
                    && minute == that.minute
                    && enabled == that.enabled
                    && label.equals(that.label)
                    && sourceKey.equals(that.sourceKey);
        }

        @Override
        public int hashCode() {
            return Objects.hash(hour, minute, enabled, label, sourceKey);
        }

        @Override
        public String toString() {
            return "ParsedAlarm{time=" + AlarmSchedule.formatTime(hour, minute)
                    + ", enabled=" + enabled
                    + ", label='" + label + '\''
                    + ", sourceKey='" + sourceKey + "'}";
        }
    }

    private static final class HeadingInfo {
        final int level;
        final String title;

        HeadingInfo(int level, String title) {
            this.level = level;
            this.title = title;
        }
    }

    /** Parse all alarms from journal Markdown and return them sorted by time. */
    public static List<ParsedAlarm> parse(String markdown) {
        if (markdown == null || markdown.trim().isEmpty()) {
            return Collections.emptyList();
        }

        Map<String, ParsedAlarm> deduped = new LinkedHashMap<>();
        String[] lines = markdown.split("\n", -1);

        boolean inFence = false;
        char fenceChar = 0;
        int fenceLen = 0;

        int alarmsHeadingLevel = 0;
        int excludedHeadingLevel = 0;

        for (String rawLine : lines) {
            String line = rawLine.endsWith("\r")
                    ? rawLine.substring(0, rawLine.length() - 1)
                    : rawLine;
            String trimmed = line.trim();

            if (!inFence) {
                int len = countFencePrefix(trimmed, '`');
                char ch = '`';
                if (len < 3) {
                    len = countFencePrefix(trimmed, '~');
                    ch = '~';
                }
                if (len >= 3) {
                    inFence = true;
                    fenceChar = ch;
                    fenceLen = len;
                    continue;
                }
            } else {
                if (isClosingFence(trimmed, fenceChar, fenceLen)) {
                    inFence = false;
                    fenceChar = 0;
                    fenceLen = 0;
                }
                continue;
            }

            HeadingInfo heading = parseHeading(trimmed);
            if (heading != null) {
                if (alarmsHeadingLevel > 0 && heading.level <= alarmsHeadingLevel) {
                    alarmsHeadingLevel = 0;
                }
                if (excludedHeadingLevel > 0 && heading.level <= excludedHeadingLevel) {
                    excludedHeadingLevel = 0;
                }
                String lowerTitle = heading.title.toLowerCase(Locale.US);
                if ("alarms".equals(lowerTitle) || "alarm".equals(lowerTitle)) {
                    alarmsHeadingLevel = heading.level;
                    excludedHeadingLevel = 0;
                } else if ("execution logs".equals(lowerTitle) || "completed".equals(lowerTitle)) {
                    if (alarmsHeadingLevel == 0) {
                        excludedHeadingLevel = heading.level;
                    }
                }
                continue;
            }

            String listBody = extractListBody(trimmed);
            if (listBody == null) {
                continue;
            }

            ParsedAlarm parsed = null;
            if (alarmsHeadingLevel > 0) {
                parsed = parseSectionItem(listBody);
            } else if (excludedHeadingLevel == 0) {
                parsed = parseInlineItem(listBody);
            }

            if (parsed != null && !deduped.containsKey(parsed.sourceKey)) {
                deduped.put(parsed.sourceKey, parsed);
            }
        }

        List<ParsedAlarm> out = new ArrayList<>(deduped.values());
        Collections.sort(out, new Comparator<ParsedAlarm>() {
            @Override
            public int compare(ParsedAlarm a, ParsedAlarm b) {
                if (a.hour != b.hour) {
                    return Integer.compare(a.hour, b.hour);
                }
                if (a.minute != b.minute) {
                    return Integer.compare(a.minute, b.minute);
                }
                return a.label.compareTo(b.label);
            }
        });
        return out;
    }

    private static int countFencePrefix(String trimmed, char ch) {
        int i = 0;
        while (i < trimmed.length() && trimmed.charAt(i) == ch) {
            i++;
        }
        return i;
    }

    private static boolean isClosingFence(String trimmed, char fenceChar, int minLen) {
        int count = countFencePrefix(trimmed, fenceChar);
        if (count < minLen) {
            return false;
        }
        for (int i = count; i < trimmed.length(); i++) {
            if (!Character.isWhitespace(trimmed.charAt(i))) {
                return false;
            }
        }
        return true;
    }

    private static HeadingInfo parseHeading(String trimmed) {
        int level = 0;
        while (level < trimmed.length() && level < 6 && trimmed.charAt(level) == '#') {
            level++;
        }
        if (level == 0 || level >= trimmed.length()) {
            return null;
        }
        char after = trimmed.charAt(level);
        if (after != ' ' && after != '\t') {
            return null;
        }
        String rest = trimmed.substring(level + 1).trim();
        if (rest.endsWith("}")) {
            int braceIdx = rest.lastIndexOf('{');
            if (braceIdx >= 0) {
                rest = rest.substring(0, braceIdx).trim();
            }
        }
        while (rest.endsWith("#")) {
            rest = rest.substring(0, rest.length() - 1).trim();
        }
        if (rest.isEmpty()) {
            return null;
        }
        return new HeadingInfo(level, rest);
    }

    private static String extractListBody(String trimmed) {
        if (trimmed.length() < 2) {
            return null;
        }
        char first = trimmed.charAt(0);
        if ((first == '-' || first == '*' || first == '+')
                && (trimmed.charAt(1) == ' ' || trimmed.charAt(1) == '\t')) {
            return trimmed.substring(2).trim();
        }
        return null;
    }

    private static ParsedAlarm parseSectionItem(String body) {
        boolean enabled = true;
        String rest = body;
        if (rest.startsWith("[ ]")) {
            enabled = true;
            rest = rest.substring(3).trim();
        } else if (rest.startsWith("[x]") || rest.startsWith("[X]")) {
            enabled = false;
            rest = rest.substring(3).trim();
        }

        if (rest.regionMatches(true, 0, "alarm:", 0, "alarm:".length())) {
            rest = rest.substring("alarm:".length()).trim();
        }
        return parseTimeAndLabel(rest, enabled);
    }

    private static ParsedAlarm parseInlineItem(String body) {
        if (!body.regionMatches(true, 0, INLINE_TAG, 0, INLINE_TAG.length())) {
            return null;
        }
        if (body.length() == INLINE_TAG.length()
                || !Character.isWhitespace(body.charAt(INLINE_TAG.length()))) {
            return null;
        }
        String rest = body.substring(INLINE_TAG.length()).trim();
        return parseTimeAndLabel(rest, true);
    }

    private static ParsedAlarm parseTimeAndLabel(String text, boolean enabled) {
        if (text == null || text.isEmpty()) {
            return null;
        }

        int colonIdx = text.indexOf(':');
        if (colonIdx < 1 || colonIdx > 2) {
            return null;
        }
        String hourPart = text.substring(0, colonIdx);
        if (!allDigits(hourPart)) {
            return null;
        }
        if (colonIdx + 3 > text.length()) {
            return null;
        }
        String minPart = text.substring(colonIdx + 1, colonIdx + 3);
        if (!allDigits(minPart)) {
            return null;
        }

        int idx = colonIdx + 3;
        // Reject timestamps with seconds like 05:15:33.
        if (idx < text.length() && text.charAt(idx) == ':') {
            return null;
        }

        int hour = Integer.parseInt(hourPart);
        int minute = Integer.parseInt(minPart);
        if (minute < 0 || minute > 59) {
            return null;
        }

        String afterMin = text.substring(idx);
        String afterMeridiem = tryConsumeMeridiem(afterMin);
        if (afterMeridiem != null) {
            if (hour < 1 || hour > 12) {
                return null;
            }
            boolean isPm = isPmMeridiem(afterMin);
            if (isPm && hour < 12) {
                hour += 12;
            } else if (!isPm && hour == 12) {
                hour = 0;
            }
            afterMin = afterMeridiem;
        } else {
            if (hour < 0 || hour > 23) {
                return null;
            }
            if (!afterMin.isEmpty() && Character.isLetterOrDigit(afterMin.charAt(0))) {
                return null;
            }
        }

        String label = cleanLabel(afterMin);
        return new ParsedAlarm(hour, minute, enabled, label);
    }

    private static boolean allDigits(String s) {
        if (s.isEmpty()) {
            return false;
        }
        for (int i = 0; i < s.length(); i++) {
            if (!Character.isDigit(s.charAt(i))) {
                return false;
            }
        }
        return true;
    }

    private static String tryConsumeMeridiem(String s) {
        int pos = 0;
        while (pos < s.length() && Character.isWhitespace(s.charAt(pos))) {
            pos++;
        }
        String rest = s.substring(pos);
        String[] tokens = {"a.m.", "p.m.", "am", "pm"};
        for (String token : tokens) {
            if (rest.regionMatches(true, 0, token, 0, token.length())) {
                int end = pos + token.length();
                if (end < s.length() && Character.isLetterOrDigit(s.charAt(end))) {
                    return null;
                }
                return s.substring(end);
            }
        }
        return null;
    }

    private static boolean isPmMeridiem(String s) {
        int pos = 0;
        while (pos < s.length() && Character.isWhitespace(s.charAt(pos))) {
            pos++;
        }
        char ch = Character.toLowerCase(s.charAt(pos));
        return ch == 'p';
    }

    private static String cleanLabel(String raw) {
        String s = raw == null ? "" : raw.trim();
        while (!s.isEmpty()) {
            char c = s.charAt(0);
            if (c == '-' || c == '\u2013' || c == '\u2014' || c == ':' || c == '|') {
                s = s.substring(1).trim();
            } else {
                break;
            }
        }
        return s;
    }
}
