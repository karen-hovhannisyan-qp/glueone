import Foundation
import Security
import UIKit

/// Uploads readings to the Glu-One server from the native engine (mirror of CloudUploader.kt and UploadQueue.kt), so
/// family followers get readings and alerts while the app runs in the background for Bluetooth events.
/// The session token lives in the Keychain (readable after first unlock, never synced to other devices).
///
/// Progress is kept per sensor ("last uploaded glucoseId"). A sensor stays on the waiting list until all its readings
/// are stored, also when it has ended in the meantime. The sensor with the newest reading goes first, so family alerts
/// never wait for an older one. If the server refuses a sensor's readings as invalid it leaves the list until its next
/// reading.
///
/// Paused: consent to storing health data is withdrawn. No reading is sent; each new reading only makes the phone ask
/// the server, with an empty upload, whether consent has been given again. So uploads and family alerts come back by
/// themselves when that happens on another phone.
final class CloudUploader {
    private enum Outcome { case stored, signedOut, consentWithdrawn, refused, retry }

    private let defaults = UserDefaults.standard
    private let queue = DispatchQueue(label: "com.gluone.sdk.cloud")
    private var pending: DispatchWorkItem?
    private let log: (String) -> Void
    private let fetch: (_ sensorId: Int64, _ afterId: Int) -> [CgmReading]
    private let lock = NSRecursiveLock()
    /// Counts changes made by the app, so that a late answer from the server doesn't undo a newer decision.
    private var generation = 0
    /// Counts the calls of `schedule` per entry, so that a reading that arrives during its upload isn't forgotten.
    private var added: [String: Int] = [:]

    private static let urlKey = "gluone.cloud.url"
    private static let pausedKey = "gluone.cloud.paused"
    private static let waitingKey = "gluone.cloud.waiting"
    private static let userKey = "gluone.cloud.user"
    private static let service = "com.gluone.sdk.cloud"

    /// `fetch` returns the next readings of a sensor; the engine runs it on its own queue.
    init(fetch: @escaping (_ sensorId: Int64, _ afterId: Int) -> [CgmReading], log: @escaping (String) -> Void) {
        self.fetch = fetch
        self.log = log
    }

    private var baseUrl: String? { defaults.string(forKey: Self.urlKey) }
    private var token: String? { Keychain.read(service: Self.service, account: "token") }
    private var isPaused: Bool { defaults.bool(forKey: Self.pausedKey) }
    /// "sensorId:serial"
    private var waiting: [String] { defaults.stringArray(forKey: Self.waitingKey) ?? [] }
    var isConfigured: Bool { baseUrl != nil && token != nil }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// `paused`: consent to storing health data is withdrawn. Nil keeps the current state.
    /// `userId` owns what is waiting: it stays when the same person signs in again, and never goes to somebody else.
    func configure(baseUrl: String?, token: String?, userId: String?, paused: Bool?) {
        locked {
            generation += 1
            if let u = baseUrl, !u.isEmpty, let t = token, !t.isEmpty {
                let owner = defaults.string(forKey: Self.userKey)
                let user = userId.flatMap { $0.isEmpty ? nil : $0 }
                let same = user == nil || owner == nil ? t == self.token : user == owner
                if !same { defaults.removeObject(forKey: Self.waitingKey) }
                if user != nil || !same { defaults.set(user, forKey: Self.userKey) }
                defaults.set(u.hasSuffix("/") ? String(u.dropLast()) : u, forKey: Self.urlKey)
                Keychain.write(service: Self.service, account: "token", value: t)
                if let p = paused { defaults.set(p, forKey: Self.pausedKey) }
            } else {
                for key in [Self.urlKey, Self.pausedKey] { defaults.removeObject(forKey: key) }
                Keychain.delete(service: Self.service, account: "token")
            }
        }
        catchUp()
    }

    func pause(_ paused: Bool) {
        locked {
            generation += 1
            defaults.set(paused, forKey: Self.pausedKey)
        }
        catchUp()
    }

    func schedule(sensorId: Int64, serialName: String, delay: TimeInterval = 5) {
        let serial = serialName.hasPrefix("Anytime") ? String(serialName.dropFirst(7)) : serialName
        guard serial.count == 10, serial.allSatisfy({ $0.isASCII && $0.isNumber }) else { return }
        let added: Bool = locked {
            guard isConfigured else { return false }
            let entry = "\(sensorId):\(serial)"
            if waiting.first != entry { defaults.set([entry] + waiting.filter { $0 != entry }, forKey: Self.waitingKey) }
            added[entry, default: 0] += 1
            return true
        }
        if added { run(delay: delay) }
    }

    /// Sends what is still waiting, also when no sensor is running that would trigger the next upload.
    private func catchUp() {
        if isConfigured, !isPaused, !waiting.isEmpty { run(delay: 1) }
    }

    private func run(delay: TimeInterval) {
        let work = DispatchWorkItem { [weak self] in self?.uploadWaiting() }
        locked {
            pending?.cancel()
            pending = work
        }
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Runs `body` only if the app hasn't changed anything since this upload started.
    private func change(_ started: Int, _ body: () -> Void) -> Bool {
        locked {
            guard generation == started else { return false }
            body()
            return true
        }
    }

    private func uploadWaiting() {
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "gluone-upload") {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        defer { if task != .invalid { UIApplication.shared.endBackgroundTask(task) } }

        let started = locked { generation }
        for entry in waiting {
            let parts = entry.split(separator: ":")
            guard parts.count == 2, let sensorId = Int64(parts[0]) else { continue }
            let serial = String(parts[1])
            if isPaused {
                // Empty: asks whether consent has been given again without sending health data.
                guard send(serial: serial, readings: [], started: started) == .stored,
                      change(started, { defaults.set(false, forKey: Self.pausedKey) }) else { return }
            }
            let before = locked { added[entry] }
            let outcome = uploadAll(sensorId: sensorId, serial: serial, started: started)
            guard outcome == .stored || outcome == .refused else { return }
            _ = change(started) {
                if added[entry] == before { defaults.set(waiting.filter { $0 != entry }, forKey: Self.waitingKey) }
            }
        }
    }

    /// `.stored` when every reading of the sensor is on the server.
    private func uploadAll(sensorId: Int64, serial: String, started: Int) -> Outcome {
        let progressKey = "gluone.cloud.last.\(serial)"
        for _ in 0..<20 {
            let batch = fetch(sensorId, defaults.object(forKey: progressKey) as? Int ?? -1)
            guard let last = batch.last else { return .stored }
            let outcome = send(serial: serial, readings: batch, started: started)
            guard outcome == .stored else { return outcome }
            defaults.set(last.glucoseId, forKey: progressKey)
        }
        return .retry
    }

    private func send(serial: String, readings: [CgmReading], started: Int) -> Outcome {
        let target: (String, String)? = locked {
            guard generation == started, let base = baseUrl, let token = token else { return nil }
            return (base, token)
        }
        guard let (base, token) = target else { return .retry }
        let rows: [[String: Any]] = readings.map {
            ["id": $0.glucoseId, "t": $0.timeMs, "mgdl": $0.mgdl.map { $0 as Any } ?? NSNull(), "trend": $0.trend, "error": $0.errorCode]
        }
        guard let body = try? JSONSerialization.data(withJSONObject: ["sensorSerial": serial, "readings": rows]) else { return .refused }
        let (status, error) = post(url: "\(base)/v1/sync/readings", token: token, body: body)
        let outcome = Self.outcome(status: status, error: error)
        switch outcome {
        case .stored:
            break
        case .signedOut:
            log("upload rejected: signed out on the server; stopping uploads until the app signs in again")
            _ = change(started) { configure(baseUrl: nil, token: nil, userId: nil, paused: nil) }
        case .consentWithdrawn:
            _ = change(started) {
                if !isPaused { log("upload rejected: consent to health data withdrawn; pausing until it is given again") }
                defaults.set(true, forKey: Self.pausedKey)
            }
        case .refused, .retry:
            log("upload failed (\(status)); will retry with the next reading")
        }
        return outcome
    }

    /// Only our server's own code pauses the uploads: a public Wi-Fi's sign-in page can answer 403 as well.
    private static func outcome(status: Int, error: String?) -> Outcome {
        if (200..<300).contains(status) { return .stored }
        if status == 401 { return .signedOut }
        if status == 400 { return .refused } // a reading the server never accepts
        return status == 403 && error == "consent_withdrawn" ? .consentWithdrawn : .retry
    }

    /// The HTTP status (-1 when the server couldn't be reached) and our server's error code, if any.
    private func post(url: String, token: String, body: Data) -> (Int, String?) {
        guard let u = URL(string: url) else { return (-1, nil) }
        var req = URLRequest(url: u, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = body
        let done = DispatchSemaphore(value: 0)
        var status = -1
        var error: String?
        URLSession.shared.dataTask(with: req) { data, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode ?? -1
            if status >= 400, let data = data, let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                error = json["error"] as? String
            }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 25)
        return (status, error)
    }
}

enum Keychain {
    private static func query(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func write(service: String, account: String, value: String) {
        delete(service: service, account: account)
        var q = query(service, account)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static func read(service: String, account: String) -> String? {
        var q = query(service, account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func delete(service: String, account: String) {
        SecItemDelete(query(service, account) as CFDictionary)
    }
}
