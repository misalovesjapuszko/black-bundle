//
//  PacketTunnelProvider.swift
//  Black Bundle Tunnel
//
//  Local loopback packet tunnel. Based on StosVPN by the SideStore Team
//  (https://github.com/SideStore/StosVPN), MIT licensed.
//  It maps traffic aimed at 10.7.0.1 back onto the device so IDeviceKit can
//  reach the device's own lockdown/installation service without Wi-Fi or an
//  external VPN app.
//

import Darwin
import Foundation
import NetworkExtension

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let tunnelDeviceIP = "10.7.0.0"
    private let tunnelFakeIP = "10.7.0.1"
    private let tunnelSubnetMask = "255.255.255.0"

    private var deviceIPValue: UInt32 = 0
    private var fakeIPValue: UInt32 = 0

    override func startTunnel(
        options: [String: NSObject]?,
        completionHandler: @escaping (Error?) -> Void
    ) {
        deviceIPValue = Self.ipToUInt32(tunnelDeviceIP)
        fakeIPValue = Self.ipToUInt32(tunnelFakeIP)

        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: tunnelDeviceIP)
        let ipv4 = NEIPv4Settings(
            addresses: [tunnelDeviceIP],
            subnetMasks: [tunnelSubnetMask]
        )
        ipv4.includedRoutes = [
            NEIPv4Route(destinationAddress: tunnelDeviceIP, subnetMask: tunnelSubnetMask)
        ]
        ipv4.excludedRoutes = [.default()]
        settings.ipv4Settings = ipv4

        setTunnelNetworkSettings(settings) { [weak self] error in
            guard let self else {
                completionHandler(error)
                return
            }
            guard error == nil else {
                completionHandler(error)
                return
            }
            self.readPackets()
            completionHandler(nil)
        }
    }

    private func readPackets() {
        packetFlow.readPackets { [weak self] packets, protocols in
            guard let self else { return }

            let fakeIP = self.fakeIPValue
            let deviceIP = self.deviceIPValue
            var modified = packets

            for index in modified.indices where protocols[index].int32Value == AF_INET && modified[index].count >= 20 {
                modified[index].withUnsafeMutableBytes { bytes in
                    guard let base = bytes.baseAddress?.assumingMemoryBound(to: UInt32.self) else {
                        return
                    }
                    let source = UInt32(bigEndian: base[3])
                    let destination = UInt32(bigEndian: base[4])
                    if source == deviceIP {
                        base[3] = fakeIP.bigEndian
                    }
                    if destination == fakeIP {
                        base[4] = deviceIP.bigEndian
                    }
                }
            }

            self.packetFlow.writePackets(modified, withProtocols: protocols)
            self.readPackets()
        }
    }

    private static func ipToUInt32(_ value: String) -> UInt32 {
        let parts = value.split(separator: ".")
        guard parts.count == 4,
              let first = UInt32(parts[0]),
              let second = UInt32(parts[1]),
              let third = UInt32(parts[2]),
              let fourth = UInt32(parts[3]) else {
            return 0
        }
        return (first << 24) | (second << 16) | (third << 8) | fourth
    }
}
