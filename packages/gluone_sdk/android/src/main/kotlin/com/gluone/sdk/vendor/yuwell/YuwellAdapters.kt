package com.gluone.sdk.vendor.yuwell

import com.gluone.sdk.core.AlgoOutcome
import com.gluone.sdk.core.CgmAlgorithm
import com.gluone.sdk.core.CgmProtocol
import com.gluone.sdk.core.ErrorId
import com.gluone.sdk.core.GlucoseResult
import com.gluone.sdk.core.RawPoint
import com.gluone.sdk.core.Sensor
import com.gluone.sdk.core.SsnInfo
import com.gluone.sdk.core.TrendId
import ist.com.sdk.AlgorithmTools
import ist.com.sdk.CurrentGlucose
import ist.com.sdk.EDevice
import ist.com.sdk.HistoryData
import ist.com.sdk.LatestData
import ist.com.sdk.ProtocolTools

/** Thin wrapper over the Yuwell `ProtocolTools` (pure Java, part of sdk-Iraq-release.aar). */
class YuwellProtocol : CgmProtocol {
    private val tools = ProtocolTools()

    override fun ack(): ByteArray = tools.push_response_notification()
    override fun setDateRequest(): ByteArray = tools.setDate_request()
    override fun setDateOk(resp: ByteArray): Boolean = safe(false) { tools.setDate_response(resp) }
    override fun setIdRequest(randomA: IntArray, randomB: IntArray): ByteArray = tools.setID_request(randomA, randomB)
    override fun setIdResponse(resp: ByteArray, randomA: IntArray): Int = safe(-1) { tools.setID_response(resp, randomA) }
    override fun querySsnRequest(): ByteArray = tools.querySSN_request()
    override fun querySsnResponse(resp: ByteArray, kCipher: Int): String? = safe(null) { tools.querySSN_response(resp, kCipher) }
    override fun setParamsRequest(k: Float, r: Float, kCipher: Int, authId: String): ByteArray =
        tools.setParameters_request(k, r, kCipher, authId)
    override fun setParamsOk(resp: ByteArray, kCipher: Int): Boolean =
        safe(false) { tools.setParameters_response(resp, kCipher) != null }
    override fun initRequest(): ByteArray = tools.init_request()
    override fun initOk(resp: ByteArray): Boolean = safe(false) { tools.init_response(resp) }
    override fun lowPowerRequest(): ByteArray = tools.lowPower_request()
    override fun lowPowerOk(resp: ByteArray): Boolean = safe(false) { tools.lowPower_response(resp) }
    override fun checkIdRequest(randomB: IntArray): ByteArray = tools.checkID_request(randomB)
    override fun checkIdOk(resp: ByteArray): Boolean = safe(false) { tools.checkID_response(resp) }
    override fun resetRequest(): ByteArray = tools.reset_request()
    override fun pullRequest(fromId: Int, count: Int): ByteArray = tools.pullGlucose_series_request(fromId, count)

    override fun parsePush(bytes: ByteArray, kCipher: Int): RawPoint? = safe(null) {
        tools.getCurrentGlucoseCT5ByVoltage(bytes, kCipher)?.let(::toRaw)
    }

    override fun parseSeries(bytes: ByteArray, kCipher: Int): List<RawPoint>? = safe(null) {
        tools.getCurrentGlucose_series_CT5ByVoltage(bytes, kCipher)?.map(::toRaw)
    }

    override fun unbindRequest(authId: String): ByteArray = tools.unBind_request(authId)
    override fun unbindOk(resp: ByteArray): Boolean = safe(false) { tools.unBind_response(resp) }

    /** Advertisement check used by the scanner. */
    fun verifyAdvert(scanRecord: ByteArray?): Advert? = safe(null) {
        if (scanRecord == null) return@safe null
        val v = tools.verify(scanRecord) ?: return@safe null
        val name = v.name ?: return@safe null
        Advert(name, v.isBound, v.category)
    }

    data class Advert(val name: String, val isBound: Boolean, val category: String?)

    private fun toRaw(g: ProtocolTools.Glucose) = RawPoint(g.id, g.iw, g.ib, g.t, g.bytes ?: ByteArray(0))

    private inline fun <T> safe(fallback: T, block: () -> T): T = try {
        block()
    } catch (t: Throwable) {
        fallback
    }

    companion object {
        val device: EDevice get() = EDevice.DEVICEANY
        val serviceUuid: String get() = device.geteGattMessage().getUUID_SERVICE()
        val writeUuid: String get() = device.geteGattMessage().getUUID_WRITE()
        val readUuid: String get() = device.geteGattMessage().getUUID_READ()
    }
}

/** Wrapper over the Yuwell JNI algorithm (`libalgorithm-jni-Iraq-AT5.so`). */
class YuwellAlgorithm : CgmAlgorithm {
    private val tools: AlgorithmTools get() = AlgorithmTools.getInstance()

    override fun decodeSsn(ssn: String): SsnInfo? = try {
        val d = tools.decodeCT(ssn.toCharArray())
        if (d != null && d.k > 0f) SsnInfo(ssn, d.k, d.r) else null
    } catch (t: Throwable) {
        null
    }

    override fun incremental(point: RawPoint, sensor: Sensor, timeMs: Long): AlgoOutcome = try {
        val data = LatestData(point.glucoseId, point.iw, point.ib, point.t, sensor.k, sensor.r, timeMs, sensor.name)
        map(tools.algorithmLatestGlucose(data))
    } catch (t: Throwable) {
        AlgoOutcome.Failed
    }

    override fun full(points: List<RawPoint>, sensor: Sensor, startTimeMs: Long): AlgoOutcome = try {
        val last = points.last()
        val data = HistoryData()
        data.glucoseId = last.glucoseId
        data.iws = FloatArray(points.size) { points[it].iw }
        data.ibs = FloatArray(points.size) { points[it].ib }
        data.ts = FloatArray(points.size) { points[it].t }
        data.k0 = sensor.k
        data.r = sensor.r
        data.startTimeMillis = startTimeMs
        data.setTransmitterName(sensor.name)
        val out = map(tools.algorithmGlucose(data))
        // A second ALGORITHM_DATA from the full path is a real data problem, not a cache miss.
        if (out is AlgoOutcome.NeedsFull) AlgoOutcome.DataError else out
    } catch (t: Throwable) {
        AlgoOutcome.Failed
    }

    override fun version(): String = try {
        tools.version?.version ?: "unknown"
    } catch (t: Throwable) {
        "unknown"
    }

    private fun map(c: CurrentGlucose?): AlgoOutcome {
        if (c == null) return AlgoOutcome.Failed
        val err = c.errorCode?.errorId ?: ErrorId.NONE
        return when (err) {
            ErrorId.ALGORITHM_DATA -> AlgoOutcome.NeedsFull
            ErrorId.DATA -> AlgoOutcome.DataError
            else -> AlgoOutcome.Ok(
                GlucoseResult(
                    mgdl = c.gluMG,
                    trend = c.trend?.trendId ?: TrendId.NONE,
                    errorCode = err,
                    countdownDays = c.countdownDays,
                    countdownHours = c.countdownHours,
                    countdownMinutes = c.countdownMinutes,
                ),
            )
        }
    }
}
