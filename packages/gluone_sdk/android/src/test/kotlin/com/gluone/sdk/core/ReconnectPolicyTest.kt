package com.gluone.sdk.core

import com.gluone.sdk.core.ReconnectPolicy.Action
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ReconnectPolicyTest {
    private var now = 0L
    private val policy = ReconnectPolicy { now }

    @Test
    fun droppedLinkTriesAFastDirectConnectFirst() {
        val a = policy.onLinkLost(8) as Action.Connect
        assertEquals(false, a.autoConnect)
        assertEquals(1_000L, a.delayMs)
    }

    @Test
    fun failedDirectAttemptHandsOverToPersistentAutoConnect() {
        val a = policy.onAttemptFailed(147, wasAutoConnect = false) as Action.Connect
        assertTrue(a.autoConnect)
    }

    @Test
    fun watchdogScansWhenStackForgotTheDevice() {
        assertEquals(Action.Scan(12_000L), policy.onWatchdog(linkUp = false, connecting = true, deviceKnownToStack = false))
    }

    @Test
    fun watchdogScansAfterTenMinutesOfWaitingOnAutoConnect() {
        policy.onAttemptFailed(147, wasAutoConnect = false)
        now += 5 * 60_000L
        assertEquals(Action.Wait, policy.onWatchdog(false, true, true))
        now += 6 * 60_000L
        assertEquals(Action.Scan(12_000L), policy.onWatchdog(false, true, true))
    }

    @Test
    fun watchdogRestartsAConnectionIfNothingIsPending() {
        val a = policy.onWatchdog(linkUp = false, connecting = false, deviceKnownToStack = true) as Action.Connect
        assertTrue(a.autoConnect)
    }

    @Test
    fun status133StormRefreshesCacheAndBacksOff() {
        policy.onAttemptFailed(133, false)
        policy.onAttemptFailed(133, true)
        val a = policy.onAttemptFailed(133, true) as Action.Connect
        assertTrue(a.refreshCache)
        assertEquals(30_000L, a.delayMs)
    }

    @Test
    fun scanHitConnectsDirectly() {
        val a = policy.onScanHit() as Action.Connect
        assertEquals(false, a.autoConnect)
        assertEquals(0L, a.delayMs)
    }
}
