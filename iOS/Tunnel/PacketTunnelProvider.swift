import NetworkExtension

final class PacketTunnelProvider: NEPacketTunnelProvider {
    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        let ip = NEIPv4Settings(addresses: ["10.7.0.2"], subnetMasks: ["255.255.255.255"])
        ip.includedRoutes = [NEIPv4Route(destinationAddress: "10.7.0.1", subnetMask: "255.255.255.255")]
        settings.ipv4Settings = ip
        settings.mtu = 1500
        setTunnelNetworkSettings(settings) { [weak self] error in
            if error == nil { self?.read() }
            completionHandler(error)
        }
    }
    private func read() {
        packetFlow.readPackets { [weak self] packets, _ in
            guard let self else { return }
            let replies = packets.compactMap(reflected)
            if !replies.isEmpty {
                self.packetFlow.writePackets(replies, withProtocols: Array(repeating: NSNumber(value: AF_INET), count: replies.count))
            }
            self.read()
        }
    }
}
