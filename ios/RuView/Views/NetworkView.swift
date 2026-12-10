import SwiftUI

struct NetworkView: View {
    @EnvironmentObject var client: DeviceClient
    @EnvironmentObject var phone: PhoneNetwork

    var body: some View {
        List {
            Section("Sensor im WLAN") {
                if let w = client.status?.wifi {
                    KeyValueRow(key: "Status", value: w.connected ? "Verbunden" : "Setup-Modus", systemImage: "checkmark.circle")
                    KeyValueRow(key: "Netzwerk (SSID)", value: w.ssid.isEmpty ? "–" : w.ssid, systemImage: "wifi")
                    KeyValueRow(key: "Signalstärke", value: rssiText(w.rssi), systemImage: "cellularbars")
                    KeyValueRow(key: "Kanal", value: "\(w.channel)", systemImage: "dot.radiowaves.left.and.right")
                    KeyValueRow(key: "Standard", value: w.phy, systemImage: "antenna.radiowaves.left.and.right")
                    KeyValueRow(key: "Router (BSSID)", value: w.bssid, systemImage: "wifi.router")
                    KeyValueRow(key: "Verbindungsabbrüche", value: "\(w.disconnects)", systemImage: "bolt.horizontal")
                    if !w.apSsid.isEmpty {
                        KeyValueRow(key: "Setup-Hotspot", value: "\(w.apSsid) (\(w.apIp))", systemImage: "personalhotspot")
                    }
                } else {
                    Text("Keine Daten – Sensor nicht erreichbar").foregroundStyle(.secondary)
                }
            }

            if let w = client.status?.wifi {
                Section("Adressen") {
                    KeyValueRow(key: "IP-Adresse", value: w.ip)
                    KeyValueRow(key: "Subnetzmaske", value: w.netmask)
                    KeyValueRow(key: "Gateway", value: w.gateway)
                    KeyValueRow(key: "DNS", value: w.dns)
                    KeyValueRow(key: "MAC", value: w.mac)
                    KeyValueRow(key: "Hostname", value: w.hostname)
                }
            }

            if let n = client.status?.net {
                Section("Verbindungsqualität") {
                    KeyValueRow(key: "Internet (Sensor)", value: n.internet ? "Online (\(n.internetMs) ms)" : "Offline",
                                systemImage: n.internet ? "globe" : "globe.badge.chevron.backward")
                    KeyValueRow(key: "Ping zum Router", value: n.gwRttMs >= 0 ? String(format: "%.1f ms", n.gwRttMs) : "–", systemImage: "timer")
                    KeyValueRow(key: "Paketverlust", value: String(format: "%.1f %%", n.gwLossPct), systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                    KeyValueRow(key: "App ↔ Sensor", value: client.espLatencyMs.map { String(format: "%.0f ms", $0) } ?? "–", systemImage: "iphone.radiowaves.left.and.right")
                    KeyValueRow(key: "Push (ntfy)", value: n.ntfyOk ? "OK" : "nicht aktiv / Fehler", systemImage: "bell.badge")
                }
            }

            Section("Dieses iPhone") {
                KeyValueRow(key: "Verbindung", value: phone.connectionType, systemImage: "iphone")
                KeyValueRow(key: "Lokale IP", value: phone.localIP ?? "–", systemImage: "number")
                KeyValueRow(key: "Öffentliche IP", value: phone.publicIP ?? "–", systemImage: "globe.europe.africa")
                KeyValueRow(key: "Internet", value: phone.internetOK == nil ? "–" : (phone.internetOK! ? "Online" : "Offline"), systemImage: "network")
                KeyValueRow(key: "Latenz Internet", value: phone.internetLatencyMs.map { String(format: "%.0f ms", $0) } ?? "–", systemImage: "speedometer")
                if phone.isExpensive { Text("Kostenpflichtige Verbindung (z. B. Hotspot)").font(.caption).foregroundStyle(.orange) }
                Button("Jetzt prüfen") { Task { await phone.refresh() } }
            }

            if let d = client.status?.device {
                Section("Gerät") {
                    KeyValueRow(key: "Chip", value: d.chip)
                    KeyValueRow(key: "Firmware", value: d.fw)
                    KeyValueRow(key: "ESP-IDF", value: d.idf)
                    KeyValueRow(key: "Laufzeit", value: formatDuration(d.uptimeS))
                    KeyValueRow(key: "Freier Speicher", value: "\(d.heapFree / 1024) KB (min. \(d.heapMin / 1024) KB)")
                    KeyValueRow(key: "Letzter Neustart", value: d.resetReason)
                }
            }
        }
        .navigationTitle("Netzwerk")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ConnectionBadge() } }
        .refreshable {
            await client.refreshStatus()
            await phone.refresh()
        }
        .task { await phone.refresh() }
    }
}
