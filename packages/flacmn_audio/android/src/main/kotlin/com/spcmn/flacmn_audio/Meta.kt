package com.spcmn.flacmn_audio

import android.media.AudioFormat
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel.Result
import java.io.File
import java.util.concurrent.Executors

/** Tags and stream details of files that aren't FLAC (MP3, AAC, ALAC, WAV), through Android's own readers, in the
 *  shape the app's Dart FLAC reader gives (lib/library/flac.dart). FLAC itself is read in Dart. */
object Meta {
    private val pool = Executors.newFixedThreadPool(2)
    private val main = Handler(Looper.getMainLooper())

    private val lossy = setOf(MediaFormat.MIMETYPE_AUDIO_MPEG, MediaFormat.MIMETYPE_AUDIO_AAC,
        MediaFormat.MIMETYPE_AUDIO_OPUS, MediaFormat.MIMETYPE_AUDIO_VORBIS)

    fun read(path: String, result: Result) = pool.execute {
        val m = mutableMapOf<String, Any>()
        val tags = mutableMapOf<String, String>()
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(path)
            val format = audioFormat(path)
            val mime = format?.getString(MediaFormat.KEY_MIME) ?: ""
            val sr = format?.intOr(MediaFormat.KEY_SAMPLE_RATE) ?: 0
            val dur = (r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0) / 1000.0
            m["sr"] = sr
            m["dur"] = dur
            m["bps"] = if (mime in lossy) 0 else bitDepth(format, r)   // lossy formats have none
            m["codec"] = if (mime == "audio/alac") "alac" else ""
            if (dur > 0) m["kbps"] = File(path).length() * 8 / dur / 1000
            fun tag(name: String, key: Int) {
                r.extractMetadata(key)?.trim()?.takeIf { it.isNotEmpty() }?.let { tags[name] = it }
            }
            tag("TITLE", MediaMetadataRetriever.METADATA_KEY_TITLE)
            tag("ARTIST", MediaMetadataRetriever.METADATA_KEY_ARTIST)
            tag("ALBUMARTIST", MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST)
            tag("ALBUM", MediaMetadataRetriever.METADATA_KEY_ALBUM)
            tag("DATE", MediaMetadataRetriever.METADATA_KEY_YEAR)
            if ("DATE" !in tags) tag("DATE", MediaMetadataRetriever.METADATA_KEY_DATE)
            if ("DATE" !in tags) id3Year(path)?.let { tags["DATE"] = it }   // ID3v2.4's TDRC, which Android skips
            tag("TRACKNUMBER", MediaMetadataRetriever.METADATA_KEY_CD_TRACK_NUMBER)   // "3" or "3/12"
            tag("DISCNUMBER", MediaMetadataRetriever.METADATA_KEY_DISC_NUMBER)
            tag("GENRE", MediaMetadataRetriever.METADATA_KEY_GENRE)             // "Rock", "(17)" or "Rock; Pop"
            tag("COMPILATION", MediaMetadataRetriever.METADATA_KEY_COMPILATION) // "1" for a compilation
        } catch (_: Exception) {
            // unreadable: the empty answer, as iOS gives
        } finally {
            r.release()
        }
        m["tags"] = tags
        main.post { result.success(m) }
    }

    /** The cover embedded in an MP3 or M4A file, or null. */
    fun artwork(path: String, result: Result) = pool.execute {
        val r = MediaMetadataRetriever()
        val bytes = try {
            r.setDataSource(path)
            r.embeddedPicture
        } catch (_: Exception) {
            null
        } finally {
            r.release()
        }
        main.post { result.success(bytes) }
    }

    private fun audioFormat(path: String): MediaFormat? {
        val x = MediaExtractor()
        return try {
            x.setDataSource(path)
            (0 until x.trackCount).map { x.getTrackFormat(it) }
                .firstOrNull { it.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true }
        } catch (_: Exception) {
            null
        } finally {
            x.release()
        }
    }

    /** The year from an MP3's ID3v2 tag (TDRC in 2.4, TYER in 2.3), for when the retriever has none: Android reads
     *  neither from a 2.4 tag. */
    private fun id3Year(path: String): String? = try {
        File(path).inputStream().use { input ->
            val head = ByteArray(10)
            if (input.read(head) != 10 || String(head, 0, 3, Charsets.ISO_8859_1) != "ID3") return null
            val version = head[3].toInt()
            fun syncsafe(b: ByteArray, at: Int) = (0 until 4).fold(0) { n, k -> (n shl 7) or (b[at + k].toInt() and 0x7F) }
            fun plain(b: ByteArray, at: Int) = (0 until 4).fold(0) { n, k -> (n shl 8) or (b[at + k].toInt() and 0xFF) }
            val size = syncsafe(head, 6)
            val tag = ByteArray(size)
            if (input.read(tag) < size) return null
            var at = 0
            while (at + 10 <= size && tag[at] != 0.toByte()) {
                val id = String(tag, at, 4, Charsets.ISO_8859_1)
                val len = if (version >= 4) syncsafe(tag, at + 4) else plain(tag, at + 4)
                if (len <= 0 || at + 10 + len > size) break
                if (id == "TDRC" || id == "TYER") {
                    val text = String(tag, at + 11, len - 1, Charsets.ISO_8859_1).filter { it.isDigit() || it == '-' }
                    return text.takeIf { it.length >= 4 }
                }
                at += 10 + len
            }
            null
        }
    } catch (_: Exception) {
        null
    }

    /** WAV says its bit depth as its PCM encoding; ALAC's comes from the retriever (Android 12 and on). */
    private fun bitDepth(f: MediaFormat?, r: MediaMetadataRetriever): Int {
        if (Build.VERSION.SDK_INT >= 31) {
            r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITS_PER_SAMPLE)?.toIntOrNull()
                ?.takeIf { it > 0 }?.let { return it }
        }
        return when (f?.intOr(MediaFormat.KEY_PCM_ENCODING)) {
            AudioFormat.ENCODING_PCM_8BIT -> 8
            AudioFormat.ENCODING_PCM_16BIT -> 16
            AudioFormat.ENCODING_PCM_24BIT_PACKED -> 24
            AudioFormat.ENCODING_PCM_32BIT, AudioFormat.ENCODING_PCM_FLOAT -> 32
            else -> 0
        }
    }
}

internal fun MediaFormat.intOr(key: String, or: Int = 0): Int = if (containsKey(key)) getInteger(key) else or
