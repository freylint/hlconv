package com.hlconv.alarm;

import android.app.job.JobInfo;
import android.app.job.JobScheduler;
import android.content.ComponentName;
import android.content.Context;

/** Schedules periodic background checks for reminders.md on GitHub. */
public final class ReminderPollScheduler {
    public static final int JOB_ID = 4001;
    public static final long POLL_INTERVAL_MS = 15L * 60L * 1000L;

    private ReminderPollScheduler() {}

    /** Schedule the periodic reminder sync job if it is not already pending. */
    public static void ensureScheduled(Context context) {
        JobScheduler scheduler =
                (JobScheduler) context.getSystemService(Context.JOB_SCHEDULER_SERVICE);
        if (scheduler == null) {
            return;
        }
        if (scheduler.getPendingJob(JOB_ID) != null) {
            return;
        }

        ComponentName serviceName = new ComponentName(context, ReminderSyncJobService.class);
        JobInfo job = new JobInfo.Builder(JOB_ID, serviceName)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(POLL_INTERVAL_MS)
                .setPersisted(true)
                .build();
        scheduler.schedule(job);
    }
}
