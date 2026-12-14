package com.spcmn.flacmn_audio

import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player as Media3Player
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.audio.TeeAudioProcessor
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** The play queue, on Media3's ExoPlayer. The whole queue is ExoPlayer's playlist, which it plays without a gap
 *  between files; a queue edit (Play Next, a reorder) changes the playlist around the item playing, keeping what's
 *  already lined up behind it where that's still next, so it carries on undisturbed. A tee in the audio sink sends
 *  the decoded samples to Dart for the oscilloscope. The lock screen, notification and headset buttons are a
 *  MediaSession in [PlaybackService]. Each song's ReplayGain (`Item.gain`, worked out in Dart) is the player's volume
 *  while it plays, set as ExoPlayer moves to it: lowering only (a gain over 1 plays at 1), and changed when ExoPlayer
 *  says the song has changed, not on its first sample as on iOS. Everything here runs on the main thread. */
class Player(private val context: Context, private val state: Sink, private val scope: Sink) {
    data class Item(val path: String, val title: String, val artist: String, val album: String,
                    val gain: Float = 1f) {
        companion object {
            fun from(m: Map<String, Any?>): Item? {
                val path = m["path"] as? String ?: return null
                val gain = (m["gain"] as? Number)?.toFloat()?.takeIf { it.isFinite() && it > 0f } ?: 1f
                return Item(path, m["title"] as? String ?: File(path).nameWithoutExtension,
                    m["artist"] as? String ?: "", m["album"] as? String ?: "", gain)
            }
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private var items: List<Item> = emptyList()
    private var artwork: ByteArray? = null
    private var error: String? = null
    private var stopAfter: Int? = null       // sleep: pause at the end of this item
    private var sleepAt = 0L                 // sleep: pause at this uptime (ms), fading out over [sleepFade]; 0 none
    private var sleepFade = 5000L
    private var repeatSet = Media3Player.REPEAT_MODE_OFF   // what the app asked for ([setRepeat])
    private var shuffled = false                           // the app's queue is shuffled (only to read a toggle)
    private var once = mutableMapOf<String, Any>()   // said with the next state only ("slept")
    private val sleeper = object : Runnable {
        override fun run() = sleepTick()
    }
    private val ticker = object : Runnable {
        override fun run() {
            sendState()
            main.postDelayed(this, 250)
        }
    }

    val exo: ExoPlayer = ExoPlayer.Builder(context, object : DefaultRenderersFactory(context) {
        override fun buildAudioSink(context: Context, enableFloatOutput: Boolean,
                                    enableAudioTrackPlaybackParams: Boolean): AudioSink =
            DefaultAudioSink.Builder(context)
                .setAudioProcessors(arrayOf(TeeAudioProcessor(ScopeTap(scope))))
                .setEnableFloatOutput(enableFloatOutput)
                .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
                .build()
    })
        // calls, alarms and other apps' audio pause it (audio focus); headphones pulled out pause it
        .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build(), true)
        .setHandleAudioBecomingNoisy(true)
        .setWakeMode(C.WAKE_MODE_LOCAL)
        .build()

    private var asked = 1f                   // the volume asked for; the sleep timer's fade goes under it
    private var faded = 1f

    /** The app's own volume; the sleep timer's fade and the song's ReplayGain are applied on top ([applyGain]). */
    var volume: Float
        get() = asked
        set(v) {
            asked = v
            applyGain()
        }

    private fun fadeTo(f: Float) {
        faded = f
        applyGain()
    }

    /** The song playing's ReplayGain times the app's volume and the fade, as the player's volume (at most 1). */
    private fun applyGain() {
        val g = items.getOrNull(exo.currentMediaItemIndex)?.gain ?: 1f
        exo.volume = (asked * faded * g.coerceAtMost(1f)).coerceIn(0f, 1f)
    }

    init {
        shared = this
        exo.addListener(object : Media3Player.Listener {
            override fun onEvents(player: Media3Player, events: Media3Player.Events) {
                if (player.playWhenReady) startTimer() else stopTimer()
                sendState()
            }

            override fun onMediaItemTransition(item: MediaItem?, reason: Int) {
                applyGain()
                withArtwork()
                holdAtEnd()
            }

            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                // paused at the end of the sleep timer's song or album: ready at the next one
                if (!playWhenReady && reason == Media3Player.PLAY_WHEN_READY_CHANGE_REASON_END_OF_MEDIA_ITEM &&
                    stopAfter != null) {
                    stopAfter = null
                    exo.pauseAtEndOfMediaItems = false
                    once["slept"] = true
                    if (exo.hasNextMediaItem()) exo.seekToNextMediaItem()
                    sendState()
                }
            }

            // repeat and shuffle asked by a controller (Android Auto, a watch, the notification): the app keeps the
            // queue and decides, so ExoPlayer's own modes go back to what the app set and the app is asked
            override fun onRepeatModeChanged(mode: Int) {
                if (mode == repeatSet) return
                exo.repeatMode = repeatSet
                once["askRepeat"] = when (mode) {
                    Media3Player.REPEAT_MODE_ALL -> 1
                    Media3Player.REPEAT_MODE_ONE -> 2
                    else -> 0
                }
                sendState()
            }

            override fun onShuffleModeEnabledChanged(on: Boolean) {
                if (!on) return
                exo.shuffleModeEnabled = false   // ExoPlayer's shuffle would play its own order: the app shuffles
                once["askShuffle"] = !shuffled
                sendState()
            }

            override fun onPlaybackStateChanged(s: Int) {
                if (s == Media3Player.STATE_ENDED) {     // the end of the queue: back to the start of the last song
                    exo.pause()
                    exo.seekTo(exo.currentMediaItemIndex, 0)
                }
            }

            override fun onPlayerError(e: PlaybackException) {
                val i = exo.currentMediaItemIndex
                error = "Couldn't open ${items.getOrNull(i)?.path?.let { File(it).name } ?: "the song"}"
                if (exo.hasNextMediaItem()) {            // skip what can't be played, as a CD player would
                    exo.seekToNextMediaItem()
                    exo.prepare()
                } else {
                    exo.pause()
                }
                sendState()
            }
        })
    }

    fun release() {
        stopTimer()
        exo.release()
        context.stopService(Intent(context, PlaybackService::class.java))
        if (shared === this) shared = null
    }

    // ---- the queue

    /** What follows a song's end: 0 the next, 1 round to the first after the last, 2 the same song (ExoPlayer's own
     *  repeat modes, gapless as its playlist is). */
    fun setRepeat(mode: Int) {
        repeatSet = when (mode) {
            1 -> Media3Player.REPEAT_MODE_ALL
            2 -> Media3Player.REPEAT_MODE_ONE
            else -> Media3Player.REPEAT_MODE_OFF
        }
        exo.repeatMode = repeatSet
    }

    /** Repeat and shuffle from the app ([shuffle] only so a controller's shuffle button can be read as a toggle). */
    fun setModes(repeat: Int, shuffle: Boolean) {
        shuffled = shuffle
        setRepeat(repeat)
    }

    /** The sleep timer: pause [seconds] from now, fading out over the last [fade]; or at the end of item [stop];
     *  neither turns it off. On the main looper, which runs while the playback service keeps the app in the
     *  foreground. */
    fun sleep(seconds: Double?, stop: Int?, fade: Double) {
        main.removeCallbacks(sleeper)
        fadeTo(1f)
        sleepFade = (fade * 1000).toLong().coerceAtLeast(0)
        sleepAt = seconds?.let { android.os.SystemClock.uptimeMillis() + (it * 1000).toLong() } ?: 0L
        stopAfter = stop
        holdAtEnd()
        if (sleepAt > 0) main.postAtTime(sleeper, sleepAt - sleepFade)
    }

    private fun holdAtEnd() {
        exo.pauseAtEndOfMediaItems = stopAfter != null && stopAfter == exo.currentMediaItemIndex
    }

    private fun sleepTick() {
        val left = sleepAt - android.os.SystemClock.uptimeMillis()
        if (left > 0) {
            if (exo.isPlaying && sleepFade > 0) fadeTo((left.toFloat() / sleepFade).coerceIn(0f, 1f))
            main.postDelayed(sleeper, 50)
            return
        }
        sleepAt = 0
        exo.pause()
        fadeTo(1f)
        once["slept"] = true
        sendState()
    }

    fun setQueue(new: List<Item>, index: Int, position: Double, play: Boolean) {
        items = new
        if (new.isEmpty()) {
            exo.clearMediaItems()
            sendState()
            return
        }
        val i = index.coerceIn(0, new.size - 1)
        exo.setMediaItems(new.mapIndexed { k, it -> mediaItem(it, if (k == i) artwork else null) }, i,
            (position * 1000).toLong())
        exo.prepare()
        applyGain()
        if (play) play() else exo.pause()
    }

    /** Change the queue around the item that's playing (Play Next, Add to Queue, a reorder) without interrupting it;
     *  [newIndex] is where that item now sits. The items after it that stay next stay in ExoPlayer's playlist, so one
     *  already being read ahead carries on; the rest are swapped. */
    fun updateQueue(new: List<Item>, newIndex: Int) {
        val cur = exo.currentMediaItemIndex
        if (cur !in items.indices || newIndex !in new.indices || new[newIndex].path != items[cur].path ||
            exo.mediaItemCount != items.size) {
            setQueue(new, newIndex, 0.0, false)
            return
        }
        val oldAfter = items.subList(cur + 1, items.size)
        val newAfter = new.subList(newIndex + 1, new.size)
        var keep = 0
        while (keep < oldAfter.size && keep < newAfter.size && oldAfter[keep].path == newAfter[keep].path) keep++
        if (cur + 1 + keep < items.size) exo.removeMediaItems(cur + 1 + keep, items.size)
        if (keep < newAfter.size) exo.addMediaItems(cur + 1 + keep, newAfter.drop(keep).map { mediaItem(it, null) })
        if (cur > 0) exo.removeMediaItems(0, cur)
        if (newIndex > 0) exo.addMediaItems(0, new.subList(0, newIndex).map { mediaItem(it, null) })
        items = new                              // the song playing keeps its gain; those after it take theirs
        sendState()
    }

    fun play() {
        if (items.isEmpty()) return
        if (exo.playbackState == Media3Player.STATE_IDLE) exo.prepare()   // after an error
        // started here, while the app is in front, so it can stay in the foreground playing when the app goes back
        context.startService(Intent(context, PlaybackService::class.java))
        exo.play()
    }

    fun pause() = exo.pause()

    fun seek(seconds: Double) = exo.seekTo((seconds * 1000).toLong().coerceAtLeast(0))

    fun skip(i: Int) {
        if (items.isEmpty()) return
        exo.seekTo(i.coerceIn(0, items.size - 1), 0)
    }

    /** The cover the lock screen and notification show; Dart sends it as the album changes. */
    fun setArtwork(image: ByteArray?) {
        artwork = image
        withArtwork()
    }

    /** Give the item playing the current cover: a change to its metadata alone, which doesn't interrupt it. */
    private fun withArtwork() {
        val i = exo.currentMediaItemIndex
        val it = items.getOrNull(i) ?: return
        val now = exo.currentMediaItem ?: return
        if (now.mediaMetadata.artworkData === artwork) return
        exo.replaceMediaItem(i, mediaItem(it, artwork))
    }

    private fun mediaItem(it: Item, art: ByteArray?) = MediaItem.Builder()
        .setUri(Uri.fromFile(File(it.path)))
        .setMediaId(it.path)
        .setMediaMetadata(MediaMetadata.Builder().setTitle(it.title).setArtist(it.artist).setAlbumTitle(it.album)
            .apply { if (art != null) setArtworkData(art, MediaMetadata.PICTURE_TYPE_FRONT_COVER) }.build())
        .build()

    // ---- state

    private fun sendState() {
        val playing = exo.playWhenReady && exo.playbackState != Media3Player.STATE_IDLE
        val duration = exo.duration.takeIf { it != C.TIME_UNSET } ?: 0
        val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val m = mutableMapOf<String, Any>(
            "playing" to playing, "index" to exo.currentMediaItemIndex, "position" to exo.currentPosition / 1000.0,
            "duration" to duration / 1000.0, "fileRate" to (exo.audioFormat?.sampleRate?.coerceAtLeast(0) ?: 0),
            "outputRate" to (am.getProperty(AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE)?.toIntOrNull() ?: 0),
        )
        error?.let {
            m["error"] = it
            error = null
        }
        m.putAll(once)
        once.clear()
        state.send(m)
    }

    private var ticking = false

    private fun startTimer() {
        if (ticking) return
        ticking = true
        main.postDelayed(ticker, 250)
    }

    private fun stopTimer() {
        ticking = false
        main.removeCallbacks(ticker)
    }

    companion object {
        /** The one player, for [PlaybackService]'s session. */
        var shared: Player? = null
    }
}

/** The decoded audio on its way to the speaker, as interleaved stereo floats for the oscilloscope. Runs on
 *  ExoPlayer's playback thread, a little ahead of what's heard (by the audio track's buffer). */
private class ScopeTap(private val scope: Sink) : TeeAudioProcessor.AudioBufferSink {
    private var rate = 0
    private var channels = 0
    private var encoding = C.ENCODING_INVALID

    override fun flush(sampleRateHz: Int, channelCount: Int, encoding: Int) {
        rate = sampleRateHz
        channels = channelCount
        this.encoding = encoding
    }

    override fun handleBuffer(buffer: ByteBuffer) {
        if (!scope.listening || channels == 0) return
        val b = buffer.duplicate().order(ByteOrder.nativeOrder())
        val bytes = when (encoding) {
            C.ENCODING_PCM_16BIT -> 2
            C.ENCODING_PCM_24BIT -> 3
            C.ENCODING_PCM_32BIT, C.ENCODING_PCM_FLOAT -> 4
            else -> return
        }
        val n = b.remaining() / (bytes * channels)
        if (n == 0) return
        val out = FloatArray(n * 2)
        val r = if (channels > 1) 1 else 0
        val base = b.position()
        for (i in 0 until n) {
            val at = base + i * bytes * channels
            out[2 * i] = sample(b, at, bytes)
            out[2 * i + 1] = sample(b, at + r * bytes, bytes)
        }
        scope.send(mapOf("samples" to out, "rate" to rate))
    }

    private fun sample(b: ByteBuffer, at: Int, bytes: Int): Float = when {
        encoding == C.ENCODING_PCM_FLOAT -> b.getFloat(at)
        bytes == 2 -> b.getShort(at) / 32768f
        bytes == 3 -> ((b.get(at).toInt() and 0xFF) or ((b.get(at + 1).toInt() and 0xFF) shl 8) or
            (b.get(at + 2).toInt() shl 16)) / 8388608f
        else -> b.getInt(at) / 2147483648f
    }
}
