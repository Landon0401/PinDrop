import CoreLocation
import Foundation

/// Tunnel-Free Mode — the kernel engine. One exploit per "Start Spoofing",
/// then cheap coordinate pushes for the life of the session. Every engine
/// call is serialised on one private queue so the long dry-run / exploit
/// never blocks the main thread.
final class TerminusSpoofProvider: LocationSpoofProvider {
    let mode: SpoofMode = .tunnelFree

    private let queue = DispatchQueue(label: "terminus.engine")

    /// 0 = no live session.
    private var session: terminus_session_t = 0
    private var entry: TerminusDeviceEntry?
    private var lastAltitude: Double = 0

    private var cachedAvailable = false
    private var cachedReason: String?
    private(set) var lastStopError: String?

    var isRunning: Bool { session != 0 }
    var isAvailableOnDevice: Bool { cachedAvailable }
    var unavailabilityReason: String? { cachedReason }

    // MARK: Pre-flight

    /// The gate that keeps users from panicking their phone: device family +
    /// OS window + a manifest entry whose offsets look complete. Never
    /// exploits. The real offset check happens in the dry run / session start.
    func refreshAvailability() async {
        let identity = Self.deviceIdentity()

        guard let manifest = await TerminusOffsetManifestStore.loadCurrent() else {
            self.entry = nil
            cachedAvailable = false
            cachedReason = "Couldn't load the Terminus offsets manifest."
            return
        }

        guard let entry = TerminusOffsetsMatcher.entry(for: identity.machine,
                                                       productVersion: identity.productVersion,
                                                       build: identity.build,
                                                       in: manifest) else {
            self.entry = nil
            cachedAvailable = false
            cachedReason = "No Terminus offsets published for \(identity.machine) on iOS \(identity.productVersion) yet."
            return
        }

        self.entry = entry
        let offsets = entry.offsets.cStruct
        let status: terminus_status_t = await onQueue {
            var copy = offsets
            return terminus_check_support(&copy)
        }
        cachedAvailable = status.isOk
        cachedReason = status.isOk ? nil : "Terminus pre-flight failed — \(status.message)."
    }

    /// Debug button: exploit once, read the kernel header + derived offsets
    /// through krw, then tear down immediately. Accepts 0x0 placeholders so
    /// the device can report the real values for offsets.json.
    func dryRun() async -> (status: terminus_status_t, kernelBanner: String) {
        if entry == nil { await refreshAvailability() }
        guard let entry else { return (TERMINUS_ERR_NO_OFFSETS, "") }
        let offsets = entry.offsets.cStruct
        return await onQueue {
            var copy = offsets
            var banner = [CChar](repeating: 0, count: 256)
            let status = terminus_dry_run(&copy, &banner, UInt32(banner.count))
            return (status, Self.string(from: banner))
        }
    }

    // MARK: LocationSpoofProvider

    func start(at coordinate: CLLocationCoordinate2D, altitudeMeters: Double?) async throws {
        guard !isRunning else { throw LocationSpoofError.alreadyRunning }
        guard cachedAvailable, let entry else { throw LocationSpoofError.notAvailable }

        let offsets = entry.offsets.cStruct
        let altitude = altitudeMeters ?? 0
        let result: (status: terminus_status_t, handle: terminus_session_t) = await onQueue {
            var copy = offsets
            var handle: terminus_session_t = 0
            let status = terminus_start_session(&copy, &handle)
            guard status.isOk, handle != 0 else {
                return (status, terminus_session_t(0))
            }
            let pushed = terminus_push_coords(handle, coordinate.latitude,
                                              coordinate.longitude, altitude)
            guard pushed.isOk else {
                _ = terminus_teardown(handle)
                return (pushed, terminus_session_t(0))
            }
            return (TERMINUS_OK, handle)
        }

        guard result.status.isOk, result.handle != 0 else {
            throw LocationSpoofError.exploitFailed(result.status)
        }
        session = result.handle
        lastAltitude = altitude
        lastStopError = nil
    }

    func update(to coordinate: CLLocationCoordinate2D) async throws {
        guard isRunning else { throw LocationSpoofError.notRunning }
        let handle = session
        let altitude = lastAltitude
        let status: terminus_status_t = await onQueue {
            terminus_push_coords(handle, coordinate.latitude, coordinate.longitude, altitude)
        }
        guard status.isOk else { throw LocationSpoofError.exploitFailed(status) }
    }

    func stop() async {
        guard isRunning else {
            lastStopError = nil
            return
        }
        let handle = session
        let status: terminus_status_t = await onQueue {
            terminus_teardown(handle)
        }
        if status.isOk {
            session = 0
            lastStopError = nil
        } else {
            lastStopError = status.message
        }
    }

    deinit {
        if session != 0 {
            let handle = session
            queue.async { _ = terminus_teardown(handle) }
        }
    }

    // MARK: Engine queue

    private func onQueue<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    // MARK: Device identity

    private static func deviceIdentity() -> (machine: String, productVersion: String, build: String) {
        var machineBuf = [CChar](repeating: 0, count: 64)
        var productBuf = [CChar](repeating: 0, count: 32)
        var buildBuf = [CChar](repeating: 0, count: 32)
        terminus_get_machine(&machineBuf, 64)
        terminus_get_product_version(&productBuf, 32)
        terminus_get_osversion(&buildBuf, 32)
        return (string(from: machineBuf), string(from: productBuf), string(from: buildBuf))
    }

    private static func string(from buf: [CChar]) -> String {
        buf.withUnsafeBufferPointer { $0.baseAddress.map { String(cString: $0) } ?? "" }
    }
}
