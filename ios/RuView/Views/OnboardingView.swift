import SwiftUI

enum TecAli {
    static let website = URL(string: "https://tecali.de")!
}

/// Introduction shown on first launch (and from Settings → Help).
struct OnboardingView: View {
    var onFinish: () -> Void
    @State private var page = 0
    @AppStorage(Lang.storageKey) private var language = AppLanguage.system.rawValue
    @Environment(\.openURL) private var openURL
    private let lastPage = 4

    var body: some View {
        ZStack {
            AnimatedBackground(alert: false).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    if page < lastPage {
                        Button(L("Skip")) { withAnimation { page = lastPage } }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 24)
                .frame(height: 44)

                TabView(selection: $page) {
                    welcome.tag(0)
                    IntroPage(icon: "wave.3.right", tint: .cyan,
                              title: L("How it works"),
                              text: L("Your sensor measures how WiFi signals change when people move. No camera, no microphone – just radio waves."))
                        .tag(1)
                    features.tag(2)
                    IntroPage(icon: "sensor.fill", tint: .green,
                              title: L("Get started"),
                              text: L("Plug in your ESP32-C6, pair it via Bluetooth and calibrate the empty room. That's it."))
                        .tag(3)
                    finish.tag(4)
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .indexViewStyle(.page(backgroundDisplayMode: .always))

                Button {
                    if page < lastPage { withAnimation { page += 1 } } else { onFinish() }
                } label: {
                    Text(page < lastPage ? L("Next") : L("Let's go"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var welcome: some View {
        VStack(spacing: 18) {
            Spacer()
            ZStack {
                RadarPulse(active: true, color: .cyan).frame(width: 170, height: 170)
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 54, weight: .semibold))
                    .foregroundStyle(.cyan)
            }
            Text(L("Welcome to RuView")).font(.largeTitle.weight(.bold)).multilineTextAlignment(.center)
            Text(L("WiFi sensing with your ESP32-C6 – motion, presence and breathing, without cameras."))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Picker(selection: $language) {
                ForEach(AppLanguage.allCases) { Text("\($0.flag)  \($0.title)").tag($0.rawValue) }
            } label: {
                Label(L("Language"), systemImage: "globe")
            }
            .pickerStyle(.menu)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 28)
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            Text(L("What you can do")).font(.title.weight(.bold))
            feature("figure.walk.motion", .orange, L("See motion live and get notified"))
            feature("lungs.fill", .cyan, L("Breathing and heart rate (experimental)"))
            feature("cube.transparent", .purple, L("3D live view of your room"))
            feature("link", .teal, L("Pair two sensors for more accuracy"))
            feature("globe", .blue, L("Check in from anywhere with remote access"))
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 32)
    }

    private func feature(_ icon: String, _ tint: Color, _ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
            Text(text).font(.body.weight(.medium))
        }
    }

    private var finish: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
            Text(L("Made by")).foregroundStyle(.secondary)
            Text("tec-ali").font(.largeTitle.weight(.bold))
            Text(L("Discover more projects, apps and ideas on my website."))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button { openURL(TecAli.website) } label: {
                Label(L("Visit tecali.de"), systemImage: "safari")
                    .font(.headline)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 28)
    }
}

private struct IntroPage: View {
    var icon: String
    var tint: Color
    var title: String
    var text: String

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 64, weight: .semibold))
                .foregroundStyle(tint)
                .symbolEffect(.pulse)
                .frame(width: 130, height: 130)
                .background(tint.opacity(0.12), in: Circle())
            Text(title).font(.title.weight(.bold)).multilineTextAlignment(.center)
            Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 32)
    }
}

/// Small, dismissible hint on the overview to visit tecali.de.
struct TecaliSuggestion: View {
    @AppStorage("tecali.hiddenUntil") private var hiddenUntil = 0.0
    @Environment(\.openURL) private var openURL

    var body: some View {
        if Date().timeIntervalSince1970 > hiddenUntil {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.title3).foregroundStyle(.yellow)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("More from tec-ali")).font(.subheadline.weight(.semibold))
                    Text(L("Discover more projects on tecali.de")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Visit")) {
                    openURL(TecAli.website)
                    hide(days: 60)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                Button { withAnimation { hide(days: 30) } } label: {
                    Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                }
                .accessibilityLabel(L("Hide"))
            }
            .padding(12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .transition(.opacity.combined(with: .scale))
        }
    }

    private func hide(days: Double) {
        hiddenUntil = Date().timeIntervalSince1970 + days * 86400
    }
}
