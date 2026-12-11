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
                Section { HStack { ProgressView(); Text(L("Connecting to %@ …", ble.connectedName ?? "Sensor")) } }
            case .ready, .wifiScanning:
                wifiSection
            case .wifiConnecting(let name):
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        VStack(alignment: .leading) {
                            Text(L("Sensor is connecting to “%@” …", name))
                            Text(L("This takes up to 30 seconds.")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            case .success(let ip):
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(L("Paired!"), systemImage: "checkmark.circle.fill")
                            .font(.title2.bold()).foregroundStyle(.green)
                        Text(L("The sensor is now on the WiFi “%@” at %@.", ble.status?.ssid ?? ssid, ip))
                    }
                    .padding(.vertical, 6)
                    Button {
                        store.add(name: ble.status?.name ?? ble.connectedName ?? "", host: ip)
                        ble.disconnect()
                        dismiss()
                        onDone()
                    } label: {
                        Text(L("Use sensor")).bold().frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } footer: {
                    Text(L("The iPhone must be on the same WiFi as the sensor."))
                }
            case .failed(let msg):
                Section {
                    Label(msg, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    if ble.status != nil {
                        Button(L("Try again")) { ble.scanWiFi() }
                    }
                    Button(L("Scan again")) {
                        ble.disconnect()
                        ble.startSearch()
                    }
                }
            }
        }
        .navigationTitle(L("Pair via Bluetooth"))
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
                Button(L("Try again")) { ble.startSearch() }
            } else {
                HStack {
                    ProgressView()
                    Text(L("Searching for RuView sensors …")).padding(.leading, 6)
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
        } header: { Text(L("Nearby sensors")) } footer: {
            Text(L("The sensor can be reached via Bluetooth during the first 5 minutes after power-on and in setup mode. If it is not found: unplug the sensor briefly and plug it back in."))
        }
    }

    @ViewBuilder private var wifiSection: some View {
        Section {
            if ble.phase == .wifiScanning {
                HStack { ProgressView(); Text(L("Scanning WiFi networks …")).padding(.leading, 6) }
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
            Button(L("Search again")) { ble.scanWiFi() }
                .disabled(ble.phase == .wifiScanning)
        } header: { Text(L("1. Choose WiFi (%@)", ble.connectedName ?? "Sensor")) } footer: {
            Text(L("Only 2.4 GHz networks are shown."))
        }

        Section(L("2. Credentials")) {
            TextField(L("WiFi name (SSID)"), text: $ssid)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            HStack {
                if showPassword {
                    TextField(L("Password"), text: $password)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } else {
                    SecureField(L("Password"), text: $password)
                }
                Button { showPassword.toggle() } label: {
                    Image(systemName: showPassword ? "eye.slash" : "eye")
                }
                .buttonStyle(.borderless)
            }
            Button {
                ble.connectWiFi(ssid: ssid, password: password)
            } label: {
                Text(L("Connect sensor to WiFi")).bold().frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(ssid.isEmpty)
        }
    }
}
