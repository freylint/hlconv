package com.hlconv.alarm;

/** Shared helpers for reading lines from journal Markdown text. */
final class MarkdownLines {
    private MarkdownLines() {}

    /** Heading level (1..6) and cleaned title text. */
    static final class Heading {
        final int level;
        final String title;

        Heading(int level, String title) {
            this.level = level;
            this.title = title;
        }
    }

    /** Checkbox state and the remaining item text. */
    static final class Checkbox {
        final boolean checked;
        final String rest;

        Checkbox(boolean checked, String rest) {
            this.checked = checked;
            this.rest = rest;
        }
    }

    /** Tracks fenced code blocks across lines. */
    static final class FenceTracker {
        private boolean inFence;
        private char fenceChar;
        private int fenceLen;

        /** Return true if this line opens, closes, or sits inside a code fence. */
        boolean consume(String trimmed) {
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
                    return true;
                }
                return false;
            }
            if (isClosingFence(trimmed, fenceChar, fenceLen)) {
                inFence = false;
                fenceChar = 0;
                fenceLen = 0;
            }
            return true;
        }
    }

    /** Drop one trailing carriage return if present. */
    static String stripCr(String line) {
        return line.endsWith("\r") ? line.substring(0, line.length() - 1) : line;
    }

    /** Parse a Markdown ATX heading line, or return null. */
    static Heading parseHeading(String line) {
        String trimmed = line.trim();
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
        return new Heading(level, rest);
    }

    /** Return the text after a bullet marker, or null if not a list line. */
    static String extractListBody(String trimmedLine) {
        if (trimmedLine.length() < 2) {
            return null;
        }
        char first = trimmedLine.charAt(0);
        if ((first == '-' || first == '*' || first == '+')
                && (trimmedLine.charAt(1) == ' ' || trimmedLine.charAt(1) == '\t')) {
            return trimmedLine.substring(2).trim();
        }
        return null;
    }

    /** Read a leading [ ], [x], or [X] box if present. */
    static Checkbox parseCheckbox(String body) {
        if (body.startsWith("[ ]")) {
            return new Checkbox(false, body.substring(3).trim());
        }
        if (body.startsWith("[x]") || body.startsWith("[X]")) {
            return new Checkbox(true, body.substring(3).trim());
        }
        return new Checkbox(false, body);
    }

    /** Drop leading dashes, colons, pipes, and spaces around them. */
    static String stripLeadingSeparators(String text) {
        String s = text == null ? "" : text.trim();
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

    /** Turn line breaks into spaces and trim the ends. */
    static String normalizeInline(String text) {
        if (text == null) {
            return "";
        }
        return text.replace('\r', ' ').replace('\n', ' ').trim();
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
}
