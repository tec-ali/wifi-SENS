import Foundation
import SwiftUI

@MainActor
final class DeviceClient: ObservableObject {
    enum ConnectionState: Equatable { case disconnected, connecting, connected }

    @Published var host: String {
        didSet { UserDefaults.standard.set(host, forKey: "deviceHost") }
    }
    @Published private(set) var state: ConnectionState = .disconnected
    @Published private(set) var live: LiveData?
    @Published private(set) var status: DeviceStatus?
    @Published var config: DeviceConfig?
    @Published private(set) var lastError: String?
    @Published var toast: String?

    @Published private(set) var motionHistory: [TimePoint] = []
    @Published private(set) var breathHistory: [TimePoint] = []
    @Published private(set) var heartHistory: [TimePoint] = []
    @Published private(set) var powerHistory: [TimePoint] = []
    @Published private(set) var rssiHistory: [TimePoint] = []
    @Published private(set) var ampFrames: [[Int]] = []
    @Published private(set) var events: [MotionEvent] = []
    @Published private(set) var espLatencyMs: Double?

    private var socket: URLSessionWebSocketTask?
    private var session = URLSession(configuration: .default)
    private var receiveTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var shouldRun = false
    private var lastMotion = false

    static let historySeconds: TimeInterval = 600
    static let maxFrames = 120

    init() {
        host = UserDefaults.standard.string(forKey: "deviceHost") ?? ""
        if let data = UserDefaults.standard.data(forKey: "motionEvents"),
           let ev = try? JSONDecoder().decode([MotionEvent].self, from: data) {
            events = ev
        }
    }

    var isConnected: Bool { state == .connected }
    var deviceName: String { config?.deviceName ?? status?.device.name ?? "RuView" }

    // MARK: Verbindung

    func connect() {
        guard !host.isEmpty else { return }
        shouldRun = true
        openSocket()
        startPolling()
        Task { await refreshAll() }
    }

    func disconnect() {
        shouldRun = false
        receiveTask?.cancel()
        pollTask?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        state = .disconnected
    }

    func reconnect() {
        disconnect()
        connect()
    }

    private func openSocket() {
        guard shouldRun, let url = URL(string: "ws://\(host)/ws") else { return }
        socket?.cancel()
        state = .connecting
        let ws = session.webSocketTask(with: url)
        socket = ws
        ws.resume()
        receiveTask?.cancel()
        receiveTask = Task { [weak self] in await self?.receiveLoop(ws) }
    }

    private func receiveLoop(_ ws: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let msg = try await ws.receive()
                let data: Data?
                switch msg {
                case .string(let s): data = s.data(using: .utf8)
                case .data(let d): data = d
                @unknown default: data = nil
                }
                if let data, let l = try? JSON.decoder.decode(LiveData.self, from: data) {
                    if state != .connected { state = .connected; lastError = nil }
                    handleLive(l)
                }
            } catch {
                if Task.isCancelled { return }
                state = .disconnected
                lastError = "Verbindung verloren – neuer Versuch …"
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if shouldRun { openSocket() }
                return
            }
        }
    }

    private func handleLive(_ l: LiveData) {
        let now = Date()
        live = l
        let cutoff = now.addingTimeInterval(-Self.historySeconds)
        func append(_ arr: inout [TimePoint], _ v: Double) {
            arr.append(TimePoint(date: now, value: v))
            if let first = arr.first, first.date < cutoff { arr.removeAll { $0.date < cutoff } }
        }
        append(&motionHistory, l.level)
        append(&powerHistory, l.power.mw)
        append(&rssiHistory, Double(l.csi.rssi))
        if l.vitals.state == "ok" {
            if l.vitals.breathBpm > 0 && l.vitals.breathConf > 0.1 { append(&breathHistory, l.vitals.breathBpm) }
            if l.vitals.heartBpm > 0 && l.vitals.heartConf > 0.1 { append(&heartHistory, l.vitals.heartBpm) }
        }
        if !l.csi.amp.isEmpty {
            ampFrames.append(l.csi.amp)
            if ampFrames.count > Self.maxFrames { ampFrames.removeFirst(ampFrames.count - Self.maxFrames) }
        }
        if l.motion && !lastMotion {
            let ev = MotionEvent(date: now, level: l.level)
            events.insert(ev, at: 0)
            if events.count > 200 { events.removeLast(events.count - 200) }
            saveEvents()
            NotificationManager.shared.notifyMotion(level: l.level, deviceName: deviceName)
        }
        lastMotion = l.motion
    }

    func clearEvents() {
        events.removeAll()
        saveEvents()
    }

    private func saveEvents() {
        if let data = try? JSONEncoder().encode(events) {
            UserDefaults.standard.set(data, forKey: "motionEvents")
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, self.shouldRun else { return }
                await self.refreshStatus()
            }
        }
    }

    // MARK: REST

    private func request<T: Decodable>(_ path: String, method: String = "GET", body: Data? = nil,
                                       timeout: TimeInterval = 6, host overrideHost: String? = nil) async throws -> T {
        let h = overrideHost ?? host
        guard let url = URL(string: "http://\(h)")?.appendingPathComponent(path) else { throw URLError(.badURL) }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSON.decoder.decode(T.self, from: data)
    }

    func refreshAll() async {
        await refreshStatus()
        await loadConfig()
    }

    func refreshStatus() async {
        let t0 = Date()
        do {
            let s: DeviceStatus = try await request("api/status", timeout: 4)
            status = s
            espLatencyMs = Date().timeIntervalSince(t0) * 1000
        } catch {
            if state != .connected { lastError = "Gerät nicht erreichbar (\(host))" }
        }
    }

    func loadConfig() async {
        do { config = try await request("api/config") } catch { }
    }

    @discardableResult
    func saveConfig(_ c: DeviceConfig) async -> Bool {
        do {
            let body = try JSON.encoder.encode(c)
            config = try await request("api/config", method: "POST", body: body)
            toast = "Einstellungen gespeichert"
            return true
        } catch {
            toast = "Speichern fehlgeschlagen"
            return false
        }
    }

    /// Einzelne Einstellung direkt ändern (z. B. LED-Schalter)
    func patchConfig(_ fields: [String: Any]) async {
        guard let body = try? JSONSerialization.data(withJSONObject: fields) else { return }
        do { config = try await request("api/config", method: "POST", body: body) } catch {
            toast = "Gerät nicht erreichbar"
        }
    }

    @discardableResult
    func command(_ cmd: String, seconds: Int? = nil) async -> CommandResult? {
        var dict: [String: Any] = ["cmd": cmd]
        if let seconds { dict["seconds"] = seconds }
        guard let body = try? JSONSerialization.data(withJSONObject: dict) else { return nil }
        do {
            let r: CommandResult = try await request("api/command", method: "POST", body: body)
            toast = r.info
            return r
        } catch {
            toast = "Befehl fehlgeschlagen"
            return nil
        }
    }

    func scanWiFi(host: String? = nil) async -> [WiFiNetwork] {
        (try? await request("api/scan", timeout: 15, host: host)) ?? []
    }

    func setWiFi(ssid: String, password: String, host: String? = nil) async -> Bool {
        guard let body = try? JSONSerialization.data(withJSONObject: ["ssid": ssid, "pass": password]) else { return false }
        do {
            let _: CommandResult = try await request("api/wifi", method: "POST", body: body, host: host)
            toast = "WLAN gespeichert – Sensor startet neu"
            return true
        } catch {
            toast = "WLAN konnte nicht gespeichert werden"
            return false
        }
    }
}
