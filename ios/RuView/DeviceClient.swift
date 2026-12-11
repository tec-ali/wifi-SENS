import Foundation
import SwiftUI

@MainActor
final class DeviceClient: ObservableObject, Identifiable {
    enum ConnectionState: Equatable { case disconnected, connecting, connected }
    enum Mode: Equatable { case local, remote, offline }

    nonisolated let id: UUID
    @Published var device: SensorDevice {
        didSet { if device != oldValue { onDeviceChange?(device) } }
    }
    var onDeviceChange: ((SensorDevice) -> Void)?

    @Published private(set) var state: ConnectionState = .disconnected
    @Published private(set) var live: LiveData?
    @Published private(set) var status: DeviceStatus?
    @Published var config: DeviceConfig?
    @Published private(set) var lastError: String?
    @Published var toast: String?
    @Published private(set) var remoteUpdated: Date?
    @Published private(set) var remoteError: String?

    @Published private(set) var motionHistory: [TimePoint] = []
    @Published private(set) var breathHistory: [TimePoint] = []
    @Published private(set) var heartHistory: [TimePoint] = []
    @Published private(set) var powerHistory: [TimePoint] = []
    @Published private(set) var rssiHistory: [TimePoint] = []
    @Published private(set) var ampFrames: [[Int]] = []
    @Published private(set) var events: [MotionEvent] = []
    @Published private(set) var espLatencyMs: Double?

    private var socket: URLSessionWebSocketTask?
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 8
        return URLSession(configuration: c)
    }()
    private var receiveTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var remoteTask: Task<Void, Never>?
    private var shouldRun = false
    private var lastMotion = false
    private var lastRemoteEvent: Date?
    private var localFailures = 0

    static let historySeconds: TimeInterval = 600
    static let maxFrames = 120

    init(device: SensorDevice) {
        self.id = device.id
        self.device = device
        if let data = UserDefaults.standard.data(forKey: eventsKey),
           let ev = try? JSONDecoder().decode([MotionEvent].self, from: data) {
            events = ev
        }
    }

    private var eventsKey: String { "events.\(id.uuidString)" }

    var host: String {
        get { device.host }
        set { device.host = newValue }
    }
    var isConnected: Bool { state == .connected }
    var deviceName: String { device.name }

    var mode: Mode {
        if state == .connected { return .local }
        if let r = remoteUpdated, Date().timeIntervalSince(r) < 3600 { return .remote }
        return .offline
    }

    var remoteConfigured: Bool { !device.ntfyTopic.isEmpty }

    // MARK: Connection

    func connect() {
        guard !host.isEmpty else { return }
        shouldRun = true
        openSocket()
        startPolling()
        startRemoteLoop()
        Task { await refreshAll() }
    }

    func disconnect() {
        shouldRun = false
        receiveTask?.cancel()
        pollTask?.cancel()
        remoteTask?.cancel()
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
        if state != .connected { state = .connecting }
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
                    if state != .connected {
                        withAnimation(.snappy) { state = .connected }
                        lastError = nil
                        localFailures = 0
                    }
                    handleLive(l)
                }
            } catch {
                if Task.isCancelled { return }
                withAnimation(.snappy) { state = .disconnected }
                localFailures += 1
                lastError = remoteConfigured ? nil : L("Sensor not reachable – retrying …")
                if localFailures >= 1 { Task { await self.fetchRemote() } }
                // when away, try the local connection less often
                let delay: UInt64 = localFailures > 3 ? 20_000_000_000 : 3_000_000_000
                try? await Task.sleep(nanoseconds: delay)
                if shouldRun { openSocket() }
                return
            }
        }
    }

    private func appendPoint(_ arr: inout [TimePoint], _ v: Double, _ now: Date) {
        arr.append(TimePoint(date: now, value: v))
        let cutoff = now.addingTimeInterval(-Self.historySeconds)
        if let first = arr.first, first.date < cutoff { arr.removeAll { $0.date < cutoff } }
    }

    private func handleLive(_ l: LiveData) {
        let now = Date()
        live = l
        appendPoint(&motionHistory, l.level, now)
        appendPoint(&powerHistory, l.power.mw, now)
        appendPoint(&rssiHistory, Double(l.csi.rssi), now)
        if l.vitals.state == "ok" {
            if l.vitals.breathBpm > 0 && l.vitals.breathConf > 0.1 { appendPoint(&breathHistory, l.vitals.breathBpm, now) }
            if l.vitals.heartBpm > 0 && l.vitals.heartConf > 0.1 { appendPoint(&heartHistory, l.vitals.heartBpm, now) }
        }
        if !l.csi.amp.isEmpty {
            ampFrames.append(l.csi.amp)
            if ampFrames.count > Self.maxFrames { ampFrames.removeFirst(ampFrames.count - Self.maxFrames) }
        }
        if l.motion && !lastMotion {
            addEvent(MotionEvent(date: now, level: l.level))
            NotificationManager.shared.notifyMotion(level: l.level, deviceName: deviceName)
        }
        lastMotion = l.motion
    }

    private func addEvent(_ ev: MotionEvent) {
        if events.contains(where: { abs($0.date.timeIntervalSince(ev.date)) < 20 }) { return }
        events.insert(ev, at: 0)
        events.sort { $0.date > $1.date }
        if events.count > 300 { events.removeLast(events.count - 300) }
        saveEvents()
    }

    func clearEvents() {
        events.removeAll()
        saveEvents()
    }

    private func saveEvents() {
        if let data = try? JSONEncoder().encode(events) {
            UserDefaults.standard.set(data, forKey: eventsKey)
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, self.shouldRun else { return }
                if self.state == .connected { await self.refreshStatus() }
            }
        }
    }

    // MARK: Remote access (ntfy)

    private func startRemoteLoop() {
        remoteTask?.cancel()
        remoteTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.shouldRun else { return }
                if self.state != .connected { await self.fetchRemote() }
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    func fetchRemote() async {
        guard remoteConfigured,
              let url = URL(string: "\(device.ntfyServer)/\(device.ntfyTopic)-status/json?poll=1&since=12h") else { return }
        guard let (data, resp) = try? await session.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: data, encoding: .utf8) else {
            remoteError = L("Remote access not reachable")
            return
        }
        remoteError = nil
        var items: [(Date, RemoteStatus)] = []
        for line in text.split(separator: "\n") {
            guard let d = String(line).data(using: .utf8),
                  let m = try? JSONDecoder().decode(NtfyMessage.self, from: d),
                  m.event == "message",
                  let body = m.message?.data(using: .utf8),
                  let st = try? JSON.decoder.decode(RemoteStatus.self, from: body) else { continue }
            if !device.hostname.isEmpty, let h = st.h, h != device.hostname { continue }
            items.append((Date(timeIntervalSince1970: TimeInterval(m.time)), st))
        }
        guard let last = items.last else { return }

        let firstFetch = lastRemoteEvent == nil
        for (date, st) in items where st.ev == "motion" {
            addEvent(MotionEvent(date: date, level: st.l ?? 0, remote: true))
            if !firstFetch, let seen = lastRemoteEvent, date > seen {
                NotificationManager.shared.notifyMotion(level: st.l ?? 0, deviceName: deviceName)
            }
        }
        lastRemoteEvent = items.filter { $0.1.ev == "motion" }.last?.0 ?? lastRemoteEvent ?? Date.distantPast

        guard state != .connected else { return }
        let l = LiveData(remote: last.1, at: last.0)
        withAnimation(.snappy) {
            live = l
            remoteUpdated = last.0
        }
        appendPoint(&motionHistory, l.level, Date())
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
            if !s.wifi.hostname.isEmpty && device.hostname != s.wifi.hostname { device.hostname = s.wifi.hostname }
        } catch {
            if state != .connected && !remoteConfigured { lastError = L("Sensor not reachable (%@)", host) }
        }
    }

    private func learn(from c: DeviceConfig) {
        var d = device
        if !c.deviceName.isEmpty { d.name = c.deviceName }
        d.ntfyTopic = c.ntfyTopic
        if !c.ntfyServer.isEmpty { d.ntfyServer = c.ntfyServer }
        if !c.ntfyTopic.isEmpty {
            UserDefaults.standard.set(c.ntfyTopic, forKey: "ntfy.lastTopic")
            UserDefaults.standard.set(d.ntfyServer, forKey: "ntfy.lastServer")
        }
        if d != device { device = d }
    }

    func loadConfig() async {
        do {
            let c: DeviceConfig = try await request("api/config")
            config = c
            // A full flash (merged .bin) erases the sensor's settings. If the sensor
            // lost its ntfy topic but the app still knows it, write it back so push
            // notifications and remote access keep working without any user action.
            // Also covers a sensor that was reset and paired again as a new entry:
            // then the topic last used in this app is taken.
            let ud = UserDefaults.standard
            let topic = device.ntfyTopic.isEmpty ? (ud.string(forKey: "ntfy.lastTopic") ?? "") : device.ntfyTopic
            let server = device.ntfyTopic.isEmpty ? (ud.string(forKey: "ntfy.lastServer") ?? device.ntfyServer) : device.ntfyServer
            if c.ntfyTopic.isEmpty && !topic.isEmpty {
                let fields: [String: Any] = ["ntfy_topic": topic,
                                             "ntfy_server": server,
                                             "remote_enabled": true]
                if await patchConfig(fields) {
                    toast = L("Push & remote access restored")
                    if let l = config?.lang, l != Lang.sensorCode { await syncLanguage() }
                    return
                }
            }
            learn(from: c)
            if let l = c.lang, l != Lang.sensorCode { await syncLanguage() }
        } catch { }
    }

    @discardableResult
    func saveConfig(_ c: DeviceConfig) async -> Bool {
        do {
            let body = try JSON.encoder.encode(c)
            let n: DeviceConfig = try await request("api/config", method: "POST", body: body)
            config = n
            learn(from: n)
            toast = L("Settings saved")
            return true
        } catch {
            toast = L("Saving failed – is the sensor on WiFi?")
            return false
        }
    }

    /// Change individual settings directly (e.g. the LED switch)
    @discardableResult
    func patchConfig(_ fields: [String: Any]) async -> Bool {
        guard let body = try? JSONSerialization.data(withJSONObject: fields) else { return false }
        do {
            let n: DeviceConfig = try await request("api/config", method: "POST", body: body)
            config = n
            learn(from: n)
            return true
        } catch {
            toast = L("%@ not reachable", deviceName)
            return false
        }
    }

    /// Tells the sensor which language to use for push messages (firmware 1.4+).
    func syncLanguage() async {
        guard isConnected, let body = try? JSONSerialization.data(withJSONObject: ["lang": Lang.sensorCode]) else { return }
        if let n: DeviceConfig = try? await request("api/config", method: "POST", body: body) {
            config = n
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
            toast = L("Command failed – only possible on your home network")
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
            toast = L("WiFi saved – sensor is restarting")
            return true
        } catch {
            toast = L("Could not save WiFi")
            return false
        }
    }
}
