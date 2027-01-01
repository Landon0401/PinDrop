import Foundation
import NetworkExtension

/// Minimal, clean-room IPv4 loopback PacketTunnelProvider.
/// Assigns 10.7.0.2/30 so peer 10.7.0.1 stays on-link, then swaps source
/// and destination IPv4 addresses on incoming packets and writes them back.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let ifaceAddress = "10.7.0.2"
    private let subnetMask = "255.255.255.252" // /30
    private let peerAddress = "10.7.0.1"
    private var running = false

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let iface = (options?["ifaceIP"] as? String)?.split(separator: "/").first.map(String.init) ?? ifaceAddress
        let peer = (options?["peerIP"] as? String)?.split(separator: "/").first.map(String.init) ?? peerAddress

        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: peer)
        settings.mtu = 1500

        let ipv4 = NEIPv4Settings(addresses: [iface], subnetMasks: [subnetMask])
        ipv4.includedRoutes = [NEIPv4Route(destinationAddress: peer, subnetMask: "255.255.255.255")]
        settings.ipv4Settings = ipv4

        setTunnelNetworkSettings(settings) { [weak self] error in
            if let error {
                completionHandler(error)
                return
            }
            self?.running = true
            self?.pumpLoop()
            completionHandler(nil)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        running = false
        completionHandler()
    }

    private func pumpLoop() {
        packetFlow.readPackets { [weak self] packets, protocols in
            guard let self, self.running else { return }
            if !packets.isEmpty {
                var reflected: [Data] = []
                reflected.reserveCapacity(packets.count)
                for var packet in packets {
                    if packet.count >= 20, (packet[0] >> 4) == 4 {
                        packet.withUnsafeMutableBytes { buf in
                            guard let base = buf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                            for i in 0..<4 {
                                let tmp = base[12 + i]
                                base[12 + i] = base[16 + i]
                                base[16 + i] = tmp
                            }
                        }
                    }
                    reflected.append(packet)
                }
                self.packetFlow.writePackets(reflected, withProtocols: protocols)
            }
            self.pumpLoop()
        }
    }
}
