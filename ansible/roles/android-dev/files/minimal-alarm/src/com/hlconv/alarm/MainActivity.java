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
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.BaseAdapter;
import android.widget.Button;
import android.widget.EditText;
import android.widget.ListView;
import android.widget.Switch;
import android.widget.TextView;
import android.widget.TimePicker;
import java.util.ArrayList;
import java.util.List;
import java.util.TimeZone;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Main screen for adding, toggling, deleting, and pulling alarms. */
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
    private AlarmAdapter adapter;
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

        ListView listView = findViewById(R.id.list_alarms);
        TextView emptyView = findViewById(R.id.tv_empty);
        listView.setEmptyView(emptyView);

        adapter = new AlarmAdapter();
        listView.setAdapter(adapter);

        addButton.setOnClickListener(v -> onAddAlarm());
        disableAllButton.setOnClickListener(v -> onDisableAll());
        syncJournalButton.setOnClickListener(v -> onSyncJournal());
        githubSettingsButton.setOnClickListener(v -> onOpenGitHubSettings());
        flashcardsButton.setOnClickListener(v -> startActivity(new Intent(this, FlashcardActivity.class)));
        stopButton.setOnClickListener(v -> onStopAlarm());
        remindersStatusView.setOnClickListener(v -> onOpenRemindersDialog());

        ReminderPollScheduler.ensureScheduled(this);
        requestNotificationPermissionIfNeeded();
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
                    JournalSyncStore.saveLastStatus(
                            MainActivity.this,
                            getString(R.string.sync_settings_saved, saved.repoSlug()));
                    refreshSyncStatusUi();
                })
                .setNeutralButton(R.string.btn_defaults, (dialog, which) -> {
                    JournalSyncConfig defaults = JournalSyncConfig.defaults();
                    JournalSyncStore.saveConfig(MainActivity.this, defaults);
                    ReminderPollScheduler.ensureScheduled(MainActivity.this);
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

    private void refreshUi() {
        List<AlarmItem> alarms = AlarmStore.loadAll(this);
        adapter.setItems(alarms);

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

    private static final class ViewHolder {
        final TextView timeView;
        final TextView labelView;
        final Switch toggle;
        final Button deleteButton;

        ViewHolder(View root) {
            this.timeView = root.findViewById(R.id.tv_alarm_time);
            this.labelView = root.findViewById(R.id.tv_alarm_label);
            this.toggle = root.findViewById(R.id.switch_alarm);
            this.deleteButton = root.findViewById(R.id.btn_delete);
        }
    }

    private final class AlarmAdapter extends BaseAdapter {
        private final List<AlarmItem> items = new ArrayList<>();

        void setItems(List<AlarmItem> next) {
            items.clear();
            items.addAll(next);
            notifyDataSetChanged();
        }

        @Override
        public int getCount() {
            return items.size();
        }

        @Override
        public AlarmItem getItem(int position) {
            return items.get(position);
        }

        @Override
        public long getItemId(int position) {
            return items.get(position).id;
        }

        @Override
        public boolean hasStableIds() {
            return true;
        }

        @Override
        public View getView(int position, View convertView, ViewGroup parent) {
            View row = convertView;
            ViewHolder holder;
            if (row == null) {
                row = LayoutInflater.from(MainActivity.this)
                        .inflate(R.layout.item_alarm, parent, false);
                holder = new ViewHolder(row);
                row.setTag(holder);
            } else {
                holder = (ViewHolder) row.getTag();
            }

            AlarmItem item = getItem(position);
            holder.timeView.setText(item.formattedTime());
            String displayLabel = formatDisplayLabel(item);
            if (displayLabel.isEmpty()) {
                holder.labelView.setVisibility(View.GONE);
                holder.labelView.setText("");
            } else {
                holder.labelView.setVisibility(View.VISIBLE);
                holder.labelView.setText(displayLabel);
            }

            // Clear listener before setting checked state so row reuse does not trigger toggles.
            holder.toggle.setOnCheckedChangeListener(null);
            holder.toggle.setChecked(item.enabled);
            holder.toggle.setOnCheckedChangeListener((buttonView, isChecked) ->
                    onToggleAlarm(item, isChecked));
            holder.deleteButton.setOnClickListener(v -> onDeleteAlarm(item));
            return row;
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
}
