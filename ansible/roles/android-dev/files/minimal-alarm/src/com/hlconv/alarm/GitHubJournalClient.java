package com.hlconv.alarm;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.Base64;

/** Fetches the journal file from the GitHub Contents API. */
public final class GitHubJournalClient {
    private static final int CONNECT_TIMEOUT_MS = 10000;
    private static final int READ_TIMEOUT_MS = 15000;
    private static final int MAX_BODY_BYTES = 5 * 1024 * 1024;
    private static final int MAX_ERROR_BYTES = 64 * 1024;

    private GitHubJournalClient() {}

    /** Error thrown when fetching or decoding the journal fails. */
    public static final class JournalFetchException extends IOException {
        public final int statusCode;

        public JournalFetchException(int statusCode, String message) {
            super(message);
            this.statusCode = statusCode;
        }

        public JournalFetchException(int statusCode, String message, Throwable cause) {
            super(message, cause);
            this.statusCode = statusCode;
        }
    }

    /** Downloaded file text, optional ETag header, and 304 flag. */
    public static final class FetchResult {
        public final String content;
        public final String etag;
        public final boolean notModified;

        public FetchResult(String content, String etag) {
            this(content, etag, false);
        }

        public FetchResult(String content, String etag, boolean notModified) {
            this.content = content == null ? "" : content;
            this.etag = etag == null ? "" : etag;
            this.notModified = notModified;
        }

        public static FetchResult notModified(String etag) {
            return new FetchResult("", etag, true);
        }
    }

    /** Download the journal file using the given config. */
    public static FetchResult fetchJournal(JournalSyncConfig config) throws JournalFetchException {
        if (config == null) {
            throw new IllegalArgumentException("config must not be null");
        }
        return fetchFile(config, config.filePath, null);
    }

    /** Download the reminders file using the given config and optional ETag. */
    public static FetchResult fetchReminders(JournalSyncConfig config, String ifNoneMatch)
            throws JournalFetchException {
        if (config == null) {
            throw new IllegalArgumentException("config must not be null");
        }
        return fetchFile(config, config.remindersPath, ifNoneMatch);
    }

    /** Download any configured path from the GitHub Contents API. */
    public static FetchResult fetchFile(
            JournalSyncConfig config,
            String targetPath,
            String ifNoneMatch) throws JournalFetchException {
        if (config == null) {
            throw new IllegalArgumentException("config must not be null");
        }

        HttpURLConnection conn = null;
        try {
            URL url = new URL(config.buildContentsUrlForPath(targetPath));
            conn = (HttpURLConnection) url.openConnection();
            conn.setRequestMethod("GET");
            conn.setConnectTimeout(CONNECT_TIMEOUT_MS);
            conn.setReadTimeout(READ_TIMEOUT_MS);
            conn.setRequestProperty("Accept", "application/vnd.github.raw+json");
            conn.setRequestProperty("X-GitHub-Api-Version", "2022-11-28");
            conn.setRequestProperty("User-Agent", "hlconv-minimal-alarm");
            if (config.hasToken()) {
                conn.setRequestProperty("Authorization", "Bearer " + config.token);
            }
            if (ifNoneMatch != null && !ifNoneMatch.trim().isEmpty()) {
                conn.setRequestProperty("If-None-Match", ifNoneMatch.trim());
            }

            int code = conn.getResponseCode();
            if (code == HttpURLConnection.HTTP_NOT_MODIFIED) {
                String etagHeader = conn.getHeaderField("ETag");
                return FetchResult.notModified(etagHeader != null ? etagHeader : ifNoneMatch);
            }
            if (code == HttpURLConnection.HTTP_OK) {
                String body = readStream(conn.getInputStream(), MAX_BODY_BYTES);
                String decoded = decodeContent(body, conn.getContentType());
                return new FetchResult(decoded, conn.getHeaderField("ETag"), false);
            }

            String errBody = readStream(conn.getErrorStream(), MAX_ERROR_BYTES);
            String apiMessage = extractJsonStringField(errBody, "message");
            String rateRemaining = conn.getHeaderField("X-RateLimit-Remaining");
            throw new JournalFetchException(
                    code,
                    buildErrorMessage(code, apiMessage, rateRemaining, config, targetPath));
        } catch (JournalFetchException e) {
            throw e;
        } catch (IOException e) {
            String detail = e.getMessage();
            String msg = (detail == null || detail.trim().isEmpty())
                    ? "Network error while reading GitHub"
                    : ("Network error: " + detail);
            throw new JournalFetchException(0, msg, e);
        } finally {
            if (conn != null) {
                conn.disconnect();
            }
        }
    }

    /** Decode raw text or a standard GitHub Contents API JSON response. */
    public static String decodeContent(String body, String contentType) throws JournalFetchException {
        if (body == null) {
            return "";
        }
        String trimmed = body.trim();
        boolean looksJson = trimmed.startsWith("{")
                && (contentType == null
                        || contentType.contains("application/json")
                        || !contentType.contains("raw"));
        if (!looksJson) {
            return body;
        }

        String encoding = extractJsonStringField(trimmed, "encoding");
        String content = extractJsonStringField(trimmed, "content");
        if ("base64".equals(encoding) && content != null) {
            try {
                byte[] bytes = Base64.getMimeDecoder().decode(content);
                return new String(bytes, StandardCharsets.UTF_8);
            } catch (IllegalArgumentException e) {
                throw new JournalFetchException(0, "Could not decode GitHub base64 content", e);
            }
        }
        if (content != null) {
            return content;
        }
        return body;
    }

    private static String buildErrorMessage(
            int code,
            String apiMessage,
            String rateRemaining,
            JournalSyncConfig config,
            String targetPath) {
        if (code == 401) {
            return "GitHub rejected the token (401). Check your token in GitHub settings.";
        }
        if (code == 403) {
            if ("0".equals(rateRemaining)) {
                return "GitHub rate limit reached (403). Add a token or try again later.";
            }
            return "GitHub blocked access (403). Check token permissions.";
        }
        if (code == 404) {
            if (!config.hasToken()) {
                return "Journal not found (404). Private repos need a GitHub token.";
            }
            String pathLabel = (targetPath == null || targetPath.trim().isEmpty())
                    ? "File"
                    : targetPath.trim();
            return pathLabel + " not found (404) in " + config.repoSlug() + ".";
        }
        if (apiMessage != null && !apiMessage.trim().isEmpty()) {
            return "GitHub error " + code + ": " + apiMessage;
        }
        return "GitHub error " + code;
    }

    private static String readStream(InputStream in, int maxBytes) throws IOException {
        if (in == null) {
            return "";
        }
        try (InputStream stream = in; ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            byte[] buf = new byte[4096];
            int total = 0;
            int n;
            while ((n = stream.read(buf)) != -1) {
                total += n;
                if (total > maxBytes) {
                    throw new IOException("GitHub response exceeded " + maxBytes + " bytes");
                }
                out.write(buf, 0, n);
            }
            return new String(out.toByteArray(), StandardCharsets.UTF_8);
        }
    }

    /** Extract a top-level or nested string field from a small JSON payload. */
    public static String extractJsonStringField(String json, String fieldName) {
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
