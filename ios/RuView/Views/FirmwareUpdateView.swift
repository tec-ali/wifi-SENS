import SwiftUI

/// Firmware update: the sensor finds new GitHub releases and downloads them itself;
/// here the user only taps "Install update".
struct FirmwareUpdateSection: View {
    @ObservedObject var client: DeviceClient
    @State private var busy = false

    private var ota: DeviceStatus.OTA? { client.status?.ota }
    private var current: String { client.status?.device.fw ?? "–" }

    var body: some View {
        Section {
            KeyValueRow(key: L("Installed"), value: current, systemImage: "cpu")
            if let o = ota {
                if !o.latest.isEmpty {
                    KeyValueRow(key: L("Newest on GitHub"), value: o.latest, systemImage: "shippingbox")
                }
                stateRow(o)
                if o.state == "ready" {
                    Button {
                        busy = true
                        Task {
                            await client.command("ota_install")
                            busy = false
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView() } else {
                                Label(L("Install update %@", o.latest), systemImage: "arrow.down.circle.fill").bold()
                            }
                            Spacer()
                        }
                    }
                    .disabled(busy)
                }
                if o.state != "downloading" && o.state != "installing" && o.state != "checking" {
                    Button {
                        Task {
                            await client.command("ota_check")
                            try? await Task.sleep(nanoseconds: 3_000_000_000)
                            await client.refreshStatus()
                        }
                    } label: { Label(L("Check for updates"), systemImage: "arrow.clockwise") }
                }
            } else {
                Text(L("Firmware %@ cannot update itself. Flash ruview-c6-full.bin from the GitHub release once – after that, updates come over WiFi.", current))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: { Text(L("Firmware update")) } footer: {
            Text(L("The sensor checks GitHub every 6 hours and downloads new versions in the background. Settings are kept. If a new version does not start properly, the sensor returns to the previous one."))
        }
    }

    @ViewBuilder private func stateRow(_ o: DeviceStatus.OTA) -> some View {
        switch o.state {
        case "checking":
            HStack { ProgressView(); Text(L("Checking GitHub …")).foregroundStyle(.secondary) }
        case "current":
            Label(L("Up to date"), systemImage: "checkmark.seal.fill").foregroundStyle(.green)
        case "downloading":
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Downloading update … %@ %%", "\(o.progress)")).foregroundStyle(.secondary)
                ProgressView(value: Double(o.progress), total: 100)
            }
        case "ready":
            Label(L("Update downloaded and ready"), systemImage: "arrow.down.circle").foregroundStyle(.blue)
        case "installing":
            HStack { ProgressView(); Text(L("Installing – the sensor restarts …")).foregroundStyle(.secondary) }
        case "failed":
            VStack(alignment: .leading, spacing: 4) {
                Label(L("Update check failed"), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                if !o.err.isEmpty { Text(o.err).font(.caption).foregroundStyle(.secondary) }
            }
        default:
            Text(L("Not checked yet")).foregroundStyle(.secondary)
        }
    }
}

/// Small hint on the overview when an update is ready to install.
struct UpdateReadyBanner: View {
    @ObservedObject var client: DeviceClient
    var body: some View {
        if let o = client.status?.ota, o.state == "ready" {
            NavigationLink {
                Form { FirmwareUpdateSection(client: client) }
                    .navigationTitle(L("Firmware update"))
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Update %@ ready", o.latest)).font(.headline)
                        Text(L("Tap to install")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
                .padding(14)
                .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
        }
    }
}
