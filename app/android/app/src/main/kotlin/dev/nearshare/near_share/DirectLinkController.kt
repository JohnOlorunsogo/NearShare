package dev.nearshare.near_share

import android.annotation.SuppressLint
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.net.wifi.p2p.WifiP2pManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address
import java.net.NetworkInterface

/**
 * Handles router-free direct links on Android:
 * - Tier 2: Wi-Fi Direct autonomous Group Owner (`WifiP2pManager.createGroup`)
 * - Tier 3: Ephemeral Local-Only Hotspot (`WifiManager.startLocalOnlyHotspot`)
 * - Client join: Programmatic WPA2/WPA3 join via `WifiNetworkSpecifier` (API 29+)
 */
class DirectLinkController(private val context: Context) : MethodChannel.MethodCallHandler {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var hotspotReservation: WifiManager.LocalOnlyHotspotReservation? = null
    private var p2pManager: WifiP2pManager? = null
    private var p2pChannel: WifiP2pManager.Channel? = null
    private var activeNetworkCallback: ConnectivityManager.NetworkCallback? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "capabilities" -> {
                result.success(
                    mapOf(
                        "canHostHotspot" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O),
                        "canHostWifiDirect" to true,
                        "canJoinHotspot" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q),
                        "supportsAwdl" to false,
                    ),
                )
            }

            "startLocalHotspot" -> startLocalHotspot(result)
            "stopLocalHotspot" -> {
                stopLocalHotspot()
                result.success(null)
            }

            "startWifiDirectGroup" -> startWifiDirectGroup(result)
            "stopWifiDirectGroup" -> {
                stopWifiDirectGroup()
                result.success(null)
            }

            "joinHotspot" -> {
                val ssid = call.argument<String>("ssid")
                val psk = call.argument<String>("psk")
                if (ssid.isNullOrEmpty() || psk.isNullOrEmpty()) {
                    result.error("BAD_ARGS", "Missing ssid or psk", null)
                } else {
                    joinHotspot(ssid, psk, result)
                }
            }

            "disconnectHotspot" -> {
                disconnectHotspot()
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    @SuppressLint("MissingPermission")
    private fun startLocalHotspot(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.error("UNSUPPORTED", "LocalOnlyHotspot requires Android 8.0+", null)
            return
        }
        stopLocalHotspot()
        val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        if (wifi == null) {
            result.error("NO_WIFI", "WifiManager unavailable", null)
            return
        }

        try {
            wifi.startLocalOnlyHotspot(
                object : WifiManager.LocalOnlyHotspotCallback() {
                    override fun onStarted(reservation: WifiManager.LocalOnlyHotspotReservation) {
                        hotspotReservation = reservation
                        val (ssid, psk) = extractCredentials(reservation)
                        val gateway = detectSoftApGatewayIp() ?: "192.168.43.1"
                        result.success(
                            mapOf(
                                "ssid" to ssid,
                                "psk" to psk,
                                "gateway" to gateway,
                            ),
                        )
                    }

                    override fun onFailed(reason: Int) {
                        result.error("HOTSPOT_FAILED", "LocalOnlyHotspot failed (code $reason)", null)
                    }

                    override fun onStopped() {
                        hotspotReservation = null
                    }
                },
                mainHandler,
            )
        } catch (e: SecurityException) {
            result.error("PERMISSION_DENIED", e.message, null)
        } catch (e: Exception) {
            result.error("HOTSPOT_ERROR", e.message, null)
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    @Suppress("DEPRECATION")
    private fun extractCredentials(
        reservation: WifiManager.LocalOnlyHotspotReservation,
    ): Pair<String, String> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val cfg = reservation.softApConfiguration
            val ssid = cfg.ssid ?: "NearShareHotspot"
            val psk = cfg.passphrase ?: ""
            return Pair(ssid, psk)
        }
        val cfg = reservation.wifiConfiguration
        val ssid = cfg?.SSID ?: "NearShareHotspot"
        val psk = cfg?.preSharedKey ?: ""
        return Pair(ssid, psk)
    }

    private fun stopLocalHotspot() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        try {
            hotspotReservation?.close()
        } catch (_: Exception) {
        }
        hotspotReservation = null
    }

    @SuppressLint("MissingPermission")
    private fun startWifiDirectGroup(result: MethodChannel.Result) {
        val manager =
            context.applicationContext.getSystemService(Context.WIFI_P2P_SERVICE) as? WifiP2pManager
        if (manager == null) {
            result.error("UNSUPPORTED", "WifiP2pManager unavailable", null)
            return
        }
        p2pManager = manager
        val channel = p2pChannel ?: manager.initialize(context.applicationContext, Looper.getMainLooper(), null)
        p2pChannel = channel

        try {
            manager.createGroup(
                channel,
                object : WifiP2pManager.ActionListener {
                    override fun onSuccess() {
                        manager.requestGroupInfo(channel) { group ->
                            if (group == null) {
                                result.error("P2P_ERROR", "Wi-Fi Direct group info unavailable", null)
                            } else {
                                result.success(
                                    mapOf(
                                        "ssid" to (group.networkName ?: ""),
                                        "psk" to (group.passphrase ?: ""),
                                        "gateway" to "192.168.49.1",
                                    ),
                                )
                            }
                        }
                    }

                    override fun onFailure(reason: Int) {
                        result.error("P2P_FAILED", "createGroup failed (code $reason)", null)
                    }
                },
            )
        } catch (e: SecurityException) {
            result.error("PERMISSION_DENIED", e.message, null)
        }
    }

    private fun stopWifiDirectGroup() {
        val manager = p2pManager ?: return
        val channel = p2pChannel ?: return
        try {
            manager.removeGroup(channel, null)
        } catch (_: Exception) {
        }
    }

    private fun joinHotspot(ssid: String, psk: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.error("UNSUPPORTED", "Programmatic Wi-Fi join requires Android 10+", null)
            return
        }
        disconnectHotspot()
        val cm = context.applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE)
            as? ConnectivityManager
        if (cm == null) {
            result.error("NO_CONNECTIVITY", "ConnectivityManager unavailable", null)
            return
        }

        val specifier = WifiNetworkSpecifier.Builder()
            .setSsid(ssid)
            .setWpa2Passphrase(psk)
            .build()
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .setNetworkSpecifier(specifier)
            .build()

        var replied = false
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                cm.bindProcessToNetwork(network)
                if (!replied) {
                    replied = true
                    mainHandler.post { result.success(true) }
                }
            }

            override fun onUnavailable() {
                if (!replied) {
                    replied = true
                    mainHandler.post {
                        result.error("JOIN_UNAVAILABLE", "Could not join hotspot '$ssid'", null)
                    }
                }
            }
        }
        activeNetworkCallback = callback
        cm.requestNetwork(request, callback, 20_000)
    }

    private fun disconnectHotspot() {
        val cm = context.applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE)
            as? ConnectivityManager ?: return
        activeNetworkCallback?.let { cb ->
            try {
                cm.bindProcessToNetwork(null)
                cm.unregisterNetworkCallback(cb)
            } catch (_: Exception) {
            }
        }
        activeNetworkCallback = null
    }

    private fun detectSoftApGatewayIp(): String? {
        return try {
            val ifaces = NetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
            for (iface in ifaces) {
                if (!iface.isUp || iface.isLoopback) continue
                val name = iface.name.lowercase()
                if (name.startsWith("ap") || name.startsWith("swlan") || name.startsWith("wlan")) {
                    for (addr in iface.inetAddresses.toList()) {
                        if (addr is Inet4Address && !addr.isLoopbackAddress) {
                            return addr.hostAddress
                        }
                    }
                }
            }
            null
        } catch (_: Exception) {
            null
        }
    }

    fun dispose() {
        stopLocalHotspot()
        stopWifiDirectGroup()
        disconnectHotspot()
    }
}
