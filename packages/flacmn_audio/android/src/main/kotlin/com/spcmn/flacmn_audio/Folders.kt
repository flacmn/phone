package com.spcmn.flacmn_audio

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.common.PluginRegistry
import org.json.JSONObject
import java.io.File

/** The music folders the user picked with the system's folder picker. Dart reads files by path with dart:io, so each
 *  picked folder is turned into its path on the phone's storage (/storage/emulated/0/Music/…, or a card's
 *  /storage/XXXX-XXXX/…), and the app asks for permission to read audio and images there (READ_MEDIA_AUDIO and
 *  READ_MEDIA_IMAGES, the images for covers and artist photos; READ_EXTERNAL_STORAGE before Android 13). A folder
 *  from somewhere without a path (Google Drive, another app's provider) is refused. The app's own folder comes
 *  first, as iOS's Documents folder does. */
class Folders(private val context: Context) : PluginRegistry.ActivityResultListener,
    PluginRegistry.RequestPermissionsResultListener {
    private val prefs = context.getSharedPreferences("flacmn", Context.MODE_PRIVATE)
    private val key = "folders"   // JSON: path -> the tree URI it was picked as
    private var activity: Activity? = null
    private var pending: Result? = null
    private var exporting: File? = null   // the file being saved, while the save sheet is up

    fun attach(b: ActivityPluginBinding) {
        activity = b.activity
        b.addActivityResultListener(this)
        b.addRequestPermissionsResultListener(this)
    }

    fun detach(b: ActivityPluginBinding) {
        b.removeActivityResultListener(this)
        b.removeRequestPermissionsResultListener(this)
        activity = null
    }

    fun pick(result: Result) {
        if (pending != null) return result.error("busy", "A folder picker is already open", null)
        val a = activity ?: return result.error("no_view", "Nothing to show the folder picker on", null)
        pending = result
        val missing = permissions.filter { a.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (missing.isEmpty()) openPicker(a) else a.requestPermissions(missing.toTypedArray(), PERMISSIONS)
    }

    override fun onRequestPermissionsResult(code: Int, perms: Array<out String>, grants: IntArray): Boolean {
        if (code != PERMISSIONS) return false
        val a = activity
        val audio = permissions.first()
        if (a == null || a.checkSelfPermission(audio) != PackageManager.PERMISSION_GRANTED) {
            finish { it.error("denied", "flacmn wasn't allowed to read music on this phone", null) }
        } else {
            openPicker(a)   // images may be refused: the songs still play, without folder covers
        }
        return true
    }

    private fun openPicker(a: Activity) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        try {
            a.startActivityForResult(intent, PICK)
        } catch (e: Exception) {
            finish { it.error("no_picker", "This phone has no folder picker", null) }
        }
    }

    /** An M3U or M3U8 playlist picked with the system's file picker, copied into the app's cache under its own name
     *  so Dart can read it by path. */
    fun pickPlaylist(result: Result) {
        if (pending != null) return result.error("busy", "A picker is already open", null)
        val a = activity ?: return result.error("no_view", "Nothing to show the picker on", null)
        pending = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
            .putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("audio/x-mpegurl", "audio/mpegurl", "application/x-mpegurl",
                "application/vnd.apple.mpegurl", "application/octet-stream", "text/plain"))
        try {
            a.startActivityForResult(intent, PICK_PLAYLIST)
        } catch (e: Exception) {
            finish { it.error("no_picker", "This phone has no file picker", null) }
        }
    }

    /** The system's save sheet for the file at [path] (an exported playlist), under its own name. True once saved. */
    fun export(path: String, result: Result) {
        if (pending != null) return result.error("busy", "A picker is already open", null)
        val a = activity ?: return result.error("no_view", "Nothing to show the save sheet on", null)
        val file = File(path)
        pending = result
        exporting = file
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
            .setType("audio/x-mpegurl").putExtra(Intent.EXTRA_TITLE, file.name)
        try {
            a.startActivityForResult(intent, EXPORT)
        } catch (e: Exception) {
            exporting = null
            finish { it.error("no_picker", "This phone has no save sheet", null) }
        }
    }

    private fun playlistPicked(uri: Uri?) {
        if (uri == null) return finish { it.success(null) }
        try {
            var name = "Playlist.m3u"
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) c.getString(0)?.takeIf { it.isNotBlank() }?.let { name = it }
            }
            val dir = File(context.cacheDir, "import").apply { mkdirs() }
            val to = File(dir, name.replace('/', '-'))
            context.contentResolver.openInputStream(uri)?.use { i -> to.outputStream().use { i.copyTo(it) } }
                ?: return finish { it.error("unreadable", "Couldn't read that file", null) }
            finish { it.success(to.absolutePath) }
        } catch (e: Exception) {
            finish { it.error("unreadable", "Couldn't read that file: ${e.message}", null) }
        }
    }

    private fun saved(uri: Uri?) {
        val file = exporting
        exporting = null
        if (uri == null || file == null) return finish { it.success(false) }
        try {
            context.contentResolver.openOutputStream(uri, "wt")?.use { o -> file.inputStream().use { it.copyTo(o) } }
                ?: return finish { it.error("unwritable", "Couldn't save there", null) }
            finish { it.success(true) }
        } catch (e: Exception) {
            finish { it.error("unwritable", "Couldn't save there: ${e.message}", null) }
        }
    }

    override fun onActivityResult(code: Int, resultCode: Int, data: Intent?): Boolean {
        if (code == PICK_PLAYLIST || code == EXPORT) {
            val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
            if (code == PICK_PLAYLIST) playlistPicked(uri) else saved(uri)
            return true
        }
        if (code != PICK) return false
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            finish { it.success(null) }
            return true
        }
        val path = pathOf(uri)
        if (path == null || !File(path).isDirectory) {
            finish { it.error("unsupported", "flacmn can only read folders on the phone or its memory card", null) }
            return true
        }
        try {
            context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } catch (_: SecurityException) {
            // reading by path rests on the media permission; the tree grant is only kept to show it's ours
        }
        store(saved().apply { put(path, uri.toString()) })
        finish { it.success(path) }
        return true
    }

    /** The app's own folder first, then every picked folder that can be reached now. One that can't (a card that's
     *  out) is kept for next time. */
    fun all(): List<String> {
        val docs = documents()
        val s = saved()
        val picked = s.keys().asSequence().filter { File(it).isDirectory && it != docs }.sorted().toList()
        return listOf(docs) + picked
    }

    fun forget(path: String) {
        val s = saved()
        s.optString(path).takeIf { it.isNotEmpty() }?.let {
            try {
                context.contentResolver.releasePersistableUriPermission(Uri.parse(it),
                    Intent.FLAG_GRANT_READ_URI_PERMISSION)
            } catch (_: SecurityException) {
            }
        }
        s.remove(path)
        store(s)
    }

    /** Where albums copied in over USB and received from desktop flacmn go: Android/data/com.spcmn.flacmn/files,
     *  which a computer sees over USB. */
    private fun documents(): String =
        (context.getExternalFilesDir(null) ?: context.filesDir).also { it.mkdirs() }.absolutePath

    private fun finish(f: (Result) -> Unit) {
        pending?.let(f)
        pending = null
    }

    private fun saved(): JSONObject = try {
        JSONObject(prefs.getString(key, "{}") ?: "{}")
    } catch (_: Exception) {
        JSONObject()
    }

    private fun store(o: JSONObject) = prefs.edit().putString(key, o.toString()).apply()

    companion object {
        private const val PICK = 0x666c   // "fl"
        private const val PERMISSIONS = 0x666d
        private const val PICK_PLAYLIST = 0x666e
        private const val EXPORT = 0x666f

        val permissions: List<String> =
            if (Build.VERSION.SDK_INT >= 33) listOf(Manifest.permission.READ_MEDIA_AUDIO,
                Manifest.permission.READ_MEDIA_IMAGES)
            else listOf(Manifest.permission.READ_EXTERNAL_STORAGE)

        /** A folder picked from the phone's own storage as a path: "primary:Music/Albums" is
         *  /storage/emulated/0/Music/Albums, "1A2B-3C4D:Music" is /storage/1A2B-3C4D/Music. */
        fun pathOf(tree: Uri): String? {
            if (tree.authority != "com.android.externalstorage.documents") return null
            val id = try {
                DocumentsContract.getTreeDocumentId(tree)
            } catch (_: Exception) {
                return null
            }
            val volume = id.substringBefore(':')
            val rest = id.substringAfter(':', "")
            val root = if (volume == "primary") Environment.getExternalStorageDirectory().absolutePath
            else "/storage/$volume"
            return if (rest.isEmpty()) root else "$root/$rest"
        }
    }
}
