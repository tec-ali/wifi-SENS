import SwiftUI

/// Zwei Sensoren miteinander koppeln (ESP-NOW) für eine zusätzliche Messstrecke
struct PairingView: View {
    @EnvironmentObject var store: DeviceStore
    @State private var aID: UUID?
    @State private var bID: UUID?
    @State private var busy = false
    @State private var result: String?

    private var a: DeviceClient? { store.clients.first { $0.id == aID } }
    private var b: DeviceClient? { store.clients.first { $0.id == bID } }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 18) {
                        Image(systemName: "sensor.fill").font(.title)
                        PairingBeam()
                        Image(systemName: "sensor.fill").font(.title)
                    }
                    .foregroundStyle(.tint)
                    .frame(maxWidth: .infinity)
                    Text("Gekoppelte Sensoren funken sich direkt an. Dadurch entsteht eine zusätzliche Messstrecke quer durch den Raum – Bewegung und Atmung werden genauer erkannt, und die 3D-Ansicht zeigt grob, auf welcher Seite du bist.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }

            if store.clients.count < 2 {
                Section {
                    Text("Füge zuerst einen zweiten Sensor hinzu (Menü → Sensoren & Fernzugriff).")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section("Sensoren wählen") {
                    Picker("Sensor 1", selection: $aID) {
                        Text("Bitte wählen").tag(UUID?.none)
                        ForEach(store.clients) { Text($0.deviceName).tag(Optional($0.id)) }
                    }
                    Picker("Sensor 2", selection: $bID) {
                        Text("Bitte wählen").tag(UUID?.none)
                        ForEach(store.clients.filter { $0.id != aID }) { Text($0.deviceName).tag(Optional($0.id)) }
                    }
                    Button {
                        Task { await pair() }
                    } label: {
                        HStack {
                            Label("Koppeln", systemImage: "link")
                            Spacer()
                            if busy { ProgressView() }
                        }
                    }
                    .disabled(a == nil || b == nil || busy)
                    Button(role: .destructive) {
                        Task { await unpair() }
                    } label: { Label("Kopplung aufheben", systemImage: "link.badge.plus") }
                        .disabled(a == nil || b == nil || busy)
                    if let r = result { Text(r).font(.footnote).foregroundStyle(.secondary) }
                }
            }

            Section("Status") {
                ForEach(store.clients) { c in PairStatusRow(client: c) }
            }

            Section("Tipps für genaue Ergebnisse") {
                Label("Beide Sensoren im selben Raum, an gegenüberliegenden Seiten, auf ca. 1 m Höhe.", systemImage: "arrow.left.and.right")
                Label("Der Bereich, den du überwachen willst, sollte zwischen den Sensoren liegen.", systemImage: "person.fill")
                Label("Nach dem Koppeln beide Sensoren im leeren Raum kalibrieren.", systemImage: "scope")
                Label("Durch Decken und Wände funktioniert es auch, die Genauigkeit sinkt aber.", systemImage: "building.2")
            }
        }
        .navigationTitle("Sensoren koppeln")
        .onAppear {
            if aID == nil { aID = store.clients.first?.id }
            if bID == nil { bID = store.clients.dropFirst().first?.id }
        }
    }

    private func pair() async {
        guard let a, let b else { return }
        busy = true
        defer { busy = false }
        await a.refreshStatus()
        await b.refreshStatus()
        guard let sa = a.status, let sb = b.status, a.isConnected, b.isConnected else {
            result = "Beide Sensoren müssen im Heimnetz erreichbar sein."
            return
        }
        if sa.wifi.channel != sb.wifi.channel {
            result = "Achtung: Die Sensoren funken auf verschiedenen WLAN-Kanälen (\(sa.wifi.channel) / \(sb.wifi.channel)). Beide müssen mit demselben 2,4-GHz-Netz verbunden sein."
            return
        }
        let ok1 = await a.patchConfig(["partner_mac": sb.wifi.mac])
        let ok2 = await b.patchConfig(["partner_mac": sa.wifi.mac])
        result = ok1 && ok2
            ? "Gekoppelt! In ein paar Sekunden sollte bei beiden „Verbindung aktiv“ stehen. Danach den leeren Raum kalibrieren."
            : "Kopplung fehlgeschlagen – Sensoren erreichbar?"
    }

    private func unpair() async {
        guard let a, let b else { return }
        busy = true
        defer { busy = false }
        _ = await a.patchConfig(["partner_mac": ""])
        _ = await b.patchConfig(["partner_mac": ""])
        result = "Kopplung aufgehoben."
    }
}

struct PairStatusRow: View {
    @ObservedObject var client: DeviceClient
    var body: some View {
        let p = client.live?.partner
        let link = client.live?.links?.dropFirst().first
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(client.deviceName).font(.headline)
                Spacer()
                if p?.configured == true {
                    Label(p?.seen == true ? "Verbindung aktiv" : "Partner nicht gefunden",
                          systemImage: p?.seen == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(p?.seen == true ? .green : .orange)
                } else {
                    Text("nicht gekoppelt").font(.caption).foregroundStyle(.secondary)
                }
            }
            if p?.configured == true, p?.seen == true {
                Text("Partner: \(p?.name ?? "") · Signal \(p?.rssi ?? 0) dBm · \(Int(link?.rate ?? 0)) Messungen/s")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Animierter Funkstrahl zwischen zwei Sensoren
struct PairingBeam: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            HStack(spacing: 6) {
                ForEach(0..<7, id: \.self) { i in
                    let p = (t * 1.2 - Double(i) * 0.12).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .fill(Color.cyan)
                        .frame(width: 6, height: 6)
                        .opacity(0.2 + 0.8 * max(0, sin(p * .pi)))
                }
            }
        }
    }
}
