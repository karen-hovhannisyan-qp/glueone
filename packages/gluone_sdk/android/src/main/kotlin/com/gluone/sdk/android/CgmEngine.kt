package com.gluone.sdk.android

import android.Manifest
import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import com.gluone.sdk.core.CgmEvent
import com.gluone.sdk.core.CgmSession
import com.gluone.sdk.core.LinkState
import com.gluone.sdk.core.Reading
import com.gluone.sdk.core.ReconnectPolicy
import com.gluone.sdk.core.Sensor
import com.gluone.sdk.core.SessionHost
import com.gluone.sdk.core.SessionTimer
import com.gluone.sdk.vendor.yuwell.YuwellAlgorithm
import com.gluone.sdk.vendor.yuwell.YuwellProtocol
import java.io.File
import java.security.SecureRandom
import java.util.EnumMap
import java.util.UUID
import java.util.concurrent.CopyOnWriteArraySet

/**
 * Process-wide CGM engine. Owns the GATT link, the protocol session, the reconnect policy, the scanner, alerts
 * and the watchdog alarm. Lives as long as the process; the foreground [CgmService] keeps the process alive while
 * a sensor is active.
 *
 * Threads: GATT callbacks on "cgm-gatt" (inside [GattLink]); everything else on "cgm-worker" ([worker]).
 * Listeners are invoked on the main thread.
 */
@SuppressLint("MissingPermission")
class CgmEngine private constructor(private val app: Context) : SessionHost, GattLink.Listener {

    companion object {
        @Volatile
        private var instance: CgmEngine? = null

        fun get(ctx: Context): CgmEngine =
            instance ?: synchronized(this) { instance ?: CgmEngine(ctx.applicationContext).also { instance = it } }

        const val WATCHDOG_INTERVAL_MS = 5 * 60_000L
        const val ACTION_WATCHDOG = "com.gluone.sdk.WATCHDOG"
    }

    private data class Pairing(val bsn: String, var attempts: Int = 0)

    val log = CgmLog(app)
    private val workerThread = HandlerThread("cgm-worker").apply { start() }
    private val worker = Handler(workerThread.looper)
    private val main = Handler(Looper.getMainLooper())
    private val random = SecureRandom()

    val store = SqliteSensorStore(app)
    private val protocol = YuwellProtocol()
    private val algorithm = YuwellAlgorithm()
    private val btManager: BluetoothManager? = app.getSystemService(BluetoothManager::class.java)
    private val adapter: BluetoothAdapter? get() = btManager?.adapter

    private val link = GattLink(
        app,
        UUID.fromString(YuwellProtocol.serviceUuid),
        UUID.fromString(YuwellProtocol.writeUuid),
        UUID.fromString(YuwellProtocol.readUuid),
        protocol.ack(),
        this,
    ) { log.d("gatt", it) }

    private val session = CgmSession(
        protocol, algorithm, store, this,
        CgmSession.Config(initNumber = YuwellProtocol.device.initNumber, endNumber = YuwellProtocol.device.endNumber),
    )
    private val policy = ReconnectPolicy { SystemClock.elapsedRealtime() }
    private val scanner = CgmScanner({ adapter }, protocol, worker) { log.d("scan", it) }
    val alerts = AlertManager(app, log)
    val cloud = CloudUploader(app, store, log)

    private val listeners = CopyOnWriteArraySet<(Map<String, Any?>) -> Unit>()
    private val timers = EnumMap<SessionTimer, Runnable>(SessionTimer::class.java)
    private var reconnectTask: Runnable? = null
    private var pairing: Pairing? = null
    private var started = false

    @Volatile var linkState: LinkState = LinkState.NO_SENSOR
        private set
    @Volatile private var stateDetail: String? = null
    @Volatile private var activeSensor: Sensor? = null
    @Volatile private var lastReading: Reading? = null

    // ================================================================== lifecycle

    /** Idempotent. Called by [CgmService.onCreate], the plugin, the boot receiver and the watchdog. */
    fun start() = worker.post {
        if (started) return@post
        started = true
        log.d("engine", "start; algorithm ${algorithm.version()}")
        registerBluetoothReceiver()
        Notifications.ensureChannels(app, alerts.config)
        activeSensor = store.activeSensor()
        lastReading = store.latestReading()
        val s = activeSensor
        if (s == null) {
            updateState(LinkState.NO_SENSOR)
            return@post
        }
        CgmService.start(app)
        scheduleWatchdogAlarm()
        execute(ReconnectPolicy.Action.Connect(autoConnect = false, delayMs = 500L), s)
    }

    fun addListener(l: (Map<String, Any?>) -> Unit) = listeners.add(l)
    fun removeListener(l: (Map<String, Any?>) -> Unit) = listeners.remove(l)

    // ================================================================== commands (any thread)

    fun startPairing(bsn: String) = worker.post {
        if (store.activeSensor() != null) return@post emitPairingFailed("sensor_active")
        if (!hasScanPermission() || !hasConnectPermission()) return@post emitPairingFailed("permission")
        if (adapter?.isEnabled != true) return@post emitPairingFailed("bluetooth_off")
        pairing = Pairing(bsn)
        session.preparePairing(bsn)
        CgmService.start(app)
        scanForPairing()
    }

    fun cancelPairing() = worker.post {
        if (pairing == null) return@post
        pairing = null
        session.preparePairing(null)
        scanner.stop()
        if (store.activeSensor() == null) {
            link.closeQuietly()
            updateState(LinkState.NO_SENSOR)
        }
        maybeStopService()
    }

    /**
     * End the active sensor. Connected → check-ID + unbind command, then local end. Not connected or [force]
     * (sensor lost / broken, guide §3.4.4) → local end only.
     */
    fun endSensor(force: Boolean, done: (Boolean) -> Unit) = worker.post {
        val ok = if (!force && session.unbind("user")) {
            true
        } else {
            session.endLocally(if (force) "user_forced" else "user")
            true
        }
        main.post { done(ok) }
    }

    /** Pairing keys of the running sensor, for the app's cloud backup. Null when no sensor is active. */
    fun exportSensorKeys(done: (Map<String, Any?>?) -> Unit) = worker.post {
        val s = store.activeSensor()
        val out = s?.let {
            mapOf(
                "name" to it.name, "address" to it.address, "bindTimeMs" to it.bindTimeMs, "randomB" to it.randomB,
                "kCipher" to it.kCipher, "authId" to it.authId, "ssn" to it.ssn, "k" to it.k.toDouble(), "r" to it.r.toDouble(),
                "initNumber" to it.initNumber, "endNumber" to it.endNumber, "ssnVerifiedAtMs" to it.ssnVerifiedAtMs,
            )
        }
        main.post { done(out) }
    }

    /**
     * Restores a running sensor from the cloud backup on a new phone or after a reinstall. The engine then
     * reconnects with the restored keys and pulls the sensor's history (the sensor keeps every reading).
     */
    fun importSensorKeys(map: Map<*, *>, done: (Boolean) -> Unit) = worker.post {
        val ok = run {
            if (store.activeSensor() != null) return@run false
            val s = try {
                Sensor(
                    id = 0L,
                    name = map["name"] as String,
                    address = (map["address"] as? String) ?: "",
                    bindTimeMs = (map["bindTimeMs"] as Number).toLong(),
                    randomB = (map["randomB"] as List<*>).map { (it as Number).toInt() },
                    kCipher = (map["kCipher"] as Number).toInt(),
                    authId = map["authId"] as String,
                    ssn = map["ssn"] as String,
                    k = (map["k"] as Number).toFloat(),
                    r = (map["r"] as Number).toFloat(),
                    initNumber = (map["initNumber"] as Number).toInt(),
                    endNumber = (map["endNumber"] as Number).toInt(),
                    ssnVerifiedAtMs = (map["ssnVerifiedAtMs"] as? Number)?.toLong(),
                )
            } catch (e: Exception) {
                log.w("engine", "invalid sensor backup: ${e.message}")
                return@run false
            }
            if (s.expiresMs <= System.currentTimeMillis()) return@run false
            val saved = s.copy(id = store.insertSensor(s))
            activeSensor = saved
            lastReading = null
            log.d("engine", "restored ${saved.name} from cloud backup")
            started = true
            CgmService.start(app)
            scheduleWatchdogAlarm()
            broadcast(mapOf("type" to "bound", "sensor" to saved.toMap(), "restored" to true))
            execute(ReconnectPolicy.Action.Connect(autoConnect = false, delayMs = 500L), saved)
            true
        }
        main.post { done(ok) }
    }

    fun reconnectNow() = worker.post {
        val s = store.activeSensor() ?: return@post
        if (link.isUp) return@post
        execute(ReconnectPolicy.Action.Connect(autoConnect = false, delayMs = 0L), s)
    }

    fun applySsnUpdate(ssn: String, done: (Boolean) -> Unit) = worker.post {
        val ok = session.applySsnUpdate(ssn)
        activeSensor = store.activeSensor()
        main.post { done(ok) }
    }

    fun markSsnVerified() = worker.post {
        session.markSsnVerified()
        activeSensor = store.activeSensor()
    }

    fun readings(fromMs: Long, toMs: Long, done: (List<Map<String, Any?>>) -> Unit) = worker.post {
        val list = store.readings(fromMs, toMs).map { it.toMap() }
        main.post { done(list) }
    }

    fun sensors(done: (List<Map<String, Any?>>) -> Unit) = worker.post {
        val list = store.sensors().map { it.toMap() }
        main.post { done(list) }
    }

    fun setAlertConfig(map: Map<*, *>) = worker.post {
        alerts.config.update(map)
        Notifications.ensureChannels(app, alerts.config)
        refreshStatusNotification()
    }

    fun exportLogs(done: (String?) -> Unit) = worker.post {
        val path = try {
            log.export(File(app.cacheDir, "exports/cgm-logs-${System.currentTimeMillis()}.txt")).absolutePath
        } catch (t: Throwable) {
            null
        }
        main.post { done(path) }
    }

    fun snapshot(): Map<String, Any?> = mapOf(
        "state" to linkState.name,
        "detail" to stateDetail,
        "sensor" to activeSensor?.toMap(),
        "lastReading" to lastReading?.toMap(),
        "pairing" to (pairing != null),
        "algorithmVersion" to algorithm.version(),
    )

    // ================================================================== system events

    fun onWatchdogAlarm() = worker.post {
        if (!started) start() // process was restarted by the alarm
        val s = store.activeSensor()
        if (s == null) {
            cancelWatchdogAlarm()
            return@post
        }
        scheduleWatchdogAlarm()
        CgmService.start(app)
        alerts.checkSignalLoss(lastReading?.timeMs ?: s.bindTimeMs, true, s.warmupEndMs)
        refreshStatusNotification()
        if (adapter?.isEnabled != true) return@post updateState(LinkState.BLUETOOTH_OFF)
        val known = try {
            adapter?.getRemoteDevice(s.address)?.type != BluetoothDevice.DEVICE_TYPE_UNKNOWN
        } catch (_: Throwable) {
            false
        }
        val connecting = link.isConnecting || reconnectTask != null || scanner.isScanning
        execute(policy.onWatchdog(link.isUp, connecting, known), s)
    }

    private fun onBluetoothChanged(on: Boolean) = worker.post {
        log.d("engine", "bluetooth ${if (on) "on" else "off"}")
        val s = store.activeSensor()
        if (!on) {
            cancelReconnect()
            scanner.stop()
            link.closeQuietly()
            if (s != null) updateState(LinkState.BLUETOOTH_OFF)
            return@post
        }
        if (s != null) execute(policy.onBluetoothOn(), s)
    }

    // ================================================================== GattLink.Listener (gatt thread)

    override fun onLinkUp(mtu: Int, name: String, address: String) {
        worker.post {
            cancelReconnect()
            policy.onConnected()
            session.onLinkUp(mtu, name, address)
        }
    }

    override fun onNotification(value: ByteArray) {
        worker.post { session.onNotification(value) }
    }

    override fun onLinkDown(status: Int, wasUp: Boolean, wasAutoConnect: Boolean) {
        worker.post {
            session.onLinkDown(status)
            val p = pairing
            val s = store.activeSensor()
            if (s == null && p != null) {
                // Lost the link while pairing: rescan a couple of times, then report.
                if (++p.attempts < 3) {
                    worker.postDelayed({ scanForPairing() }, 2_000L)
                } else {
                    emitPairingFailed("connect_failed")
                }
                return@post
            }
            if (s == null) {
                updateState(LinkState.NO_SENSOR)
                maybeStopService()
                return@post
            }
            if (adapter?.isEnabled != true) return@post updateState(LinkState.BLUETOOTH_OFF)
            val action = if (wasUp) policy.onLinkLost(status) else policy.onAttemptFailed(status, wasAutoConnect)
            log.d("engine", "link down status=$status wasUp=$wasUp auto=$wasAutoConnect → $action")
            execute(action, s)
        }
    }

    // ================================================================== SessionHost (worker thread)

    override fun nowMs(): Long = System.currentTimeMillis()
    override fun send(bytes: ByteArray) = link.write(bytes)

    override fun schedule(timer: SessionTimer, delayMs: Long) {
        timers.remove(timer)?.let(worker::removeCallbacks)
        val r = Runnable {
            timers.remove(timer)
            session.onTimer(timer)
        }
        timers[timer] = r
        worker.postDelayed(r, delayMs)
    }

    override fun cancel(timer: SessionTimer) {
        timers.remove(timer)?.let(worker::removeCallbacks)
    }

    override fun requestDisconnect(reason: String) = link.disconnect(reason)
    override fun log(msg: String) = log.d("session", msg)
    override fun random4(): IntArray = IntArray(4) { random.nextInt(255) } // same range as the Yuwell demo
    override fun newAuthId(): String = (1000 + random.nextInt(9000)).toString()

    override fun emit(event: CgmEvent) {
        when (event) {
            is CgmEvent.State -> updateState(event.state, event.detail)
            is CgmEvent.NewReading -> {
                val r = event.reading
                if (r.mgdl != null && (lastReading == null || r.timeMs >= lastReading!!.timeMs)) lastReading = r
                if (event.live) {
                    alerts.onLiveReading(r)
                    refreshStatusNotification()
                }
                activeSensor?.let { cloud.schedule(it) }
                broadcast(mapOf("type" to "reading", "live" to event.live, "reading" to r.toMap()))
            }
            is CgmEvent.Backfilled -> {
                activeSensor?.let { cloud.schedule(it, 1_000L) }
                broadcast(mapOf("type" to "backfill", "fromId" to event.fromId, "toId" to event.toId))
            }
            is CgmEvent.PairingStep -> broadcast(mapOf("type" to "pairing", "step" to event.step))
            is CgmEvent.PairingFailed -> emitPairingFailed(event.code)
            is CgmEvent.Bound -> {
                pairing = null
                activeSensor = event.sensor
                lastReading = null
                scheduleWatchdogAlarm()
                broadcast(mapOf("type" to "bound", "sensor" to event.sensor.toMap()))
            }
            is CgmEvent.SsnVerificationRequired -> broadcast(
                mapOf("type" to "ssnVerification", "sensorId" to event.sensorId, "ssn" to event.ssn, "name" to event.name),
            )
            is CgmEvent.SensorEnded -> {
                activeSensor?.let { cloud.schedule(it, 0L) } // send the last readings of the ended sensor
                activeSensor = null
                cancelReconnect()
                cancelWatchdogAlarm()
                alerts.onSensorEnded(event.reason)
                broadcast(mapOf("type" to "sensorEnded", "sensorId" to event.sensorId, "reason" to event.reason))
                worker.postDelayed({ maybeStopService() }, 3_000L)
            }
            is CgmEvent.SensorWarning -> {
                alerts.onSensorWarning(event.errorCode)
                broadcast(mapOf("type" to "sensorWarning", "errorCode" to event.errorCode))
            }
        }
    }

    // ================================================================== internals (worker thread)

    private fun execute(action: ReconnectPolicy.Action, sensor: Sensor) {
        when (action) {
            is ReconnectPolicy.Action.Connect -> {
                cancelReconnect()
                val task = Runnable {
                    reconnectTask = null
                    connectTo(sensor, action.autoConnect, action.refreshCache)
                }
                reconnectTask = task
                updateState(if (action.autoConnect) LinkState.SEARCHING else LinkState.CONNECTING)
                worker.postDelayed(task, action.delayMs)
            }
            is ReconnectPolicy.Action.Scan -> scanForSensor(sensor, action.durationMs)
            ReconnectPolicy.Action.Wait -> Unit
        }
    }

    private fun connectTo(sensor: Sensor, autoConnect: Boolean, refresh: Boolean) {
        if (store.activeSensor()?.id != sensor.id) return
        if (!hasConnectPermission()) return updateState(LinkState.PERMISSION_MISSING)
        val a = adapter
        if (a == null || !a.isEnabled) return updateState(LinkState.BLUETOOTH_OFF)
        if (link.isUp) return
        val device = try {
            a.getRemoteDevice(sensor.address)
        } catch (t: Throwable) {
            null
        }
        if (device == null) return scanForSensor(sensor, 12_000L)
        link.connect(device, sensor.name, autoConnect, refresh)
    }

    private fun scanForSensor(sensor: Sensor, durationMs: Long) {
        if (!hasScanPermission()) return updateState(LinkState.PERMISSION_MISSING)
        cancelReconnect()
        link.closeQuietly() // only one connection attempt at a time; a pending autoConnect is replaced
        updateState(LinkState.SEARCHING)
        scanner.start(durationMs, lowLatency = true, match = { it.name == sensor.name }, l = object : CgmScanner.Listener {
            override fun onFound(device: BluetoothDevice, advert: YuwellProtocol.Advert, rssi: Int) {
                worker.post {
                    if (device.address != sensor.address) {
                        store.updateSensor(sensor.copy(address = device.address))
                        activeSensor = store.activeSensor()
                    }
                    policy.onScanHit()
                    link.connect(device, sensor.name, autoConnect = false)
                    updateState(LinkState.CONNECTING)
                }
            }

            override fun onFinished(found: Boolean, errorCode: Int?) {
                if (!found) worker.post { store.activeSensor()?.let { execute(policy.onScanMiss(), it) } }
            }
        })
    }

    private fun scanForPairing() {
        val p = pairing ?: return
        updateState(LinkState.SEARCHING, "pairing")
        broadcast(mapOf("type" to "pairing", "step" to "scanning"))
        scanner.start(30_000L, lowLatency = true, match = { it.name.contains(p.bsn) }, l = object : CgmScanner.Listener {
            override fun onFound(device: BluetoothDevice, advert: YuwellProtocol.Advert, rssi: Int) {
                worker.post {
                    if (pairing !== p) return@post
                    if (advert.isBound) return@post emitPairingFailed("already_bound")
                    broadcast(mapOf("type" to "pairing", "step" to "connecting", "name" to advert.name))
                    updateState(LinkState.CONNECTING, "pairing")
                    link.connect(device, advert.name, autoConnect = false)
                }
            }

            override fun onFinished(found: Boolean, errorCode: Int?) {
                if (found) return
                worker.post {
                    if (pairing !== p) return@post
                    emitPairingFailed(if (errorCode == CgmScanner.ERROR_BLUETOOTH_OFF) "bluetooth_off" else "not_found")
                }
            }
        })
    }

    private fun emitPairingFailed(code: String) {
        log.w("engine", "pairing failed: $code")
        pairing = null
        session.preparePairing(null)
        broadcast(mapOf("type" to "pairingFailed", "code" to code))
        if (store.activeSensor() == null) {
            updateState(LinkState.NO_SENSOR)
            worker.postDelayed({ maybeStopService() }, 1_000L)
        }
    }

    private fun cancelReconnect() {
        reconnectTask?.let(worker::removeCallbacks)
        reconnectTask = null
    }

    private fun updateState(state: LinkState, detail: String? = null) {
        if (state == linkState && detail == stateDetail) return
        linkState = state
        stateDetail = detail
        broadcast(mapOf("type" to "state", "state" to state.name, "detail" to detail))
        refreshStatusNotification()
    }

    private fun refreshStatusNotification() {
        if (activeSensor == null && pairing == null) return
        val nm = app.getSystemService(NotificationManager::class.java) ?: return
        try {
            nm.notify(Notifications.ID_STATUS, Notifications.status(app, statusTitle(), statusText()))
        } catch (_: Throwable) {
        }
    }

    fun statusTitle(): String = alerts.config.text("app_name", "Glucose monitor")

    fun statusText(): String {
        val c = alerts.config
        val stateText = when (linkState) {
            LinkState.CONNECTED, LinkState.SYNCING -> c.text("state_connected", "Connected")
            LinkState.HANDSHAKE, LinkState.CONNECTING -> c.text("state_connecting", "Connecting…")
            LinkState.SEARCHING, LinkState.DISCONNECTED -> c.text("state_searching", "Searching for sensor…")
            LinkState.BLUETOOTH_OFF -> c.text("state_bt_off", "Bluetooth is off")
            LinkState.PERMISSION_MISSING -> c.text("state_permission", "Bluetooth permission needed")
            LinkState.NO_SENSOR -> c.text("state_no_sensor", "No sensor")
        }
        return alerts.statusText(lastReading, stateText)
    }

    private fun maybeStopService() {
        if (pairing == null && store.activeSensor() == null) CgmService.stop(app)
    }

    private fun broadcast(event: Map<String, Any?>) {
        main.post { listeners.forEach { it(event) } }
    }

    private fun hasPermission(p: String) = app.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    fun hasConnectPermission(): Boolean = Build.VERSION.SDK_INT < 31 || hasPermission(Manifest.permission.BLUETOOTH_CONNECT)

    fun hasScanPermission(): Boolean =
        if (Build.VERSION.SDK_INT >= 31) hasPermission(Manifest.permission.BLUETOOTH_SCAN)
        else hasPermission(Manifest.permission.ACCESS_FINE_LOCATION)

    // ---------------------------------------------------------------- watchdog alarm

    private fun watchdogIntent(): PendingIntent = PendingIntent.getBroadcast(
        app, 7, Intent(app, WatchdogReceiver::class.java).setAction(ACTION_WATCHDOG),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    /** Inexact, Doze-tolerant wake-up (no SCHEDULE_EXACT_ALARM needed). RxJava timers in the demo are not (A7). */
    private fun scheduleWatchdogAlarm() {
        val am = app.getSystemService(AlarmManager::class.java) ?: return
        am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, SystemClock.elapsedRealtime() + WATCHDOG_INTERVAL_MS, watchdogIntent())
    }

    private fun cancelWatchdogAlarm() {
        app.getSystemService(AlarmManager::class.java)?.cancel(watchdogIntent())
    }

    private fun registerBluetoothReceiver() {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                when (intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, -1)) {
                    BluetoothAdapter.STATE_ON -> onBluetoothChanged(true)
                    BluetoothAdapter.STATE_OFF -> onBluetoothChanged(false)
                }
            }
        }
        val filter = IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED)
        if (Build.VERSION.SDK_INT >= 33) {
            app.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            app.registerReceiver(receiver, filter)
        }
    }
}

// -------------------------------------------------------------------- channel mapping

fun Reading.toMap(): Map<String, Any?> = mapOf(
    "sensorId" to sensorId,
    "glucoseId" to glucoseId,
    "timeMs" to timeMs,
    "mgdl" to mgdl,
    "trend" to trend,
    "errorCode" to errorCode,
)

fun Sensor.toMap(): Map<String, Any?> = mapOf(
    "id" to id,
    "name" to name,
    "address" to address,
    "bindTimeMs" to bindTimeMs,
    "warmupEndMs" to warmupEndMs,
    "expiresMs" to expiresMs,
    "ssn" to ssn,
    "endTimeMs" to endTimeMs,
    "endReason" to endReason,
    "ssnVerifiedAtMs" to ssnVerifiedAtMs,
)
