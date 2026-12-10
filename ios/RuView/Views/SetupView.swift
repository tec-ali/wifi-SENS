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
                        Text("Willkommen bei RuView").font(.title2.bold())
                        Text("Füge deinen ersten ESP32-C6-Sensor hinzu. Weitere Sensoren (z. B. „Oben“ und „Unten“) kannst du jederzeit über das Menü ergänzen.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            }

            Section {
                NavigationLink {
                    BLEPairingView(onDone: { dismissIfNeeded() })
                } label: {
                    Label("Neuen Sensor per Bluetooth koppeln", systemImage: "dot.radiowaves.left.and.right")
                        .font(.headline)
                }
            } header: { Text("Neuer Sensor") } footer: {
                Text("Der Sensor wird per Bluetooth mit deinem WLAN verbunden und automatisch hinzugefügt.")
            }

            Section {
                Button {
                    Task { await discovery.scan() }
                } label: {
                    HStack {
                        Label("Sensoren im WLAN suchen", systemImage: "magnifyingglass")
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
                                Text("\(d.host) · FW \(d.firmware)" + (d.setupMode ? " · Setup-Modus" : ""))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: known ? "checkmark.circle.fill" : "plus.circle.fill")
                                .foregroundStyle(known ? .green : .accentColor)
                        }
                    }
                }
                if !discovery.scanning && discovery.devices.isEmpty && discovery.progress >= 1 {
                    Text("Kein Sensor gefunden. Sind iPhone und Sensor im selben WLAN?").foregroundStyle(.secondary)
                }
            } header: { Text("Bereits eingerichteter Sensor") }

            Section("Manuell") {
                TextField("Name, z. B. Oben", text: $manualName)
                TextField("IP-Adresse, z. B. 192.168.0.50", text: $manualHost)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Hinzufügen") { add(manualName, manualHost.trimmingCharacters(in: .whitespaces)) }
                    .disabled(manualHost.isEmpty)
                Button("Über Setup-Hotspot (192.168.4.1) einrichten") {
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
                            Label("WLAN-Netze suchen", systemImage: "wifi")
                            Spacer()
                            if scanningWiFi { ProgressView() }
                        }
                    }
                    if !networks.isEmpty {
                        Picker("Netz", selection: $ssid) {
                            Text("Bitte wählen").tag("")
                            ForEach(networks) { n in Text("\(n.ssid) (\(n.rssi) dBm)").tag(n.ssid) }
                        }
                    }
                    TextField("SSID", text: $ssid).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Passwort", text: $password)
                    Button("Auf Sensor speichern") {
                        Task { _ = await helper.client.setWiFi(ssid: ssid, password: password, host: manualHost) }
                    }
                    .disabled(ssid.isEmpty)
                } header: { Text("WLAN über Setup-Hotspot") } footer: {
                    Text("iPhone zuerst mit „RuView-Setup-…“ verbinden (Passwort ruview1234). Nur 2,4-GHz-Netze. Danach iPhone zurück ins eigene WLAN und den Sensor oben suchen.")
                }
            }
        }
        .navigationTitle(firstRun ? "Einrichtung" : "Sensor hinzufügen")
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

/// Hilfs-Client für Setup-Aufrufe an eine beliebige Adresse
@MainActor
final class SetupHelper: ObservableObject {
    let client = DeviceClient(device: SensorDevice(name: "Setup", host: "192.168.4.1"))
}

struct HelpView: View {
    var body: some View {
        List {
            Section("So funktioniert es") {
                Text("Der ESP32-C6 sendet ständig kleine Pakete an deinen Router und misst die Kanalinformationen (CSI) der Antworten. Menschen im Raum verändern die Ausbreitung der Funkwellen. Daraus berechnet der Sensor Bewegung, Anwesenheit, Atem- und (experimentell) Herzfrequenz.")
            }
            Section("Aufstellung") {
                Label("Sensor und Router sollten den Raum zwischen sich haben – die Person ist idealerweise zwischen beiden.", systemImage: "arrow.left.and.right")
                Label("Für Vitalwerte: 0,5–2 m Abstand, Person sitzt oder liegt ruhig.", systemImage: "bed.double")
                Label("Sensor nicht direkt neben Metall, Mikrowelle oder bewegten Gegenständen (Ventilator, Vorhang).", systemImage: "exclamationmark.triangle")
                Label("Nach dem Aufstellen: leeren Raum kalibrieren (Steuerung → Kalibrierung).", systemImage: "scope")
            }
            Section("Genauigkeit") {
                Text("Bewegung und Atmung funktionieren mit einem einzelnen ESP32 recht zuverlässig. Die Herzfrequenz aus WLAN-Signalen ist experimentell und kein Medizinprodukt – bitte nicht für gesundheitliche Entscheidungen verwenden.")
            }
            Section("LED-Farben") {
                Label("Grün: ruhig", systemImage: "circle.fill").foregroundStyle(.green)
                Label("Türkis: Person anwesend", systemImage: "circle.fill").foregroundStyle(.teal)
                Label("Rot: Bewegung", systemImage: "circle.fill").foregroundStyle(.red)
                Label("Blau blinkend: Setup-Hotspot aktiv", systemImage: "circle.fill").foregroundStyle(.blue)
                Label("Gelb: verbindet mit WLAN", systemImage: "circle.fill").foregroundStyle(.yellow)
                Label("Lila blinkend: Kalibrierung", systemImage: "circle.fill").foregroundStyle(.purple)
            }
            Section("Fehlerbehebung") {
                Text("Sensor nicht gefunden: iPhone und Sensor müssen im selben 2,4-GHz-WLAN sein. Erlaube der App den Zugriff auf das lokale Netzwerk (iOS-Einstellungen → RuView → Lokales Netzwerk).")
                Text("Viele Fehlalarme: Empfindlichkeit oder Reichweite senken und neu kalibrieren.")
                Text("CSI-Abtastrate 0 Hz: Router blockiert Ping? Router neu starten oder anderen Kanal versuchen.")
            }
        }
        .navigationTitle("Anleitung")
    }
}
