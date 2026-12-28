import Combine
import CoreLocation

/// Owns both providers and the mode-selector state. The settings UI binds to
/// this through Spoofer; the map/joystick code calls start / updateCoordinate
/// / stop.
final class SpoofCoordinator: ObservableObject {
    @Published private(set) var mode: SpoofMode = .standard
    @Published private(set) var isSpoofing = false
    @Published private(set) var bannerNote = SpoofMode.standard.bannerNote
    @Published private(set) var error: String?
    @Published private(set) var terminusAvailable = false
    @Published private(set) var terminusReason: String?

    let standard: DVTSpoofProvider
    let tunnelFree: TerminusSpoofProvider

    /// Why the last stop attempt wasn't confirmed, or nil on success.
    private(set) var lastStopError: String?

    private var active: LocationSpoofProvider {
        mode == .tunnelFree ? tunnelFree : standard
    }

    init(standard: DVTSpoofProvider = DVTSpoofProvider(),
         tunnelFree: TerminusSpoofProvider = TerminusSpoofProvider()) {
        self.standard = standard
        self.tunnelFree = tunnelFree
    }

    /// Call at launch and whenever the remote manifest refreshes.
    func refreshAvailability() async {
        await standard.refreshAvailability()
        await tunnelFree.refreshAvailability()
        terminusAvailable = tunnelFree.isAvailableOnDevice
        terminusReason = tunnelFree.unavailabilityReason

        // Never leave Tunnel-Free selected after the gate closes on it.
        if mode == .tunnelFree && !terminusAvailable {
            mode = .standard
            bannerNote = mode.bannerNote
        }
    }

    /// Mode selector. Ignored mid-session so the engine can't be swapped
    /// under a live spoof. Tunnel-Free needs a passing pre-flight.
    func select(_ newMode: SpoofMode) {
        guard !isSpoofing else { return }
        if newMode == .tunnelFree && !terminusAvailable {
            error = terminusReason ?? "Tunnel-Free Mode isn't available on this device."
            return
        }
        mode = newMode
        bannerNote = newMode.bannerNote
        error = nil
    }

    func start(at coordinate: CLLocationCoordinate2D,
               altitudeMeters: Double? = nil) async throws {
        guard !isSpoofing else { throw LocationSpoofError.alreadyRunning }
        do {
            try await active.start(at: coordinate, altitudeMeters: altitudeMeters)
            isSpoofing = true
            error = nil
        } catch {
            self.error = error.localizedDescription
            throw error
        }
    }

    func updateCoordinate(_ coordinate: CLLocationCoordinate2D) async throws {
        guard isSpoofing else { throw LocationSpoofError.notRunning }
        do {
            try await active.update(to: coordinate)
        } catch {
            self.error = error.localizedDescription
            throw error
        }
    }

    /// Returns true when the active engine confirmed the stop.
    @discardableResult
    func stop() async -> Bool {
        guard isSpoofing || active.isRunning else { return true }
        await active.stop()
        lastStopError = active.lastStopError
        if active.lastStopError == nil {
            isSpoofing = false
            return true
        }
        return false
    }

    /// DVT connection check for the Connect tab.
    func testStandardConnection() async -> Result<Void, Error> {
        await standard.test()
    }

    /// Best-effort teardown from applicationWillTerminate / scene disconnect.
    func appWillTerminate() {
        Task { _ = await self.stop() }
    }
}
