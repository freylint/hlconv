package com.hlconv.alarm;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Clears the one-shot alarm and starts AlarmService when the alarm fires. */
public final class AlarmReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        AlarmStore.clear(context);

        String alarmTime = intent.getStringExtra(AlarmScheduler.EXTRA_ALARM_TIME);
        Intent serviceIntent = new Intent(context, AlarmService.class);
        serviceIntent.setAction(AlarmService.ACTION_START);
        if (alarmTime != null) {
            serviceIntent.putExtra(AlarmScheduler.EXTRA_ALARM_TIME, alarmTime);
        }
        context.startForegroundService(serviceIntent);
    }
}
