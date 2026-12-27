package com.hlconv.alarm;

import android.Manifest;
import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Bundle;
import android.view.View;
import android.widget.Button;
import android.widget.TextView;
import android.widget.TimePicker;
import java.util.TimeZone;

/** Main screen for setting, canceling, and stopping the alarm. */
public final class MainActivity extends Activity {
    private static final int REQUEST_NOTIFICATIONS = 3001;

    private TextView statusView;
    private TimePicker timePicker;
    private Button stopButton;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_main);

        statusView = findViewById(R.id.tv_status);
        timePicker = findViewById(R.id.time_picker);
        timePicker.setIs24HourView(true);

        Button setButton = findViewById(R.id.btn_set);
        Button cancelButton = findViewById(R.id.btn_cancel);
        stopButton = findViewById(R.id.btn_stop);

        setButton.setOnClickListener(v -> onSetAlarm());
        cancelButton.setOnClickListener(v -> onCancelAlarm());
        stopButton.setOnClickListener(v -> onStopAlarm());

        requestNotificationPermissionIfNeeded();
    }

    @Override
    protected void onResume() {
        super.onResume();
        refreshUi();
    }

    private void onSetAlarm() {
        int hour = timePicker.getHour();
        int minute = timePicker.getMinute();
        long triggerAt = AlarmSchedule.nextTriggerMillis(
                hour,
                minute,
                System.currentTimeMillis(),
                TimeZone.getDefault());

        AlarmStore.save(this, hour, minute, triggerAt);
        boolean exact = AlarmScheduler.schedule(this, triggerAt, hour, minute);
        String formatted = AlarmSchedule.formatTime(hour, minute);
        if (exact) {
            statusView.setText(getString(R.string.status_set, formatted));
        } else {
            statusView.setText(getString(R.string.status_set_inexact, formatted));
        }
        updateStopButton();
    }

    private void onCancelAlarm() {
        AlarmScheduler.cancel(this);
        AlarmStore.clear(this);
        refreshUi();
    }

    private void onStopAlarm() {
        Intent stopIntent = new Intent(this, AlarmService.class);
        stopIntent.setAction(AlarmService.ACTION_STOP);
        startService(stopIntent);
        stopButton.setVisibility(View.GONE);
        refreshUi();
    }

    private void refreshUi() {
        AlarmStore.SavedAlarm saved = AlarmStore.load(this);
        timePicker.setHour(saved.hour);
        timePicker.setMinute(saved.minute);

        if (AlarmService.isRinging()) {
            statusView.setText(R.string.status_ringing);
        } else if (saved.enabled) {
            String formatted = AlarmSchedule.formatTime(saved.hour, saved.minute);
            statusView.setText(getString(R.string.status_set, formatted));
        } else {
            statusView.setText(R.string.status_idle);
        }
        updateStopButton();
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
