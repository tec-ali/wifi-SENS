import Foundation
import Network

struct FoundDevice: Identifiable, Hashable {
    let host: String
    let name: String
    let firmware: String
    let setupMode: Bool
    var id: String { host }
}

/// Finds RuView sensors in the local /24 network (no Bonjour/multicast entitlement needed).
@MainActor
final class Discovery: ObservableObject {
    @Published private(set) var devices: [FoundDevice] = []
    @Published private(set) var scanning = false
    @Published private(set) var progress: Double = 0

    func scan() async {
        guard !scanning else { return }
        scanning = true
        progress = 0
        devices = []
        defer { scanning = false }

        var hosts: [String] = ["192.168.4.1"]   // setup hotspot
        if let ip = PhoneNetwork.wifiIPv4() {
            let parts = ip.split(separator: ".")
            if parts.count == 4 {
                let prefix = parts[0...2].joined(separator: ".")
                hosts += (1...254).map { "\(prefix).\($0)" }.filter { $0 != ip }
            }
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.2
        config.httpMaximumConnectionsPerHost = 1
        let session = URLSession(configuration: config)
        let total = Double(hosts.count)
        var done = 0.0

        await withTaskGroup(of: FoundDevice?.self) { group in
            var it = hosts.makeIterator()
            for _ in 0..<40 { if let h = it.next() { group.addTask { await Self.probe(h, session) } } }
            while let r = await group.next() {
                done += 1
                progress = done / total
                if let r { devices.append(r) }
                if let h = it.next() { group.addTask { await Self.probe(h, session) } }
            }
        }
    }

    nonisolated static func probe(_ host: String, _ session: URLSession) async -> FoundDevice? {
        guard let url = URL(string: "http://\(host)/api/status") else { return nil }
        guard let (data, resp) = try? await session.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let s = try? JSON.decoder.decode(DeviceStatus.self, from: data),
              s.device.chip.hasPrefix("ESP32") else { return nil }
        return FoundDevice(host: host, name: s.device.name, firmware: s.device.fw, setupMode: !s.wifi.connected)
    }
}

/// Information about the iPhone's connection
@MainActor
final class PhoneNetwork: ObservableObject {
    @Published private(set) var connectionType = "–"
    @Published private(set) var isExpensive = false
    @Published private(set) var localIP: String?
    @Published private(set) var publicIP: String?
    @Published private(set) var internetLatencyMs: Double?
    @Published private(set) var internetOK: Bool?
    @Published private(set) var lastCheck: Date?

    private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                if path.status != .satisfied { self.connectionType = "Offline" }
                else if path.usesInterfaceType(.wifi) { self.connectionType = L("WiFi") }
                else if path.usesInterfaceType(.cellular) { self.connectionType = L("Cellular") }
                else if path.usesInterfaceType(.wiredEthernet) { self.connectionType = "Ethernet" }
                else { self.connectionType = L("Other") }
                self.isExpensive = path.isExpensive
                self.localIP = PhoneNetwork.wifiIPv4()
            }
        }
        monitor.start(queue: DispatchQueue(label: "pathmonitor"))
    }

    func refresh() async {
        localIP = PhoneNetwork.wifiIPv4()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 5
        let s = URLSession(configuration: cfg)
        let t0 = Date()
        if let url = URL(string: "https://www.apple.com/library/test/success.html"),
           let (_, resp) = try? await s.data(from: url), (resp as? HTTPURLResponse)?.statusCode == 200 {
            internetOK = true
            internetLatencyMs = Date().timeIntervalSince(t0) * 1000
        } else {
            internetOK = false
            internetLatencyMs = nil
        }
        if let url = URL(string: "https://api.ipify.org"),
           let (data, _) = try? await s.data(from: url) {
            publicIP = String(data: data, encoding: .utf8)
        }
        lastCheck = Date()
    }

    nonisolated static func wifiIPv4() -> String? {
        var addr: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: ifa.ifa_name)
            guard name == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            addr = String(cString: host)
        }
        return addr
    }
}
