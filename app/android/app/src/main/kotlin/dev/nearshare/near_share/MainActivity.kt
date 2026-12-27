package dev.nearshare.near_share

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.os.Parcelable
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.OpenableColumns
import android.provider.Settings
import android.window.OnBackInvokedDispatcher
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null
    private var shareChannel: MethodChannel? = null
    private var systemChannel: MethodChannel? = null
    private var pendingPairLink: String? = null
    private var pendingShare: List<Map<String, Any?>> = emptyList()
    private var directLinkController: DirectLinkController? = null
    private var proximityController: ProximityController? = null
    private var saveFolderController: SaveFolderController? = null
    private var pendingPermAction: ((Boolean) -> Unit)? = null

    companion object {
        private const val REQ_NEARBY_PERMS = 5218
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Before Flutter adds its own callback, which then goes first and
        // handles Back within the app.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(
                OnBackInvokedDispatcher.PRIORITY_DEFAULT,
            ) { moveTaskToBack(true) }
        }
        super.onCreate(savedInstanceState)
    }

    /**
     * Back on the first screen leaves the app like Home does. By default
     * Android closes an app that was opened from a link or a share, which would
     * end the engine and any transfer with it.
     */
    override fun popSystemNavigator(): Boolean = moveTaskToBack(true)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val directCtrl = DirectLinkController(applicationContext)
        directLinkController = directCtrl
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dev.nearshare.app/direct_link",
        ).setMethodCallHandler { call, result ->
            if (call.method == "startLocalHotspot" || call.method == "startWifiDirectGroup") {
                ensureRuntimePermissions(wifiDirectPermissions()) { granted ->
                    if (granted) {
                        directCtrl.onMethodCall(call, result)
                    } else {
                        result.error(
                            "PERMISSION_DENIED",
                            "Nearby Wi-Fi permission is required to host a direct link.",
                            null,
                        )
                    }
                }
            } else {
                directCtrl.onMethodCall(call, result)
            }
        }

        val saveCtrl = SaveFolderController(this) { onOutcome ->
            ensureRuntimePermissions(
                listOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                onOutcome,
            )
        }
        saveFolderController = saveCtrl
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dev.nearshare.app/save_folder",
        ).setMethodCallHandler(saveCtrl)

        val proximityChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dev.nearshare.app/proximity",
        )
        val proxCtrl = ProximityController(this, proximityChannel)
        proximityController = proxCtrl
        proximityChannel.setMethodCallHandler { call, result ->
            if (call.method == "startBleProximity") {
                ensureRuntimePermissions(blePermissions()) { granted ->
                    if (granted) {
                        proxCtrl.onMethodCall(call, result)
                    } else {
                        result.error(
                            "PERMISSION_DENIED",
                            "Bluetooth Nearby Devices permission is required for BLE discovery.",
                            null,
                        )
                    }
                }
            } else {
                proxCtrl.onMethodCall(call, result)
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dev.nearshare.app/network",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "acquireMulticastLock" -> {
                    val wifi =
                        applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                    if (multicastLock == null && wifi != null) {
                        multicastLock = wifi.createMulticastLock("near_share_mdns").apply {
                            setReferenceCounted(false)
                        }
                    }
                    if (multicastLock?.isHeld == false) {
                        multicastLock?.acquire()
                    }
                    result.success(null)
                }

                "releaseMulticastLock" -> {
                    if (multicastLock?.isHeld == true) {
                        multicastLock?.release()
                    }
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }

        shareChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dev.nearshare.app/share",
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeShared" -> {
                        val shared = pendingShare
                        pendingShare = emptyList()
                        result.success(shared)
                    }

                    "folderName" -> {
                        val tree = Uri.parse(call.argument<String>("location"))
                        result.success(runCatching { folderName(tree) }.getOrNull())
                    }

                    "openFiles" -> {
                        val locations = call.argument<List<String>>("locations").orEmpty()
                        // A cloud provider may download the file first, which
                        // must not freeze the screen.
                        thread {
                            val outcome = runCatching { openFiles(locations) }
                            runOnUiThread {
                                outcome.fold(result::success) {
                                    result.error("OPEN_FAILED", it.message, null)
                                }
                            }
                        }
                    }

                    "closeFds" -> {
                        call.argument<List<Int>>("fds")?.forEach { fd ->
                            try {
                                ParcelFileDescriptor.adoptFd(fd).close()
                            } catch (_: Exception) {
                            }
                        }
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }
        }

        systemChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dev.nearshare.app/system",
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "takePairLink" -> {
                        val link = pendingPairLink
                        pendingPairLink = null
                        result.success(link)
                    }

                    "deviceName" -> result.success(deviceName())

                    "openAppSettings" -> {
                        startActivity(
                            Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.fromParts("package", packageName, null),
                            ),
                        )
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }
        }
        intent?.let {
            capturePairLink(it)
            captureShare(it)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (capturePairLink(intent)) {
            systemChannel?.invokeMethod("onPairLink", null)
        }
        if (captureShare(intent)) {
            shareChannel?.invokeMethod("onShared", null)
        }
    }

    /** The name set in system settings, or else the maker and model. */
    private fun deviceName(): String {
        val chosen = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N_MR1) {
            Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)
        } else {
            null
        }
        if (!chosen.isNullOrBlank()) return chosen.trim()
        val maker = Build.MANUFACTURER.replaceFirstChar { it.uppercase() }
        return if (Build.MODEL.startsWith(maker, ignoreCase = true)) {
            Build.MODEL
        } else {
            "$maker ${Build.MODEL}"
        }
    }

    /** Keeps a `nearshare://pair` link until Dart asks for it. */
    private fun capturePairLink(intent: Intent): Boolean {
        if (intent.action != Intent.ACTION_VIEW || isReplayed(intent)) return false
        pendingPairLink = intent.dataString ?: return false
        return true
    }

    /**
     * Keeps the files of a share until Dart asks for them. They are opened when
     * they are sent, which can be slow for files that are in the cloud.
     */
    private fun captureShare(intent: Intent): Boolean {
        if (isReplayed(intent)) return false
        val uris = when (intent.action) {
            Intent.ACTION_SEND ->
                listOfNotNull(
                    getParcelableExtraCompat(intent, Intent.EXTRA_STREAM, Uri::class.java),
                )

            Intent.ACTION_SEND_MULTIPLE ->
                getParcelableArrayListExtraCompat(intent, Intent.EXTRA_STREAM, Uri::class.java)
                    .orEmpty()

            else -> emptyList()
        }
        // Another app must not be able to name this app's own files.
        val shared = uris.filter { it.scheme == "content" && it.authority?.startsWith(packageName) != true }
        if (shared.isEmpty()) return false
        pendingShare = shared.map {
            val (name, size) = queryDisplayNameAndSize(it)
            mapOf("location" to it.toString(), "name" to name, "size" to size)
        }
        return true
    }

    /** Reopening from Recents repeats the old intent, which is nothing new. */
    private fun isReplayed(intent: Intent): Boolean =
        intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0

    /** A file ready for the engine. [relPath] is set for files inside a folder. */
    private class OpenedFile(
        val pfd: ParcelFileDescriptor,
        val name: String,
        val relPath: String? = null,
    )

    /** Opens picked `content://` files and folders, and plain paths, for sending. */
    private fun openFiles(locations: List<String>): List<Map<String, Any?>> {
        val opened = mutableListOf<OpenedFile>()
        try {
            for (location in locations) {
                val uri = Uri.parse(location)
                if (uri.scheme != "content") {
                    val file = File(location)
                    val pfd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
                    opened.add(OpenedFile(pfd, file.name))
                } else if (DocumentsContract.isTreeUri(uri)) {
                    openFolder(uri, opened)
                } else {
                    opened.add(OpenedFile(openSeekable(uri), queryDisplayNameAndSize(uri).first))
                }
            }
        } catch (e: Exception) {
            opened.forEach { it.pfd.close() }
            throw e
        }
        return opened.map {
            val size = it.pfd.statSize
            mapOf(
                "fd" to it.pfd.detachFd(),
                "name" to it.name,
                "size" to size,
                "relPath" to it.relPath,
            )
        }
    }

    /** Opens every file below the picked folder [tree]. */
    private fun openFolder(tree: Uri, into: MutableList<OpenedFile>) {
        val columns = arrayOf(
            Document.COLUMN_DOCUMENT_ID,
            Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE,
            Document.COLUMN_FLAGS,
        )
        val folders = ArrayDeque(listOf(DocumentsContract.getTreeDocumentId(tree) to folderName(tree)))
        while (folders.isNotEmpty()) {
            val (folderId, folderPath) = folders.removeFirst()
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, folderId)
            val cursor = contentResolver.query(children, columns, null, null, null)
                ?: throw IOException("Cannot read $folderPath")
            val files = mutableListOf<Pair<String, String>>()
            val subfolders = mutableListOf<Pair<String, String>>()
            cursor.use {
                while (it.moveToNext()) {
                    val entry = it.getString(0) to (it.getString(1) ?: continue)
                    if (it.getString(2) == Document.MIME_TYPE_DIR) {
                        subfolders.add(entry)
                    } else if (it.getInt(3) and Document.FLAG_VIRTUAL_DOCUMENT == 0) {
                        files.add(entry)
                    }
                }
            }
            // Resuming needs the same order every time, which providers do not
            // promise.
            for ((id, name) in files.sortedWith(compareBy({ it.second }, { it.first }))) {
                val file = DocumentsContract.buildDocumentUriUsingTree(tree, id)
                into.add(OpenedFile(openSeekable(file), name, "$folderPath/$name"))
            }
            for ((id, name) in subfolders.sortedWith(compareBy({ it.second }, { it.first }))) {
                folders.add(id to "$folderPath/$name")
            }
        }
    }

    private fun folderName(tree: Uri): String {
        val id = DocumentsContract.getTreeDocumentId(tree)
        return queryDisplayNameAndSize(DocumentsContract.buildDocumentUriUsingTree(tree, id)).first
    }

    /**
     * Opens [uri] as a real file. Some cloud providers only offer a pipe, which
     * has no size and cannot resume, so that is saved to a temporary file.
     */
    private fun openSeekable(uri: Uri): ParcelFileDescriptor {
        val direct = contentResolver.openFileDescriptor(uri, "r")
            ?: throw IOException("Cannot open $uri")
        if (direct.statSize >= 0) return direct
        val copy = File.createTempFile("outgoing", null, cacheDir)
        try {
            ParcelFileDescriptor.AutoCloseInputStream(direct).use { input ->
                copy.outputStream().use { input.copyTo(it) }
            }
            return ParcelFileDescriptor.open(copy, ParcelFileDescriptor.MODE_READ_ONLY)
        } finally {
            // The open descriptor keeps the data until it is closed.
            copy.delete()
        }
    }

    private fun queryDisplayNameAndSize(uri: Uri): Pair<String, Long?> {
        var name = uri.lastPathSegment ?: "shared_file"
        var size: Long? = null
        try {
            contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (nameIdx >= 0) {
                        cursor.getString(nameIdx)?.let { name = it }
                    }
                    val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                        size = cursor.getLong(sizeIdx)
                    }
                }
            }
        } catch (_: Exception) {
        }
        return Pair(name, size)
    }

    @Suppress("DEPRECATION")
    private fun <T : Parcelable> getParcelableExtraCompat(
        intent: Intent,
        key: String,
        clazz: Class<T>,
    ): T? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(key, clazz)
        } else {
            intent.getParcelableExtra(key)
        }
    }

    @Suppress("DEPRECATION")
    private fun <T : Parcelable> getParcelableArrayListExtraCompat(
        intent: Intent,
        key: String,
        clazz: Class<T>,
    ): ArrayList<T>? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(key, clazz)
        } else {
            intent.getParcelableArrayListExtra(key)
        }
    }

    private fun wifiDirectPermissions(): List<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            listOf(Manifest.permission.NEARBY_WIFI_DEVICES)
        } else {
            listOf(Manifest.permission.ACCESS_FINE_LOCATION)
        }
    }

    private fun blePermissions(): List<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            listOf(
                Manifest.permission.BLUETOOTH_SCAN,
                Manifest.permission.BLUETOOTH_ADVERTISE,
                Manifest.permission.BLUETOOTH_CONNECT,
            )
        } else {
            listOf(Manifest.permission.ACCESS_FINE_LOCATION)
        }
    }

    private fun ensureRuntimePermissions(
        permissions: List<String>,
        onOutcome: (Boolean) -> Unit,
    ) {
        val missing = permissions.filter {
            ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isEmpty()) {
            onOutcome(true)
            return
        }
        pendingPermAction = onOutcome
        ActivityCompat.requestPermissions(this, missing.toTypedArray(), REQ_NEARBY_PERMS)
    }

    @Deprecated("Deprecated in Java")
    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (saveFolderController?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_NEARBY_PERMS) {
            val callback = pendingPermAction
            pendingPermAction = null
            val allGranted = grantResults.isNotEmpty() &&
                grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            callback?.invoke(allGranted)
        }
    }

    override fun onDestroy() {
        proximityController?.dispose()
        proximityController = null
        directLinkController?.dispose()
        directLinkController = null
        if (multicastLock?.isHeld == true) {
            multicastLock?.release()
        }
        multicastLock = null
        super.onDestroy()
    }
}
