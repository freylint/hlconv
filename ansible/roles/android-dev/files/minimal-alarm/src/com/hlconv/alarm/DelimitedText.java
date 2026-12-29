package com.hlconv.alarm;

/** Shared helpers for escaping pipe-delimited saved lines. */
final class DelimitedText {
    private DelimitedText() {}

    /** Drop one trailing carriage return if present. */
    static String stripCr(String text) {
        return text.endsWith("\r") ? text.substring(0, text.length() - 1) : text;
    }

    /** Escape backslashes, pipes, and line breaks for a field before a pipe. */
    static String escapePipeField(String text) {
        return escape(text, true);
    }

    /** Undo escapePipeField on one field. */
    static String unescapePipeField(String text) {
        return unescape(text, true);
    }

    /** Escape backslashes and line breaks for the last field on a line. */
    static String escapeTrailingField(String text) {
        return escape(text, false);
    }

    /** Undo escapeTrailingField on the last field of a line. */
    static String unescapeTrailingField(String text) {
        return unescape(text, false);
    }

    private static String escape(String text, boolean escapePipe) {
        if (text == null || text.isEmpty()) {
            return "";
        }
        StringBuilder sb = new StringBuilder(text.length());
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (c == '\\') {
                sb.append("\\\\");
            } else if (escapePipe && c == '|') {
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

    private static String unescape(String text, boolean unescapePipe) {
        if (text == null || text.isEmpty()) {
            return "";
        }
        StringBuilder sb = new StringBuilder(text.length());
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (c == '\\' && i + 1 < text.length()) {
                char next = text.charAt(i + 1);
                if (next == '\\') {
                    sb.append('\\');
                    i++;
                } else if (unescapePipe && next == 'p') {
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
