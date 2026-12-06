package com.gluone.sdk.core

import com.gluone.sdk.core.GattOpQueue.GattOp
import com.gluone.sdk.core.GattOpQueue.Issue
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class GattOpQueueTest {
    private class Driver : GattOpQueue.Driver {
        val issued = mutableListOf<GattOp>()
        val finished = mutableListOf<Pair<GattOp, Boolean>>()
        var nextIssue = ArrayDeque<Issue>()
        var timeoutToken = -1
        var retries = 0
        var wedged = 0
        override fun issue(op: GattOp): Issue { issued += op; return nextIssue.removeFirstOrNull() ?: Issue.STARTED }
        override fun scheduleTimeout(delayMs: Long, token: Int) { timeoutToken = token }
        override fun scheduleRetry(delayMs: Long) { retries++ }
        override fun onOpFinished(op: GattOp, success: Boolean) { finished += op to success }
        override fun onWedged() { wedged++ }
    }

    private lateinit var d: Driver
    private lateinit var q: GattOpQueue

    @Before
    fun setUp() {
        d = Driver()
        q = GattOpQueue(d)
        q.open()
    }

    private fun write(op: Byte, urgent: Boolean = false) = GattOp.Write(byteArrayOf(op), urgent)

    @Test
    fun onlyOneOperationInFlight() {
        q.enqueue(write(Op.PULL))
        q.enqueue(write(Op.LOW_POWER))
        assertEquals(1, d.issued.size)
        q.complete(true)
        assertEquals(2, d.issued.size)
    }

    @Test
    fun ackJumpsAheadOfQueuedCommands() {
        q.enqueue(write(Op.PULL)) // in flight
        q.enqueue(write(Op.LOW_POWER)) // queued
        q.enqueue(write(Op.PUSH, urgent = true)) // ACK arrives
        q.complete(true)
        assertEquals(Op.PUSH, (d.issued[1] as GattOp.Write).value[0])
        q.complete(true)
        assertEquals(Op.LOW_POWER, (d.issued[2] as GattOp.Write).value[0])
    }

    @Test
    fun busyIsRetriedNotDropped() {
        d.nextIssue = ArrayDeque(listOf(Issue.BUSY, Issue.BUSY))
        q.enqueue(write(Op.PULL))
        assertEquals(1, d.retries) // first BUSY scheduled a retry instead of dropping the write
        q.onRetry() // BUSY again
        assertEquals(2, d.retries)
        q.onRetry() // accepted
        assertEquals(3, d.issued.size)
        assertTrue(d.finished.isEmpty())
        assertEquals(1, q.pending)
    }

    @Test
    fun staleTimeoutIsIgnored() {
        q.enqueue(write(Op.PULL))
        val oldToken = d.timeoutToken
        q.complete(true)
        q.enqueue(write(Op.LOW_POWER))
        q.onTimeout(oldToken)
        assertEquals(listOf(true), d.finished.map { it.second })
    }

    @Test
    fun twoConsecutiveTimeoutsReportWedgedStack() {
        q.enqueue(write(Op.PULL))
        q.enqueue(write(Op.LOW_POWER))
        q.onTimeout(d.timeoutToken)
        assertEquals(0, d.wedged)
        q.onTimeout(d.timeoutToken)
        assertEquals(1, d.wedged)
    }

    @Test
    fun closeDropsEverything() {
        q.enqueue(write(Op.PULL))
        q.enqueue(write(Op.LOW_POWER))
        q.close()
        assertEquals(0, q.pending)
        q.enqueue(write(Op.SET_DATE))
        assertEquals(1, d.issued.size) // closed: nothing issued until open()
    }
}
