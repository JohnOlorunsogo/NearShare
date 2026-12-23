package dev.nearshare.near_share

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.util.Log
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Where received files go: the phone's Downloads folder, or one the user picks.
 *
 * The engine writes plain files, which Android only allows in some folders.
 * For any other, files are received into a private [staging] folder and moved
 * through the document provider once they are complete.
 */
class SaveFolderController(
    private val activity: Activity,
    private val requestStorage: ((Boolean) -> Unit) -> Unit,
) : MethodChannel.MethodCallHandler {
    private val context = activity.applicationContext
    private val resolver = context.contentResolver
    private val main = Handler(Looper.getMainLooper())

    /** One thread, so that no two moves work on the same file. */
    private val worker = Executors.newSingleThreadExecutor()
    private var pendingPick: MethodChannel.Result? = null

    private val startedAt = System.currentTimeMillis()
    private val announced = HashSet<String>()

    private val staging = File(context.filesDir, "received")

    /** Where earlier versions saved files. Other apps cannot see it. */
    private val appFolder =
        File(context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: context.filesDir, "NearShare")

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "standard" -> {
                // From Android 11 on, apps may add files to Downloads freely.
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    reply(result) { standard() }
                } else {
                    requestStorage { reply(result) { standard() } }
                }
            }

            "choose" -> choose(result)

            "open" -> {
                val tree = Uri.parse(call.argument<String>("token"))
                reply(result) { if (isAvailable(tree)) describe(tree) else null }
            }

            "release" -> {
                val tree = Uri.parse(call.argument<String>("token"))
                reply(result) {
                    runCatching { resolver.releasePersistableUriPermission(tree, READ_WRITE) }
                    null
                }
            }

            "export" -> {
                val tree = call.argument<String>("token")?.let(Uri::parse)
                val folder = File(call.argument<String>("path")!!)
                reply(result) { export(tree, folder) }
            }

            else -> result.notImplemented()
        }
    }

    private fun reply(result: MethodChannel.Result, work: () -> Any?) {
        worker.execute {
            val outcome = runCatching(work)
            main.post {
                outcome.fold(result::success) {
                    result.error("SAVE_FOLDER", it.message, null)
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun standard(): Map<String, Any?> {
        val downloads =
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        return if (isWritable(downloads)) {
            mapOf("label" to "Downloads", "path" to downloads.path)
        } else {
            mapOf("label" to appFolder.path, "path" to appFolder.path)
        }
    }

    private fun choose(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("BUSY", "A folder is already being chosen", null)
            return
        }
        pendingPick = result
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(
                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                    .addFlags(READ_WRITE or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION),
                REQ_FOLDER,
            )
        } catch (_: ActivityNotFoundException) {
            pendingPick = null
            result.error("NO_PICKER", "This device has no folder picker", null)
        }
    }

    /** Returns whether the result was for this class. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQ_FOLDER) return false
        val result = pendingPick ?: return true
        pendingPick = null
        val tree = data?.data
        if (resultCode != Activity.RESULT_OK || tree == null) {
            result.success(null)
        } else {
            reply(result) {
                resolver.takePersistableUriPermission(tree, READ_WRITE)
                describe(tree)
            }
        }
        return true
    }

    /** Without a "path", files have to go through [staging]. */
    private fun describe(tree: Uri): Map<String, Any?> {
        val (label, folder) = locate(tree)
        val direct = folder?.takeIf(::isWritable)
        if (direct == null) staging.mkdirs()
        return mapOf(
            "token" to tree.toString(),
            "label" to label,
            "path" to (direct ?: staging).path,
            "staged" to (direct == null),
        )
    }

    /** What to call the folder, and its plain path if it is on this device. */
    @Suppress("DEPRECATION")
    private fun locate(tree: Uri): Pair<String, File?> {
        val id = DocumentsContract.getTreeDocumentId(tree)
        if (tree.authority == "com.android.externalstorage.documents" && ':' in id) {
            val (volume, path) = id.split(':', limit = 2)
            val steps = path.split('/').filter { it.isNotEmpty() }
            val (name, root) = when (volume) {
                "primary" -> null to Environment.getExternalStorageDirectory()
                "home" -> "Documents" to
                    Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS)
                else -> "SD card" to File("/storage/$volume")
            }
            val label = (listOfNotNull(name) + steps).joinToString(" › ")
            return label.ifEmpty { "Internal storage" } to File(root, path)
        }
        val folder = DocumentsContract.buildDocumentUriUsingTree(tree, id)
        return (query(folder).firstOrNull()?.name ?: "Chosen folder") to null
    }

    /** Tries it, since the rules differ by folder, file type and version. */
    private fun isWritable(folder: File): Boolean {
        val part = File(folder, ".${UUID.randomUUID()}.nspart")
        val photo = File(folder, "${part.name}.jpg")
        return try {
            (folder.isDirectory || folder.mkdirs()) && part.createNewFile() && part.renameTo(photo)
        } catch (_: IOException) {
            false
        } finally {
            part.delete()
            photo.delete()
        }
    }

    private fun isAvailable(tree: Uri): Boolean {
        val granted = resolver.persistedUriPermissions.any { it.uri == tree && it.isWritePermission }
        val id = DocumentsContract.getTreeDocumentId(tree)
        return granted &&
            query(DocumentsContract.buildDocumentUriUsingTree(tree, id)).isNotEmpty()
    }

    private class Doc(val id: String, val name: String, val isFolder: Boolean)

    private fun query(uri: Uri): List<Doc> {
        val columns = arrayOf(
            Document.COLUMN_DOCUMENT_ID,
            Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE,
        )
        val found = mutableListOf<Doc>()
        try {
            resolver.query(uri, columns, null, null, null)?.use {
                while (it.moveToNext()) {
                    val isFolder = it.getString(2) == Document.MIME_TYPE_DIR
                    found.add(Doc(it.getString(0), it.getString(1).orEmpty(), isFolder))
                }
            }
        } catch (e: Exception) {
            // Providers throw all kinds of things once a folder is gone.
            Log.i(TAG, "Cannot read folder: ${e.message}")
        }
        return found
    }

    /**
     * Moves complete files out of the app's own folders, into [tree] if there
     * is one, or else into [folder]. Returns false if some could not go to
     * [tree] and went to [folder] instead.
     */
    private fun export(tree: Uri?, folder: File): Boolean {
        var allInTree = true
        val moved = mutableListOf<File>()
        val folderIds = HashMap<String, String>()
        for (source in listOf(staging, appFolder)) {
            if (source == folder) continue
            val files = source.walkTopDown()
                .filter { it.isFile && !it.name.endsWith(".nspart") }
                .toList()
            for (file in files) {
                val path = file.relativeTo(source)
                if (tree != null) {
                    try {
                        copyToTree(file, path, tree, folderIds)
                        file.delete()
                        continue
                    } catch (e: Exception) {
                        Log.w(TAG, "Cannot save to the chosen folder: ${e.message}")
                        allInTree = false
                    }
                }
                moved.add(moveToFolder(file, File(folder, path.path)))
            }
        }
        announceNewFiles(folder, moved)
        return allInTree
    }

    /** Makes [moved] files and those the engine saved in [folder] show up in gallery apps. */
    private fun announceNewFiles(folder: File, moved: List<File>) {
        val saved = folder.walkTopDown()
            .filter { it.isFile && it.lastModified() >= startedAt && !it.name.endsWith(".nspart") }
        val new = (saved + moved)
            .map { it.path }
            .filter(announced::add)
            .toList()
        if (new.isNotEmpty()) MediaScannerConnection.scanFile(context, new.toTypedArray(), null, null)
    }

    private fun copyToTree(file: File, path: File, tree: Uri, folderIds: HashMap<String, String>) {
        var parent = DocumentsContract.getTreeDocumentId(tree)
        var soFar = ""
        for (name in path.parent?.split(File.separatorChar).orEmpty()) {
            soFar += "/$name"
            val within = parent
            parent = folderIds.getOrPut(soFar) {
                val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, within)
                query(children).firstOrNull { it.isFolder && it.name == name }?.id
                    ?: DocumentsContract.getDocumentId(
                        create(tree, within, Document.MIME_TYPE_DIR, name),
                    )
            }
        }
        val type = MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(path.extension.lowercase())
            ?: "application/octet-stream"
        val target = create(tree, parent, type, path.name)
        try {
            val output = resolver.openFileDescriptor(target, "w")
                ?: throw IOException("Cannot open the new file")
            ParcelFileDescriptor.AutoCloseOutputStream(output).use { out ->
                file.inputStream().use { it.copyTo(out, COPY_BUFFER) }
            }
        } catch (e: Exception) {
            runCatching { DocumentsContract.deleteDocument(resolver, target) }
            throw e
        }
    }

    private fun create(tree: Uri, parent: String, type: String, name: String): Uri =
        DocumentsContract.createDocument(
            resolver,
            DocumentsContract.buildDocumentUriUsingTree(tree, parent),
            type,
            name,
        ) ?: throw IOException("Cannot create $name")

    private fun moveToFolder(file: File, wanted: File): File {
        wanted.parentFile?.mkdirs()
        var target = wanted
        var n = 1
        while (target.exists()) {
            val extension = if (wanted.extension.isEmpty()) "" else ".${wanted.extension}"
            target = File(wanted.parentFile, "${wanted.nameWithoutExtension} (${n++})$extension")
        }
        if (file.renameTo(target)) return target
        try {
            file.copyTo(target, bufferSize = COPY_BUFFER)
        } catch (e: IOException) {
            target.delete()
            throw e
        }
        file.delete()
        return target
    }

    private companion object {
        const val TAG = "SaveFolder"
        const val REQ_FOLDER = 5219
        const val COPY_BUFFER = 1 shl 20
        const val READ_WRITE =
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
    }
}
