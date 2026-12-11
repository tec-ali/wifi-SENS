import SwiftUI

@main
struct RuViewApp: App {
    @StateObject private var store = DeviceStore()
    @StateObject private var phone = PhoneNetwork()
    @Environment(\.scenePhase) private var phase

    init() {
        NotificationManager.shared.setup()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(phone)
                .preferredColorScheme(.dark)
                .onAppear {
                    NotificationManager.shared.requestPermission()
                    store.connectAll()
                }
                .onChange(of: phase) { _, newPhase in
                    if newPhase == .active { store.connectAll() }
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: DeviceStore
    @AppStorage(Lang.storageKey) private var language = AppLanguage.system.rawValue
    @AppStorage("onboarding.done") private var onboardingDone = false

    var body: some View {
        content
            .id(language)                       // rebuild all texts when the language changes
            .environment(\.locale, Lang.locale)
            .onChange(of: language) { _, _ in store.syncLanguage() }
            .fullScreenCover(isPresented: Binding(get: { !onboardingDone }, set: { _ in })) {
                OnboardingView { onboardingDone = true }
                    .environment(\.locale, Lang.locale)
            }
    }

    @ViewBuilder private var content: some View {
        Group {
            if let client = store.selected {
                MainTabs()
                    .environmentObject(client)
                    .overlay(alignment: .top) { ToastView().environmentObject(client) }
            } else {
                NavigationStack { AddSensorView(firstRun: true) }
            }
        }
        .animation(.snappy, value: store.selectedID)
    }
}

struct MainTabs: View {
    @EnvironmentObject var client: DeviceClient
    @SceneStorage("tab") private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { DashboardView() }
                .tabItem { Label(L("Overview"), systemImage: "house.fill") }
                .tag(0)
            NavigationStack { MotionView() }
                .tabItem { Label(L("Motion"), systemImage: "figure.walk.motion") }
                .tag(1)
            NavigationStack { NetworkView() }
                .tabItem { Label(L("Network"), systemImage: "wifi") }
                .tag(2)
            NavigationStack { ControlView() }
                .tabItem { Label(L("Control"), systemImage: "slider.horizontal.3") }
                .tag(3)
            NavigationStack { SettingsView().id(client.id) }
                .tabItem { Label(L("Settings"), systemImage: "gearshape.fill") }
                .tag(4)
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

/// Sensor picker in the title bar (on all tabs)
struct SensorTitleMenu: View {
    @EnvironmentObject var store: DeviceStore
    @EnvironmentObject var client: DeviceClient

    var body: some View {
        Menu {
            ForEach(store.clients) { c in
                Button {
                    store.select(c)
                } label: {
                    Label(c.deviceName, systemImage: c.id == client.id ? "checkmark" : "sensor.fill")
                }
            }
        } label: {
            HStack(spacing: 6) {
                ModeIcon(client: client)
                Text(client.deviceName).font(.headline)
                Image(systemName: "chevron.down.circle.fill")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
        }
    }
}

struct ModeIcon: View {
    @ObservedObject var client: DeviceClient
    var body: some View {
        switch client.mode {
        case .local: StatusDot(color: client.live?.motion == true ? .red : .green, pulsing: client.live?.motion == true)
        case .remote: Image(systemName: "globe").font(.caption).foregroundStyle(.cyan)
        case .offline: StatusDot(color: .gray, pulsing: false)
        }
    }
}

extension View {
    /// Title bar with sensor picker
    func sensorToolbar() -> some View {
        toolbar {
            ToolbarItem(placement: .principal) { SensorTitleMenu() }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}
