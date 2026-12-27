package com.hlconv.alarm;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Marks the fired alarm off and starts AlarmService when an alarm rings. */
public final class AlarmReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        int alarmId = intent.getIntExtra(AlarmScheduler.EXTRA_ALARM_ID, -1);
        if (alarmId > 0) {
            AlarmStore.markFired(context, alarmId);
        }
        AlarmScheduler.notifyAlarmsChanged(context);

        String alarmTime = intent.getStringExtra(AlarmScheduler.EXTRA_ALARM_TIME);
        String alarmLabel = intent.getStringExtra(AlarmScheduler.EXTRA_ALARM_LABEL);
        Intent serviceIntent = new Intent(context, AlarmService.class);
        serviceIntent.setAction(AlarmService.ACTION_START);
        if (alarmId > 0) {
            serviceIntent.putExtra(AlarmScheduler.EXTRA_ALARM_ID, alarmId);
        }
        if (alarmTime != null) {
            serviceIntent.putExtra(AlarmScheduler.EXTRA_ALARM_TIME, alarmTime);
        }
        if (alarmLabel != null) {
            serviceIntent.putExtra(AlarmScheduler.EXTRA_ALARM_LABEL, alarmLabel);
        }
        context.startForegroundService(serviceIntent);
    }
}
