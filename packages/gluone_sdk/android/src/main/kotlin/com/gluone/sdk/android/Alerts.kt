package com.gluone.sdk.android

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.SharedPreferences
import android.media.AudioAttributes
import android.net.Uri
import com.gluone.sdk.core.ErrorId
import com.gluone.sdk.core.Reading
import com.gluone.sdk.core.TrendId
import org.json.JSONObject
import kotlin.math.roundToInt

/**
 * User-configurable alert settings, pushed from Flutter via `setAlertConfig`. Notification texts are passed in
 * by Flutter too, so native notifications follow the in-app language (English / Arabic / Kurdish).
 */
class AlertConfig(private val prefs: SharedPreferences) {
    val enabled get() = prefs.getBoolean("alerts_enabled", true)
    val lowMgdl get() = prefs.getInt("low_mgdl", 70) // SDK guide §4.3.2: 3.9 mmol/L
    val highMgdl get() = prefs.getInt("high_mgdl", 200) // SDK guide §4.3.1: 11.1 mmol/L
    val urgentLowMgdl get() = prefs.getInt("urgent_low_mgdl", 55)
    val signalLossMinutes get() = prefs.getInt("signal_loss_minutes", 20)
    val unitMmol get() = prefs.getString("unit", "mgdl") == "mmol"

    fun text(key: String, fallback: String): String =
        try {
            JSONObject(prefs.getString("strings", "{}") ?: "{}").optString(key, fallback).ifEmpty { fallback }
        } catch (_: Throwable) {
            fallback
        }

    fun update(map: Map<*, *>) {
        val e = prefs.edit()
        (map["enabled"] as? Boolean)?.let { e.putBoolean("alerts_enabled", it) }
        (map["lowMgdl"] as? Number)?.let { e.putInt("low_mgdl", it.toInt()) }
        (map["highMgdl"] as? Number)?.let { e.putInt("high_mgdl", it.toInt()) }
        (map["urgentLowMgdl"] as? Number)?.let { e.putInt("urgent_low_mgdl", it.toInt()) }
        (map["signalLossMinutes"] as? Number)?.let { e.putInt("signal_loss_minutes", it.toInt()) }
        (map["unit"] as? String)?.let { e.putString("unit", it) }
        (map["strings"] as? Map<*, *>)?.let { s -> e.putString("strings", JSONObject(s.mapKeys { it.key.toString() }).toString()) }
        e.apply()
    }

    fun format(mgdl: Int): String =
        if (unitMmol) "%.1f %s".format(mgdl / 18f, text("unit_mmol", "mmol/L")) else "$mgdl ${text("unit_mgdl", "mg/dL")}"
}

object Notifications {
    const val CHANNEL_STATUS = "cgm_status"
    const val CHANNEL_ALERTS = "cgm_alerts"
    const val CHANNEL_URGENT = "cgm_urgent"
    const val ID_STATUS = 1001
    const val ID_LOW = 2001
    const val ID_HIGH = 2002
    const val ID_URGENT = 2003
    const val ID_SIGNAL = 2004
    const val ID_SENSOR = 2005

    fun ensureChannels(ctx: Context, cfg: AlertConfig) {
        val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
        val audio = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_STATUS, cfg.text("channel_status", "Sensor status"), NotificationManager.IMPORTANCE_LOW).apply {
                setShowBadge(false)
            },
        )
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_ALERTS, cfg.text("channel_alerts", "Glucose alerts"), NotificationManager.IMPORTANCE_HIGH).apply {
                rawSound(ctx, "cgm_medium_alarm")?.let { setSound(it, audio) }
                enableVibration(true)
            },
        )
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_URGENT, cfg.text("channel_urgent", "Urgent low glucose"), NotificationManager.IMPORTANCE_HIGH).apply {
                rawSound(ctx, "cgm_high_alarm")?.let { setSound(it, audio) }
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 600, 300, 600, 300, 600)
                setBypassDnd(true) // only honoured if the user grants DND access
            },
        )
    }

    private fun rawSound(ctx: Context, name: String): Uri? {
        val id = ctx.resources.getIdentifier(name, "raw", ctx.packageName)
        return if (id != 0) Uri.parse("android.resource://${ctx.packageName}/$id") else null
    }

    fun openAppIntent(ctx: Context): PendingIntent? {
        val launch = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName) ?: return null
        return PendingIntent.getActivity(ctx, 0, launch, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    fun smallIcon(ctx: Context): Int {
        val id = ctx.resources.getIdentifier("ic_stat_glucose", "drawable", ctx.packageName)
        return if (id != 0) id else ctx.applicationInfo.icon
    }

    fun status(ctx: Context, title: String, text: String): Notification =
        Notification.Builder(ctx, CHANNEL_STATUS)
            .setSmallIcon(smallIcon(ctx))
            .setContentTitle(title)
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setCategory(Notification.CATEGORY_STATUS)
            .setContentIntent(openAppIntent(ctx))
            .build()

    fun alert(ctx: Context, channel: String, title: String, text: String, colorArgb: Int): Notification =
        Notification.Builder(ctx, channel)
            .setSmallIcon(smallIcon(ctx))
            .setContentTitle(title)
            .setContentText(text)
            .setColor(colorArgb)
            .setAutoCancel(true)
            .setCategory(Notification.CATEGORY_ALARM)
            .setContentIntent(openAppIntent(ctx))
            .build()
}

/**
 * Glucose alerts (SDK guide §4.3: high 11.1 mmol/L / 200 mg/dL, low 3.9 mmol/L / 70 mg/dL, plus error states).
 * Runs natively so it works with the app closed. Re-alerts every 30 min (urgent low every 5 min) while the
 * condition persists; clears when glucose returns to range.
 */
class AlertManager(private val ctx: Context, private val log: CgmLog) {
    val config = AlertConfig(ctx.getSharedPreferences("gluone_sdk_prefs", Context.MODE_PRIVATE))
    private val nm get() = ctx.getSystemService(NotificationManager::class.java)
    private val lastFired = mutableMapOf<Int, Long>()

    fun onLiveReading(r: Reading) {
        nm?.cancel(Notifications.ID_SIGNAL)
        val mg = r.mgdl ?: return
        if (!config.enabled) return
        val now = System.currentTimeMillis()
        if (now - r.timeMs > 15 * 60_000L) return // stale (back-filled) value: don't alarm
        when {
            mg <= config.urgentLowMgdl -> fire(
                Notifications.ID_URGENT, Notifications.CHANNEL_URGENT, 5 * 60_000L,
                config.text("alert_urgent_low_title", "Urgent low glucose"),
                "${config.format(mg)} ${arrow(r.trend)} · ${config.text("alert_urgent_low_body", "Take fast-acting sugar now.")}",
                COLOR_LOW,
            )
            mg < config.lowMgdl -> fire(
                Notifications.ID_LOW, Notifications.CHANNEL_ALERTS, 30 * 60_000L,
                config.text("alert_low_title", "Low glucose"),
                "${config.format(mg)} ${arrow(r.trend)} · ${config.text("alert_low_body", "Below your low limit.")}",
                COLOR_LOW,
            )
            mg > config.highMgdl -> fire(
                Notifications.ID_HIGH, Notifications.CHANNEL_ALERTS, 30 * 60_000L,
                config.text("alert_high_title", "High glucose"),
                "${config.format(mg)} ${arrow(r.trend)} · ${config.text("alert_high_body", "Above your high limit.")}",
                COLOR_HIGH,
            )
            else -> {
                listOf(Notifications.ID_URGENT, Notifications.ID_LOW, Notifications.ID_HIGH).forEach {
                    nm?.cancel(it)
                    lastFired.remove(it)
                }
            }
        }
    }

    fun checkSignalLoss(lastReadingMs: Long?, sensorActive: Boolean, warmupEndMs: Long?) {
        if (!sensorActive || !config.enabled) return
        val now = System.currentTimeMillis()
        if (warmupEndMs != null && now < warmupEndMs) return
        val last = lastReadingMs ?: return
        val minutes = ((now - last) / 60_000L).toInt()
        if (minutes >= config.signalLossMinutes) {
            fire(
                Notifications.ID_SIGNAL, Notifications.CHANNEL_ALERTS, 60 * 60_000L,
                config.text("alert_signal_title", "Signal lost"),
                config.text("alert_signal_body", "No glucose data for {m} min. Keep your phone within 6 m of the sensor.")
                    .replace("{m}", minutes.toString()),
                COLOR_INFO,
            )
        }
    }

    fun onSensorWarning(errorCode: Int) {
        if (!config.enabled) return
        val key = when (errorCode) {
            ErrorId.TAKE_OFF -> "sensor_err_take_off"
            ErrorId.TOUCH -> "sensor_err_touch"
            ErrorId.CURRENT_SMALL -> "sensor_err_current_small"
            ErrorId.FLOODING_WATER -> "sensor_err_water"
            ErrorId.NOISE -> "sensor_err_noise"
            ErrorId.SENSITIVITY_ATTENUATION -> "sensor_err_sensitivity"
            ErrorId.BREAKAGE -> "sensor_err_breakage"
            else -> return
        }
        val fallback = when (errorCode) {
            ErrorId.TAKE_OFF, ErrorId.TOUCH, ErrorId.CURRENT_SMALL -> "Check that the sensor is attached properly."
            ErrorId.FLOODING_WATER -> "Moisture detected. Readings resume when the sensor dries."
            else -> "Sensor problem detected. You may need to replace the sensor."
        }
        fire(Notifications.ID_SENSOR, Notifications.CHANNEL_ALERTS, 60 * 60_000L,
            config.text("sensor_err_title", "Sensor needs attention"), config.text(key, fallback), COLOR_INFO)
    }

    fun onSensorEnded(reason: String) {
        val body = when (reason) {
            "expired" -> config.text("sensor_end_expired", "Your sensor session has ended. Apply a new sensor.")
            "transmitter_reset" -> config.text("sensor_end_reset", "The sensor was reset and can no longer be used.")
            else -> config.text("sensor_end_user", "Sensor session ended.")
        }
        nm?.notify(Notifications.ID_SENSOR,
            Notifications.alert(ctx, Notifications.CHANNEL_ALERTS, config.text("sensor_end_title", "Sensor ended"), body, COLOR_INFO))
    }

    private fun fire(id: Int, channel: String, repeatMs: Long, title: String, text: String, color: Int) {
        val now = System.currentTimeMillis()
        val last = lastFired[id]
        if (last != null && now - last < repeatMs) return
        lastFired[id] = now
        log.d("alerts", "fire $title: $text")
        try {
            nm?.notify(id, Notifications.alert(ctx, channel, title, text, color))
        } catch (t: Throwable) {
            log.e("alerts", "notify failed: $t") // POST_NOTIFICATIONS denied on Android 13+
        }
    }

    fun statusText(r: Reading?, connected: String): String {
        val mg = r?.mgdl ?: return connected
        val mins = ((System.currentTimeMillis() - r.timeMs) / 60_000L).coerceAtLeast(0)
        val ago = if (mins < 1) config.text("just_now", "just now") else config.text("min_ago", "{m} min ago").replace("{m}", mins.toString())
        return "${config.format(mg)} ${arrow(r.trend)} · $ago · $connected"
    }

    companion object {
        // Colours from the Yuwell alarm UI spec: high #FFCC00, low #E91E81.
        const val COLOR_HIGH = 0xFFFFCC00.toInt()
        const val COLOR_LOW = 0xFFE91E81.toInt()
        const val COLOR_INFO = 0xFF1E6FD9.toInt()

        fun arrow(trend: Int): String = when (trend) {
            TrendId.RISE_FAST -> "⇈"
            TrendId.RISE -> "↗"
            TrendId.STEADY -> "→"
            TrendId.FALL -> "↘"
            TrendId.FALL_FAST, TrendId.FALL_FAST_LOW -> "⇊"
            else -> ""
        }

        @Suppress("unused")
        fun mmol(mgdl: Int): Double = (mgdl / 18.0 * 10).roundToInt() / 10.0
    }
}
