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

    public final String apiBaseUrl;
    public final String owner;
    public final String repo;
    public final String branch;
    public final String filePath;
    public final String token;

    public JournalSyncConfig(
            String apiBaseUrl,
            String owner,
            String repo,
            String branch,
            String filePath,
            String token) {
        this.apiBaseUrl = trimTrailingSlashes(orDefault(apiBaseUrl, DEFAULT_API_BASE));
        this.owner = orDefault(owner, DEFAULT_OWNER);
        this.repo = orDefault(repo, DEFAULT_REPO);
        this.branch = orDefault(branch, DEFAULT_BRANCH);
        this.filePath = trimLeadingSlashes(orDefault(filePath, DEFAULT_PATH));
        this.token = token == null ? "" : token.trim();
    }

    public static JournalSyncConfig defaults() {
        return new JournalSyncConfig(
                DEFAULT_API_BASE,
                DEFAULT_OWNER,
                DEFAULT_REPO,
                DEFAULT_BRANCH,
                DEFAULT_PATH,
                "");
    }

    public String repoSlug() {
        return owner + "/" + repo;
    }

    public boolean hasToken() {
        return !token.isEmpty();
    }

    /** Build the GitHub Contents API URL for the configured file and branch. */
    public String buildContentsUrl() {
        StringBuilder url = new StringBuilder();
        url.append(apiBaseUrl)
                .append("/repos/")
                .append(encodeSegment(owner))
                .append('/')
                .append(encodeSegment(repo))
                .append("/contents");

        String[] parts = filePath.split("/");
        for (String part : parts) {
            if (!part.isEmpty()) {
                url.append('/').append(encodeSegment(part));
            }
        }
        url.append("?ref=").append(encodeSegment(branch));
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

    private static String trimLeadingSlashes(String value) {
        String s = value;
        while (s.startsWith("/")) {
            s = s.substring(1);
        }
        return s.isEmpty() ? DEFAULT_PATH : s;
    }

    private static String encodeSegment(String raw) {
        try {
            return URLEncoder.encode(raw, StandardCharsets.UTF_8.name()).replace("+", "%20");
        } catch (UnsupportedEncodingException e) {
            throw new IllegalStateException("UTF-8 missing", e);
        }
    }
}
