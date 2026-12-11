import SwiftUI

/// Sensoren verwalten + Fernzugriff einrichten
struct SensorsView: View {
    @EnvironmentObject var store: DeviceStore
    @Environment(\.dismiss) private var dismiss
    @State private var settingUp = false
    @State private var setupResult: String?

    var body: some View {
        List {
            Section {
                ForEach(store.clients) { c in
                    NavigationLink { SensorEditView(client: c) } label: { SensorRow(client: c) }
                }
                .onMove { store.move(from: $0, to: $1) }
                NavigationLink { AddSensorView(firstRun: false) } label: {
                    Label("Sensor hinzufügen", systemImage: "plus.circle.fill")
                }
                NavigationLink { PairingView() } label: {
                    Label("Sensoren koppeln (genauer messen)", systemImage: "link")
                }
            } header: { Text("Meine Sensoren") } footer: {
                Text("Tippe auf einen Sensor, um Name oder Adresse zu ändern. Halten und ziehen zum Sortieren.")
            }

            Section {
                if let topic = store.sharedTopic {
                    KeyValueRow(key: "Thema", value: topic, systemImage: "number")
                    Button {
                        UIPasteboard.general.string = topic
                        setupResult = "Thema kopiert"
                    } label: { Label("Thema kopieren (für die ntfy-App)", systemImage: "doc.on.doc") }
                    ShareLink(item: topic) { Label("Thema teilen", systemImage: "square.and.arrow.up") }
                }
                Button {
                    Task { await setupRemote() }
                } label: {
                    HStack {
                        Label(store.sharedTopic == nil ? "Fernzugriff einrichten" : "Fernzugriff für alle Sensoren übernehmen",
                              systemImage: "globe")
                        Spacer()
                        if settingUp { ProgressView() }
                    }
                }
                .disabled(settingUp)
                if let r = setupResult { Text(r).font(.footnote).foregroundStyle(.secondary) }
            } header: { Text("Fernzugriff (unterwegs)") } footer: {
                Text("Die Sensoren senden ihren Status (Bewegung, Vitalwerte, Strom) verschlüsselt per HTTPS an ntfy.sh. Unterwegs liest die App ihn von dort. Alle Sensoren nutzen dasselbe geheime Thema. Abonniere es auch in der ntfy-App, um Push-Meldungen bei geschlossener App zu bekommen. Einrichten geht nur im Heimnetz.")
            }
        }
        .navigationTitle("Sensoren")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            ToolbarItem(placement: .topBarLeading) { EditButton() }
        }
    }

    private func setupRemote() async {
        settingUp = true
        defer { settingUp = false }
        let topic = store.sharedTopic ?? "ruview-" + String((0..<14).map { _ in "abcdefghijkmnpqrstuvwxyz23456789".randomElement()! })
        var ok: [String] = [], failed: [String] = []
        for c in store.clients {
            if await c.patchConfig(["ntfy_topic": topic, "remote_enabled": true]) {
                ok.append(c.deviceName)
            } else {
                failed.append(c.deviceName)
                c.device.ntfyTopic = topic   // für später merken
            }
        }
        if failed.isEmpty {
            setupResult = "Fernzugriff aktiv für: \(ok.joined(separator: ", ")). Erste Daten kommen in ca. 1 Minute."
        } else {
            setupResult = "Nicht erreichbar: \(failed.joined(separator: ", ")). Bitte im Heimnetz wiederholen."
        }
    }
}

struct SensorRow: View {
    @ObservedObject var client: DeviceClient
    var body: some View {
        HStack(spacing: 12) {
            ModeIcon(client: client).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(client.deviceName).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var subtitle: String {
        switch client.mode {
        case .local: return "Heimnetz · \(client.host)"
        case .remote: return "Fernzugriff · \(client.remoteUpdated.map(relativeText) ?? "")"
        case .offline: return client.remoteConfigured ? "Offline" : "Offline · kein Fernzugriff"
        }
    }
}

struct SensorEditView: View {
    @ObservedObject var client: DeviceClient
    @EnvironmentObject var store: DeviceStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var host = ""
    @State private var confirmDelete = false

    var body: some View {
        Form {
            Section("Sensor") {
                TextField("Name (z. B. Oben)", text: $name)
                TextField("IP-Adresse", text: $host)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Speichern") {
                    let hostChanged = host != client.host
                    client.device.name = name
                    client.device.host = host
                    Task {
                        await client.patchConfig(["device_name": name])
                        if hostChanged { client.reconnect() }
                    }
                    dismiss()
                }
                .disabled(name.isEmpty || host.isEmpty)
            }
            Section("Info") {
                KeyValueRow(key: "Hostname", value: client.device.hostname.isEmpty ? "–" : client.device.hostname)
                KeyValueRow(key: "Fernzugriff", value: client.remoteConfigured ? client.device.ntfyTopic : "nicht eingerichtet")
                if let r = client.remoteUpdated { KeyValueRow(key: "Letzter Status", value: relativeText(r)) }
            }
            Section {
                Button("Sensor aus der App entfernen", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(client.deviceName)
        .onAppear { name = client.deviceName; host = client.host }
        .confirmationDialog("\(client.deviceName) entfernen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Entfernen", role: .destructive) {
                store.remove(client)
                dismiss()
            }
        } message: {
            Text("Der Sensor selbst wird nicht zurückgesetzt.")
        }
    }
}
