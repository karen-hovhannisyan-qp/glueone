package com.gluone.sdk.core

import kotlin.math.max
import kotlin.math.min

/**
 * Yuwell AT5 protocol state machine (bind / reconnect / sync / stream / unbind).
 *
 * Threading: every public method must be called on ONE serial executor (the engine's worker thread).
 *
 * Differences from the Yuwell demo that matter for connection stability:
 *  - 0x35 ACKs are NOT sent from here. The GATT link sends them inside the Bluetooth callback, before this
 *    class even sees the push, so they can never be delayed or cancelled by other traffic (demo bug A1/I1).
 *  - Exactly one protocol request is outstanding, matched by opcode, so pushes that interleave with a reply
 *    are routed correctly instead of being dropped as "mismatch" (A3).
 *  - Timeouts retry the same command and then either move on (pull / low-power are idempotent) or ask for a
 *    graceful disconnect that goes through the reconnect path. Nothing here ever closes the link silently (A2).
 *  - Timestamps are bindTime + (id + 1) × 3 min, so a missing predecessor never blocks a point (A12).
 *  - Gaps are healed by pulling from maxId + 1; points the transmitter no longer has are bridged with
 *    interpolated raw placeholders (no glucose value) so the full-recalculation arrays stay contiguous.
 */
class CgmSession(
    private val protocol: CgmProtocol,
    private val algorithm: CgmAlgorithm,
    private val store: SensorStore,
    private val host: SessionHost,
    private val config: Config = Config(),
) {
    data class Config(
        val requestTimeoutMs: Long = 4_000,
        val requestAttempts: Int = 3,
        val handshakeTimeoutMs: Long = 45_000,
        /** Two push intervals plus margin. */
        val pushWatchdogMs: Long = 7 * 60_000L,
        /** SDK guide: at most 45 records per pull. */
        val maxBatch: Int = 45,
        /** EDevice.DEVICEANY.initNumber (warm-up points, 15 × 3 min = 45 min). */
        val initNumber: Int = 15,
        /** EDevice.DEVICEANY.endNumber (lifetime in points, 7695 × 3 min ≈ 16 days). */
        val endNumber: Int = 7695,
        /** The Yuwell demo rewrites one test-sensor SSN; kept so test sensors keep working. */
        val ssnRewrites: Map<String, String> = mapOf("2453019998880150550A1" to "0053019998880150550A1"),
    )

    enum class Phase { IDLE, BIND, RECONNECT, SYNC, LOW_POWER, STREAMING, UNBIND }

    private class Pending(
        val op: Byte,
        val bytes: ByteArray,
        var attemptsLeft: Int,
        val timeoutMs: Long,
        val onReply: (ByteArray) -> Unit,
        val onGiveUp: () -> Unit,
    )

    var phase: Phase = Phase.IDLE
        private set

    /** Non-null while the user is pairing a new sensor (10-digit BSN from QR/NFC). */
    var pairTarget: String? = null
        private set

    private var mtu = 23
    private var deviceName = ""
    private var deviceAddress = ""
    private var sensor: Sensor? = null
    private var maxId = -1
    private var syncFrom = -1
    private var syncRounds = 0
    private var lowPowerAttempts = 0
    private var authFailures = 0
    private var unbindOnConnect: String? = null
    private var pending: Pending? = null

    // Bind scratch state (only persisted once INIT succeeds).
    private var randomA = IntArray(0)
    private var randomB = IntArray(0)
    private var kCipher = -1
    private var authId = ""
    private var ssnInfo: SsnInfo? = null

    val isLinked: Boolean get() = phase != Phase.IDLE
    val isStreaming: Boolean get() = phase == Phase.STREAMING
    val consecutiveAuthFailures: Int get() = authFailures

    // ------------------------------------------------------------------ commands

    fun preparePairing(pairName: String?) {
        pairTarget = pairName
    }

    /**
     * Ends the active sensor. Returns true when the unbind command will be sent over the link now (or on the next
     * connection when [whenConnected] is true); false when the caller should end it locally only.
     */
    fun unbind(reason: String, whenConnected: Boolean = false): Boolean {
        if (sensor != null && (phase == Phase.STREAMING || phase == Phase.SYNC || phase == Phase.LOW_POWER)) {
            startUnbind(reason)
            return true
        }
        if (whenConnected) {
            unbindOnConnect = reason
            return true
        }
        return false
    }

    /** Local-only end (guide §3.4.4: disconnected → update the database only; the transmitter keeps running). */
    fun endLocally(reason: String) {
        val s = sensor ?: store.activeSensor() ?: return
        sensor = s
        endSensor(reason)
    }

    /** SSN hot update from the Yuwell server (guide §3.4.1.8): replace SSN, re-decode, replace K/R. */
    fun applySsnUpdate(newSsn: String): Boolean {
        val s = sensor ?: store.activeSensor() ?: return false
        val info = algorithm.decodeSsn(newSsn) ?: return false
        val updated = s.copy(ssn = info.ssn, k = info.k, r = info.r, ssnVerifiedAtMs = host.nowMs())
        store.updateSensor(updated)
        if (sensor != null) sensor = updated
        host.log("SSN updated for ${s.name}: K=${info.k} R=${info.r}")
        return true
    }

    fun markSsnVerified() {
        val s = sensor ?: store.activeSensor() ?: return
        val updated = s.copy(ssnVerifiedAtMs = host.nowMs())
        store.updateSensor(updated)
        if (sensor != null) sensor = updated
    }

    // ------------------------------------------------------------------ link events

    fun onLinkUp(mtu: Int, name: String, address: String) {
        clearRequest()
        this.mtu = mtu
        deviceName = name
        deviceAddress = address
        val active = store.activeSensor()
        host.schedule(SessionTimer.HANDSHAKE_TIMEOUT, config.handshakeTimeoutMs)
        val target = pairTarget
        when {
            active != null && active.name == name -> {
                sensor = active
                maxId = store.maxRawId(active.id)
                val pendingUnbind = unbindOnConnect
                if (pendingUnbind != null) {
                    unbindOnConnect = null
                    startUnbind(pendingUnbind)
                } else {
                    startReconnect()
                }
            }
            active == null && target != null && name.contains(target) -> startBind()
            else -> {
                host.log("unexpected device $name (active=${active?.name}, pairing=$target)")
                phase = Phase.IDLE
                host.cancel(SessionTimer.HANDSHAKE_TIMEOUT)
                host.requestDisconnect("unexpected device")
            }
        }
    }

    fun onLinkDown(status: Int) {
        val was = phase
        clearRequest()
        host.cancel(SessionTimer.HANDSHAKE_TIMEOUT)
        host.cancel(SessionTimer.PUSH_WATCHDOG)
        phase = Phase.IDLE
        host.log("link down status=$status during $was")
        if (sensor != null || store.activeSensor() != null) {
            host.emit(CgmEvent.State(LinkState.DISCONNECTED, "status=$status"))
        }
    }

    /** Every notification from the READ characteristic. The link has already ACKed 0x35 pushes. */
    fun onNotification(bytes: ByteArray) {
        if (bytes.isEmpty()) return
        val op = bytes[0]
        if (op == Op.PUSH) {
            onPush(bytes)
            return
        }
        val p = pending
        if (p != null && p.op == op) {
            pending = null
            host.cancel(SessionTimer.REQUEST_TIMEOUT)
            p.onReply(bytes)
            return
        }
        host.log("unsolicited ${Op.name(op)} (${bytes.size} bytes)")
    }

    fun onTimer(timer: SessionTimer) {
        when (timer) {
            SessionTimer.REQUEST_TIMEOUT -> {
                val p = pending ?: return
                if (p.attemptsLeft > 0) {
                    p.attemptsLeft--
                    host.log("no reply to ${Op.name(p.op)}, resending (${p.attemptsLeft} left)")
                    host.send(p.bytes)
                    host.schedule(SessionTimer.REQUEST_TIMEOUT, p.timeoutMs)
                } else {
                    pending = null
                    host.log("giving up on ${Op.name(p.op)}")
                    p.onGiveUp()
                }
            }
            SessionTimer.HANDSHAKE_TIMEOUT -> {
                if (phase == Phase.BIND || phase == Phase.RECONNECT || phase == Phase.UNBIND) {
                    host.log("handshake timeout in $phase")
                    if (phase == Phase.BIND) host.emit(CgmEvent.PairingFailed("timeout"))
                    clearRequest()
                    host.requestDisconnect("handshake timeout")
                }
            }
            SessionTimer.PUSH_WATCHDOG -> {
                if (phase == Phase.STREAMING) {
                    host.log("no push for ${config.pushWatchdogMs / 1000}s, probing with a pull")
                    startSync()
                }
            }
        }
    }

    // ------------------------------------------------------------------ bind (guide §3.4.1)

    private fun startBind() {
        phase = Phase.BIND
        host.emit(CgmEvent.State(LinkState.HANDSHAKE, "bind"))
        host.emit(CgmEvent.PairingStep("set_date"))
        request(protocol.setDateRequest(), onGiveUp = { failBind("set_date_timeout") }) { r ->
            if (protocol.setDateOk(r)) bindSetIdentity() else failBind("set_date")
        }
    }

    private fun bindSetIdentity() {
        randomA = host.random4()
        randomB = host.random4()
        authId = host.newAuthId()
        host.emit(CgmEvent.PairingStep("identity"))
        request(protocol.setIdRequest(randomA, randomB), onGiveUp = { failBind("identity_timeout") }) { r ->
            kCipher = protocol.setIdResponse(r, randomA)
            if (kCipher >= 0) bindQuerySsn() else failBind("identity")
        }
    }

    private fun bindQuerySsn() {
        host.emit(CgmEvent.PairingStep("ssn"))
        request(protocol.querySsnRequest(), onGiveUp = { failBind("ssn_timeout") }) { r ->
            val raw = protocol.querySsnResponse(r, kCipher)
            if (raw.isNullOrEmpty()) {
                failBind("ssn")
                return@request
            }
            val ssn = config.ssnRewrites.entries.fold(raw) { acc, e -> acc.replace(e.key, e.value) }
            val info = algorithm.decodeSsn(ssn)
            if (info == null) {
                failBind("ssn_decode")
                return@request
            }
            ssnInfo = info
            bindSetParameters(info)
        }
    }

    private fun bindSetParameters(info: SsnInfo) {
        host.emit(CgmEvent.PairingStep("parameters"))
        request(protocol.setParamsRequest(info.k, info.r, kCipher, authId), onGiveUp = { failBind("parameters_timeout") }) { r ->
            if (protocol.setParamsOk(r, kCipher)) bindInit() else failBind("parameters")
        }
    }

    private fun bindInit() {
        host.emit(CgmEvent.PairingStep("init"))
        request(protocol.initRequest(), onGiveUp = { failBind("init_timeout") }) { r ->
            if (!protocol.initOk(r)) {
                failBind("init")
                return@request
            }
            val info = ssnInfo ?: return@request failBind("ssn")
            val draft = Sensor(
                id = 0,
                name = deviceName,
                address = deviceAddress,
                bindTimeMs = host.nowMs(),
                randomB = randomB.toList(),
                kCipher = kCipher,
                authId = authId,
                ssn = info.ssn,
                k = info.k,
                r = info.r,
                initNumber = config.initNumber,
                endNumber = config.endNumber,
            )
            val id = store.insertSensor(draft)
            val s = draft.copy(id = id)
            sensor = s
            maxId = -1
            pairTarget = null
            authFailures = 0
            host.log("bound ${s.name} id=$id K=${s.k} R=${s.r}")
            host.emit(CgmEvent.Bound(s))
            host.emit(CgmEvent.SsnVerificationRequired(id, s.ssn, s.name))
            enterLowPower()
        }
    }

    private fun failBind(code: String) {
        host.log("bind failed: $code")
        clearRequest()
        host.cancel(SessionTimer.HANDSHAKE_TIMEOUT)
        host.emit(CgmEvent.PairingFailed(code))
        host.requestDisconnect("bind failed: $code")
    }

    // ------------------------------------------------------------------ reconnect (guide §3.4.3)

    private fun startReconnect() {
        val s = sensor ?: return
        phase = Phase.RECONNECT
        host.emit(CgmEvent.State(LinkState.HANDSHAKE, "reconnect"))
        request(protocol.checkIdRequest(s.randomB.toIntArray()), onGiveUp = { host.requestDisconnect("check_id timeout") }) { r ->
            if (protocol.checkIdOk(r)) {
                authFailures = 0
                request(protocol.setDateRequest(), onGiveUp = { host.requestDisconnect("set_date timeout") }) { d ->
                    if (protocol.setDateOk(d)) startSync() else host.requestDisconnect("set_date rejected")
                }
            } else {
                onAuthRejected()
            }
        }
    }

    /** Guide §3.4.3.2: a reply to 0x11 means the transmitter was reset → abnormal termination. */
    private fun onAuthRejected() {
        authFailures++
        host.log("identity rejected ($authFailures), checking transmitter status")
        request(protocol.resetRequest(), attempts = 2, onGiveUp = {
            host.requestDisconnect("auth rejected, no status reply")
        }) {
            host.log("transmitter reports reset → ending sensor")
            endSensor("transmitter_reset")
            host.requestDisconnect("transmitter reset")
        }
    }

    // ------------------------------------------------------------------ sync (0x37)

    private fun batchSize(): Int = min(config.maxBatch, max(1, (mtu - 4) / 15 - 1))

    private fun startSync() {
        phase = Phase.SYNC
        syncRounds = 0
        syncFrom = maxId + 1
        host.cancel(SessionTimer.HANDSHAKE_TIMEOUT)
        host.emit(CgmEvent.State(LinkState.SYNCING))
        pullNext()
    }

    private fun pullNext() {
        val s = sensor ?: return
        val from = maxId + 1
        if (from >= s.endNumber) {
            beginEndOfLife()
            return
        }
        if (++syncRounds > 400) { // > 16 days of data; never loop forever
            finishSync()
            return
        }
        val count = min(batchSize(), s.endNumber - from)
        request(protocol.pullRequest(from, count), onGiveUp = { host.requestDisconnect("pull timeout") }) { r -> onSeries(from, r) }
    }

    private fun onSeries(requestedFrom: Int, bytes: ByteArray) {
        val s = sensor ?: return
        val list = protocol.parseSeries(bytes, s.kCipher)?.sortedBy { it.glucoseId }
        if (list == null) {
            host.log("series decode error")
            finishSync()
            return
        }
        if (list.isEmpty()) {
            finishSync()
            return
        }
        val first = list.first().glucoseId
        if (first > requestedFrom && requestedFrom == maxId + 1) {
            // The transmitter doesn't have [requestedFrom, first). Bridge it so ids stay contiguous.
            bridgeGap(s, list.first())
        }
        var progressed = false
        for (p in list) {
            if (p.glucoseId <= maxId) continue
            if (p.glucoseId != maxId + 1) {
                host.log("hole inside series at ${p.glucoseId} (expected ${maxId + 1})")
                break
            }
            process(p, live = false)
            progressed = true
            if (phase != Phase.SYNC) return // end of life reached inside the batch
        }
        if (!progressed) {
            finishSync()
            return
        }
        host.emit(CgmEvent.Backfilled(syncFrom, maxId))
        pullNext()
    }

    private fun bridgeGap(s: Sensor, next: RawPoint) {
        val prev = if (maxId >= 0) store.rawPoints(s.id, maxId).lastOrNull() else null
        val start = maxId + 1
        val end = next.glucoseId - 1
        host.log("transmitter has no data for ids $start..$end, bridging")
        for (id in start..end) {
            val f = if (prev == null) 1f else (id - prev.glucoseId).toFloat() / (next.glucoseId - prev.glucoseId)
            fun lerp(a: Float?, b: Float) = if (a == null) b else a + (b - a) * f
            val filler = RawPoint(id, lerp(prev?.iw, next.iw), lerp(prev?.ib, next.ib), lerp(prev?.t, next.t), ByteArray(0))
            store.insertRaw(s.id, filler, s.timeOf(id))
            store.saveResult(s.id, id, null)
            maxId = id
        }
    }

    private fun finishSync() {
        val s = sensor
        if (s != null && maxId >= 0 && maxId >= syncFrom) {
            // Surface the newest point as "live" so the notification/alerts update after a reconnect.
            val newest = store.reading(s.id, maxId)
            if (newest != null && host.nowMs() - newest.timeMs < 10 * 60_000L) {
                host.emit(CgmEvent.NewReading(newest, live = true))
            }
        }
        enterLowPower()
    }

    // ------------------------------------------------------------------ low power + streaming

    private fun enterLowPower() {
        phase = Phase.LOW_POWER
        lowPowerAttempts = 0
        sendLowPower()
    }

    /** Guide §3.4.1.7: "must succeed; retry if false". A failure never tears down the link. */
    private fun sendLowPower() {
        lowPowerAttempts++
        request(protocol.lowPowerRequest(), onGiveUp = { enterStreaming() }) { r ->
            if (protocol.lowPowerOk(r) || lowPowerAttempts >= 3) enterStreaming() else sendLowPower()
        }
    }

    private fun enterStreaming() {
        phase = Phase.STREAMING
        host.cancel(SessionTimer.HANDSHAKE_TIMEOUT)
        host.emit(CgmEvent.State(LinkState.CONNECTED))
        armWatchdog()
    }

    private fun armWatchdog() = host.schedule(SessionTimer.PUSH_WATCHDOG, config.pushWatchdogMs)

    private fun onPush(bytes: ByteArray) {
        val s = sensor ?: return // pairing in progress; the link already ACKed
        if (phase != Phase.STREAMING) return // the running sync/handshake will fetch it via 0x37
        val p = protocol.parsePush(bytes, s.kCipher)
        if (p == null) {
            host.log("push decode error") // the demo disconnects here; we just wait for the next one
            return
        }
        armWatchdog()
        when {
            p.glucoseId == maxId + 1 -> process(p, live = true)
            p.glucoseId <= maxId -> host.log("duplicate push ${p.glucoseId}")
            else -> {
                host.log("gap: push ${p.glucoseId}, stored up to $maxId")
                startSync()
            }
        }
    }

    // ------------------------------------------------------------------ algorithm

    private fun process(p: RawPoint, live: Boolean) {
        val s = sensor ?: return
        val time = s.timeOf(p.glucoseId)
        store.insertRaw(s.id, p, time)
        maxId = p.glucoseId
        var outcome = algorithm.incremental(p, s, time)
        if (outcome is AlgoOutcome.NeedsFull) {
            val points = store.rawPoints(s.id, p.glucoseId)
            outcome = if (points.size == p.glucoseId + 1) {
                algorithm.full(points, s, s.timeOf(0))
            } else {
                host.log("full calc needs ${p.glucoseId + 1} points, have ${points.size}")
                AlgoOutcome.DataError
            }
        }
        val result = (outcome as? AlgoOutcome.Ok)?.result
        store.saveResult(s.id, p.glucoseId, result)
        val value = result?.takeIf { it.errorCode == ErrorId.NONE && it.mgdl > 0 }?.mgdl
        host.emit(
            CgmEvent.NewReading(
                Reading(s.id, p.glucoseId, time, value, result?.trend ?: TrendId.NONE, result?.errorCode ?: -1),
                live,
            ),
        )
        if (result != null && result.errorCode != ErrorId.NONE && result.errorCode != ErrorId.COMPLETE_END) {
            host.emit(CgmEvent.SensorWarning(result.errorCode))
        }
        if (p.glucoseId >= s.endNumber - 1 || result?.errorCode == ErrorId.COMPLETE_END) beginEndOfLife()
    }

    // ------------------------------------------------------------------ unbind (guide §3.4.4)

    private fun beginEndOfLife() = startUnbind("expired")

    private fun startUnbind(reason: String) {
        val s = sensor ?: return
        phase = Phase.UNBIND
        host.cancel(SessionTimer.PUSH_WATCHDOG)
        request(protocol.checkIdRequest(s.randomB.toIntArray()), onGiveUp = { finishUnbind(reason, false) }) { r ->
            if (!protocol.checkIdOk(r)) {
                finishUnbind(reason, false)
                return@request
            }
            request(protocol.unbindRequest(s.authId), onGiveUp = { finishUnbind(reason, false) }) { u ->
                finishUnbind(reason, protocol.unbindOk(u))
            }
        }
    }

    private fun finishUnbind(reason: String, transmitterConfirmed: Boolean) {
        host.log("unbind ($reason) confirmed by transmitter: $transmitterConfirmed")
        endSensor(reason)
        host.requestDisconnect("sensor ended")
    }

    private fun endSensor(reason: String) {
        val s = sensor ?: return
        store.updateSensor(s.copy(endTimeMs = host.nowMs(), endReason = reason))
        sensor = null
        maxId = -1
        host.cancel(SessionTimer.PUSH_WATCHDOG)
        host.emit(CgmEvent.SensorEnded(s.id, reason))
        host.emit(CgmEvent.State(LinkState.NO_SENSOR))
    }

    // ------------------------------------------------------------------ request slot

    private fun request(
        bytes: ByteArray,
        attempts: Int = config.requestAttempts,
        timeoutMs: Long = config.requestTimeoutMs,
        onGiveUp: () -> Unit,
        onReply: (ByteArray) -> Unit,
    ) {
        pending?.let { host.log("replacing outstanding ${Op.name(it.op)}") }
        pending = Pending(bytes[0], bytes, attempts - 1, timeoutMs, onReply, onGiveUp)
        host.send(bytes)
        host.schedule(SessionTimer.REQUEST_TIMEOUT, timeoutMs)
    }

    private fun clearRequest() {
        pending = null
        host.cancel(SessionTimer.REQUEST_TIMEOUT)
    }
}
