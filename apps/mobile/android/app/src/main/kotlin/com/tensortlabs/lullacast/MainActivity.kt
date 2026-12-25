package com.tensortlabs.lullacast

import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache

class MainActivity : FlutterActivity() {
    /**
     * While the Station is listening, the app's engine outlives this screen.
     *
     * Overnight, Android may destroy the screen to save memory, or someone may swipe the app
     * away. By default that would end the monitoring too, while the notification still said
     * it was listening.
     */
    override fun provideFlutterEngine(context: Context): FlutterEngine {
        val cache = FlutterEngineCache.getInstance()
        return cache.get(ENGINE)
            ?: FlutterEngine(context.applicationContext).also { cache.put(ENGINE, it) }
    }

    override fun shouldDestroyEngineWithHost() = !StationService.isRunning

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        StationServiceChannel.register(flutterEngine, this)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        StationServiceChannel.forget(this)
        if (shouldDestroyEngineWithHost()) FlutterEngineCache.getInstance().remove(ENGINE)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private companion object {
        const val ENGINE = "main"
    }
}
