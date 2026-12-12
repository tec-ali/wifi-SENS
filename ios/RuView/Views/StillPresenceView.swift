import SwiftUI

/// Switch: also detect people who sit, read or sleep without moving.
struct StillPresenceSection: View {
    @ObservedObject var client: DeviceClient

    var body: some View {
        Section {
            if let on = client.config?.stillPresence {
                Toggle(isOn: Binding(
                    get: { on },
                    set: { v in
                        client.config?.stillPresence = v
                        Task { await client.patchConfig(["still_presence": v]) }
                    })) {
                    Label(L("Detect people who are not moving"), systemImage: "person.crop.circle.badge.checkmark")
                }
                if on {
                    let minutes = (client.config?.stillHoldS ?? 300) / 60
                    Stepper(L("Stay present for %@ min after the last sign", "\(minutes)"),
                            value: Binding(
                                get: { minutes },
                                set: { m in
                                    client.config?.stillHoldS = m * 60
                                    Task { await client.patchConfig(["still_hold_s": m * 60]) }
                                }),
                            in: 1...60)
                }
            } else {
                Text(L("Needs sensor firmware 1.7 or newer – update it under Settings → Firmware update."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: { Text(L("Presence")) } footer: {
            Text(L("Normally a person only counts as present while moving. With this switch the sensor also uses tiny movements and the breathing rhythm, so people who sit, read or sleep are detected too. Works best after calibrating the empty room. Fans or moving curtains can cause false detections."))
        }
    }
}
