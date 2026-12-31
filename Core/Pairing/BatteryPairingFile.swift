import Foundation

/// A pairing record exported by idevice_pair. It is a credential for this device: checked
/// before it is stored and again when it is loaded, kept out of backups, protected until
/// the first unlock, and never logged or shown.
nonisolated struct BatteryPairingFile: Sendable {
    enum Kind: String, Sendable {
        case remote = "Remote Pairing"
        case lockdown = "Lockdown"
    }

    enum FileError: LocalizedError {
        case invalid, unreadable, deviceRequired

        var errorDescription: String? {
            switch self {
            case .invalid:
                String(localized: "Choose a complete Lockdown or Remote Pairing file exported by idevice_pair.")
            case .unreadable:
                String(localized: "Cannot read the pairing file. Unlock the device and check that the file is available.")
            case .deviceRequired:
                String(localized: "Paired battery readings require a physical device.")
            }
        }
    }

    let kind: Kind
    let data: Data

    private static let byteLimit = 256 * 1024

    /// Where the one imported record is kept.
    static var storedURL: URL { URL.applicationSupportDirectory.appending(path: "RemotePairing/pairing.plist") }
    static var isStored: Bool { FileManager.default.fileExists(atPath: storedURL.path) }

    init(reading url: URL) throws {
        guard PairedBatterySession.isSupported else { throw FileError.deviceRequired }
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            data = try handle.read(upToCount: Self.byteLimit + 1) ?? Data()
        } catch {
            throw FileError.unreadable
        }
        guard !data.isEmpty, data.count <= Self.byteLimit,
              let kind = PairedBatterySession.pairingKind(of: data) else { throw FileError.invalid }
        self.kind = kind
    }

    /// The directory is excluded from backups first, so the record stays excluded across
    /// atomic replacements.
    func save(to target: URL = Self.storedURL) throws {
        var directory = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func removeStored() throws {
        if isStored { try FileManager.default.removeItem(at: storedURL) }
    }
}
