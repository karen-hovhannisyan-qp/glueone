package com.gluone.sdk.android

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.os.Handler
import android.os.SystemClock
import com.gluone.sdk.vendor.yuwell.YuwellProtocol

/**
 * Short, filtered BLE scans. Used for pairing (find the BSN from the QR/NFC) and as the reconnect fallback when
 * the Bluetooth stack has forgotten the transmitter. A non-empty ScanFilter is required for results with the
 * screen off; Android also blocks more than 5 scan starts per 30 s, so starts are rate-limited here.
 */
@SuppressLint("MissingPermission")
class CgmScanner(
    private val adapterProvider: () -> BluetoothAdapter?,
    private val protocol: YuwellProtocol,
    private val handler: Handler,
    private val log: (String) -> Unit,
) {
    interface Listener {
        fun onFound(device: BluetoothDevice, advert: YuwellProtocol.Advert, rssi: Int)
        fun onFinished(found: Boolean, errorCode: Int?)
    }

    private var callback: ScanCallback? = null
    private var listener: Listener? = null
    private val starts = ArrayDeque<Long>()

    val isScanning: Boolean get() = callback != null

    private val timeout = Runnable { finish(found = false, error = null) }

    /**
     * @param match return true for the advertisement we want (e.g. name contains BSN and !isBound).
     */
    fun start(durationMs: Long, lowLatency: Boolean, match: (YuwellProtocol.Advert) -> Boolean, l: Listener) {
        handler.post { doStart(durationMs, lowLatency, match, l) }
    }

    fun stop() {
        handler.post { finish(found = false, error = null, notify = false) }
    }

    private fun doStart(durationMs: Long, lowLatency: Boolean, match: (YuwellProtocol.Advert) -> Boolean, l: Listener) {
        finish(found = false, error = null, notify = false)
        val scanner = adapterProvider()?.takeIf { it.isEnabled }?.bluetoothLeScanner
        if (scanner == null) {
            l.onFinished(false, ERROR_BLUETOOTH_OFF)
            return
        }
        val now = SystemClock.elapsedRealtime()
        while (starts.isNotEmpty() && now - starts.first() > 30_000L) starts.removeFirst()
        if (starts.size >= 4) {
            val wait = 30_000L - (now - starts.first()) + 100
            log("scan start throttled, retry in ${wait}ms")
            handler.postDelayed({ doStart(durationMs, lowLatency, match, l) }, wait)
            return
        }
        starts.addLast(now)

        val cb = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, result: ScanResult) {
                if (callback !== this) return
                val advert = protocol.verifyAdvert(result.scanRecord?.bytes) ?: return
                if (!match(advert)) return
                log("found ${advert.name} bound=${advert.isBound} rssi=${result.rssi}")
                val current = listener
                finish(found = true, error = null, notify = false)
                current?.onFound(result.device, advert, result.rssi)
                current?.onFinished(true, null)
            }

            override fun onBatchScanResults(results: MutableList<ScanResult>) {
                results.forEach { onScanResult(ScanSettings.CALLBACK_TYPE_ALL_MATCHES, it) }
            }

            override fun onScanFailed(errorCode: Int) {
                if (callback !== this) return
                log("scan failed $errorCode")
                finish(found = false, error = errorCode)
            }
        }
        val settings = ScanSettings.Builder()
            .setScanMode(if (lowLatency) ScanSettings.SCAN_MODE_LOW_LATENCY else ScanSettings.SCAN_MODE_BALANCED)
            .setCallbackType(ScanSettings.CALLBACK_TYPE_ALL_MATCHES)
            .setMatchMode(ScanSettings.MATCH_MODE_AGGRESSIVE)
            .setReportDelay(0)
            .build()
        // Same hardware filter as the Yuwell demo: manufacturer 0x4743, first byte 0x4D.
        val filters = listOf(
            ScanFilter.Builder().setManufacturerData(0x4743, byteArrayOf(0x4D), byteArrayOf(0xFF.toByte())).build(),
        )
        callback = cb
        listener = l
        try {
            scanner.startScan(filters, settings, cb)
            log("scan started (${durationMs}ms, lowLatency=$lowLatency)")
            handler.postDelayed(timeout, durationMs)
        } catch (t: Throwable) {
            log("startScan threw $t")
            finish(found = false, error = ERROR_START)
        }
    }

    private fun finish(found: Boolean, error: Int?, notify: Boolean = true) {
        handler.removeCallbacks(timeout)
        val cb = callback ?: return
        val l = listener
        callback = null
        listener = null
        try {
            adapterProvider()?.takeIf { it.isEnabled }?.bluetoothLeScanner?.stopScan(cb)
        } catch (t: Throwable) {
            log("stopScan threw $t")
        }
        if (notify) l?.onFinished(found, error)
    }

    companion object {
        const val ERROR_BLUETOOTH_OFF = 1001
        const val ERROR_START = 1002
    }
}
