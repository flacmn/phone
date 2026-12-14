package com.spcmn.flacmn_audio

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodChannel.Result
import java.nio.ByteOrder
import java.util.concurrent.Executors
import kotlin.math.sqrt

/** A whole song's shape, for Now playing's scrubber: the file decoded once, start to end, with MediaCodec, and cut
 *  into `bins` equal slices, each the loudness (RMS of its channels) of its part of the song. Off the main thread, one
 *  song at a time. The app scales it and keeps it (lib/app/collection.dart, `waveform`). */
object Waveform {
    private val queue = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun read(path: String, bins: Int, result: Result) = queue.execute {
        val out = try {
            levels(path, maxOf(1, bins))
        } catch (e: Exception) {
            Log.w("flacmn", "waveform of $path", e)
            null
        }
        main.post { result.success(out) }
    }

    private fun levels(path: String, bins: Int): FloatArray? {
        val x = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            x.setDataSource(path)
            val track = (0 until x.trackCount)
                .firstOrNull { x.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true }
                ?: return null
            x.selectTrack(track)
            val format = x.getTrackFormat(track)
            val durationUs = if (format.containsKey(MediaFormat.KEY_DURATION)) format.getLong(MediaFormat.KEY_DURATION)
            else return null
            val c = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec = c
            c.configure(format, null, null, 0)
            c.start()

            var sr = format.intOr(MediaFormat.KEY_SAMPLE_RATE)
            var channels = format.intOr(MediaFormat.KEY_CHANNEL_COUNT, 1)
            var total = durationUs * sr / 1_000_000                    // frames, from the stated length
            if (total <= 0) return null
            val out = FloatArray(bins)
            var bin = 0
            var sum = 0.0
            var count = 0
            var end = total / bins                                     // the first frame of the next slice
            var frame = 0L
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            while (true) {
                if (!inputDone) {
                    val i = c.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val n = x.readSampleData(c.getInputBuffer(i)!!, 0)
                        if (n < 0) {
                            c.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            c.queueInputBuffer(i, 0, n, x.sampleTime, 0)
                            x.advance()
                        }
                    }
                }
                val o = c.dequeueOutputBuffer(info, 10_000)
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val f = c.outputFormat
                    channels = f.intOr(MediaFormat.KEY_CHANNEL_COUNT, channels)
                    val rate = f.intOr(MediaFormat.KEY_SAMPLE_RATE, sr)
                    if (rate != sr && rate > 0) {
                        sr = rate
                        total = durationUs * sr / 1_000_000
                        end = total * (bin + 1) / bins
                    }
                } else if (o >= 0) {
                    // each buffer's own encoding: a decoder may hand over float (a hi-res FLAC on some phones) or
                    // 16 bit whatever was asked, and reading one as the other gave NaN and half a song (Pixel 2 XL)
                    val float = c.getOutputFormat(o).intOr(MediaFormat.KEY_PCM_ENCODING,
                        AudioFormat.ENCODING_PCM_16BIT) == AudioFormat.ENCODING_PCM_FLOAT
                    val b = c.getOutputBuffer(o)!!.order(ByteOrder.nativeOrder())
                    b.position(info.offset)
                    b.limit(info.offset + info.size)
                    val samples = if (float) b.asFloatBuffer() else null
                    val shorts = if (float) null else b.asShortBuffer()
                    val frames = (samples?.remaining() ?: shorts!!.remaining()) / channels
                    for (k in 0 until frames) {
                        while (frame >= end && bin < bins - 1) {       // this slice is done: on to the next
                            out[bin] = if (count > 0) sqrt(sum / count).toFloat() else 0f
                            bin++
                            sum = 0.0
                            count = 0
                            end = total * (bin + 1) / bins
                        }
                        var s = 0f
                        for (ch in 0 until channels) {
                            val v = samples?.get(k * channels + ch) ?: (shorts!!.get(k * channels + ch) / 32768f)
                            s += v * v
                        }
                        sum += s / channels
                        count++
                        frame++
                    }
                    c.releaseOutputBuffer(o, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            }
            if (count > 0) out[bin] = sqrt(sum / count).toFloat()
            return out
        } finally {
            try {
                codec?.stop()
            } catch (_: Exception) {
            }
            codec?.release()
            x.release()
        }
    }
}
