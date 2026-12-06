import Foundation
import SQLite3
import UserNotifications

// MARK: - Logging (SDK guide §2.2)

final class CgmLogger {
    private let dir: URL
    private let io = DispatchQueue(label: "com.gluone.sdk.log")
    private let day: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd"; return f }()
    private let stamp: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm:ss.SSS"; return f }()

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("cgm_logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        io.async { [dir] in
            let cutoff = Date().addingTimeInterval(-14 * 86_400)
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for f in files {
                let m = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
                if m < cutoff { try? FileManager.default.removeItem(at: f) }
            }
        }
    }

    func log(_ tag: String, _ msg: String) {
        let now = Date()
        NSLog("GluOneSdk/%@: %@", tag, msg)
        io.async { [self] in
            let line = "\(stamp.string(from: now)) \(tag): \(msg)\n"
            let url = dir.appendingPathComponent("cgm-\(day.string(from: now)).log")
            guard let data = line.data(using: .utf8) else { return }
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile()
                h.write(data)
                h.closeFile()
            } else {
                try? data.write(to: url)
            }
        }
    }

    func export() -> String? {
        io.sync {
            let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "log" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            var out = ""
            for f in files {
                out += "===== \(f.lastPathComponent) =====\n"
                out += (try? String(contentsOf: f, encoding: .utf8)) ?? ""
            }
            let target = FileManager.default.temporaryDirectory.appendingPathComponent("cgm-logs-\(Int(Date().timeIntervalSince1970)).txt")
            do { try out.write(to: target, atomically: true, encoding: .utf8); return target.path } catch { return nil }
        }
    }
}

// MARK: - SQLite store

final class CgmSqliteStore: CgmStorePort {
    private var db: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let path = base.appendingPathComponent("gluone_sdk.sqlite").path
        if sqlite3_open(path, &db) != SQLITE_OK { NSLog("GluOneSdk: cannot open db") }
        exec("PRAGMA journal_mode=WAL")
        exec("""
            CREATE TABLE IF NOT EXISTS sensor(
              id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, address TEXT NOT NULL, bind_time INTEGER NOT NULL,
              random_b TEXT NOT NULL, k_cipher INTEGER NOT NULL, auth_id TEXT NOT NULL, ssn TEXT NOT NULL, k REAL NOT NULL,
              r REAL NOT NULL, init_number INTEGER NOT NULL, end_number INTEGER NOT NULL, end_time INTEGER, end_reason TEXT,
              ssn_verified_at INTEGER)
            """)
        exec("""
            CREATE TABLE IF NOT EXISTS point(
              sensor_id INTEGER NOT NULL, glucose_id INTEGER NOT NULL, time INTEGER NOT NULL, iw REAL NOT NULL, ib REAL NOT NULL,
              t REAL NOT NULL, raw BLOB, has_result INTEGER NOT NULL DEFAULT 0, mgdl INTEGER, trend INTEGER, error INTEGER,
              PRIMARY KEY(sensor_id, glucose_id))
            """)
        exec("CREATE INDEX IF NOT EXISTS point_time ON point(time)")
    }

    // MARK: helpers

    private func exec(_ sql: String) { sqlite3_exec(db, sql, nil, nil, nil) }

    private enum Arg { case int(Int64), real(Double), text(String), blob(Data), null }

    private func run(_ sql: String, _ args: [Arg] = [], row: ((OpaquePointer) -> Void)? = nil) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return }
        defer { sqlite3_finalize(s) }
        for (i, a) in args.enumerated() {
            let idx = Int32(i + 1)
            switch a {
            case .int(let v): sqlite3_bind_int64(s, idx, v)
            case .real(let v): sqlite3_bind_double(s, idx, v)
            case .text(let v): sqlite3_bind_text(s, idx, v, -1, transient)
            case .blob(let v): _ = v.withUnsafeBytes { sqlite3_bind_blob(s, idx, $0.baseAddress, Int32(v.count), transient) }
            case .null: sqlite3_bind_null(s, idx)
            }
        }
        while sqlite3_step(s) == SQLITE_ROW { row?(s) }
    }

    private func text(_ s: OpaquePointer, _ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }
    private func optInt(_ s: OpaquePointer, _ i: Int32) -> Int64? { sqlite3_column_type(s, i) == SQLITE_NULL ? nil : sqlite3_column_int64(s, i) }

    private func sensor(_ s: OpaquePointer) -> CgmSensor {
        CgmSensor(id: sqlite3_column_int64(s, 0), name: text(s, 1), address: text(s, 2), bindTimeMs: sqlite3_column_int64(s, 3),
                  randomB: text(s, 4).split(separator: ";").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) },
                  kCipher: Int(sqlite3_column_int64(s, 5)), authId: text(s, 6), ssn: text(s, 7),
                  k: Float(sqlite3_column_double(s, 8)), r: Float(sqlite3_column_double(s, 9)),
                  initNumber: Int(sqlite3_column_int64(s, 10)), endNumber: Int(sqlite3_column_int64(s, 11)),
                  endTimeMs: optInt(s, 12), endReason: sqlite3_column_type(s, 13) == SQLITE_NULL ? nil : text(s, 13),
                  ssnVerifiedAtMs: optInt(s, 14))
    }

    private static let sensorCols = "id,name,address,bind_time,random_b,k_cipher,auth_id,ssn,k,r,init_number,end_number,end_time,end_reason,ssn_verified_at"
    private static let readingCols = "sensor_id,glucose_id,time,mgdl,trend,error"

    private func reading(_ s: OpaquePointer) -> CgmReading {
        let err = optInt(s, 5).map { Int($0) } ?? -1
        let mg = optInt(s, 3).map { Int($0) }
        return CgmReading(sensorId: sqlite3_column_int64(s, 0), glucoseId: Int(sqlite3_column_int64(s, 1)), timeMs: sqlite3_column_int64(s, 2),
                          mgdl: (mg ?? 0) > 0 && err == 0 ? mg : nil, trend: optInt(s, 4).map { Int($0) } ?? CgmTrendId.none, errorCode: err)
    }

    private func sensorArgs(_ x: CgmSensor) -> [Arg] {
        [.text(x.name), .text(x.address), .int(x.bindTimeMs), .text(x.randomB.map(String.init).joined(separator: ";")),
         .int(Int64(x.kCipher)), .text(x.authId), .text(x.ssn), .real(Double(x.k)), .real(Double(x.r)),
         .int(Int64(x.initNumber)), .int(Int64(x.endNumber)),
         x.endTimeMs.map { Arg.int($0) } ?? Arg.null,
         x.endReason.map { Arg.text($0) } ?? Arg.null,
         x.ssnVerifiedAtMs.map { Arg.int($0) } ?? Arg.null]
    }

    // MARK: CgmStorePort

    func activeSensor() -> CgmSensor? {
        var out: CgmSensor?
        run("SELECT \(Self.sensorCols) FROM sensor WHERE end_time IS NULL ORDER BY id DESC LIMIT 1") { out = self.sensor($0) }
        return out
    }

    func insertSensor(_ s: CgmSensor) -> Int64 {
        run("INSERT INTO sensor(name,address,bind_time,random_b,k_cipher,auth_id,ssn,k,r,init_number,end_number,end_time,end_reason,ssn_verified_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
            sensorArgs(s))
        return sqlite3_last_insert_rowid(db)
    }

    func updateSensor(_ s: CgmSensor) {
        run("UPDATE sensor SET name=?,address=?,bind_time=?,random_b=?,k_cipher=?,auth_id=?,ssn=?,k=?,r=?,init_number=?,end_number=?,end_time=?,end_reason=?,ssn_verified_at=? WHERE id=?",
            sensorArgs(s) + [.int(s.id)])
    }

    func maxRawId(_ sensorId: Int64) -> Int {
        var out = -1
        run("SELECT MAX(glucose_id) FROM point WHERE sensor_id=?", [.int(sensorId)]) { s in
            if sqlite3_column_type(s, 0) != SQLITE_NULL { out = Int(sqlite3_column_int64(s, 0)) }
        }
        return out
    }

    func insertRaw(_ sensorId: Int64, _ p: CgmRawPoint, timeMs: Int64) {
        run("INSERT OR IGNORE INTO point(sensor_id,glucose_id,time,iw,ib,t,raw) VALUES(?,?,?,?,?,?,?)",
            [.int(sensorId), .int(Int64(p.glucoseId)), .int(timeMs), .real(Double(p.iw)), .real(Double(p.ib)), .real(Double(p.t)), .blob(p.bytes)])
    }

    func rawPoints(_ sensorId: Int64, upTo: Int) -> [CgmRawPoint] {
        var out: [CgmRawPoint] = []
        run("SELECT glucose_id,iw,ib,t FROM point WHERE sensor_id=? AND glucose_id<=? ORDER BY glucose_id", [.int(sensorId), .int(Int64(upTo))]) { s in
            out.append(CgmRawPoint(glucoseId: Int(sqlite3_column_int64(s, 0)), iw: Float(sqlite3_column_double(s, 1)),
                                   ib: Float(sqlite3_column_double(s, 2)), t: Float(sqlite3_column_double(s, 3)), bytes: Data()))
        }
        return out
    }

    func saveResult(_ sensorId: Int64, _ glucoseId: Int, _ r: CgmGlucoseResult?) {
        if let r = r {
            run("UPDATE point SET has_result=1,mgdl=?,trend=?,error=? WHERE sensor_id=? AND glucose_id=?",
                [.int(Int64(r.mgdl)), .int(Int64(r.trend)), .int(Int64(r.errorCode)), .int(sensorId), .int(Int64(glucoseId))])
        } else {
            run("UPDATE point SET has_result=0,mgdl=NULL,trend=?,error=-1 WHERE sensor_id=? AND glucose_id=?",
                [.int(Int64(CgmTrendId.none)), .int(sensorId), .int(Int64(glucoseId))])
        }
    }

    func reading(_ sensorId: Int64, _ glucoseId: Int) -> CgmReading? {
        var out: CgmReading?
        run("SELECT \(Self.readingCols) FROM point WHERE sensor_id=? AND glucose_id=?", [.int(sensorId), .int(Int64(glucoseId))]) { out = self.reading($0) }
        return out
    }

    // MARK: app queries

    func readings(from: Int64, to: Int64) -> [CgmReading] {
        var out: [CgmReading] = []
        run("SELECT \(Self.readingCols) FROM point WHERE time>=? AND time<=? ORDER BY time", [.int(from), .int(to)]) { out.append(self.reading($0)) }
        return out
    }

    /// Readings of one sensor after `afterId` that have a result, for cloud upload.
    func readingsAfter(_ sensorId: Int64, afterId: Int, limit: Int) -> [CgmReading] {
        var out: [CgmReading] = []
        run("SELECT \(Self.readingCols) FROM point WHERE sensor_id=? AND glucose_id>? AND has_result=1 ORDER BY glucose_id LIMIT ?",
            [.int(sensorId), .int(Int64(afterId)), .int(Int64(limit))]) { out.append(self.reading($0)) }
        return out
    }

    func latestReading() -> CgmReading? {
        var out: CgmReading?
        run("SELECT \(Self.readingCols) FROM point WHERE has_result=1 ORDER BY time DESC LIMIT 1") { out = self.reading($0) }
        return out
    }

    func sensors() -> [CgmSensor] {
        var out: [CgmSensor] = []
        run("SELECT \(Self.sensorCols) FROM sensor ORDER BY id DESC") { out.append(self.sensor($0)) }
        return out
    }
}

// MARK: - Alerts (local notifications; same thresholds and texts as Android)

final class CgmAlerts {
    private let defaults = UserDefaults.standard
    private let center = UNUserNotificationCenter.current()
    private var lastFired: [String: Date] = [:]

    var enabled: Bool { defaults.object(forKey: "ycgm.alerts_enabled") as? Bool ?? true }
    var lowMgdl: Int { defaults.object(forKey: "ycgm.low_mgdl") as? Int ?? 70 }
    var highMgdl: Int { defaults.object(forKey: "ycgm.high_mgdl") as? Int ?? 200 }
    var urgentLowMgdl: Int { defaults.object(forKey: "ycgm.urgent_low_mgdl") as? Int ?? 55 }
    var signalLossMinutes: Int { defaults.object(forKey: "ycgm.signal_loss_minutes") as? Int ?? 20 }
    var unitMmol: Bool { defaults.string(forKey: "ycgm.unit") == "mmol" }

    func text(_ key: String, _ fallback: String) -> String {
        let s = (defaults.dictionary(forKey: "ycgm.strings") as? [String: String])?[key]
        return (s?.isEmpty == false) ? s! : fallback
    }

    func update(_ m: [String: Any]) {
        if let v = m["enabled"] as? Bool { defaults.set(v, forKey: "ycgm.alerts_enabled") }
        if let v = m["lowMgdl"] as? Int { defaults.set(v, forKey: "ycgm.low_mgdl") }
        if let v = m["highMgdl"] as? Int { defaults.set(v, forKey: "ycgm.high_mgdl") }
        if let v = m["urgentLowMgdl"] as? Int { defaults.set(v, forKey: "ycgm.urgent_low_mgdl") }
        if let v = m["signalLossMinutes"] as? Int { defaults.set(v, forKey: "ycgm.signal_loss_minutes") }
        if let v = m["unit"] as? String { defaults.set(v, forKey: "ycgm.unit") }
        if let v = m["strings"] as? [String: String] { defaults.set(v, forKey: "ycgm.strings") }
    }

    func format(_ mg: Int) -> String {
        unitMmol ? String(format: "%.1f %@", Double(mg) / 18.0, text("unit_mmol", "mmol/L")) : "\(mg) \(text("unit_mgdl", "mg/dL"))"
    }

    static func arrow(_ trend: Int) -> String {
        switch trend {
        case CgmTrendId.riseFast: return "⇈"
        case CgmTrendId.rise: return "↗"
        case CgmTrendId.steady: return "→"
        case CgmTrendId.fall: return "↘"
        case CgmTrendId.fallFast, CgmTrendId.fallFastLow: return "⇊"
        default: return ""
        }
    }

    func onLiveReading(_ r: CgmReading) {
        rescheduleSignalLoss()
        guard enabled, let mg = r.mgdl else { return }
        if Date().timeIntervalSince1970 * 1000 - Double(r.timeMs) > 15 * 60_000 { return }
        let tail = "\(format(mg)) \(Self.arrow(r.trend))"
        if mg <= urgentLowMgdl {
            fire("cgm.urgent", repeatMinutes: 5, title: text("alert_urgent_low_title", "Urgent low glucose"),
                 body: "\(tail) · \(text("alert_urgent_low_body", "Take fast-acting sugar now."))", urgent: true)
        } else if mg < lowMgdl {
            fire("cgm.low", repeatMinutes: 30, title: text("alert_low_title", "Low glucose"),
                 body: "\(tail) · \(text("alert_low_body", "Below your low limit."))", urgent: false)
        } else if mg > highMgdl {
            fire("cgm.high", repeatMinutes: 30, title: text("alert_high_title", "High glucose"),
                 body: "\(tail) · \(text("alert_high_body", "Above your high limit."))", urgent: false)
        } else {
            center.removeDeliveredNotifications(withIdentifiers: ["cgm.urgent", "cgm.low", "cgm.high"])
            lastFired = lastFired.filter { !["cgm.urgent", "cgm.low", "cgm.high"].contains($0.key) }
        }
    }

    /// iOS can't run timers while suspended, so signal loss is a pre-scheduled notification that every new reading
    /// pushes further into the future. If readings stop, it fires on its own — even if the app was terminated.
    func rescheduleSignalLoss() {
        center.removePendingNotificationRequests(withIdentifiers: ["cgm.signal"])
        guard enabled else { return }
        let c = UNMutableNotificationContent()
        c.title = text("alert_signal_title", "Signal lost")
        c.body = text("alert_signal_body", "No glucose data for {m} min. Keep your phone within 6 m of the sensor.")
            .replacingOccurrences(of: "{m}", with: String(signalLossMinutes))
        c.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(signalLossMinutes * 60), repeats: false)
        center.add(UNNotificationRequest(identifier: "cgm.signal", content: c, trigger: trigger))
    }

    func cancelSignalLoss() { center.removePendingNotificationRequests(withIdentifiers: ["cgm.signal"]) }

    func onSensorWarning(_ code: Int) {
        guard enabled else { return }
        let key: String
        switch code {
        case CgmErrorId.takeOff: key = "sensor_err_take_off"
        case CgmErrorId.touch: key = "sensor_err_touch"
        case CgmErrorId.currentSmall: key = "sensor_err_current_small"
        case CgmErrorId.water: key = "sensor_err_water"
        case CgmErrorId.noise: key = "sensor_err_noise"
        case CgmErrorId.sensitivity: key = "sensor_err_sensitivity"
        case CgmErrorId.breakage: key = "sensor_err_breakage"
        default: return
        }
        fire("cgm.sensor", repeatMinutes: 60, title: text("sensor_err_title", "Sensor needs attention"),
             body: text(key, "Check that the sensor is attached properly."), urgent: false)
    }

    func onSensorEnded(_ reason: String) {
        cancelSignalLoss()
        let body: String
        switch reason {
        case "expired": body = text("sensor_end_expired", "Your sensor session has ended. Apply a new sensor.")
        case "transmitter_reset": body = text("sensor_end_reset", "The sensor was reset and can no longer be used.")
        default: body = text("sensor_end_user", "Sensor session ended.")
        }
        fire("cgm.ended", repeatMinutes: 0, title: text("sensor_end_title", "Sensor ended"), body: body, urgent: false)
    }

    private func fire(_ id: String, repeatMinutes: Int, title: String, body: String, urgent: Bool) {
        if let last = lastFired[id], Date().timeIntervalSince(last) < Double(repeatMinutes * 60) { return }
        lastFired[id] = Date()
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        if #available(iOS 15.0, *) { c.interruptionLevel = urgent ? .timeSensitive : .active }
        center.add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }
}
