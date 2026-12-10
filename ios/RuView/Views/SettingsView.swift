import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var client: DeviceClient
    @State private var draft: DeviceConfig?
    @State private var saving = false
    @AppStorage("notifyEnabled") private var notifyEnabled = true
    @AppStorage("notifySound") private var notifySound = true
    @AppStorage("notifyCooldown") private var notifyCooldown = 30.0

    var body: some View {
        Form {
            Section("Sensor") {
                NavigationLink { SensorEditView(client: client) } label: {
                    KeyValueRow(key: client.deviceName, value: client.host, systemImage: "sensor.fill")
                }
                NavigationLink { SensorsView() } label: {
                    Label("Alle Sensoren & Fernzugriff", systemImage: "globe")
                }
                if draft != nil {
                    TextField("Gerätename", text: binding(\.deviceName))
                }
            }

            if draft != nil {
                Section {
                    VStack(alignment: .leading) {
                        Text("Reichweite: \(String(format: "%.1f", draft!.rangeM)) m")
                        Slider(value: binding(\.rangeM), in: 0.5...10, step: 0.5)
                    }
                    VStack(alignment: .leading) {
                        Text("Empfindlichkeit: \(draft!.sensitivity) %")
                        Slider(value: intBinding(\.sensitivity), in: 1...100, step: 1)
                    }
                    Picker("Abtastrate", selection: binding(\.sampleRateHz)) {
                        ForEach([10, 20, 30, 50, 80, 100], id: \.self) { Text("\($0) Hz").tag($0) }
                    }
                    Stepper("Sendeleistung: \(draft!.txPowerDbm) dBm", value: binding(\.txPowerDbm), in: 2...20)
                    Stepper("Bewegung halten: \(draft!.motionHoldS) s", value: binding(\.motionHoldS), in: 1...120)
                    Toggle("Herzschlag & Atmung messen", isOn: binding(\.vitalsEnabled))
                } header: { Text("Erfassung") } footer: {
                    Text("Größere Reichweite und höhere Empfindlichkeit erkennen Bewegung weiter entfernt, erzeugen aber mehr Fehlalarme. Mehr Sendeleistung und Abtastrate verbessern das Signal und erhöhen den Stromverbrauch. Für Herzschlag/Atmung: Person ruhig, 0,5–2 m vom Sensor.")
                }

                Section {
                    Toggle("Benachrichtigungen in der App", isOn: $notifyEnabled)
                    Toggle("Ton", isOn: $notifySound)
                    Stepper("Höchstens alle \(Int(notifyCooldown)) s", value: $notifyCooldown, in: 5...600, step: 5)
                    Button("Test-Benachrichtigung") { NotificationManager.shared.sendTest() }
                } header: { Text("Benachrichtigungen (App)") } footer: {
                    Text("Meldet „Bewegung erkannt“, solange die App geöffnet ist oder kurz im Hintergrund läuft.")
                }

                Section {
                    TextField("Thema (z. B. mein-ruview-4711)", text: binding(\.ntfyTopic))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Server", text: binding(\.ntfyServer))
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    Stepper("Abstand: \(draft!.notifyCooldownS) s", value: binding(\.notifyCooldownS), in: 5...3600, step: 5)
                    Button("Push-Test senden") { Task { await client.command("test_notification") } }
                    Toggle("Status für Fernzugriff senden", isOn: Binding(
                        get: { draft?.remoteEnabled ?? true },
                        set: { draft?.remoteEnabled = $0 }))
                    Stepper("Status alle \((draft?.remoteIntervalS ?? 600) / 60) Min",
                            value: Binding(get: { draft?.remoteIntervalS ?? 600 }, set: { draft?.remoteIntervalS = $0 }),
                            in: 60...3600, step: 60)
                } header: { Text("Push, auch wenn die App geschlossen ist (ntfy)") } footer: {
                    Text("Der Sensor sendet selbst eine Push-Nachricht über ntfy.sh. Installiere die kostenlose App „ntfy“ und abonniere dort dasselbe Thema. Wähle ein schwer zu erratendes Thema.")
                }

                Section {
                    Toggle("INA219-Strommesser verwenden", isOn: binding(\.ina219Enabled))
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
                            Text("Versorgungsspannung (V)")
                            TextField("5.0", value: binding(\.supplyVoltage), format: .number)
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                    }
                } header: { Text("Strommessung") } footer: {
                    Text("Ohne INA219 wird der Verbrauch aus Funkaktivität, Sendeleistung und LED geschätzt.")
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
                            if saving { ProgressView() } else { Text("Auf Sensor speichern").bold() }
                            Spacer()
                        }
                    }
                    .disabled(draft == client.config || saving)
                    Button("Änderungen verwerfen") { draft = client.config }
                        .disabled(draft == client.config)
                }
            } else {
                Section { Text("Einstellungen werden geladen …").foregroundStyle(.secondary) }
            }

            Section("Hilfe") {
                NavigationLink { HelpView() } label: { Label("Anleitung & Tipps", systemImage: "questionmark.circle") }
                KeyValueRow(key: "App-Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")
            }
        }
        .navigationTitle("Einstellungen")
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
