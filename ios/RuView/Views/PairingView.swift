import SwiftUI

/// Pair two sensors (ESP-NOW) for an extra measurement link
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
                    Text(L("Paired sensors radio each other directly. This creates an extra measurement link across the room – motion and breathing are detected more accurately, and the 3D view roughly shows which side you are on."))
                        .font(.callout).foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }

            if store.clients.count < 2 {
                Section {
                    Text(L("Add a second sensor first (Menu → Sensors & remote access)."))
                        .foregroundStyle(.secondary)
                }
            } else {
                Section(L("Choose sensors")) {
                    Picker("Sensor 1", selection: $aID) {
                        Text(L("Please choose")).tag(UUID?.none)
                        ForEach(store.clients) { Text($0.deviceName).tag(Optional($0.id)) }
                    }
                    Picker("Sensor 2", selection: $bID) {
                        Text(L("Please choose")).tag(UUID?.none)
                        ForEach(store.clients.filter { $0.id != aID }) { Text($0.deviceName).tag(Optional($0.id)) }
                    }
                    Button {
                        Task { await pair() }
                    } label: {
                        HStack {
                            Label(L("Pair"), systemImage: "link")
                            Spacer()
                            if busy { ProgressView() }
                        }
                    }
                    .disabled(a == nil || b == nil || busy)
                    Button(role: .destructive) {
                        Task { await unpair() }
                    } label: { Label(L("Unpair"), systemImage: "link.badge.plus") }
                        .disabled(a == nil || b == nil || busy)
                    if let r = result { Text(r).font(.footnote).foregroundStyle(.secondary) }
                }
            }

            Section("Status") {
                ForEach(store.clients) { c in PairStatusRow(client: c) }
            }

            Section(L("Tips for accurate results")) {
                Label(L("Both sensors in the same room, on opposite sides, at about 1 m height."), systemImage: "arrow.left.and.right")
                Label(L("The area you want to monitor should be between the sensors."), systemImage: "person.fill")
                Label(L("After pairing, calibrate both sensors in the empty room."), systemImage: "scope")
                Label(L("It also works through ceilings and walls, but accuracy drops."), systemImage: "building.2")
            }
        }
        .navigationTitle(L("Pair sensors"))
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
            result = L("Both sensors must be reachable on the home network.")
            return
        }
        if sa.wifi.channel != sb.wifi.channel {
            result = L("Warning: the sensors use different WiFi channels (%@ / %@). Both must be connected to the same 2.4 GHz network.", "\(sa.wifi.channel)", "\(sb.wifi.channel)")
            return
        }
        let ok1 = await a.patchConfig(["partner_mac": sb.wifi.mac])
        let ok2 = await b.patchConfig(["partner_mac": sa.wifi.mac])
        result = ok1 && ok2
            ? L("Paired! In a few seconds both should show “Link active”. Then calibrate the empty room.")
            : L("Pairing failed – are the sensors reachable?")
    }

    private func unpair() async {
        guard let a, let b else { return }
        busy = true
        defer { busy = false }
        _ = await a.patchConfig(["partner_mac": ""])
        _ = await b.patchConfig(["partner_mac": ""])
        result = L("Unpaired.")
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
                    Label(p?.seen == true ? L("Link active") : L("Partner not found"),
                          systemImage: p?.seen == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(p?.seen == true ? .green : .orange)
                } else {
                    Text(L("not paired")).font(.caption).foregroundStyle(.secondary)
                }
            }
            if p?.configured == true, p?.seen == true {
                Text(L("Partner: %@ · signal %@ dBm · %@ samples/s", p?.name ?? "", "\(p?.rssi ?? 0)", "\(Int(link?.rate ?? 0))"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Animated radio beam between two sensors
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
