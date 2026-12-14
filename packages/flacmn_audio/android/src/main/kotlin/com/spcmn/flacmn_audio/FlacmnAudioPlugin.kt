package com.spcmn.flacmn_audio

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import java.util.concurrent.atomic.AtomicBoolean

/** The channels: "flacmn_audio" for calls, "flacmn_audio/state" and "flacmn_audio/scope" for what the engine sends
 *  back, "flacmn_audio/computers" for computers running flacmn nearby. The Dart side is lib/flacmn_audio.dart; the
 *  iOS side, which this follows, is ios/flacmn_audio/Sources/flacmn_audio/. */
class FlacmnAudioPlugin : FlutterPlugin, MethodCallHandler, ActivityAware {
    private lateinit var context: Context
    private lateinit var channel: MethodChannel
    private val channels = mutableListOf<EventChannel>()
    private val state = Sink()
    private val scope = Sink()
    private var player: Player? = null
    private lateinit var folders: Folders
    private lateinit var computers: Computers
    private lateinit var recorder: Recorder
    private var activity: Activity? = null
    private var binding: ActivityPluginBinding? = null
    private var background: PowerManager.WakeLock? = null   // see "holdInBackground"

    override fun onAttachedToEngine(b: FlutterPlugin.FlutterPluginBinding) {
        context = b.applicationContext
        folders = Folders(context)
        computers = Computers(context)
        recorder = Recorder(context)
        channel = MethodChannel(b.binaryMessenger, "flacmn_audio")
        channel.setMethodCallHandler(this)
        for ((name, handler) in listOf("flacmn_audio/state" to state, "flacmn_audio/scope" to scope,
                "flacmn_audio/computers" to computers)) {
            channels += EventChannel(b.binaryMessenger, name).also { it.setStreamHandler(handler) }
        }
    }

    override fun onDetachedFromEngine(b: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        channels.forEach { it.setStreamHandler(null) }
        channels.clear()
        player?.release()
        player = null
        recorder.release()
        endBackground()
    }

    override fun onAttachedToActivity(b: ActivityPluginBinding) {
        activity = b.activity
        binding = b
        folders.attach(b)
        recorder.attach(b)
    }

    override fun onDetachedFromActivity() {
        binding?.let { folders.detach(it); recorder.detach(it) }
        activity = null
        binding = null
    }

    override fun onReattachedToActivityForConfigChanges(b: ActivityPluginBinding) = onAttachedToActivity(b)
    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    private fun player(): Player = player ?: Player(context, state, scope).also { player = it }

    private fun endBackground() {
        background?.let { if (it.isHeld) it.release() }
        background = null
    }

    @Suppress("UNCHECKED_CAST")
    override fun onMethodCall(call: MethodCall, result: Result) {
        val args = call.arguments as? Map<String, Any?> ?: emptyMap()
        fun items() = (args["items"] as? List<Map<String, Any?>> ?: emptyList()).mapNotNull { Player.Item.from(it) }
        when (call.method) {
            "setModes" -> {
                player().setModes(args["repeat"] as? Int ?: 0, args["shuffle"] as? Boolean ?: false)
                result.success(null)
            }
            "sleep" -> {
                player().sleep((args["seconds"] as? Number)?.toDouble(), args["stopAfter"] as? Int,
                    (args["fade"] as? Number)?.toDouble() ?: 5.0)
                result.success(null)
            }
            "setQueue" -> {
                (args["repeat"] as? Int)?.let { player().setRepeat(it) }
                player().setQueue(items(), args["index"] as? Int ?: 0, (args["position"] as? Number)?.toDouble() ?: 0.0,
                    args["play"] as? Boolean ?: true)
                result.success(null)
            }
            "updateQueue" -> {
                (args["repeat"] as? Int)?.let { player().setRepeat(it) }
                player().updateQueue(items(), args["index"] as? Int ?: 0)
                result.success(null)
            }
            "play" -> { player().play(); result.success(null) }
            "pause" -> { player().pause(); result.success(null) }
            "seek" -> { player().seek((args["position"] as? Number)?.toDouble() ?: 0.0); result.success(null) }
            "skipTo" -> { player().skip(args["index"] as? Int ?: 0); result.success(null) }
            "setVolume" -> {
                player().volume = (args["volume"] as? Number)?.toFloat() ?: 1f
                result.success(null)
            }
            "setArtwork" -> { player().setArtwork(args["image"] as? ByteArray); result.success(null) }
            "pickFolder" -> folders.pick(result)
            "pickPlaylist" -> folders.pickPlaylist(result)
            "exportFile" -> folders.export(args["path"] as? String ?: "", result)
            "folders" -> result.success(folders.all())
            "forgetFolder" -> { folders.forget(args["path"] as? String ?: ""); result.success(null) }
            "download" -> result.success(null)   // iCloud placeholders only; Android has none
            "readMeta" -> Meta.read(args["path"] as? String ?: "", result)
            "readArtwork" -> Meta.artwork(args["path"] as? String ?: "", result)
            "waveform" -> Waveform.read(args["path"] as? String ?: "", args["bins"] as? Int ?: 400, result)
            "keepAwake" -> {
                val w = activity?.window
                if (args["on"] as? Boolean == true) w?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                else w?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                result.success(null)
            }
            "holdInBackground" -> {
                // a song fetched from flacmn deck while nothing plays: keep the CPU up long enough to finish (as
                // iOS's background task, about 30 s, here a minute) rather than dozing off mid-download
                if (args["on"] as? Boolean == true) {
                    if (background == null) {
                        val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
                        background = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "flacmn:fetch")
                            .also { it.acquire(60_000) }
                    }
                } else {
                    endBackground()
                }
                result.success(null)
            }
            "startRecording" -> recorder.start(result)
            "stopRecording" -> recorder.stop(result)
            "openSettings" -> {
                // the app's own page in Settings, where the microphone is allowed (Tune your room)
                val i = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(i)
                result.success(true)
            }
            "deviceName" -> result.success(
                Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME)
                    ?.takeIf { it.isNotBlank() } ?: Build.MODEL)
            else -> result.notImplemented()
        }
    }
}

/** One event channel's listener. Everything is sent on the main thread, as Flutter requires. `listening` is also read
 *  from the playback thread (the scope tap), so it is an atomic, apart from `events`. */
class Sink : EventChannel.StreamHandler {
    private var events: EventChannel.EventSink? = null   // main thread only
    private val on = AtomicBoolean(false)
    private val main = Handler(Looper.getMainLooper())

    val listening: Boolean get() = on.get()

    fun send(value: Any?) {
        if (Looper.myLooper() == Looper.getMainLooper()) events?.success(value)
        else main.post { events?.success(value) }
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
        events = sink
        on.set(true)
    }

    override fun onCancel(arguments: Any?) {
        events = null
        on.set(false)
    }
}
