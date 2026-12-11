import SwiftUI
import Charts

struct MotionView: View {
    @EnvironmentObject var client: DeviceClient
    @State private var window: Double = 120

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Card(title: L("Motion history"), systemImage: "chart.xyaxis.line", tint: .orange) {
                    Picker(L("Time range"), selection: $window) {
                        Text("1 Min").tag(60.0)
                        Text("2 Min").tag(120.0)
                        Text("5 Min").tag(300.0)
                        Text("10 Min").tag(600.0)
                    }
                    .pickerStyle(.segmented)
                    let cutoff = Date().addingTimeInterval(-window)
                    Chart {
                        ForEach(client.motionHistory.filter { $0.date >= cutoff }) { p in
                            AreaMark(x: .value(L("Time"), p.date), y: .value(L("Level"), p.value))
                                .foregroundStyle(LinearGradient(colors: [.red.opacity(0.6), .orange.opacity(0.1)],
                                                                startPoint: .top, endPoint: .bottom))
                                .interpolationMethod(.monotone)
                            LineMark(x: .value(L("Time"), p.date), y: .value(L("Level"), p.value))
                                .foregroundStyle(.orange)
                                .interpolationMethod(.monotone)
                        }
                        RuleMark(y: .value(L("Threshold"), 50))
                            .foregroundStyle(.red.opacity(0.7))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .annotation(position: .top, alignment: .leading) {
                                Text(L("Trigger threshold")).font(.caption2).foregroundStyle(.red)
                            }
                    }
                    .chartYScale(domain: 0...100)
                    .frame(height: 200)
                }

                MotionDiagnosticsCard()

                Card(title: L("Live signal (CSI subcarriers)"), systemImage: "waveform", tint: .purple) {
                    CSIWaterfall(frames: client.ampFrames)
                        .frame(height: 160)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    Text(L("Each row is a point in time, each column a WiFi subcarrier. Motion creates visible patterns."))
                        .font(.caption2).foregroundStyle(.secondary)
                }

                Card(title: L("Vitals history"), systemImage: "heart.text.square", tint: .pink) {
                    Chart {
                        ForEach(client.breathHistory) { p in
                            LineMark(x: .value(L("Time"), p.date), y: .value("/min", p.value), series: .value(L("Type"), L("Breathing")))
                                .foregroundStyle(.cyan)
                        }
                        ForEach(client.heartHistory) { p in
                            LineMark(x: .value(L("Time"), p.date), y: .value("/min", p.value), series: .value(L("Type"), L("Heart")))
                                .foregroundStyle(.red)
                        }
                    }
                    .chartForegroundStyleScale([L("Breathing"): Color.cyan, L("Heart"): Color.red])
                    .frame(height: 160)
                }

                Card(title: L("Events"), systemImage: "list.bullet.rectangle", tint: .red) {
                    if client.events.isEmpty {
                        Text(L("No motion detected yet.")).foregroundStyle(.secondary)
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
                        Button(L("Clear list"), role: .destructive) { client.clearEvents() }
                            .font(.callout)
                    }
                }
            }
            .padding()
        }
        .navigationTitle(L("Motion"))
        .sensorToolbar()
    }
}

/// Waterfall view of the CSI amplitudes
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


/// Shows why the sensor reports motion (reading vs. threshold)
struct MotionDiagnosticsCard: View {
    @EnvironmentObject var client: DeviceClient
    @State private var busy = false

    var body: some View {
        let l = client.live
        let idx = l?.index ?? 0
        let thr = l?.thr ?? client.config?.thresholdIndex ?? 0
        let calibrated = l?.calib.calibrated ?? false
        Card(title: L("Measurement details"), systemImage: "stethoscope", tint: .teal) {
            KeyValueRow(key: L("Reading"), value: String(format: "%.2f×", idx), systemImage: "waveform.path")
            KeyValueRow(key: L("Trigger threshold"), value: thr > 0 ? String(format: "%.2f×", thr) : "–", systemImage: "line.horizontal.3.decrease")
            KeyValueRow(key: L("Calibrated"), value: calibrated ? L("yes") : L("no (automatic)"), systemImage: "scope")
            if let n = l?.autoRecal, n > 0 {
                KeyValueRow(key: L("Self-recalibrated"), value: "\(n)×", systemImage: "arrow.triangle.2.circlepath")
            }
            Text(L("Empty room ≈ 1.0×. Above the threshold it counts as motion. If the sensor reports motion all the time although nobody is there: leave the room and calibrate, lower sensitivity or range, and check for fans, pets or curtains in a draft."))
                .font(.caption2).foregroundStyle(.secondary)
            Button {
                busy = true
                Task {
                    _ = await client.command("calibrate", seconds: 20)
                    busy = false
                }
            } label: {
                Label(busy ? L("Starting …") : L("Calibrate empty room (20 s)"), systemImage: "scope")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            .disabled(busy || (l?.calib.active ?? false))
            if l?.calib.active == true {
                ProgressView(value: l?.calib.progress ?? 0) { Text(L("Calibrating – please leave the room")).font(.caption) }
            }
        }
    }
}
