import AVFAudio
import CoreLocation
import IDevice
import UserNotifications

struct Failure: LocalizedError { let errorDescription: String? }

private func check(_ e: UnsafeMutablePointer<IdeviceFfiError>?) throws {
    guard let e else { return }
    let text = e.pointee.message.map { String(cString: $0) } ?? "error \(e.pointee.code)"
    idevice_error_free(e)
    throw Failure(errorDescription: text)
}

/// Owns the tunnel and the DVT session. Used only from one serial queue.
final class Device {
    private var adapter, handshake, server, sim: OpaquePointer?

    private var failingSince: Date?

    /// The tunnel cannot be rebuilt on mobile data, so one failed command only
    /// reopens the channel inside it. The tunnel goes after 15 s of failures.
    func set(_ c: CLLocationCoordinate2D, pairing: String) throws {
        do {
            try open(pairing)
            try check(location_simulation_set(sim, c.latitude, c.longitude))
            failingSince = nil
        } catch {
            closeChannel()
            let since = failingSince ?? Date()
            failingSince = since
            if Date().timeIntervalSince(since) > 15 { close(); failingSince = nil }
            throw error
        }
    }

    /// Reuses a working tunnel instead of dialling a new one.
    func test(_ pairing: String) throws {
        do { try open(pairing); closeChannel() }
        catch { close(); try open(pairing); closeChannel() }
    }

    /// Success only when the iPhone confirmed the stop. The tunnel stays open
    /// for the next start; only the last try dials a new one.
    func stop(pairing: String, attempts: Int = 3) -> Result<Void, Error> {
        var last: Error = Failure(errorDescription: "No connection to the iPhone.")
        for attempt in 1...attempts {
            do {
                try open(pairing)
                try check(location_simulation_clear(sim))
                closeChannel()
                return .success(())
            } catch {
                last = error
                closeChannel()
                if attempt == attempts - 1 { close() }
                if attempt < attempts { Thread.sleep(forTimeInterval: Double(attempt)) }
            }
        }
        return .failure(last)
    }

    private func open(_ pairing: String) throws {
        if adapter == nil { try connect(pairing) }
        if sim == nil {
            do {
                try check(remote_server_connect_rsd(adapter, handshake, &server))
                try check(location_simulation_new(server, &sim))
            } catch { closeChannel(); throw error }
        }
    }

    private func closeChannel() {
        if let sim { location_simulation_free(sim) }
        if let server { remote_server_free(server) }
        sim = nil; server = nil
    }

    private func connect(_ path: String) throws {
        close()
        do {
            var file: OpaquePointer?
            try check(rp_pairing_file_read(path, &file))
            defer { rp_pairing_file_free(file) }
            var addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = UInt16(49152).bigEndian
            inet_pton(AF_INET, UserDefaults.standard.string(forKey: "ip") ?? "10.7.0.1", &addr.sin_addr)
            try withUnsafePointer(to: &addr) { p in
                try p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    try check(tunnel_create_rppairing(sa, socklen_t(MemoryLayout<sockaddr_in>.stride),
                        "PinDrop", file, nil, nil, &adapter, &handshake))
                }
            }
        } catch { close(); throw error }
    }

    private func close() {
        closeChannel()
        if let handshake { rsd_handshake_free(handshake) }
        if let adapter { adapter_free(adapter) }
        handshake = nil; adapter = nil
    }
}

@MainActor
final class Spoofer: ObservableObject {
    @Published var status = "Off" { didSet { syncActivity() } }
    @Published var current: CLLocationCoordinate2D?
    /// True while a simulation is on, and also while a failed stop waits for a retry.
    @Published var active = false
    @Published var isRoute = false
    /// True while the stop command is in flight.
    @Published var stopping = false
    /// True when the iPhone did not confirm the last stop command.
    @Published var stopFailed = false
    /// Time of the last command the iPhone confirmed.
    @Published private(set) var lastAck: Date?

    // Terminus / engine selection
    @Published private(set) var mode: SpoofMode = .standard
    @Published private(set) var terminusAvailable = false
    @Published private(set) var terminusReason: String?
    @Published private(set) var dryRunning = false
    @Published private(set) var dryRunResult: String?

    let coordinator = SpoofCoordinator()

    private var target: CLLocationCoordinate2D?
    private var step: ((TimeInterval) -> CLLocationCoordinate2D)?
    private var last = Date()
    private var timer: Timer?
    private var busy = false, lost = false
    private var engineStarted = false
    private var stopRun = 0
    private let alive = KeepAlive()
    private let live = LiveActivity()
    private let notes = UNUserNotificationCenter.current()

    nonisolated static let pairingURL = URL.documentsDirectory.appending(path: "pairing.plist")

    private func syncActivity() {
        guard active else { live.end(); return }
        let title = stopFailed ? "Stop not confirmed" : stopping ? "Stopping"
            : status == "Spoofing" ? "Spoofing on" : status.hasPrefix("Disconnected") ? "Reconnecting" : "Connecting"
        // Three decimals, so a moving route does not push an update every second.
        let place = (target ?? current).map { String(format: "%.3f, %.3f", $0.latitude, $0.longitude) }
        live.show(.init(title: title, detail: place ?? "Open PinDrop for details"))
    }

    var lastAckText: String {
        guard let lastAck else { return "none" }
        return lastAck.formatted(date: .omitted, time: .standard)
    }

    // MARK: Pre-flight / engine selection

    /// Launch-time pre-flight: device identity + manifest + offset gate.
    func refreshAvailability() async {
        await coordinator.refreshAvailability()
        terminusAvailable = coordinator.terminusAvailable
        terminusReason = coordinator.terminusReason
        mode = coordinator.mode
    }

    /// Tunnel-Free toggle. Refused while a session is live or when the
    /// pre-flight gate failed.
    func selectMode(_ newMode: SpoofMode) {
        guard !active, !stopping else { return }
        coordinator.select(newMode)
        mode = coordinator.mode
        terminusReason = coordinator.terminusReason ?? coordinator.error
    }

    /// Phase 2 debug button: exploit once, read the kernel header + derived
    /// offsets, tear down. Never keeps a session alive.
    func runTerminusDryRun() async {
        guard !dryRunning, !active else { return }
        dryRunning = true
        dryRunResult = nil
        defer { dryRunning = false }

        await refreshAvailability()
        let result = await coordinator.tunnelFree.dryRun()
        let banner = result.kernelBanner
        dryRunResult = "Dry run: \(result.status.message)" + (banner.isEmpty ? "" : "\n\(banner)")
    }

    // MARK: Spoofing

    func start(_ c: CLLocationCoordinate2D, step: ((TimeInterval) -> CLLocationCoordinate2D)? = nil) {
        stopRun += 1
        stopping = false
        stopFailed = false
        engineStarted = false
        self.step = step
        active = true
        isRoute = step != nil
        last = Date()
        notes.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        target = c
        status = "Connecting…"
        alive.start()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tick()
    }

    /// Asks the engine to stop the simulation. Calls `finishStop` when the
    /// engine confirms or the tries run out.
    func stop() {
        guard active, !stopping else { return }
        target = nil
        timer?.invalidate()
        timer = nil
        stopping = true
        stopFailed = false
        status = "Stopping…"
        notes.removePendingNotificationRequests(withIdentifiers: ["dead", "lost"])
        stopRun += 1
        let run = stopRun
        // The silent audio stays on until the stop is confirmed, so iOS does
        // not suspend the app while the command is in flight.
        Task { @MainActor in
            let confirmed = await self.coordinator.stop()
            self.finishStop(confirmed, message: self.coordinator.lastStopError, run: run)
        }
    }

    private func finishStop(_ confirmed: Bool, message: String?, run: Int) {
        guard run == stopRun else { return } // a new start() took over
        stopping = false
        engineStarted = false
        if confirmed {
            active = false
            current = nil
            stopFailed = false
            lastAck = Date()
            alive.stop()
            status = "Off"
        } else {
            // The phone may still show the fake location. Keep the session on
            // so the user can retry the stop.
            stopFailed = true
            status = "Stop not confirmed: \(message ?? "unknown error")"
        }
    }

    /// Checks VPN, pairing and developer image without moving you.
    func check() {
        guard target == nil, !stopping else { return }
        status = "Testing connection…"
        Task { @MainActor in
            let result = await self.coordinator.testStandardConnection()
            switch result {
            case .success:
                self.lastAck = Date()
                self.status = "Connection test passed."
            case .failure(let error):
                self.status = "Test failed: \(error.localizedDescription)"
            }
        }
    }

    /// Re-sends the location; a failure means disconnected, and the next tick retries.
    private func tick() {
        alive.start()
        guard var c = target, !busy else { return }
        // Routes freeze while disconnected, so there is no jump on reconnect.
        if let step {
            c = step(lost ? 0 : min(Date().timeIntervalSince(last), 3))
            target = c
        }
        last = Date()
        busy = true
        let first = !engineStarted
        Task { @MainActor in
            let result: Result<Void, Error>
            do {
                if first {
                    try await self.coordinator.start(at: c, altitudeMeters: 0)
                    self.engineStarted = true
                } else {
                    try await self.coordinator.updateCoordinate(c)
                }
                result = .success(())
            } catch {
                result = .failure(error)
            }
            self.finish(result)
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        busy = false
        guard target != nil else { return }
        switch result {
        case .success:
            status = "Spoofing"
            current = target
            lost = false
            lastAck = Date()
            // Dead-man's switch: fires only if the app stops pushing it back.
            notify("dead", "PinDrop stopped responding. Spoofing may be off.", after: 30)
        case .failure(let error):
            if mode == .tunnelFree {
                // Retrying a kernel exploit every second is dangerous. Stop
                // the run and report the reason instead.
                timer?.invalidate()
                timer = nil
                target = nil
                active = false
                stopping = false
                stopFailed = false
                engineStarted = false
                alive.stop()
                Task { _ = await self.coordinator.stop() }
                status = "Terminus failed: \(error.localizedDescription)"
            } else {
                status = "Disconnected. Retrying. On mobile data, turn Airplane Mode on until it reconnects, then off. (\(error.localizedDescription))"
                if !lost {
                    lost = true
                    notes.removePendingNotificationRequests(withIdentifiers: ["dead"])
                    notify("lost", "Location spoofing disconnected.", after: 1)
                }
            }
        }
    }

    private func notify(_ id: String, _ body: String, after: TimeInterval) {
        let content = UNMutableNotificationContent()
        content.body = body
        content.sound = .default
        if UserDefaults.standard.object(forKey: "alerts") as? Bool == false { return }
        notes.add(UNNotificationRequest(identifier: id, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: after, repeats: false)))
    }
}

/// Silent audio keeps iOS from suspending the app.
final class KeepAlive {
    private let audio = AVAudioEngine()
    private let node = AVAudioPlayerNode()

    private var wanted = false

    init() {
        // Restart after calls, Siri and other interruptions.
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
            object: nil, queue: .main) { [weak self] _ in
            if self?.wanted == true { self?.start() }
        }
    }

    func start() {
        wanted = true
        guard !audio.isRunning else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: .mixWithOthers)
        try? session.setActive(true)
        let format = audio.outputNode.inputFormat(forBus: 0)
        guard format.sampleRate > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100) else { return }
        buffer.frameLength = 44100
        if node.engine == nil { audio.attach(node) }
        audio.connect(node, to: audio.mainMixerNode, format: format)
        guard (try? audio.start()) != nil else { return }
        node.stop()
        node.scheduleBuffer(buffer, at: nil, options: .loops)
        node.play()
    }

    func stop() { wanted = false; node.stop(); audio.stop() }
}
