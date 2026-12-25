package com.tensortlabs.lullacast

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** What the Dart side can ask of [StationService]. */
object StationServiceChannel {
    private var activity: Activity? = null
    private lateinit var app: Context

    fun register(engine: FlutterEngine, activity: Activity) {
        this.activity = activity
        app = activity.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, "lullacast/station_service")
            .setMethodCallHandler(::onCall)
    }

    fun forget(activity: Activity) {
        if (this.activity === activity) this.activity = null
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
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
                StationService.start(
                    app,
                    title = call.argument<String>("title")!!,
                    text = call.argument<String>("text")!!,
                    withCamera = call.argument<Boolean>("camera")!!,
                    whenKnown = { running -> result.success(running) },
                )
            }
            "stop" -> {
                StationService.stop()
                result.success(null)
            }
            "batteryRestricted" -> {
                val power = app.getSystemService(PowerManager::class.java)
                result.success(!power.isIgnoringBatteryOptimizations(app.packageName))
            }
            "battery" -> {
                val battery = app.getSystemService(BatteryManager::class.java)
                result.success(
                    mapOf(
                        "level" to battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY),
                        "charging" to battery.isCharging,
                    ),
                )
            }
            "openBatterySettings" -> {
                activity?.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }
}
