import Foundation
import CoreBluetooth

/// Connects a RuView sensor to WiFi via Bluetooth.
@MainActor
final class BLEProvisioner: NSObject, ObservableObject {
    static let serviceUUID  = CBUUID(string: "7A3E0001-5E1B-4C5A-9F2D-52557669657E")
    static let ctrlUUID     = CBUUID(string: "7A3E0002-5E1B-4C5A-9F2D-52557669657E")
    static let statusUUID   = CBUUID(string: "7A3E0003-5E1B-4C5A-9F2D-52557669657E")
    static let networksUUID = CBUUID(string: "7A3E0004-5E1B-4C5A-9F2D-52557669657E")

    struct FoundSensor: Identifiable {
        let id: UUID
        let name: String
        var rssi: Int
        let peripheral: CBPeripheral
    }

    struct ProvStatus: Decodable, Equatable {
        var state: String
        var ip: String
        var ssid: String
        var msg: String
        var name: String
        var fw: String
    }

    private struct BLENetwork: Decodable {
        var s: String
        var r: Int
        var e: Int
    }

    enum Phase: Equatable {
        case idle
        case bluetoothUnavailable(String)
        case searching
        case connecting
        case ready
        case wifiScanning
        case wifiConnecting(String)
        case success(ip: String)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var sensors: [FoundSensor] = []
    @Published private(set) var networks: [WiFiNetwork] = []
    @Published private(set) var status: ProvStatus?
    @Published private(set) var connectedName: String?

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var ctrl: CBCharacteristic?
    private var statusChar: CBCharacteristic?
    private var networksChar: CBCharacteristic?
    private var wantScan = false

    func startSearch() {
        sensors = []
        wantScan = true
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
        } else {
            beginScanIfPossible()
        }
    }

    func stopSearch() {
        wantScan = false
        central?.stopScan()
        if phase == .searching { phase = .idle }
    }

    private func beginScanIfPossible() {
        guard let central, wantScan else { return }
        switch central.state {
        case .poweredOn:
            phase = .searching
            central.scanForPeripherals(withServices: [Self.serviceUUID],
                                       options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        case .poweredOff:
            phase = .bluetoothUnavailable(L("Bluetooth is turned off."))
        case .unauthorized:
            phase = .bluetoothUnavailable(L("Bluetooth access not allowed (iOS Settings → RuView)."))
        case .unsupported:
            phase = .bluetoothUnavailable(L("Bluetooth is not supported."))
        default:
            break
        }
    }

    func connect(_ s: FoundSensor) {
        stopSearch()
        phase = .connecting
        connectedName = s.name
        peripheral = s.peripheral
        s.peripheral.delegate = self
        central?.connect(s.peripheral)
    }

    func disconnect() {
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil
        ctrl = nil
        statusChar = nil
        networksChar = nil
        status = nil
        networks = []
        phase = .idle
    }

    func scanWiFi() {
        send(["cmd": "scan", "lang": Lang.sensorCode])
    }

    func connectWiFi(ssid: String, password: String) {
        phase = .wifiConnecting(ssid)
        send(["cmd": "connect", "ssid": ssid, "pass": password, "lang": Lang.sensorCode])
    }

    private func send(_ dict: [String: String]) {
        guard let p = peripheral, let c = ctrl,
              let data = try? JSONSerialization.data(withJSONObject: dict) else { return }
        p.writeValue(data, for: c, type: .withResponse)
    }

    private func handleStatus(_ s: ProvStatus) {
        status = s
        switch s.state {
        case "scanning": phase = .wifiScanning
        case "scanned":
            if let p = peripheral, let n = networksChar { p.readValue(for: n) }
            phase = .ready
        case "connecting": phase = .wifiConnecting(s.ssid)
        case "connected": if !s.ip.isEmpty { phase = .success(ip: s.ip) }
        case "failed": phase = .failed(s.msg.isEmpty ? L("Connection failed") : s.msg)
        default: if phase == .connecting { phase = .ready }
        }
    }
}

extension BLEProvisioner: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated { self.beginScanIfPossible() }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? "RuView"
        let rssi = RSSI.intValue
        MainActor.assumeIsolated {
            if let i = self.sensors.firstIndex(where: { $0.id == peripheral.identifier }) {
                self.sensors[i].rssi = rssi
            } else {
                self.sensors.append(FoundSensor(id: peripheral.identifier, name: name, rssi: rssi, peripheral: peripheral))
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([BLEProvisioner.serviceUUID])
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { self.phase = .failed(L("Bluetooth connection failed")) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            switch self.phase {
            case .success, .idle, .failed: break
            default: self.phase = .failed(L("Bluetooth connection lost"))
            }
        }
    }
}

extension BLEProvisioner: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let svc = peripheral.services?.first(where: { $0.uuid == BLEProvisioner.serviceUUID }) else {
            MainActor.assumeIsolated { self.phase = .failed(L("RuView service not found")) }
            return
        }
        peripheral.discoverCharacteristics([BLEProvisioner.ctrlUUID, BLEProvisioner.statusUUID, BLEProvisioner.networksUUID], for: svc)
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            for c in service.characteristics ?? [] {
                switch c.uuid {
                case BLEProvisioner.ctrlUUID: self.ctrl = c
                case BLEProvisioner.statusUUID: self.statusChar = c
                case BLEProvisioner.networksUUID: self.networksChar = c
                default: break
                }
            }
            guard self.ctrl != nil, let st = self.statusChar else {
                self.phase = .failed(L("Sensor firmware too old – please update"))
                return
            }
            peripheral.setNotifyValue(true, for: st)
            peripheral.readValue(for: st)
            self.phase = .ready
            self.scanWiFi()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        MainActor.assumeIsolated {
            if characteristic.uuid == BLEProvisioner.statusUUID,
               let s = try? JSONDecoder().decode(ProvStatus.self, from: data) {
                self.handleStatus(s)
            } else if characteristic.uuid == BLEProvisioner.networksUUID,
                      let list = try? JSONDecoder().decode([BLENetwork].self, from: data) {
                self.networks = list.map { WiFiNetwork(ssid: $0.s, rssi: $0.r, channel: 0, secure: $0.e != 0) }
                    .sorted { $0.rssi > $1.rssi }
            }
        }
    }
}
