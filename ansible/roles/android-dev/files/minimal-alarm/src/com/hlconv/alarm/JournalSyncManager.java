package com.hlconv.alarm;

import android.content.Context;
import java.util.List;
import java.util.TimeZone;

/** Pulls alarms from GitHub, saves them, and updates AlarmManager. */
public final class JournalSyncManager {
    private JournalSyncManager() {}

    /** Result of a journal sync run. */
    public static final class SyncOutcome {
        public final boolean success;
        public final String statusMessage;
        public final boolean anyInexact;
        public final JournalAlarmReconciler.ReconcileResult reconcileResult;

        public SyncOutcome(
                boolean success,
                String statusMessage,
                boolean anyInexact,
                JournalAlarmReconciler.ReconcileResult reconcileResult) {
            this.success = success;
            this.statusMessage = statusMessage == null ? "" : statusMessage;
            this.anyInexact = anyInexact;
            this.reconcileResult = reconcileResult;
        }
    }

    /** Fetch the journal from GitHub and sync its alarms on this device. */
    public static SyncOutcome syncNow(Context context) {
        Context appContext = context.getApplicationContext();
        JournalSyncConfig config = JournalSyncStore.loadConfig(appContext);

        try {
            GitHubJournalClient.FetchResult fetch = GitHubJournalClient.fetchJournal(config);
            List<JournalAlarmParser.ParsedAlarm> parsed = JournalAlarmParser.parse(fetch.content);
            JournalAlarmReconciler.ReconcileResult result = AlarmStore.applyJournalAlarms(
                    appContext,
                    parsed,
                    System.currentTimeMillis(),
                    TimeZone.getDefault());

            for (Integer id : result.canceledAlarmIds) {
                AlarmScheduler.cancel(appContext, id);
            }
            boolean anyInexact = false;
            for (AlarmItem alarm : result.alarmsToSchedule) {
                if (!AlarmScheduler.schedule(appContext, alarm)) {
                    anyInexact = true;
                }
            }

            String summary;
            if (result.totalJournalCount == 0) {
                summary = "No alarms found in " + config.repoSlug();
            } else {
                summary = "Pulled " + result.totalJournalCount
                        + (result.totalJournalCount == 1 ? " alarm" : " alarms")
                        + " from " + config.repoSlug()
                        + " (+" + result.addedCount + ", -" + result.removedCount + ")";
            }

            JournalSyncStore.saveLastStatus(appContext, summary);
            AlarmScheduler.notifyAlarmsChanged(appContext);
            return new SyncOutcome(true, summary, anyInexact, result);
        } catch (GitHubJournalClient.JournalFetchException e) {
            String message = e.getMessage() == null ? "GitHub sync failed" : e.getMessage();
            JournalSyncStore.saveLastStatus(appContext, message);
            return new SyncOutcome(false, message, false, null);
        }
    }
}
