import NetworkExtension

/// Manages PinDrop's optional built-in local loopback VPN (`TunnelProv`).
/// Free Apple personal team certs lack the `packet-tunnel-provider` entitlement,
/// so `LocationSimulator.useExternalVPN` defaults to `true` (LocalDevVPN / StosVPN).
@MainActor
final class VPNManager: ObservableObject {
    enum State: Equatable {
        case off
        case starting
        case on
        case error(String)

        var isError: Bool {
            if case .error = self { return true }
            return false
        }

        var text: String {
            switch self {
            case .off: return "Off"
            case .starting: return "Connecting…"
            case .on: return "On"
            case .error(let msg): return "Error: \(msg)"
            }
        }
    }

    @Published private(set) var state: State = .off
    var onChange: ((State) -> Void)?

    private var manager: NETunnelProviderManager?
    private var observer: NSObjectProtocol?
    private var generation = 0

    static let ifaceIP = "10.7.0.2/30"

    private var tunnelBundleID: String {
        (Bundle.main.bundleIdentifier ?? "com.pindrop.app") + ".TunnelProv"
    }

    private var peerIP: String {
        let raw = (UserDefaults.standard.string(forKey: "loopbackIP") ?? "").trimmingCharacters(in: .whitespaces)
        return raw.isEmpty ? "10.7.0.1" : raw
    }

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: .NEVPNStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let conn = note.object as? NEVPNConnection else { return }
            Task { @MainActor in
                guard let self, let manager = self.manager, conn === manager.connection else { return }
                self.refresh()
            }
        }
        Task { await loadExisting() }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func setState(_ new: State) {
        guard state != new else { return }
        state = new
        onChange?(new)
    }

    private func loadExisting() async {
        guard let all = try? await NETunnelProviderManager.loadAllFromPreferences() else { return }
        manager = all.first {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == tunnelBundleID
        }
        refresh()
    }

    private func refresh() {
        guard let status = manager?.connection.status else {
            if state != .starting { setState(.off) }
            return
        }
        switch status {
        case .connected: setState(.on)
        case .connecting, .reasserting: setState(.starting)
        case .disconnected, .invalid, .disconnecting:
            if state != .starting { setState(.off) }
        @unknown default:
            if state != .starting { setState(.off) }
        }
    }

    func start() {
        guard state != .on, state != .starting else { return }
        generation += 1
        let run = generation
        setState(.starting)
        Task { await startInternal(run) }
    }

    private func startInternal(_ run: Int) async {
        do {
            let mgr = try await findOrCreate()
            guard run == generation else { return }
            self.manager = mgr

            mgr.localizedDescription = "PinDrop Loopback VPN"
            mgr.isEnabled = true
            if let proto = mgr.protocolConfiguration as? NETunnelProviderProtocol {
                proto.serverAddress = "PinDrop loopback"
                proto.providerConfiguration = ["ifaceIP": Self.ifaceIP, "peerIP": peerIP]
                mgr.protocolConfiguration = proto
            }

            let rule = NEOnDemandRuleEvaluateConnection()
            rule.interfaceTypeMatch = .any
            rule.connectionRules = [
                NEEvaluateConnectionRule(matchDomains: [Self.ifaceIP, peerIP], andAction: .connectIfNeeded)
            ]
            mgr.onDemandRules = [rule]
            mgr.isOnDemandEnabled = true

            try await mgr.saveToPreferences()
            guard run == generation else { return }
            try await mgr.loadFromPreferences()
            guard run == generation else { return }

            let status = mgr.connection.status
            if status != .connected && status != .connecting && status != .reasserting {
                try mgr.connection.startVPNTunnel(options: [
                    "ifaceIP": Self.ifaceIP as NSString,
                    "peerIP": peerIP as NSString
                ])
            }
            refresh()
            startWatchdog(run)
        } catch {
            guard run == generation else { return }
            setState(.error(error.localizedDescription))
        }
    }

    private func findOrCreate() async throws -> NETunnelProviderManager {
        let all = try await NETunnelProviderManager.loadAllFromPreferences()
        if let existing = all.first(where: {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == tunnelBundleID
        }) {
            return existing
        }
        let mgr = NETunnelProviderManager()
        mgr.localizedDescription = "PinDrop Loopback VPN"
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = tunnelBundleID
        proto.serverAddress = "PinDrop loopback"
        proto.providerConfiguration = ["ifaceIP": Self.ifaceIP, "peerIP": peerIP]
        mgr.protocolConfiguration = proto
        mgr.isEnabled = true
        return mgr
    }

    private func startWatchdog(_ run: Int) {
        Task {
            try? await Task.sleep(for: .seconds(12))
            guard run == generation, state == .starting else { return }
            setState(.error("The built-in VPN did not connect. Enable External VPN if using a free cert."))
        }
    }

    func stop() {
        generation += 1
        manager?.connection.stopVPNTunnel()
        setState(.off)
    }
}
