package com.gluone.sdk.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class CgmSessionTest {
    private lateinit var host: FakeHost
    private lateinit var store: MemoryStore
    private lateinit var algo: FakeAlgorithm
    private lateinit var session: CgmSession
    private lateinit var cgm: FakeCgm

    private val name = "Anytime5221041971"

    @Before
    fun setUp() {
        host = FakeHost()
        store = MemoryStore()
        algo = FakeAlgorithm()
        session = CgmSession(FakeProtocol(), algo, store, host, CgmSession.Config(endNumber = 100))
        host.session = session
        cgm = FakeCgm(host, session)
    }

    private fun bind() {
        session.preparePairing("5221041971")
        session.onLinkUp(mtu = 480, name = name, address = "AA:BB")
        cgm.answerAll()
    }

    @Test
    fun bindRunsTheDocumentedSequenceAndPersistsTheSensor() {
        bind()
        assertEquals(listOf(Op.SET_DATE, Op.SET_ID, Op.QUERY_SSN, Op.SET_PARAMS, Op.INIT, Op.LOW_POWER), host.sentOps())
        val s = store.activeSensor()
        assertNotNull(s)
        assertEquals(name, s!!.name)
        assertEquals(listOf(11, 22, 33, 44), s.randomB)
        assertEquals(7, s.kCipher)
        assertEquals("4321", s.authId)
        assertEquals(CgmSession.Phase.STREAMING, session.phase)
        assertEquals(1, host.eventsOf<CgmEvent.SsnVerificationRequired>().size)
        assertNull(session.pairTarget)
        assertTrue(host.isArmed(SessionTimer.PUSH_WATCHDOG))
    }

    @Test
    fun bindAbortsWhenSsnHasNoValidK() {
        session.preparePairing("5221041971")
        session.onLinkUp(480, name, "AA:BB")
        cgm.answer() // set date
        cgm.answer() // set id
        cgm.reply(byteArrayOf(Op.QUERY_SSN) + "BAD-SSN".toByteArray())
        assertNull(store.activeSensor())
        assertEquals("ssn_decode", host.eventsOf<CgmEvent.PairingFailed>().single().code)
        assertEquals(1, host.disconnects.size)
    }

    @Test
    fun pushesAreStoredWithDeterministicTimestamps() {
        bind()
        val s = store.activeSensor()!!
        cgm.push(0)
        cgm.push(1)
        val readings = host.eventsOf<CgmEvent.NewReading>()
        assertEquals(listOf(0, 1), readings.map { it.reading.glucoseId })
        assertEquals(s.bindTimeMs + 3 * 60_000L, readings[0].reading.timeMs)
        assertEquals(s.bindTimeMs + 6 * 60_000L, readings[1].reading.timeMs)
        assertTrue(readings.all { it.live })
    }

    @Test
    fun gapInPushesTriggersBackfillFromMaxPlusOne() {
        bind()
        cgm.push(0)
        cgm.available = (0..7).toMutableList()
        val sentBefore = host.sent.size
        cgm.push(5) // ids 1..4 missing
        val pull = host.sent[sentBefore]
        assertEquals(Op.PULL, pull[0])
        assertEquals(1, FakeProtocol.pullFrom(pull))
        cgm.answerAll()
        assertEquals(7, store.maxRawId(store.activeSensor()!!.id))
        assertEquals(CgmSession.Phase.STREAMING, session.phase)
        assertEquals(Op.LOW_POWER, host.lastSent()[0])
    }

    @Test
    fun pushArrivingWhileWaitingForAPullReplyDoesNotBreakTheReply() {
        bind()
        cgm.push(0)
        cgm.available = (0..3).toMutableList()
        cgm.push(3) // gap → pull(1)
        cgm.push(4) // interleaved push before the 0x37 reply: must be ignored, not treated as a mismatch
        cgm.answer() // reply to pull(1) → 1..3
        assertEquals(3, store.maxRawId(store.activeSensor()!!.id))
        assertFalse(host.logs.any { it.contains("unsolicited") })
    }

    @Test
    fun timeoutsRetryThenDisconnectGracefully() {
        bind()
        cgm.push(0)
        cgm.push(2) // gap → pull, transmitter never answers
        val pulls = { host.sent.count { it[0] == Op.PULL } }
        assertEquals(1, pulls())
        host.advance(4_000)
        assertEquals(2, pulls())
        host.advance(4_000)
        assertEquals(3, pulls())
        assertTrue(host.disconnects.isEmpty())
        host.advance(4_000)
        assertEquals(listOf("pull timeout"), host.disconnects)
    }

    @Test
    fun reconnectAuthenticatesSetsDateAndBackfills() {
        bind()
        cgm.push(0)
        session.onLinkDown(8)
        host.sent.clear()
        cgm.available = (0..10).toMutableList()
        session.onLinkUp(480, name, "AA:BB")
        cgm.answerAll()
        assertEquals(listOf(Op.CHECK_ID, Op.SET_DATE, Op.PULL, Op.PULL, Op.LOW_POWER), host.sentOps())
        assertEquals(10, store.maxRawId(store.activeSensor()!!.id))
        assertEquals(CgmSession.Phase.STREAMING, session.phase)
    }

    @Test
    fun batchSizeFollowsMtu() {
        bind()
        session.onLinkDown(8)
        host.sent.clear()
        cgm.available = (0..99).toMutableList()
        session.onLinkUp(mtu = 185, name = name, address = "AA:BB") // (185-4)/15-1 = 11
        cgm.answer() // check id
        cgm.answer() // set date → first pull
        assertEquals(11, FakeProtocol.pullCount(host.lastSent()))
    }

    @Test
    fun rejectedIdentityWithResetReplyEndsTheSensor() {
        bind()
        session.onLinkDown(8)
        cgm.authOk = false
        cgm.answerResetRequest = true
        session.onLinkUp(480, name, "AA:BB")
        cgm.answer() // check id → rejected → reset request
        assertEquals(Op.RESET, host.lastSent()[0])
        cgm.answer() // reset reply → transmitter was reset
        assertNull(store.activeSensor())
        assertEquals("transmitter_reset", host.eventsOf<CgmEvent.SensorEnded>().single().reason)
    }

    @Test
    fun rejectedIdentityWithoutResetReplyJustReconnectsLater() {
        bind()
        session.onLinkDown(8)
        cgm.authOk = false
        session.onLinkUp(480, name, "AA:BB")
        cgm.answer()
        host.advance(10_000)
        assertNotNull(store.activeSensor())
        assertEquals(1, session.consecutiveAuthFailures)
        assertTrue(host.disconnects.last().contains("auth rejected"))
    }

    @Test
    fun missingTransmitterDataIsBridgedSoIdsStayContiguous() {
        bind()
        cgm.push(0)
        cgm.available = (0..2).plus(6..8).toMutableList() // transmitter lost 3..5
        cgm.push(8)
        cgm.answerAll()
        val s = store.activeSensor()!!
        assertEquals(8, store.maxRawId(s.id))
        assertEquals((0..8).toList(), store.rawPoints(s.id, 8).map { it.glucoseId })
        assertNull(store.results[s.id to 4]) // bridged points have no glucose value
        assertNotNull(store.results[s.id to 6])
    }

    @Test
    fun coldAlgorithmCacheUsesFullCalculationWithContiguousArrays() {
        bind()
        cgm.push(0)
        cgm.push(1)
        algo.cacheWarm = false // e.g. process restarted
        cgm.push(2)
        assertEquals(listOf(listOf(0, 1, 2)), algo.fullCalls)
        assertEquals(102, host.eventsOf<CgmEvent.NewReading>().last().reading.mgdl)
    }

    @Test
    fun noPushForSevenMinutesProbesWithAPull() {
        bind()
        cgm.push(0)
        host.sent.clear()
        host.advance(7 * 60_000L)
        assertEquals(Op.PULL, host.lastSent()[0])
        assertEquals(1, FakeProtocol.pullFrom(host.lastSent()))
    }

    @Test
    fun endOfLifeRunsUnbindAndEndsTheSensor() {
        bind()
        cgm.available = (0..99).toMutableList()
        session.onLinkDown(8)
        session.onLinkUp(480, name, "AA:BB")
        cgm.answerAll()
        assertEquals(Op.UNBIND, host.sent.last { it[0] != Op.LOW_POWER }[0])
        assertNull(store.activeSensor())
        assertEquals("expired", host.eventsOf<CgmEvent.SensorEnded>().single().reason)
    }

    @Test
    fun userUnbindWhileConnectedSendsCheckIdThenUnbind() {
        bind()
        cgm.push(0)
        host.sent.clear()
        assertTrue(session.unbind("user"))
        cgm.answerAll()
        assertEquals(listOf(Op.CHECK_ID, Op.UNBIND), host.sentOps())
        assertNull(store.activeSensor())
    }

    @Test
    fun ssnHotUpdateReplacesKAndR() {
        bind()
        assertTrue(session.applySsnUpdate("00C3117390074123410I5"))
        val s = store.activeSensor()!!
        assertEquals("00C3117390074123410I5", s.ssn)
        assertNotNull(s.ssnVerifiedAtMs)
        assertFalse(session.applySsnUpdate("BAD"))
    }

    @Test
    fun unexpectedDeviceIsRejected() {
        session.onLinkUp(480, "Anytime0000000000", "CC:DD")
        assertEquals(listOf("unexpected device"), host.disconnects)
        assertTrue(host.sent.isEmpty())
    }
}
