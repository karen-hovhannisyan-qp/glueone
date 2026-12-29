package com.gluone.sdk.android

import android.content.Context
import com.gluone.sdk.core.Sensor
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * Uploads readings to the Glu-One server from the native engine, so family followers get readings and alerts
 * even when the Flutter UI isn't running. The app sets the server address and session token with
 * `configureCloud`; without them nothing is sent. The decisions are in [UploadQueue].
 */
class CloudUploader(context: Context, private val store: SqliteSensorStore, private val log: CgmLog) {
    private val prefs = context.getSharedPreferences("gluone_sdk_cloud", Context.MODE_PRIVATE)
    private val executor = Executors.newSingleThreadScheduledExecutor { r -> Thread(r, "cgm-cloud").apply { isDaemon = true } }
    @Volatile private var pending: ScheduledFuture<*>? = null

    private val uploads = UploadQueue(
        state = object : UploadState {
            override fun text(key: String): String? = prefs.getString(key, null)
            override fun number(key: String): Int? = if (prefs.contains(key)) prefs.getInt(key, 0) else null
            override fun put(key: String, value: String?) = prefs.edit().putString(key, value).apply()
            override fun put(key: String, value: Int) = prefs.edit().putInt(key, value).apply()
        },
        readingsAfter = { sensorId, afterId, limit -> store.readingsAfter(sensorId, afterId, limit) },
        post = ::postReadings,
        warn = { log.w("cloud", it) },
    )

    val isConfigured: Boolean get() = uploads.isConfigured

    /** [paused]: consent to storing health data is withdrawn. Null keeps the current state. */
    fun configure(baseUrl: String?, token: String?, userId: String?, paused: Boolean?) {
        uploads.configure(baseUrl, token, userId, paused)
        catchUp()
    }

    fun pause(paused: Boolean) {
        uploads.pause(paused)
        catchUp()
    }

    /** After a new reading or backfill: upload in a few seconds (batches bursts of readings). */
    fun schedule(sensor: Sensor, delayMs: Long = 5_000L) {
        if (!uploads.add(sensor.id, sensor.name)) return
        run(delayMs)
    }

    /** Sends what is still waiting, also when no sensor is running that would trigger the next upload. */
    private fun catchUp() {
        if (uploads.hasWork) run(1_000L)
    }

    private fun run(delayMs: Long) {
        pending?.cancel(false)
        pending = executor.schedule({ uploads.run() }, delayMs, TimeUnit.MILLISECONDS)
    }
}

/** What the server's answer means for the uploads. */
internal enum class UploadOutcome {
    STORED, SIGNED_OUT, CONSENT_WITHDRAWN, REFUSED, RETRY;

    companion object {
        private val WITHDRAWN = Regex("\"error\"\\s*:\\s*\"consent_withdrawn\"")

        /** Only our server's own code stops the uploads: a public Wi-Fi's sign-in page can answer 403 as well. */
        fun of(status: Int, body: String) = when {
            status in 200..299 -> STORED
            status == 401 -> SIGNED_OUT
            status == 400 -> REFUSED // a reading the server never accepts
            status == 403 && WITHDRAWN.containsMatchIn(body) -> CONSENT_WITHDRAWN
            else -> RETRY
        }
    }
}

/** [status] is -1 when the server couldn't be reached. */
internal data class UploadReply(val status: Int, val outcome: UploadOutcome)

internal fun postReadings(url: String, token: String, body: String): UploadReply = try {
    val c = URL(url).openConnection() as HttpURLConnection
    c.requestMethod = "POST"
    c.connectTimeout = 15_000
    c.readTimeout = 20_000
    c.doOutput = true
    c.setRequestProperty("Content-Type", "application/json")
    c.setRequestProperty("Authorization", "Bearer $token")
    c.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
    val status = c.responseCode
    val error = if (status < 400) {
        c.inputStream?.close()
        ""
    } else {
        // Our errors are short; never read a whole foreign page.
        c.errorStream?.bufferedReader()?.use { r -> CharArray(2048).let { b -> String(b, 0, maxOf(0, r.read(b))) } }.orEmpty()
    }
    c.disconnect()
    UploadReply(status, UploadOutcome.of(status, error))
} catch (e: Exception) {
    UploadReply(-1, UploadOutcome.RETRY)
}
