import Foundation
#if PAIRED_BATTERY
import MiniWattsRP
#endif

/// Why the paired reader could not do something, in the library's own words.
nonisolated struct PairedBatteryError: Error, Hashable {
    let message: String
    /// iOS itself refused the connection. Trying again by itself will not help.
    var isDenied = false
}

/// One connection to this device's `diagnostics_relay`, and the only file that knows the
/// C interface of the Rust library in `RemoteBattery/`.
///
/// The library is built for a device. `PAIRED_BATTERY` is set in the project for that SDK
/// alone, so a simulator build and the macOS tests get the refusals at the bottom.
///
/// Every call blocks. A session belongs to the thread that opened it: it is opened, read
/// and released there.
nonisolated final class PairedBatterySession {
    #if PAIRED_BATTERY
    static let isSupported = true

    private let handle: OpaquePointer

    /// For Lockdown `address` is the device's own IPv4 address; for Remote Pairing it is
    /// "host:port".
    init(address: String, pairing: Data) throws(PairedBatteryError) {
        var error: UnsafeMutablePointer<CChar>?
        var denied: Int32 = 0
        let opened = pairing.withUnsafeBytes { bytes -> OpaquePointer? in
            guard let base = bytes.bindMemory(to: UInt8.self).baseAddress else { return nil }
            return mwrp_session_connect(address, base, bytes.count, &denied, &error)
        }
        guard let opened else { throw PairedBatteryError(message: Self.take(error), isDenied: denied != 0) }
        handle = opened
    }

    deinit { mwrp_session_close(handle) }

    func readRegistry() throws(PairedBatteryError) -> RawProperties {
        var bytes: UnsafeMutablePointer<UInt8>?
        var length = 0
        var error: UnsafeMutablePointer<CChar>?
        guard mwrp_session_read(handle, &bytes, &length, &error) == 0, let bytes else {
            throw PairedBatteryError(message: Self.take(error))
        }
        defer { mwrp_free_bytes(bytes, length) }
        guard let registry = try? PropertyListSerialization.propertyList(from: Data(bytes: bytes, count: length),
                                                                         format: nil) as? [String: Any] else {
            throw PairedBatteryError(message: "IORegistry reply was not a dictionary")
        }
        return RawProperties(registry)
    }

    /// Finds the Remote Pairing listener: `preferredPort` through each host first, which
    /// takes milliseconds, then, if `scan` allows it, every local port that is listening.
    static func discover(hosts: [String], preferredPort: UInt16?, scan: Bool) throws(PairedBatteryError) -> RemoteEndpoint {
        var error: UnsafeMutablePointer<CChar>?
        guard let found = mwrp_discover(hosts.joined(separator: ","), preferredPort ?? 0, scan ? 1 : 0, &error) else {
            throw PairedBatteryError(message: take(error))
        }
        defer { mwrp_free_string(found) }
        guard let endpoint = RemoteEndpoint(parsing: String(cString: found)) else {
            throw PairedBatteryError(message: "Discovery returned no usable endpoint")
        }
        return endpoint
    }

    /// The kind of a pairing record, checked offline, or nil when it is not a complete one.
    static func pairingKind(of data: Data) -> BatteryPairingFile.Kind? {
        let kind = data.withUnsafeBytes { bytes -> Int32 in
            guard let base = bytes.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return mwrp_pairing_kind(base, bytes.count)
        }
        switch kind {
        case MWRP_PAIRING_REMOTE: return .remote
        case MWRP_PAIRING_LOCKDOWN: return .lockdown
        default: return nil
        }
    }

    private static func take(_ error: UnsafeMutablePointer<CChar>?) -> String {
        guard let error else { return "unknown error" }
        defer { mwrp_free_string(error) }
        return String(cString: error)
    }
    #else
    static let isSupported = false

    private static let unsupported = PairedBatteryError(message: "Paired battery readings require a physical device")

    init(address: String, pairing: Data) throws(PairedBatteryError) { throw Self.unsupported }
    func readRegistry() throws(PairedBatteryError) -> RawProperties { throw Self.unsupported }
    static func discover(hosts: [String], preferredPort: UInt16?, scan: Bool) throws(PairedBatteryError) -> RemoteEndpoint {
        throw unsupported
    }
    static func pairingKind(of data: Data) -> BatteryPairingFile.Kind? { nil }
    #endif
}
