import SwiftUI

struct AddSensorView: View {
    var firstRun: Bool
    @EnvironmentObject var store: DeviceStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var discovery = Discovery()
    @StateObject private var helper = SetupHelper()
    @State private var manualHost = ""
    @State private var manualName = ""
    @State private var networks: [WiFiNetwork] = []
    @State private var ssid = ""
    @State private var password = ""
    @State private var scanningWiFi = false
    @State private var showHotspot = false

    var body: some View {
        Form {
            if firstRun {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 44)).foregroundStyle(.tint)
                            .symbolEffect(.variableColor.iterative, options: .repeating)
                        Text(L("Welcome to RuView")).font(.title2.bold())
                        Text(L("Add your first ESP32-C6 sensor. You can add more sensors (e.g. “Upstairs” and “Downstairs”) at any time from the menu."))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            }

            Section {
                NavigationLink {
                    BLEPairingView(onDone: { dismissIfNeeded() })
                } label: {
                    Label(L("Pair a new sensor via Bluetooth"), systemImage: "dot.radiowaves.left.and.right")
                        .font(.headline)
                }
            } header: { Text(L("New sensor")) } footer: {
                Text(L("The sensor is connected to your WiFi via Bluetooth and added automatically."))
            }

            Section {
                Button {
                    Task { await discovery.scan() }
                } label: {
                    HStack {
                        Label(L("Find sensors on WiFi"), systemImage: "magnifyingglass")
                        Spacer()
                        if discovery.scanning { ProgressView(value: discovery.progress).frame(width: 60) }
                    }
                }
                .disabled(discovery.scanning)
                ForEach(discovery.devices) { d in
                    let known = store.clients.contains { $0.host == d.host }
                    Button {
                        if d.setupMode { showHotspot = true; manualHost = d.host } else { add(d.name, d.host) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(d.name).font(.headline)
                                Text("\(d.host) · FW \(d.firmware)" + (d.setupMode ? " · " + L("Setup mode") : ""))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: known ? "checkmark.circle.fill" : "plus.circle.fill")
                                .foregroundStyle(known ? .green : .accentColor)
                        }
                    }
                }
                if !discovery.scanning && discovery.devices.isEmpty && discovery.progress >= 1 {
                    Text(L("No sensor found. Are the iPhone and sensor on the same WiFi?")).foregroundStyle(.secondary)
                }
            } header: { Text(L("Already set-up sensor")) }

            Section(L("Manual")) {
                TextField(L("Name, e.g. Upstairs"), text: $manualName)
                TextField(L("IP address, e.g. 192.168.0.50"), text: $manualHost)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(L("Add")) { add(manualName, manualHost.trimmingCharacters(in: .whitespaces)) }
                    .disabled(manualHost.isEmpty)
                Button(L("Set up via setup hotspot (192.168.4.1)")) {
                    manualHost = "192.168.4.1"
                    showHotspot = true
                }
            }

            if showHotspot {
                Section {
                    Button {
                        Task {
                            scanningWiFi = true
                            networks = await helper.client.scanWiFi(host: manualHost)
                            scanningWiFi = false
                        }
                    } label: {
                        HStack {
                            Label(L("Scan WiFi networks"), systemImage: "wifi")
                            Spacer()
                            if scanningWiFi { ProgressView() }
                        }
                    }
                    if !networks.isEmpty {
                        Picker(L("WiFi network"), selection: $ssid) {
                            Text(L("Please choose")).tag("")
                            ForEach(networks) { n in Text("\(n.ssid) (\(n.rssi) dBm)").tag(n.ssid) }
                        }
                    }
                    TextField("SSID", text: $ssid).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField(L("Password"), text: $password)
                    Button(L("Save to sensor")) {
                        Task { _ = await helper.client.setWiFi(ssid: ssid, password: password, host: manualHost) }
                    }
                    .disabled(ssid.isEmpty)
                } header: { Text(L("WiFi via setup hotspot")) } footer: {
                    Text(L("First connect the iPhone to “RuView-Setup-…” (password ruview1234). 2.4 GHz networks only. Then switch the iPhone back to your own WiFi and search for the sensor above."))
                }
            }
        }
        .navigationTitle(firstRun ? L("Setup") : L("Add sensor"))
    }

    private func add(_ name: String, _ host: String) {
        guard !host.isEmpty else { return }
        store.add(name: name, host: host)
        dismissIfNeeded()
    }

    private func dismissIfNeeded() {
        if !firstRun { dismiss() }
    }
}

/// Helper client for setup calls to any address
@MainActor
final class SetupHelper: ObservableObject {
    let client = DeviceClient(device: SensorDevice(name: "Setup", host: "192.168.4.1"))
}

struct HelpView: View {
    var body: some View {
        List {
            Section(L("How it works")) {
                Text(L("The ESP32-C6 constantly sends small packets to your router and measures the channel state information (CSI) of the replies. People in the room change how the radio waves travel. From this the sensor calculates motion, presence, breathing and (experimentally) heart rate."))
            }
            Section(L("Placement")) {
                Label(L("The room should be between the sensor and the router – ideally the person is between the two."), systemImage: "arrow.left.and.right")
                Label(L("For vitals: 0.5–2 m distance, person sits or lies still."), systemImage: "bed.double")
                Label(L("Don't place the sensor right next to metal, a microwave or moving objects (fan, curtain)."), systemImage: "exclamationmark.triangle")
                Label(L("After placing it: calibrate the empty room (Control → Calibration)."), systemImage: "scope")
            }
            Section(L("Accuracy")) {
                Text(L("Motion and breathing work quite reliably with a single ESP32. Heart rate from WiFi signals is experimental and not a medical device – please don't use it for health decisions."))
            }
            Section(L("LED colors")) {
                Label(L("Green: quiet"), systemImage: "circle.fill").foregroundStyle(.green)
                Label(L("Teal: person present"), systemImage: "circle.fill").foregroundStyle(.teal)
                Label(L("Red: motion"), systemImage: "circle.fill").foregroundStyle(.red)
                Label(L("Blinking blue: setup hotspot active"), systemImage: "circle.fill").foregroundStyle(.blue)
                Label(L("Yellow: connecting to WiFi"), systemImage: "circle.fill").foregroundStyle(.yellow)
                Label(L("Blinking purple: calibration"), systemImage: "circle.fill").foregroundStyle(.purple)
            }
            Section(L("Troubleshooting")) {
                Text(L("Sensor not found: the iPhone and sensor must be on the same 2.4 GHz WiFi. Allow the app to access the local network (iOS Settings → RuView → Local Network)."))
                Text(L("Many false alarms: lower sensitivity or range and recalibrate."))
                Text(L("CSI sample rate 0 Hz: does the router block ping? Restart the router or try another channel."))
            }
        }
        .navigationTitle(L("Guide"))
    }
}
