import Darwin

/// User-initiated Local Network prompt, independent of the pairing transport.
/// Apple TN3179: connect a UDP socket without sending any datagrams. Neither
/// success nor an errno tells us which permission the user selected.
nonisolated enum LocalNetworkCheck: Equatable, Sendable {
    case noWiFi
    case attempted
    case failed(Int32)

    static func run(wifiIndex: Int?, connect: (sockaddr_in6) -> LocalNetworkCheck = connectUDP) -> Self {
        guard let wifiIndex, let scope = UInt32(exactly: wifiIndex), scope != 0 else {
            return .noWiFi
        }

        // Scope a random link-local destination to Wi-Fi. This also works on
        // a LAN with no default gateway. Port 9 is the discard service.
        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        address.sin6_port = UInt16(9).bigEndian
        address.sin6_scope_id = scope
        withUnsafeMutableBytes(of: &address.sin6_addr) { bytes in
            bytes[0] = 0xfe
            bytes[1] = 0x80
            bytes.storeBytes(of: UInt64.random(in: 1 ... .max), toByteOffset: 8, as: UInt64.self)
        }
        return connect(address)
    }

    private static func connectUDP(_ address: sockaddr_in6) -> Self {
        let fd = Darwin.socket(AF_INET6, SOCK_DGRAM, 0)
        guard fd >= 0 else { return .failed(errno) }
        defer { Darwin.close(fd) }

        return withUnsafePointer(to: address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(address.sin6_len)) == 0 ? .attempted : .failed(errno)
            }
        }
    }
}
