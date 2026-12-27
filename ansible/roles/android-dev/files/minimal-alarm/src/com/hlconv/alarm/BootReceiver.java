package com.hlconv.alarm;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import java.util.List;
import java.util.TimeZone;

/** Restores all enabled alarms after device reboot. */
public final class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (!Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction())) {
            return;
        }
        List<AlarmItem> updated = AlarmList.rescheduleEnabled(
                AlarmStore.loadAll(context),
                System.currentTimeMillis(),
                TimeZone.getDefault());
        AlarmStore.saveAll(context, updated);
        for (AlarmItem alarm : updated) {
            if (alarm.enabled) {
                AlarmScheduler.schedule(context, alarm);
            }
        }
        ReminderPollScheduler.ensureScheduled(context);
    }
}
