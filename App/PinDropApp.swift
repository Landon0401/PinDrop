import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

@main
struct PinDropApp: App {
    private let delegate = NotificationDelegate()
    init() { UNUserNotificationCenter.current().delegate = delegate }
    var body: some Scene { WindowGroup { RootView() } }
}

final class ToastCenter: ObservableObject {
    @Published var message: String?
    @Published var icon: String = "checkmark.circle.fill"
    private var task: Task<Void, Never>?

    @MainActor
    func show(_ text: String, icon: String = "checkmark.circle.fill", duration: TimeInterval = 2.0) {
        task?.cancel()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
            self.icon = icon
            self.message = text
        }
        task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { self.message = nil }
        }
    }
}

enum Theme {
    static let colors: [Color] = [.blue, .indigo, .teal, .orange, .pink, .mint, .purple]
    static let names: [String] = ["Blue", "Indigo", "Teal", "Orange", "Pink", "Mint", "Purple"]

    static func color(for index: Int) -> Color {
        colors[abs(index) % colors.count]
    }
}

struct RootView: View {
    @StateObject private var simulator = LocationSimulator()
    @StateObject private var pairing = OnDevicePairing()
    @StateObject private var route = RouteEngine()
    @StateObject private var pro = ProManager()
    @StateObject private var toast = ToastCenter()
    @AppStorage("onboarded") private var onboarded = false
    @AppStorage("theme") private var theme = 0
    @AppStorage("accent") private var accent = 0
    @State private var tab = 0
    @State private var showOnboarding = false
    @State private var paywallFeature: ProFeature?
    @State private var showSupporterSheet = false

    private func openSupporter(_ feature: ProFeature? = nil) {
        paywallFeature = feature
        showSupporterSheet = true
    }

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: $tab) {
                MapScreen(simulator: simulator, route: route, pro: pro, toast: toast, tab: $tab, onRequestSupporter: openSupporter)
                    .tabItem { Label("Map", systemImage: "map.fill") }.tag(0)
                LibraryView(route: route, simulator: simulator, pro: pro, toast: toast, tab: $tab, onRequestSupporter: openSupporter)
                    .tabItem { Label("Library", systemImage: "bookmark.fill") }.tag(1)
                ConnectView(simulator: simulator, pairing: pairing, toast: toast)
                    .tabItem { Label("Connect", systemImage: "antenna.radiowaves.left.and.right") }.tag(2)
                SettingsView(route: route, simulator: simulator, pro: pro, toast: toast, replayOnboarding: {
                    showOnboarding = true
                }, onRequestSupporter: openSupporter)
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }.tag(3)
            }
            .tint(Theme.color(for: accent))
            .preferredColorScheme(theme == 1 ? .light : theme == 2 ? .dark : nil)

            if let msg = toast.message {
                HStack(spacing: 8) {
                    Image(systemName: toast.icon)
                        .foregroundStyle(Theme.color(for: accent))
                    Text(msg)
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.7))
                .shadow(color: .black.opacity(0.2), radius: 14, y: 6)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(999)
            }

            if simulator.mobileDataStep != .none {
                MobileDataSheet(simulator: simulator)
                    .zIndex(998)
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { !onboarded || showOnboarding },
            set: { if !$0 { onboarded = true; showOnboarding = false } }
        )) {
            OnboardingFlow(simulator: simulator, toast: toast) {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                    onboarded = true
                    showOnboarding = false
                    tab = simulator.hasPairing ? 0 : 2
                }
            }
        }
        .sheet(isPresented: $showSupporterSheet) {
            SupporterSheet(pro: pro, toast: toast, highlighted: paywallFeature)
        }
    }
}

// MARK: - Interactive Animated Onboarding

struct OnboardingFlow: View {
    @ObservedObject var simulator: LocationSimulator
    @ObservedObject var toast: ToastCenter
    let onFinish: () -> Void

    @AppStorage("accent") private var accent = 0
    @State private var step = 0
    @State private var pulse = false
    @State private var drift = false
    @State private var importing = false

    private let stepColors: [[Color]] = [
        [.blue, .cyan],
        [.indigo, .purple],
        [.teal, .mint],
        [.green, .cyan]
    ]

    var body: some View {
        ZStack {
            // Animated ambient gradient background
            LinearGradient(
                colors: [
                    stepColors[step][0].opacity(0.32),
                    stepColors[step][1].opacity(0.14),
                    Color(.systemBackground)
                ],
                startPoint: drift ? .topLeading : .topTrailing,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.6), value: step)

            VStack(spacing: 0) {
                // Top progress bar & skip button
                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        ForEach(0..<4, id: \.self) { i in
                            Capsule()
                                .fill(i <= step ? stepColors[step][0] : Color.secondary.opacity(0.25))
                                .frame(height: 5)
                                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: step)
                        }
                    }
                    if step < 3 {
                        Button("Skip") { onFinish() }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 16)

                TabView(selection: $step) {
                    welcomePage.tag(0)
                    featuresPage.tag(1)
                    setupPage.tag(2)
                    readyPage.tag(3)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                // Bottom CTA bar
                HStack(spacing: 12) {
                    if step > 0 {
                        Button {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) { step -= 1 }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.headline)
                                .frame(width: 52, height: 52)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .foregroundStyle(.primary)
                    }

                    Button {
                        if step < 3 {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) { step += 1 }
                        } else {
                            onFinish()
                        }
                    } label: {
                        Text(step == 3 ? "Start Using PinDrop" : "Continue")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(stepColors[step][0])
                    .clipShape(Capsule())
                    .shadow(color: stepColors[step][0].opacity(0.35), radius: 12, y: 6)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 28)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                pulse = true
            }
            withAnimation(.easeInOut(duration: 4.5).repeatForever(autoreverses: true)) {
                drift = true
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.propertyList, .data]) { result in
            guard let url = try? result.get() else { return }
            if simulator.importPairingFile(from: url) {
                toast.show("Pairing file imported!", icon: "checkmark.circle.fill")
                withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) { step = 3 }
            } else {
                toast.show("Could not import file", icon: "exclamationmark.triangle.fill")
            }
        }
    }

    private var welcomePage: some View {
        VStack(spacing: 26) {
            Spacer()
            heroOrb(icon: "mappin.and.ellipse", colors: stepColors[0])
            VStack(spacing: 12) {
                Text("Welcome to PinDrop")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                Text("Precision GPS simulation powered directly by jkcoxson's MIT-licensed idevice engine.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private var featuresPage: some View {
        VStack(spacing: 22) {
            Spacer()
            heroOrb(icon: "sparkles", colors: stepColors[1])
            Text("Everything You Need")
                .font(.system(size: 28, weight: .bold, design: .rounded))

            VStack(spacing: 12) {
                featureCard(icon: "location.fill", title: "Instant Teleport", desc: "Tap the map, search places, or paste a Maps link.", color: .blue)
                featureCard(icon: "gamecontroller.fill", title: "Live Joystick", desc: "Roam smoothly in any direction with live speed control.", color: .purple)
                featureCard(icon: "point.topleft.down.to.point.bottomright.curvepath.fill", title: "Routes & GPX", desc: "Import/export GPX tracks, snap to roads, and loop.", color: .indigo)
            }
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private var setupPage: some View {
        VStack(spacing: 20) {
            Spacer()
            heroOrb(icon: "lock.shield.fill", colors: stepColors[2])
            Text("Quick Setup")
                .font(.system(size: 28, weight: .bold, design: .rounded))

            VStack(spacing: 12) {
                setupStepRow(num: "1", title: "Developer Mode", desc: "Settings › Privacy & Security › Developer Mode.")
                setupStepRow(
                    num: "2",
                    title: simulator.useExternalVPN ? "LocalDevVPN (Free Cert)" : "Built-in VPN (Paid Cert)",
                    desc: simulator.useExternalVPN ? "Install LocalDevVPN and turn it on." : "PinDrop starts its built-in loopback VPN automatically."
                )
                Toggle("Use External VPN (LocalDevVPN)", isOn: $simulator.useExternalVPN)
                    .font(.subheadline.weight(.semibold))
                    .padding(12)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                setupStepRow(num: "3", title: "Pairing File", desc: simulator.hasPairing ? "Pairing file ready!" : "Import your device's RPPairing plist below.")
            }

            Button {
                importing = true
            } label: {
                Label(
                    simulator.hasPairing ? "Pairing File Imported" : "Import Pairing File",
                    systemImage: simulator.hasPairing ? "checkmark.circle.fill" : "square.and.arrow.down"
                )
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)
            .tint(simulator.hasPairing ? .green : stepColors[2][0])
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private var readyPage: some View {
        VStack(spacing: 24) {
            Spacer()
            heroOrb(icon: "checkmark.seal.fill", colors: stepColors[3])
            VStack(spacing: 10) {
                Text("You're All Set")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                Text(simulator.hasPairing
                     ? "Turn on LocalDevVPN, drop a pin on the map, and tap Teleport."
                     : "Finish importing your pairing file anytime on the Connect tab.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private func heroOrb(icon: String, colors: [Color]) -> some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing).opacity(0.18))
                .frame(width: 148, height: 148)
                .scaleEffect(pulse ? 1.09 : 0.94)
            Circle()
                .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 102, height: 102)
                .shadow(color: colors[0].opacity(0.45), radius: 22, y: 12)
            Image(systemName: icon)
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.white)
        }
    }

    private func featureCard(icon: String, title: String, desc: String, color: Color) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(desc).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 0.7))
    }

    private func setupStepRow(num: String, title: String, desc: String) -> some View {
        HStack(spacing: 14) {
            Text(num)
                .font(.headline.bold())
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(stepColors[2][0], in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.bold())
                Text(desc).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 0.7))
    }
}
