import SwiftUI

/// Weicher, langsam fließender Hintergrund; färbt sich bei Bewegung rötlich.
struct AnimatedBackground: View {
    var alert: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            GeometryReader { g in
                let w = g.size.width, h = g.size.height
                ZStack {
                    Color(red: 0.03, green: 0.05, blue: 0.09)
                    blob(alert ? .red : .blue, size: w * 1.1)
                        .offset(x: cos(t * 0.13) * w * 0.35, y: sin(t * 0.11) * h * 0.25 - h * 0.25)
                    blob(alert ? .orange : .teal, size: w * 0.9)
                        .offset(x: sin(t * 0.09 + 1) * w * 0.35, y: cos(t * 0.12) * h * 0.2 + h * 0.15)
                    blob(.purple, size: w * 0.8)
                        .offset(x: cos(t * 0.07 + 2) * w * 0.3, y: sin(t * 0.1 + 3) * h * 0.3 + h * 0.35)
                }
                .frame(width: w, height: h)
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 1.2), value: alert)
    }

    private func blob(_ c: Color, size: CGFloat) -> some View {
        Circle()
            .fill(c.opacity(0.28))
            .frame(width: size, height: size)
            .blur(radius: 90)
    }
}

/// Radar-Wellen, die bei Bewegung nach außen laufen
struct RadarPulse: View {
    var active: Bool
    var color: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let p = (t * 0.6 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .stroke(color.opacity(active ? (1 - p) * 0.7 : 0), lineWidth: 2)
                        .scaleEffect(0.55 + p * 0.45)
                }
            }
        }
        .clipped()
    }
}

/// Herz, das im gemessenen Takt schlägt
struct BeatingHeart: View {
    var bpm: Double
    var active: Bool
    var size: CGFloat = 28

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let p = (t * max(bpm, 40) / 60).truncatingRemainder(dividingBy: 1)
            let beat = exp(-pow((p - 0.08) / 0.05, 2)) + 0.55 * exp(-pow((p - 0.28) / 0.05, 2))
            Image(systemName: "heart.fill")
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(.red.gradient)
                .scaleEffect(active ? 1 + 0.22 * beat : 1)
                .shadow(color: .red.opacity(active ? 0.6 * beat : 0), radius: 10)
        }
    }
}

/// Kreis, der im Atemrhythmus wächst und schrumpft
struct BreathingCircle: View {
    var bpm: Double
    var active: Bool
    var size: CGFloat = 34

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !active)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let phase = 0.5 - 0.5 * cos(2 * .pi * t * max(bpm, 4) / 60)
            ZStack {
                Circle().fill(Color.cyan.opacity(0.15))
                Circle()
                    .fill(RadialGradient(colors: [.cyan, .cyan.opacity(0.2)], center: .center,
                                         startRadius: 1, endRadius: size / 2))
                    .scaleEffect(active ? 0.55 + 0.45 * phase : 0.6)
                Image(systemName: "lungs.fill")
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .frame(width: size, height: size)
        }
    }
}

/// Pulsierender Statuspunkt
struct StatusDot: View {
    var color: Color
    var pulsing: Bool
    @State private var on = false

    var body: some View {
        ZStack {
            Circle().fill(color.opacity(0.35))
                .scaleEffect(pulsing && on ? 2.2 : 1)
                .opacity(pulsing && on ? 0 : 1)
            Circle().fill(color)
        }
        .frame(width: 10, height: 10)
        .onAppear { on = true }
        .animation(pulsing ? .easeOut(duration: 1.2).repeatForever(autoreverses: false) : .default, value: on)
    }
}

/// Glas-Karte mit sanftem Einblenden
struct GlassCard<Content: View>: View {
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
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(.white.opacity(0.08)))
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
