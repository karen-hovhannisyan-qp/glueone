package com.gluone.sdk.android

import android.content.Context
import android.util.Log
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors

/**
 * Daily rolling log files (SDK guide §2.2: log critical operations and exceptions; logs must be exportable).
 * Files: <filesDir>/cgm_logs/cgm-yyyyMMdd.log, kept for 14 days.
 */
class CgmLog(context: Context) {
    private val dir = File(context.filesDir, "cgm_logs").apply { mkdirs() }
    private val io = Executors.newSingleThreadExecutor { r -> Thread(r, "cgm-log").apply { isDaemon = true } }
    private val day = SimpleDateFormat("yyyyMMdd", Locale.US)
    private val stamp = SimpleDateFormat("HH:mm:ss.SSS", Locale.US)

    init {
        io.execute { prune() }
    }

    fun d(msg: String) = write("D", "cgm", msg)
    fun d(tag: String, msg: String) = write("D", tag, msg)
    fun w(tag: String, msg: String) = write("W", tag, msg)
    fun e(tag: String, msg: String) = write("E", tag, msg)

    private fun write(level: String, tag: String, msg: String) {
        Log.println(if (level == "E") Log.ERROR else if (level == "W") Log.WARN else Log.DEBUG, "GluOneSdk/$tag", msg)
        val now = Date()
        val thread = Thread.currentThread().name
        io.execute {
            try {
                File(dir, "cgm-${day.format(now)}.log").appendText("${stamp.format(now)} $level [$thread] $tag: $msg\n")
            } catch (_: Throwable) {
            }
        }
    }

    /** Concatenate all log files into one export file and return it. */
    fun export(target: File): File {
        val files = dir.listFiles()?.filter { it.name.endsWith(".log") }?.sortedBy { it.name } ?: emptyList()
        target.parentFile?.mkdirs()
        target.bufferedWriter().use { out ->
            files.forEach { f ->
                out.write("===== ${f.name} =====\n")
                f.forEachLine { out.write(it); out.write("\n") }
            }
        }
        return target
    }

    private fun prune() {
        val cutoff = System.currentTimeMillis() - 14L * 24 * 3600 * 1000
        dir.listFiles()?.filter { it.lastModified() < cutoff }?.forEach { it.delete() }
    }
}
