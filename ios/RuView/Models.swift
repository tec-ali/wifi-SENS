import Foundation

// MARK: - Live data (WebSocket /ws)

struct LiveData: Decodable, Equatable {
    var up: Int
    var motion: Bool
    var presence: Bool
    var level: Double
    var index: Double
    var events: Int
    var lastMotionS: Int
    var vitals: Vitals
    var csi: CSIInfo
    var power: PowerInfo
    var calib: CalibInfo
    var links: [LinkInfo]?
    var partner: PartnerInfo?
    var thr: Double?
    var floor: Double?
    var autoRecal: Int?
    var presenceSrc: String?   // firmware 1.7+: motion, micro, breath

    /// Measurement link (0 = router, 1 = partner sensor)
    struct LinkInfo: Decodable, Equatable {
        var level: Double
        var index: Double
        var motion: Bool
        var rate: Double
        var breathConf: Double
    }

    struct PartnerInfo: Decodable, Equatable {
        var configured: Bool
        var seen: Bool
        var name: String
        var rssi: Int
        var theirLevel: Double
        var theirMotion: Bool
        var theirPresence: Bool
    }

    struct Vitals: Decodable, Equatable {
        var state: String
        var progress: Double
        var breathBpm: Double
        var breathConf: Double
        var heartBpm: Double
        var heartConf: Double
    }

    struct CSIInfo: Decodable, Equatable {
        var rate: Double
        var rssi: Int
        var packets: Int
        var running: Bool
        var amp: [Int]
    }

    struct PowerInfo: Decodable, Equatable {
        var measured: Bool
        var v: Double
        var ma: Double
        var mw: Double
        var mwh: Double
    }

    struct CalibInfo: Decodable, Equatable {
        var active: Bool
        var progress: Double
        var calibrated: Bool
    }
}

extension LiveData.Vitals {
    var stateText: String {
        switch state {
        case "ok": return L("Measuring")
        case "collecting": return L("Collecting data … %@ %%", "\(Int(progress * 100))")
        case "motion": return L("Paused – motion")
        case "absent": return L("No person detected")
        case "off": return L("Disabled")
        case "remote": return L("Remote access – no current vitals")
        default: return state
        }
    }
}

// MARK: - Status (/api/status)

struct DeviceStatus: Decodable, Equatable {
    var device: Device
    var wifi: WiFi
    var net: Net
    var ota: OTA?            // firmware 1.6+

    /// Firmware update from GitHub
    struct OTA: Decodable, Equatable {
        var state: String    // idle, checking, current, downloading, ready, installing, failed
        var latest: String
        var progress: Int
        var err: String
    }

    struct Device: Decodable, Equatable {
        var name: String
        var fw: String
        var idf: String
        var chip: String
        var build: String
        var uptimeS: Int
        var heapFree: Int
        var heapMin: Int
        var resetReason: String
    }

    struct WiFi: Decodable, Equatable {
        var connected: Bool
        var mode: String
        var ssid: String
        var bssid: String
        var channel: Int
        var rssi: Int
        var ip: String
        var netmask: String
        var gateway: String
        var dns: String
        var mac: String
        var hostname: String
        var apSsid: String
        var apIp: String
        var disconnects: Int
        var phy: String
    }

    struct Net: Decodable, Equatable {
        var gwRttMs: Double
        var gwLossPct: Double
        var internet: Bool
        var internetMs: Int
        var ntfyOk: Bool
        var ntfyErr: String?
    }
}

// MARK: - Settings (/api/config)

struct DeviceConfig: Codable, Equatable {
    var deviceName: String
    var wifiSsid: String
    var rangeM: Double
    var sensitivity: Int
    var sampleRateHz: Int
    var txPowerDbm: Int
    var motionHoldS: Int
    var vitalsEnabled: Bool
    var baseline: Double
    var ledEnabled: Bool
    var ledBrightness: Int
    var ntfyServer: String
    var ntfyTopic: String
    var notifyCooldownS: Int
    var ina219Enabled: Bool
    var ina219Sda: Int
    var ina219Scl: Int
    var ina219ShuntOhm: Double
    var supplyVoltage: Double
    var remoteEnabled: Bool?
    var remoteIntervalS: Int?
    var partnerMac: String?
    var thresholdIndex: Double?
    var stillPresence: Bool?   // firmware 1.7+
    var stillHoldS: Int?
}

struct WiFiNetwork: Decodable, Identifiable, Hashable {
    var ssid: String
    var rssi: Int
    var channel: Int
    var secure: Bool
    var id: String { ssid }
}

struct CommandResult: Decodable {
    var ok: Bool
    var info: String
}

// MARK: - Sensors

struct SensorDevice: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var host: String
    var hostname: String = ""
    var ntfyServer: String = "https://ntfy.sh"
    var ntfyTopic: String = ""
    var icon: String = "sensor.fill"
}

/// Status the sensor sends to <topic>-status for remote access
struct RemoteStatus: Decodable {
    var ev: String?
    var h: String?
    var n: String?
    var m: Int?
    var p: Int?
    var l: Double?
    var e: Int?
    var br: Double?
    var bc: Double?
    var hr: Double?
    var hc: Double?
    var mw: Double?
    var mwh: Double?
    var rssi: Int?
    var up: Int?
    var ip: String?
}

struct NtfyMessage: Decodable {
    var event: String
    var time: Int
    var message: String?
}

extension LiveData {
    /// Live data built from a remote status (without raw signal)
    init(remote r: RemoteStatus, at date: Date) {
        let age = Int(Date().timeIntervalSince(date))
        let vitalsOK = (r.bc ?? 0) > 0 || (r.hc ?? 0) > 0
        self.init(
            up: (r.up ?? 0) + age,
            motion: (r.m ?? 0) == 1,
            presence: (r.p ?? 0) == 1,
            level: r.l ?? 0,
            index: 0,
            events: r.e ?? 0,
            lastMotionS: -1,
            vitals: .init(state: vitalsOK ? "ok" : "remote", progress: 1,
                          breathBpm: r.br ?? 0, breathConf: r.bc ?? 0,
                          heartBpm: r.hr ?? 0, heartConf: r.hc ?? 0),
            csi: .init(rate: 0, rssi: r.rssi ?? 0, packets: 0, running: true, amp: []),
            power: .init(measured: false, v: 0, ma: 0, mw: r.mw ?? 0, mwh: r.mwh ?? 0),
            calib: .init(active: false, progress: 0, calibrated: false))
    }
}

// MARK: - History

struct TimePoint: Identifiable {
    let id = UUID()
    let date: Date
    let value: Double
}

struct MotionEvent: Identifiable, Codable {
    var id = UUID()
    let date: Date
    let level: Double
    var remote: Bool? = nil
}

enum JSON {
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()
    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()
}

func formatDuration(_ s: Int) -> String {
    if s < 0 { return "–" }
    let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60, sec = s % 60
    if d > 0 { return L("%@ d %@ h", "\(d)", "\(h)") }
    if h > 0 { return L("%@ h %@ min", "\(h)", "\(m)") }
    if m > 0 { return L("%@ min %@ s", "\(m)", "\(sec)") }
    return "\(sec) s"
}

func relativeText(_ date: Date) -> String {
    let s = Int(Date().timeIntervalSince(date))
    if s < 60 { return L("just now") }
    if s < 3600 { return L("%@ min ago", "\(s / 60)") }
    if s < 86400 { return L("%@ h ago", "\(s / 3600)") }
    return L("%@ d ago", "\(s / 86400)")
}
