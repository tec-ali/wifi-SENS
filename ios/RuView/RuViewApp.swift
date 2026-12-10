import SwiftUI

@main
struct RuViewApp: App {
    @StateObject private var client = DeviceClient()
    @StateObject private var phone = PhoneNetwork()
    @Environment(\.scenePhase) private var phase

    init() {
        NotificationManager.shared.setup()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(client)
                .environmentObject(phone)
                .preferredColorScheme(.dark)
                .onAppear {
                    NotificationManager.shared.requestPermission()
                    if !client.host.isEmpty { client.connect() }
                }
                .onChange(of: phase) { _, newPhase in
                    if newPhase == .active, !client.host.isEmpty, client.state == .disconnected { client.connect() }
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var client: DeviceClient

    var body: some View {
        Group {
            if client.host.isEmpty {
                NavigationStack { SetupView(firstRun: true) }
            } else {
                MainTabs()
            }
        }
        .overlay(alignment: .top) { ToastView() }
    }
}

struct MainTabs: View {
    var body: some View {
        TabView {
            NavigationStack { DashboardView() }
                .tabItem { Label("Übersicht", systemImage: "waveform.path.ecg") }
            NavigationStack { MotionView() }
                .tabItem { Label("Bewegung", systemImage: "figure.walk.motion") }
            NavigationStack { NetworkView() }
                .tabItem { Label("Netzwerk", systemImage: "wifi") }
            NavigationStack { ControlView() }
                .tabItem { Label("Steuerung", systemImage: "slider.horizontal.3") }
            NavigationStack { SettingsView() }
                .tabItem { Label("Einstellungen", systemImage: "gearshape") }
        }
    }
}

struct ToastView: View {
    @EnvironmentObject var client: DeviceClient

    var body: some View {
        if let t = client.toast {
            Text(t)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: t) {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    withAnimation { client.toast = nil }
                }
        }
    }
}
