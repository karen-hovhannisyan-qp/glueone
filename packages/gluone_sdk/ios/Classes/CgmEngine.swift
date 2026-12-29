import CoreBluetooth
import Foundation
import Security
import UIKit
import UserNotifications

/// Process-wide CGM engine for iOS (mirror of CgmEngine.kt). Everything runs on `queue`; listeners on main.
final class CgmEngine: NSObject, CgmSessionHost, BleLinkListener {
    static let shared = CgmEngine()

    let queue = DispatchQueue(label: "com.gluone.sdk.engine")
    let logger = CgmLogger()
    let store = CgmSqliteStore()
    let alerts = CgmAlerts()
    private(set) lazy var cloud = CloudUploader(
        fetch: { [weak self] sensorId, after in
            guard let self = self else { return [] }
            return self.queue.sync { self.store.readingsAfter(sensorId, afterId: after, limit: 2000) }
        },
        log: { [weak self] msg in self?.logger.log("cloud", msg) }
    )
    private let codec = YuwellCodec()
    private let algorithm = YuwellAlgorithm()
    private var link: BleLink?
    private lazy var session = CgmSession(codec: codec, algorithm: algorithm, store: store, host: self, config: {
        var c = CgmSession.Config()
        c.initNumber = YuwellBridge.initNumber()
        c.endNumber = YuwellBridge.endNumber()
        return c
    }())

    private var listeners: [Int: ([String: Any]) -> Void] = [:]
    private var nextToken = 0
    private var timers: [CgmSessionTimer: DispatchWorkItem] = [:]
    private var pairing: String?
    private var pairingAttempts = 0
    private var pairingTimeout: DispatchWorkItem?
    private var reconnectWork: DispatchWorkItem?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var started = false
    private var stateWaiters: [(CBManagerState) -> Void] = []

    private(set) var linkState: CgmLinkState = .NO_SENSOR
    private var stateDetail: String?
    private var activeSensor: CgmSensor?
    private var lastReading: CgmReading?

    // MARK: lifecycle

    /// Called from plugin registration (also when iOS relaunches the app in the background for a BLE event).
    func start() {
        queue.async { [self] in
            guard !started else { return }
            started = true
            activeSensor = store.activeSensor()
            lastReading = store.latestReading()
            logger.log("engine", "start; SDK available=\(YuwellBridge.isAvailable()) algorithm=\(algorithm.version())")
            // Creating CBCentralManager shows the Bluetooth permission prompt, so defer it until onboarding asks —
            // unless a sensor is active (then permission was granted and restoration needs the manager now).
            if activeSensor != nil || CBManager.authorization == .allowedAlways { ensureLink() }
            updateState(activeSensor == nil ? .NO_SENSOR : .SEARCHING)
        }
    }

    @discardableResult
    private func ensureLink() -> BleLink {
        if let l = link { return l }
        let l = BleLink(queue: queue, serviceUUID: YuwellBridge.serviceUUID(), writeUUID: YuwellBridge.writeUUID(),
                        readUUID: YuwellBridge.readUUID(), ack: codec.ack(), listener: self)
        link = l
        return l
    }

    func addListener(_ l: @escaping ([String: Any]) -> Void) -> Int {
        let token = nextToken
        nextToken += 1
        DispatchQueue.main.async { self.listeners[token] = l }
        return token
    }

    func removeListener(_ token: Int) {
        DispatchQueue.main.async { self.listeners.removeValue(forKey: token) }
    }

    // MARK: commands

    func requestBluetoothPermission(_ done: @escaping (Bool) -> Void) {
        queue.async { [self] in
            let l = ensureLink()
            if l.centralState != .unknown && l.centralState != .resetting {
                let ok = CBManager.authorization == .allowedAlways
                DispatchQueue.main.async { done(ok) }
                return
            }
            stateWaiters.append { _ in
                let ok = CBManager.authorization == .allowedAlways
                DispatchQueue.main.async { done(ok) }
            }
        }
    }

    func startPairing(bsn: String) {
        queue.async { [self] in
            if store.activeSensor() != nil { return emitPairingFailed("sensor_active") }
            if !YuwellBridge.isAvailable() { return emitPairingFailed("unsupported_device") }
            let l = ensureLink()
            if CBManager.authorization != .allowedAlways { return emitPairingFailed("permission") }
            if l.centralState != .poweredOn { return emitPairingFailed("bluetooth_off") }
            pairing = bsn
            pairingAttempts = 0
            session.preparePairing(bsn)
            scanForPairing()
        }
    }

    func cancelPairing() {
        queue.async { [self] in
            guard pairing != nil else { return }
            pairing = nil
            session.preparePairing(nil)
            pairingTimeout?.cancel()
            link?.stopScan()
            if store.activeSensor() == nil {
                link?.forget()
                updateState(.NO_SENSOR)
            }
        }
    }

    func endSensor(force: Bool, done: @escaping (Bool) -> Void) {
        queue.async { [self] in
            if force || !session.unbind(reason: "user") {
                session.endLocally(reason: force ? "user_forced" : "user")
            }
            DispatchQueue.main.async { done(true) }
        }
    }

    // MARK: cloud

    private func scheduleUpload(delay: TimeInterval = 5) {
        guard let s = activeSensor else { return }
        cloud.schedule(sensorId: s.id, serialName: s.name, delay: delay)
    }

    /// Pairing keys of the running sensor, for the app's cloud backup.
    func exportSensorKeys(_ done: @escaping ([String: Any]?) -> Void) {
        queue.async { [self] in
            let out: [String: Any]? = store.activeSensor().map { s in
                flutter([
                    "name": s.name, "address": s.address, "bindTimeMs": s.bindTimeMs, "randomB": s.randomB, "kCipher": s.kCipher,
                    "authId": s.authId, "ssn": s.ssn, "k": Double(s.k), "r": Double(s.r), "initNumber": s.initNumber,
                    "endNumber": s.endNumber, "ssnVerifiedAtMs": s.ssnVerifiedAtMs,
                ])
            }
            DispatchQueue.main.async { done(out) }
        }
    }

    /// Restores a running sensor from the cloud backup on a new phone. The peripheral identifier differs per
    /// phone, so the engine finds the sensor again by scanning for its name and then pulls its history.
    func importSensorKeys(_ m: [String: Any], done: @escaping (Bool) -> Void) {
        queue.async { [self] in
            func num(_ k: String) -> NSNumber? { m[k] as? NSNumber }
            guard store.activeSensor() == nil,
                  let name = m["name"] as? String, let bind = num("bindTimeMs")?.int64Value,
                  let randomB = (m["randomB"] as? [NSNumber])?.map({ $0.intValue }), let kCipher = num("kCipher")?.intValue,
                  let authId = m["authId"] as? String, let ssn = m["ssn"] as? String,
                  let k = num("k")?.floatValue, let r = num("r")?.floatValue,
                  let initNumber = num("initNumber")?.intValue, let endNumber = num("endNumber")?.intValue
            else { return DispatchQueue.main.async { done(false) } }
            var s = CgmSensor(id: 0, name: name, address: "", bindTimeMs: bind, randomB: randomB, kCipher: kCipher, authId: authId,
                              ssn: ssn, k: k, r: r, initNumber: initNumber, endNumber: endNumber,
                              ssnVerifiedAtMs: num("ssnVerifiedAtMs")?.int64Value)
            guard s.bindTimeMs + Int64(s.endNumber) * CgmSensor.pointIntervalMs > nowMs() else { return DispatchQueue.main.async { done(false) } }
            s.id = store.insertSensor(s)
            activeSensor = s
            lastReading = nil
            logger.log("engine", "restored \(s.name) from cloud backup")
            alerts.rescheduleSignalLoss()
            broadcast(["type": "bound", "sensor": flutter(s.toMap()), "restored": true])
            connect(to: s)
            DispatchQueue.main.async { done(true) }
        }
    }

    func reconnectNow() {
        queue.async { [self] in
            guard let s = store.activeSensor(), link?.isUp != true else { return }
            connect(to: s)
        }
    }

    func applySsnUpdate(_ ssn: String, done: @escaping (Bool) -> Void) {
        queue.async { [self] in
            let ok = session.applySsnUpdate(ssn)
            activeSensor = store.activeSensor()
            DispatchQueue.main.async { done(ok) }
        }
    }

    func markSsnVerified() {
        queue.async { [self] in
            session.markSsnVerified()
            activeSensor = store.activeSensor()
        }
    }

    func readings(from: Int64, to: Int64, done: @escaping ([[String: Any]]) -> Void) {
        queue.async { [self] in
            let list = store.readings(from: from, to: to).map { flutter($0.toMap()) }
            DispatchQueue.main.async { done(list) }
        }
    }

    func sensors(_ done: @escaping ([[String: Any]]) -> Void) {
        queue.async { [self] in
            let list = store.sensors().map { flutter($0.toMap()) }
            DispatchQueue.main.async { done(list) }
        }
    }

    func setAlertConfig(_ m: [String: Any]) {
        queue.async { [self] in alerts.update(m) }
    }

    func snapshot(_ done: @escaping ([String: Any]) -> Void) {
        queue.async { [self] in
            let m: [String: Any?] = [
                "state": linkState.rawValue, "detail": stateDetail,
                "sensor": activeSensor.map { flutter($0.toMap()) }, "lastReading": lastReading.map { flutter($0.toMap()) },
                "pairing": pairing != nil, "algorithmVersion": algorithm.version(),
                "sdkAvailable": YuwellBridge.isAvailable(),
            ]
            let out = flutter(m)
            DispatchQueue.main.async { done(out) }
        }
    }

    var isBluetoothOn: Bool { link?.centralState == .poweredOn }

    // MARK: BleLinkListener (on queue)

    func linkCentralState(_ state: CBManagerState) {
        let waiters = stateWaiters
        stateWaiters.removeAll()
        waiters.forEach { $0(state) }
        guard let s = store.activeSensor() else { return }
        switch state {
        case .poweredOn: connect(to: s)
        case .poweredOff: updateState(.BLUETOOTH_OFF)
        case .unauthorized: updateState(.PERMISSION_MISSING)
        default: break
        }
    }

    func linkRestored(_ peripherals: [CBPeripheral]) {
        guard let s = store.activeSensor(), let p = peripherals.first(where: { $0.identifier.uuidString == s.address }) else { return }
        logger.log("engine", "restored peripheral state=\(p.state.rawValue)")
        link?.adopt(p, expectedName: s.name)
    }

    func linkDiscovered(_ p: CBPeripheral, advertisement: [String: Any], rssi: Int) {
        guard let advert = codec.verify(advertisement) else { return }
        if let bsn = pairing {
            guard advert.name.contains(bsn) else { return }
            link?.stopScan()
            pairingTimeout?.cancel()
            if advert.isBound { return emitPairingFailed("already_bound") }
            broadcast(["type": "pairing", "step": "connecting", "name": advert.name])
            updateState(.CONNECTING, "pairing")
            link?.connect(p, expectedName: advert.name)
        } else if let s = store.activeSensor(), advert.name == s.name {
            // Fallback scan found the sensor after the system lost track of it.
            link?.stopScan()
            if p.identifier.uuidString != s.address {
                var updated = s
                updated.address = p.identifier.uuidString
                store.updateSensor(updated)
                activeSensor = updated
            }
            link?.connect(p, expectedName: s.name)
        }
    }

    func linkUp(mtu: Int, name: String, identifier: String) {
        reconnectWork?.cancel()
        beginBackgroundTask()
        session.onLinkUp(mtu: mtu, name: name, address: identifier)
    }

    func linkNotification(_ data: Data) {
        session.onNotification(data)
    }

    func linkDown(error: Error?, wasUp: Bool) {
        let status = (error as NSError?)?.code ?? 0
        session.onLinkDown(status: status)
        endBackgroundTask()
        if let bsn = pairing, store.activeSensor() == nil {
            pairingAttempts += 1
            if pairingAttempts < 3 {
                queue.asyncAfter(deadline: .now() + 2) { [self] in
                    if pairing == bsn { scanForPairing() }
                }
            } else {
                emitPairingFailed("connect_failed")
            }
            return
        }
        guard let s = store.activeSensor() else { return updateState(.NO_SENSOR) }
        // iOS: just re-issue the pending connect. It never times out and works in the background.
        let w = DispatchWorkItem { [self] in connect(to: s) }
        reconnectWork?.cancel()
        reconnectWork = w
        queue.asyncAfter(deadline: .now() + (wasUp ? 1.0 : 3.0), execute: w)
    }

    // MARK: CgmSessionHost (on queue)

    func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
    func send(_ data: Data) { link?.write(data) }

    func schedule(_ timer: CgmSessionTimer, afterMs: Int64) {
        timers[timer]?.cancel()
        let w = DispatchWorkItem { [self] in
            timers[timer] = nil
            session.onTimer(timer)
        }
        timers[timer] = w
        queue.asyncAfter(deadline: .now() + .milliseconds(Int(afterMs)), execute: w)
    }

    func cancel(_ timer: CgmSessionTimer) {
        timers[timer]?.cancel()
        timers[timer] = nil
    }

    func requestDisconnect(_ reason: String) {
        logger.log("session", "disconnect: \(reason)")
        link?.disconnect(reason)
    }

    func log(_ msg: String) { logger.log("session", msg) }

    func random4() -> [Int] {
        var bytes = [UInt8](repeating: 0, count: 4)
        _ = SecRandomCopyBytes(kSecRandomDefault, 4, &bytes)
        return bytes.map { Int($0) % 255 } // 0...254, same range as the Yuwell demo
    }

    func newAuthId() -> String { String(1000 + Int.random(in: 0..<9000)) }

    func emit(_ event: CgmEvent) {
        switch event {
        case let .state(s, d):
            updateState(s, d)
            if s == .CONNECTED { endBackgroundTask() }
        case let .reading(r, live):
            if r.mgdl != nil, (lastReading == nil || r.timeMs >= lastReading!.timeMs) { lastReading = r }
            if live { alerts.onLiveReading(r) }
            scheduleUpload()
            broadcast(["type": "reading", "live": live, "reading": flutter(r.toMap())])
        case let .backfilled(from, to):
            scheduleUpload(delay: 1)
            broadcast(["type": "backfill", "fromId": from, "toId": to])
        case let .pairingStep(step):
            broadcast(["type": "pairing", "step": step])
        case let .pairingFailed(code):
            emitPairingFailed(code)
        case let .bound(s):
            pairing = nil
            activeSensor = s
            lastReading = nil
            alerts.rescheduleSignalLoss()
            broadcast(["type": "bound", "sensor": flutter(s.toMap())])
        case let .ssnVerificationRequired(id, ssn, name):
            broadcast(["type": "ssnVerification", "sensorId": id, "ssn": ssn, "name": name])
        case let .sensorEnded(id, reason):
            scheduleUpload(delay: 0) // send the last readings of the ended sensor
            activeSensor = nil
            reconnectWork?.cancel()
            alerts.onSensorEnded(reason)
            broadcast(["type": "sensorEnded", "sensorId": id, "reason": reason])
            queue.asyncAfter(deadline: .now() + 3) { [self] in
                if store.activeSensor() == nil { link?.forget() }
            }
        case let .sensorWarning(code):
            alerts.onSensorWarning(code)
            broadcast(["type": "sensorWarning", "errorCode": code])
        }
    }

    // MARK: internals

    private func connect(to s: CgmSensor) {
        guard let l = link ?? (CBManager.authorization == .allowedAlways ? ensureLink() : nil) else {
            return updateState(.PERMISSION_MISSING)
        }
        guard l.centralState == .poweredOn else { return } // linkCentralState(.poweredOn) retries
        if l.isUp { return }
        if let p = l.retrieve(identifier: s.address) {
            updateState(.SEARCHING)
            l.connect(p, expectedName: s.name)
        } else {
            // The system no longer knows this identifier: scan (foreground) to find it again.
            updateState(.SEARCHING, "scan")
            l.startScan()
            queue.asyncAfter(deadline: .now() + 15) { [weak l] in l?.stopScan() }
        }
    }

    private func scanForPairing() {
        guard pairing != nil, let l = link else { return }
        updateState(.SEARCHING, "pairing")
        broadcast(["type": "pairing", "step": "scanning"])
        l.startScan()
        pairingTimeout?.cancel()
        let w = DispatchWorkItem { [self] in
            guard pairing != nil else { return }
            link?.stopScan()
            emitPairingFailed("not_found")
        }
        pairingTimeout = w
        queue.asyncAfter(deadline: .now() + 30, execute: w)
    }

    private func emitPairingFailed(_ code: String) {
        logger.log("engine", "pairing failed: \(code)")
        pairing = nil
        pairingTimeout?.cancel()
        session.preparePairing(nil)
        broadcast(["type": "pairingFailed", "code": code])
        if store.activeSensor() == nil { updateState(.NO_SENSOR) }
    }

    private func updateState(_ s: CgmLinkState, _ detail: String? = nil) {
        if s == linkState && detail == stateDetail { return }
        linkState = s
        stateDetail = detail
        broadcast(flutter(["type": "state", "state": s.rawValue, "detail": detail]))
    }

    private func broadcast(_ event: [String: Any]) {
        DispatchQueue.main.async { self.listeners.values.forEach { $0(event) } }
    }

    /// Extra background time while a reconnect handshake + back-fill runs (BLE wake-ups only give ~10 s).
    private func beginBackgroundTask() {
        DispatchQueue.main.async { [self] in
            guard backgroundTask == .invalid else { return }
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "cgm-sync") { [self] in
                UIApplication.shared.endBackgroundTask(backgroundTask)
                backgroundTask = .invalid
            }
        }
    }

    private func endBackgroundTask() {
        DispatchQueue.main.async { [self] in
            guard backgroundTask != .invalid else { return }
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }
}

/// Flutter's codec wants NSNull for nil.
func flutter(_ m: [String: Any?]) -> [String: Any] {
    m.mapValues { $0 ?? NSNull() }
}
