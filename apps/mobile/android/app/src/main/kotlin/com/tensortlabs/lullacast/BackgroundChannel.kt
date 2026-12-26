package com.tensortlabs.lullacast

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** What the Dart side can ask of Android. The other half is lib/link/background.dart. */
object BackgroundChannel {
    private var activity: Activity? = null
    private var channel: MethodChannel? = null
    private lateinit var app: Context

    fun register(engine: FlutterEngine, activity: Activity) {
        this.activity = activity
        app = activity.applicationContext
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "lullacast/background")
            .apply { setMethodCallHandler(::onCall) }
    }

    fun forget(activity: Activity) {
        if (this.activity === activity) this.activity = null
    }

    /** The person pressed "Silence" on the notification. */
    fun silence() {
        channel?.invokeMethod("silence", null)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        fun text(name: String) = call.argument<String>(name)!!
        when (call.method) {
            // Must be called while the app is on screen: Android refuses to start a microphone
            // or camera service from the background.
            "start" -> {
                val activity = activity
                if (activity == null) {
                    result.success(false)
                    return
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    // The service runs either way; this only decides whether it can be seen.
                    activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 0)
                }
                MonitorService.start(
                    app,
                    role = text("role"),
                    title = text("title"),
                    text = text("text"),
                    withCamera = call.argument<Boolean>("camera")!!,
                    whenKnown = { running -> result.success(running) },
                )
                return
            }
            "update" -> MonitorService.update(text("title"), text("text"))
            "stop" -> MonitorService.stop()
            "alert" -> Notices.alert(app, text("title"), text("text"), call.argument("silence"))
            "clearAlert" -> Notices.clearAlert(app)
            "renew" -> Notices.sayStoppedUnlessRenewed(
                app,
                text("title"),
                text("text"),
                call.argument<Int>("seconds")!!,
            )
            "forget" -> Notices.forgetStopped(app)
            "battery" -> {
                val battery = app.getSystemService(BatteryManager::class.java)
                result.success(
                    mapOf(
                        "level" to battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY),
                        "charging" to battery.isCharging,
                        "heat" to if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            app.getSystemService(PowerManager::class.java).currentThermalStatus
                        } else {
                            0
                        },
                    ),
                )
                return
            }
            "microphone" -> {
                result.success(MicrophoneMonitor.read(app, text("track")))
                return
            }
            "alarmVolume" -> {
                val audio = app.getSystemService(AudioManager::class.java)
                val loudest = audio.getStreamMaxVolume(AudioManager.STREAM_ALARM)
                result.success(audio.getStreamVolume(AudioManager.STREAM_ALARM) / loudest.toDouble())
                return
            }
            "batteryRestricted" -> {
                val power = app.getSystemService(PowerManager::class.java)
                result.success(!power.isIgnoringBatteryOptimizations(app.packageName))
                return
            }
            "openBatterySettings" ->
                activity?.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            else -> {
                result.notImplemented()
                return
            }
        }
        result.success(null)
    }
}
