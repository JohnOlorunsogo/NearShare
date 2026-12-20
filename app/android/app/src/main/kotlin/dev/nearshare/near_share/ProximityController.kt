package dev.nearshare.near_share

import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.nfc.NfcAdapter
import android.nfc.Tag
import android.nfc.tech.IsoDep
import android.nfc.tech.Ndef
import android.os.BatteryManager
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/**
 * Android Phase 4 Proximity & Thermal Controller:
 * - BLE Advertiser + GATT Server + 30s-bounded Scanner using custom 128-bit UUIDs
 * - NFC Reader Mode (ISO-DEP HCE + passive NDEF `application/vnd.nearshare.pair`)
 * - Battery temperature monitor feeding Rust's 42°C thermal pacing guardrail
 */
class ProximityController(
    private val activity: Activity,
    private val channel: MethodChannel,
) : MethodChannel.MethodCallHandler {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val seenAddresses = HashSet<String>()
    private var gattServer: BluetoothGattServer? = null
    private var advertiseCallback: AdvertiseCallback? = null
    private var scanCallback: ScanCallback? = null
    private var scanStopRunnable: Runnable? = null
    private var batteryReceiver: BroadcastReceiver? = null

    private var serviceUuid: UUID = UUID.fromString("7e4f0001-8c2d-4a91-b3f0-9a1c5e2b7d01")
    private var charUuid: UUID = UUID.fromString("7e4f0002-8c2d-4a91-b3f0-9a1c5e2b7d01")
    private var nfcAidBytes: ByteArray = byteArrayOf(0xF0.toByte(), 0x4E, 0x53, 0x48, 0x41, 0x52, 0x45)
    private var rssiThresholdDbm: Int = -65
    @Volatile
    private var currentBootstrap: ByteArray = ByteArray(0)

    init {
        registerBatteryTempMonitor()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "capabilities" -> {
                val bt = (activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
                val nfc = NfcAdapter.getDefaultAdapter(activity)
                result.success(
                    mapOf(
                        "supportsBle" to (bt != null),
                        "supportsNfcRead" to (nfc != null && nfc.isEnabled),
                        "supportsNfcHce" to (nfc != null),
                    ),
                )
            }

            "updateBootstrapPayload" -> {
                val payload = call.argument<ByteArray>("cbor")
                if (payload == null) {
                    result.error("BAD_ARGS", "Missing cbor bytes", null)
                } else {
                    currentBootstrap = payload
                    NearShareHceService.bootstrapPayload = payload
                    result.success(null)
                }
            }

            "startBleProximity" -> {
                call.argument<String>("serviceUuid")?.let { serviceUuid = UUID.fromString(it) }
                call.argument<String>("charUuid")?.let { charUuid = UUID.fromString(it) }
                val rssiArg =
                    call.argument<Int>("rssiThreshold") ?: call.argument<Int>("rssiThresholdDbm")
                rssiArg?.let { rssiThresholdDbm = it }
                val timeoutSecs = call.argument<Int>("timeoutSecs") ?: 30
                call.argument<ByteArray>("cbor")?.let {
                    currentBootstrap = it
                    NearShareHceService.bootstrapPayload = it
                }
                startBle(timeoutSecs, result)
            }

            "stopBleProximity" -> {
                stopBle()
                result.success(null)
            }

            "startNfcRead" -> startNfcReader(result)
            "stopNfcRead" -> {
                stopNfcReader()
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    @SuppressLint("MissingPermission")
    private fun startBle(timeoutSecs: Int, result: MethodChannel.Result) {
        stopBle()
        val btManager = activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter: BluetoothAdapter? = btManager?.adapter
        if (btManager == null || adapter == null || !adapter.isEnabled) {
            result.error("BLE_UNAVAILABLE", "Bluetooth is disabled or unavailable", null)
            return
        }

        try {
            // 1. GATT server serving the Rust CBOR bootstrap payload on charUuid.
            val server = btManager.openGattServer(
                activity,
                object : BluetoothGattServerCallback() {
                    override fun onCharacteristicReadRequest(
                        device: BluetoothDevice,
                        requestId: Int,
                        offset: Int,
                        characteristic: BluetoothGattCharacteristic,
                    ) {
                        if (characteristic.uuid == charUuid) {
                            val data = currentBootstrap
                            val slice = if (offset < data.size) {
                                data.copyOfRange(offset, data.size)
                            } else {
                                ByteArray(0)
                            }
                            gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, slice)
                        } else {
                            gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_READ_NOT_PERMITTED, 0, null)
                        }
                    }
                },
            )
            val service = BluetoothGattService(serviceUuid, BluetoothGattService.SERVICE_TYPE_PRIMARY)
            val ch = BluetoothGattCharacteristic(
                charUuid,
                BluetoothGattCharacteristic.PROPERTY_READ,
                BluetoothGattCharacteristic.PERMISSION_READ,
            )
            service.addCharacteristic(ch)
            server?.addService(service)
            gattServer = server

            // 2. BLE advertiser broadcasting custom 128-bit serviceUuid.
            val advertiser = adapter.bluetoothLeAdvertiser
            if (advertiser != null) {
                val settings = AdvertiseSettings.Builder()
                    .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
                    .setConnectable(true)
                    .setTimeout(timeoutSecs * 1000)
                    .build()
                val data = AdvertiseData.Builder()
                    .addServiceUuid(ParcelUuid(serviceUuid))
                    .setIncludeDeviceName(false)
                    .build()
                val advCb = object : AdvertiseCallback() {}
                advertiseCallback = advCb
                advertiser.startAdvertising(settings, data, advCb)
            }

            // 3. BLE scanner filtered to serviceUuid + RSSI threshold, auto-stopped after timeoutSecs.
            val scanner = adapter.bluetoothLeScanner
            if (scanner != null) {
                seenAddresses.clear()
                val filter = ScanFilter.Builder()
                    .setServiceUuid(ParcelUuid(serviceUuid))
                    .build()
                val scanSettings = ScanSettings.Builder()
                    .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
                    .build()
                val cb = object : ScanCallback() {
                    override fun onScanResult(callbackType: Int, scanResult: ScanResult) {
                        if (scanResult.rssi < rssiThresholdDbm) return
                        val device = scanResult.device ?: return
                        if (!seenAddresses.add(device.address)) return
                        readBootstrapFromPeer(device)
                    }
                }
                scanCallback = cb
                scanner.startScan(listOf(filter), scanSettings, cb)
            }

            // Power guardrail: stop active BLE radio scan/advertise after timeoutSecs (default 30s).
            val stopTask = Runnable {
                stopBle()
                channel.invokeMethod("onBleScanStopped", null)
            }
            scanStopRunnable = stopTask
            mainHandler.postDelayed(stopTask, timeoutSecs * 1000L)

            result.success(true)
        } catch (e: SecurityException) {
            result.error("PERMISSION_DENIED", e.message, null)
        } catch (e: Exception) {
            result.error("BLE_ERROR", e.message, null)
        }
    }

    @SuppressLint("MissingPermission")
    private fun readBootstrapFromPeer(device: BluetoothDevice) {
        device.connectGatt(
            activity,
            false,
            object : BluetoothGattCallback() {
                override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) {
                    if (newState == BluetoothProfile.STATE_CONNECTED) {
                        gatt.requestMtu(512)
                    } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                        gatt.close()
                    }
                }

                override fun onMtuChanged(gatt: BluetoothGatt, mtu: Int, status: Int) {
                    gatt.discoverServices()
                }

                override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) {
                    val ch = gatt.getService(serviceUuid)?.getCharacteristic(charUuid)
                    if (ch != null) {
                        gatt.readCharacteristic(ch)
                    } else {
                        gatt.disconnect()
                    }
                }

                @Suppress("DEPRECATION")
                override fun onCharacteristicRead(
                    gatt: BluetoothGatt,
                    characteristic: BluetoothGattCharacteristic,
                    status: Int,
                ) {
                    if (status == BluetoothGatt.GATT_SUCCESS && characteristic.uuid == charUuid) {
                        val bytes = characteristic.value
                        if (bytes != null && bytes.isNotEmpty()) {
                            mainHandler.post {
                                channel.invokeMethod(
                                    "onBootstrapReceived",
                                    mapOf("cbor" to bytes, "source" to "ble"),
                                )
                            }
                        }
                    }
                    // Immediately tear down BLE link to release radio hardware.
                    gatt.disconnect()
                }
            },
        )
    }

    @SuppressLint("MissingPermission")
    private fun stopBle() {
        scanStopRunnable?.let { mainHandler.removeCallbacks(it) }
        scanStopRunnable = null
        val adapter = (activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
        scanCallback?.let {
            try {
                adapter?.bluetoothLeScanner?.stopScan(it)
            } catch (_: Exception) {
            }
        }
        scanCallback = null
        advertiseCallback?.let {
            try {
                adapter?.bluetoothLeAdvertiser?.stopAdvertising(it)
            } catch (_: Exception) {
            }
        }
        advertiseCallback = null
        try {
            gattServer?.close()
        } catch (_: Exception) {
        }
        gattServer = null
    }

    private fun startNfcReader(result: MethodChannel.Result) {
        val adapter = NfcAdapter.getDefaultAdapter(activity)
        if (adapter == null || !adapter.isEnabled) {
            result.error("NFC_UNAVAILABLE", "NFC is disabled or unavailable", null)
            return
        }
        adapter.enableReaderMode(
            activity,
            { tag: Tag -> handleNfcTag(tag) },
            NfcAdapter.FLAG_READER_NFC_A or NfcAdapter.FLAG_READER_NFC_B or NfcAdapter.FLAG_READER_SKIP_NDEF_CHECK,
            null,
        )
        result.success(true)
    }

    private fun stopNfcReader() {
        try {
            NfcAdapter.getDefaultAdapter(activity)?.disableReaderMode(activity)
        } catch (_: Exception) {
        }
    }

    private fun handleNfcTag(tag: Tag) {
        // 1. Try ISO-DEP SELECT AID against an Android HCE peer.
        val isoDep = IsoDep.get(tag)
        if (isoDep != null) {
            try {
                isoDep.connect()
                val cmd = byteArrayOf(
                    0x00,
                    0xA4.toByte(),
                    0x04,
                    0x00,
                    nfcAidBytes.size.toByte(),
                ) + nfcAidBytes
                val resp = isoDep.transceive(cmd)
                if (resp.size >= 2 &&
                    resp[resp.size - 2] == 0x90.toByte() &&
                    resp[resp.size - 1] == 0x00.toByte()
                ) {
                    val payload = resp.copyOfRange(0, resp.size - 2)
                    mainHandler.post {
                        channel.invokeMethod(
                            "onBootstrapReceived",
                            mapOf("cbor" to payload, "source" to "nfc"),
                        )
                    }
                    stopNfcReader()
                    return
                }
            } catch (_: Exception) {
            } finally {
                try {
                    isoDep.close()
                } catch (_: Exception) {
                }
            }
        }

        // 2. Fallback: passive NDEF tag with `application/vnd.nearshare.pair` MIME record.
        val ndef = Ndef.get(tag) ?: return
        try {
            ndef.connect()
            val msg = ndef.ndefMessage ?: return
            for (rec in msg.records) {
                val mime = rec.toMimeType()
                if (mime == "application/vnd.nearshare.pair" && rec.payload.isNotEmpty()) {
                    mainHandler.post {
                        channel.invokeMethod(
                            "onBootstrapReceived",
                            mapOf("cbor" to rec.payload, "source" to "nfc"),
                        )
                    }
                    stopNfcReader()
                    return
                }
            }
        } catch (_: Exception) {
        } finally {
            try {
                ndef.close()
            } catch (_: Exception) {
            }
        }
    }

    private fun registerBatteryTempMonitor() {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(ctx: Context?, intent: Intent?) {
                val tenthsC = intent?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, -1) ?: -1
                if (tenthsC > 0) {
                    val tempC = tenthsC / 10.0
                    channel.invokeMethod("onBatteryTempChanged", mapOf("tempC" to tempC))
                }
            }
        }
        batteryReceiver = receiver
        activity.registerReceiver(receiver, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
    }

    fun dispose() {
        stopBle()
        stopNfcReader()
        batteryReceiver?.let {
            try {
                activity.unregisterReceiver(it)
            } catch (_: Exception) {
            }
        }
        batteryReceiver = null
    }
}
