import CoreBluetooth
import Foundation

/// Connects to AEI-03 pens and listens for dose messages. It only subscribes to
/// notifications; it never writes anything to the pen.
final class BLEManager: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let service = CBUUID(string: "6E4056CD-B5A3-F393-E0A9-E50E24DCCA9E")
    static let tx = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")      // pen -> phone (notify)
    static let complete: [UInt8] = [0xD0, 0xB4, 0xC8, 0xEB, 0xCD, 0xEA, 0xB3, 0xC9] // "write complete"

    @Published var state = "Starting…"
    @Published var connected: Set<UUID> = []
    @Published var discovered: [CBPeripheral] = []
    @Published var scanning = false
    @Published var rawLog: [String] = []

    struct PendingMove {
        let start: Int
        let target: Int
        let ts: Date
        let work: DispatchWorkItem
    }

    let store: DoseStore
    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var buffers: [UUID: [UInt8]] = [:]
    private var pending: [UUID: PendingMove] = [:]

    init(store: DoseStore) {
        self.store = store
        super.init()
        // The restore identifier lets iOS relaunch PenLog in the background when a known pen connects.
        central = CBCentralManager(delegate: self, queue: nil, options: [
            CBCentralManagerOptionRestoreIdentifierKey: "com.riptidesupplies.penlog.central",
            CBCentralManagerOptionShowPowerAlertKey: true
        ])
    }

    private var knownIDs: [UUID] {
        store.data.pens.keys.compactMap { UUID(uuidString: $0) }
    }

    // MARK: - Central

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn:
            state = knownIDs.isEmpty ? "No pen added yet" : "Waiting for pen"
            reconnectKnown()
        case .poweredOff: state = "Bluetooth is off"
        case .unauthorized: state = "Bluetooth permission denied"
        default: state = "Bluetooth unavailable"
        }
    }

    func centralManager(_ c: CBCentralManager, willRestoreState dict: [String: Any]) {
        if let ps = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] {
            for p in ps {
                peripherals[p.identifier] = p
                p.delegate = self
            }
        }
    }

    /// Issues a pending connect for every known pen. iOS keeps it open with no timeout and
    /// completes it whenever the pen wakes up and advertises, even with the app in the background.
    func reconnectKnown() {
        guard central.state == .poweredOn else { return }
        for p in central.retrievePeripherals(withIdentifiers: knownIDs) {
            peripherals[p.identifier] = p
            p.delegate = self
            switch p.state {
            case .connected:
                connected.insert(p.identifier)
                discover(p)
            case .connecting:
                break
            default:
                central.connect(p, options: nil)
            }
        }
    }

    func startScan() {
        guard central.state == .poweredOn else { return }
        discovered = []
        scanning = true
        central.scanForPeripherals(withServices: nil, options: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.stopScan() }
    }

    func stopScan() {
        if scanning {
            central.stopScan()
            scanning = false
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData ad: [String: Any], rssi RSSI: NSNumber) {
        let name = p.name ?? (ad[CBAdvertisementDataLocalNameKey] as? String) ?? ""
        let svcs = ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        guard name.hasPrefix("QTLT") || svcs.contains(BLEManager.service) else { return }
        if !discovered.contains(where: { $0.identifier == p.identifier }) {
            discovered.append(p)
        }
    }

    func addPen(_ p: CBPeripheral) {
        stopScan()
        store.ensurePen(p.identifier.uuidString)
        peripherals[p.identifier] = p
        p.delegate = self
        central.connect(p, options: nil)
        state = "Connecting…"
    }

    func forget(_ id: String) {
        if let u = UUID(uuidString: id), let p = peripherals[u] {
            central.cancelPeripheralConnection(p)
            peripherals[u] = nil
        }
        store.removePen(id)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        connected.insert(p.identifier)
        buffers[p.identifier] = []
        state = "Connected to \(store.penName(p.identifier.uuidString))"
        log("Connected")
        discover(p)
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        if store.data.pens[p.identifier.uuidString] != nil { central.connect(p, options: nil) }
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        connected.remove(p.identifier)
        finalize(p.identifier, timedOut: true)
        log("Disconnected")
        if connected.isEmpty { state = "Waiting for pen" }
        // Re-arm the pending connection so the next wake-up is caught automatically.
        if store.data.pens[p.identifier.uuidString] != nil { central.connect(p, options: nil) }
    }

    // MARK: - Peripheral

    private func discover(_ p: CBPeripheral) {
        p.delegate = self
        p.discoverServices([BLEManager.service])
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == BLEManager.service }) else { return }
        p.discoverCharacteristics([BLEManager.tx], for: s)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard let ch = s.characteristics?.first(where: { $0.uuid == BLEManager.tx }) else { return }
        p.setNotifyValue(true, for: ch)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        if let e = error { log("Notify error: \(e.localizedDescription)") } else { log("Listening for doses") }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard let v = ch.value else { return }
        onPacket([UInt8](v), id: p.identifier)
    }

    // MARK: - Parsing
    // Pen sends GBK text "当前位置：<start>，目标位置：<target>\r\n" then "写入完成" (no line ending).
    // GBK trail bytes are >= 0x40, so ASCII digit runs are unambiguous.

    private func onPacket(_ b: [UInt8], id: UUID) {
        log("RX " + b.map { String(format: "%02X", $0) }.joined(separator: " "))
        if b.count >= 8 && Array(b.prefix(8)) == BLEManager.complete {
            finalize(id, timedOut: false)
            return
        }
        var buf = (buffers[id] ?? []) + b
        while let i = crlf(buf) {
            let line = Array(buf[..<i])
            buf = Array(buf[(i + 2)...])
            let nums = digitRuns(line)
            if nums.count >= 2 { onMove(id, start: nums[0], target: nums[1]) }
        }
        if buf.count > 256 { buf = [] }
        buffers[id] = buf
    }

    private func crlf(_ a: [UInt8]) -> Int? {
        guard a.count >= 2 else { return nil }
        for i in 0..<(a.count - 1) where a[i] == 0x0D && a[i + 1] == 0x0A { return i }
        return nil
    }

    private func digitRuns(_ a: [UInt8]) -> [Int] {
        var out: [Int] = []
        var cur = ""
        for b in a {
            if b >= 0x30 && b <= 0x39 {
                cur.append(Character(UnicodeScalar(b)))
            } else if !cur.isEmpty {
                if let n = Int(cur) { out.append(n) }
                cur = ""
            }
        }
        if let n = Int(cur) { out.append(n) }
        return out
    }

    private func onMove(_ id: UUID, start: Int, target: Int) {
        if pending[id] != nil { finalize(id, timedOut: true) }
        store.checkGap(pen: id.uuidString, start: start)
        let work = DispatchWorkItem { [weak self] in self?.finalize(id, timedOut: true) }
        pending[id] = PendingMove(start: start, target: target, ts: Date(), work: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: work)
        state = "Dosing…"
    }

    private func finalize(_ id: UUID, timedOut: Bool) {
        guard let p = pending.removeValue(forKey: id) else { return }
        p.work.cancel()
        store.logLive(pen: id.uuidString, start: p.start, target: p.target, ts: p.ts, timedOut: timedOut)
        if connected.contains(id) { state = "Connected to \(store.penName(id.uuidString))" }
    }

    private func log(_ s: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        rawLog.append(f.string(from: Date()) + "  " + s)
        if rawLog.count > 300 { rawLog.removeFirst(rawLog.count - 300) }
    }
}
