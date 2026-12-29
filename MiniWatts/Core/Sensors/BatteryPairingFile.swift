import Foundation
#if !targetEnvironment(simulator)
import MiniWattsRP
#endif

/// A user-selected idevice_pair export. Keep only the format in UI state.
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

    init(reading url: URL) throws {
        #if targetEnvironment(simulator)
        throw FileError.deviceRequired
        #else
        let limit = 256 * 1024
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            data = try handle.read(upToCount: limit + 1) ?? Data()
        } catch {
            throw FileError.unreadable
        }
        guard !data.isEmpty, data.count <= limit else { throw FileError.invalid }
        let format = data.withUnsafeBytes { bytes in
            mwrp_pairing_kind(bytes.bindMemory(to: UInt8.self).baseAddress!, bytes.count)
        }
        switch format {
        case MWRP_PAIRING_REMOTE: kind = .remote
        case MWRP_PAIRING_LOCKDOWN: kind = .lockdown
        default: throw FileError.invalid
        }
        #endif
    }

    /// Validate before replacing a working pairing. Exclude the directory first so
    /// the record remains excluded across atomic replacements.
    func save(to target: URL) throws {
        var directory = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
