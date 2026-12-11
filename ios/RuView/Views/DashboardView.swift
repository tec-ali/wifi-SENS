import SwiftUI
import Charts

// MARK: - Anordnung der Karten

enum DashCard: String, CaseIterable, Identifiable {
    case house, scene, motion, vitals, activity, power, signal
    var id: String { rawValue }
    var title: String {
        switch self {
        case .house: return "Alle Sensoren"
        case .scene: return "3D-Live-Ansicht"
        case .motion: return "Bewegung"
        case .vitals: return "Herzschlag & Atmung"
        case .activity: return "Aktivität (Verlauf)"
        case .power: return "Stromverbrauch"
        case .signal: return "Funksignal"
        }
    }
    var icon: String {
        switch self {
        case .house: return "house.fill"
        case .scene: return "cube.transparent"
        case .motion: return "figure.walk.motion"
        case .vitals: return "heart.fill"
        case .activity: return "chart.xyaxis.line"
        case .power: return "bolt.fill"
        case .signal: return "antenna.radiowaves.left.and.right"
        }
    }
}

final class DashLayout: ObservableObject {
    @AppStorage("dash.order") private var orderRaw = DashCard.allCases.map(\.rawValue).joined(separator: ",")
    @AppStorage("dash.hidden") private var hiddenRaw = ""

    var order: [DashCard] {
        get {
            var list = orderRaw.split(separator: ",").compactMap { DashCard(rawValue: String($0)) }
            for c in DashCard.allCases where !list.contains(c) {
                if c == .scene { list.insert(c, at: min(1, list.count)) } else { list.append(c) }
            }
            return list
        }
        set { objectWillChange.send(); orderRaw = newValue.map(\.rawValue).joined(separator: ",") }
    }
    var hidden: Set<DashCard> {
        get { Set(hiddenRaw.split(separator: ",").compactMap { DashCard(rawValue: String($0)) }) }
        set { objectWillChange.send(); hiddenRaw = newValue.map(\.rawValue).joined(separator: ",") }
    }
    var visible: [DashCard] { order.filter { !hidden.contains($0) } }

    func reset() {
        order = DashCard.allCases
        hidden = []
    }
}

// MARK: - Übersicht

struct DashboardView: View {
    @EnvironmentObject var client: DeviceClient
    @EnvironmentObject var store: DeviceStore
    @StateObject private var layout = DashLayout()
    @State private var showArrange = false
    @State private var showSensors = false
    @State private var showPairing = false
    @State private var show3D = false
    @State private var appeared = false

    var body: some View {
        ZStack {
            AnimatedBackground(alert: client.live?.motion == true)
            ScrollView {
                VStack(spacing: 14) {
                    ModeBanner()
                    ForEach(Array(layout.visible.enumerated()), id: \.element) { i, card in
                        cardView(card)
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared ? 0 : 30)
                            .animation(.spring(response: 0.5, dampingFraction: 0.8).delay(Double(i) * 0.06), value: appeared)
                    }
                    Button { showArrange = true } label: {
                        Label("Übersicht anordnen", systemImage: "square.grid.2x2")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .padding(.top, 4)
                }
                .padding()
                .animation(.spring(response: 0.45, dampingFraction: 0.85), value: layout.visible)
            }
            .refreshable {
                await client.refreshAll()
                await client.fetchRemote()
            }
        }
        .sensorToolbar()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { mainMenu }
        }
        .sheet(isPresented: $showArrange) { ArrangeView(layout: layout) }
        .sheet(isPresented: $showSensors) { NavigationStack { SensorsView() } }
        .sheet(isPresented: $showPairing) { NavigationStack { PairingView() } }
        .fullScreenCover(isPresented: $show3D) { Scene3DScreen().environmentObject(client) }
        .onAppear { appeared = true }
    }

    private var mainMenu: some View {
        Menu {
            Section("Sensor") {
                ForEach(store.clients) { c in
                    Button { store.select(c) } label: {
                        Label(c.deviceName, systemImage: c.id == client.id ? "checkmark.circle.fill" : "sensor.fill")
                    }
                }
            }
            Section {
                Button { show3D = true } label: { Label("3D-Live-Ansicht", systemImage: "cube.transparent") }
                Button { showSensors = true } label: { Label("Sensoren & Fernzugriff", systemImage: "globe") }
                Button { showPairing = true } label: { Label("Sensoren koppeln", systemImage: "link") }
                Button { showArrange = true } label: { Label("Übersicht anordnen", systemImage: "square.grid.2x2") }
            }
            Section {
                Button { Task { await client.command("identify", seconds: 5) } } label: {
                    Label("Sensor finden (LED)", systemImage: "light.beacon.max")
                }
                Button { Task { await client.command("calibrate", seconds: 15) } } label: {
                    Label("Kalibrieren", systemImage: "scope")
                }
                Button { NotificationManager.shared.sendTest() } label: {
                    Label("Test-Benachrichtigung", systemImage: "bell.badge")
                }
            }
        } label: {
            Image(systemName: "line.3.horizontal.circle.fill")
                .font(.title3)
                .symbolRenderingMode(.hierarchical)
        }
    }

    @ViewBuilder private func cardView(_ c: DashCard) -> some View {
        switch c {
        case .house: if store.clients.count > 1 { HouseCard() }
        case .scene: Scene3DCard()
        case .motion: MotionStatusCard()
        case .vitals: VitalsCard()
        case .activity: ActivityCard()
        case .power: PowerCard()
        case .signal: SignalCard()
        }
    }
}

/// Hinweis: lokal / Fernzugriff / offline
struct ModeBanner: View {
    @EnvironmentObject var client: DeviceClient

    var body: some View {
        switch client.mode {
        case .local:
            EmptyView()
        case .remote:
            banner("globe", .cyan, "Fernzugriff", client.remoteUpdated.map { "Stand: \(relativeText($0))" } ?? "")
        case .offline:
            if client.remoteConfigured {
                banner("wifi.slash", .orange, "Keine Verbindung", client.remoteError ?? "Warte auf Daten vom Sensor …")
            } else {
                banner("wifi.slash", .orange, "Nicht im Heimnetz",
                       "Richte unter Menü → Sensoren & Fernzugriff den Fernzugriff ein, um auch unterwegs zu sehen.")
            }
        }
    }

    private func banner(_ icon: String, _ tint: Color, _ title: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(tint)
                .symbolEffect(.pulse, options: .repeating)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(text).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - Haus: alle Sensoren

struct HouseCard: View {
    @EnvironmentObject var store: DeviceStore
    @EnvironmentObject var client: DeviceClient

    var body: some View {
        GlassCard(title: "Zuhause", systemImage: "house.fill", tint: .white) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(store.clients) { c in
                    SensorTile(client: c, selected: c.id == client.id)
                        .onTapGesture { store.select(c) }
                }
            }
        }
    }
}

struct SensorTile: View {
    @ObservedObject var client: DeviceClient
    var selected: Bool

    var body: some View {
        let motion = client.live?.motion == true
        let presence = client.live?.presence == true
        let tint: Color = client.mode == .offline ? .gray : (motion ? .red : (presence ? .teal : .green))
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ZStack {
                    RadarPulse(active: motion, color: .red).frame(width: 44, height: 44)
                    Image(systemName: motion ? "figure.walk" : (presence ? "person.fill" : "moon.zzz.fill"))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(tint)
                        .contentTransition(.symbolEffect(.replace))
                }
                .frame(width: 44, height: 44)
                Spacer()
                ModeIcon(client: client)
            }
            Text(client.deviceName).font(.headline).lineLimit(1)
            Text(client.mode == .offline ? "Offline" : (motion ? "Bewegung!" : (presence ? "Anwesend" : "Ruhig")))
                .font(.caption.weight(.semibold)).foregroundStyle(tint)
                .contentTransition(.opacity)
            if let e = client.events.first {
                Text("Zuletzt \(relativeText(e.date))").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(selected ? 0.22 : 0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(selected ? tint.opacity(0.8) : .clear, lineWidth: 1.5))
        .scaleEffect(selected ? 1 : 0.97)
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: selected)
        .animation(.easeInOut, value: motion)
    }
}

// MARK: - Karten

struct MotionStatusCard: View {
    @EnvironmentObject var client: DeviceClient

    var body: some View {
        let l = client.live
        let motion = l?.motion ?? false
        let presence = l?.presence ?? false
        let tint: Color = motion ? .red : (presence ? .teal : .green)
        GlassCard {
            HStack(alignment: .center, spacing: 18) {
                ZStack {
                    RadarPulse(active: motion, color: tint).frame(width: 96, height: 96)
                    Circle().fill(tint.opacity(0.2)).frame(width: 70, height: 70)
                    Image(systemName: motion ? "figure.walk" : (presence ? "person.fill" : "house.fill"))
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(tint)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: motion)
                }
                .frame(width: 96, height: 96)
                VStack(alignment: .leading, spacing: 4) {
                    Text(motion ? "Bewegung erkannt" : (presence ? "Person anwesend" : "Keine Bewegung"))
                        .font(.title3.weight(.bold))
                        .contentTransition(.opacity)
                    HStack(spacing: 4) {
                        Text("Stärke")
                        Text("\(Int(l?.level ?? 0))")
                            .contentTransition(.numericText(value: l?.level ?? 0))
                        Text("%")
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                    Text("\(l?.events ?? 0) Ereignisse heute")
                        .font(.caption).foregroundStyle(.secondary)
                    if let e = client.events.first {
                        Text("Letzte Bewegung \(relativeText(e.date))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            LevelBar(level: l?.level ?? 0)
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.75), value: motion)
        .animation(.snappy, value: l?.level ?? 0)
    }
}

struct LevelBar: View {
    var level: Double
    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.08))
                    Capsule()
                        .fill(LinearGradient(colors: [.green, .yellow, .orange, .red], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(8, g.size.width * min(level, 100) / 100))
                        .shadow(color: level > 50 ? .red.opacity(0.6) : .clear, radius: 8)
                    Rectangle().fill(.white.opacity(0.6)).frame(width: 2).offset(x: g.size.width * 0.5)
                }
            }
            .frame(height: 10)
            HStack {
                Text("ruhig"); Spacer(); Text("Schwelle"); Spacer(); Text("stark")
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct VitalsCard: View {
    @EnvironmentObject var client: DeviceClient

    var body: some View {
        let v = client.live?.vitals
        let hrOK = (v?.heartConf ?? 0) > 0.1 && (v?.heartBpm ?? 0) > 0
        let brOK = (v?.breathConf ?? 0) > 0.1 && (v?.breathBpm ?? 0) > 0
        GlassCard(title: "Vitalwerte", systemImage: "waveform.path.ecg", tint: .pink) {
            HStack(alignment: .top, spacing: 12) {
                vital(icon: AnyView(BeatingHeart(bpm: v?.heartBpm ?? 60, active: hrOK, size: 30)),
                      value: hrOK ? v!.heartBpm : nil, label: "Herzschlag", conf: v?.heartConf ?? 0,
                      history: client.heartHistory, tint: .red, note: "experimentell")
                vital(icon: AnyView(BreathingCircle(bpm: v?.breathBpm ?? 12, active: brOK, size: 40)),
                      value: brOK ? v!.breathBpm : nil, label: "Atmung", conf: v?.breathConf ?? 0,
                      history: client.breathHistory, tint: .cyan, note: nil)
            }
            if let v {
                Text(v.stateText).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func vital(icon: AnyView, value: Double?, label: String, conf: Double,
                       history: [TimePoint], tint: Color, note: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                icon.frame(width: 42, height: 42)
                Spacer()
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let value {
                    Text("\(Int(value.rounded()))")
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .contentTransition(.numericText(value: value))
                    Text("/min").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("--")
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 44, alignment: .bottomLeading)
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
            Text(note ?? " ").font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
            ConfidenceBar(value: conf)
            Chart(history.suffix(120)) { p in
                LineMark(x: .value("Zeit", p.date), y: .value(label, p.value))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(tint.gradient)
            }
            .chartXAxis(.hidden).chartYAxis(.hidden)
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 34)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .animation(.snappy, value: value ?? 0)
    }
}

struct ActivityCard: View {
    @EnvironmentObject var client: DeviceClient

    var body: some View {
        GlassCard(title: "Aktivität – letzte 10 Minuten", systemImage: "chart.xyaxis.line", tint: .orange) {
            Chart {
                ForEach(client.motionHistory) { p in
                    AreaMark(x: .value("Zeit", p.date), y: .value("Stärke", p.value))
                        .foregroundStyle(LinearGradient(colors: [.orange.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Zeit", p.date), y: .value("Stärke", p.value))
                        .foregroundStyle(.orange)
                        .interpolationMethod(.monotone)
                }
                RuleMark(y: .value("Schwelle", 50))
                    .foregroundStyle(.red.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            .chartYScale(domain: 0...100)
            .chartYAxis(.hidden)
            .frame(height: 110)
        }
    }
}

struct PowerCard: View {
    @EnvironmentObject var client: DeviceClient

    var body: some View {
        let p = client.live?.power
        GlassCard(title: "Stromverbrauch", systemImage: "bolt.fill", tint: .yellow) {
            HStack {
                stat(powerText(p?.mw ?? 0), "Leistung", p?.mw ?? 0)
                Spacer()
                stat(String(format: "%.0f mA", p?.ma ?? 0), "Strom", p?.ma ?? 0)
                Spacer()
                stat(energyText(p?.mwh ?? 0), "Energie", p?.mwh ?? 0)
                Spacer()
                stat(energyText((p?.mw ?? 0) * 24), "pro Tag", p?.mw ?? 0)
            }
            Text((p?.measured ?? false) ? "Gemessen mit INA219" : "Geschätzt (ohne Strommesser)")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    func stat(_ v: String, _ k: String, _ raw: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v).font(.headline.monospacedDigit())
                .contentTransition(.numericText(value: raw))
                .animation(.snappy, value: raw)
            Text(k).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct SignalCard: View {
    @EnvironmentObject var client: DeviceClient

    var body: some View {
        let c = client.live?.csi
        GlassCard(title: "Funksignal", systemImage: "antenna.radiowaves.left.and.right", tint: .blue) {
            KeyValueRow(key: "Signalstärke", value: c.map { rssiText($0.rssi) } ?? "–")
            KeyValueRow(key: "CSI-Abtastrate", value: client.mode == .local ? (c.map { String(format: "%.0f Hz", $0.rate) } ?? "–") : "nur im Heimnetz")
            KeyValueRow(key: "Laufzeit", value: client.live.map { formatDuration($0.up) } ?? "–")
        }
    }
}

// MARK: - Anordnen

struct ArrangeView: View {
    @ObservedObject var layout: DashLayout
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(layout.order) { card in
                        HStack(spacing: 12) {
                            Image(systemName: card.icon)
                                .foregroundStyle(.tint)
                                .frame(width: 28)
                            Text(card.title)
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { !layout.hidden.contains(card) },
                                set: { on in
                                    var h = layout.hidden
                                    if on { h.remove(card) } else { h.insert(card) }
                                    withAnimation { layout.hidden = h }
                                }))
                            .labelsHidden()
                        }
                    }
                    .onMove { from, to in
                        var o = layout.order
                        o.move(fromOffsets: from, toOffset: to)
                        withAnimation { layout.order = o }
                    }
                } header: {
                    Text("Karten")
                } footer: {
                    Text("Ziehe die Karten an den Griffen, um die Reihenfolge zu ändern. Mit dem Schalter blendest du eine Karte ein oder aus.")
                }
                Section {
                    Button("Standard wiederherstellen") { withAnimation { layout.reset() } }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Übersicht anordnen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
