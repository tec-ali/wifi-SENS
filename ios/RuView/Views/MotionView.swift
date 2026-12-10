import SwiftUI
import Charts

struct MotionView: View {
    @EnvironmentObject var client: DeviceClient
    @State private var window: Double = 120

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Card(title: "Bewegungsverlauf", systemImage: "chart.xyaxis.line", tint: .orange) {
                    Picker("Zeitraum", selection: $window) {
                        Text("1 Min").tag(60.0)
                        Text("2 Min").tag(120.0)
                        Text("5 Min").tag(300.0)
                        Text("10 Min").tag(600.0)
                    }
                    .pickerStyle(.segmented)
                    let cutoff = Date().addingTimeInterval(-window)
                    Chart {
                        ForEach(client.motionHistory.filter { $0.date >= cutoff }) { p in
                            AreaMark(x: .value("Zeit", p.date), y: .value("Stärke", p.value))
                                .foregroundStyle(LinearGradient(colors: [.red.opacity(0.6), .orange.opacity(0.1)],
                                                                startPoint: .top, endPoint: .bottom))
                                .interpolationMethod(.monotone)
                            LineMark(x: .value("Zeit", p.date), y: .value("Stärke", p.value))
                                .foregroundStyle(.orange)
                                .interpolationMethod(.monotone)
                        }
                        RuleMark(y: .value("Schwelle", 50))
                            .foregroundStyle(.red.opacity(0.7))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .annotation(position: .top, alignment: .leading) {
                                Text("Auslöse-Schwelle").font(.caption2).foregroundStyle(.red)
                            }
                    }
                    .chartYScale(domain: 0...100)
                    .frame(height: 200)
                }

                Card(title: "Live-Signal (CSI-Unterträger)", systemImage: "waveform", tint: .purple) {
                    CSIWaterfall(frames: client.ampFrames)
                        .frame(height: 160)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    Text("Jede Zeile ist ein Messzeitpunkt, jede Spalte ein WLAN-Unterträger. Bewegung erzeugt sichtbare Muster.")
                        .font(.caption2).foregroundStyle(.secondary)
                }

                Card(title: "Vitalwerte-Verlauf", systemImage: "heart.text.square", tint: .pink) {
                    Chart {
                        ForEach(client.breathHistory) { p in
                            LineMark(x: .value("Zeit", p.date), y: .value("/min", p.value), series: .value("Art", "Atmung"))
                                .foregroundStyle(.cyan)
                        }
                        ForEach(client.heartHistory) { p in
                            LineMark(x: .value("Zeit", p.date), y: .value("/min", p.value), series: .value("Art", "Herz"))
                                .foregroundStyle(.red)
                        }
                    }
                    .chartForegroundStyleScale(["Atmung": Color.cyan, "Herz": Color.red])
                    .frame(height: 160)
                }

                Card(title: "Ereignisse", systemImage: "list.bullet.rectangle", tint: .red) {
                    if client.events.isEmpty {
                        Text("Noch keine Bewegung erkannt.").foregroundStyle(.secondary)
                    } else {
                        ForEach(client.events.prefix(30)) { e in
                            HStack {
                                Image(systemName: "figure.walk").foregroundStyle(.red)
                                Text(e.date, format: .dateTime.day().month().hour().minute().second())
                                Spacer()
                                Text("\(Int(e.level)) %").foregroundStyle(.secondary)
                            }
                            .font(.callout)
                            Divider()
                        }
                        Button("Liste leeren", role: .destructive) { client.clearEvents() }
                            .font(.callout)
                    }
                }
            }
            .padding()
        }
        .navigationTitle("Bewegung")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ConnectionBadge() } }
    }
}

/// Wasserfall-Darstellung der CSI-Amplituden
struct CSIWaterfall: View {
    var frames: [[Int]]

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            guard let width = frames.map(\.count).max(), width > 0, !frames.isEmpty else { return }
            let rows = DeviceClient.maxFrames
            let cw = size.width / CGFloat(width)
            let rh = size.height / CGFloat(rows)
            for (r, f) in frames.reversed().enumerated() {
                let mean = Double(f.reduce(0, +)) / Double(max(f.count, 1))
                for (c, v) in f.enumerated() where v > 0 {
                    let norm = min(max(Double(v) / max(mean * 2, 1), 0), 1)
                    let color = Color(hue: 0.7 - 0.7 * norm, saturation: 0.9, brightness: 0.3 + 0.7 * norm)
                    ctx.fill(Path(CGRect(x: CGFloat(c) * cw, y: CGFloat(r) * rh, width: cw + 0.5, height: rh + 0.5)),
                             with: .color(color))
                }
            }
        }
    }
}
