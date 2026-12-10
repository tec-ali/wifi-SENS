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

    var body: some View {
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

    var body: some View {
        TabView {
            NavigationStack { DashboardView() }
                .tabItem { Label("Übersicht", systemImage: "house.fill") }
            NavigationStack { MotionView() }
                .tabItem { Label("Bewegung", systemImage: "figure.walk.motion") }
            NavigationStack { NetworkView() }
                .tabItem { Label("Netzwerk", systemImage: "wifi") }
            NavigationStack { ControlView() }
                .tabItem { Label("Steuerung", systemImage: "slider.horizontal.3") }
            NavigationStack { SettingsView().id(client.id) }
                .tabItem { Label("Einstellungen", systemImage: "gearshape.fill") }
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

/// Sensor-Auswahl in der Titelleiste (auf allen Tabs)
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
    /// Titelleiste mit Sensor-Auswahl
    func sensorToolbar() -> some View {
        toolbar {
            ToolbarItem(placement: .principal) { SensorTitleMenu() }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}
