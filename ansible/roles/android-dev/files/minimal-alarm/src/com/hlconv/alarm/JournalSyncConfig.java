package com.hlconv.alarm;

import java.io.UnsupportedEncodingException;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;

/** Settings for fetching the journal file from the GitHub API. */
public final class JournalSyncConfig {
    public static final String DEFAULT_API_BASE = "https://api.github.com";
    public static final String DEFAULT_OWNER = "freylint";
    public static final String DEFAULT_REPO = "journal";
    public static final String DEFAULT_BRANCH = "main";
    public static final String DEFAULT_PATH = "journal.qmd";
    public static final String DEFAULT_REMINDERS_PATH = "reminders.md";

    public final String apiBaseUrl;
    public final String owner;
    public final String repo;
    public final String branch;
    public final String filePath;
    public final String remindersPath;
    public final String token;

    public JournalSyncConfig(
            String apiBaseUrl,
            String owner,
            String repo,
            String branch,
            String filePath,
            String token) {
        this(apiBaseUrl, owner, repo, branch, filePath, DEFAULT_REMINDERS_PATH, token);
    }

    public JournalSyncConfig(
            String apiBaseUrl,
            String owner,
            String repo,
            String branch,
            String filePath,
            String remindersPath,
            String token) {
        this.apiBaseUrl = trimTrailingSlashes(orDefault(apiBaseUrl, DEFAULT_API_BASE));
        this.owner = orDefault(owner, DEFAULT_OWNER);
        this.repo = orDefault(repo, DEFAULT_REPO);
        this.branch = orDefault(branch, DEFAULT_BRANCH);
        this.filePath = trimLeadingSlashes(orDefault(filePath, DEFAULT_PATH), DEFAULT_PATH);
        this.remindersPath = trimLeadingSlashes(
                orDefault(remindersPath, DEFAULT_REMINDERS_PATH),
                DEFAULT_REMINDERS_PATH);
        this.token = token == null ? "" : token.trim();
    }

    public static JournalSyncConfig defaults() {
        return new JournalSyncConfig(
                DEFAULT_API_BASE,
                DEFAULT_OWNER,
                DEFAULT_REPO,
                DEFAULT_BRANCH,
                DEFAULT_PATH,
                DEFAULT_REMINDERS_PATH,
                "");
    }

    public String repoSlug() {
        return owner + "/" + repo;
    }

    public boolean hasToken() {
        return !token.isEmpty();
    }

    /** Key that identifies the target file without the token. */
    public String targetKey() {
        return apiBaseUrl + "|" + owner + "|" + repo + "|" + branch + "|" + filePath;
    }

    /** Build the GitHub Contents API URL for the configured journal file and branch. */
    public String buildContentsUrl() {
        return buildContentsUrlForPath(filePath);
    }

    /** Build the GitHub Contents API URL for writing the configured journal file. */
    public String buildContentsWriteUrl() {
        return buildContentsWriteUrlForPath(filePath);
    }

    /** Build the GitHub Contents API URL for the configured reminders file and branch. */
    public String buildRemindersContentsUrl() {
        return buildContentsUrlForPath(remindersPath);
    }

    /** Build the GitHub Contents API URL for reading any file path in this repo and branch. */
    public String buildContentsUrlForPath(String targetPath) {
        return buildContentsWriteUrlForPath(targetPath) + "?ref=" + encodeSegment(branch);
    }

    /** Build the GitHub Contents API URL for writing any file path without a ref query. */
    public String buildContentsWriteUrlForPath(String targetPath) {
        String normalizedPath = trimLeadingSlashes(orDefault(targetPath, DEFAULT_PATH), DEFAULT_PATH);
        StringBuilder url = new StringBuilder();
        url.append(apiBaseUrl)
                .append("/repos/")
                .append(encodeSegment(owner))
                .append('/')
                .append(encodeSegment(repo))
                .append("/contents");

        String[] parts = normalizedPath.split("/");
        for (String part : parts) {
            if (!part.isEmpty()) {
                url.append('/').append(encodeSegment(part));
            }
        }
        return url.toString();
    }

    private static String orDefault(String value, String fallback) {
        if (value == null) {
            return fallback;
        }
        String trimmed = value.trim();
        return trimmed.isEmpty() ? fallback : trimmed;
    }

    private static String trimTrailingSlashes(String value) {
        String s = value;
        while (s.endsWith("/")) {
            s = s.substring(0, s.length() - 1);
        }
        return s.isEmpty() ? DEFAULT_API_BASE : s;
    }

    private static String trimLeadingSlashes(String value, String fallback) {
        String s = value;
        while (s.startsWith("/")) {
            s = s.substring(1);
        }
        return s.isEmpty() ? fallback : s;
    }

    private static String encodeSegment(String raw) {
        try {
            return URLEncoder.encode(raw, StandardCharsets.UTF_8.name()).replace("+", "%20");
        } catch (UnsupportedEncodingException e) {
            throw new IllegalStateException("UTF-8 missing", e);
        }
    }
}
