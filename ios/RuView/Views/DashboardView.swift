import SwiftUI
import Charts

struct DashboardView: View {
    @EnvironmentObject var client: DeviceClient

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let err = client.lastError, client.state != .connected {
                    Card(title: "Hinweis", systemImage: "exclamationmark.triangle", tint: .orange) {
                        Text(err).font(.callout)
                        Button("Erneut verbinden") { client.reconnect() }.buttonStyle(.bordered)
                    }
                }
                MotionStatusCard()
                HStack(spacing: 12) {
                    VitalCard(title: "Herzschlag", unit: "/min", icon: "heart.fill", tint: .red,
                              bpm: client.live?.vitals.heartBpm, conf: client.live?.vitals.heartConf,
                              history: client.heartHistory, experimental: true)
                    VitalCard(title: "Atmung", unit: "/min", icon: "lungs.fill", tint: .cyan,
                              bpm: client.live?.vitals.breathBpm, conf: client.live?.vitals.breathConf,
                              history: client.breathHistory, experimental: false)
                }
                if let v = client.live?.vitals {
                    Text(v.stateText)
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                PowerCard()
                SignalCard()
            }
            .padding()
        }
        .navigationTitle(client.deviceName)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ConnectionBadge() } }
        .refreshable { await client.refreshAll() }
    }
}

struct MotionStatusCard: View {
    @EnvironmentObject var client: DeviceClient

    var body: some View {
        let l = client.live
        let motion = l?.motion ?? false
        let presence = l?.presence ?? false
        let tint: Color = motion ? .red : (presence ? .teal : .green)
        Card {
            HStack(alignment: .center, spacing: 16) {
                ZStack {
                    Circle().fill(tint.opacity(0.18)).frame(width: 72, height: 72)
                    Image(systemName: motion ? "figure.walk" : (presence ? "person.fill" : "house"))
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(tint)
                        .symbolEffect(.pulse, isActive: motion)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(motion ? "Bewegung erkannt" : (presence ? "Person anwesend" : "Keine Bewegung"))
                        .font(.title3.weight(.bold))
                    Text("Stärke \(Int(l?.level ?? 0)) % · \(l?.events ?? 0) Ereignisse")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let s = l?.lastMotionS, s >= 0 {
                        Text("Letzte Bewegung vor \(formatDuration(s))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            Gauge(value: min(l?.level ?? 0, 100), in: 0...100) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .gaugeStyle(.accessoryLinear)
            .tint(Gradient(colors: [.green, .yellow, .red]))
            HStack {
                Text("ruhig").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text("Schwelle").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text("stark").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .animation(.easeInOut, value: motion)
    }
}

struct VitalCard: View {
    var title: String
    var unit: String
    var icon: String
    var tint: Color
    var bpm: Double?
    var conf: Double?
    var history: [TimePoint]
    var experimental: Bool

    var body: some View {
        Card(title: title, systemImage: icon, tint: tint) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(valueText).font(.system(size: 38, weight: .bold, design: .rounded))
                Text(unit).font(.subheadline).foregroundStyle(.secondary)
            }
            ConfidenceBar(value: conf ?? 0)
            Text("Sicherheit \(Int((conf ?? 0) * 100)) %" + (experimental ? " · experimentell" : ""))
                .font(.caption2).foregroundStyle(.secondary)
            Chart(history.suffix(120)) { p in
                LineMark(x: .value("Zeit", p.date), y: .value(title, p.value))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(tint)
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 40)
        }
    }

    var valueText: String {
        guard let bpm, bpm > 0, (conf ?? 0) > 0.1 else { return "–" }
        return "\(Int(bpm.rounded()))"
    }
}

struct PowerCard: View {
    @EnvironmentObject var client: DeviceClient

    var body: some View {
        let p = client.live?.power
        Card(title: "Stromverbrauch", systemImage: "bolt.fill", tint: .yellow) {
            HStack {
                stat(powerText(p?.mw ?? 0), "Leistung")
                Spacer()
                stat(String(format: "%.0f mA", p?.ma ?? 0), "Strom")
                Spacer()
                stat(String(format: "%.2f V", p?.v ?? 0), "Spannung")
                Spacer()
                stat(energyText(p?.mwh ?? 0), "Energie")
            }
            Text((p?.measured ?? false) ? "Gemessen mit INA219" : "Geschätzt (kein Strommesser angeschlossen)")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    func stat(_ v: String, _ k: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v).font(.headline.monospacedDigit())
            Text(k).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct SignalCard: View {
    @EnvironmentObject var client: DeviceClient

    var body: some View {
        let c = client.live?.csi
        Card(title: "Funksignal", systemImage: "antenna.radiowaves.left.and.right", tint: .blue) {
            KeyValueRow(key: "Signalstärke", value: c.map { rssiText($0.rssi) } ?? "–")
            KeyValueRow(key: "CSI-Abtastrate", value: c.map { String(format: "%.0f Hz", $0.rate) } ?? "–")
            KeyValueRow(key: "Laufzeit", value: client.live.map { formatDuration($0.up) } ?? "–")
        }
    }
}
