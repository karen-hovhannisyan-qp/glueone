import Foundation
import Security
import UIKit

/// Uploads readings to the Glu-One server from the native engine (mirror of CloudUploader.kt), so family
/// followers get readings and alerts while the app runs in the background for Bluetooth events.
/// The session token lives in the Keychain (readable after first unlock, never synced to other devices).
final class CloudUploader {
    private let defaults = UserDefaults.standard
    private let queue = DispatchQueue(label: "com.gluone.sdk.cloud")
    private var pending: DispatchWorkItem?
    private let log: (String) -> Void

    private static let urlKey = "gluone.cloud.url"
    private static let service = "com.gluone.sdk.cloud"

    init(log: @escaping (String) -> Void) {
        self.log = log
    }

    private var baseUrl: String? { defaults.string(forKey: Self.urlKey) }
    private var token: String? { Keychain.read(service: Self.service, account: "token") }
    var isConfigured: Bool { baseUrl != nil && token != nil }

    func configure(baseUrl: String?, token: String?) {
        if let u = baseUrl, !u.isEmpty, let t = token, !t.isEmpty {
            defaults.set(u.hasSuffix("/") ? String(u.dropLast()) : u, forKey: Self.urlKey)
            Keychain.write(service: Self.service, account: "token", value: t)
        } else {
            defaults.removeObject(forKey: Self.urlKey)
            Keychain.delete(service: Self.service, account: "token")
        }
    }

    /// `fetch(afterId)` returns the next readings of the sensor; the engine runs it on its own queue.
    func schedule(serialName: String, delay: TimeInterval = 5, fetch: @escaping (Int) -> [CgmReading]) {
        guard isConfigured else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.uploadAll(serialName: serialName, fetch: fetch) }
        pending = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func uploadAll(serialName: String, fetch: (Int) -> [CgmReading]) {
        guard let base = baseUrl, let token = token else { return }
        let serial = serialName.hasPrefix("Anytime") ? String(serialName.dropFirst(7)) : serialName
        guard serial.count == 10, serial.allSatisfy({ $0.isASCII && $0.isNumber }) else { return }
        let progressKey = "gluone.cloud.last.\(serial)"

        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "gluone-upload") {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        defer { if task != .invalid { UIApplication.shared.endBackgroundTask(task) } }

        for _ in 0..<20 {
            let after = defaults.object(forKey: progressKey) as? Int ?? -1
            let batch = fetch(after)
            guard let last = batch.last else { return }
            let readings: [[String: Any]] = batch.map {
                ["id": $0.glucoseId, "t": $0.timeMs, "mgdl": $0.mgdl.map { $0 as Any } ?? NSNull(), "trend": $0.trend, "error": $0.errorCode]
            }
            guard let body = try? JSONSerialization.data(withJSONObject: ["sensorSerial": serial, "readings": readings]) else { return }
            let code = post(url: "\(base)/v1/sync/readings", token: token, body: body)
            switch code {
            case 200..<300:
                defaults.set(last.glucoseId, forKey: progressKey)
            case 401:
                log("upload rejected: signed out on the server; stopping uploads until the app signs in again")
                configure(baseUrl: nil, token: nil)
                return
            default:
                log("upload failed (\(code)); will retry with the next reading")
                return
            }
        }
    }

    private func post(url: String, token: String, body: Data) -> Int {
        guard let u = URL(string: url) else { return -1 }
        var req = URLRequest(url: u, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = body
        let done = DispatchSemaphore(value: 0)
        var status = -1
        URLSession.shared.dataTask(with: req) { _, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode ?? -1
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 25)
        return status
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
