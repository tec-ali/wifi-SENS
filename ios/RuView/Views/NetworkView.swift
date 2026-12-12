import SwiftUI

struct NetworkView: View {
    @EnvironmentObject var client: DeviceClient
    @EnvironmentObject var phone: PhoneNetwork

    var body: some View {
        List {
            Section(L("Sensor on WiFi")) {
                if let w = client.status?.wifi {
                    KeyValueRow(key: "Status", value: w.connected ? L("Connected") : L("Setup mode"), systemImage: "checkmark.circle")
                    KeyValueRow(key: L("Network (SSID)"), value: w.ssid.isEmpty ? "–" : w.ssid, systemImage: "wifi")
                    KeyValueRow(key: L("Signal strength"), value: rssiText(w.rssi), systemImage: "cellularbars")
                    KeyValueRow(key: L("Channel"), value: "\(w.channel)", systemImage: "dot.radiowaves.left.and.right")
                    KeyValueRow(key: "Standard", value: w.phy, systemImage: "antenna.radiowaves.left.and.right")
                    KeyValueRow(key: L("Router (BSSID)"), value: w.bssid, systemImage: "wifi.router")
                    KeyValueRow(key: L("Disconnects"), value: "\(w.disconnects)", systemImage: "bolt.horizontal")
                    if !w.apSsid.isEmpty {
                        KeyValueRow(key: L("Setup hotspot"), value: "\(w.apSsid) (\(w.apIp))", systemImage: "personalhotspot")
                    }
                } else {
                    Text(L("No data – sensor not reachable")).foregroundStyle(.secondary)
                }
            }

            if let w = client.status?.wifi {
                Section(L("Addresses")) {
                    KeyValueRow(key: L("IP address"), value: w.ip)
                    KeyValueRow(key: L("Subnet mask"), value: w.netmask)
                    KeyValueRow(key: "Gateway", value: w.gateway)
                    KeyValueRow(key: "DNS", value: w.dns)
                    KeyValueRow(key: "MAC", value: w.mac)
                    KeyValueRow(key: "Hostname", value: w.hostname)
                }
            }

            if let n = client.status?.net {
                Section(L("Connection quality")) {
                    KeyValueRow(key: "Internet (Sensor)", value: n.internet ? "Online (\(n.internetMs) ms)" : "Offline",
                                systemImage: n.internet ? "globe" : "globe.badge.chevron.backward")
                    KeyValueRow(key: L("Ping to router"), value: n.gwRttMs >= 0 ? String(format: "%.1f ms", n.gwRttMs) : "–", systemImage: "timer")
                    KeyValueRow(key: L("Packet loss"), value: String(format: "%.1f %%", n.gwLossPct), systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                    KeyValueRow(key: L("App ↔ sensor"), value: client.espLatencyMs.map { String(format: "%.0f ms", $0) } ?? "–", systemImage: "iphone.radiowaves.left.and.right")
                    KeyValueRow(key: "Push (ntfy)", value: n.ntfyOk ? "OK" : L("inactive / error"), systemImage: "bell.badge")
                    if !n.ntfyOk, let e = n.ntfyErr, !e.isEmpty {
                        KeyValueRow(key: L("Push error"), value: e, systemImage: "exclamationmark.triangle")
                    }
                }
            }

            Section(L("This iPhone")) {
                KeyValueRow(key: L("Connection"), value: phone.connectionType, systemImage: "iphone")
                KeyValueRow(key: L("Local IP"), value: phone.localIP ?? "–", systemImage: "number")
                KeyValueRow(key: L("Public IP"), value: phone.publicIP ?? "–", systemImage: "globe.europe.africa")
                KeyValueRow(key: "Internet", value: phone.internetOK == nil ? "–" : (phone.internetOK! ? "Online" : "Offline"), systemImage: "network")
                KeyValueRow(key: L("Internet latency"), value: phone.internetLatencyMs.map { String(format: "%.0f ms", $0) } ?? "–", systemImage: "speedometer")
                if phone.isExpensive { Text(L("Metered connection (e.g. hotspot)")).font(.caption).foregroundStyle(.orange) }
                Button(L("Check now")) { Task { await phone.refresh() } }
            }

            if let d = client.status?.device {
                Section(L("Device")) {
                    KeyValueRow(key: "Chip", value: d.chip)
                    KeyValueRow(key: "Firmware", value: d.fw)
                    KeyValueRow(key: "ESP-IDF", value: d.idf)
                    KeyValueRow(key: L("Uptime"), value: formatDuration(d.uptimeS))
                    KeyValueRow(key: L("Free memory"), value: "\(d.heapFree / 1024) KB (min. \(d.heapMin / 1024) KB)")
                    KeyValueRow(key: L("Last restart"), value: L(d.resetReason))
                }
            }
        }
        .navigationTitle(L("Network"))
        .sensorToolbar()
        .refreshable {
            await client.refreshStatus()
            await phone.refresh()
        }
        .task { await phone.refresh() }
    }
}
