import Foundation

// MARK: - Live-Daten (WebSocket /ws)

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
        case "ok": return "Messung aktiv"
        case "collecting": return "Sammle Daten … \(Int(progress * 100)) %"
        case "motion": return "Pausiert – Bewegung"
        case "absent": return "Keine Person erkannt"
        case "off": return "Deaktiviert"
        default: return state
        }
    }
}

// MARK: - Status (/api/status)

struct DeviceStatus: Decodable, Equatable {
    var device: Device
    var wifi: WiFi
    var net: Net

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
    }
}

// MARK: - Einstellungen (/api/config)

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
    var thresholdIndex: Double?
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

// MARK: - Verlauf

struct TimePoint: Identifiable {
    let id = UUID()
    let date: Date
    let value: Double
}

struct MotionEvent: Identifiable, Codable {
    var id = UUID()
    let date: Date
    let level: Double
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
    if d > 0 { return "\(d) T \(h) Std" }
    if h > 0 { return "\(h) Std \(m) Min" }
    if m > 0 { return "\(m) Min \(sec) s" }
    return "\(sec) s"
}
