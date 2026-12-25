package com.tensortlabs.lullacast

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.os.SystemClock

/** Every notification the app shows. */
object Notices {
    const val STATUS = 1
    private const val ALERT = 2
    private const val STOPPED = 3

    fun status(context: Context, title: String, text: String): Notification {
        val builder = builder(context, "status", "Monitoring", NotificationManager.IMPORTANCE_LOW)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return builder
            .setContentTitle(title)
            .setContentText(text)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .build()
    }

    /** Says what is wrong. The app itself makes the noise. */
    fun alert(context: Context, title: String, text: String, silence: String?) {
        val builder = builder(context, "alert", "Alarms", NotificationManager.IMPORTANCE_HIGH)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setCategory(Notification.CATEGORY_ALARM)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOnlyAlertOnce(true)
            .setAutoCancel(true)
        if (silence != null) {
            val action = PendingIntent.getBroadcast(
                context,
                0,
                Intent(context, SilenceReceiver::class.java),
                PendingIntent.FLAG_IMMUTABLE,
            )
            builder.addAction(Notification.Action.Builder(null, silence, action).build())
        }
        manager(context).notify(ALERT, builder.build())
    }

    fun clearAlert(context: Context) = manager(context).cancel(ALERT)

    /**
     * Asks Android to say the app has stopped, unless this is called again first.
     *
     * The app cannot report its own death, so the system holds the message for it. Android may
     * deliver it some minutes late.
     */
    fun sayStoppedUnlessRenewed(context: Context, title: String, text: String, seconds: Int) {
        manager(context).cancel(STOPPED)
        val at = SystemClock.elapsedRealtime() + seconds * 1000L
        context.getSystemService(AlarmManager::class.java).setAndAllowWhileIdle(
            AlarmManager.ELAPSED_REALTIME_WAKEUP,
            at,
            stoppedIntent(context, title, text),
        )
    }

    fun forgetStopped(context: Context) =
        context.getSystemService(AlarmManager::class.java).cancel(stoppedIntent(context, "", ""))

    internal fun sayStopped(context: Context, title: String, text: String) {
        val alarm = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
        val sound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
        val builder = builder(
            context,
            "stopped",
            "Monitoring stopped",
            NotificationManager.IMPORTANCE_HIGH,
        ) { setSound(sound, alarm) }
        manager(context).notify(
            STOPPED,
            builder
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setCategory(Notification.CATEGORY_ALARM)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setAutoCancel(true)
                .build(),
        )
    }

    private fun stoppedIntent(context: Context, title: String, text: String) =
        PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, StoppedReceiver::class.java)
                .putExtra("title", title)
                .putExtra("text", text),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

    private fun builder(
        context: Context,
        channel: String,
        name: String,
        importance: Int,
        configure: NotificationChannel.() -> Unit = {},
    ): Notification.Builder {
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager(context).createNotificationChannel(
                NotificationChannel(channel, name, importance).apply(configure),
            )
            Notification.Builder(context, channel)
        } else {
            Notification.Builder(context)
        }
        val open = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE,
        )
        return builder.setSmallIcon(R.drawable.ic_listening).setContentIntent(open)
    }

    private fun manager(context: Context) =
        context.getSystemService(NotificationManager::class.java)
}

class SilenceReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = BackgroundChannel.silence()
}

class StoppedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        // Late but alive: the app renews this well before it is due.
        if (MonitorService.isRunning) return
        Notices.sayStopped(
            context,
            intent.getStringExtra("title").orEmpty(),
            intent.getStringExtra("text").orEmpty(),
        )
    }
}
