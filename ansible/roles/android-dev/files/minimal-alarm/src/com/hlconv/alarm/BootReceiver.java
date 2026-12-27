package com.hlconv.alarm;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import java.util.TimeZone;

/** Restores a saved alarm after device reboot. */
public final class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (!Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction())) {
            return;
        }
        AlarmStore.SavedAlarm saved = AlarmStore.load(context);
        if (!saved.enabled) {
            return;
        }
        long nextTrigger = AlarmSchedule.nextTriggerMillis(
                saved.hour,
                saved.minute,
                System.currentTimeMillis(),
                TimeZone.getDefault());
        AlarmStore.save(context, saved.hour, saved.minute, nextTrigger);
        AlarmScheduler.schedule(context, nextTrigger, saved.hour, saved.minute);
    }
}
