package com.gluone.sdk.core

/**
 * Pure-Kotlin model for the Yuwell AT5 (CT5) CGM.
 * Nothing in the `core` package may import android.* — it is compiled and unit-tested on a plain JVM.
 */

/** Command opcodes (first byte of every request / response). SDK guide §3.4. */
object Op {
    const val VERSION: Byte = 0x01
    const val SET_DATE: Byte = 0x03
    const val CHECK: Byte = 0x05
    const val INIT: Byte = 0x06
    const val UNBIND: Byte = 0x0A
    const val LOW_POWER: Byte = 0x0F
    const val RESET: Byte = 0x11
    const val SET_ID: Byte = 0x30
    const val CHECK_ID: Byte = 0x31
    const val PUSH: Byte = 0x35
    const val PULL: Byte = 0x37
    const val SET_PARAMS: Byte = 0x38
    const val QUERY_SSN: Byte = 0x3F

    fun name(op: Byte): String = when (op) {
        VERSION -> "VERSION"; SET_DATE -> "SET_DATE"; CHECK -> "CHECK"; INIT -> "INIT"
        UNBIND -> "UNBIND"; LOW_POWER -> "LOW_POWER"; RESET -> "RESET"; SET_ID -> "SET_ID"
        CHECK_ID -> "CHECK_ID"; PUSH -> "PUSH"; PULL -> "PULL"; SET_PARAMS -> "SET_PARAMS"
        QUERY_SSN -> "QUERY_SSN"; else -> "0x%02X".format(op)
    }
}

/** One raw sensor sample as decoded by the SDK (0x35 push or one element of a 0x37 series). */
class RawPoint(
    val glucoseId: Int,
    val iw: Float,
    val ib: Float,
    val t: Float,
    val bytes: ByteArray,
) {
    override fun toString() = "RawPoint(id=$glucoseId, iw=$iw, ib=$ib, T=$t)"
}

/** Result of [CgmAlgorithm.decodeSsn]. */
data class SsnInfo(val ssn: String, val k: Float, val r: Float)

/** SDK error ids (CurrentGlucose.errorCode). */
object ErrorId {
    const val NONE = 0
    const val DATA = 1
    const val ALGORITHM_DATA = 2
    const val COMPLETE_INIT = 4
    const val COMPLETE_END = 5
    const val NOISE = 11
    const val SENSITIVITY_ATTENUATION = 12
    const val TAKE_OFF = 13
    const val BREAKAGE = 14
    const val TOUCH = 15
    const val FLOODING_WATER = 16
    const val CURRENT_SMALL = 103

    /** Errors after which the guide says the sensor must be ended. */
    fun requiresEnd(id: Int) = id == NOISE || id == SENSITIVITY_ATTENUATION || id == BREAKAGE || id == COMPLETE_END
}

/** SDK trend ids. 10 = no trend (warm-up / error). */
object TrendId {
    const val RISE_FAST = 2
    const val RISE = 1
    const val STEADY = 0
    const val FALL = -1
    const val FALL_FAST = -2
    const val FALL_FAST_LOW = -3
    const val NONE = 10
}

/** Output of the Yuwell algorithm for one point. */
data class GlucoseResult(
    val mgdl: Int,
    val trend: Int,
    val errorCode: Int,
    val countdownDays: Int,
    val countdownHours: Int,
    val countdownMinutes: Int,
)

/** A bound (or previously bound) sensor. Everything needed to reconnect/unbind is persisted here. */
data class Sensor(
    val id: Long,
    /** Advertised name, e.g. "Anytime5221041971". */
    val name: String,
    val address: String,
    val bindTimeMs: Long,
    /** "g-sequence" sent with Set Identity; required for every reconnect (0x31). */
    val randomB: List<Int>,
    /** Key returned by Set Identity (0x30). */
    val kCipher: Int,
    /** 4-digit id written with Set Parameters (0x38); required to unbind (0x0A). */
    val authId: String,
    val ssn: String,
    val k: Float,
    val r: Float,
    val initNumber: Int,
    val endNumber: Int,
    val endTimeMs: Long? = null,
    val endReason: String? = null,
    val ssnVerifiedAtMs: Long? = null,
) {
    val isActive: Boolean get() = endTimeMs == null

    /** SDK guide §3.4.2: time = bindTime + (glucoseId + 1) × 3 min. */
    fun timeOf(glucoseId: Int): Long = bindTimeMs + (glucoseId + 1L) * POINT_INTERVAL_MS

    val warmupEndMs: Long get() = bindTimeMs + initNumber * POINT_INTERVAL_MS
    val expiresMs: Long get() = bindTimeMs + endNumber * POINT_INTERVAL_MS

    companion object {
        const val POINT_INTERVAL_MS = 3 * 60 * 1000L
    }
}

/** One stored reading (raw + computed). `mgdl == null` while warming up or on sensor error. */
data class Reading(
    val sensorId: Long,
    val glucoseId: Int,
    val timeMs: Long,
    val mgdl: Int?,
    val trend: Int,
    val errorCode: Int,
)

/** Engine-level connection state, surfaced to Flutter. */
enum class LinkState {
    NO_SENSOR,
    BLUETOOTH_OFF,
    PERMISSION_MISSING,
    SEARCHING,
    CONNECTING,
    HANDSHAKE,
    SYNCING,
    CONNECTED,
    DISCONNECTED,
}

/** Events emitted by the session/engine. The platform layer maps them to channel messages. */
sealed class CgmEvent {
    data class State(val state: LinkState, val detail: String? = null) : CgmEvent()
    data class NewReading(val reading: Reading, val live: Boolean) : CgmEvent()
    data class Backfilled(val fromId: Int, val toId: Int) : CgmEvent()
    data class PairingStep(val step: String) : CgmEvent()
    data class PairingFailed(val code: String, val detail: String? = null) : CgmEvent()
    data class Bound(val sensor: Sensor) : CgmEvent()
    data class SsnVerificationRequired(val sensorId: Long, val ssn: String, val name: String) : CgmEvent()
    data class SensorEnded(val sensorId: Long, val reason: String) : CgmEvent()
    data class SensorWarning(val errorCode: Int) : CgmEvent()
}
