package com.tensortlabs.lullacast

import android.annotation.SuppressLint
import android.app.NotificationManager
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
 * Keeps this phone working while its screen is off, as the Station or as a Caregiver.
 *
 * It does no monitoring itself. Being a foreground service is what lets the app keep using the
 * microphone, camera and speaker in the background, and the locks keep the processor and Wi-Fi
 * awake.
 */
class MonitorService : Service() {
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
        val notification = Notices.status(
            this,
            intent.getStringExtra(TITLE).orEmpty(),
            intent.getStringExtra(TEXT).orEmpty(),
        )
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                startForeground(Notices.STATUS, notification, intent.getIntExtra(TYPES, 0))
            } else {
                startForeground(Notices.STATUS, notification)
            }
            true
        } catch (e: RuntimeException) {
            // A missing permission, or the app left the screen first.
            Log.w("Lullacast", "Cannot keep working in the background", e)
            false
        }
    }

    // Held until the person stops monitoring, which is the point of them.
    @SuppressLint("WakelockTimeout")
    private fun holdLocks() {
        if (cpu != null) return
        cpu = getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "lullacast:monitor")
            .apply { acquire() }
        @Suppress("DEPRECATION")
        wifi = (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
            .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "lullacast:monitor")
            .apply { acquire() }
    }

    override fun onDestroy() {
        cpu?.release()
        wifi?.release()
        if (current === this) current = null
        super.onDestroy()
    }

    companion object {
        private const val TITLE = "title"
        private const val TEXT = "text"
        private const val TYPES = "types"

        private var current: MonitorService? = null
        private var whenKnown: ((Boolean) -> Unit)? = null

        val isRunning get() = current != null

        /** Calls [whenKnown] once, with whether the app will keep working in the background. */
        fun start(
            context: Context,
            role: String,
            title: String,
            text: String,
            withCamera: Boolean,
            whenKnown: (Boolean) -> Unit,
        ) {
            report(false)
            this.whenKnown = whenKnown
            var types = 0
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                types = if (role == "station") {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                } else {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                }
                if (withCamera) types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
            }
            val intent = Intent(context, MonitorService::class.java)
                .putExtra(TITLE, title)
                .putExtra(TEXT, text)
                .putExtra(TYPES, types)
            try {
                // Not startForegroundService: the app is on screen, so a plain start is allowed,
                // and a refusal then costs us the service rather than crashing the app.
                context.startService(intent)
            } catch (e: IllegalStateException) {
                Log.w("Lullacast", "Cannot start the monitoring service", e)
                report(false)
            }
        }

        fun update(title: String, text: String) {
            val service = current ?: return
            service.getSystemService(NotificationManager::class.java)
                .notify(Notices.STATUS, Notices.status(service, title, text))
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
