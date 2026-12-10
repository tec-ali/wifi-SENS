import Foundation
import SwiftUI

/// Verwaltet alle Sensoren (z. B. „Unten“ und „Oben“) und den ausgewählten Sensor.
@MainActor
final class DeviceStore: ObservableObject {
    @Published private(set) var clients: [DeviceClient] = []
    @Published var selectedID: UUID? {
        didSet { UserDefaults.standard.set(selectedID?.uuidString, forKey: "selectedSensor") }
    }

    private let key = "sensors.v1"

    init() {
        var devices: [SensorDevice] = []
        if let data = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([SensorDevice].self, from: data) {
            devices = list
        } else if let old = UserDefaults.standard.string(forKey: "deviceHost"), !old.isEmpty {
            devices = [SensorDevice(name: "RuView", host: old)]   // Übernahme aus v1.1
        }
        clients = devices.map(makeClient)
        if let s = UserDefaults.standard.string(forKey: "selectedSensor"), let id = UUID(uuidString: s),
           devices.contains(where: { $0.id == id }) {
            selectedID = id
        } else {
            selectedID = devices.first?.id
        }
        save()
    }

    var selected: DeviceClient? { clients.first { $0.id == selectedID } ?? clients.first }

    var anyMotion: Bool { clients.contains { $0.live?.motion == true } }

    private func makeClient(_ d: SensorDevice) -> DeviceClient {
        let c = DeviceClient(device: d)
        c.onDeviceChange = { [weak self] _ in
            self?.save()
            self?.objectWillChange.send()
        }
        return c
    }

    @discardableResult
    func add(name: String, host: String) -> DeviceClient {
        if let existing = clients.first(where: { $0.host == host }) {
            selectedID = existing.id
            existing.connect()
            return existing
        }
        let c = makeClient(SensorDevice(name: name.isEmpty ? "Sensor \(clients.count + 1)" : name, host: host))
        clients.append(c)
        selectedID = c.id
        save()
        c.connect()
        return c
    }

    func remove(_ c: DeviceClient) {
        c.disconnect()
        clients.removeAll { $0.id == c.id }
        if selectedID == c.id { selectedID = clients.first?.id }
        save()
    }

    func move(from: IndexSet, to: Int) {
        clients.move(fromOffsets: from, toOffset: to)
        save()
    }

    func select(_ c: DeviceClient) {
        withAnimation(.snappy) { selectedID = c.id }
    }

    func connectAll() {
        for c in clients where c.state == .disconnected { c.connect() }
    }

    /// Gemeinsames ntfy-Thema aller Sensoren (falls schon eines gesetzt ist)
    var sharedTopic: String? {
        clients.map(\.device.ntfyTopic).first { !$0.isEmpty }
    }

    func save() {
        if let data = try? JSONEncoder().encode(clients.map(\.device)) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
