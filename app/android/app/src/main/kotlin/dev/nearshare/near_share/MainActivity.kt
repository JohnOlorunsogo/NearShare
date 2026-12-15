package dev.nearshare.near_share

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Parcelable
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null
    private var shareChannel: MethodChannel? = null
    private var initialSharedFds: List<Map<String, Any>>? = null
    private var directLinkController: DirectLinkController? = null
    private var proximityController: ProximityController? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        directLinkController = DirectLinkController(applicationContext)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dev.nearshare.app/direct_link",
        ).setMethodCallHandler(directLinkController)

        val proximityChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dev.nearshare.app/proximity",
        )
        proximityController = ProximityController(this, proximityChannel)
        proximityChannel.setMethodCallHandler(proximityController)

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
                    "consumeInitialSharedFds" -> {
                        val pending = initialSharedFds
                        initialSharedFds = null
                        result.success(pending ?: emptyList<Map<String, Any>>())
                    }

                    else -> result.notImplemented()
                }
            }
        }

        // Capture any cold-launch ACTION_SEND / ACTION_SEND_MULTIPLE intent.
        intent?.let { incoming ->
            val fds = extractSharedFds(incoming)
            if (fds.isNotEmpty()) {
                initialSharedFds = fds
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val fds = extractSharedFds(intent)
        if (fds.isNotEmpty()) {
            shareChannel?.invokeMethod("onSharedFds", fds)
        }
    }

    private fun extractSharedFds(intent: Intent): List<Map<String, Any>> {
        val uris = mutableListOf<Uri>()
        when (intent.action) {
            Intent.ACTION_SEND -> {
                getParcelableExtraCompat(intent, Intent.EXTRA_STREAM, Uri::class.java)?.let {
                    uris.add(it)
                }
            }

            Intent.ACTION_SEND_MULTIPLE -> {
                getParcelableArrayListExtraCompat(intent, Intent.EXTRA_STREAM, Uri::class.java)
                    ?.let { uris.addAll(it) }
            }
        }

        val items = mutableListOf<Map<String, Any>>()
        for (uri in uris) {
            val (name, size) = queryDisplayNameAndSize(uri)
            val pfd = try {
                contentResolver.openFileDescriptor(uri, "r")
            } catch (_: Exception) {
                null
            } ?: continue
            val detachedFd = pfd.detachFd()
            items.add(
                mapOf(
                    "fd" to detachedFd,
                    "name" to name,
                    "size" to size,
                ),
            )
        }
        return items
    }

    private fun queryDisplayNameAndSize(uri: Uri): Pair<String, Long> {
        var name = uri.lastPathSegment ?: "shared_file"
        var size = 0L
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
