import Foundation

/// One value kept as one JSON file.
///
/// The rule both the charge history and the battery archive follow: a file that is there
/// and cannot be *decoded* is moved aside and never written over, and one that cannot be
/// *read* at all is an error, because it may be fine a moment later — before the first
/// unlock after a restart, for one.
nonisolated struct JSONFile<Value: Codable>: Sendable {
    let url: URL

    enum Contents {
        case missing
        case value(Value)
        /// The file could not be decoded and is now at this address.
        case setAside(URL)
    }

    func read() throws -> Contents {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return .missing
        }
        if let value = try? JSONDecoder().decode(Value.self, from: data) { return .value(value) }
        // Moved, not copied: a copy left the unreadable file where it was, so every
        // launch set aside another one. If the move fails the error is thrown, so that
        // nothing is ever written over the original.
        let stamp = Int(Date.now.timeIntervalSince1970)
        let backup = url.deletingPathExtension().appendingPathExtension("corrupt-\(stamp).json")
        try FileManager.default.moveItem(at: url, to: backup)
        return .setAside(backup)
    }

    func write(_ value: Value) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }

    func remove() throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {}
    }
}
