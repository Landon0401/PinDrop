import CoreLocation
import Foundation

// MARK: - Mode

/// Which engine is feeding the simulated location.
enum SpoofMode: String, CaseIterable, Identifiable {
    case standard          // DVT: SideInstaller + LocalDevVPN tunnel
    case tunnelFree        // Terminus kernel engine, no VPN needed

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard:   return "Standard Mode"
        case .tunnelFree: return "Tunnel-Free Mode"
        }
    }

    /// One-liner for the status banner under the mode selector.
    var bannerNote: String {
        switch self {
        case .standard:
            return "Local VPN tunnel (DVT). Works on all iOS 27+."
        case .tunnelFree:
            return "Terminus kernel engine — no VPN, no Wi-Fi/cellular drops. Resets on reboot."
        }
    }
}

// MARK: - Errors

enum LocationSpoofError: Error, LocalizedError {
    case notAvailable
    case exploitFailed(terminus_status_t)
    case alreadyRunning
    case notRunning

    var errorDescription: String? {
        switch self {
        case .notAvailable:
            return "This device or iOS version isn't supported by the selected mode."
        case .exploitFailed(let status):
            return "Terminus engine failed: \(status.message)"
        case .alreadyRunning:
            return "Spoofing is already running."
        case .notRunning:
            return "Spoofing isn't running."
        }
    }
}

extension terminus_status_t {
    var isOk: Bool { self == TERMINUS_OK }
    var message: String { String(cString: terminus_status_string(self)) }
}

// MARK: - Provider protocol

/// One simulated-location engine. PinDrop ships two conformances:
///   • DVTSpoofProvider      — Standard Mode (SideInstaller + LocalDevVPN)
///   • TerminusSpoofProvider — Tunnel-Free Mode (kernel engine)
/// The UI only ever talks to this protocol, via SpoofCoordinator.
protocol LocationSpoofProvider: AnyObject {
    var mode: SpoofMode { get }

    /// Pre-flight verdict for *this* device/OS. The UI disables the mode
    /// toggle when false, so nobody can trigger a blind kernel panic.
    var isAvailableOnDevice: Bool { get }

    /// Why the provider is unavailable — shown under the disabled toggle.
    var unavailabilityReason: String? { get }

    /// True while a simulated location is being fed.
    var isRunning: Bool { get }

    /// Why the last stop() wasn't confirmed, or nil when it succeeded.
    var lastStopError: String? { get }

    /// Cheap pre-flight refresh (device identity + manifest + offset
    /// validation). Never exploits, never panics. Call at launch and after
    /// the remote manifest refreshes.
    func refreshAvailability() async

    func start(at coordinate: CLLocationCoordinate2D, altitudeMeters: Double?) async throws

    /// Feed a moved coordinate (joystick tick / route waypoint). Must be
    /// cheap — no engine re-init, no exploit re-run.
    func update(to coordinate: CLLocationCoordinate2D) async throws

    func stop() async
}

extension LocationSpoofProvider {
    var lastStopError: String? { nil }
}
