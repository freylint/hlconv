package com.hlconv.alarm;

import android.content.Context;
import java.util.ArrayList;
import java.util.List;
import java.util.TimeZone;

/** Pulls alarms and reminders from GitHub, saves them, and updates the device. */
public final class JournalSyncManager {
    private JournalSyncManager() {}

    /** Result of a journal sync run. */
    public static final class SyncOutcome {
        public final boolean success;
        public final String statusMessage;
        public final boolean anyInexact;
        public final JournalAlarmReconciler.ReconcileResult reconcileResult;
        public final ReminderSyncOutcome reminderOutcome;

        public SyncOutcome(
                boolean success,
                String statusMessage,
                boolean anyInexact,
                JournalAlarmReconciler.ReconcileResult reconcileResult) {
            this(success, statusMessage, anyInexact, reconcileResult, null);
        }

        public SyncOutcome(
                boolean success,
                String statusMessage,
                boolean anyInexact,
                JournalAlarmReconciler.ReconcileResult reconcileResult,
                ReminderSyncOutcome reminderOutcome) {
            this.success = success;
            this.statusMessage = statusMessage == null ? "" : statusMessage;
            this.anyInexact = anyInexact;
            this.reconcileResult = reconcileResult;
            this.reminderOutcome = reminderOutcome;
        }
    }

    /** Result of checking reminders.md on GitHub. */
    public static final class ReminderSyncOutcome {
        public final boolean success;
        public final boolean notModified;
        public final int statusCode;
        public final String statusMessage;
        public final int activeCount;
        public final int newCount;
        public final int notifiedCount;
        public final boolean permissionBlocked;

        public ReminderSyncOutcome(
                boolean success,
                boolean notModified,
                int statusCode,
                String statusMessage,
                int activeCount,
                int newCount,
                int notifiedCount,
                boolean permissionBlocked) {
            this.success = success;
            this.notModified = notModified;
            this.statusCode = statusCode;
            this.statusMessage = statusMessage == null ? "" : statusMessage;
            this.activeCount = activeCount;
            this.newCount = newCount;
            this.notifiedCount = notifiedCount;
            this.permissionBlocked = permissionBlocked;
        }
    }

    /** Result of loading journal.qmd for editing. */
    public static final class EditorLoadOutcome {
        public final boolean success;
        public final String targetKey;
        public final String content;
        public final String sha;
        public final String errorMessage;

        public EditorLoadOutcome(
                boolean success,
                String targetKey,
                String content,
                String sha,
                String errorMessage) {
            this.success = success;
            this.targetKey = targetKey == null ? "" : targetKey;
            this.content = content == null ? "" : content;
            this.sha = sha == null ? "" : sha;
            this.errorMessage = errorMessage == null ? "" : errorMessage;
        }
    }

    /** Result of saving journal.qmd back to GitHub. */
    public static final class EditorSaveOutcome {
        public final boolean success;
        public final String newSha;
        public final String commitSha;
        public final String savedContent;
        public final String errorMessage;

        public EditorSaveOutcome(
                boolean success,
                String newSha,
                String commitSha,
                String savedContent,
                String errorMessage) {
            this.success = success;
            this.newSha = newSha == null ? "" : newSha;
            this.commitSha = commitSha == null ? "" : commitSha;
            this.savedContent = savedContent == null ? "" : savedContent;
            this.errorMessage = errorMessage == null ? "" : errorMessage;
        }
    }

    /** Fetch journal.qmd with its SHA from GitHub for the editor. */
    public static EditorLoadOutcome loadJournalDocument(Context context) {
        Context appContext = context.getApplicationContext();
        JournalSyncConfig config = JournalSyncStore.loadConfig(appContext);
        try {
            GitHubJournalClient.FileDocument doc = GitHubJournalClient.fetchJournalDocument(config);
            return new EditorLoadOutcome(true, config.targetKey(), doc.content, doc.sha, "");
        } catch (GitHubJournalClient.JournalFetchException e) {
            String message = e.getMessage() == null ? "Could not load journal" : e.getMessage();
            return new EditorLoadOutcome(false, config.targetKey(), "", "", message);
        }
    }

    /** Save edited journal.qmd text back to GitHub. */
    public static EditorSaveOutcome saveJournalDocument(
            Context context,
            String content,
            String sha) {
        Context appContext = context.getApplicationContext();
        JournalSyncConfig config = JournalSyncStore.loadConfig(appContext);
        try {
            GitHubJournalClient.SaveResult res =
                    GitHubJournalClient.updateJournal(config, content, sha, null);
            return new EditorSaveOutcome(true, res.sha, res.commitSha, res.content, "");
        } catch (GitHubJournalClient.JournalFetchException e) {
            String message = e.getMessage() == null ? "Could not save journal" : e.getMessage();
            return new EditorSaveOutcome(false, "", "", "", message);
        }
    }

    /** Fetch the journal alarms and reminders from GitHub and apply them on this device. */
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

            ReminderSyncOutcome reminderOutcome = syncRemindersOnly(appContext, true);

            String alarmSummary;
            if (result.totalJournalCount == 0) {
                alarmSummary = "No alarms in " + config.repoSlug();
            } else {
                alarmSummary = "Pulled " + result.totalJournalCount
                        + (result.totalJournalCount == 1 ? " alarm" : " alarms")
                        + " (+" + result.addedCount + ", -" + result.removedCount + ")";
            }

            String summary = alarmSummary + "; " + formatReminderPart(config, reminderOutcome);
            JournalSyncStore.saveLastStatus(appContext, summary);
            AlarmScheduler.notifyAlarmsChanged(appContext);
            return new SyncOutcome(true, summary, anyInexact, result, reminderOutcome);
        } catch (GitHubJournalClient.JournalFetchException e) {
            String message = e.getMessage() == null ? "GitHub sync failed" : e.getMessage();
            JournalSyncStore.saveLastStatus(appContext, message);
            return new SyncOutcome(false, message, false, null, null);
        }
    }

    /** Fetch reminders.md from GitHub and notify for any unseen active reminders. */
    public static ReminderSyncOutcome syncRemindersOnly(Context context, boolean forceRefresh) {
        Context appContext = context.getApplicationContext();
        JournalSyncConfig config = JournalSyncStore.loadConfig(appContext);
        String savedEtag = forceRefresh ? "" : JournalSyncStore.loadRemindersEtag(appContext);

        try {
            GitHubJournalClient.FetchResult fetch = GitHubJournalClient.fetchReminders(config, savedEtag);
            if (fetch.notModified) {
                int cachedCount = ReminderStore.loadActiveReminders(appContext).size();
                String status = cachedCount == 0
                        ? "Up to date (0 active)"
                        : ("Up to date (" + cachedCount + " active)");
                ReminderStore.saveLastStatus(appContext, status);
                AlarmScheduler.notifyAlarmsChanged(appContext);
                return new ReminderSyncOutcome(true, true, 304, status, cachedCount, 0, 0, false);
            }

            List<JournalReminderParser.ParsedReminder> parsed =
                    JournalReminderParser.parse(fetch.content);
            List<String> existingDelivered = ReminderStore.loadDeliveredIds(appContext);
            JournalReminderReconciler.ReconcileResult result =
                    JournalReminderReconciler.reconcile(existingDelivered, parsed);

            ReminderStore.saveActiveReminders(appContext, result.activeReminders);
            JournalSyncStore.saveRemindersEtag(appContext, fetch.etag);

            List<JournalReminderParser.ParsedReminder> notified = new ArrayList<>();
            boolean permissionBlocked = false;
            for (JournalReminderParser.ParsedReminder reminder : result.newReminders) {
                if (ReminderNotifier.notifyReminder(appContext, reminder)) {
                    notified.add(reminder);
                } else {
                    permissionBlocked = true;
                }
            }

            if (!notified.isEmpty()) {
                List<String> updatedDelivered =
                        JournalReminderReconciler.markDelivered(existingDelivered, notified);
                ReminderStore.saveDeliveredIds(appContext, updatedDelivered);
            }

            String status = buildReminderStatus(
                    result.totalActiveCount,
                    result.newCount,
                    notified.size(),
                    permissionBlocked);
            ReminderStore.saveLastStatus(appContext, status);
            AlarmScheduler.notifyAlarmsChanged(appContext);
            return new ReminderSyncOutcome(
                    true,
                    false,
                    200,
                    status,
                    result.totalActiveCount,
                    result.newCount,
                    notified.size(),
                    permissionBlocked);
        } catch (GitHubJournalClient.JournalFetchException e) {
            String message = e.getMessage() == null ? "Reminder sync failed" : e.getMessage();
            ReminderStore.saveLastStatus(appContext, message);
            AlarmScheduler.notifyAlarmsChanged(appContext);
            return new ReminderSyncOutcome(
                    false,
                    false,
                    e.statusCode,
                    message,
                    0,
                    0,
                    0,
                    false);
        }
    }

    private static String formatReminderPart(
            JournalSyncConfig config,
            ReminderSyncOutcome outcome) {
        if (outcome == null) {
            return "reminders skipped";
        }
        if (!outcome.success) {
            if (outcome.statusCode == 404) {
                return config.remindersPath + " not found (404)";
            }
            return outcome.statusMessage;
        }
        return outcome.activeCount
                + (outcome.activeCount == 1 ? " reminder" : " reminders")
                + (outcome.notifiedCount > 0 ? (" (" + outcome.notifiedCount + " new)") : "");
    }

    private static String buildReminderStatus(
            int activeCount,
            int newCount,
            int notifiedCount,
            boolean permissionBlocked) {
        if (activeCount == 0) {
            return "0 active";
        }
        String base = activeCount + " active";
        if (notifiedCount > 0) {
            return base + ", " + notifiedCount + " notified";
        }
        if (newCount > 0 && permissionBlocked) {
            return base + " (notifications blocked)";
        }
        return base + ", 0 new";
    }
}
