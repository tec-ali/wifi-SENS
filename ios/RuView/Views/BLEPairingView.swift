import SwiftUI

struct BLEPairingView: View {
    var onDone: () -> Void = {}
    @EnvironmentObject var store: DeviceStore
    @StateObject private var ble = BLEProvisioner()
    @Environment(\.dismiss) private var dismiss
    @State private var ssid = ""
    @State private var password = ""
    @State private var showPassword = false

    var body: some View {
        Form {
            switch ble.phase {
            case .idle, .searching, .bluetoothUnavailable:
                searchSection
            case .connecting:
                Section { HStack { ProgressView(); Text("Verbinde mit \(ble.connectedName ?? "Sensor") …") } }
            case .ready, .wifiScanning:
                wifiSection
            case .wifiConnecting(let name):
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        VStack(alignment: .leading) {
                            Text("Sensor verbindet sich mit „\(name)“ …")
                            Text("Das dauert bis zu 30 Sekunden.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            case .success(let ip):
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Gekoppelt!", systemImage: "checkmark.circle.fill")
                            .font(.title2.bold()).foregroundStyle(.green)
                        Text("Der Sensor ist jetzt im WLAN „\(ble.status?.ssid ?? ssid)“ unter \(ip) erreichbar.")
                    }
                    .padding(.vertical, 6)
                    Button {
                        store.add(name: ble.status?.name ?? ble.connectedName ?? "", host: ip)
                        ble.disconnect()
                        dismiss()
                        onDone()
                    } label: {
                        Text("Sensor verwenden").bold().frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } footer: {
                    Text("Das iPhone muss im selben WLAN sein wie der Sensor.")
                }
            case .failed(let msg):
                Section {
                    Label(msg, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    if ble.status != nil {
                        Button("Erneut versuchen") { ble.scanWiFi() }
                    }
                    Button("Neu suchen") {
                        ble.disconnect()
                        ble.startSearch()
                    }
                }
            }
        }
        .navigationTitle("Per Bluetooth koppeln")
        .onAppear { ble.startSearch() }
        .onDisappear {
            ble.stopSearch()
            if case .success = ble.phase {} else { ble.disconnect() }
        }
    }

    @ViewBuilder private var searchSection: some View {
        Section {
            if case .bluetoothUnavailable(let msg) = ble.phase {
                Label(msg, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                Button("Erneut versuchen") { ble.startSearch() }
            } else {
                HStack {
                    ProgressView()
                    Text("Suche RuView-Sensoren …").padding(.leading, 6)
                }
            }
            ForEach(ble.sensors) { s in
                Button { ble.connect(s) } label: {
                    HStack {
                        Image(systemName: "sensor.tag.radiowaves.forward.fill").foregroundStyle(.tint)
                        Text(s.name).foregroundStyle(.primary)
                        Spacer()
                        Text("\(s.rssi) dBm").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: { Text("Sensoren in der Nähe") } footer: {
            Text("Der Sensor ist in den ersten 5 Minuten nach dem Einschalten und im Setup-Modus per Bluetooth erreichbar. Wird er nicht gefunden: Sensor kurz vom Strom trennen und wieder anschließen.")
        }
    }

    @ViewBuilder private var wifiSection: some View {
        Section {
            if ble.phase == .wifiScanning {
                HStack { ProgressView(); Text("Suche WLAN-Netze …").padding(.leading, 6) }
            }
            ForEach(ble.networks) { n in
                Button { ssid = n.ssid } label: {
                    HStack {
                        Image(systemName: n.rssi > -60 ? "wifi" : (n.rssi > -75 ? "wifi" : "wifi.exclamationmark"))
                        Text(n.ssid).foregroundStyle(.primary)
                        if n.secure { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        if ssid == n.ssid { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
            }
            Button("Erneut suchen") { ble.scanWiFi() }
                .disabled(ble.phase == .wifiScanning)
        } header: { Text("1. WLAN wählen (\(ble.connectedName ?? "Sensor"))") } footer: {
            Text("Nur 2,4-GHz-Netze werden angezeigt.")
        }

        Section("2. Zugangsdaten") {
            TextField("WLAN-Name (SSID)", text: $ssid)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            HStack {
                if showPassword {
                    TextField("Passwort", text: $password)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } else {
                    SecureField("Passwort", text: $password)
                }
                Button { showPassword.toggle() } label: {
                    Image(systemName: showPassword ? "eye.slash" : "eye")
                }
                .buttonStyle(.borderless)
            }
            Button {
                ble.connectWiFi(ssid: ssid, password: password)
            } label: {
                Text("Sensor mit WLAN verbinden").bold().frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(ssid.isEmpty)
        }
    }
}
