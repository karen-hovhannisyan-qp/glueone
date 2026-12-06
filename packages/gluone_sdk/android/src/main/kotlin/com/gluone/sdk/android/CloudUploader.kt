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
 * `configureCloud`; without them nothing is sent.
 *
 * Progress is kept per sensor ("last uploaded glucoseId"), so uploads resume after network errors, restarts
 * and backfills. Only readings with a computed result (or a sensor error) are sent.
 */
class CloudUploader(context: Context, private val store: SqliteSensorStore, private val log: CgmLog) {
    private val prefs = context.getSharedPreferences("gluone_sdk_cloud", Context.MODE_PRIVATE)
    private val executor = Executors.newSingleThreadScheduledExecutor { r -> Thread(r, "cgm-cloud").apply { isDaemon = true } }
    @Volatile private var pending: ScheduledFuture<*>? = null

    val isConfigured: Boolean get() = !prefs.getString(KEY_URL, null).isNullOrEmpty() && !prefs.getString(KEY_TOKEN, null).isNullOrEmpty()

    fun configure(baseUrl: String?, token: String?) {
        prefs.edit().apply {
            if (baseUrl.isNullOrEmpty() || token.isNullOrEmpty()) {
                remove(KEY_URL); remove(KEY_TOKEN)
            } else {
                putString(KEY_URL, baseUrl.trimEnd('/')); putString(KEY_TOKEN, token)
            }
        }.apply()
    }

    /** After a new reading or backfill: upload in a few seconds (batches bursts of readings). */
    fun schedule(sensor: Sensor, delayMs: Long = 5_000L) {
        if (!isConfigured) return
        pending?.cancel(false)
        pending = executor.schedule({ uploadAll(sensor) }, delayMs, TimeUnit.MILLISECONDS)
    }

    private fun uploadAll(sensor: Sensor) {
        val base = prefs.getString(KEY_URL, null) ?: return
        val token = prefs.getString(KEY_TOKEN, null) ?: return
        val serial = sensor.name.removePrefix("Anytime")
        if (!Regex("^[0-9]{10}$").matches(serial)) return
        val progressKey = "last_$serial"
        var guard = 0
        while (guard++ < 20) {
            val after = prefs.getInt(progressKey, -1)
            val batch = store.readingsAfter(sensor.id, after, BATCH)
            if (batch.isEmpty()) return
            val body = buildString {
                append("{\"sensorSerial\":\"").append(serial).append("\",\"readings\":[")
                batch.forEachIndexed { i, r ->
                    if (i > 0) append(',')
                    append("{\"id\":").append(r.glucoseId).append(",\"t\":").append(r.timeMs)
                    append(",\"mgdl\":").append(r.mgdl?.toString() ?: "null")
                    append(",\"trend\":").append(r.trend).append(",\"error\":").append(r.errorCode).append('}')
                }
                append("]}")
            }
            val code = post("$base/v1/sync/readings", token, body)
            when {
                code in 200..299 -> prefs.edit().putInt(progressKey, batch.last().glucoseId).apply()
                code == 401 -> {
                    log.w("cloud", "upload rejected: signed out on the server; stopping uploads until the app signs in again")
                    configure(null, null)
                    return
                }
                else -> {
                    log.w("cloud", "upload failed ($code); will retry with the next reading")
                    return
                }
            }
        }
    }

    private fun post(url: String, token: String, body: String): Int = try {
        val c = URL(url).openConnection() as HttpURLConnection
        c.requestMethod = "POST"
        c.connectTimeout = 15_000
        c.readTimeout = 20_000
        c.doOutput = true
        c.setRequestProperty("Content-Type", "application/json")
        c.setRequestProperty("Authorization", "Bearer $token")
        c.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
        val code = c.responseCode
        (if (code < 400) c.inputStream else c.errorStream)?.close()
        c.disconnect()
        code
    } catch (e: Exception) {
        -1
    }

    companion object {
        private const val KEY_URL = "base_url"
        private const val KEY_TOKEN = "token"
        private const val BATCH = 2000
    }
}
