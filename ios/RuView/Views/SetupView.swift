import SwiftUI

struct SetupView: View {
    var firstRun: Bool
    @EnvironmentObject var client: DeviceClient
    @StateObject private var discovery = Discovery()
    @State private var manualHost = ""
    @State private var networks: [WiFiNetwork] = []
    @State private var ssid = ""
    @State private var password = ""
    @State private var scanningWiFi = false
    @State private var setupHost: String?

    var body: some View {
        Form {
            if firstRun {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "wifi.circle.fill").font(.system(size: 48)).foregroundStyle(.tint)
                        Text("Willkommen bei RuView").font(.title2.bold())
                        Text("Verbinde die App mit deinem ESP32-C6-Sensor. Ein neuer Sensor lässt sich am einfachsten per Bluetooth mit deinem WLAN koppeln.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            }

            Section {
                NavigationLink {
                    BLEPairingView()
                } label: {
                    Label("Neuen Sensor per Bluetooth koppeln", systemImage: "dot.radiowaves.left.and.right")
                        .font(.headline)
                }
            } header: { Text("Empfohlen") } footer: {
                Text("Der Sensor wird per Bluetooth mit deinem WLAN verbunden. Danach verbindet sich die App automatisch.")
            }

            Section {
                Button {
                    Task { await discovery.scan() }
                } label: {
                    HStack {
                        Label("Sensoren im Netzwerk suchen", systemImage: "magnifyingglass")
                        Spacer()
                        if discovery.scanning { ProgressView(value: discovery.progress).frame(width: 60) }
                    }
                }
                .disabled(discovery.scanning)
                ForEach(discovery.devices) { d in
                    Button {
                        if d.setupMode { setupHost = d.host } else { use(d.host) }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(d.name).font(.headline)
                            Text("\(d.host) · FW \(d.firmware)" + (d.setupMode ? " · Setup-Modus" : ""))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if !discovery.scanning && discovery.devices.isEmpty && discovery.progress >= 1 {
                    Text("Kein Sensor gefunden. Sind iPhone und Sensor im selben WLAN?").foregroundStyle(.secondary)
                }
            } header: { Text("Bereits eingerichteten Sensor im WLAN suchen") }

            Section("Manuell / Setup-Hotspot") {
                TextField("IP-Adresse, z. B. 192.168.178.50", text: $manualHost)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Verbinden") { use(manualHost.trimmingCharacters(in: .whitespaces)) }
                    .disabled(manualHost.isEmpty)
                Button("Setup-Hotspot (192.168.4.1) einrichten") { setupHost = "192.168.4.1" }
            }

            if setupHost != nil || (!firstRun && client.isConnected) {
                Section {
                    Button {
                        Task {
                            scanningWiFi = true
                            networks = await client.scanWiFi(host: setupHost)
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
                            ForEach(networks) { n in
                                Text("\(n.ssid) (\(n.rssi) dBm)").tag(n.ssid)
                            }
                        }
                    }
                    TextField("SSID", text: $ssid).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Passwort", text: $password)
                    Button("Auf Sensor speichern") {
                        Task {
                            _ = await client.setWiFi(ssid: ssid, password: password, host: setupHost)
                        }
                    }
                    .disabled(ssid.isEmpty)
                } header: { Text("WLAN des Sensors") } footer: {
                    Text("Nur 2,4-GHz-Netze. Danach startet der Sensor neu und verbindet sich mit deinem WLAN. Verbinde das iPhone wieder mit deinem WLAN und suche den Sensor erneut.")
                }
            }

            if !client.host.isEmpty && !firstRun {
                Section {
                    Button("Neu verbinden") { client.reconnect() }
                    Button("Sensor trennen", role: .destructive) {
                        client.disconnect()
                        client.host = ""
                    }
                }
            }
        }
        .navigationTitle(firstRun ? "Einrichtung" : "Verbindung")
        .onAppear { manualHost = client.host }
    }

    private func use(_ host: String) {
        guard !host.isEmpty else { return }
        client.disconnect()
        client.host = host
        client.connect()
    }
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
