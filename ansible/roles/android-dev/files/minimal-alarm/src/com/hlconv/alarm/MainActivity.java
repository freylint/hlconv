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
import android.view.View;
import android.widget.Button;
import android.widget.EditText;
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
    private TimePicker timePicker;
    private EditText labelInput;
    private Button disableAllButton;
    private Button syncJournalButton;
    private Button stopButton;
    private JournalEditorController editorController;
    private AlarmListRenderer alarmListRenderer;
    private final ExecutorService syncExecutor = Executors.newSingleThreadExecutor();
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
        timePicker = findViewById(R.id.time_picker);
        timePicker.setIs24HourView(true);
        labelInput = findViewById(R.id.et_label);

        Button addButton = findViewById(R.id.btn_add);
        disableAllButton = findViewById(R.id.btn_disable_all);
        syncJournalButton = findViewById(R.id.btn_sync_journal);
        Button githubSettingsButton = findViewById(R.id.btn_github_settings);
        Button flashcardsButton = findViewById(R.id.btn_flashcards);
        stopButton = findViewById(R.id.btn_stop);

        editorController = new JournalEditorController(
                this,
                findViewById(R.id.tv_journal_editor_title),
                findViewById(R.id.tv_journal_editor_status),
                findViewById(R.id.et_journal_editor),
                findViewById(R.id.btn_journal_load),
                findViewById(R.id.btn_journal_save));

        alarmListRenderer = new AlarmListRenderer(
                this,
                findViewById(R.id.list_alarms),
                findViewById(R.id.tv_empty),
                new AlarmListRenderer.OnAlarmActionListener() {
                    @Override
                    public void onToggle(AlarmItem item, boolean enabled) {
                        onToggleAlarm(item, enabled);
                    }

                    @Override
                    public void onDelete(AlarmItem item) {
                        onDeleteAlarm(item);
                    }
                });

        addButton.setOnClickListener(v -> onAddAlarm());
        disableAllButton.setOnClickListener(v -> onDisableAll());
        syncJournalButton.setOnClickListener(v -> onSyncJournal());
        githubSettingsButton.setOnClickListener(v -> onOpenGitHubSettings());
        flashcardsButton.setOnClickListener(v -> startActivity(new Intent(this, FlashcardActivity.class)));
        stopButton.setOnClickListener(v -> onStopAlarm());
        remindersStatusView.setOnClickListener(v -> onOpenRemindersDialog());

        ReminderPollScheduler.ensureScheduled(this);
        requestNotificationPermissionIfNeeded();
        if (!editorController.isLoaded()) {
            editorController.loadFromGitHub();
        }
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
        editorController.saveDraft();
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
        editorController.shutdown();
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
        runSyncTask(() -> {
            JournalSyncManager.SyncOutcome outcome = JournalSyncManager.syncNow(MainActivity.this);
            if (outcome.success && outcome.anyInexact) {
                runOnUiThread(() -> {
                    if (!isFinishing() && !isDestroyed()) {
                        lastScheduleInexact = true;
                    }
                });
            }
        });
    }

    private void onOpenGitHubSettings() {
        GitHubSettingsDialog.show(this, saved -> {
            editorController.onTargetChanged(saved);
            refreshSyncStatusUi();
        });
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
        runSyncTask(() -> JournalSyncManager.syncRemindersOnly(MainActivity.this, true));
    }

    private void runSyncTask(Runnable task) {
        if (syncing) {
            return;
        }
        syncing = true;
        refreshSyncStatusUi();
        syncExecutor.execute(() -> {
            task.run();
            runOnUiThread(() -> {
                if (isFinishing() || isDestroyed()) {
                    return;
                }
                syncing = false;
                refreshUi();
            });
        });
    }

    private void refreshUi() {
        List<AlarmItem> alarms = AlarmStore.loadAll(this);
        alarmListRenderer.render(alarms);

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
}
