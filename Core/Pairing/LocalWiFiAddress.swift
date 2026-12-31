import Darwin
import Network

/// Lockdown is only for this device. Pick an IPv4 address assigned to a Wi-Fi interface
/// on the current path. Never use a user-entered host, VPN gateway or DNS lookup.
/// IPv4 only: the route writes it as an IPv4-mapped IPv6 address (`LoopbackTcpProvider` in
/// `loopback.rs`), so on an IPv6-only network there is nothing to return.
nonisolated enum LocalWiFiAddress {
    static func current(on path: NWPath) -> String? {
        let names = Set(path.availableInterfaces.filter { $0.type == .wifi }.map(\.name))
        guard !names.isEmpty else { return nil }
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return nil }
        defer { freeifaddrs(first) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let node = cursor {
            let interface = node.pointee
            cursor = interface.ifa_next
            guard interface.ifa_flags & UInt32(IFF_UP) != 0,
                  names.contains(String(cString: interface.ifa_name)),
                  let address = interface.ifa_addr else { continue }
            guard Int32(address.pointee.sa_family) == AF_INET else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer,
                              socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            return buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        }
        return nil
    }
}
