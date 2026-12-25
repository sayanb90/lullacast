package com.tensortlabs.lullacast

import android.content.Context
import android.media.AudioManager
import android.os.Build
import android.os.SystemClock
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import com.cloudwebrtc.webrtc.audio.LocalAudioTrack
import java.nio.ByteBuffer
import org.webrtc.AudioTrackSink

/**
 * Watches what the microphone really delivers, before WebRTC cleans it up.
 *
 * Android silences an app's microphone without telling the app: the recording goes on, full of
 * zeros. WebRTC's own figures cannot show that, because its echo canceller adds faint noise.
 */
object MicrophoneMonitor : AudioTrackSink {
    /** WebRTC stops recording while nobody is connected, which says nothing about the microphone. */
    private const val STALE_MS = 15_000

    private var track: LocalAudioTrack? = null
    private var lastRead = 0L

    @Volatile private var lastBuffer = 0L

    @Volatile private var lastSound = 0L

    /** Null if there is no such track. */
    fun read(context: Context, trackId: String): Map<String, Any>? {
        val current = FlutterWebRTCPlugin.sharedSingleton?.getLocalTrack(trackId) as? LocalAudioTrack
            ?: return null
        val now = SystemClock.elapsedRealtime()
        if (current !== track) {
            track?.removeSink(this)
            track = current
            current.addSink(this)
            lastRead = 0
        }
        if (now - lastRead > STALE_MS) {
            lastBuffer = now
            lastSound = now
        }
        lastRead = now
        return mapOf(
            "sinceBuffer" to (now - lastBuffer).toInt(),
            "sinceSound" to (now - lastSound).toInt(),
            "silenced" to isSilenced(context),
        )
    }

    /** Whether Android is silencing a recording. It does not say whose. */
    private fun isSilenced(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        return context.getSystemService(AudioManager::class.java)
            .activeRecordingConfigurations
            .any { it.isClientSilenced }
    }

    override fun onData(
        audioData: ByteBuffer,
        bitsPerSample: Int,
        sampleRate: Int,
        numberOfChannels: Int,
        numberOfFrames: Int,
        absoluteCaptureTimestampMs: Long,
    ) {
        val now = SystemClock.elapsedRealtime()
        lastBuffer = now
        for (i in audioData.position() until audioData.limit()) {
            if (audioData.get(i) != 0.toByte()) {
                lastSound = now
                return
            }
        }
    }
}
