package com.hlconv.alarm;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Bundle;
import android.text.Editable;
import android.text.TextWatcher;
import android.view.LayoutInflater;
import android.view.MotionEvent;
import android.view.View;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.Switch;
import android.widget.TextView;
import android.widget.TimePicker;
import java.util.List;
import java.util.TimeZone;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Main screen for editing journal.qmd and managing alarms. */
public final class MainActivity extends Activity {
    private static final int REQUEST_NOTIFICATIONS = 3001;

    private TextView statusView;
    private TextView syncStatusView;
    private TextView remindersStatusView;
    private TextView journalTitleView;
    private TextView journalStatusView;
    private EditText journalEditorInput;
    private Button journalLoadButton;
    private Button journalSaveButton;
    private TimePicker timePicker;
    private EditText labelInput;
    private Button disableAllButton;
    private Button syncJournalButton;
    private Button stopButton;
    private LinearLayout alarmsContainer;
    private TextView emptyAlarmsView;
    private JournalEditorState editorState;
    private boolean suppressEditorWatcher = false;
    private final ExecutorService syncExecutor = Executors.newSingleThreadExecutor();
    private final ExecutorService editorExecutor = Executors.newSingleThreadExecutor();
    private boolean syncing = false;
    private boolean lastScheduleInexact = false;
    private boolean receiverRegistered = false;

    private final BroadcastReceiver uiRefreshReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            refreshUi();
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_main);

        statusView = findViewById(R.id.tv_status);
        syncStatusView = findViewById(R.id.tv_sync_status);
        remindersStatusView = findViewById(R.id.tv_reminders_status);
        journalTitleView = findViewById(R.id.tv_journal_editor_title);
        journalStatusView = findViewById(R.id.tv_journal_editor_status);
        journalEditorInput = findViewById(R.id.et_journal_editor);
        journalLoadButton = findViewById(R.id.btn_journal_load);
        journalSaveButton = findViewById(R.id.btn_journal_save);
        timePicker = findViewById(R.id.time_picker);
        timePicker.setIs24HourView(true);
        labelInput = findViewById(R.id.et_label);

        Button addButton = findViewById(R.id.btn_add);
        disableAllButton = findViewById(R.id.btn_disable_all);
        syncJournalButton = findViewById(R.id.btn_sync_journal);
        Button githubSettingsButton = findViewById(R.id.btn_github_settings);
        Button flashcardsButton = findViewById(R.id.btn_flashcards);
        stopButton = findViewById(R.id.btn_stop);

        alarmsContainer = findViewById(R.id.list_alarms);
        emptyAlarmsView = findViewById(R.id.tv_empty);

        setupJournalEditor();

        addButton.setOnClickListener(v -> onAddAlarm());
        disableAllButton.setOnClickListener(v -> onDisableAll());
        syncJournalButton.setOnClickListener(v -> onSyncJournal());
        githubSettingsButton.setOnClickListener(v -> onOpenGitHubSettings());
        flashcardsButton.setOnClickListener(v -> startActivity(new Intent(this, FlashcardActivity.class)));
        stopButton.setOnClickListener(v -> onStopAlarm());
        remindersStatusView.setOnClickListener(v -> onOpenRemindersDialog());

        ReminderPollScheduler.ensureScheduled(this);
        requestNotificationPermissionIfNeeded();
        if (!editorState.isLoaded()) {
            loadJournalFromGitHub();
        }
    }

    private void setupJournalEditor() {
        JournalSyncConfig config = JournalSyncStore.loadConfig(this);
        editorState = JournalEditorStore.load(this, config);

        suppressEditorWatcher = true;
        journalEditorInput.setText(editorState.getCurrentContent());
        suppressEditorWatcher = false;

        // Keep vertical drags inside the multi-line box instead of scrolling the whole screen.
        journalEditorInput.setOnTouchListener((v, event) -> {
            if (v.hasFocus() && v.getParent() != null) {
                int action = event.getActionMasked();
                boolean disallow = action != MotionEvent.ACTION_UP
                        && action != MotionEvent.ACTION_CANCEL;
                v.getParent().requestDisallowInterceptTouchEvent(disallow);
            }
            return false;
        });

        journalEditorInput.addTextChangedListener(new TextWatcher() {
            @Override
            public void beforeTextChanged(CharSequence s, int start, int count, int after) {}

            @Override
            public void onTextChanged(CharSequence s, int start, int before, int count) {}

            @Override
            public void afterTextChanged(Editable s) {
                if (suppressEditorWatcher) {
                    return;
                }
                editorState.onTextChanged(s == null ? "" : s.toString());
                refreshEditorUi();
            }
        });

        journalLoadButton.setOnClickListener(v -> onJournalLoadClicked());
        journalSaveButton.setOnClickListener(v -> onJournalSaveClicked());
        refreshEditorUi();
    }

    @Override
    protected void onStart() {
        super.onStart();
        IntentFilter filter = new IntentFilter(AlarmScheduler.ACTION_ALARMS_CHANGED);
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(uiRefreshReceiver, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            registerReceiver(uiRefreshReceiver, filter);
        }
        receiverRegistered = true;
    }

    @Override
    protected void onResume() {
        super.onResume();
        refreshUi();
    }

    @Override
    protected void onPause() {
        JournalEditorStore.save(this, editorState);
        super.onPause();
    }

    @Override
    protected void onStop() {
        if (receiverRegistered) {
            unregisterReceiver(uiRefreshReceiver);
            receiverRegistered = false;
        }
        super.onStop();
    }

    @Override
    protected void onDestroy() {
        syncExecutor.shutdownNow();
        editorExecutor.shutdownNow();
        super.onDestroy();
    }

    private void onAddAlarm() {
        int hour = timePicker.getHour();
        int minute = timePicker.getMinute();
        String label = labelInput.getText().toString();
        long triggerAt = AlarmSchedule.nextTriggerMillis(
                hour,
                minute,
                System.currentTimeMillis(),
                TimeZone.getDefault());

        AlarmItem created = AlarmStore.add(this, hour, minute, label, triggerAt);
        lastScheduleInexact = !AlarmScheduler.schedule(this, created);
        labelInput.setText("");
        refreshUi();
    }

    private void onToggleAlarm(AlarmItem item, boolean enabled) {
        if (enabled) {
            long triggerAt = AlarmSchedule.nextTriggerMillis(
                    item.hour,
                    item.minute,
                    System.currentTimeMillis(),
                    TimeZone.getDefault());
            AlarmItem updated = AlarmStore.setEnabled(this, item.id, true, triggerAt);
            if (updated != null) {
                lastScheduleInexact = !AlarmScheduler.schedule(this, updated);
            }
        } else {
            AlarmScheduler.cancel(this, item.id);
            AlarmStore.setEnabled(this, item.id, false, 0L);
            lastScheduleInexact = false;
        }
        refreshUi();
    }

    private void onDeleteAlarm(AlarmItem item) {
        AlarmScheduler.cancel(this, item.id);
        AlarmStore.remove(this, item.id);
        refreshUi();
    }

    private void onDisableAll() {
        List<AlarmItem> alarms = AlarmStore.loadAll(this);
        AlarmScheduler.cancelAll(this, alarms);
        AlarmStore.disableAll(this);
        lastScheduleInexact = false;
        refreshUi();
    }

    private void onStopAlarm() {
        Intent stopIntent = new Intent(this, AlarmService.class);
        stopIntent.setAction(AlarmService.ACTION_STOP);
        startService(stopIntent);
        stopButton.setVisibility(View.GONE);
        refreshUi();
    }

    private void onSyncJournal() {
        if (syncing) {
            return;
        }
        syncing = true;
        refreshSyncStatusUi();
        syncExecutor.execute(() -> {
            JournalSyncManager.SyncOutcome outcome = JournalSyncManager.syncNow(MainActivity.this);
            runOnUiThread(() -> {
                if (isFinishing() || isDestroyed()) {
                    return;
                }
                syncing = false;
                if (outcome.success && outcome.anyInexact) {
                    lastScheduleInexact = true;
                }
                refreshUi();
            });
        });
    }

    private void onOpenGitHubSettings() {
        View dialogView = LayoutInflater.from(this).inflate(R.layout.dialog_github_settings, null);
        EditText ownerInput = dialogView.findViewById(R.id.et_github_owner);
        EditText repoInput = dialogView.findViewById(R.id.et_github_repo);
        EditText branchInput = dialogView.findViewById(R.id.et_github_branch);
        EditText pathInput = dialogView.findViewById(R.id.et_github_path);
        EditText remindersPathInput = dialogView.findViewById(R.id.et_github_reminders_path);
        EditText tokenInput = dialogView.findViewById(R.id.et_github_token);

        JournalSyncConfig current = JournalSyncStore.loadConfig(this);
        ownerInput.setText(current.owner);
        repoInput.setText(current.repo);
        branchInput.setText(current.branch);
        pathInput.setText(current.filePath);
        remindersPathInput.setText(current.remindersPath);
        tokenInput.setText(current.token);

        new AlertDialog.Builder(this)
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
                    JournalSyncConfig saved = JournalSyncStore.saveConfig(MainActivity.this, next);
                    ReminderPollScheduler.ensureScheduled(MainActivity.this);
                    handleEditorTargetChange(saved);
                    JournalSyncStore.saveLastStatus(
                            MainActivity.this,
                            getString(R.string.sync_settings_saved, saved.repoSlug()));
                    refreshSyncStatusUi();
                })
                .setNeutralButton(R.string.btn_defaults, (dialog, which) -> {
                    JournalSyncConfig defaults = JournalSyncConfig.defaults();
                    JournalSyncStore.saveConfig(MainActivity.this, defaults);
                    ReminderPollScheduler.ensureScheduled(MainActivity.this);
                    handleEditorTargetChange(defaults);
                    JournalSyncStore.saveLastStatus(
                            MainActivity.this,
                            getString(R.string.sync_settings_saved, defaults.repoSlug()));
                    refreshSyncStatusUi();
                })
                .setNegativeButton(R.string.btn_cancel, null)
                .show();
    }

    private void onOpenRemindersDialog() {
        List<JournalReminderParser.ParsedReminder> active =
                ReminderStore.loadActiveReminders(this);
        String body;
        if (active.isEmpty()) {
            body = getString(R.string.reminders_dialog_empty);
        } else {
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < active.size(); i++) {
                JournalReminderParser.ParsedReminder item = active.get(i);
                if (i > 0) {
                    sb.append("\n\n");
                }
                sb.append("- ").append(item.message);
                if (!item.timestamp.isEmpty()) {
                    sb.append("\n  (").append(item.timestamp).append(")");
                }
            }
            body = sb.toString();
        }

        new AlertDialog.Builder(this)
                .setTitle(R.string.reminders_dialog_title)
                .setMessage(body)
                .setPositiveButton(R.string.btn_check_now, (dialog, which) -> onCheckRemindersNow())
                .setNegativeButton(R.string.btn_close, null)
                .show();
    }

    private void onCheckRemindersNow() {
        if (syncing) {
            return;
        }
        syncing = true;
        refreshSyncStatusUi();
        syncExecutor.execute(() -> {
            JournalSyncManager.syncRemindersOnly(MainActivity.this, true);
            runOnUiThread(() -> {
                if (isFinishing() || isDestroyed()) {
                    return;
                }
                syncing = false;
                refreshUi();
            });
        });
    }

    private void onJournalLoadClicked() {
        if (!editorState.canLoad()) {
            return;
        }
        if (editorState.needsReloadConfirmation()) {
            new AlertDialog.Builder(this)
                    .setTitle(R.string.journal_reload_title)
                    .setMessage(R.string.journal_reload_message)
                    .setPositiveButton(R.string.btn_reload, (dialog, which) -> loadJournalFromGitHub())
                    .setNegativeButton(R.string.btn_cancel, null)
                    .show();
            return;
        }
        loadJournalFromGitHub();
    }

    private void loadJournalFromGitHub() {
        if (!editorState.canLoad()) {
            return;
        }
        editorState.onLoadStarted();
        refreshEditorUi();
        editorExecutor.execute(() -> {
            JournalSyncManager.EditorLoadOutcome outcome =
                    JournalSyncManager.loadJournalDocument(MainActivity.this);
            runOnUiThread(() -> {
                if (isFinishing() || isDestroyed()) {
                    return;
                }
                if (outcome.success) {
                    editorState.onLoadSucceeded(outcome.targetKey, outcome.content, outcome.sha);
                    suppressEditorWatcher = true;
                    journalEditorInput.setText(outcome.content);
                    suppressEditorWatcher = false;
                    JournalEditorStore.save(MainActivity.this, editorState);
                } else {
                    editorState.onLoadFailed(outcome.errorMessage);
                }
                refreshEditorUi();
            });
        });
    }

    private void onJournalSaveClicked() {
        if (!editorState.canSave()) {
            return;
        }
        String contentToSave = editorState.getCurrentContent();
        String expectedSha = editorState.getSha();
        editorState.onSaveStarted();
        refreshEditorUi();
        editorExecutor.execute(() -> {
            JournalSyncManager.EditorSaveOutcome outcome =
                    JournalSyncManager.saveJournalDocument(
                            MainActivity.this,
                            contentToSave,
                            expectedSha);
            runOnUiThread(() -> {
                if (isFinishing() || isDestroyed()) {
                    return;
                }
                if (outcome.success) {
                    editorState.onSaveSucceeded(
                            outcome.savedContent,
                            outcome.newSha,
                            outcome.commitSha);
                    JournalEditorStore.save(MainActivity.this, editorState);
                } else {
                    editorState.onSaveFailed(outcome.errorMessage);
                }
                refreshEditorUi();
            });
        });
    }

    private void handleEditorTargetChange(JournalSyncConfig nextConfig) {
        if (editorState.onTargetChanged(nextConfig.targetKey())) {
            JournalEditorStore.clear(this);
            suppressEditorWatcher = true;
            journalEditorInput.setText("");
            suppressEditorWatcher = false;
        }
        refreshEditorUi();
    }

    private void refreshEditorUi() {
        JournalSyncConfig config = JournalSyncStore.loadConfig(this);
        journalTitleView.setText(editorState.formatTitle(config.filePath));
        String status = editorState.getStatusMessage();
        if (status.isEmpty()) {
            journalStatusView.setText(R.string.journal_editor_status_idle);
        } else {
            journalStatusView.setText(status);
        }
        journalLoadButton.setEnabled(editorState.canLoad());
        journalSaveButton.setEnabled(editorState.canSave());
        journalEditorInput.setEnabled(!editorState.isBusy());
    }

    private void refreshUi() {
        List<AlarmItem> alarms = AlarmStore.loadAll(this);
        renderAlarms(alarms);

        int enabledCount = AlarmList.countEnabled(alarms);
        disableAllButton.setEnabled(enabledCount > 0);

        if (AlarmService.isRinging()) {
            String summary = AlarmService.getRingingSummary();
            if (summary.isEmpty()) {
                statusView.setText(R.string.status_ringing);
            } else {
                statusView.setText(getString(R.string.status_ringing_detail, summary));
            }
        } else if (enabledCount > 0) {
            AlarmItem next = AlarmList.nextEnabledAlarm(alarms);
            String nextTime = next != null ? next.formattedTime() : "--:--";
            String base = enabledCount == 1
                    ? getString(R.string.status_one_set, nextTime)
                    : getString(R.string.status_many_set, enabledCount, nextTime);
            if (lastScheduleInexact) {
                statusView.setText(base + getString(R.string.status_inexact_note));
            } else {
                statusView.setText(base);
            }
        } else {
            lastScheduleInexact = false;
            statusView.setText(R.string.status_idle);
        }
        updateStopButton();
        refreshSyncStatusUi();
    }

    private void refreshSyncStatusUi() {
        syncJournalButton.setEnabled(!syncing);
        if (syncing) {
            syncStatusView.setText(R.string.sync_in_progress);
            return;
        }
        String lastStatus = JournalSyncStore.loadLastStatus(this);
        if (lastStatus.isEmpty()) {
            syncStatusView.setText(R.string.sync_status_idle);
        } else {
            syncStatusView.setText(getString(R.string.sync_status_default, lastStatus));
        }

        String reminderStatus = ReminderStore.loadLastStatus(this);
        if (reminderStatus.isEmpty()) {
            remindersStatusView.setText(R.string.reminders_status_idle);
        } else {
            remindersStatusView.setText(getString(R.string.reminders_status_default, reminderStatus));
        }
    }

    private void updateStopButton() {
        stopButton.setVisibility(AlarmService.isRinging() ? View.VISIBLE : View.GONE);
    }

    private void requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= 33
                && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                        != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(
                    new String[] {Manifest.permission.POST_NOTIFICATIONS},
                    REQUEST_NOTIFICATIONS);
        }
    }

    private void renderAlarms(List<AlarmItem> alarms) {
        alarmsContainer.removeAllViews();
        if (alarms.isEmpty()) {
            emptyAlarmsView.setVisibility(View.VISIBLE);
            alarmsContainer.setVisibility(View.GONE);
            return;
        }
        emptyAlarmsView.setVisibility(View.GONE);
        alarmsContainer.setVisibility(View.VISIBLE);

        LayoutInflater inflater = LayoutInflater.from(this);
        float density = getResources().getDisplayMetrics().density;
        int dividerHeight = Math.max(1, Math.round(density));

        for (int i = 0; i < alarms.size(); i++) {
            if (i > 0) {
                View divider = new View(this);
                divider.setLayoutParams(new LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.MATCH_PARENT,
                        dividerHeight));
                divider.setBackgroundColor(0x33888888);
                alarmsContainer.addView(divider);
            }

            AlarmItem item = alarms.get(i);
            View row = inflater.inflate(R.layout.item_alarm, alarmsContainer, false);
            TextView timeView = row.findViewById(R.id.tv_alarm_time);
            TextView labelView = row.findViewById(R.id.tv_alarm_label);
            Switch toggle = row.findViewById(R.id.switch_alarm);
            Button deleteButton = row.findViewById(R.id.btn_delete);

            timeView.setText(item.formattedTime());
            String displayLabel = formatDisplayLabel(item);
            if (displayLabel.isEmpty()) {
                labelView.setVisibility(View.GONE);
                labelView.setText("");
            } else {
                labelView.setVisibility(View.VISIBLE);
                labelView.setText(displayLabel);
            }

            toggle.setChecked(item.enabled);
            toggle.setOnCheckedChangeListener((buttonView, isChecked) ->
                    onToggleAlarm(item, isChecked));
            deleteButton.setOnClickListener(v -> onDeleteAlarm(item));
            alarmsContainer.addView(row);
        }
    }

    private String formatDisplayLabel(AlarmItem item) {
        if (!item.isFromJournal()) {
            return item.label;
        }
        if (item.label.isEmpty()) {
            return getString(R.string.label_journal_only);
        }
        return getString(R.string.label_journal_with_text, item.label);
    }
}
