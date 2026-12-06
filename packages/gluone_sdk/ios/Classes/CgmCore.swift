import Foundation

// Pure-Swift port of the Android `core` package (CgmSession.kt etc.), which is unit-tested on the JVM.
// Keep the two in sync: same states, same timeouts, same rules.
// Names are prefixed with `Cgm` because the Yuwell SDK exports ObjC classes called Glucose, Verify, Trend, ErrorCode.

enum CgmOp {
    static let version: UInt8 = 0x01
    static let setDate: UInt8 = 0x03
    static let initialize: UInt8 = 0x06
    static let unbind: UInt8 = 0x0A
    static let lowPower: UInt8 = 0x0F
    static let reset: UInt8 = 0x11
    static let setId: UInt8 = 0x30
    static let checkId: UInt8 = 0x31
    static let push: UInt8 = 0x35
    static let pull: UInt8 = 0x37
    static let setParams: UInt8 = 0x38
    static let querySsn: UInt8 = 0x3F

    static func name(_ op: UInt8) -> String { String(format: "0x%02X", op) }
}

enum CgmErrorId {
    static let none = 0, data = 1, algorithmData = 2, completeInit = 4, completeEnd = 5
    static let noise = 11, sensitivity = 12, takeOff = 13, breakage = 14, touch = 15, water = 16, currentSmall = 103
}

enum CgmTrendId {
    static let riseFast = 2, rise = 1, steady = 0, fall = -1, fallFast = -2, fallFastLow = -3, none = 10
}

struct CgmRawPoint {
    let glucoseId: Int
    let iw: Float
    let ib: Float
    let t: Float
    let bytes: Data
}

struct CgmSsnInfo {
    let ssn: String
    let k: Float
    let r: Float
}

struct CgmGlucoseResult {
    let mgdl: Int
    let trend: Int
    let errorCode: Int
}

struct CgmSensor {
    var id: Int64
    var name: String
    /// CBPeripheral.identifier on iOS (MAC address on Android).
    var address: String
    var bindTimeMs: Int64
    var randomB: [Int]
    var kCipher: Int
    var authId: String
    var ssn: String
    var k: Float
    var r: Float
    var initNumber: Int
    var endNumber: Int
    var endTimeMs: Int64? = nil
    var endReason: String? = nil
    var ssnVerifiedAtMs: Int64? = nil

    static let pointIntervalMs: Int64 = 3 * 60 * 1000
    var isActive: Bool { endTimeMs == nil }
    /// SDK guide §3.4.2: bindTime + (glucoseId + 1) × 3 min.
    func timeOf(_ glucoseId: Int) -> Int64 { bindTimeMs + Int64(glucoseId + 1) * CgmSensor.pointIntervalMs }
    var warmupEndMs: Int64 { bindTimeMs + Int64(initNumber) * CgmSensor.pointIntervalMs }
    var expiresMs: Int64 { bindTimeMs + Int64(endNumber) * CgmSensor.pointIntervalMs }

    func toMap() -> [String: Any?] {
        ["id": id, "name": name, "address": address, "bindTimeMs": bindTimeMs, "warmupEndMs": warmupEndMs,
         "expiresMs": expiresMs, "ssn": ssn, "endTimeMs": endTimeMs, "endReason": endReason,
         "ssnVerifiedAtMs": ssnVerifiedAtMs]
    }
}

struct CgmReading {
    let sensorId: Int64
    let glucoseId: Int
    let timeMs: Int64
    let mgdl: Int?
    let trend: Int
    let errorCode: Int

    func toMap() -> [String: Any?] {
        ["sensorId": sensorId, "glucoseId": glucoseId, "timeMs": timeMs, "mgdl": mgdl, "trend": trend, "errorCode": errorCode]
    }
}

enum CgmLinkState: String {
    case NO_SENSOR, BLUETOOTH_OFF, PERMISSION_MISSING, SEARCHING, CONNECTING, HANDSHAKE, SYNCING, CONNECTED, DISCONNECTED
}

enum CgmEvent {
    case state(CgmLinkState, String?)
    case reading(CgmReading, live: Bool)
    case backfilled(from: Int, to: Int)
    case pairingStep(String)
    case pairingFailed(String)
    case bound(CgmSensor)
    case ssnVerificationRequired(sensorId: Int64, ssn: String, name: String)
    case sensorEnded(sensorId: Int64, reason: String)
    case sensorWarning(Int)
}

enum CgmAlgoOutcome {
    case ok(CgmGlucoseResult)
    case needsFull
    case dataError
    case failed
}

protocol CgmCodec {
    func ack() -> Data
    func setDateRequest() -> Data
    func setDateOk(_ r: Data) -> Bool
    func setIdRequest(_ a: [Int], _ b: [Int]) -> Data
    func setIdResponse(_ r: Data, _ a: [Int]) -> Int
    func querySsnRequest() -> Data
    func querySsnResponse(_ r: Data, _ kCipher: Int) -> String?
    func setParamsRequest(k: Float, r: Float, kCipher: Int, authId: String) -> Data
    func setParamsOk(_ r: Data, _ kCipher: Int) -> Bool
    func initRequest() -> Data
    func initOk(_ r: Data) -> Bool
    func lowPowerRequest() -> Data
    func lowPowerOk(_ r: Data) -> Bool
    func checkIdRequest(_ b: [Int]) -> Data
    func checkIdOk(_ r: Data) -> Bool
    func resetRequest() -> Data
    func pullRequest(from: Int, count: Int) -> Data
    func parsePush(_ d: Data, _ kCipher: Int) -> CgmRawPoint?
    func parseSeries(_ d: Data, _ kCipher: Int) -> [CgmRawPoint]?
    func unbindRequest(_ authId: String) -> Data
    func unbindOk(_ r: Data) -> Bool
}

protocol CgmAlgorithmPort {
    func decodeSsn(_ ssn: String) -> CgmSsnInfo?
    func incremental(_ p: CgmRawPoint, sensor: CgmSensor, timeMs: Int64) -> CgmAlgoOutcome
    func full(_ points: [CgmRawPoint], sensor: CgmSensor, startTimeMs: Int64) -> CgmAlgoOutcome
    func version() -> String
}

protocol CgmStorePort {
    func activeSensor() -> CgmSensor?
    func insertSensor(_ s: CgmSensor) -> Int64
    func updateSensor(_ s: CgmSensor)
    func maxRawId(_ sensorId: Int64) -> Int
    func insertRaw(_ sensorId: Int64, _ p: CgmRawPoint, timeMs: Int64)
    func rawPoints(_ sensorId: Int64, upTo: Int) -> [CgmRawPoint]
    func saveResult(_ sensorId: Int64, _ glucoseId: Int, _ r: CgmGlucoseResult?)
    func reading(_ sensorId: Int64, _ glucoseId: Int) -> CgmReading?
}

enum CgmSessionTimer: CaseIterable { case requestTimeout, handshakeTimeout, pushWatchdog }

protocol CgmSessionHost: AnyObject {
    func nowMs() -> Int64
    func send(_ data: Data)
    func schedule(_ timer: CgmSessionTimer, afterMs: Int64)
    func cancel(_ timer: CgmSessionTimer)
    func requestDisconnect(_ reason: String)
    func emit(_ event: CgmEvent)
    func log(_ msg: String)
    func random4() -> [Int]
    func newAuthId() -> String
}

/// Protocol state machine. All calls on the engine's serial queue. See CgmSession.kt for the rationale of each rule.
final class CgmSession {
    struct Config {
        var requestTimeoutMs: Int64 = 4_000
        var requestAttempts = 3
        var handshakeTimeoutMs: Int64 = 45_000
        var pushWatchdogMs: Int64 = 7 * 60_000
        var maxBatch = 45
        var initNumber = 15
        var endNumber = 7695
        var ssnRewrites: [String: String] = ["2453019998880150550A1": "0053019998880150550A1"]
    }

    enum Phase { case idle, bind, reconnect, sync, lowPower, streaming, unbind }

    private final class Pending {
        let op: UInt8
        let bytes: Data
        var attemptsLeft: Int
        let timeoutMs: Int64
        let onReply: (Data) -> Void
        let onGiveUp: () -> Void
        init(op: UInt8, bytes: Data, attemptsLeft: Int, timeoutMs: Int64, onReply: @escaping (Data) -> Void, onGiveUp: @escaping () -> Void) {
            self.op = op; self.bytes = bytes; self.attemptsLeft = attemptsLeft; self.timeoutMs = timeoutMs
            self.onReply = onReply; self.onGiveUp = onGiveUp
        }
    }

    private let codec: CgmCodec
    private let algorithm: CgmAlgorithmPort
    private let store: CgmStorePort
    private unowned let host: CgmSessionHost
    private let config: Config

    private(set) var phase: Phase = .idle
    private(set) var pairTarget: String?
    private(set) var authFailures = 0
    private var mtu = 23
    private var deviceName = ""
    private var deviceAddress = ""
    private var sensor: CgmSensor?
    private var maxId = -1
    private var syncFrom = -1
    private var syncRounds = 0
    private var lowPowerAttempts = 0
    private var unbindOnConnect: String?
    private var pending: Pending?
    private var randomA: [Int] = []
    private var randomB: [Int] = []
    private var kCipher = -1
    private var authId = ""
    private var ssnInfo: CgmSsnInfo?

    var isLinked: Bool { phase != .idle }

    init(codec: CgmCodec, algorithm: CgmAlgorithmPort, store: CgmStorePort, host: CgmSessionHost, config: Config) {
        self.codec = codec; self.algorithm = algorithm; self.store = store; self.host = host; self.config = config
    }

    // MARK: commands

    func preparePairing(_ bsn: String?) { pairTarget = bsn }

    func unbind(reason: String, whenConnected: Bool = false) -> Bool {
        if sensor != nil && (phase == .streaming || phase == .sync || phase == .lowPower) {
            startUnbind(reason)
            return true
        }
        if whenConnected { unbindOnConnect = reason; return true }
        return false
    }

    func endLocally(reason: String) {
        guard let s = sensor ?? store.activeSensor() else { return }
        sensor = s
        endSensor(reason)
    }

    func applySsnUpdate(_ newSsn: String) -> Bool {
        guard var s = sensor ?? store.activeSensor(), let info = algorithm.decodeSsn(newSsn) else { return false }
        s.ssn = info.ssn; s.k = info.k; s.r = info.r; s.ssnVerifiedAtMs = host.nowMs()
        store.updateSensor(s)
        if sensor != nil { sensor = s }
        host.log("SSN updated K=\(info.k) R=\(info.r)")
        return true
    }

    func markSsnVerified() {
        guard var s = sensor ?? store.activeSensor() else { return }
        s.ssnVerifiedAtMs = host.nowMs()
        store.updateSensor(s)
        if sensor != nil { sensor = s }
    }

    // MARK: link events

    func onLinkUp(mtu: Int, name: String, address: String) {
        clearRequest()
        self.mtu = mtu; deviceName = name; deviceAddress = address
        let active = store.activeSensor()
        host.schedule(.handshakeTimeout, afterMs: config.handshakeTimeoutMs)
        if let a = active, a.name == name {
            sensor = a
            maxId = store.maxRawId(a.id)
            if let r = unbindOnConnect { unbindOnConnect = nil; startUnbind(r) } else { startReconnect() }
        } else if active == nil, let t = pairTarget, name.contains(t) {
            startBind()
        } else {
            host.log("unexpected device \(name)")
            phase = .idle
            host.cancel(.handshakeTimeout)
            host.requestDisconnect("unexpected device")
        }
    }

    func onLinkDown(status: Int) {
        clearRequest()
        host.cancel(.handshakeTimeout)
        host.cancel(.pushWatchdog)
        phase = .idle
        if sensor != nil || store.activeSensor() != nil { host.emit(.state(.DISCONNECTED, "status=\(status)")) }
    }

    func onNotification(_ data: Data) {
        guard let op = data.first else { return }
        if op == CgmOp.push { onPush(data); return }
        if let p = pending, p.op == op {
            pending = nil
            host.cancel(.requestTimeout)
            p.onReply(data)
            return
        }
        host.log("unsolicited \(CgmOp.name(op))")
    }

    func onTimer(_ t: CgmSessionTimer) {
        switch t {
        case .requestTimeout:
            guard let p = pending else { return }
            if p.attemptsLeft > 0 {
                p.attemptsLeft -= 1
                host.log("no reply to \(CgmOp.name(p.op)), resending")
                host.send(p.bytes)
                host.schedule(.requestTimeout, afterMs: p.timeoutMs)
            } else {
                pending = nil
                host.log("giving up on \(CgmOp.name(p.op))")
                p.onGiveUp()
            }
        case .handshakeTimeout:
            if phase == .bind || phase == .reconnect || phase == .unbind {
                if phase == .bind { host.emit(.pairingFailed("timeout")) }
                clearRequest()
                host.requestDisconnect("handshake timeout")
            }
        case .pushWatchdog:
            if phase == .streaming {
                host.log("no push for \(config.pushWatchdogMs / 1000)s, probing")
                startSync()
            }
        }
    }

    // MARK: bind

    private func startBind() {
        phase = .bind
        host.emit(.state(.HANDSHAKE, "bind"))
        host.emit(.pairingStep("set_date"))
        request(codec.setDateRequest(), onGiveUp: { [self] in failBind("set_date_timeout") }) { [self] r in
            codec.setDateOk(r) ? bindSetIdentity() : failBind("set_date")
        }
    }

    private func bindSetIdentity() {
        randomA = host.random4(); randomB = host.random4(); authId = host.newAuthId()
        host.emit(.pairingStep("identity"))
        request(codec.setIdRequest(randomA, randomB), onGiveUp: { [self] in failBind("identity_timeout") }) { [self] r in
            kCipher = codec.setIdResponse(r, randomA)
            kCipher >= 0 ? bindQuerySsn() : failBind("identity")
        }
    }

    private func bindQuerySsn() {
        host.emit(.pairingStep("ssn"))
        request(codec.querySsnRequest(), onGiveUp: { [self] in failBind("ssn_timeout") }) { [self] r in
            guard let raw = codec.querySsnResponse(r, kCipher), !raw.isEmpty else { return failBind("ssn") }
            let ssn = config.ssnRewrites.reduce(raw) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
            guard let info = algorithm.decodeSsn(ssn) else { return failBind("ssn_decode") }
            ssnInfo = info
            bindSetParameters(info)
        }
    }

    private func bindSetParameters(_ info: CgmSsnInfo) {
        host.emit(.pairingStep("parameters"))
        request(codec.setParamsRequest(k: info.k, r: info.r, kCipher: kCipher, authId: authId),
                onGiveUp: { [self] in failBind("parameters_timeout") }) { [self] r in
            codec.setParamsOk(r, kCipher) ? bindInit() : failBind("parameters")
        }
    }

    private func bindInit() {
        host.emit(.pairingStep("init"))
        request(codec.initRequest(), onGiveUp: { [self] in failBind("init_timeout") }) { [self] r in
            guard codec.initOk(r), let info = ssnInfo else { return failBind("init") }
            var s = CgmSensor(id: 0, name: deviceName, address: deviceAddress, bindTimeMs: host.nowMs(), randomB: randomB,
                              kCipher: kCipher, authId: authId, ssn: info.ssn, k: info.k, r: info.r,
                              initNumber: config.initNumber, endNumber: config.endNumber)
            s.id = store.insertSensor(s)
            sensor = s
            maxId = -1
            pairTarget = nil
            authFailures = 0
            host.emit(.bound(s))
            host.emit(.ssnVerificationRequired(sensorId: s.id, ssn: s.ssn, name: s.name))
            enterLowPower()
        }
    }

    private func failBind(_ code: String) {
        host.log("bind failed: \(code)")
        clearRequest()
        host.cancel(.handshakeTimeout)
        host.emit(.pairingFailed(code))
        host.requestDisconnect("bind failed: \(code)")
    }

    // MARK: reconnect

    private func startReconnect() {
        guard let s = sensor else { return }
        phase = .reconnect
        host.emit(.state(.HANDSHAKE, "reconnect"))
        request(codec.checkIdRequest(s.randomB), onGiveUp: { [self] in host.requestDisconnect("check_id timeout") }) { [self] r in
            if codec.checkIdOk(r) {
                authFailures = 0
                request(codec.setDateRequest(), onGiveUp: { [self] in host.requestDisconnect("set_date timeout") }) { [self] d in
                    codec.setDateOk(d) ? startSync() : host.requestDisconnect("set_date rejected")
                }
            } else {
                onAuthRejected()
            }
        }
    }

    private func onAuthRejected() {
        authFailures += 1
        request(codec.resetRequest(), attempts: 2, onGiveUp: { [self] in host.requestDisconnect("auth rejected, no status reply") }) { [self] _ in
            endSensor("transmitter_reset")
            host.requestDisconnect("transmitter reset")
        }
    }

    // MARK: sync

    private func batchSize() -> Int { min(config.maxBatch, max(1, (mtu - 4) / 15 - 1)) }

    private func startSync() {
        phase = .sync
        syncRounds = 0
        syncFrom = maxId + 1
        host.cancel(.handshakeTimeout)
        host.emit(.state(.SYNCING, nil))
        pullNext()
    }

    private func pullNext() {
        guard let s = sensor else { return }
        let from = maxId + 1
        if from >= s.endNumber { return startUnbind("expired") }
        syncRounds += 1
        if syncRounds > 400 { return finishSync() }
        let count = min(batchSize(), s.endNumber - from)
        request(codec.pullRequest(from: from, count: count), onGiveUp: { [self] in host.requestDisconnect("pull timeout") }) { [self] r in
            onSeries(requestedFrom: from, r)
        }
    }

    private func onSeries(requestedFrom: Int, _ data: Data) {
        guard let s = sensor else { return }
        guard let list = codec.parseSeries(data, s.kCipher)?.sorted(by: { $0.glucoseId < $1.glucoseId }) else {
            host.log("series decode error")
            return finishSync()
        }
        guard let first = list.first else { return finishSync() }
        if first.glucoseId > requestedFrom && requestedFrom == maxId + 1 { bridgeGap(s, next: first) }
        var progressed = false
        for p in list {
            if p.glucoseId <= maxId { continue }
            if p.glucoseId != maxId + 1 { host.log("hole inside series at \(p.glucoseId)"); break }
            process(p, live: false)
            progressed = true
            if phase != .sync { return }
        }
        if !progressed { return finishSync() }
        host.emit(.backfilled(from: syncFrom, to: maxId))
        pullNext()
    }

    private func bridgeGap(_ s: CgmSensor, next: CgmRawPoint) {
        let prev = maxId >= 0 ? store.rawPoints(s.id, upTo: maxId).last : nil
        let start = maxId + 1, end = next.glucoseId - 1
        guard start <= end else { return }
        host.log("transmitter has no data for \(start)...\(end), bridging")
        for id in start...end {
            let f: Float = prev == nil ? 1 : Float(id - prev!.glucoseId) / Float(next.glucoseId - prev!.glucoseId)
            func lerp(_ a: Float?, _ b: Float) -> Float { a == nil ? b : a! + (b - a!) * f }
            let filler = CgmRawPoint(glucoseId: id, iw: lerp(prev?.iw, next.iw), ib: lerp(prev?.ib, next.ib), t: lerp(prev?.t, next.t), bytes: Data())
            store.insertRaw(s.id, filler, timeMs: s.timeOf(id))
            store.saveResult(s.id, id, nil)
            maxId = id
        }
    }

    private func finishSync() {
        if let s = sensor, maxId >= 0, maxId >= syncFrom, let newest = store.reading(s.id, maxId),
           host.nowMs() - newest.timeMs < 10 * 60_000 {
            host.emit(.reading(newest, live: true))
        }
        enterLowPower()
    }

    // MARK: low power + streaming

    private func enterLowPower() {
        phase = .lowPower
        lowPowerAttempts = 0
        sendLowPower()
    }

    private func sendLowPower() {
        lowPowerAttempts += 1
        request(codec.lowPowerRequest(), onGiveUp: { [self] in enterStreaming() }) { [self] r in
            (codec.lowPowerOk(r) || lowPowerAttempts >= 3) ? enterStreaming() : sendLowPower()
        }
    }

    private func enterStreaming() {
        phase = .streaming
        host.cancel(.handshakeTimeout)
        host.emit(.state(.CONNECTED, nil))
        host.schedule(.pushWatchdog, afterMs: config.pushWatchdogMs)
    }

    private func onPush(_ data: Data) {
        guard let s = sensor, phase == .streaming else { return } // ACK already sent by the link
        guard let p = codec.parsePush(data, s.kCipher) else { host.log("push decode error"); return }
        host.schedule(.pushWatchdog, afterMs: config.pushWatchdogMs)
        if p.glucoseId == maxId + 1 {
            process(p, live: true)
        } else if p.glucoseId <= maxId {
            host.log("duplicate push \(p.glucoseId)")
        } else {
            host.log("gap: push \(p.glucoseId), stored up to \(maxId)")
            startSync()
        }
    }

    // MARK: algorithm

    private func process(_ p: CgmRawPoint, live: Bool) {
        guard let s = sensor else { return }
        let time = s.timeOf(p.glucoseId)
        store.insertRaw(s.id, p, timeMs: time)
        maxId = p.glucoseId
        var outcome = algorithm.incremental(p, sensor: s, timeMs: time)
        if case .needsFull = outcome {
            let points = store.rawPoints(s.id, upTo: p.glucoseId)
            outcome = points.count == p.glucoseId + 1 ? algorithm.full(points, sensor: s, startTimeMs: s.timeOf(0)) : .dataError
        }
        var result: CgmGlucoseResult? = nil
        if case let .ok(r) = outcome { result = r }
        store.saveResult(s.id, p.glucoseId, result)
        let value: Int? = (result != nil && result!.errorCode == CgmErrorId.none && result!.mgdl > 0) ? result!.mgdl : nil
        host.emit(.reading(CgmReading(sensorId: s.id, glucoseId: p.glucoseId, timeMs: time, mgdl: value,
                                      trend: result?.trend ?? CgmTrendId.none, errorCode: result?.errorCode ?? -1), live: live))
        if let r = result, r.errorCode != CgmErrorId.none, r.errorCode != CgmErrorId.completeEnd {
            host.emit(.sensorWarning(r.errorCode))
        }
        if p.glucoseId >= s.endNumber - 1 || result?.errorCode == CgmErrorId.completeEnd { startUnbind("expired") }
    }

    // MARK: unbind

    private func startUnbind(_ reason: String) {
        guard let s = sensor else { return }
        phase = .unbind
        host.cancel(.pushWatchdog)
        request(codec.checkIdRequest(s.randomB), onGiveUp: { [self] in finishUnbind(reason) }) { [self] r in
            guard codec.checkIdOk(r) else { return finishUnbind(reason) }
            request(codec.unbindRequest(s.authId), onGiveUp: { [self] in finishUnbind(reason) }) { [self] _ in
                finishUnbind(reason)
            }
        }
    }

    private func finishUnbind(_ reason: String) {
        endSensor(reason)
        host.requestDisconnect("sensor ended")
    }

    private func endSensor(_ reason: String) {
        guard var s = sensor else { return }
        s.endTimeMs = host.nowMs()
        s.endReason = reason
        store.updateSensor(s)
        sensor = nil
        maxId = -1
        host.cancel(.pushWatchdog)
        host.emit(.sensorEnded(sensorId: s.id, reason: reason))
        host.emit(.state(.NO_SENSOR, nil))
    }

    // MARK: request slot

    private func request(_ bytes: Data, attempts: Int? = nil, onGiveUp: @escaping () -> Void, onReply: @escaping (Data) -> Void) {
        if let p = pending { host.log("replacing outstanding \(CgmOp.name(p.op))") }
        pending = Pending(op: bytes.first ?? 0, bytes: bytes, attemptsLeft: (attempts ?? config.requestAttempts) - 1,
                          timeoutMs: config.requestTimeoutMs, onReply: onReply, onGiveUp: onGiveUp)
        host.send(bytes)
        host.schedule(.requestTimeout, afterMs: config.requestTimeoutMs)
    }

    private func clearRequest() {
        pending = nil
        host.cancel(.requestTimeout)
    }
}
