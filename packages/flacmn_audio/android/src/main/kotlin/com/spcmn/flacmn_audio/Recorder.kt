package com.spcmn.flacmn_audio

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.AutomaticGainControl
import android.media.audiofx.NoiseSuppressor
import android.os.Build
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.common.PluginRegistry
import java.io.ByteArrayOutputStream

/** The microphone, for room tuning (spcmn/plans/room-tuning.md, "The microphone"): mono 16-bit PCM at 48 kHz, from
 *  the UNPROCESSED source where the phone says it has one, otherwise VOICE_RECOGNITION (meant to be without automatic
 *  gain or noise suppression, though some phones still filter its bass). Noise suppression, automatic gain and echo
 *  cancelling are switched off where the phone offers them. `start` answers with the source used, so the deck can
 *  keep it with the session. The iOS side, which this follows, is Recorder.swift. */
class Recorder(private val context: Context) : PluginRegistry.RequestPermissionsResultListener {
    companion object {
        const val RATE = 48_000
        private const val ASK = 0x6d6e          // the permission request's code ("mn")
    }

    private var activity: Activity? = null
    private var asking: Result? = null
    private var record: AudioRecord? = null
    private var thread: Thread? = null
    @Volatile private var running = false
    private val data = ByteArrayOutputStream()
    private val effects = mutableListOf<android.media.audiofx.AudioEffect>()

    fun attach(b: ActivityPluginBinding) {
        activity = b.activity
        b.addRequestPermissionsResultListener(this)
    }

    fun detach(b: ActivityPluginBinding) {
        b.removeRequestPermissionsResultListener(this)
        activity = null
    }

    private fun allowed() =
        context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    fun start(result: Result) {
        if (allowed()) return begin(result)
        val a = activity ?: return result.error("denied", "flacmn can't ask for the microphone right now.", null)
        if (asking != null) return result.error("busy", "Already asking for the microphone.", null)
        asking = result
        a.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), ASK)
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, grants: IntArray): Boolean {
        if (code != ASK) return false
        val r = asking ?: return true
        asking = null
        if (grants.firstOrNull() == PackageManager.PERMISSION_GRANTED) begin(r)
        else r.error("denied", "flacmn isn't allowed to use the microphone. Allow it in Settings › Apps › flacmn.", null)
        return true
    }

    private fun unprocessed(): Boolean {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        return am.getProperty(AudioManager.PROPERTY_SUPPORT_AUDIO_SOURCE_UNPROCESSED) == "true"
    }

    @SuppressLint("MissingPermission")   // checked in start
    private fun begin(result: Result) {
        if (running) finish()
        val source = if (unprocessed()) MediaRecorder.AudioSource.UNPROCESSED else MediaRecorder.AudioSource.VOICE_RECOGNITION
        val min = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        if (min <= 0) return result.error("record", "This phone can't record at 48 kHz.", null)
        val r = try {
            AudioRecord(source, RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(min, RATE))
        } catch (e: Exception) {
            return result.error("record", "Couldn't start recording: ${e.message}", null)
        }
        if (r.state != AudioRecord.STATE_INITIALIZED || r.sampleRate != RATE) {
            r.release()
            return result.error("record", "Couldn't start recording at 48 kHz.", null)
        }
        // off where the phone has them on by default for this source
        val id = r.audioSessionId
        if (NoiseSuppressor.isAvailable()) NoiseSuppressor.create(id)?.let { it.enabled = false; effects += it }
        if (AutomaticGainControl.isAvailable()) AutomaticGainControl.create(id)?.let { it.enabled = false; effects += it }
        if (AcousticEchoCanceler.isAvailable()) AcousticEchoCanceler.create(id)?.let { it.enabled = false; effects += it }
        synchronized(data) { data.reset() }
        try {
            r.startRecording()
        } catch (e: IllegalStateException) {
            r.release()
            releaseEffects()
            return result.error("record", "Couldn't start recording: ${e.message}", null)
        }
        record = r
        running = true
        thread = Thread({
            val buf = ByteArray(8192)
            while (running) {
                val n = r.read(buf, 0, buf.size)
                if (n > 0) synchronized(data) { data.write(buf, 0, n) }
                else if (n < 0) break
            }
        }, "flacmn-recorder").also { it.start() }
        result.success(mapOf(
            "rate" to RATE,
            "source" to if (source == MediaRecorder.AudioSource.UNPROCESSED) "unprocessed" else "voice_recognition",
            "inputRate" to r.sampleRate,
            "model" to "${Build.MANUFACTURER} ${Build.MODEL}",
        ))
    }

    fun stop(result: Result) = result.success(finish())

    private fun finish(): ByteArray {
        running = false
        thread?.join(1000)
        thread = null
        record?.let {
            try { it.stop() } catch (_: IllegalStateException) {}
            it.release()
        }
        record = null
        releaseEffects()
        return synchronized(data) { data.toByteArray().also { data.reset() } }
    }

    private fun releaseEffects() {
        effects.forEach { it.release() }
        effects.clear()
    }

    fun release() {
        if (running) finish()
    }
}
