package com.hlconv.alarm;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.media.AudioAttributes;
import android.media.MediaPlayer;
import android.media.RingtoneManager;
import android.net.Uri;
import android.os.Build;
import android.os.IBinder;

/** Foreground service that plays the looping alarm sound and shows a dismiss notification. */
public final class AlarmService extends Service {
    public static final String ACTION_START = "com.hlconv.alarm.ACTION_START";
    public static final String ACTION_STOP = "com.hlconv.alarm.ACTION_STOP";

    private static final String CHANNEL_ID = "alarm_channel";
    private static final int NOTIFICATION_ID = 1;
    private static final int REQUEST_OPEN = 2001;
    private static final int REQUEST_DISMISS = 2002;

    private static volatile boolean ringing = false;
    private static volatile String ringingSummary = "";
    private MediaPlayer mediaPlayer;

    public static boolean isRinging() {
        return ringing;
    }

    public static String getRingingSummary() {
        return ringingSummary;
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String action = intent != null ? intent.getAction() : ACTION_START;
        if (ACTION_STOP.equals(action)) {
            stopAlarm();
            return START_NOT_STICKY;
        }

        String alarmTime = intent != null ? intent.getStringExtra(AlarmScheduler.EXTRA_ALARM_TIME) : null;
        if (alarmTime == null || alarmTime.isEmpty()) {
            alarmTime = "--:--";
        }
        String rawLabel = intent != null ? intent.getStringExtra(AlarmScheduler.EXTRA_ALARM_LABEL) : null;
        String alarmLabel = rawLabel == null ? "" : rawLabel.trim();

        ringingSummary = alarmLabel.isEmpty() ? alarmTime : (alarmTime + " - " + alarmLabel);

        ensureChannel();
        Notification notification = buildNotification(alarmTime, alarmLabel);
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK);
        } else {
            startForeground(NOTIFICATION_ID, notification);
        }

        ringing = true;
        if (mediaPlayer == null || !mediaPlayer.isPlaying()) {
            startSound();
        }
        AlarmScheduler.notifyAlarmsChanged(this);
        return START_NOT_STICKY;
    }

    @Override
    public void onDestroy() {
        releasePlayer();
        ringing = false;
        ringingSummary = "";
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private void stopAlarm() {
        releasePlayer();
        ringing = false;
        ringingSummary = "";
        if (Build.VERSION.SDK_INT >= 33) {
            stopForeground(STOP_FOREGROUND_REMOVE);
        } else {
            stopForeground(true);
        }
        AlarmScheduler.notifyAlarmsChanged(this);
        stopSelf();
    }

    private void ensureChannel() {
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (nm == null || nm.getNotificationChannel(CHANNEL_ID) != null) {
            return;
        }
        NotificationChannel channel = new NotificationChannel(
                CHANNEL_ID,
                getString(R.string.channel_name),
                NotificationManager.IMPORTANCE_HIGH);
        // MediaPlayer handles the looping alarm audio directly.
        channel.setSound(null, null);
        nm.createNotificationChannel(channel);
    }

    private Notification buildNotification(String alarmTime, String alarmLabel) {
        Intent openIntent = new Intent(this, MainActivity.class);
        PendingIntent openPending = PendingIntent.getActivity(
                this,
                REQUEST_OPEN,
                openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        Intent dismissIntent = new Intent(this, AlarmService.class);
        dismissIntent.setAction(ACTION_STOP);
        PendingIntent dismissPending = PendingIntent.getService(
                this,
                REQUEST_DISMISS,
                dismissIntent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        String contentText = alarmLabel.isEmpty()
                ? getString(R.string.notif_text, alarmTime)
                : getString(R.string.notif_text_labeled, alarmTime, alarmLabel);

        return new Notification.Builder(this, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_alarm)
                .setContentTitle(getString(R.string.notif_title))
                .setContentText(contentText)
                .setOngoing(true)
                .setCategory(Notification.CATEGORY_ALARM)
                .setContentIntent(openPending)
                .addAction(new Notification.Action.Builder(
                        null,
                        getString(R.string.notif_dismiss),
                        dismissPending).build())
                .build();
    }

    private void startSound() {
        releasePlayer();
        Uri uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM);
        if (uri == null) {
            uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE);
        }
        if (uri == null) {
            uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION);
        }
        if (uri == null) {
            return;
        }

        try {
            MediaPlayer player = new MediaPlayer();
            player.setAudioAttributes(new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build());
            player.setDataSource(this, uri);
            player.setLooping(true);
            player.prepare();
            player.start();
            mediaPlayer = player;
        } catch (Exception ignored) {
            releasePlayer();
        }
    }

    private void releasePlayer() {
        if (mediaPlayer != null) {
            try {
                if (mediaPlayer.isPlaying()) {
                    mediaPlayer.stop();
                }
            } catch (IllegalStateException ignored) {
                // Ignore if player is already stopped.
            }
            mediaPlayer.release();
            mediaPlayer = null;
        }
    }
}
