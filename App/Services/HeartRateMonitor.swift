import CoreBluetooth
import Foundation
import Observation
import RunCore

/// Connects to any standard BLE heart-rate sensor (service 0x180D), e.g. a Huawei Band with HR broadcast on.
///
/// Reconnecting is cheap: iOS keeps a pending `connect` forever and completes it (also in the background)
/// when the band comes back in range, so on every disconnect we simply call `connect` again.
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
    var packetsLastMinute: Int { packetTimes.filter { $0 > Date().addingTimeInterval(-60) }.count }

    @ObservationIgnored var onPacket: (([UInt8], Date) -> Void)?
    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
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
        status = "Forgotten. Searching…"
        connectBestEffort()
    }

    private func connectBestEffort() {
        guard let c = central, c.state == .poweredOn else { return }
        if let p = peripheral, p.state == .connected || p.state == .connecting { return }
        if let id = savedID, let p = c.retrievePeripherals(withIdentifiers: [id]).first {
            connect(p, note: "Waiting for \(p.name ?? "band")…")
            return
        }
        // The band is often already connected to iOS for Huawei Health, and connected devices stop advertising.
        if let p = c.retrieveConnectedPeripherals(withServices: [Self.hrService]).first {
            connect(p, note: "Connecting to \(p.name ?? "band")…")
            return
        }
        status = "Searching for a heart-rate broadcast…"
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
        if let id = savedID, p.identifier != id { return }
        c.stopScan()
        connect(p, note: "Connecting to \(p.name ?? "band")…")
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        status = "Connected, looking for heart rate…"
        p.discoverServices([Self.hrService])
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        status = "Couldn't connect, retrying…"
        c.connect(p, options: nil)
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p == peripheral else { return }
        status = "Band disconnected, will reconnect when it's back"
        c.connect(p, options: nil)
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = p.services?.first(where: { $0.uuid == Self.hrService }) else {
            // This device (e.g. the band's normal Huawei Health link) has no HR service right now.
            status = "No heart-rate service. Turn on HR broadcast on the band."
            central?.cancelPeripheralConnection(p)
            peripheral = nil
            if savedID == p.identifier { savedID = nil }
            central?.scanForPeripherals(withServices: [Self.hrService], options: nil)
            return
        }
        p.discoverCharacteristics([Self.hrMeasurement], for: service)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let ch = service.characteristics?.first(where: { $0.uuid == Self.hrMeasurement }) else { return }
        p.setNotifyValue(true, for: ch)
        savedID = p.identifier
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
