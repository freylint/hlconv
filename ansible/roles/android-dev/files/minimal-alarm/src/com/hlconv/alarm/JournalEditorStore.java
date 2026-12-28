package com.hlconv.alarm;

import android.content.Context;
import android.content.SharedPreferences;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;

/** Saves journal editor drafts and GitHub file SHAs on disk. */
public final class JournalEditorStore {
    private static final String PREFS_NAME = "minimal_alarm_editor_prefs";
    private static final String KEY_LOADED = "editor_loaded";
    private static final String KEY_SHA = "editor_sha";
    private static final String KEY_TARGET_KEY = "editor_target_key";
    private static final String KEY_STATUS = "editor_status";
    private static final String FILE_BASELINE = "journal_editor_baseline.txt";
    private static final String FILE_DRAFT = "journal_editor_draft.txt";

    private JournalEditorStore() {}

    private static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
    }

    /** Load cached editor state, or return a fresh state if the target file changed. */
    public static synchronized JournalEditorState load(Context context, JournalSyncConfig config) {
        SharedPreferences p = prefs(context);
        boolean loaded = p.getBoolean(KEY_LOADED, false);
        if (!loaded) {
            return new JournalEditorState();
        }
        String savedTarget = p.getString(KEY_TARGET_KEY, "");
        String currentTarget = config == null ? "" : config.targetKey();
        if (!currentTarget.isEmpty() && !savedTarget.equals(currentTarget)) {
            clear(context);
            return new JournalEditorState();
        }

        String sha = p.getString(KEY_SHA, "");
        String status = p.getString(KEY_STATUS, "");
        String baseline = readTextFile(new File(context.getFilesDir(), FILE_BASELINE));
        String draft = readTextFile(new File(context.getFilesDir(), FILE_DRAFT));
        if (baseline == null || draft == null) {
            clear(context);
            return new JournalEditorState();
        }
        return JournalEditorState.restore(true, savedTarget, sha, baseline, draft, status);
    }

    /** Save the current editor state and draft text to disk. */
    public static synchronized void save(Context context, JournalEditorState state) {
        if (state == null || !state.isLoaded()) {
            return;
        }
        writeTextFile(new File(context.getFilesDir(), FILE_BASELINE), state.getLoadedContent());
        writeTextFile(new File(context.getFilesDir(), FILE_DRAFT), state.getCurrentContent());
        prefs(context).edit()
                .putBoolean(KEY_LOADED, true)
                .putString(KEY_TARGET_KEY, state.getTargetKey())
                .putString(KEY_SHA, state.getSha())
                .putString(KEY_STATUS, state.getStatusMessage())
                .apply();
    }

    /** Remove cached editor state and draft files. */
    public static synchronized void clear(Context context) {
        prefs(context).edit().clear().apply();
        deleteQuietly(new File(context.getFilesDir(), FILE_BASELINE));
        deleteQuietly(new File(context.getFilesDir(), FILE_DRAFT));
    }

    private static String readTextFile(File file) {
        if (!file.exists()) {
            return null;
        }
        try (FileInputStream in = new FileInputStream(file);
             ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            byte[] buf = new byte[8192];
            int n;
            while ((n = in.read(buf)) != -1) {
                out.write(buf, 0, n);
            }
            return new String(out.toByteArray(), StandardCharsets.UTF_8);
        } catch (IOException e) {
            return null;
        }
    }

    private static void writeTextFile(File file, String text) {
        byte[] bytes = (text == null ? "" : text).getBytes(StandardCharsets.UTF_8);
        try (FileOutputStream out = new FileOutputStream(file)) {
            out.write(bytes);
        } catch (IOException ignored) {
            // Best-effort draft persistence.
        }
    }

    private static void deleteQuietly(File file) {
        if (file.exists()) {
            file.delete();
        }
    }
}
