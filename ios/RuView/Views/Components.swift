import SwiftUI

struct Card<Content: View>: View {
    var title: String?
    var systemImage: String?
    var tint: Color = .accentColor
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Label(title, systemImage: systemImage ?? "circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

struct ConfidenceBar: View {
    var value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.gray.opacity(0.25))
                Capsule().fill(color).frame(width: g.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: 6)
    }
    var color: Color { value > 0.6 ? .green : (value > 0.3 ? .yellow : .orange) }
}

struct KeyValueRow: View {
    var key: String
    var value: String
    var systemImage: String?
    var body: some View {
        HStack {
            if let systemImage { Image(systemName: systemImage).foregroundStyle(.secondary).frame(width: 22) }
            Text(key)
            Spacer()
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
    }
}

struct ConnectionBadge: View {
    @EnvironmentObject var client: DeviceClient
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.caption.weight(.medium))
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(color.opacity(0.15), in: Capsule())
    }
    var color: Color {
        switch client.state {
        case .connected: return .green
        case .connecting: return .yellow
        case .disconnected: return .red
        }
    }
    var text: String {
        switch client.state {
        case .connected: return L("Connected")
        case .connecting: return L("Connecting …")
        case .disconnected: return L("Disconnected")
        }
    }
}

func rssiText(_ rssi: Int) -> String {
    let q: String
    switch rssi {
    case (-55)...: q = L("very good")
    case (-67)...: q = L("good")
    case (-75)...: q = L("fair")
    default: q = L("weak")
    }
    return "\(rssi) dBm (\(q))"
}

func powerText(_ mw: Double) -> String {
    mw >= 1000 ? String(format: "%.2f W", mw / 1000) : String(format: "%.0f mW", mw)
}

func energyText(_ mwh: Double) -> String {
    mwh >= 1000 ? String(format: "%.2f Wh", mwh / 1000) : String(format: "%.1f mWh", mwh)
}
