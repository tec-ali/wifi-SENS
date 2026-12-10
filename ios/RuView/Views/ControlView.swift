import SwiftUI
import Charts

struct ControlView: View {
    @EnvironmentObject var client: DeviceClient
    @State private var confirmReset = false
    @State private var confirmRestart = false
    @State private var calibSeconds = 15

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(
                    get: { client.config?.ledEnabled ?? true },
                    set: { v in Task { await client.patchConfig(["led_enabled": v]) } })) {
                    Label("Status-LED", systemImage: "lightbulb.fill")
                }
                VStack(alignment: .leading) {
                    Text("Helligkeit \(client.config?.ledBrightness ?? 20) %")
                    Slider(value: Binding(
                        get: { Double(client.config?.ledBrightness ?? 20) },
                        set: { v in client.config?.ledBrightness = Int(v) }),
                           in: 1...100, step: 1,
                           onEditingChanged: { editing in
                        if !editing, let b = client.config?.ledBrightness {
                            Task { await client.patchConfig(["led_brightness": b]) }
                        }
                    })
                }
                Button { Task { await client.command("identify", seconds: 5) } } label: {
                    Label("Sensor finden (LED blinkt)", systemImage: "light.beacon.max")
                }
            } header: { Text("LED") } footer: {
                Text("Grün = ruhig · Türkis = Person anwesend · Rot = Bewegung · Blau blinkend = Setup-Modus · Lila = Kalibrierung")
            }

            Section {
                if let c = client.live?.calib, c.active {
                    VStack(alignment: .leading) {
                        Text("Kalibrierung läuft – bitte Raum verlassen")
                        ProgressView(value: c.progress)
                    }
                } else {
                    Stepper("Dauer: \(calibSeconds) s", value: $calibSeconds, in: 5...60, step: 5)
                    Button { Task { await client.command("calibrate", seconds: calibSeconds) } } label: {
                        Label("Leeren Raum kalibrieren", systemImage: "scope")
                    }
                    Button { Task { await client.command("calibration_reset") } } label: {
                        Label("Automatische Kalibrierung", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                KeyValueRow(key: "Status", value: (client.live?.calib.calibrated ?? false) ? "Kalibriert" : "Automatisch")
            } header: { Text("Kalibrierung") } footer: {
                Text("Für die beste Erkennung: Raum verlassen, Kalibrierung starten und erst nach Ablauf zurückkommen.")
            }

            Section("Stromverbrauch") {
                if let p = client.live?.power {
                    KeyValueRow(key: "Leistung", value: powerText(p.mw), systemImage: "bolt.fill")
                    KeyValueRow(key: "Strom", value: String(format: "%.1f mA", p.ma), systemImage: "arrow.right.circle")
                    KeyValueRow(key: "Spannung", value: String(format: "%.2f V", p.v), systemImage: "minus.plus.batteryblock")
                    KeyValueRow(key: "Energie seit Start", value: energyText(p.mwh), systemImage: "sum")
                    KeyValueRow(key: "Hochrechnung / Tag", value: energyText(p.mw * 24), systemImage: "calendar")
                    KeyValueRow(key: "Messart", value: p.measured ? "INA219 (gemessen)" : "Schätzung")
                }
                Chart(client.powerHistory) { p in
                    LineMark(x: .value("Zeit", p.date), y: .value("mW", p.value)).foregroundStyle(.yellow)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 120)
                Button { Task { await client.command("reset_energy") } } label: {
                    Label("Energiezähler zurücksetzen", systemImage: "gobackward")
                }
            }

            Section("Gerät") {
                Button { confirmRestart = true } label: { Label("Sensor neu starten", systemImage: "restart") }
                Button(role: .destructive) { confirmReset = true } label: {
                    Label("Auf Werkseinstellungen zurücksetzen", systemImage: "trash")
                }
            }
        }
        .navigationTitle("Steuerung")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ConnectionBadge() } }
        .confirmationDialog("Sensor neu starten?", isPresented: $confirmRestart, titleVisibility: .visible) {
            Button("Neu starten") { Task { await client.command("restart") } }
        }
        .confirmationDialog("Alle Einstellungen inkl. WLAN löschen?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Zurücksetzen", role: .destructive) { Task { await client.command("factory_reset") } }
        } message: {
            Text("Der Sensor startet danach im Setup-Modus (Hotspot „RuView-Setup-…“).")
        }
    }
}
