package com.gluone.sdk.android

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothStatusCodes
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.PowerManager
import com.gluone.sdk.core.GattOpQueue
import com.gluone.sdk.core.GattOpQueue.GattOp
import com.gluone.sdk.core.GattOpQueue.Issue
import com.gluone.sdk.core.Op
import java.util.UUID

/**
 * One BLE link to the transmitter.
 *
 * - All GATT calls and callbacks run on one HandlerThread (connectGatt(..., handler), API 26+) → no races (A8/A9).
 * - Serial [GattOpQueue]: one operation in flight, return codes checked, busy retried (A4).
 * - 0x35 ACK is queued as *urgent* inside the notification callback, before anything else happens (A1).
 * - Only CCCD 0x2902 is written, once, and its status is checked (A5).
 * - Callbacks from any BluetoothGatt other than the current one are ignored and that object is closed (A9).
 * - No connection-priority requests (A4). No silent close(): every teardown reports [Listener.onLinkDown].
 */
@SuppressLint("MissingPermission")
class GattLink(
    private val context: Context,
    private val serviceUuid: UUID,
    private val writeUuid: UUID,
    private val readUuid: UUID,
    private val ackBytes: ByteArray,
    private val listener: Listener,
    private val log: (String) -> Unit,
) {
    interface Listener {
        fun onLinkUp(mtu: Int, name: String, address: String)
        fun onNotification(value: ByteArray)
        fun onLinkDown(status: Int, wasUp: Boolean, wasAutoConnect: Boolean)
    }

    enum class State { IDLE, CONNECTING, SETUP, READY, DISCONNECTING }

    private val thread = HandlerThread("cgm-gatt").apply { start() }
    val handler = Handler(thread.looper)

    private var gatt: BluetoothGatt? = null
    private var deviceName = ""
    private var writeChar: BluetoothGattCharacteristic? = null
    private var readChar: BluetoothGattCharacteristic? = null
    private var autoConnect = false
    private var wasReadyBeforeDisconnect = false
    private var refreshOnNextConnect = false
    private var mtu = 23

    @Volatile
    var state: State = State.IDLE
        private set

    val isUp: Boolean get() = state == State.READY
    val isConnecting: Boolean get() = state == State.CONNECTING || state == State.SETUP

    private val wakeLock: PowerManager.WakeLock =
        (context.getSystemService(Context.POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "gluone:cgm-link")
            .apply { setReferenceCounted(false) }

    private val queue: GattOpQueue = GattOpQueue(object : GattOpQueue.Driver {
        override fun issue(op: GattOp): Issue = issueOp(op)
        override fun scheduleTimeout(delayMs: Long, token: Int) {
            handler.postDelayed({ queue.onTimeout(token) }, delayMs)
        }
        override fun scheduleRetry(delayMs: Long) {
            handler.postDelayed({ queue.onRetry() }, delayMs)
        }
        override fun onOpFinished(op: GattOp, success: Boolean) = opFinished(op, success)
        override fun onWedged() = disconnectInternal("GATT operations timing out")
    })

    private val directTimeout = Runnable {
        if (state == State.CONNECTING) {
            log("direct connect timed out")
            teardown()
            listener.onLinkDown(STATUS_CONNECT_TIMEOUT, wasUp = false, wasAutoConnect = false)
        }
    }

    private val disconnectGuard = Runnable {
        if (state == State.DISCONNECTING) {
            log("no disconnect callback, closing")
            val wasUp = wasReadyBeforeDisconnect
            val wasAuto = autoConnect
            teardown()
            listener.onLinkDown(STATUS_LOCAL_DISCONNECT, wasUp, wasAuto)
        }
    }

    // ------------------------------------------------------------------ public API (thread-safe)

    fun connect(device: BluetoothDevice, expectedName: String, autoConnect: Boolean, refreshCache: Boolean = false) {
        handler.post { doConnect(device, expectedName, autoConnect, refreshCache) }
    }

    fun disconnect(reason: String) {
        handler.post { disconnectInternal(reason) }
    }

    /** Queue a protocol command (normal priority). Ignored unless the link is READY. */
    fun write(value: ByteArray) {
        val copy = value.copyOf()
        handler.post {
            if (state == State.READY) queue.enqueue(GattOp.Write(copy)) else log("drop write ${Op.name(copy[0])}: link $state")
        }
    }

    /** Close everything without reporting (used when the sensor ended or the engine shuts down). */
    fun closeQuietly() {
        handler.post { teardown() }
    }

    // ------------------------------------------------------------------ connection

    private fun doConnect(device: BluetoothDevice, expectedName: String, auto: Boolean, refresh: Boolean) {
        if (gatt != null) teardown()
        deviceName = expectedName
        autoConnect = auto
        refreshOnNextConnect = refreshOnNextConnect || refresh
        state = State.CONNECTING
        log("connect ${device.address} autoConnect=$auto")
        val g = try {
            device.connectGatt(context, auto, callback, BluetoothDevice.TRANSPORT_LE, BluetoothDevice.PHY_LE_1M_MASK, handler)
        } catch (t: Throwable) {
            log("connectGatt threw $t")
            null
        }
        if (g == null) {
            state = State.IDLE
            listener.onLinkDown(STATUS_CONNECT_FAILED, wasUp = false, wasAutoConnect = auto)
            return
        }
        gatt = g
        if (!auto) handler.postDelayed(directTimeout, DIRECT_CONNECT_TIMEOUT_MS)
    }

    private fun disconnectInternal(reason: String) {
        val g = gatt ?: return
        if (state == State.DISCONNECTING) return
        log("disconnect: $reason")
        if (state == State.CONNECTING) {
            // Not connected yet: disconnect() often produces no callback here (demo bug A11). Close directly.
            val wasAuto = autoConnect
            teardown()
            listener.onLinkDown(STATUS_LOCAL_DISCONNECT, wasUp = false, wasAutoConnect = wasAuto)
            return
        }
        wasReadyBeforeDisconnect = state == State.READY
        queue.close()
        state = State.DISCONNECTING
        try {
            g.disconnect()
        } catch (t: Throwable) {
            log("disconnect threw $t")
        }
        handler.postDelayed(disconnectGuard, 3_000)
    }

    private fun teardown() {
        handler.removeCallbacks(directTimeout)
        handler.removeCallbacks(disconnectGuard)
        queue.close()
        gatt?.let {
            try {
                it.close()
            } catch (t: Throwable) {
                log("close threw $t")
            }
        }
        gatt = null
        writeChar = null
        readChar = null
        state = State.IDLE
    }

    private val callback = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
            if (g !== gatt) {
                log("ignoring stale connection callback (status=$status)")
                try {
                    g.close()
                } catch (_: Throwable) {
                }
                return
            }
            if (status == BluetoothGatt.GATT_SUCCESS && newState == BluetoothProfile.STATE_CONNECTED) {
                handler.removeCallbacks(directTimeout)
                log("connected, setting up")
                state = State.SETUP
                mtu = 23
                if (refreshOnNextConnect) {
                    refreshOnNextConnect = false
                    refreshCache(g)
                }
                queue.open()
                queue.enqueue(GattOp.RequestMtu(REQUESTED_MTU))
                queue.enqueue(GattOp.DiscoverServices)
                queue.enqueue(GattOp.EnableNotifications)
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED || status != BluetoothGatt.GATT_SUCCESS) {
                val wasUp = state == State.READY || (state == State.DISCONNECTING && wasReadyBeforeDisconnect)
                val wasAuto = autoConnect
                log("disconnected status=$status")
                if (status == 129 || status == 257) refreshOnNextConnect = true
                teardown()
                listener.onLinkDown(status, wasUp, wasAuto)
            }
        }

        override fun onMtuChanged(g: BluetoothGatt, mtu: Int, status: Int) {
            if (g !== gatt) return
            if (status == BluetoothGatt.GATT_SUCCESS) this@GattLink.mtu = mtu
            log("mtu=$mtu status=$status")
            queue.complete(true) // a refused MTU is not fatal; batch size adapts to 23
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            if (g !== gatt) return
            val svc = if (status == BluetoothGatt.GATT_SUCCESS) g.getService(serviceUuid) else null
            writeChar = svc?.getCharacteristic(writeUuid)
            readChar = svc?.getCharacteristic(readUuid)
            val ok = writeChar != null && readChar != null
            if (!ok) {
                log("CGM service/characteristics not found (status=$status) → will refresh GATT cache")
                refreshOnNextConnect = true
            }
            queue.complete(ok)
        }

        override fun onDescriptorWrite(g: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) {
            if (g !== gatt) return
            queue.complete(status == BluetoothGatt.GATT_SUCCESS)
        }

        override fun onCharacteristicWrite(g: BluetoothGatt, characteristic: BluetoothGattCharacteristic, status: Int) {
            if (g !== gatt) return
            queue.complete(status == BluetoothGatt.GATT_SUCCESS)
        }

        /** API 33+. Does not call super, so the deprecated variant below is not invoked twice. */
        override fun onCharacteristicChanged(g: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray) {
            onNotify(g, characteristic, value)
        }

        @Deprecated("API < 33")
        override fun onCharacteristicChanged(g: BluetoothGatt, characteristic: BluetoothGattCharacteristic) {
            if (Build.VERSION.SDK_INT >= 33) return
            @Suppress("DEPRECATION")
            val value = characteristic.value ?: return
            onNotify(g, characteristic, value.copyOf())
        }
    }

    private fun onNotify(g: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray) {
        if (g !== gatt || value.isEmpty() || characteristic.uuid != readUuid) return
        if (value[0] == Op.PUSH && state == State.READY) {
            // The transmitter disconnects if this ACK doesn't come. Send it first, unconditionally.
            queue.enqueue(GattOp.Write(ackBytes, urgent = true))
        }
        try {
            wakeLock.acquire(15_000L) // keep the CPU up while the worker processes this packet
        } catch (_: Throwable) {
        }
        listener.onNotification(value)
    }

    // ------------------------------------------------------------------ GATT operations

    private fun issueOp(op: GattOp): Issue {
        val g = gatt ?: return Issue.FAILED
        return try {
            when (op) {
                is GattOp.RequestMtu -> if (g.requestMtu(op.mtu)) Issue.STARTED else Issue.FAILED
                is GattOp.DiscoverServices -> if (g.discoverServices()) Issue.STARTED else Issue.FAILED
                is GattOp.EnableNotifications -> enableNotifications(g)
                is GattOp.Write -> writeValue(g, op.value)
            }
        } catch (t: Throwable) {
            log("GATT op $op threw $t")
            Issue.FAILED
        }
    }

    private fun opFinished(op: GattOp, success: Boolean) {
        when (op) {
            is GattOp.RequestMtu -> Unit
            is GattOp.DiscoverServices -> if (!success) disconnectInternal("service discovery failed")
            is GattOp.EnableNotifications ->
                if (success) {
                    state = State.READY
                    log("link ready (mtu=$mtu)")
                    val address = gatt?.device?.address ?: ""
                    listener.onLinkUp(mtu, deviceName, address)
                } else {
                    disconnectInternal("enabling notifications failed")
                }
            is GattOp.Write -> if (!success) log("write ${Op.name(op.value[0])} failed")
        }
    }

    private fun enableNotifications(g: BluetoothGatt): Issue {
        val ch = readChar ?: return Issue.FAILED
        if (!g.setCharacteristicNotification(ch, true)) return Issue.FAILED
        val cccd = ch.getDescriptor(CCCD_UUID) ?: return Issue.FAILED
        val value = if (ch.properties and BluetoothGattCharacteristic.PROPERTY_NOTIFY != 0) {
            BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
        } else {
            BluetoothGattDescriptor.ENABLE_INDICATION_VALUE
        }
        if (Build.VERSION.SDK_INT >= 33) return mapStatus(g.writeDescriptor(cccd, value))
        @Suppress("DEPRECATION")
        cccd.setValue(value)
        @Suppress("DEPRECATION")
        return if (g.writeDescriptor(cccd)) Issue.STARTED else Issue.BUSY
    }

    private fun writeValue(g: BluetoothGatt, value: ByteArray): Issue {
        val ch = writeChar ?: return Issue.FAILED
        val type = if (ch.properties and BluetoothGattCharacteristic.PROPERTY_WRITE != 0) {
            BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
        } else {
            BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
        }
        if (Build.VERSION.SDK_INT >= 33) return mapStatus(g.writeCharacteristic(ch, value, type))
        ch.writeType = type
        @Suppress("DEPRECATION")
        ch.setValue(value)
        @Suppress("DEPRECATION")
        return if (g.writeCharacteristic(ch)) Issue.STARTED else Issue.BUSY
    }

    private fun mapStatus(rc: Int): Issue = when (rc) {
        BluetoothStatusCodes.SUCCESS -> Issue.STARTED
        BluetoothStatusCodes.ERROR_GATT_WRITE_REQUEST_BUSY -> Issue.BUSY
        else -> Issue.FAILED
    }

    /** Hidden API, used by most BLE libraries; the SDK guide's "status 257 → clear Bluetooth cache". */
    private fun refreshCache(g: BluetoothGatt) {
        try {
            val ok = g.javaClass.getMethod("refresh").invoke(g)
            log("GATT cache refresh: $ok")
        } catch (t: Throwable) {
            log("GATT cache refresh unavailable: $t")
        }
    }

    companion object {
        val CCCD_UUID: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
        const val REQUESTED_MTU = 480 // SDK guide §3.3.3
        const val DIRECT_CONNECT_TIMEOUT_MS = 35_000L
        const val STATUS_CONNECT_TIMEOUT = 147
        const val STATUS_CONNECT_FAILED = -1
        const val STATUS_LOCAL_DISCONNECT = -2
    }
}
