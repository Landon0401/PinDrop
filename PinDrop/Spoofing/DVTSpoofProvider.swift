import CoreLocation
import Foundation

/// Standard Mode — wraps PinDrop's existing SideInstaller + LocalDevVPN
/// (DVT) engine (`Device` in Spoofer.swift). All device work runs on one
/// serial queue, exactly like the original Spoofer did.
final class DVTSpoofProvider: LocationSpoofProvider {
    let mode: SpoofMode = .standard

    private let device = Device()
    private let queue = DispatchQueue(label: "dvt.device")
    private let pairingPath: String

    private(set) var isRunning = false
    private(set) var lastStopError: String?
    private var lastAltitude: Double = 0

    /// The DVT/VPN path works wherever the profile installs — all iOS 27+.
    var isAvailableOnDevice: Bool { true }
    var unavailabilityReason: String? { nil }

    init(pairingPath: String = Spoofer.pairingURL.path) {
        self.pairingPath = pairingPath
    }

    // MARK: LocationSpoofProvider

    func refreshAvailability() async {
        // Nothing to validate — DVT has no offset table.
    }

    func start(at coordinate: CLLocationCoordinate2D, altitudeMeters: Double?) async throws {
        guard !isRunning else { throw LocationSpoofError.alreadyRunning }
        let path = pairingPath
        let result: Result<Void, Error> = await onQueue {
            Result { try self.device.set(coordinate, pairing: path) }
        }
        switch result {
        case .success:
            lastAltitude = altitudeMeters ?? 0
            lastStopError = nil
            isRunning = true
        case .failure(let error):
            throw error
        }
    }

    func update(to coordinate: CLLocationCoordinate2D) async throws {
        guard isRunning else { throw LocationSpoofError.notRunning }
        let path = pairingPath
        let result: Result<Void, Error> = await onQueue {
            Result { try self.device.set(coordinate, pairing: path) }
        }
        if case .failure(let error) = result { throw error }
    }

    func stop() async {
        guard isRunning else {
            lastStopError = nil
            return
        }
        let path = pairingPath
        // Device.stop runs its own three attempts and confirms with the iPhone.
        let result: Result<Void, Error> = await onQueue {
            self.device.stop(pairing: path)
        }
        switch result {
        case .success:
            isRunning = false
            lastStopError = nil
        case .failure(let error):
            // Keep isRunning so the UI's "Retry stop" calls us again.
            lastStopError = error.localizedDescription
        }
    }

    /// Connection check used by the Connect tab ("Test connection").
    func test() async -> Result<Void, Error> {
        let path = pairingPath
        return await onQueue {
            Result { try self.device.test(path) }
        }
    }

    // MARK: Serial queue bridge

    private func onQueue<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }
}
