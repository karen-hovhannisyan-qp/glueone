package com.gluone.sdk.core

/**
 * Test doubles: a virtual-clock host, an in-memory store, a toy protocol codec and a scripted transmitter.
 * The toy codec is NOT the Yuwell wire format — it only lets the tests drive the state machine.
 */

class FakeHost : SessionHost {
    var now = 1_700_000_000_000L
    val sent = mutableListOf<ByteArray>()
    val events = mutableListOf<CgmEvent>()
    val logs = mutableListOf<String>()
    val disconnects = mutableListOf<String>()
    private val timers = mutableMapOf<SessionTimer, Long>()
    lateinit var session: CgmSession

    override fun nowMs() = now
    override fun send(bytes: ByteArray) { sent += bytes }
    override fun schedule(timer: SessionTimer, delayMs: Long) { timers[timer] = now + delayMs }
    override fun cancel(timer: SessionTimer) { timers.remove(timer) }
    override fun requestDisconnect(reason: String) { disconnects += reason }
    override fun emit(event: CgmEvent) { events += event }
    override fun log(msg: String) { logs += msg }
    override fun random4() = intArrayOf(11, 22, 33, 44)
    override fun newAuthId() = "4321"

    fun isArmed(t: SessionTimer) = timers.containsKey(t)

    /** Advance the virtual clock, firing due timers in time order. */
    fun advance(ms: Long) {
        val end = now + ms
        while (true) {
            val next = timers.entries.filter { it.value <= end }.minByOrNull { it.value } ?: break
            timers.remove(next.key)
            now = next.value
            session.onTimer(next.key)
        }
        now = end
    }

    fun sentOps(): List<Byte> = sent.map { it[0] }
    fun lastSent(): ByteArray = sent.last()
    inline fun <reified T : CgmEvent> eventsOf(): List<T> = events.filterIsInstance<T>()
}

class MemoryStore : SensorStore {
    val sensors = mutableListOf<Sensor>()
    val raw = mutableMapOf<Pair<Long, Int>, RawPoint>()
    val results = mutableMapOf<Pair<Long, Int>, GlucoseResult?>()
    private var nextId = 1L

    override fun activeSensor() = sensors.lastOrNull { it.isActive }
    override fun insertSensor(sensor: Sensor): Long {
        val id = nextId++
        sensors += sensor.copy(id = id)
        return id
    }
    override fun updateSensor(sensor: Sensor) {
        val i = sensors.indexOfFirst { it.id == sensor.id }
        if (i >= 0) sensors[i] = sensor
    }
    override fun maxRawId(sensorId: Long) = raw.keys.filter { it.first == sensorId }.maxOfOrNull { it.second } ?: -1
    override fun insertRaw(sensorId: Long, point: RawPoint, timeMs: Long) {
        raw.putIfAbsent(sensorId to point.glucoseId, point)
    }
    override fun rawPoints(sensorId: Long, upToId: Int) =
        raw.filterKeys { it.first == sensorId && it.second <= upToId }.toSortedMap(compareBy { it.second }).values.toList()
    override fun saveResult(sensorId: Long, glucoseId: Int, result: GlucoseResult?) { results[sensorId to glucoseId] = result }
    override fun reading(sensorId: Long, glucoseId: Int): Reading? {
        val s = sensors.first { it.id == sensorId }
        if (!raw.containsKey(sensorId to glucoseId)) return null
        val r = results[sensorId to glucoseId]
        return Reading(sensorId, glucoseId, s.timeOf(glucoseId), r?.mgdl, r?.trend ?: TrendId.NONE, r?.errorCode ?: -1)
    }
}

/** Toy codec: request = [op, args...]; responses are produced by [FakeCgm]. */
class FakeProtocol : CgmProtocol {
    override fun ack() = byteArrayOf(Op.PUSH, 0x55, 0xAA.toByte(), 0x34)
    override fun setDateRequest() = byteArrayOf(Op.SET_DATE)
    override fun setDateOk(resp: ByteArray) = resp.getOrNull(1) == 1.toByte()
    override fun setIdRequest(randomA: IntArray, randomB: IntArray) = byteArrayOf(Op.SET_ID, randomB[0].toByte())
    override fun setIdResponse(resp: ByteArray, randomA: IntArray) = if (resp.getOrNull(1) == 1.toByte()) 7 else -1
    override fun querySsnRequest() = byteArrayOf(Op.QUERY_SSN)
    override fun querySsnResponse(resp: ByteArray, kCipher: Int) = if (resp.size > 1) String(resp, 1, resp.size - 1) else null
    override fun setParamsRequest(k: Float, r: Float, kCipher: Int, authId: String) = byteArrayOf(Op.SET_PARAMS)
    override fun setParamsOk(resp: ByteArray, kCipher: Int) = resp.getOrNull(1) == 1.toByte()
    override fun initRequest() = byteArrayOf(Op.INIT)
    override fun initOk(resp: ByteArray) = resp.getOrNull(1) == 1.toByte()
    override fun lowPowerRequest() = byteArrayOf(Op.LOW_POWER)
    override fun lowPowerOk(resp: ByteArray) = resp.getOrNull(1) == 1.toByte()
    override fun checkIdRequest(randomB: IntArray) = byteArrayOf(Op.CHECK_ID, randomB[0].toByte())
    override fun checkIdOk(resp: ByteArray) = resp.getOrNull(1) == 1.toByte()
    override fun resetRequest() = byteArrayOf(Op.RESET)
    override fun pullRequest(fromId: Int, count: Int) =
        byteArrayOf(Op.PULL, (fromId shr 8).toByte(), fromId.toByte(), count.toByte())
    override fun parsePush(bytes: ByteArray, kCipher: Int): RawPoint? =
        if (bytes.size >= 3) point(((bytes[1].toInt() and 0xFF) shl 8) or (bytes[2].toInt() and 0xFF)) else null
    override fun parseSeries(bytes: ByteArray, kCipher: Int): List<RawPoint>? {
        if (bytes.size < 2) return null
        val n = bytes[1].toInt()
        return (0 until n).map { i ->
            point(((bytes[2 + 2 * i].toInt() and 0xFF) shl 8) or (bytes[3 + 2 * i].toInt() and 0xFF))
        }
    }
    override fun unbindRequest(authId: String) = byteArrayOf(Op.UNBIND)
    override fun unbindOk(resp: ByteArray) = resp.getOrNull(1) == 1.toByte()

    companion object {
        fun point(id: Int) = RawPoint(id, iw = 10f + id, ib = 1f, t = 36.5f, bytes = byteArrayOf(Op.PUSH))
        fun pullFrom(req: ByteArray) = ((req[1].toInt() and 0xFF) shl 8) or (req[2].toInt() and 0xFF)
        fun pullCount(req: ByteArray) = req[3].toInt() and 0xFF
    }
}

/** Algorithm double: incremental works once the "native cache" is warm; full() warms it. */
class FakeAlgorithm(var cacheWarm: Boolean = true) : CgmAlgorithm {
    val fullCalls = mutableListOf<List<Int>>()
    var errorFor: Map<Int, Int> = emptyMap()

    override fun decodeSsn(ssn: String) = if (ssn.startsWith("BAD")) null else SsnInfo(ssn, 1.5f, 0.2f)
    override fun incremental(point: RawPoint, sensor: Sensor, timeMs: Long): AlgoOutcome =
        if (!cacheWarm) AlgoOutcome.NeedsFull else ok(point.glucoseId)
    override fun full(points: List<RawPoint>, sensor: Sensor, startTimeMs: Long): AlgoOutcome {
        fullCalls += points.map { it.glucoseId }
        cacheWarm = true
        return ok(points.last().glucoseId)
    }
    override fun version() = "fake"
    private fun ok(id: Int) = AlgoOutcome.Ok(GlucoseResult(100 + id, TrendId.STEADY, errorFor[id] ?: ErrorId.NONE, 0, 0, 0))
}

/** Scripted transmitter: answers whatever the session last sent, with the data it holds. */
class FakeCgm(private val host: FakeHost, private val session: CgmSession) {
    var available = (0 until 0).toMutableList()
    var authOk = true
    var answerResetRequest = false
    var dropNextReply = false

    fun reply(bytes: ByteArray) = session.onNotification(bytes)

    /** Answer the most recent request the session sent. */
    fun answer() {
        val req = host.lastSent()
        if (dropNextReply) { dropNextReply = false; return }
        when (req[0]) {
            Op.SET_DATE, Op.SET_PARAMS, Op.INIT, Op.LOW_POWER, Op.UNBIND -> reply(byteArrayOf(req[0], 1))
            Op.SET_ID -> reply(byteArrayOf(Op.SET_ID, 1))
            Op.QUERY_SSN -> reply(byteArrayOf(Op.QUERY_SSN) + "00C3117390074118410I5".toByteArray())
            Op.CHECK_ID -> reply(byteArrayOf(Op.CHECK_ID, if (authOk) 1 else 0))
            Op.RESET -> if (answerResetRequest) reply(byteArrayOf(Op.RESET, 1))
            Op.PULL -> {
                val from = FakeProtocol.pullFrom(req)
                val n = FakeProtocol.pullCount(req)
                val ids = available.filter { it >= from }.sorted().take(n)
                val out = ByteArray(2 + ids.size * 2)
                out[0] = Op.PULL
                out[1] = ids.size.toByte()
                ids.forEachIndexed { i, id -> out[2 + 2 * i] = (id shr 8).toByte(); out[3 + 2 * i] = id.toByte() }
                reply(out)
            }
        }
    }

    /** Keep answering until the session goes quiet (no new request) — max [limit] round trips. */
    fun answerAll(limit: Int = 200) {
        var lastSize = -1
        var rounds = 0
        while (host.sent.size != lastSize && rounds++ < limit) {
            lastSize = host.sent.size
            answer()
        }
    }

    fun push(id: Int) = reply(byteArrayOf(Op.PUSH, (id shr 8).toByte(), id.toByte()))
}
