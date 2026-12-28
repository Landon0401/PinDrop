import MapKit
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

enum History {
    static var all: [[[Double]]] { UserDefaults.standard.array(forKey: "history") as? [[[Double]]] ?? [] }
    static func add(_ stops: [CLLocationCoordinate2D]) {
        let entry = stops.map { [$0.latitude, $0.longitude] }
        UserDefaults.standard.set(Array(([entry] + all.filter { $0 != entry }).prefix(15)), forKey: "history")
    }
}

struct LibraryView: View {
    @ObservedObject var route: Route
    @Binding var tab: Int
    @State private var section = 0
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                Picker("Section", selection: $section) {
                    Text("Saved").tag(0); Text("Recent").tag(1); Text("Pins").tag(2)
                }
                .pickerStyle(.segmented).listRowBackground(Color.clear)
                if section == 0 { saved } else if section == 1 { recent } else { pins }
            }
            .paperList()
            .navigationTitle("Library")
            .toolbar { if section == 2 { EditButton() } }
        }
    }

    @ViewBuilder private var saved: some View {
        let keys = route.saved.keys.sorted()
        if keys.isEmpty { Text("Save places and routes from the Pins section.").foregroundStyle(.secondary) }
        ForEach(keys, id: \.self) { key in
            let count = route.saved[key]?.count ?? 0
            Button { route.load(key); tab = 0 } label: {
                Label(key, systemImage: count > 1 ? "point.topleft.down.to.point.bottomright.curvepath" : "mappin.circle.fill")
            }
        }
        .onDelete { rows in
            var all = route.saved
            rows.forEach { all[keys[$0]] = nil }
            UserDefaults.standard.set(all, forKey: "routes")
            route.objectWillChange.send()
        }
    }

    @ViewBuilder private var recent: some View {
        let items = History.all
        if items.isEmpty { Text("Places you simulate will appear here.").foregroundStyle(.secondary) }
        ForEach(items.indices, id: \.self) { i in
            if let first = items[i].first {
                Button {
                    route.stops = items[i].map { .init(latitude: $0[0], longitude: $0[1]) }
                    route.edit(); tab = 0
                } label: {
                    VStack(alignment: .leading) {
                        Text(items[i].count > 1 ? "Route, \(items[i].count) stops" : "Single place")
                        Text(String(format: "%.4f, %.4f", first[0], first[1])).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder private var pins: some View {
        Section("Save current pins") {
            TextField("Name, e.g. Morning walk", text: $name)
            Button("Save to library") { route.save(name); name = ""; section = 0 }
                .disabled(name.isEmpty || route.stops.isEmpty || route.saved[name] != nil)
            if route.saved[name] != nil { Text("That name is taken.").foregroundStyle(.red) }
        }
        Section("Stops") {
            ForEach(Array(route.stops.enumerated()), id: \.offset) { i, c in
                Label(String(format: "%.5f, %.5f", c.latitude, c.longitude), systemImage: "\(i + 1).circle.fill")
            }
            .onMove { route.stops.move(fromOffsets: $0, toOffset: $1); route.edit() }
            .onDelete { route.stops.remove(atOffsets: $0); route.edit() }
            Button("Reverse order") { route.stops.reverse(); route.edit() }
        }
    }
}

struct ConnectView: View {
    @ObservedObject var pairing: Pairing
    @ObservedObject var spoofer: Spoofer
    @State private var importing = false
    @State private var alerts = false

    private var report: String {
        // Deliberately leaves out coordinates and pairing file contents.
        let sim = spoofer.active ? (spoofer.stopping ? "stopping" : "on") : "off"
        return "PinDrop 0.7\niOS \(UIDevice.current.systemVersion)\nPairing file: \(pairing.paired)\nNotifications: \(alerts)\nStatus: \(spoofer.status)\nSimulation: \(sim)\nLast confirmed command: \(spoofer.lastAckText)"
    }

    private func row(_ title: String, _ ok: Bool, _ help: String) -> some View {
        Label {
            VStack(alignment: .leading) {
                Text(title)
                Text(help).font(.caption).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(ok ? .green : .orange)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Status") {
                    row("Pairing file", pairing.paired, pairing.paired ? "Ready" : "Create or import one below")
                    row("Notifications", alerts, "Needed for pairing codes and disconnect alerts")
                    Text(spoofer.status)
                    LabeledContent("Last confirmation", value: spoofer.lastAckText)
                    Button("Test connection", systemImage: "bolt.fill") { spoofer.check() }
                        .disabled(!pairing.paired || spoofer.active)
                }
                Section("Pairing") {
                    Button("Pair this iPhone (iOS 27+)", systemImage: "link") { pairing.start() }.disabled(pairing.running)
                    if pairing.running { Button("Cancel pairing", role: .destructive) { pairing.cancel() } }
                    Button("Import pairing file", systemImage: "square.and.arrow.down") { importing = true }
                    if !pairing.message.isEmpty { Text(pairing.message).bold() }
                }
                Section("Checklist") {
                    Text("1. Developer Mode on: Settings › Privacy & Security.")
                    Text("2. Local VPN on: LocalDevVPN, or WireGuard with SideStore's EMProxy on Wi-Fi.")
                    Text("3. After a restart, open SideInstaller's Location page once.")
                }
                Section("Troubleshooting") {
                    DisclosureGroup("Test fails or disconnects") {
                        Text("Check the VPN is on, then repeat checklist step 3. If it still fails, pair again.")
                    }
                    DisclosureGroup("On mobile data") {
                        Text("LocalDevVPN only. Turn Airplane Mode on, connect the VPN, start, then turn Airplane Mode off.")
                    }
                    ShareLink("Share diagnostics", item: report)
                }
            }
            .paperList()
            .navigationTitle("Connect")
            .task {
                let s = await UNUserNotificationCenter.current().notificationSettings()
                alerts = s.authorizationStatus == .authorized
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.propertyList, .data]) { pairing.importFile($0) }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var route: Route
    @ObservedObject var spoofer: Spoofer
    @ObservedObject var pairing: Pairing
    @AppStorage("alerts") private var alerts = true
    @AppStorage("awake") private var awake = false
    @AppStorage("mph") private var mph = false
    @AppStorage("ip") private var ip = "10.7.0.1"
    @AppStorage("theme") private var theme = 0
    @AppStorage("accent") private var accent = 0
    @State private var erasing = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Speed: \(Int(mph ? route.kmh / 1.609 : route.kmh)) \(mph ? "mph" : "km/h")") {
                    Slider(value: $route.kmh, in: 2...200, step: 1).accessibilityLabel("Speed")
                    HStack {
                        ForEach([("figure.walk", 5.0), ("bicycle", 16), ("car.fill", 40), ("road.lanes", 90)], id: \.0) { p in
                            Button { route.kmh = p.1; route.walking = p.1 == 5 } label: {
                                Image(systemName: p.0).frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    Toggle("Use miles", isOn: $mph)
                }
                Section("Driving behaviour") {
                    Stepper("Wait at stops: \(Int(route.dwell)) s", value: $route.dwell, in: 0...600, step: 10)
                    Toggle("Stop-and-go traffic", isOn: $route.traffic)
                    Toggle("Follow roads", isOn: $route.roads)
                    Toggle("Walking paths", isOn: $route.walking)
                    Toggle("Back and forth", isOn: $route.bounce)
                    Toggle("GPS wobble", isOn: $route.jitter)
                }
                Section("Engine") {
                    Toggle("Tunnel-Free Mode (Terminus)", isOn: Binding(
                        get: { spoofer.mode == .tunnelFree },
                        set: { spoofer.selectMode($0 ? .tunnelFree : .standard) }
                    ))
                    .disabled(!spoofer.terminusAvailable || spoofer.active || spoofer.stopping)
                    Text(spoofer.mode.bannerNote).font(.caption).foregroundStyle(.secondary)
                    if let reason = spoofer.terminusReason {
                        Text(reason).font(.caption).foregroundStyle(.orange)
                    }
                    Button {
                        Task { await spoofer.runTerminusDryRun() }
                    } label: {
                        HStack {
                            Text(spoofer.dryRunning ? "Running Terminus dry run…" : "Terminus dry run")
                            if spoofer.dryRunning { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(spoofer.dryRunning || spoofer.active || spoofer.stopping)
                    if let result = spoofer.dryRunResult {
                        Text(result).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                Section("Appearance") {
                    Picker("Theme", selection: $theme) {
                        Text("System").tag(0); Text("Light").tag(1); Text("Dark").tag(2)
                    }
                    Picker("Accent colour", selection: $accent) {
                        ForEach(Array(["Coral", "Indigo", "Teal", "Orange", "Pink"].enumerated()), id: \.offset) { Text($1).tag($0) }
                    }
                }
                Section("App") {
                    Toggle("Disconnect alerts", isOn: $alerts)
                    Toggle("Keep screen on", isOn: $awake)
                        .onChange(of: awake) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
                    TextField("VPN device IP", text: $ip).keyboardType(.numbersAndPunctuation)
                }
                Section("Help") {
                    Button("Run setup guide again") { UserDefaults.standard.set(false, forKey: "onboarded") }
                }
                Section("About") {
                    NavigationLink("Privacy") {
                        List {
                            Text("PinDrop has no accounts, ads or analytics, and no server of its own.")
                            Text("Your pairing file, routes, history and settings stay on this iPhone.")
                            Text("Search, maps and road routing are provided by Apple, so those requests go to Apple.")
                        }
                        .navigationTitle("Privacy")
                    }
                    LabeledContent("Version", value: "0.7")
                    Link("Based on SideInstaller by FrizzleM", destination: URL(string: "https://github.com/FrizzleM/SideInstaller")!)
                    Button("Delete all my data", role: .destructive) { erasing = true }
                }
            }
            .paperList()
            .navigationTitle("Settings")
            .onAppear { UIApplication.shared.isIdleTimerDisabled = awake }
            .confirmationDialog("Delete routes, history, settings and pairing file?", isPresented: $erasing, titleVisibility: .visible) {
                Button("Delete everything", role: .destructive) {
                    spoofer.stop()
                    route.stops = []; route.edit()
                    try? FileManager.default.removeItem(at: Spoofer.pairingURL)
                    if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
                    pairing.paired = false
                }
            }
        }
    }
}
