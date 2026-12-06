package com.gluone.sdk.core

/**
 * Ports (interfaces) the session depends on. Real implementations wrap the Yuwell SDK, SQLite and
 * Android timers; tests use in-memory fakes. Keeping these narrow is what makes the protocol logic
 * testable without a phone.
 */

/** Command encoder/decoder. Real implementation: `YuwellProtocol` (wraps ist.com.sdk.ProtocolTools). */
interface CgmProtocol {
    fun ack(): ByteArray
    fun setDateRequest(): ByteArray
    fun setDateOk(resp: ByteArray): Boolean
    fun setIdRequest(randomA: IntArray, randomB: IntArray): ByteArray
    /** @return kCipher (>= 0) or a negative value on failure. */
    fun setIdResponse(resp: ByteArray, randomA: IntArray): Int
    fun querySsnRequest(): ByteArray
    fun querySsnResponse(resp: ByteArray, kCipher: Int): String?
    fun setParamsRequest(k: Float, r: Float, kCipher: Int, authId: String): ByteArray
    fun setParamsOk(resp: ByteArray, kCipher: Int): Boolean
    fun initRequest(): ByteArray
    fun initOk(resp: ByteArray): Boolean
    fun lowPowerRequest(): ByteArray
    fun lowPowerOk(resp: ByteArray): Boolean
    fun checkIdRequest(randomB: IntArray): ByteArray
    fun checkIdOk(resp: ByteArray): Boolean
    fun resetRequest(): ByteArray
    fun pullRequest(fromId: Int, count: Int): ByteArray
    fun parsePush(bytes: ByteArray, kCipher: Int): RawPoint?
    /** @return null on decode error, empty list when the transmitter has nothing newer. */
    fun parseSeries(bytes: ByteArray, kCipher: Int): List<RawPoint>?
    fun unbindRequest(authId: String): ByteArray
    fun unbindOk(resp: ByteArray): Boolean
}

/** Algorithm wrapper. Real implementation: `YuwellAlgorithm` (wraps ist.com.sdk.AlgorithmTools, JNI). */
interface CgmAlgorithm {
    /** Decodes the 21-char SSN into K/R. Returns null when K <= 0 (guide: abort binding). */
    fun decodeSsn(ssn: String): SsnInfo?

    /** Incremental calculation for one new point. */
    fun incremental(point: RawPoint, sensor: Sensor, timeMs: Long): AlgoOutcome

    /** Full recalculation; [points] must be ids 0..n in order with no gaps. */
    fun full(points: List<RawPoint>, sensor: Sensor, startTimeMs: Long): AlgoOutcome

    fun version(): String
}

sealed class AlgoOutcome {
    data class Ok(val result: GlucoseResult) : AlgoOutcome()
    /** ERROR_ALGORITHM_DATA: the native cache is empty (e.g. after process restart) → run [CgmAlgorithm.full]. */
    object NeedsFull : AlgoOutcome()
    /** ERROR_DATA: inconsistent input arrays. */
    object DataError : AlgoOutcome()
    object Failed : AlgoOutcome()
}

/** Persistence. Real implementation: `SqliteSensorStore`. */
interface SensorStore {
    fun activeSensor(): Sensor?
    fun insertSensor(sensor: Sensor): Long
    fun updateSensor(sensor: Sensor)
    /** Highest stored raw glucoseId for the sensor, or -1. */
    fun maxRawId(sensorId: Long): Int
    fun insertRaw(sensorId: Long, point: RawPoint, timeMs: Long)
    /** Raw points 0..upToId (inclusive) ordered by id. */
    fun rawPoints(sensorId: Long, upToId: Int): List<RawPoint>
    fun saveResult(sensorId: Long, glucoseId: Int, result: GlucoseResult?)
    fun reading(sensorId: Long, glucoseId: Int): Reading?
}

/** Timers the session can arm. The host runs them on the session's serial executor. */
enum class SessionTimer { REQUEST_TIMEOUT, HANDSHAKE_TIMEOUT, PUSH_WATCHDOG }

/** Side effects. Every call into [CgmSession] must happen on one serial thread. */
interface SessionHost {
    fun nowMs(): Long
    /** Queue a write on the GATT link (normal priority; the link sends 0x35 ACKs itself). */
    fun send(bytes: ByteArray)
    fun schedule(timer: SessionTimer, delayMs: Long)
    fun cancel(timer: SessionTimer)
    /** Graceful disconnect; the link reports [CgmSession.onLinkDown] afterwards and the reconnect policy takes over. */
    fun requestDisconnect(reason: String)
    fun emit(event: CgmEvent)
    fun log(msg: String)
    fun random4(): IntArray
    fun newAuthId(): String
}
