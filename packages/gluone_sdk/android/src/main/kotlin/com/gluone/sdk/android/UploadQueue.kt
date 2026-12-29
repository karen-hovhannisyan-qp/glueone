package com.gluone.sdk.android

import com.gluone.sdk.core.Reading

/** Small persistent key-value store, so the state survives restarts of the background service. */
internal interface UploadState {
    fun text(key: String): String?
    fun number(key: String): Int?
    fun put(key: String, value: String?)
    fun put(key: String, value: Int)
}

/**
 * What to upload, and when not to.
 *
 * Progress is kept per sensor ("last uploaded glucoseId"), so uploads resume after network errors, restarts and
 * backfills. Only readings with a computed result (or a sensor error) are sent. A sensor stays on the waiting list until
 * all its readings are stored, also when it has ended in the meantime. The sensor with the newest reading goes first, so
 * family alerts never wait for an older one. If the server refuses a sensor's readings as invalid it leaves the list until
 * its next reading.
 *
 * Paused: consent to storing health data is withdrawn. No reading is sent; each new reading only makes the phone ask the
 * server, with an empty upload, whether consent has been given again. So uploads and family alerts come back by
 * themselves when that happens on another phone.
 */
internal class UploadQueue(
    private val state: UploadState,
    private val readingsAfter: (sensorId: Long, afterId: Int, limit: Int) -> List<Reading>,
    private val post: (url: String, token: String, body: String) -> UploadReply,
    private val warn: (String) -> Unit,
) {
    private val lock = Any()
    /** Counts changes made by the app, so that a late answer from the server doesn't undo a newer decision. */
    private var generation = 0
    /** Counts the calls of [add] per entry, so that a reading that arrives during its upload isn't forgotten. */
    private val added = HashMap<String, Int>()

    val isConfigured: Boolean get() = !state.text(KEY_URL).isNullOrEmpty() && !state.text(KEY_TOKEN).isNullOrEmpty()
    val isPaused: Boolean get() = state.number(KEY_PAUSED) == 1
    val hasWork: Boolean get() = isConfigured && !isPaused && waiting().isNotEmpty()

    /** [userId] owns what is waiting: it stays when the same person signs in again, and never goes to somebody else. */
    fun configure(baseUrl: String?, token: String?, userId: String?, paused: Boolean?) = synchronized(lock) {
        generation++
        val on = !baseUrl.isNullOrEmpty() && !token.isNullOrEmpty()
        if (on) {
            val owner = state.text(KEY_USER)
            val same = if (userId.isNullOrEmpty() || owner == null) token == state.text(KEY_TOKEN) else userId == owner
            if (!same) state.put(KEY_WAITING, null)
            if (!userId.isNullOrEmpty()) state.put(KEY_USER, userId) else if (!same) state.put(KEY_USER, null)
        }
        state.put(KEY_URL, if (on) baseUrl!!.trimEnd('/') else null)
        state.put(KEY_TOKEN, if (on) token else null)
        if (!on) state.put(KEY_PAUSED, 0) else if (paused != null) state.put(KEY_PAUSED, if (paused) 1 else 0)
    }

    fun pause(paused: Boolean) = synchronized(lock) {
        generation++
        state.put(KEY_PAUSED, if (paused) 1 else 0)
    }

    /** False when nothing can be uploaded (not signed in, or not a real sensor). */
    fun add(sensorId: Long, name: String): Boolean = synchronized(lock) {
        val serial = name.removePrefix("Anytime")
        if (!isConfigured || !SERIAL.matches(serial)) return false
        val entry = "$sensorId:$serial"
        val all = waiting()
        if (all.firstOrNull() != entry) state.put(KEY_WAITING, (listOf(entry) + (all - entry)).joinToString("\n"))
        added.merge(entry, 1, Int::plus)
        true
    }

    fun run() {
        val started = synchronized(lock) { generation }
        for (entry in waiting()) {
            val sensorId = entry.substringBefore(':').toLong()
            val serial = entry.substringAfter(':')
            if (isPaused && !consentGivenAgain(serial, started)) return
            val before = synchronized(lock) { added[entry] }
            val outcome = uploadAll(sensorId, serial, started)
            if (outcome != UploadOutcome.STORED && outcome != UploadOutcome.REFUSED) return
            change(started) { if (added[entry] == before) state.put(KEY_WAITING, (waiting() - entry).joinToString("\n")) }
        }
    }

    private fun waiting(): List<String> = state.text(KEY_WAITING).orEmpty().split('\n').filter { it.isNotEmpty() }

    /** Still current: the app hasn't changed anything since this run started. */
    private fun change(started: Int, fn: () -> Unit): Boolean = synchronized(lock) {
        (generation == started).also { if (it) fn() }
    }

    private fun consentGivenAgain(serial: String, started: Int): Boolean =
        send(serial, emptyList(), started) == UploadOutcome.STORED && change(started) { state.put(KEY_PAUSED, 0) }

    /** STORED when every reading of the sensor is on the server. */
    private fun uploadAll(sensorId: Long, serial: String, started: Int): UploadOutcome {
        val progressKey = "last_$serial"
        repeat(20) {
            val batch = readingsAfter(sensorId, state.number(progressKey) ?: -1, BATCH)
            if (batch.isEmpty()) return UploadOutcome.STORED
            val outcome = send(serial, batch, started)
            if (outcome != UploadOutcome.STORED) return outcome
            state.put(progressKey, batch.last().glucoseId)
        }
        return UploadOutcome.RETRY
    }

    private fun send(serial: String, readings: List<Reading>, started: Int): UploadOutcome {
        val (base, token) = synchronized(lock) {
            if (generation != started) return UploadOutcome.RETRY
            (state.text(KEY_URL) ?: return UploadOutcome.RETRY) to (state.text(KEY_TOKEN) ?: return UploadOutcome.RETRY)
        }
        val body = buildString {
            append("{\"sensorSerial\":\"").append(serial).append("\",\"readings\":[")
            readings.forEachIndexed { i, r ->
                if (i > 0) append(',')
                append("{\"id\":").append(r.glucoseId).append(",\"t\":").append(r.timeMs)
                append(",\"mgdl\":").append(r.mgdl?.toString() ?: "null")
                append(",\"trend\":").append(r.trend).append(",\"error\":").append(r.errorCode).append('}')
            }
            append("]}")
        }
        val reply = post("$base/v1/sync/readings", token, body)
        when (reply.outcome) {
            UploadOutcome.STORED -> {}
            UploadOutcome.SIGNED_OUT -> {
                warn("upload rejected: signed out on the server; stopping uploads until the app signs in again")
                change(started) { configure(null, null, null, null) }
            }
            UploadOutcome.CONSENT_WITHDRAWN -> change(started) {
                if (!isPaused) warn("upload rejected: consent to health data withdrawn; pausing until it is given again")
                state.put(KEY_PAUSED, 1)
            }
            UploadOutcome.REFUSED, UploadOutcome.RETRY -> warn("upload failed (${reply.status}); will retry with the next reading")
        }
        return reply.outcome
    }

    private companion object {
        const val KEY_URL = "base_url"
        const val KEY_TOKEN = "token"
        const val KEY_USER = "user"
        const val KEY_PAUSED = "paused"
        const val KEY_WAITING = "waiting"
        const val BATCH = 2000
        val SERIAL = Regex("^[0-9]{10}$")
    }
}
