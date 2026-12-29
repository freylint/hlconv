package com.hlconv.alarm;

import android.app.Activity;
import android.app.AlertDialog;
import android.view.LayoutInflater;
import android.view.View;
import android.widget.EditText;

/** Shows the dialog to edit or reset GitHub sync settings. */
public final class GitHubSettingsDialog {
    /** Called after GitHub settings are saved or reset to defaults. */
    public interface OnSettingsSavedListener {
        void onSettingsSaved(JournalSyncConfig config);
    }

    private GitHubSettingsDialog() {}

    /** Open the GitHub settings dialog and report saved settings to listener. */
    public static void show(Activity activity, OnSettingsSavedListener listener) {
        View dialogView = LayoutInflater.from(activity).inflate(R.layout.dialog_github_settings, null);
        EditText ownerInput = dialogView.findViewById(R.id.et_github_owner);
        EditText repoInput = dialogView.findViewById(R.id.et_github_repo);
        EditText branchInput = dialogView.findViewById(R.id.et_github_branch);
        EditText pathInput = dialogView.findViewById(R.id.et_github_path);
        EditText remindersPathInput = dialogView.findViewById(R.id.et_github_reminders_path);
        EditText tokenInput = dialogView.findViewById(R.id.et_github_token);

        JournalSyncConfig current = JournalSyncStore.loadConfig(activity);
        ownerInput.setText(current.owner);
        repoInput.setText(current.repo);
        branchInput.setText(current.branch);
        pathInput.setText(current.filePath);
        remindersPathInput.setText(current.remindersPath);
        tokenInput.setText(current.token);

        new AlertDialog.Builder(activity)
                .setTitle(R.string.github_dialog_title)
                .setView(dialogView)
                .setPositiveButton(R.string.btn_save, (dialog, which) -> {
                    JournalSyncConfig next = new JournalSyncConfig(
                            JournalSyncConfig.DEFAULT_API_BASE,
                            ownerInput.getText().toString(),
                            repoInput.getText().toString(),
                            branchInput.getText().toString(),
                            pathInput.getText().toString(),
                            remindersPathInput.getText().toString(),
                            tokenInput.getText().toString());
                    saveAndNotify(activity, next, listener);
                })
                .setNeutralButton(R.string.btn_defaults, (dialog, which) ->
                        saveAndNotify(activity, JournalSyncConfig.defaults(), listener))
                .setNegativeButton(R.string.btn_cancel, null)
                .show();
    }

    private static void saveAndNotify(
            Activity activity,
            JournalSyncConfig config,
            OnSettingsSavedListener listener) {
        JournalSyncConfig saved = JournalSyncStore.saveConfig(activity, config);
        ReminderPollScheduler.ensureScheduled(activity);
        JournalSyncStore.saveLastStatus(
                activity,
                activity.getString(R.string.sync_settings_saved, saved.repoSlug()));
        if (listener != null) {
            listener.onSettingsSaved(saved);
        }
    }
}
