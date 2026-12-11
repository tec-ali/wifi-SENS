import SwiftUI

/// Manage sensors + set up remote access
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
                    Label(L("Add sensor"), systemImage: "plus.circle.fill")
                }
                NavigationLink { PairingView() } label: {
                    Label(L("Pair sensors (more accurate)"), systemImage: "link")
                }
            } header: { Text(L("My sensors")) } footer: {
                Text(L("Tap a sensor to change its name or address. Touch and hold to reorder."))
            }

            Section {
                if let topic = store.sharedTopic {
                    KeyValueRow(key: L("Topic"), value: topic, systemImage: "number")
                    Button {
                        UIPasteboard.general.string = topic
                        setupResult = L("Topic copied")
                    } label: { Label(L("Copy topic (for the ntfy app)"), systemImage: "doc.on.doc") }
                    ShareLink(item: topic) { Label(L("Share topic"), systemImage: "square.and.arrow.up") }
                }
                Button {
                    Task { await setupRemote() }
                } label: {
                    HStack {
                        Label(store.sharedTopic == nil ? L("Set up remote access") : L("Apply remote access to all sensors"),
                              systemImage: "globe")
                        Spacer()
                        if settingUp { ProgressView() }
                    }
                }
                .disabled(settingUp)
                if let r = setupResult { Text(r).font(.footnote).foregroundStyle(.secondary) }
            } header: { Text(L("Remote access (away from home)")) } footer: {
                Text(L("The sensors send their status (motion, vitals, power) encrypted via HTTPS to ntfy.sh. When you are away, the app reads it from there. All sensors use the same secret topic. Subscribe to it in the ntfy app too to get push notifications while the app is closed. Setup only works on your home network."))
            }
        }
        .navigationTitle(L("Sensors"))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { dismiss() } }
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
                c.device.ntfyTopic = topic   // remember for later
            }
        }
        if failed.isEmpty {
            setupResult = L("Remote access active for: %@. First data arrives in about 1 minute.", ok.joined(separator: ", "))
        } else {
            setupResult = L("Not reachable: %@. Please retry on your home network.", failed.joined(separator: ", "))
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
        case .local: return L("Home network · %@", client.host)
        case .remote: return L("Remote access · %@", client.remoteUpdated.map(relativeText) ?? "")
        case .offline: return client.remoteConfigured ? "Offline" : L("Offline · no remote access")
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
                TextField(L("Name (e.g. Upstairs)"), text: $name)
                TextField(L("IP address"), text: $host)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(L("Save")) {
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
                KeyValueRow(key: L("Remote access"), value: client.remoteConfigured ? client.device.ntfyTopic : L("not set up"))
                if let r = client.remoteUpdated { KeyValueRow(key: L("Last status"), value: relativeText(r)) }
            }
            Section {
                Button(L("Remove sensor from app"), role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(client.deviceName)
        .onAppear { name = client.deviceName; host = client.host }
        .confirmationDialog(L("Remove %@?", client.deviceName), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("Remove"), role: .destructive) {
                store.remove(client)
                dismiss()
            }
        } message: {
            Text(L("The sensor itself is not reset."))
        }
    }
}
