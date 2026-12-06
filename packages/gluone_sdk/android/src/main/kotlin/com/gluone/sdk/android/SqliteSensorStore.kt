package com.gluone.sdk.android

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import com.gluone.sdk.core.GlucoseResult
import com.gluone.sdk.core.RawPoint
import com.gluone.sdk.core.Reading
import com.gluone.sdk.core.Sensor
import com.gluone.sdk.core.SensorStore
import com.gluone.sdk.core.TrendId

/**
 * SQLite persistence for sensors and points. One row per glucoseId with raw signal + computed value.
 * Raw values are stored for every id (also when the algorithm fails) so full recalculation arrays are complete.
 * In production add a `user_id` column (SDK guide §3.1: device and glucose must be linked to a user).
 */
class SqliteSensorStore(context: Context) :
    SQLiteOpenHelper(context.applicationContext, "gluone_sdk.db", null, 1), SensorStore {

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """CREATE TABLE sensor(
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL, address TEXT NOT NULL, bind_time INTEGER NOT NULL,
                random_b TEXT NOT NULL, k_cipher INTEGER NOT NULL, auth_id TEXT NOT NULL,
                ssn TEXT NOT NULL, k REAL NOT NULL, r REAL NOT NULL,
                init_number INTEGER NOT NULL, end_number INTEGER NOT NULL,
                end_time INTEGER, end_reason TEXT, ssn_verified_at INTEGER)""",
        )
        db.execSQL(
            """CREATE TABLE point(
                sensor_id INTEGER NOT NULL, glucose_id INTEGER NOT NULL, time INTEGER NOT NULL,
                iw REAL NOT NULL, ib REAL NOT NULL, t REAL NOT NULL, raw BLOB,
                has_result INTEGER NOT NULL DEFAULT 0, mgdl INTEGER, trend INTEGER, error INTEGER,
                PRIMARY KEY(sensor_id, glucose_id))""",
        )
        db.execSQL("CREATE INDEX point_time ON point(time)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit

    override fun onConfigure(db: SQLiteDatabase) {
        db.enableWriteAheadLogging()
    }

    // ---------------------------------------------------------------- SensorStore

    override fun activeSensor(): Sensor? =
        readableDatabase.rawQuery("SELECT * FROM sensor WHERE end_time IS NULL ORDER BY id DESC LIMIT 1", null)
            .use { c -> if (c.moveToFirst()) c.toSensor() else null }

    override fun insertSensor(sensor: Sensor): Long = writableDatabase.insertOrThrow("sensor", null, sensor.toValues())

    override fun updateSensor(sensor: Sensor) {
        writableDatabase.update("sensor", sensor.toValues(), "id = ?", arrayOf(sensor.id.toString()))
    }

    override fun maxRawId(sensorId: Long): Int =
        readableDatabase.rawQuery("SELECT MAX(glucose_id) FROM point WHERE sensor_id = ?", arrayOf(sensorId.toString()))
            .use { c -> if (c.moveToFirst() && !c.isNull(0)) c.getInt(0) else -1 }

    override fun insertRaw(sensorId: Long, point: RawPoint, timeMs: Long) {
        val v = ContentValues().apply {
            put("sensor_id", sensorId)
            put("glucose_id", point.glucoseId)
            put("time", timeMs)
            put("iw", point.iw.toDouble())
            put("ib", point.ib.toDouble())
            put("t", point.t.toDouble())
            put("raw", point.bytes)
        }
        writableDatabase.insertWithOnConflict("point", null, v, SQLiteDatabase.CONFLICT_IGNORE)
    }

    override fun rawPoints(sensorId: Long, upToId: Int): List<RawPoint> =
        readableDatabase.rawQuery(
            "SELECT glucose_id, iw, ib, t, raw FROM point WHERE sensor_id = ? AND glucose_id <= ? ORDER BY glucose_id",
            arrayOf(sensorId.toString(), upToId.toString()),
        ).use { c ->
            val out = ArrayList<RawPoint>(c.count)
            while (c.moveToNext()) {
                out += RawPoint(c.getInt(0), c.getFloat(1), c.getFloat(2), c.getFloat(3), c.getBlob(4) ?: ByteArray(0))
            }
            out
        }

    override fun saveResult(sensorId: Long, glucoseId: Int, result: GlucoseResult?) {
        val v = ContentValues().apply {
            put("has_result", if (result != null) 1 else 0)
            if (result != null) {
                put("mgdl", result.mgdl)
                put("trend", result.trend)
                put("error", result.errorCode)
            } else {
                putNull("mgdl")
                put("trend", TrendId.NONE)
                put("error", -1)
            }
        }
        writableDatabase.update("point", v, "sensor_id = ? AND glucose_id = ?", arrayOf(sensorId.toString(), glucoseId.toString()))
    }

    override fun reading(sensorId: Long, glucoseId: Int): Reading? =
        readableDatabase.rawQuery(
            "SELECT * FROM point WHERE sensor_id = ? AND glucose_id = ?",
            arrayOf(sensorId.toString(), glucoseId.toString()),
        ).use { c -> if (c.moveToFirst()) c.toReading() else null }

    // ---------------------------------------------------------------- queries for the app

    fun readings(fromMs: Long, toMs: Long): List<Reading> =
        readableDatabase.rawQuery(
            "SELECT * FROM point WHERE time >= ? AND time <= ? ORDER BY time",
            arrayOf(fromMs.toString(), toMs.toString()),
        ).use { c ->
            val out = ArrayList<Reading>(c.count)
            while (c.moveToNext()) out += c.toReading()
            out
        }

    /** Readings of one sensor with glucoseId > [afterId] that have a result or an error code (for cloud upload). */
    fun readingsAfter(sensorId: Long, afterId: Int, limit: Int): List<Reading> =
        readableDatabase.rawQuery(
            "SELECT * FROM point WHERE sensor_id = ? AND glucose_id > ? AND (has_result = 1 OR error IS NOT NULL) ORDER BY glucose_id LIMIT ?",
            arrayOf(sensorId.toString(), afterId.toString(), limit.toString()),
        ).use { c ->
            val out = ArrayList<Reading>(c.count)
            while (c.moveToNext()) out += c.toReading()
            out
        }

    fun latestReading(): Reading? =
        readableDatabase.rawQuery("SELECT * FROM point WHERE has_result = 1 ORDER BY time DESC LIMIT 1", null)
            .use { c -> if (c.moveToFirst()) c.toReading() else null }

    fun sensors(): List<Sensor> =
        readableDatabase.rawQuery("SELECT * FROM sensor ORDER BY id DESC", null).use { c ->
            val out = ArrayList<Sensor>()
            while (c.moveToNext()) out += c.toSensor()
            out
        }

    // ---------------------------------------------------------------- mapping

    private fun Sensor.toValues() = ContentValues().apply {
        put("name", name)
        put("address", address)
        put("bind_time", bindTimeMs)
        put("random_b", randomB.joinToString(";"))
        put("k_cipher", kCipher)
        put("auth_id", authId)
        put("ssn", ssn)
        put("k", k.toDouble())
        put("r", r.toDouble())
        put("init_number", initNumber)
        put("end_number", endNumber)
        if (endTimeMs != null) put("end_time", endTimeMs) else putNull("end_time")
        if (endReason != null) put("end_reason", endReason) else putNull("end_reason")
        if (ssnVerifiedAtMs != null) put("ssn_verified_at", ssnVerifiedAtMs) else putNull("ssn_verified_at")
    }

    private fun Cursor.str(col: String): String = getString(getColumnIndexOrThrow(col))
    private fun Cursor.lng(col: String): Long = getLong(getColumnIndexOrThrow(col))
    private fun Cursor.int(col: String): Int = getInt(getColumnIndexOrThrow(col))
    private fun Cursor.flt(col: String): Float = getFloat(getColumnIndexOrThrow(col))
    private fun Cursor.lngOrNull(col: String): Long? = getColumnIndexOrThrow(col).let { if (isNull(it)) null else getLong(it) }
    private fun Cursor.strOrNull(col: String): String? = getColumnIndexOrThrow(col).let { if (isNull(it)) null else getString(it) }
    private fun Cursor.intOrNull(col: String): Int? = getColumnIndexOrThrow(col).let { if (isNull(it)) null else getInt(it) }

    private fun Cursor.toSensor() = Sensor(
        id = lng("id"),
        name = str("name"),
        address = str("address"),
        bindTimeMs = lng("bind_time"),
        randomB = str("random_b").split(";").filter { it.isNotBlank() }.map { it.trim().toInt() },
        kCipher = int("k_cipher"),
        authId = str("auth_id"),
        ssn = str("ssn"),
        k = flt("k"),
        r = flt("r"),
        initNumber = int("init_number"),
        endNumber = int("end_number"),
        endTimeMs = lngOrNull("end_time"),
        endReason = strOrNull("end_reason"),
        ssnVerifiedAtMs = lngOrNull("ssn_verified_at"),
    )

    private fun Cursor.toReading(): Reading {
        val err = intOrNull("error") ?: -1
        val mg = intOrNull("mgdl")
        return Reading(
            sensorId = lng("sensor_id"),
            glucoseId = int("glucose_id"),
            timeMs = lng("time"),
            mgdl = mg?.takeIf { it > 0 && err == 0 },
            trend = intOrNull("trend") ?: TrendId.NONE,
            errorCode = err,
        )
    }
}
