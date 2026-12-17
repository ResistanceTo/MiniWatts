import Foundation

nonisolated struct BatteryLogInput: Sendable {
    let read: @Sendable (_ model: String) throws -> BatteryDay

    static func file(_ url: URL, openedInApp: Bool = false) -> Self {
        Self { model in
            // Some Open In providers send a private Inbox copy even with
            // open-in-place enabled. Never remove a picker or provider original.
            defer {
                if openedInApp, url.isFileURL,
                   url.deletingLastPathComponent().standardizedFileURL.path ==
                   URL.documentsDirectory.appending(path: "Inbox").standardizedFileURL.path {
                    try? FileManager.default.removeItem(at: url)
                }
            }
            return try AnalyticsLog.read(url, model: model)
        }
    }
}

nonisolated struct ImportSummary: Sendable, Equatable {
    var added = 0
    var updated = 0
    var unchanged = 0
    var failures: [AnalyticsLog.Failure: Int] = [:]
    var importedDay: String?
    var skipped: Int { failures.values.reduce(0, +) }

    var message: String {
        String(localized: "Added \(added) · Updated \(updated) · Unchanged \(unchanged) · Skipped \(skipped)")
    }

    var reasons: [String] {
        var notes: [String] = []
        if failures[.noBattery] != nil { notes.append(String(localized: "No supported battery fields.")) }
        if failures[.noDate] != nil { notes.append(String(localized: "No report date in the header or filename.")) }
        if failures[.otherModel] != nil { notes.append(String(localized: "The report is for a different model.")) }
        if failures[.tooLarge] != nil { notes.append(String(localized: "File exceeds 128 MB.")) }
        if failures[.unreadable] != nil { notes.append(String(localized: "Could not read a file. Save it to Files and try again.")) }
        return notes
    }
}

/// One writer for Files, Open In and Shortcuts. Each operation reads, merges
/// and atomically commits before yielding. No raw log data survives this call.
actor BatteryArchiveStore {
    struct Snapshot: Sendable {
        let revision: Int
        let days: [BatteryDay]
        /// True once, after an archive that could not be decoded was moved aside.
        var replacedUnreadable = false
    }

    private let url: URL
    private let model: String
    private var revision = 0
    private var cached: [String: BatteryDay]?
    private var replacedUnreadable = false

    init(url: URL = URL.applicationSupportDirectory.appending(path: "battery-archive.json"), model: String) {
        self.url = url
        self.model = model
    }

    private func records() throws -> [String: BatteryDay] {
        if let cached { return cached }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return [:]
        }
        // Only a file that was read and cannot be decoded is set aside. One that could
        // not be read at all may be fine a moment later, so that error is passed on.
        guard let saved = try? JSONDecoder().decode([String: BatteryDay].self, from: data) else {
            try setAside()
            return [:]
        }
        var records: [String: BatteryDay] = [:]
        for (key, day) in saved { records[key] = day.validated(as: key) }
        cached = records
        return records
    }

    /// Moves an undecodable archive out of the way, as `SessionStore` does with the
    /// charge history. Left in place it made every later import fail, with no way to
    /// clear it from the app. If the move fails the error is thrown, so that nothing
    /// is ever written over the original.
    private func setAside() throws {
        let stamp = Int(Date.now.timeIntervalSince1970)
        let backup = url.deletingPathExtension().appendingPathExtension("corrupt-\(stamp).json")
        try FileManager.default.moveItem(at: url, to: backup)
        replacedUnreadable = true
    }

    func load() throws -> Snapshot {
        let days = try records().values.sorted { $0.id > $1.id }
        defer { replacedUnreadable = false }
        return Snapshot(revision: revision, days: days, replacedUnreadable: replacedUnreadable)
    }

    private func save(_ records: [String: BatteryDay]) throws -> Snapshot {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(records).write(to: url, options: .atomic)
        revision += 1
        cached = records
        return try load()
    }

    func ingest(_ inputs: [BatteryLogInput]) throws -> (Snapshot, ImportSummary) {
        let original = try records()
        var days = original
        var result = ImportSummary()
        var touched = Set<String>()
        for input in inputs {
            try Task.checkCancellation()
            do {
                let day = try autoreleasepool { try input.read(model) }
                days[day.id] = days[day.id]?.merging(day) ?? day
                touched.insert(day.id)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                result.failures[error as? AnalyticsLog.Failure ?? .unreadable, default: 0] += 1
            }
        }
        result.importedDay = touched.max()
        for key in touched {
            if original[key] == nil {
                result.added += 1
            } else if days[key]?.values != original[key]?.values {
                result.updated += 1
            }
        }
        result.unchanged = inputs.count - result.skipped - result.added - result.updated
        return (try days == original ? load() : save(days), result)
    }

    func remove(_ day: String?) throws -> Snapshot {
        guard let day else { return try save([:]) }
        var days = try records()
        days.removeValue(forKey: day)
        return try save(days)
    }
}
