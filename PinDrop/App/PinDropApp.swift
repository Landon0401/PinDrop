import MapKit
import SwiftUI
import UserNotifications

@main
struct PinDropApp: App {
    private let banners = Banners()
    init() { UNUserNotificationCenter.current().delegate = banners }
    var body: some Scene { WindowGroup { RootView() } }
}

struct RootView: View {
    @StateObject private var spoofer = Spoofer()
    @StateObject private var route = Route()
    @StateObject private var pairing = Pairing()
    @AppStorage("onboarded") private var onboarded = false
    @AppStorage("theme") private var theme = 0
    @AppStorage("accent") private var accent = 0
    @State private var tab = 0
    @State private var toast: Trouble?

    private func report(_ text: String) {
        withAnimation { toast = Trouble.from(text) }
    }

    var body: some View {
        TabView(selection: $tab) {
            MapScreen(spoofer: spoofer, route: route, pairing: pairing, tab: $tab)
                .tabItem { Label("Map", systemImage: "map.fill") }.tag(0)
            LibraryView(route: route, tab: $tab)
                .tabItem { Label("Library", systemImage: "bookmark.fill") }.tag(1)
            ConnectView(pairing: pairing, spoofer: spoofer)
                .tabItem { Label("Connect", systemImage: "antenna.radiowaves.left.and.right") }.tag(2)
            SettingsView(route: route, spoofer: spoofer, pairing: pairing)
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }.tag(3)
        }
        .tint(Theme.colors[accent % Theme.colors.count])
        .fontDesign(.rounded)
        .task { await spoofer.refreshAvailability() }
        .overlay(alignment: .top) {
            if let toast {
                Toast(trouble: toast) { self.toast = nil }.padding(.top, 70)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        // Retries repeat the same advice, so a dismissed toast stays dismissed.
        .onChange(of: Trouble.from(spoofer.status)) { _, t in withAnimation { toast = t } }
        .onChange(of: pairing.message) { _, m in report(m) }
        .preferredColorScheme(theme == 1 ? .light : theme == 2 ? .dark : nil)
        .fullScreenCover(isPresented: Binding(get: { !onboarded }, set: { onboarded = !$0 })) {
            Onboarding(spoofer: spoofer, pairing: pairing) { onboarded = true; if !pairing.paired { tab = 2 } }
                .tint(Theme.colors[accent % Theme.colors.count]).fontDesign(.rounded)
        }
    }
}

