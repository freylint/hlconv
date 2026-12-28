package com.hlconv.alarm;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.Base64;
import java.util.Locale;

/** Reads and writes journal files through the GitHub Contents API. */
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

    /** Downloaded file text along with its Git blob SHA and optional ETag. */
    public static final class FileDocument {
        public final String content;
        public final String sha;
        public final String etag;

        public FileDocument(String content, String sha, String etag) {
            this.content = content == null ? "" : content;
            this.sha = sha == null ? "" : sha;
            this.etag = etag == null ? "" : etag;
        }
    }

    /** Result of writing a file back to GitHub. */
    public static final class SaveResult {
        public final String sha;
        public final String commitSha;
        public final String content;

        public SaveResult(String sha, String commitSha, String content) {
            this.sha = sha == null ? "" : sha;
            this.commitSha = commitSha == null ? "" : commitSha;
            this.content = content == null ? "" : content;
        }

        public String shortCommitSha() {
            return commitSha.length() > 7 ? commitSha.substring(0, 7) : commitSha;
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
            conn = openConnection(
                    config.buildContentsUrlForPath(targetPath),
                    "GET",
                    config,
                    "application/vnd.github.raw+json");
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

            throw buildReadException(conn, code, config, targetPath);
        } catch (JournalFetchException e) {
            throw e;
        } catch (IOException e) {
            throw networkError("reading", e);
        } finally {
            if (conn != null) {
                conn.disconnect();
            }
        }
    }

    /** Download the journal file with its blob SHA so it can be edited and saved. */
    public static FileDocument fetchJournalDocument(JournalSyncConfig config)
            throws JournalFetchException {
        if (config == null) {
            throw new IllegalArgumentException("config must not be null");
        }
        return fetchFileDocument(config, config.filePath);
    }

    /** Download a file and its blob SHA from the GitHub Contents API. */
    public static FileDocument fetchFileDocument(JournalSyncConfig config, String targetPath)
            throws JournalFetchException {
        if (config == null) {
            throw new IllegalArgumentException("config must not be null");
        }

        HttpURLConnection conn = null;
        try {
            conn = openConnection(
                    config.buildContentsUrlForPath(targetPath),
                    "GET",
                    config,
                    "application/vnd.github+json");

            int code = conn.getResponseCode();
            if (code != HttpURLConnection.HTTP_OK) {
                throw buildReadException(conn, code, config, targetPath);
            }

            String body = readStream(conn.getInputStream(), MAX_BODY_BYTES);
            String trimmed = body.trim();
            if (trimmed.startsWith("[")) {
                throw new JournalFetchException(0, "Configured path is a folder, not a file");
            }

            String sha = extractTopLevelJsonStringField(trimmed, "sha");
            if (sha == null || sha.trim().isEmpty()) {
                throw new JournalFetchException(0, "GitHub did not return a file SHA");
            }

            String encoding = extractTopLevelJsonStringField(trimmed, "encoding");
            String content = extractTopLevelJsonStringField(trimmed, "content");
            String decoded;
            if ("base64".equals(encoding) && content != null) {
                decoded = decodeBase64(content);
            } else if ("none".equals(encoding) || content == null) {
                // GitHub omits inline base64 for files larger than 1 MB; fetch raw text instead.
                decoded = fetchFile(config, targetPath, null).content;
            } else {
                decoded = content;
            }

            return new FileDocument(decoded, sha, conn.getHeaderField("ETag"));
        } catch (JournalFetchException e) {
            throw e;
        } catch (IOException e) {
            throw networkError("reading", e);
        } finally {
            if (conn != null) {
                conn.disconnect();
            }
        }
    }

    /** Save updated journal text back to GitHub using the GitHub Contents API. */
    public static SaveResult updateJournal(
            JournalSyncConfig config,
            String content,
            String sha,
            String commitMessage) throws JournalFetchException {
        if (config == null) {
            throw new IllegalArgumentException("config must not be null");
        }
        return updateFile(config, config.filePath, content, sha, commitMessage);
    }

    /** Save updated file text to GitHub using PUT /repos/{owner}/{repo}/contents/{path}. */
    public static SaveResult updateFile(
            JournalSyncConfig config,
            String targetPath,
            String content,
            String sha,
            String commitMessage) throws JournalFetchException {
        if (config == null) {
            throw new IllegalArgumentException("config must not be null");
        }
        if (!config.hasToken()) {
            throw new JournalFetchException(
                    401,
                    "Saving requires a GitHub token. Add one in GitHub settings.");
        }

        String safeContent = content == null ? "" : content;
        String pathLabel = (targetPath == null || targetPath.trim().isEmpty())
                ? JournalSyncConfig.DEFAULT_PATH
                : targetPath.trim();
        String message = (commitMessage == null || commitMessage.trim().isEmpty())
                ? ("Update " + pathLabel + " from Minimal Alarm")
                : commitMessage.trim();
        String payload = buildUpdatePayload(message, safeContent, config.branch, sha);
        byte[] payloadBytes = payload.getBytes(StandardCharsets.UTF_8);

        HttpURLConnection conn = null;
        try {
            conn = openConnection(
                    config.buildContentsWriteUrlForPath(targetPath),
                    "PUT",
                    config,
                    "application/vnd.github+json");
            conn.setRequestProperty("Content-Type", "application/json; charset=utf-8");
            conn.setDoOutput(true);
            conn.setFixedLengthStreamingMode(payloadBytes.length);
            try (OutputStream os = conn.getOutputStream()) {
                os.write(payloadBytes);
            }

            int code = conn.getResponseCode();
            if (code == HttpURLConnection.HTTP_OK || code == HttpURLConnection.HTTP_CREATED) {
                String body = readStream(conn.getInputStream(), MAX_BODY_BYTES);
                String contentObj = extractJsonObjectField(body, "content");
                String newSha = extractTopLevelJsonStringField(contentObj, "sha");
                if (newSha == null || newSha.trim().isEmpty()) {
                    newSha = extractTopLevelJsonStringField(body, "sha");
                }
                if (newSha == null || newSha.trim().isEmpty()) {
                    newSha = sha == null ? "" : sha;
                }
                String commitObj = extractJsonObjectField(body, "commit");
                String commitSha = extractTopLevelJsonStringField(commitObj, "sha");
                return new SaveResult(newSha, commitSha, safeContent);
            }

            String errBody = readStream(conn.getErrorStream(), MAX_ERROR_BYTES);
            String apiMessage = extractJsonStringField(errBody, "message");
            String rateRemaining = conn.getHeaderField("X-RateLimit-Remaining");
            throw new JournalFetchException(
                    code,
                    buildWriteErrorMessage(code, apiMessage, rateRemaining, config, targetPath));
        } catch (JournalFetchException e) {
            throw e;
        } catch (IOException e) {
            throw networkError("writing", e);
        } finally {
            if (conn != null) {
                conn.disconnect();
            }
        }
    }

    private static HttpURLConnection openConnection(
            String urlStr,
            String method,
            JournalSyncConfig config,
            String accept) throws IOException {
        URL url = new URL(urlStr);
        HttpURLConnection conn = (HttpURLConnection) url.openConnection();
        conn.setRequestMethod(method);
        conn.setConnectTimeout(CONNECT_TIMEOUT_MS);
        conn.setReadTimeout(READ_TIMEOUT_MS);
        conn.setRequestProperty("Accept", accept);
        conn.setRequestProperty("X-GitHub-Api-Version", "2022-11-28");
        conn.setRequestProperty("User-Agent", "hlconv-minimal-alarm");
        if (config.hasToken()) {
            conn.setRequestProperty("Authorization", "Bearer " + config.token);
        }
        return conn;
    }

    private static JournalFetchException buildReadException(
            HttpURLConnection conn,
            int code,
            JournalSyncConfig config,
            String targetPath) throws IOException {
        String errBody = readStream(conn.getErrorStream(), MAX_ERROR_BYTES);
        String apiMessage = extractJsonStringField(errBody, "message");
        String rateRemaining = conn.getHeaderField("X-RateLimit-Remaining");
        return new JournalFetchException(
                code,
                buildErrorMessage(code, apiMessage, rateRemaining, config, targetPath));
    }

    private static JournalFetchException networkError(String action, IOException e) {
        String detail = e.getMessage();
        String msg = (detail == null || detail.trim().isEmpty())
                ? ("Network error while " + action + " GitHub")
                : ("Network error: " + detail);
        return new JournalFetchException(0, msg, e);
    }

    private static String decodeBase64(String content) throws JournalFetchException {
        try {
            byte[] bytes = Base64.getMimeDecoder().decode(content);
            return new String(bytes, StandardCharsets.UTF_8);
        } catch (IllegalArgumentException e) {
            throw new JournalFetchException(0, "Could not decode GitHub base64 content", e);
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

    private static String buildWriteErrorMessage(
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
            return "GitHub blocked write access (403). Check token Contents write permission.";
        }
        if (code == 404) {
            String pathLabel = (targetPath == null || targetPath.trim().isEmpty())
                    ? "File"
                    : targetPath.trim();
            return "Could not save " + pathLabel + " (404) in " + config.repoSlug()
                    + ". Check repo, branch, and token permissions.";
        }
        if (code == 409) {
            return "File changed on GitHub (409). Tap Load to refresh before saving.";
        }
        if (code == 422) {
            if (apiMessage != null && !apiMessage.trim().isEmpty()) {
                return "GitHub rejected the save (422): " + apiMessage;
            }
            return "GitHub rejected the save (422). Tap Load and try again.";
        }
        if (apiMessage != null && !apiMessage.trim().isEmpty()) {
            return "GitHub error " + code + ": " + apiMessage;
        }
        return "GitHub error " + code;
    }

    /** Build the JSON body for a GitHub Contents API PUT request. */
    public static String buildUpdatePayload(
            String message,
            String content,
            String branch,
            String sha) {
        String safeMessage = message == null ? "" : message;
        String safeContent = content == null ? "" : content;
        String encoded = Base64.getEncoder().encodeToString(
                safeContent.getBytes(StandardCharsets.UTF_8));
        StringBuilder sb = new StringBuilder();
        sb.append("{\"message\":").append(quoteJsonString(safeMessage));
        sb.append(",\"content\":").append(quoteJsonString(encoded));
        if (branch != null && !branch.trim().isEmpty()) {
            sb.append(",\"branch\":").append(quoteJsonString(branch.trim()));
        }
        if (sha != null && !sha.trim().isEmpty()) {
            sb.append(",\"sha\":").append(quoteJsonString(sha.trim()));
        }
        sb.append('}');
        return sb.toString();
    }

    /** Escape a string as a JSON string literal. */
    public static String quoteJsonString(String value) {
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
    public static String extractTopLevelJsonStringField(String json, String fieldName) {
        int valuePos = findTopLevelFieldValueStart(json, fieldName);
        if (valuePos < 0 || json.charAt(valuePos) != '"') {
            return null;
        }
        return readJsonString(json, valuePos + 1);
    }

    /** Extract a top-level JSON object field as its raw {...} text. */
    public static String extractJsonObjectField(String json, String fieldName) {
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
