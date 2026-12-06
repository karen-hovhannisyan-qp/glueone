package com.gluone.sdk.core

/**
 * Serial GATT operation queue (fixes demo bug A4).
 *
 * Android's BluetoothGatt allows exactly one outstanding operation; issuing a second one returns false/busy and
 * the operation is silently lost. This queue guarantees:
 *  - one operation in flight, the next one starts only after the previous callback (or its timeout);
 *  - urgent operations (0x35 ACK) go to the front of the queue;
 *  - "busy" results are retried a few times after a short pause instead of being dropped;
 *  - two consecutive timeouts mean the stack is wedged → [Driver.onWedged] (the link disconnects gracefully).
 *
 * Pure Kotlin. All methods must be called on the link's thread (a HandlerThread on Android).
 */
class GattOpQueue(private val driver: Driver) {

    sealed class GattOp(val timeoutMs: Long) {
        class Write(val value: ByteArray, val urgent: Boolean = false) : GattOp(5_000) {
            override fun toString() = "Write(${Op.name(value.firstOrNull() ?: 0)}${if (urgent) ", urgent" else ""})"
        }
        class RequestMtu(val mtu: Int) : GattOp(5_000) { override fun toString() = "RequestMtu($mtu)" }
        object DiscoverServices : GattOp(15_000) { override fun toString() = "DiscoverServices" }
        object EnableNotifications : GattOp(5_000) { override fun toString() = "EnableNotifications" }
    }

    enum class Issue { STARTED, BUSY, FAILED }

    interface Driver {
        /** Start the GATT call. Must not block. */
        fun issue(op: GattOp): Issue
        fun scheduleTimeout(delayMs: Long, token: Int)
        fun scheduleRetry(delayMs: Long)
        fun onOpFinished(op: GattOp, success: Boolean)
        fun onWedged()
    }

    private val queue = ArrayDeque<GattOp>()
    private var inFlight: GattOp? = null
    private var token = 0
    private var busyRetries = 0
    private var consecutiveTimeouts = 0
    private var open = false

    val pending: Int get() = queue.size + if (inFlight != null) 1 else 0
    val current: GattOp? get() = inFlight

    /** Called when the link is connected; operations can now be issued. */
    fun open() {
        open = true
        consecutiveTimeouts = 0
        pump()
    }

    fun enqueue(op: GattOp) {
        if (op is GattOp.Write && op.urgent) queue.addFirst(op) else queue.addLast(op)
        pump()
    }

    /** The GATT callback for the in-flight operation arrived. */
    fun complete(success: Boolean) {
        val op = inFlight ?: return
        inFlight = null
        token++
        busyRetries = 0
        consecutiveTimeouts = 0
        driver.onOpFinished(op, success)
        pump()
    }

    fun onTimeout(forToken: Int) {
        if (forToken != token) return // stale timer
        val op = inFlight ?: return
        inFlight = null
        token++
        consecutiveTimeouts++
        driver.onOpFinished(op, false)
        if (consecutiveTimeouts >= 2) {
            driver.onWedged()
            return
        }
        pump()
    }

    fun onRetry() = pump()

    /** Link went down: drop everything. */
    fun close() {
        open = false
        queue.clear()
        inFlight = null
        token++
        busyRetries = 0
    }

    private fun pump() {
        if (!open || inFlight != null) return
        val op = queue.removeFirstOrNull() ?: return
        inFlight = op
        when (driver.issue(op)) {
            Issue.STARTED -> driver.scheduleTimeout(op.timeoutMs, token)
            Issue.BUSY -> {
                inFlight = null
                if (++busyRetries <= 10) {
                    queue.addFirst(op)
                    driver.scheduleRetry(30L * busyRetries)
                } else {
                    busyRetries = 0
                    driver.onOpFinished(op, false)
                    pump()
                }
            }
            Issue.FAILED -> {
                inFlight = null
                driver.onOpFinished(op, false)
                pump()
            }
        }
    }
}
