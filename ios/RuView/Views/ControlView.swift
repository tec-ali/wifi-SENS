import SwiftUI
import Charts

struct ControlView: View {
    @EnvironmentObject var client: DeviceClient
    @State private var confirmReset = false
    @State private var confirmRestart = false
    @State private var calibSeconds = 15

    var body: some View {
        List {
            Section { RangeControlRow(client: client) } footer: {
                Text(L("Swipe up/down to change the radius, left/right for the sensitivity – like the flashlight on the iPhone."))
            }

            StillPresenceSection(client: client)

            Section {
                Toggle(isOn: Binding(
                    get: { client.config?.ledEnabled ?? true },
                    set: { v in Task { await client.patchConfig(["led_enabled": v]) } })) {
                    Label(L("Status LED"), systemImage: "lightbulb.fill")
                }
                VStack(alignment: .leading) {
                    Text(L("Brightness %@ %%", "\(client.config?.ledBrightness ?? 20)"))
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
                    Label(L("Find sensor (LED blinks)"), systemImage: "light.beacon.max")
                }
            } header: { Text("LED") } footer: {
                Text(L("Green = quiet · Teal = person present · Red = motion · Blinking blue = setup mode · Purple = calibration"))
            }

            Section {
                if let c = client.live?.calib, c.active {
                    VStack(alignment: .leading) {
                        Text(L("Calibrating – please leave the room"))
                        ProgressView(value: c.progress)
                    }
                } else {
                    Stepper(L("Duration: %@ s", "\(calibSeconds)"), value: $calibSeconds, in: 5...60, step: 5)
                    Button { Task { await client.command("calibrate", seconds: calibSeconds) } } label: {
                        Label(L("Calibrate empty room"), systemImage: "scope")
                    }
                    Button { Task { await client.command("calibration_reset") } } label: {
                        Label(L("Automatic calibration"), systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                KeyValueRow(key: "Status", value: (client.live?.calib.calibrated ?? false) ? L("Calibrated") : L("Automatic"))
            } header: { Text(L("Calibration")) } footer: {
                Text(L("For best detection: leave the room, start calibration and only come back when it has finished."))
            }

            Section(L("Power consumption")) {
                if let p = client.live?.power {
                    KeyValueRow(key: L("Power"), value: powerText(p.mw), systemImage: "bolt.fill")
                    KeyValueRow(key: L("Current"), value: String(format: "%.1f mA", p.ma), systemImage: "arrow.right.circle")
                    KeyValueRow(key: L("Voltage"), value: String(format: "%.2f V", p.v), systemImage: "minus.plus.batteryblock")
                    KeyValueRow(key: L("Energy since start"), value: energyText(p.mwh), systemImage: "sum")
                    KeyValueRow(key: L("Projected / day"), value: energyText(p.mw * 24), systemImage: "calendar")
                    KeyValueRow(key: L("Method"), value: p.measured ? L("INA219 (measured)") : L("Estimate"))
                }
                Chart(client.powerHistory) { p in
                    LineMark(x: .value(L("Time"), p.date), y: .value("mW", p.value)).foregroundStyle(.yellow)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 120)
                Button { Task { await client.command("reset_energy") } } label: {
                    Label(L("Reset energy counter"), systemImage: "gobackward")
                }
            }

            Section(L("Device")) {
                Button { confirmRestart = true } label: { Label(L("Restart sensor"), systemImage: "restart") }
                Button(role: .destructive) { confirmReset = true } label: {
                    Label(L("Reset to factory settings"), systemImage: "trash")
                }
            }
        }
        .navigationTitle(L("Control"))
        .sensorToolbar()
        .confirmationDialog(L("Restart sensor?"), isPresented: $confirmRestart, titleVisibility: .visible) {
            Button(L("Restart")) { Task { await client.command("restart") } }
        }
        .confirmationDialog(L("Delete all settings including WiFi?"), isPresented: $confirmReset, titleVisibility: .visible) {
            Button(L("Reset"), role: .destructive) { Task { await client.command("factory_reset") } }
        } message: {
            Text(L("The sensor then starts in setup mode (hotspot “RuView-Setup-…”)."))
        }
    }
}
