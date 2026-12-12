import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var client: DeviceClient
    @State private var draft: DeviceConfig?
    @State private var saving = false
    @AppStorage("notifyEnabled") private var notifyEnabled = true
    @AppStorage("notifySound") private var notifySound = true
    @AppStorage("notifyCooldown") private var notifyCooldown = 30.0
    @AppStorage(Lang.storageKey) private var language = AppLanguage.system.rawValue
    @State private var showIntro = false

    var body: some View {
        Form {
            Section {
                Picker(selection: $language) {
                    ForEach(AppLanguage.allCases) { Text("\($0.flag)  \($0.title)").tag($0.rawValue) }
                } label: {
                    Label(L("App language"), systemImage: "globe")
                }
            } header: { Text(L("Language")) } footer: {
                Text(L("Push messages from the sensors are always in English."))
            }
            Section("Sensor") {
                NavigationLink { SensorEditView(client: client) } label: {
                    KeyValueRow(key: client.deviceName, value: client.host, systemImage: "sensor.fill")
                }
                NavigationLink { SensorsView() } label: {
                    Label(L("All sensors & remote access"), systemImage: "globe")
                }
                if draft != nil {
                    TextField(L("Device name"), text: binding(\.deviceName))
                }
            }

            FirmwareUpdateSection(client: client)

            if draft != nil {
                Section {
                    VStack(alignment: .leading) {
                        Text(L("Range: %@ m", String(format: "%.1f", draft!.rangeM)))
                        Slider(value: binding(\.rangeM), in: 0.5...10, step: 0.5)
                    }
                    VStack(alignment: .leading) {
                        Text(L("Sensitivity: %@ %%", "\(draft!.sensitivity)"))
                        Slider(value: intBinding(\.sensitivity), in: 1...100, step: 1)
                    }
                    Picker(L("Sample rate"), selection: binding(\.sampleRateHz)) {
                        ForEach([10, 20, 30, 50, 80, 100], id: \.self) { Text("\($0) Hz").tag($0) }
                    }
                    Stepper(L("Transmit power: %@ dBm", "\(draft!.txPowerDbm)"), value: binding(\.txPowerDbm), in: 2...20)
                    Stepper(L("Hold motion: %@ s", "\(draft!.motionHoldS)"), value: binding(\.motionHoldS), in: 1...120)
                    Toggle(L("Measure heart rate & breathing"), isOn: binding(\.vitalsEnabled))
                } header: { Text(L("Detection")) } footer: {
                    Text(L("A larger range and higher sensitivity detect motion further away but cause more false alarms. More transmit power and sample rate improve the signal and increase power consumption. For heart rate/breathing: person still, 0.5–2 m from the sensor."))
                }

                Section {
                    Toggle(L("In-app notifications"), isOn: $notifyEnabled)
                    Toggle(L("Sound"), isOn: $notifySound)
                    Stepper(L("At most every %@ s", "\(Int(notifyCooldown))"), value: $notifyCooldown, in: 5...600, step: 5)
                    Button(L("Test notification")) { NotificationManager.shared.sendTest() }
                } header: { Text(L("Notifications (app)")) } footer: {
                    Text(L("Reports “Motion detected” while the app is open or briefly running in the background."))
                }

                Section {
                    TextField(L("Topic (e.g. my-ruview-4711)"), text: binding(\.ntfyTopic))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Server", text: binding(\.ntfyServer))
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    Stepper(L("Interval: %@ s", "\(draft!.notifyCooldownS)"), value: binding(\.notifyCooldownS), in: 5...3600, step: 5)
                    Button(L("Send push test")) { Task { await client.command("test_notification") } }
                    Toggle(L("Send status for remote access"), isOn: Binding(
                        get: { draft?.remoteEnabled ?? true },
                        set: { draft?.remoteEnabled = $0 }))
                    Stepper(L("Status every %@ min", "\((draft?.remoteIntervalS ?? 1800) / 60)"),
                            value: Binding(get: { draft?.remoteIntervalS ?? 1800 }, set: { draft?.remoteIntervalS = $0 }),
                            in: 600...7200, step: 600)
                } header: { Text(L("Push even when the app is closed (ntfy)")) } footer: {
                    Text(L("The sensor itself sends a push message via ntfy.sh. Install the free “ntfy” app and subscribe to the same topic there. Choose a topic that is hard to guess."))
                }

                Section {
                    Toggle(L("Use INA219 power meter"), isOn: binding(\.ina219Enabled))
                    if draft!.ina219Enabled {
                        Stepper("SDA: GPIO \(draft!.ina219Sda)", value: binding(\.ina219Sda), in: 0...23)
                        Stepper("SCL: GPIO \(draft!.ina219Scl)", value: binding(\.ina219Scl), in: 0...23)
                        HStack {
                            Text("Shunt (Ω)")
                            TextField("0.1", value: binding(\.ina219ShuntOhm), format: .number)
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                    } else {
                        HStack {
                            Text(L("Supply voltage (V)"))
                            TextField("5.0", value: binding(\.supplyVoltage), format: .number)
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                    }
                } header: { Text(L("Power measurement")) } footer: {
                    Text(L("Without an INA219 the consumption is estimated from radio activity, transmit power and LED."))
                }

                Section {
                    Button {
                        guard let d = draft else { return }
                        saving = true
                        Task {
                            await client.saveConfig(d)
                            draft = client.config
                            saving = false
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if saving { ProgressView() } else { Text(L("Save to sensor")).bold() }
                            Spacer()
                        }
                    }
                    .disabled(draft == client.config || saving)
                    Button(L("Discard changes")) { draft = client.config }
                        .disabled(draft == client.config)
                }
            } else {
                Section { Text(L("Loading settings …")).foregroundStyle(.secondary) }
            }

            Section(L("Help")) {
                NavigationLink { HelpView() } label: { Label(L("Guide & tips"), systemImage: "questionmark.circle") }
                Button { showIntro = true } label: { Label(L("Show introduction"), systemImage: "sparkles") }
                KeyValueRow(key: L("App version"), value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")
            }
            Section(L("Credits")) {
                CreditsView()
            }
        }
        .navigationTitle(L("Settings"))
        .fullScreenCover(isPresented: $showIntro) { OnboardingView { showIntro = false } }
        .sensorToolbar()
        .task {
            if client.config == nil { await client.loadConfig() }
            if draft == nil { draft = client.config }
        }
        .onChange(of: client.config) { _, new in
            if draft == nil { draft = new }
        }
    }

    private func binding<T>(_ kp: WritableKeyPath<DeviceConfig, T>) -> Binding<T> {
        Binding(get: { draft![keyPath: kp] }, set: { draft![keyPath: kp] = $0 })
    }

    private func intBinding(_ kp: WritableKeyPath<DeviceConfig, Int>) -> Binding<Double> {
        Binding(get: { Double(draft![keyPath: kp]) }, set: { draft![keyPath: kp] = Int($0) })
    }
}

/// Author credits
struct CreditsView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Made by")).font(.caption).foregroundStyle(.secondary)
                    Text("tec-ali").font(.title3.weight(.bold))
                }
            }
            Text(L("Idea, development and design of the RuView app and the ESP32-C6 firmware."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        Link(destination: TecAli.website) {
            Label(L("Visit tecali.de"), systemImage: "globe")
        }
        Link(destination: URL(string: "https://github.com/tec-ali")!) {
            Label("github.com/tec-ali", systemImage: "link")
        }
        Text(L("© 2026 tec-ali · MIT License")).font(.caption2).foregroundStyle(.secondary)
    }
}
