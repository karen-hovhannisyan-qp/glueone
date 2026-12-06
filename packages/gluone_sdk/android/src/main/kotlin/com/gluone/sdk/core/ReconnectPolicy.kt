package com.gluone.sdk.core

import kotlin.math.min

/**
 * Decides HOW to get back to the transmitter after the link drops. Pure logic; the Android engine executes
 * the returned [Action].
 *
 * Strategy (replaces the demo's 40-second RxJava timers + 6-second scans, bug A6/A7):
 *  1. Link was up and dropped (typically status 8, supervision timeout) → one fast *direct* connect
 *     (autoConnect=false, aggressive, ~30 s hardware window). Covers momentary body-shadowing drops.
 *  2. Direct attempt failed → a *persistent* background connection (autoConnect=true). The Bluetooth controller
 *     keeps it pending with no timeout, also in Doze and with the screen off, and wakes us on connect.
 *  3. Watchdog (every ~5 min via a wake-up alarm): if we've been waiting on autoConnect for a long time, or the
 *     stack doesn't know the device (after a Bluetooth restart), run a short *filtered* scan; on a hit, go back
 *     to step 1.
 *  4. Status 133/257 storms → refresh the GATT cache and back off.
 */
class ReconnectPolicy(private val nowMs: () -> Long) {

    sealed class Action {
        data class Connect(val autoConnect: Boolean, val delayMs: Long, val refreshCache: Boolean = false) : Action()
        data class Scan(val durationMs: Long) : Action()
        object Wait : Action()
    }

    private var failures = 0
    private var errorStorm = 0
    private var waitingAutoSinceMs: Long? = null
    var lastConnectedAtMs: Long = 0
        private set

    fun onConnected() {
        failures = 0
        errorStorm = 0
        waitingAutoSinceMs = null
        lastConnectedAtMs = nowMs()
    }

    /** The link was fully up (protocol running) and dropped. */
    fun onLinkLost(status: Int): Action {
        waitingAutoSinceMs = null
        val delay = if (isStackError(status)) 2_500L else 1_000L
        return Action.Connect(autoConnect = false, delayMs = delay, refreshCache = status == 129 || status == 257)
    }

    /** A connection attempt ended without the link coming up. */
    fun onAttemptFailed(status: Int, wasAutoConnect: Boolean): Action {
        failures++
        val refresh = status == 129 || status == 257
        if (isStackError(status)) errorStorm++ else errorStorm = 0
        if (errorStorm >= 3) {
            errorStorm = 0
            waitingAutoSinceMs = nowMs()
            return Action.Connect(autoConnect = true, delayMs = 30_000L, refreshCache = true)
        }
        if (!wasAutoConnect) {
            // Direct attempt timed out / failed: hand the job to the controller.
            waitingAutoSinceMs = nowMs()
            return Action.Connect(autoConnect = true, delayMs = 500L, refreshCache = refresh)
        }
        // autoConnect itself errored out immediately (rare): retry with backoff.
        waitingAutoSinceMs = nowMs()
        return Action.Connect(autoConnect = true, delayMs = backoff(), refreshCache = refresh)
    }

    /**
     * Periodic check while no link is up.
     * @param deviceKnownToStack false when BluetoothDevice.getType() is UNKNOWN (stack cache lost, e.g. after a
     *        Bluetooth restart) — autoConnect cannot work until the device has been seen in a scan.
     */
    fun onWatchdog(linkUp: Boolean, connecting: Boolean, deviceKnownToStack: Boolean): Action {
        if (linkUp) return Action.Wait
        if (!deviceKnownToStack) return Action.Scan(12_000L)
        val since = waitingAutoSinceMs
        if (!connecting) return Action.Connect(autoConnect = true, delayMs = 0L)
        if (since != null && nowMs() - since > 10 * 60_000L) return Action.Scan(12_000L)
        return Action.Wait
    }

    fun onScanHit(): Action {
        waitingAutoSinceMs = null
        return Action.Connect(autoConnect = false, delayMs = 0L)
    }

    fun onScanMiss(): Action {
        waitingAutoSinceMs = nowMs()
        return Action.Connect(autoConnect = true, delayMs = 0L)
    }

    fun onBluetoothOn(): Action = Action.Connect(autoConnect = false, delayMs = 1_500L)

    private fun backoff(): Long = min(60_000L, 2_000L * (1L shl min(failures, 5)))

    private fun isStackError(status: Int) = status == 133 || status == 129 || status == 257 || status == 62
}
