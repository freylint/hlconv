package com.hlconv.alarm;

import android.content.Context;
import android.content.SharedPreferences;

/** Stores GitHub journal sync settings and last sync status. */
public final class JournalSyncStore {
    private static final String PREFS_NAME = "minimal_alarm_sync_prefs";
    private static final String KEY_OWNER = "github_owner";
    private static final String KEY_REPO = "github_repo";
    private static final String KEY_BRANCH = "github_branch";
    private static final String KEY_PATH = "github_path";
    private static final String KEY_REMINDERS_PATH = "github_reminders_path";
    private static final String KEY_TOKEN = "github_token";
    private static final String KEY_LAST_STATUS = "last_sync_status";
    private static final String KEY_REMINDERS_ETAG = "reminders_etag";

    private JournalSyncStore() {}

    private static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
    }

    /** Load saved GitHub settings, falling back to defaults when blank. */
    public static synchronized JournalSyncConfig loadConfig(Context context) {
        SharedPreferences p = prefs(context);
        return new JournalSyncConfig(
                JournalSyncConfig.DEFAULT_API_BASE,
                p.getString(KEY_OWNER, JournalSyncConfig.DEFAULT_OWNER),
                p.getString(KEY_REPO, JournalSyncConfig.DEFAULT_REPO),
                p.getString(KEY_BRANCH, JournalSyncConfig.DEFAULT_BRANCH),
                p.getString(KEY_PATH, JournalSyncConfig.DEFAULT_PATH),
                p.getString(KEY_REMINDERS_PATH, JournalSyncConfig.DEFAULT_REMINDERS_PATH),
                p.getString(KEY_TOKEN, ""));
    }

    /** Save GitHub settings and return the normalized config. */
    public static synchronized JournalSyncConfig saveConfig(
            Context context,
            JournalSyncConfig config) {
        JournalSyncConfig previous = loadConfig(context);
        JournalSyncConfig normalized = config == null ? JournalSyncConfig.defaults() : config;
        boolean remindersTargetChanged = !previous.owner.equals(normalized.owner)
                || !previous.repo.equals(normalized.repo)
                || !previous.branch.equals(normalized.branch)
                || !previous.remindersPath.equals(normalized.remindersPath);

        SharedPreferences.Editor editor = prefs(context).edit()
                .putString(KEY_OWNER, normalized.owner)
                .putString(KEY_REPO, normalized.repo)
                .putString(KEY_BRANCH, normalized.branch)
                .putString(KEY_PATH, normalized.filePath)
                .putString(KEY_REMINDERS_PATH, normalized.remindersPath)
                .putString(KEY_TOKEN, normalized.token);
        if (remindersTargetChanged) {
            editor.remove(KEY_REMINDERS_ETAG);
        }
        editor.apply();
        return normalized;
    }

    /** Read the last sync status line, or an empty string if never synced. */
    public static synchronized String loadLastStatus(Context context) {
        return prefs(context).getString(KEY_LAST_STATUS, "");
    }

    /** Save the latest sync status line. */
    public static synchronized void saveLastStatus(Context context, String status) {
        prefs(context).edit()
                .putString(KEY_LAST_STATUS, status == null ? "" : status)
                .apply();
    }

    /** Read the cached ETag for reminders.md, or an empty string if unset. */
    public static synchronized String loadRemindersEtag(Context context) {
        return prefs(context).getString(KEY_REMINDERS_ETAG, "");
    }

    /** Save the latest ETag for reminders.md. */
    public static synchronized void saveRemindersEtag(Context context, String etag) {
        prefs(context).edit()
                .putString(KEY_REMINDERS_ETAG, etag == null ? "" : etag)
                .apply();
    }
}
