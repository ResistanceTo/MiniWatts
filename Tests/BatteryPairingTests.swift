// Offline Swift → C → Rust import tests. Uses synthetic fields, never a device or network.
// cargo build --manifest-path RemoteBattery/Cargo.toml --locked --lib
// xcrun swiftc -swift-version 6 -default-isolation MainActor -I RemoteBattery/include -L RemoteBattery/target/debug MiniWatts/Core/Sensors/{BatteryPairingFile,LocalNetworkCheck,LocalWiFiAddress,RemoteBattery}.swift Tests/BatteryPairingTests.swift -o /tmp/test-pairing && /tmp/test-pairing
import Foundation
import Darwin

@main
struct BatteryPairingTests {
    static func main() throws {
        let blocked = RemoteBattery.Status.denied("Lockdown TCP")
        precondition(blocked.pausesRetries && blocked.failureDetail == "Lockdown TCP")
        let transient = RemoteBattery.Status.failed("connection reset")
        precondition(!transient.pausesRetries && transient.failureDetail == "connection reset")
        precondition(!RemoteBattery.Status.connecting.pausesRetries)
        precondition(RemoteBattery.Status.ok.failureDetail == nil)

        for index: Int? in [nil, 0, -1, Int.max] {
            let result = LocalNetworkCheck.run(wifiIndex: index) { _ in
                preconditionFailure("A missing Wi-Fi interface must skip the socket")
            }
            precondition(result == .noWiFi)
        }
        for outcome in [LocalNetworkCheck.attempted, .failed(EPERM), .failed(ENETUNREACH)] {
            var calls = 0
            let result = LocalNetworkCheck.run(wifiIndex: 7) { address in
                calls += 1
                precondition(address.sin6_family == AF_INET6)
                precondition(address.sin6_len == MemoryLayout<sockaddr_in6>.size)
                precondition(address.sin6_scope_id == 7 && address.sin6_port == UInt16(9).bigEndian)
                let bytes = withUnsafeBytes(of: address.sin6_addr) { Array($0) }
                precondition(bytes.prefix(8) == [0xfe, 0x80, 0, 0, 0, 0, 0, 0])
                precondition(bytes.suffix(8).contains { $0 != 0 })
                return outcome
            }
            precondition(calls == 1 && result == outcome)
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("test.mobiledevicepairing")
        let target = root.appendingPathComponent("RemotePairing/pairing.plist")

        func encoded(_ record: [String: Any], _ format: PropertyListSerialization.PropertyListFormat) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: record, format: format, options: 0)
        }
        func replace(_ data: Data) throws {
            try data.write(to: source)
            try BatteryPairingFile(reading: source).save(to: target)
        }

        // The parser accepts an encoded certificate. Authentication is a separate step.
        let blob = Data([1, 2, 3])
        let lockdown: [String: Any] = [
            "HostID": "test-host", "SystemBUID": "test-buid", "WiFiMACAddress": "",
            "DeviceCertificate": blob, "HostPrivateKey": blob, "HostCertificate": blob,
            "RootPrivateKey": blob, "RootCertificate": blob
        ]
        let remote: [String: Any] = [
            "identifier": "test", "public_key": Data(repeating: 0, count: 32),
            "private_key": Data(repeating: 1, count: 32)
        ]

        for format in [PropertyListSerialization.PropertyListFormat.xml, .binary] {
            try replace(encoded(remote, format))
            let rp = try BatteryPairingFile(reading: target)
            precondition(rp.kind == .remote)
            try replace(encoded(lockdown, format))
            let classic = try BatteryPairingFile(reading: target)
            precondition(classic.kind == .lockdown)
            var incomplete = lockdown
            incomplete.removeValue(forKey: "HostPrivateKey")
            var truncated = remote
            truncated["public_key"] = blob
            for invalid in try [Data(), blob, Data(repeating: 1, count: 262_145),
                                encoded(incomplete, format), encoded(truncated, format),
                                encoded(remote.merging(lockdown) { a, _ in a }, format)] {
                do {
                    try replace(invalid)
                    preconditionFailure("An invalid file replaced a saved pairing")
                } catch BatteryPairingFile.FileError.invalid {}
                let saved = try Data(contentsOf: target)
                precondition(saved == classic.data)
            }
        }
        print("Pairing file imports OK")
    }
}
