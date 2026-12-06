import CoreBluetooth
import Foundation

protocol BleLinkListener: AnyObject {
    func linkUp(mtu: Int, name: String, identifier: String)
    func linkNotification(_ data: Data)
    func linkDown(error: Error?, wasUp: Bool)
    func linkCentralState(_ state: CBManagerState)
    func linkDiscovered(_ peripheral: CBPeripheral, advertisement: [String: Any], rssi: Int)
    func linkRestored(_ peripherals: [CBPeripheral])
}

/// CoreBluetooth link to the transmitter. Fixes for the Yuwell iOS demo (see docs/BLE_DISCONNECTION_REPORT.md):
///  - I1: every 0x35 push is ACKed here, first, before anything else.
///  - I4: the protocol starts only after `didUpdateNotificationStateFor` confirms notifications are on.
///  - I5: state preservation/restoration (restore identifier) so iOS can relaunch us for BLE events.
///  - I6: runs on a dedicated serial queue, not the main queue.
///  - Writes go through a serial queue: with-response writes wait for `didWriteValueFor` (5 s timeout);
///    without-response writes respect `canSendWriteWithoutResponse`.
final class BleLink: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum State { case idle, connecting, setup, ready, disconnecting }

    static let restoreIdentifier = "com.gluone.sdk.central"

    private let queue: DispatchQueue
    private weak var listener: BleLinkListener?
    private let serviceUUID: CBUUID
    private let writeUUID: CBUUID
    private let readUUID: CBUUID
    private let ackBytes: Data
    private var central: CBCentralManager!

    private(set) var state: State = .idle
    private(set) var peripheral: CBPeripheral?
    private var expectedName = ""
    private var writeChar: CBCharacteristic?
    private var readChar: CBCharacteristic?
    private var ops: [Data] = []
    private var inFlight = false
    private var opTimer: DispatchWorkItem?
    private var setupTimer: DispatchWorkItem?
    private var consecutiveTimeouts = 0
    private var wasReady = false
    private var restoredPending = false

    var isUp: Bool { state == .ready }
    var centralState: CBManagerState { central.state }
    var isScanning: Bool { central.isScanning }

    init(queue: DispatchQueue, serviceUUID: String, writeUUID: String, readUUID: String, ack: Data, listener: BleLinkListener) {
        self.queue = queue
        self.serviceUUID = CBUUID(string: serviceUUID)
        self.writeUUID = CBUUID(string: writeUUID)
        self.readUUID = CBUUID(string: readUUID)
        self.ackBytes = ack
        self.listener = listener
        super.init()
        central = CBCentralManager(delegate: self, queue: queue, options: [
            CBCentralManagerOptionRestoreIdentifierKey: BleLink.restoreIdentifier,
            CBCentralManagerOptionShowPowerAlertKey: true,
        ])
    }

    // MARK: API (call on `queue`)

    func retrieve(identifier: String) -> CBPeripheral? {
        guard let uuid = UUID(uuidString: identifier) else { return nil }
        return central.retrievePeripherals(withIdentifiers: [uuid]).first
    }

    /// iOS connection requests never time out: the system keeps it pending and connects whenever the transmitter
    /// is in range, also in the background. This is the iOS equivalent of Android's autoConnect.
    func connect(_ p: CBPeripheral, expectedName: String) {
        guard central.state == .poweredOn else { return }
        if let old = peripheral, old.identifier != p.identifier { central.cancelPeripheralConnection(old) }
        peripheral = p
        self.expectedName = expectedName
        p.delegate = self
        state = .connecting
        central.connect(p, options: nil)
    }

    /// Re-attach a peripheral handed back by state restoration.
    func adopt(_ p: CBPeripheral, expectedName: String) {
        peripheral = p
        self.expectedName = expectedName
        p.delegate = self
        state = p.state == .connected ? .setup : .connecting
        restoredPending = true
        if central.state == .poweredOn { resumeRestored() }
    }

    func disconnect(_ reason: String) {
        guard let p = peripheral, state != .idle, state != .disconnecting else { return }
        wasReady = state == .ready
        state = .disconnecting
        clearOps()
        central.cancelPeripheralConnection(p)
    }

    /// Stop everything for this peripheral (sensor ended).
    func forget() {
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        peripheral = nil
        state = .idle
        clearOps()
    }

    func write(_ data: Data) {
        guard state == .ready else { return }
        ops.append(data)
        pump()
    }

    func startScan() {
        guard central.state == .poweredOn else { return }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func stopScan() {
        if central.isScanning { central.stopScan() }
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        listener?.linkCentralState(c.state)
        if c.state == .poweredOn {
            if restoredPending { resumeRestored() }
        } else if state != .idle {
            let up = state == .ready
            state = .idle
            clearOps()
            listener?.linkDown(error: nil, wasUp: up)
        }
    }

    func centralManager(_ c: CBCentralManager, willRestoreState dict: [String: Any]) {
        let ps = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        listener?.linkRestored(ps)
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        listener?.linkDiscovered(p, advertisement: advertisementData, rssi: RSSI.intValue)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        guard p == peripheral else { return }
        beginSetup(p)
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard p == peripheral else { return }
        state = .idle
        clearOps()
        listener?.linkDown(error: error, wasUp: false)
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p == peripheral else { return }
        let up = state == .ready || (state == .disconnecting && wasReady)
        state = .idle
        clearOps()
        listener?.linkDown(error: error, wasUp: up)
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard p == peripheral else { return }
        guard error == nil, let svc = p.services?.first(where: { $0.uuid == serviceUUID }) else {
            return disconnect("service not found")
        }
        p.discoverCharacteristics([writeUUID, readUUID], for: svc)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard p == peripheral else { return }
        writeChar = service.characteristics?.first(where: { $0.uuid == writeUUID })
        readChar = service.characteristics?.first(where: { $0.uuid == readUUID })
        guard error == nil, let r = readChar, writeChar != nil else { return disconnect("characteristics not found") }
        if r.isNotifying {
            becomeReady(p)
        } else {
            p.setNotifyValue(true, for: r)
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard p == peripheral, c.uuid == readUUID else { return }
        if error == nil && c.isNotifying { becomeReady(p) } else { disconnect("notifications not enabled") }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard p == peripheral, error == nil, c.uuid == readUUID, let v = c.value, let first = v.first else { return }
        if first == CgmOp.push && state == .ready {
            ops.insert(ackBytes, at: 0) // ACK first, unconditionally — the transmitter drops the link without it.
            pump()
        }
        listener?.linkNotification(v)
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard p == peripheral, inFlight else { return }
        opTimer?.cancel()
        opTimer = nil
        inFlight = false
        consecutiveTimeouts = 0
        pump()
    }

    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) {
        guard p == peripheral else { return }
        pump()
    }

    // MARK: internals

    private func resumeRestored() {
        restoredPending = false
        guard let p = peripheral else { return }
        switch p.state {
        case .connected: beginSetup(p)
        case .connecting: break
        default: central.connect(p, options: nil)
        }
    }

    private func beginSetup(_ p: CBPeripheral) {
        state = .setup
        setupTimer?.cancel()
        let t = DispatchWorkItem { [weak self] in
            guard let self = self, self.state == .setup else { return }
            self.disconnect("setup timeout")
        }
        setupTimer = t
        queue.asyncAfter(deadline: .now() + 20, execute: t)
        p.discoverServices([serviceUUID])
    }

    private func becomeReady(_ p: CBPeripheral) {
        guard state == .setup else { return }
        setupTimer?.cancel()
        setupTimer = nil
        state = .ready
        consecutiveTimeouts = 0
        let mtu = p.maximumWriteValueLength(for: .withoutResponse) + 3
        listener?.linkUp(mtu: mtu, name: expectedName, identifier: p.identifier.uuidString)
    }

    private func pump() {
        guard state == .ready, !inFlight, let p = peripheral, let ch = writeChar, !ops.isEmpty else { return }
        let withResponse = ch.properties.contains(.write)
        if !withResponse && !p.canSendWriteWithoutResponse { return } // resumes in peripheralIsReady
        let value = ops.removeFirst()
        p.writeValue(value, for: ch, type: withResponse ? .withResponse : .withoutResponse)
        if withResponse {
            inFlight = true
            let t = DispatchWorkItem { [weak self] in self?.opTimedOut() }
            opTimer = t
            queue.asyncAfter(deadline: .now() + 5, execute: t)
        } else {
            queue.async { [weak self] in self?.pump() }
        }
    }

    private func opTimedOut() {
        guard inFlight else { return }
        inFlight = false
        consecutiveTimeouts += 1
        if consecutiveTimeouts >= 2 { disconnect("writes timing out") } else { pump() }
    }

    private func clearOps() {
        ops.removeAll()
        inFlight = false
        opTimer?.cancel()
        opTimer = nil
        setupTimer?.cancel()
        setupTimer = nil
        writeChar = nil
        readChar = nil
    }
}
