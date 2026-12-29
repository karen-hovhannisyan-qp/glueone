import CoreBluetooth
import Flutter
import UIKit
import UserNotifications

/// Flutter bridge for iOS. Same channel names and methods as the Android plugin.
public class GluOneSdkPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
    private var sink: FlutterEventSink?
    private var token: Int?
    private let nfc = NfcReader()
    private var engine: CgmEngine { CgmEngine.shared }

    public static func register(with registrar: FlutterPluginRegistrar) {
        let instance = GluOneSdkPlugin()
        let methods = FlutterMethodChannel(name: "gluone/sdk", binaryMessenger: registrar.messenger())
        registrar.addMethodCallDelegate(instance, channel: methods)
        let events = FlutterEventChannel(name: "gluone/sdk/events", binaryMessenger: registrar.messenger())
        events.setStreamHandler(instance)
        // Start immediately: when iOS relaunches the app for a Bluetooth event (state restoration), plugin
        // registration happens in application(_:didFinishLaunchingWithOptions:), which is exactly when the
        // CBCentralManager must be re-created.
        CgmEngine.shared.start()
    }

    public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        sink = events
        token = engine.addListener { [weak self] e in self?.sink?(e) }
        return nil
    }

    public func onCancel(withArguments arguments: Any?) -> FlutterError? {
        if let t = token { engine.removeListener(t) }
        token = nil
        sink = nil
        return nil
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "initialize":
            engine.start()
            engine.snapshot { result($0) }
        case "getState":
            engine.snapshot { result($0) }
        case "permissionStatus":
            permissionStatus { result($0) }
        case "requestPermissions":
            engine.requestBluetoothPermission { _ in
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
                    self.permissionStatus { m in DispatchQueue.main.async { result(m) } }
                }
            }
        case "isBluetoothOn":
            result(engine.isBluetoothOn)
        case "requestEnableBluetooth":
            result(false) // iOS shows the system power alert itself (CBCentralManagerOptionShowPowerAlertKey)
        case "isIgnoringBatteryOptimizations", "requestIgnoreBatteryOptimizations":
            result(true) // not applicable on iOS
        case "openAppSettings":
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            result(true)
        case "deviceInfo":
            result(["manufacturer": "Apple", "model": UIDevice.current.model, "sdk": UIDevice.current.systemVersion, "platform": "ios"])
        case "startPairing":
            guard let bsn = args["bsn"] as? String, !bsn.isEmpty else { return result(FlutterError(code: "bad_args", message: "bsn required", details: nil)) }
            engine.startPairing(bsn: bsn)
            result(nil)
        case "cancelPairing":
            engine.cancelPairing()
            result(nil)
        case "endSensor":
            engine.endSensor(force: args["force"] as? Bool ?? false) { result($0) }
        case "reconnect":
            engine.reconnectNow()
            result(nil)
        case "getReadings":
            let from = (args["fromMs"] as? NSNumber)?.int64Value ?? 0
            let to = (args["toMs"] as? NSNumber)?.int64Value ?? Int64.max
            engine.readings(from: from, to: to) { result($0) }
        case "getSensors":
            engine.sensors { result($0) }
        case "applySsnUpdate":
            guard let ssn = args["ssn"] as? String, !ssn.isEmpty else { return result(FlutterError(code: "bad_args", message: "ssn required", details: nil)) }
            engine.applySsnUpdate(ssn) { result($0) }
        case "markSsnVerified":
            engine.markSsnVerified()
            result(nil)
        case "setAlertConfig":
            engine.setAlertConfig(args)
            result(nil)
        case "configureCloud":
            engine.cloud.configure(baseUrl: args["baseUrl"] as? String, token: args["token"] as? String,
                                   userId: args["userId"] as? String, paused: args["paused"] as? Bool)
            result(true)
        case "pauseCloud":
            engine.cloud.pause(args["paused"] as? Bool ?? false)
            result(true)
        case "exportSensorKeys":
            engine.exportSensorKeys { result($0 ?? NSNull()) }
        case "importSensorKeys":
            engine.importSensorKeys(args) { result($0) }
        case "exportLogs":
            DispatchQueue.global().async {
                let path = self.engine.logger.export()
                DispatchQueue.main.async { result(path) }
            }
        case "cacheDir":
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("exports", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            result(dir.path)
        case "shareFile":
            result(share(path: args["path"] as? String, title: args["title"] as? String))
        case "isNfcAvailable":
            result(NfcReader.isAvailable)
        case "readNfc":
            let prompt = args["prompt"] as? String ?? "Hold your iPhone near the sensor applicator"
            nfc.read(prompt: prompt) { text, error in
                if let t = text { result(t) } else { result(FlutterError(code: error ?? "nfc_error", message: error, details: nil)) }
            }
        case "cancelNfc":
            nfc.cancel()
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func permissionStatus(_ done: @escaping ([String: Bool]) -> Void) {
        let bluetooth = CBManager.authorization == .allowedAlways
        UNUserNotificationCenter.current().getNotificationSettings { s in
            let notifications = s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
            done(["bluetooth": bluetooth, "notifications": notifications])
        }
    }

    private func share(path: String?, title: String?) -> Bool {
        guard let path = path, FileManager.default.fileExists(atPath: path) else { return false }
        let root = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first(where: { $0.isKeyWindow }) }
            .first?.rootViewController
        guard var top = root else { return false }
        while let presented = top.presentedViewController { top = presented }
        let vc = UIActivityViewController(activityItems: [URL(fileURLWithPath: path)], applicationActivities: nil)
        vc.title = title
        if let pop = vc.popoverPresentationController {
            pop.sourceView = top.view
            pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
        }
        top.present(vc, animated: true)
        return true
    }
}
