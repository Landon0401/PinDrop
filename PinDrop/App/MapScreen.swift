import MapKit
import SwiftUI

struct MapScreen: View {
    @ObservedObject var spoofer: Spoofer
    @ObservedObject var route: Route
    @ObservedObject var pairing: Pairing
    @Binding var tab: Int
    @AppStorage("satellite") private var satellite = false
    @AppStorage("mph") private var mph = false
    @AppStorage("accent") private var accent = 0
    @State private var search = ""
    @State private var results: [MKMapItem] = []
    @State private var camera = MapCameraPosition.userLocation(fallback: .automatic)
    @State private var locator = CLLocationManager()
    @State private var building = false

    var body: some View {
        MapReader { proxy in
            Map(position: $camera) {
                UserAnnotation()
                ForEach(route.stops.indices, id: \.self) { i in
                    Marker("Stop \(i + 1)", monogram: Text("\(i + 1)"), coordinate: route.stops[i]).tint(Theme.colors[accent % Theme.colors.count])
                }
                if route.path.count > 1 {
                    MapPolyline(coordinates: route.path).stroke(Theme.colors[accent % Theme.colors.count], lineWidth: 5)
                }
            }
            .mapStyle(satellite ? .hybrid(elevation: .realistic) : .standard(elevation: .realistic))
            .mapControls { MapUserLocationButton(); MapCompass(); MapScaleView() }
            .onTapGesture {
                // Pins are locked while moving, so a stray tap cannot wipe the route.
                if !results.isEmpty { results = [] }
                else if !spoofer.active, let c = proxy.convert($0, from: .local) { add(c) }
            }
        }
        .safeAreaInset(edge: .top) { searchCard }
        .safeAreaInset(edge: .bottom) { controlCard }
        .onAppear { locator.requestWhenInUseAuthorization() }
        .sensoryFeedback(.success, trigger: spoofer.current != nil)
        .sensoryFeedback(.impact, trigger: route.stops.count)
    }

    private var searchCard: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search places or coordinates", text: $search)
                    .submitLabel(.search)
                    .onSubmit { Task { await find() } }
                Button { satellite.toggle() } label: { Image(systemName: satellite ? "map" : "globe.asia.australia.fill") }
                    .accessibilityLabel("Change map style")
            }
            .padding(14)
            ForEach(results, id: \.self) { item in
                Divider()
                Button { show(item.placemark.coordinate) } label: {
                    VStack(alignment: .leading) {
                        Text(item.name ?? "Place").foregroundStyle(.primary)
                        Text(item.placemark.title ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal)
    }

    private var badge: (String, Color) {
        if spoofer.stopFailed { return ("Stop not confirmed", .red) }
        if spoofer.stopping { return ("Stopping", .orange) }
        if spoofer.status.hasPrefix("Disconnected") { return ("Disconnected", .red) }
        if spoofer.active { return spoofer.current == nil ? ("Connecting", .orange) : (route.paused && spoofer.isRoute ? "Paused" : "Simulating", .green) }
        return pairing.paired ? ("Ready", .secondary) : ("Setup needed", .orange)
    }

    private var controlCard: some View {
        VStack(spacing: 12) {
            HStack {
                Image(systemName: "mappin.circle.fill").font(.title).foregroundStyle(badge.1)
                Text(badge.0).font(.title3.weight(.heavy))
                Spacer()
                if let c = spoofer.current {
                    Text(String(format: "%.5f, %.5f", c.latitude, c.longitude))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            if spoofer.status.contains(":") || spoofer.status.hasPrefix("Could") || spoofer.stopFailed {
                Text(Trouble.from(spoofer.status)?.fix ?? spoofer.status).font(.caption).foregroundStyle(.red)
            }
            if route.total > 0 { stats }
            if !route.info.isEmpty && (route.total == 0 || route.info.hasPrefix("Waiting") || route.info == "Arrived") { Text(route.info).font(.caption) }
            if spoofer.active { activeButtons } else { idleButtons }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Theme.ink.opacity(0.15), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        .padding(.horizontal, 10).padding(.bottom, 8)
    }

    private var stats: some View {
        HStack {
            tile("Speed", String(format: "%.0f %@", route.speedNow * (mph ? 2.237 : 3.6), mph ? "mph" : "km/h"))
            tile("Remaining", String(format: "%.1f %@", route.left / (mph ? 1609 : 1000), mph ? "mi" : "km"))
            tile("ETA", "\(Int((route.eta / 60).rounded(.up))) min")
        }
    }

    private func tile(_ title: String, _ value: String) -> some View {
        VStack {
            Text(value).font(.title3.bold().monospacedDigit()).minimumScaleFactor(0.6).lineLimit(1)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }

    private func big(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: icon).bold().frame(maxWidth: .infinity) }
            .buttonStyle(PinButton())
    }

    @ViewBuilder private var activeButtons: some View {
        if spoofer.stopping {
            Button {} label: { Label("Stopping…", systemImage: "hourglass").bold().frame(maxWidth: .infinity) }
                .buttonStyle(PinButton()).disabled(true)
        } else if spoofer.stopFailed {
            big("Retry stop", "stop.fill") { spoofer.stop() }.tint(.red)
        } else {
            HStack {
                if spoofer.isRoute {
                    big(route.paused ? "Resume" : "Pause", route.paused ? "play.fill" : "pause.fill") { route.paused.toggle() }
                }
                big("Stop", "stop.fill") { spoofer.stop(); route.edit() }.tint(.red)
            }
        }
    }

    @ViewBuilder private var idleButtons: some View {
        if !pairing.paired {
            big("Finish setup", "wrench.and.screwdriver.fill") { tab = 2 }
        } else if route.stops.isEmpty {
            Text("Tap the map or search to drop your first pin.").font(.subheadline).foregroundStyle(.secondary)
        } else {
            if route.stops.count == 1 {
                big("Teleport here", "location.fill") { record(); spoofer.start(route.stops[0]) }
            } else {
                big(building ? "Planning…" : "Start route", "play.fill") { plan(start: true) }.disabled(building)
            }
            HStack {
                Button("Undo", systemImage: "arrow.uturn.backward") { _ = route.stops.popLast(); route.edit() }
                Spacer()
                if route.stops.count > 1 {
                    Button("Preview", systemImage: "eye") { plan(start: false) }
                    Spacer()
                }
                Button("Clear", systemImage: "trash", role: .destructive) { route.stops = []; route.edit() }
            }
            .font(.subheadline)
        }
    }

    private func plan(start: Bool) {
        building = true
        Task {
            defer { building = false }
            guard await route.build() else { return }
            if start {
                record()
                spoofer.start(route.path[0]) { route.advance($0) }
            } else { camera = .automatic }
        }
    }

    private func record() {
        History.add(route.stops)
    }

    private func add(_ c: CLLocationCoordinate2D) {
        route.stops.append(c); route.edit()
    }

    private func show(_ c: CLLocationCoordinate2D) {
        if !spoofer.active { add(c) }
        results = []; search = ""
        camera = .region(.init(center: c, latitudinalMeters: 2000, longitudinalMeters: 2000))
    }

    private func find() async {
        let n = search.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        if n.count == 2, abs(n[0]) <= 90, abs(n[1]) <= 180 {
            show(.init(latitude: n[0], longitude: n[1])); return
        }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = search
        let found = try? await MKLocalSearch(request: request).start().mapItems
        results = Array((found ?? []).prefix(4))
        route.info = results.isEmpty ? "No places found" : ""
    }
}
