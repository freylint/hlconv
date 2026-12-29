package com.hlconv.alarm;

import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Parses reminder entries from reminders.md Markdown text. */
public final class JournalReminderParser {
    private static final String SOURCE_REMINDER_PREFIX = "reminder:";
    private static final Pattern LEADING_TIMESTAMP = Pattern.compile(
            "^(\\d{4}-\\d{2}-\\d{2}(?:[T ]\\d{2}:\\d{2}(?::\\d{2})?(?:Z|[+-]\\d{2}:?\\d{2})?)?)"
                    + "(?:\\s*[|\\-\\u2013\\u2014:]\\s*|\\s+)(.+)$");

    private JournalReminderParser() {}

    /** One reminder entry found in reminders.md. */
    public static final class ParsedReminder {
        public final String id;
        public final String timestamp;
        public final String message;
        public final boolean active;

        public ParsedReminder(String timestamp, String message, boolean active) {
            this.timestamp = MarkdownLines.normalizeInline(timestamp);
            this.message = MarkdownLines.normalizeInline(message);
            if (this.message.isEmpty()) {
                throw new IllegalArgumentException("reminder message must not be empty");
            }
            this.active = active;
            String normMsg = collapseSpaces(this.message).toLowerCase(Locale.US);
            String normTs = this.timestamp.toLowerCase(Locale.US);
            this.id = SOURCE_REMINDER_PREFIX + (normTs.isEmpty() ? normMsg : (normTs + "|" + normMsg));
        }

        @Override
        public boolean equals(Object other) {
            if (this == other) {
                return true;
            }
            if (!(other instanceof ParsedReminder)) {
                return false;
            }
            ParsedReminder that = (ParsedReminder) other;
            return active == that.active
                    && id.equals(that.id)
                    && timestamp.equals(that.timestamp)
                    && message.equals(that.message);
        }

        @Override
        public int hashCode() {
            return Objects.hash(id, timestamp, message, active);
        }

        @Override
        public String toString() {
            return "ParsedReminder{id='" + id + '\''
                    + ", timestamp='" + timestamp + '\''
                    + ", message='" + message + '\''
                    + ", active=" + active + '}';
        }
    }

    /** Parse reminders from Markdown, preserving file order and skipping completed sections. */
    public static List<ParsedReminder> parse(String markdown) {
        if (markdown == null || markdown.trim().isEmpty()) {
            return Collections.emptyList();
        }

        Map<String, ParsedReminder> deduped = new LinkedHashMap<>();
        String[] lines = markdown.split("\n", -1);

        MarkdownLines.FenceTracker fences = new MarkdownLines.FenceTracker();
        int excludedHeadingLevel = 0;

        for (String rawLine : lines) {
            String line = MarkdownLines.stripCr(rawLine);
            String trimmed = line.trim();

            if (fences.consume(trimmed)) {
                continue;
            }

            MarkdownLines.Heading heading = MarkdownLines.parseHeading(trimmed);
            if (heading != null) {
                if (excludedHeadingLevel > 0 && heading.level <= excludedHeadingLevel) {
                    excludedHeadingLevel = 0;
                }
                if (isExcludedHeading(heading.title)) {
                    excludedHeadingLevel = heading.level;
                }
                continue;
            }

            if (excludedHeadingLevel > 0) {
                continue;
            }

            String listBody = MarkdownLines.extractListBody(trimmed);
            if (listBody == null) {
                continue;
            }

            ParsedReminder parsed = parseItem(listBody);
            if (parsed != null && !deduped.containsKey(parsed.id)) {
                deduped.put(parsed.id, parsed);
            }
        }

        return new ArrayList<>(deduped.values());
    }

    private static boolean isExcludedHeading(String title) {
        String lower = title.toLowerCase(Locale.US);
        return "completed".equals(lower)
                || "done".equals(lower)
                || "archive".equals(lower)
                || "archived".equals(lower)
                || "execution logs".equals(lower);
    }

    private static ParsedReminder parseItem(String body) {
        MarkdownLines.Checkbox checkbox = MarkdownLines.parseCheckbox(body);
        boolean active = !checkbox.checked;
        String rest = checkbox.rest;

        if (rest.regionMatches(true, 0, "reminder:", 0, "reminder:".length())) {
            rest = rest.substring("reminder:".length()).trim();
        }
        if (rest.isEmpty()) {
            return null;
        }

        String timestamp = "";
        String message = rest;
        Matcher m = LEADING_TIMESTAMP.matcher(rest);
        if (m.matches()) {
            timestamp = m.group(1).trim();
            message = cleanMessage(m.group(2));
        } else {
            message = cleanMessage(rest);
        }

        if (message.isEmpty()) {
            return null;
        }
        return new ParsedReminder(timestamp, message, active);
    }

    private static String cleanMessage(String raw) {
        return MarkdownLines.stripLeadingSeparators(MarkdownLines.normalizeInline(raw));
    }

    private static String collapseSpaces(String raw) {
        StringBuilder sb = new StringBuilder(raw.length());
        boolean prevSpace = false;
        for (int i = 0; i < raw.length(); i++) {
            char c = raw.charAt(i);
            if (Character.isWhitespace(c)) {
                if (!prevSpace) {
                    sb.append(' ');
                    prevSpace = true;
                }
            } else {
                sb.append(c);
                prevSpace = false;
            }
        }
        return sb.toString().trim();
    }
}
