// Offline Swift → C → Rust tests of importing a pairing file. Synthetic records only, never a
// device and never the network. A program of its own and not part of MiniWattsTests, because
// it links the host build of the Rust library, which the Xcode target never needs:
//
// cargo build --manifest-path RemoteBattery/Cargo.toml --locked --lib
// xcrun swiftc -swift-version 6 -default-isolation MainActor -D PAIRED_BATTERY -I RemoteBattery/include -L RemoteBattery/target/debug Core/Pairing/*.swift Shared/Support/RawProperties.swift Shared/Sensors/PairedReading.swift RemoteBattery/swift-tests/PairingImportTests.swift -o /tmp/test-pairing && /tmp/test-pairing
import Foundation

@main
struct PairingImportTests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try importsReplaceOnlyWithValidRecords(in: root)
        try brokenRecordsFailBeforeConnecting()
        print("Pairing file imports OK")
    }

    // The parser accepts an encoded certificate. Authentication is a separate step.
    private static let blob = Data([1, 2, 3])
    private static let lockdown: [String: Any] = [
        "HostID": "test-host", "SystemBUID": "test-buid", "WiFiMACAddress": "",
        "DeviceCertificate": blob, "HostPrivateKey": blob, "HostCertificate": blob,
        "RootPrivateKey": blob, "RootCertificate": blob,
    ]
    private static let remote: [String: Any] = [
        "identifier": "test", "public_key": Data(repeating: 0, count: 32),
        "private_key": Data(repeating: 1, count: 32),
    ]

    private static func encoded(_ record: [String: Any], _ format: PropertyListSerialization.PropertyListFormat) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: record, format: format, options: 0)
    }

    /// Both kinds are recognised in both encodings, and nothing that is not a complete record
    /// of one kind takes the place of a saved one.
    private static func importsReplaceOnlyWithValidRecords(in root: URL) throws {
        let source = root.appendingPathComponent("test.mobiledevicepairing")
        let target = root.appendingPathComponent("RemotePairing/pairing.plist")
        func replace(_ data: Data) throws {
            try data.write(to: source)
            try BatteryPairingFile(reading: source).save(to: target)
        }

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

        do {
            _ = try BatteryPairingFile(reading: root.appendingPathComponent("absent.plist"))
            preconditionFailure("A file that is not there was read")
        } catch BatteryPairingFile.FileError.unreadable {}
    }

    /// The record is parsed before anything is dialled, so this stays offline. It is the one
    /// way across the C interface that ends in an error message.
    private static func brokenRecordsFailBeforeConnecting() throws {
        for (address, pairing) in [("127.0.0.1", blob), ("127.0.0.1", Data())] {
            do {
                _ = try PairedBatterySession(address: address, pairing: pairing)
                preconditionFailure("A broken record opened a session")
            } catch {
                precondition(!error.message.isEmpty)
                precondition(!error.isDenied)
            }
        }
    }
}
