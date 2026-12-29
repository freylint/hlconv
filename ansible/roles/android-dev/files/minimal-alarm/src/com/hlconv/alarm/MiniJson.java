package com.hlconv.alarm;

import java.util.Locale;

/** Small pure-Java helpers for reading and quoting simple JSON text. */
final class MiniJson {
    private MiniJson() {}

    /** Escape a string as a JSON string literal. */
    static String quoteString(String value) {
        if (value == null) {
            return "null";
        }
        StringBuilder sb = new StringBuilder(value.length() + 8);
        sb.append('"');
        for (int i = 0; i < value.length(); i++) {
            char c = value.charAt(i);
            if (c == '"') {
                sb.append("\\\"");
            } else if (c == '\\') {
                sb.append("\\\\");
            } else if (c == '\b') {
                sb.append("\\b");
            } else if (c == '\f') {
                sb.append("\\f");
            } else if (c == '\n') {
                sb.append("\\n");
            } else if (c == '\r') {
                sb.append("\\r");
            } else if (c == '\t') {
                sb.append("\\t");
            } else if (c < 0x20) {
                sb.append(String.format(Locale.US, "\\u%04x", (int) c));
            } else {
                sb.append(c);
            }
        }
        sb.append('"');
        return sb.toString();
    }

    /** Extract a top-level string field from a JSON object, ignoring nested objects. */
    static String extractTopLevelStringField(String json, String fieldName) {
        int valuePos = findTopLevelFieldValueStart(json, fieldName);
        if (valuePos < 0 || json.charAt(valuePos) != '"') {
            return null;
        }
        return readJsonString(json, valuePos + 1);
    }

    /** Extract a top-level JSON object field as its raw {...} text. */
    static String extractObjectField(String json, String fieldName) {
        int valuePos = findTopLevelFieldValueStart(json, fieldName);
        if (valuePos < 0 || json.charAt(valuePos) != '{') {
            return null;
        }
        int end = skipJsonValue(json, valuePos);
        if (end <= valuePos) {
            return null;
        }
        return json.substring(valuePos, end);
    }

    /** Extract a top-level or nested string field from a small JSON payload. */
    static String extractStringField(String json, String fieldName) {
        if (json == null || fieldName == null || fieldName.isEmpty()) {
            return null;
        }
        String needle = "\"" + fieldName + "\"";
        int idx = 0;
        while (idx < json.length()) {
            int keyPos = json.indexOf(needle, idx);
            if (keyPos < 0) {
                return null;
            }
            int pos = keyPos + needle.length();
            while (pos < json.length() && Character.isWhitespace(json.charAt(pos))) {
                pos++;
            }
            if (pos >= json.length() || json.charAt(pos) != ':') {
                idx = pos;
                continue;
            }
            pos++;
            while (pos < json.length() && Character.isWhitespace(json.charAt(pos))) {
                pos++;
            }
            if (pos >= json.length() || json.charAt(pos) != '"') {
                idx = pos;
                continue;
            }
            return readJsonString(json, pos + 1);
        }
        return null;
    }

    private static int findTopLevelFieldValueStart(String json, String fieldName) {
        if (json == null || fieldName == null || fieldName.isEmpty()) {
            return -1;
        }
        int pos = skipWhitespace(json, 0);
        if (pos >= json.length() || json.charAt(pos) != '{') {
            return -1;
        }
        pos++;
        while (pos < json.length()) {
            pos = skipWhitespace(json, pos);
            if (pos >= json.length() || json.charAt(pos) == '}') {
                return -1;
            }
            if (json.charAt(pos) == ',') {
                pos++;
                continue;
            }
            if (json.charAt(pos) != '"') {
                return -1;
            }
            String key = readJsonString(json, pos + 1);
            int afterKey = skipJsonString(json, pos);
            if (key == null || afterKey < 0) {
                return -1;
            }
            pos = skipWhitespace(json, afterKey);
            if (pos >= json.length() || json.charAt(pos) != ':') {
                return -1;
            }
            pos = skipWhitespace(json, pos + 1);
            if (pos >= json.length()) {
                return -1;
            }
            if (fieldName.equals(key)) {
                return pos;
            }
            pos = skipJsonValue(json, pos);
            if (pos < 0) {
                return -1;
            }
        }
        return -1;
    }

    private static int skipWhitespace(String s, int pos) {
        while (pos < s.length() && Character.isWhitespace(s.charAt(pos))) {
            pos++;
        }
        return pos;
    }

    private static int skipJsonString(String json, int openQuotePos) {
        for (int i = openQuotePos + 1; i < json.length(); i++) {
            char c = json.charAt(i);
            if (c == '\\') {
                i++;
            } else if (c == '"') {
                return i + 1;
            }
        }
        return -1;
    }

    private static int skipJsonValue(String json, int start) {
        if (start >= json.length()) {
            return -1;
        }
        char first = json.charAt(start);
        if (first == '"') {
            return skipJsonString(json, start);
        }
        if (first == '{' || first == '[') {
            int depth = 0;
            for (int i = start; i < json.length(); i++) {
                char c = json.charAt(i);
                if (c == '"') {
                    int next = skipJsonString(json, i);
                    if (next < 0) {
                        return -1;
                    }
                    i = next - 1;
                } else if (c == '{' || c == '[') {
                    depth++;
                } else if (c == '}' || c == ']') {
                    depth--;
                    if (depth == 0) {
                        return i + 1;
                    }
                }
            }
            return -1;
        }
        int i = start;
        while (i < json.length()) {
            char c = json.charAt(i);
            if (c == ',' || c == '}' || c == ']' || Character.isWhitespace(c)) {
                break;
            }
            i++;
        }
        return i;
    }

    private static String readJsonString(String json, int start) {
        StringBuilder sb = new StringBuilder();
        for (int i = start; i < json.length(); i++) {
            char c = json.charAt(i);
            if (c == '"') {
                return sb.toString();
            }
            if (c == '\\' && i + 1 < json.length()) {
                char next = json.charAt(i + 1);
                i++;
                if (next == '"' || next == '\\' || next == '/') {
                    sb.append(next);
                } else if (next == 'n') {
                    sb.append('\n');
                } else if (next == 'r') {
                    sb.append('\r');
                } else if (next == 't') {
                    sb.append('\t');
                } else if (next == 'b') {
                    sb.append('\b');
                } else if (next == 'f') {
                    sb.append('\f');
                } else if (next == 'u' && i + 4 < json.length()) {
                    String hex = json.substring(i + 1, i + 5);
                    try {
                        sb.append((char) Integer.parseInt(hex, 16));
                        i += 4;
                    } catch (NumberFormatException ignored) {
                        sb.append("\\u");
                    }
                } else {
                    sb.append(next);
                }
            } else {
                sb.append(c);
            }
        }
        return null;
    }
}
