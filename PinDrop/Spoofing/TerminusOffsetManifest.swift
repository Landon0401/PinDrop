import Foundation

// MARK: - offsets.json (hosted in the repo, fetched over the air)

/// Top-level offsets.json. Served raw from the repo so newly ported device
/// profiles land without re-shipping a new .ipa.
struct TerminusOffsetManifest: Codable {
    /// Must equal `TerminusOffsetManifestStore.supportedManifestVersion`.
    let manifestVersion: Int
    /// Human-readable coverage window, e.g. ">=27.0 <27.3".
    let terminusRange: String
    /// ISO date the manifest was last updated.
    let updatedAt: String
    let entries: [TerminusDeviceEntry]
}

/// One device profile: an (machine, iOS versions) pair with its offsets.
struct TerminusDeviceEntry: Codable {
    /// hw.machine identifier, e.g. "iPhone18,3".
    let machine: String
    let marketingName: String?
    let chip: String?                    // e.g. "A19"
    /// "major.minor" strings matched against kern.osproductversion, e.g. ["27.2"].
    /// One entry covers every 27.2.x build.
    let osVersions: [String]
    /// Optional exact builds (kern.osversion, e.g. "24C65") the offsets
    /// were verified against. Empty/absent = applies to the whole minor.
    let verifiedBuilds: [String]?
    let offsets: TerminusKernelOffsets
    let notes: String?
}

/// The offset set handed to terminus_bridge. Keep in sync with
/// terminus_kernel_offsets_t in terminus_bridge.h.
struct TerminusKernelOffsets: Codable {
    let allprocOff: HexOffset
    let pidOff: HexOffset
    let ucredOff: HexOffset
    let ofilesOff: HexOffset

    var cStruct: terminus_kernel_offsets_t {
        terminus_kernel_offsets_t(
            allproc_off: allprocOff.value,
            pid_off: pidOff.value,
            ucred_off: ucredOff.value,
            ofiles_off: ofilesOff.value
        )
    }
}

/// A UInt64 that decodes from "0x…" strings (kernel offsets are written in
/// hex by convention) or plain integers.
struct HexOffset: Codable, Equatable {
    let value: UInt64

    init(_ value: UInt64) { self.value = value }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) {
            let digits = (s.hasPrefix("0x") || s.hasPrefix("0X")) ? String(s.dropFirst(2)) : s
            guard let v = UInt64(digits, radix: 16) else {
                throw DecodingError.dataCorrupted(
                    .init(codingPath: decoder.codingPath, debugDescription: "Bad hex offset: \(s)")
                )
            }
            value = v
        } else if let n = try? c.decode(UInt64.self) {
            value = n
        } else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath,
                      debugDescription: "Offset is neither a hex string nor an integer.")
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode("0x" + String(value, radix: 16).uppercased())
    }
}

// MARK: - Matching

enum TerminusOffsetsMatcher {
    /// Picks the entry for this device: an exact verified build wins;
    /// otherwise the first entry covering the device's major.minor.
    /// nil = gate the Terminus toggle off.
    static func entry(for machine: String,
                      productVersion: String,
                      build: String,
                      in manifest: TerminusOffsetManifest) -> TerminusDeviceEntry? {
        let minor = productVersion
            .split(separator: ".")
            .prefix(2)
            .map { String($0) }
            .joined(separator: ".")

        let candidates = manifest.entries.filter { $0.machine == machine }
        guard !candidates.isEmpty else { return nil }

        // 1. Exact build pin wins.
        if let exact = candidates.first(where: { $0.verifiedBuilds?.contains(build) ?? false }) {
            return exact
        }
        // 2. Otherwise, the first entry whose os_versions cover this major.minor.
        return candidates.first { $0.osVersions.contains(minor) }
    }
}

// MARK: - Loading

enum TerminusOffsetManifestStore {
    /// Schema version this app understands. Manifests with any other version
    /// are ignored (older schema and unknown future schema both fail closed).
    static let supportedManifestVersion = 1

    /// Raw URL of offsets.json in the repo. Kept on main so the app always
    /// fetches the newest manifest; pin the branch if you'd rather freeze it.
    static let remoteURL = URL(string: "https://raw.githubusercontent.com/Landon0401/PinDrop/main/offsets.json")!

    /// Remote manifest first, bundled copy as offline fallback.
    static func loadCurrent() async -> TerminusOffsetManifest? {
        if let (data, _) = try? await URLSession.shared.data(from: remoteURL),
           let manifest = decode(manifest: data) {
            return manifest
        }
        if let url = Bundle.main.url(forResource: "offsets", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            return decode(manifest: data)
        }
        return nil
    }

    private static func decode(manifest data: Data) -> TerminusOffsetManifest? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let manifest = try? decoder.decode(TerminusOffsetManifest.self, from: data),
              manifest.manifestVersion == supportedManifestVersion else {
            return nil
        }
        return manifest
    }
}
