import CoreBluetooth
import Foundation
import Observation
import RunCore

/// Connects to any standard BLE heart-rate sensor (service 0x180D), e.g. a Huawei Band with HR broadcast on.
///
/// Reconnecting is cheap: iOS keeps a pending `connect` forever and completes it (also in the background)
/// when the band comes back in range, so on every disconnect we simply call `connect` again.
struct FoundDevice: Identifiable, Equatable {
    let id: UUID
    var name: String
    /// nil = already connected to the iPhone (so not advertising), which is usually your own band.
    var rssi: Int?
}

@Observable
final class HeartRateMonitor: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let hrService = CBUUID(string: "180D")
    static let hrMeasurement = CBUUID(string: "2A37")
    private static let savedKey = "band.id"

    var status = "Not started"
    var deviceName: String?
    var bpm: Int?
    var lastPacket: Date?
    var bluetoothOn = false
    /// Heart-rate devices seen while unpaired. Other people's sensors show up too, so the user picks.
    var found: [FoundDevice] = []
    var packetsLastMinute: Int { packetTimes.filter { $0 > Date().addingTimeInterval(-60) }.count }

    @ObservationIgnored var onPacket: (([UInt8], Date) -> Void)?
    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var candidates: [UUID: CBPeripheral] = [:]
    /// Only true during a live heart-rate run or while pairing. The band can be linked to Huawei Health or broadcasting,
    /// never both, so RunWatch leaves Bluetooth alone the rest of the time.
    @ObservationIgnored private var wanted = false
    private var packetTimes: [Date] = []

    var savedID: UUID? {
        get { UserDefaults.standard.string(forKey: Self.savedKey).flatMap(UUID.init(uuidString:)) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: Self.savedKey) }
    }

    var isPaired: Bool { savedID != nil }
    var isStreaming: Bool { lastPacket.map { Date().timeIntervalSince($0) < 5 } ?? false }

    /// Creates the Bluetooth manager (shows the permission prompt the first time).
    /// The restore identifier lets iOS relaunch RunWatch for band events if it was killed mid-run.
    func activate() {
        wanted = true
        guard central == nil else {
            connectBestEffort()
            return
        }
        status = "Starting Bluetooth…"
        central = CBCentralManager(delegate: self, queue: nil,
                                   options: [CBCentralManagerOptionRestoreIdentifierKey: "runwatch.central"])
    }

    func forget() {
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil
        savedID = nil
        deviceName = nil
        bpm = nil
        lastPacket = nil
        found = []
        candidates = [:]
        connectBestEffort()
    }

    /// Lets go of the band: stops searching and drops RunWatch's connection, so it can go back to Huawei Health.
    func stop() {
        wanted = false
        central?.stopScan()
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil
        lastPacket = nil
        found = []
        candidates = [:]
        status = isPaired ? "Idle (connects during live heart-rate runs)" : "Not paired"
    }

    /// Connects to a device the user picked from `found`; it becomes the saved band once its HR data arrives.
    func pair(_ id: UUID) {
        guard let p = candidates[id] else { return }
        central?.stopScan()
        if let old = peripheral, old != p { central?.cancelPeripheralConnection(old) }
        connect(p, note: "Connecting to \(p.name ?? "device")…")
    }

    private func remember(_ p: CBPeripheral, rssi: Int?) {
        candidates[p.identifier] = p
        let d = FoundDevice(id: p.identifier, name: p.name ?? "Unnamed sensor", rssi: rssi)
        if let i = found.firstIndex(where: { $0.id == d.id }) { found[i] = d } else { found.append(d) }
    }

    private func connectBestEffort() {
        guard wanted, let c = central, c.state == .poweredOn else { return }
        if let p = peripheral, p.state == .connected || p.state == .connecting { return }
        if let id = savedID {
            if let p = c.retrievePeripherals(withIdentifiers: [id]).first {
                connect(p, note: "Waiting for \(p.name ?? "band")…")
                return
            }
            status = "Searching for your band…"
        } else {
            // Never auto-connect: any HR device in range (a stranger's watch) would do. List them instead.
            // The band is often already connected to iOS for Huawei Health, and connected devices stop advertising.
            for p in c.retrieveConnectedPeripherals(withServices: [Self.hrService]) { remember(p, rssi: nil) }
            status = "Pick your band from the list"
        }
        c.scanForPeripherals(withServices: [Self.hrService], options: nil)
    }

    private func connect(_ p: CBPeripheral, note: String) {
        peripheral = p
        p.delegate = self
        deviceName = p.name
        status = note
        central?.connect(p, options: nil)
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        bluetoothOn = c.state == .poweredOn
        switch c.state {
        case .poweredOn: connectBestEffort()
        case .unauthorized: status = "Bluetooth permission denied (Settings › RunWatch)"
        case .poweredOff: status = "Bluetooth is off"
        case .unsupported: status = "Bluetooth LE not available"
        default: status = "Bluetooth not ready"
        }
    }

    func centralManager(_ c: CBCentralManager, willRestoreState dict: [String: Any]) {
        if let p = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first {
            peripheral = p
            p.delegate = self
            deviceName = p.name
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard let id = savedID else {
            remember(p, rssi: rssi.intValue)
            return
        }
        guard p.identifier == id else { return }
        c.stopScan()
        connect(p, note: "Connecting to \(p.name ?? "band")…")
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        status = "Connected, looking for heart rate…"
        p.discoverServices([Self.hrService])
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard wanted, p == peripheral else { return }
        status = "Couldn't connect, retrying…"
        c.connect(p, options: nil)
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard wanted, p == peripheral else { return }
        status = "Band stopped broadcasting. Reconnects when you open HR Data Broadcasts again."
        c.connect(p, options: nil)
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = p.services?.first(where: { $0.uuid == Self.hrService }) else {
            // The band is linked to Huawei Health, not broadcasting. Wait for its broadcast instead of holding on.
            status = "Band isn't broadcasting. Open HR Data Broadcasts on the band."
            central?.cancelPeripheralConnection(p)
            peripheral = nil
            if wanted { central?.scanForPeripherals(withServices: [Self.hrService], options: nil) }
            return
        }
        p.discoverCharacteristics([Self.hrMeasurement], for: service)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let ch = service.characteristics?.first(where: { $0.uuid == Self.hrMeasurement }) else { return }
        p.setNotifyValue(true, for: ch)
        savedID = p.identifier
        central?.stopScan()
        found = []
        candidates = [:]
        deviceName = p.name
        status = "Connected to \(p.name ?? "band")"
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard let data = ch.value else { return }
        let now = Date()
        let bytes = [UInt8](data)
        if let m = HeartRateParser.parse(bytes), m.bpm > 0 { bpm = m.bpm }
        lastPacket = now
        packetTimes.append(now)
        if packetTimes.count > 120 { packetTimes.removeFirst(packetTimes.count - 120) }
        onPacket?(bytes, now)
    }
}
