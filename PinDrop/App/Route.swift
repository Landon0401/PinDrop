import MapKit

@MainActor
final class Route: ObservableObject {
    @Published var stops: [CLLocationCoordinate2D] = []
    @Published var path: [CLLocationCoordinate2D] = []
    @Published var kmh = UserDefaults.standard.object(forKey: "kmh") as? Double ?? 40.0 { didSet { UserDefaults.standard.set(kmh, forKey: "kmh") } }
    @Published var dwell = UserDefaults.standard.object(forKey: "dwell") as? Double ?? 20.0 { didSet { UserDefaults.standard.set(dwell, forKey: "dwell") } }       // seconds waited at each stop
    @Published var traffic = UserDefaults.standard.object(forKey: "traffic") as? Bool ?? false { didSet { UserDefaults.standard.set(traffic, forKey: "traffic") } }
    @Published var roads = UserDefaults.standard.object(forKey: "roads") as? Bool ?? true { didSet { UserDefaults.standard.set(roads, forKey: "roads") } }
    @Published var walking = UserDefaults.standard.object(forKey: "walking") as? Bool ?? false { didSet { UserDefaults.standard.set(walking, forKey: "walking") } }
    @Published var bounce = UserDefaults.standard.object(forKey: "bounce") as? Bool ?? false { didSet { UserDefaults.standard.set(bounce, forKey: "bounce") } }     // go back and forth forever
    @Published var jitter = UserDefaults.standard.object(forKey: "jitter") as? Bool ?? false { didSet { UserDefaults.standard.set(jitter, forKey: "jitter") } }
    @Published var paused = false
    @Published var info = ""
    @Published var speedNow = 0.0   // m/s
    @Published var left = 0.0       // metres
    @Published var eta = 0.0        // seconds
    @Published var total = 0.0      // metres

    private var stopAt: Set<Int> = []  // indexes into path
    private var next = 1
    private var here = CLLocationCoordinate2D()
    private var speed = 0.0, wait = 0.0, phase = 0.0, factor = 1.0

    func edit() { path = []; info = ""; total = 0; left = 0; eta = 0 }

    /// Builds the path through every stop, following roads if wanted.
    func build() async -> Bool {
        let points = stops
        guard points.count > 1 else { info = "Add at least 2 stops"; return false }
        var full = [points[0]]
        var marks: Set<Int> = []
        for (a, b) in zip(points, points.dropFirst()) {
            var leg = [a, b]
            if roads {
                let request = MKDirections.Request()
                request.source = MKMapItem(placemark: MKPlacemark(coordinate: a))
                request.destination = MKMapItem(placemark: MKPlacemark(coordinate: b))
                request.transportType = walking ? .walking : .automobile
                guard let line = try? await MKDirections(request: request).calculate().routes.first?.polyline else {
                    info = "No road route found. Turn off Follow roads for straight lines."
                    return false
                }
                leg = UnsafeBufferPointer(start: line.points(), count: line.pointCount).map(\.coordinate)
            }
            full += leg
            marks.insert(full.count - 1)
        }
        path = full; stopAt = marks
        total = zip(full, full.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
        left = total
        eta = total / max(kmh / 3.6, 0.1) + Double(max(marks.count - 1, 0)) * dwell
        restart()
        return true
    }

    private func restart() {
        here = path[0]; next = 1; speed = 0; wait = 0; phase = 0; paused = false
    }

    private func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        MKMapPoint(a).distance(to: MKMapPoint(b))
    }

    /// Moves `dt` seconds along the path and returns the new position.
    func advance(_ dt: TimeInterval) -> CLLocationCoordinate2D {
        if paused || path.isEmpty { speed = 0; speedNow = 0 }
        else if wait > 0 { wait -= dt; speed = 0; info = "Waiting at stop: \(max(0, Int(wait))) s" }
        else if next < path.count { drive(dt) }
        else if bounce {
            let end = path.count - 1
            path.reverse()
            stopAt = Set(stopAt.map { end - $0 }.filter { $0 > 0 } + [end])
            restart()
        } else { info = "Arrived" }
        guard jitter else { return here }
        let d = 0.00002 // about 2 m
        return .init(latitude: here.latitude + .random(in: -d...d),
                     longitude: here.longitude + .random(in: -d...d))
    }

    private func drive(_ dt: TimeInterval) {
        if traffic {
            phase -= dt
            if phase <= 0 {
                // Mostly flowing, sometimes crawling or fully stopped.
                switch Int.random(in: 0..<10) {
                case 0, 1: factor = 0; phase = .random(in: 5...30)
                case 2...4: factor = .random(in: 0.15...0.45); phase = .random(in: 8...25)
                default: factor = .random(in: 0.75...1.1); phase = .random(in: 15...60)
                }
            }
        } else { factor = 1 }
        // Accelerate and brake gradually instead of jumping between speeds.
        let goal = kmh / 3.6 * factor
        let rate = (walking ? 1.0 : 3.0) * dt
        speed += max(-rate, min(rate, goal - speed))
        var budget = speed * dt
        while budget > 0, next < path.count {
            let gap = distance(here, path[next])
            if gap <= budget {
                budget -= gap; here = path[next]
                if stopAt.contains(next) { wait = dwell; speed = 0; budget = 0 }
                next += 1
            } else {
                let f = budget / gap
                here.latitude += (path[next].latitude - here.latitude) * f
                here.longitude += (path[next].longitude - here.longitude) * f
                budget = 0
            }
        }
        var left = 0.0, from = here
        for p in path.dropFirst(next) { left += distance(from, p); from = p }
        let waits = stopAt.filter { $0 >= next && $0 < path.count - 1 }.count
        let pace = max(kmh / 3.6 * (traffic ? 0.69 : 1), 0.1) // average traffic slowdown
        let eta = left / pace + Double(waits) * dwell
        speedNow = speed; self.left = left; self.eta = eta
        info = String(format: "%.0f km/h · %.1f km left · about %.0f min",
                      speed * 3.6, left / 1000, eta / 60)
    }

    // Saved routes (stops only).
    var saved: [String: [[Double]]] {
        UserDefaults.standard.dictionary(forKey: "routes") as? [String: [[Double]]] ?? [:]
    }

    func save(_ name: String) {
        var all = saved
        all[name] = stops.map { [$0.latitude, $0.longitude] }
        UserDefaults.standard.set(all, forKey: "routes")
        objectWillChange.send()
    }

    func load(_ name: String) {
        stops = (saved[name] ?? []).map { .init(latitude: $0[0], longitude: $0[1]) }
        edit()
    }
}
