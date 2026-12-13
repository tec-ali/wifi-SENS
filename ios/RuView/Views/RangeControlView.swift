import SwiftUI

/// Full-screen range control in the style of the iPhone flashlight:
/// swipe up/down = radius (range), swipe left/right = sensitivity.
struct RangeControlView: View {
    @ObservedObject var client: DeviceClient
    @Environment(\.dismiss) private var dismiss

    @State private var range: Double = 3
    @State private var sens: Double = 50
    @State private var startRange: Double?
    @State private var startSens: Double?
    @State private var axis: Axis?
    @State private var loaded = false
    private let haptic = UISelectionFeedbackGenerator()

    private let rMin = 0.5, rMax = 10.0

    var body: some View {
        GeometryReader { geo in
            let W = Double(geo.size.width), H = Double(geo.size.height)
            let maxR = min(W, H * 0.62) / 2 - 8
            let radius = 34 + (range - rMin) / (rMax - rMin) * (maxR - 34)
            ZStack {
                Color.black.ignoresSafeArea()

                // the "beam": a glowing disc around the sensor
                Circle()
                    .fill(RadialGradient(colors: [.cyan.opacity(0.15 + sens / 250), .cyan.opacity(0.03)],
                                         center: .center, startRadius: 0, endRadius: radius))
                    .frame(width: radius * 2, height: radius * 2)
                    .overlay(Circle().stroke(.cyan.opacity(0.35 + sens / 200), lineWidth: 1.5 + sens / 40))
                    .shadow(color: .cyan.opacity(sens / 160), radius: 8 + sens / 6)
                    .animation(.interactiveSpring(response: 0.25, dampingFraction: 0.8), value: range)
                    .animation(.easeOut(duration: 0.2), value: sens)

                // distance rings every 2 m
                ForEach(Array(stride(from: 2.0, through: rMax, by: 2.0)), id: \.self) { m in
                    let rr = 34 + (m - rMin) / (rMax - rMin) * (maxR - 34)
                    Circle().stroke(.white.opacity(m <= range ? 0.12 : 0.05), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
                        .frame(width: rr * 2, height: rr * 2)
                    Text("\(Int(m)) m").font(.caption2).foregroundStyle(.white.opacity(0.35))
                        .offset(y: -rr - 8)
                }

                // live reaction: a ripple when the sensor sees something
                LiveRipple(level: client.live?.level ?? 0, motion: client.live?.motion == true, radius: radius)

                // sensor in the middle
                Image(systemName: "sensor.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 60, height: 60)
                    .background(Circle().fill(.white.opacity(0.12)))

                VStack {
                    VStack(spacing: 4) {
                        Text(L("Range")).font(.headline).foregroundStyle(.white.opacity(0.7))
                        Text(String(format: "%.1f m", range))
                            .font(.system(size: 54, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .contentTransition(.numericText(value: range))
                        Text(L("Sensitivity %@ %%", "\(Int(sens))"))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.cyan)
                            .contentTransition(.numericText(value: sens))
                    }
                    .padding(.top, 24)
                    Spacer()
                    HStack(spacing: 10) {
                        Hint(icon: "arrow.up.and.down", text: L("Range"))
                        Hint(icon: "arrow.left.and.right", text: L("Sensitivity"))
                    }
                    Text(L("WiFi cannot be aimed like a flashlight. A larger range lets weaker (farther) movements count; walls and furniture still matter."))
                        .font(.caption).foregroundStyle(.white.opacity(0.5))
                        .multilineTextAlignment(.center).padding(.horizontal, 30).padding(.top, 6)
                    Button { dismiss() } label: {
                        Text(L("Done")).font(.headline).foregroundStyle(.black)
                            .padding(.horizontal, 40).padding(.vertical, 12)
                            .background(Capsule().fill(.white))
                    }
                    .padding(.vertical, 18)
                }

                // vertical pill on the right like the flashlight slider
                HStack {
                    Spacer()
                    Capsule().fill(.white.opacity(0.12))
                        .frame(width: 56, height: H * 0.36)
                        .overlay(alignment: .bottom) {
                            Capsule().fill(.white)
                                .frame(width: 56, height: max(56.0, H * 0.36 * (range - rMin) / (rMax - rMin)))
                        }
                        .overlay(alignment: .bottom) {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .foregroundStyle(.black).padding(.bottom, 18)
                        }
                        .clipShape(Capsule())
                        .padding(.trailing, 18)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { g in
                        if startRange == nil { startRange = range; startSens = sens; haptic.prepare() }
                        if axis == nil {
                            axis = abs(g.translation.height) >= abs(g.translation.width) ? .vertical : .horizontal
                        }
                        if axis == .vertical {
                            let nv = (startRange! - Double(g.translation.height) / (H * 0.5) * (rMax - rMin))
                            let v = min(rMax, max(rMin, (nv * 2).rounded() / 2))
                            if v != range { range = v; haptic.selectionChanged() }
                        } else {
                            let nv = startSens! + Double(g.translation.width) / W * 100
                            let v = min(100, max(1, (nv / 5).rounded() * 5))
                            if v != sens { sens = v; haptic.selectionChanged() }
                        }
                    }
                    .onEnded { _ in
                        startRange = nil; startSens = nil; axis = nil
                        save()
                    }
            )
        }
        .preferredColorScheme(.dark)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let c = client.config { range = c.rangeM; sens = Double(c.sensitivity) }
        }
    }

    private func save() {
        client.config?.rangeM = range
        client.config?.sensitivity = Int(sens)
        Task { await client.patchConfig(["range_m": range, "sensitivity": Int(sens)]) }
    }
}

private struct Hint: View {
    var icon: String
    var text: String
    var body: some View {
        Label(text, systemImage: icon)
            .font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(.white.opacity(0.1)))
    }
}

/// Expanding ring that shows how strongly the sensor currently reacts.
private struct LiveRipple: View {
    var level: Double
    var motion: Bool
    var radius: Double
    @State private var t = false
    var body: some View {
        let strength = min(1, level / 100)
        Circle()
            .stroke(motion ? Color.red : Color.cyan, lineWidth: 2)
            .frame(width: radius * 2, height: radius * 2)
            .scaleEffect(t ? 1 : 0.2)
            .opacity(t ? 0 : 0.2 + strength * 0.8)
            .onAppear {
                withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { t = true }
            }
            .allowsHitTesting(false)
    }
}

/// Row that opens the range control.
struct RangeControlRow: View {
    @ObservedObject var client: DeviceClient
    @State private var show = false
    var body: some View {
        Button { show = true } label: {
            HStack {
                Label(L("Range & sensitivity"), systemImage: "circle.dashed.inset.filled")
                Spacer()
                if let c = client.config {
                    Text(String(format: "%.1f m · %d %%", c.rangeM, c.sensitivity)).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .disabled(client.config == nil)
        .fullScreenCover(isPresented: $show) { RangeControlView(client: client) }
    }
}
