package com.tensortlabs.lullacast

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log

/**
 * Keeps the Station listening while the screen is off.
 *
 * It does no monitoring itself. Holding a microphone and camera foreground service is what lets
 * the app keep using them in the background, and the locks keep the processor and Wi-Fi awake.
 */
class StationService : Service() {
    private var cpu: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val started = intent != null && enterForeground(intent)
        if (started) {
            current = this
            holdLocks()
        } else {
            stopSelf()
        }
        report(started)
        // If Android kills the app, do not come back: a restarted service would say it is
        // listening with nothing behind it.
        return START_NOT_STICKY
    }

    private fun enterForeground(intent: Intent): Boolean {
        val notification = notification(
            intent.getStringExtra(TITLE).orEmpty(),
            intent.getStringExtra(TEXT).orEmpty(),
        )
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                var type = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                if (intent.getBooleanExtra(CAMERA, false)) {
                    type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
                }
                startForeground(NOTIFICATION, notification, type)
            } else {
                startForeground(NOTIFICATION, notification)
            }
            true
        } catch (e: RuntimeException) {
            // A missing permission, or the app left the screen first.
            Log.w("Lullacast", "Cannot listen in the background", e)
            false
        }
    }

    private fun notification(title: String, text: String): Notification {
        getSystemService(NotificationManager::class.java).let {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                it.createNotificationChannel(
                    NotificationChannel(CHANNEL, "Listening", NotificationManager.IMPORTANCE_LOW),
                )
            }
        }
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE,
        )
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL)
        } else {
            Notification.Builder(this)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return builder
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(R.drawable.ic_listening)
            .setContentIntent(open)
            .setOngoing(true)
            .build()
    }

    // Held until the person stops the Station, which is the point of them.
    @SuppressLint("WakelockTimeout")
    private fun holdLocks() {
        if (cpu != null) return
        cpu = getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "lullacast:station")
            .apply { acquire() }
        @Suppress("DEPRECATION")
        wifi = (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
            .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "lullacast:station")
            .apply { acquire() }
    }

    override fun onDestroy() {
        cpu?.release()
        wifi?.release()
        if (current === this) current = null
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL = "station"
        private const val NOTIFICATION = 1
        private const val TITLE = "title"
        private const val TEXT = "text"
        private const val CAMERA = "camera"

        private var current: StationService? = null
        private var whenKnown: ((Boolean) -> Unit)? = null

        val isRunning get() = current != null

        /** Calls [whenKnown] once, with whether listening will continue in the background. */
        fun start(
            context: Context,
            title: String,
            text: String,
            withCamera: Boolean,
            whenKnown: (Boolean) -> Unit,
        ) {
            report(false)
            this.whenKnown = whenKnown
            val intent = Intent(context, StationService::class.java)
                .putExtra(TITLE, title)
                .putExtra(TEXT, text)
                .putExtra(CAMERA, withCamera)
            try {
                // Not startForegroundService: the app is on screen, so a plain start is allowed,
                // and a refusal then costs us the service rather than crashing the app.
                context.startService(intent)
            } catch (e: IllegalStateException) {
                Log.w("Lullacast", "Cannot start the listening service", e)
                report(false)
            }
        }

        fun stop() {
            current?.stopSelf()
        }

        private fun report(running: Boolean) {
            val callback = whenKnown
            whenKnown = null
            callback?.invoke(running)
        }
    }
}
