import Foundation
import CoreFoundation

/// Reads user-provided Analytics reports only. No directory scans, stored
/// bookmarks, raw payloads, filenames or device identifiers in the archive.
nonisolated enum AnalyticsLog {
    enum Failure: Error, Hashable {
        case unreadable, tooLarge, noBattery, noDate, otherModel
    }

    static let byteLimit = 128 * 1024 * 1024

    static func read(_ url: URL, filename: String? = nil, model: String) throws -> BatteryDay {
        guard url.isFileURL else { throw Failure.unreadable }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true else { throw Failure.unreadable }
        guard (info.fileSize ?? 0) <= byteLimit else { throw Failure.tooLarge }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return try parse(data, filename: filename ?? url.lastPathComponent, model: model)
    }

    static func parse(_ data: Data, filename: String, model: String) throws -> BatteryDay {
        guard data.count <= byteLimit else { throw Failure.tooLarge }
        var report = Report()
        // Analytics is newline-delimited JSON, including a separate file header.
        // Skip unrelated lines before decoding, but keep looking after a match.
        let fieldMarker = Data("last_value_".utf8)
        let batteryMarker = Data("Battery".utf8)
        var start = data.startIndex
        var line = 0
        // In an array the final object may itself be a valid standalone line.
        // Decode that container as one unit so we don't skip the header.
        let array = data.first { ![9, 10, 13, 32].contains($0) } == 0x5B
        while !array && start < data.endIndex {
            if line.isMultiple(of: 128) { try Task.checkCancellation() }
            let end = data[start...].firstIndex(of: 10) ?? data.endIndex
            let range = start..<end
            if !range.isEmpty, range.count <= 4 * 1024 * 1024,
               line < 8 || data.range(of: fieldMarker, in: range) != nil
                || data.range(of: batteryMarker, in: range) != nil {
                try autoreleasepool {
                    if let record = try? JSONSerialization.jsonObject(with: data[range]) as? [String: Any] {
                        try report.collect(record, model: model)
                    }
                }
            }
            start = end + 1
            line += 1
        }
        // Also accept a single pretty-printed object or array exported via Files.
        if report.values.isEmpty, data.count <= 4 * 1024 * 1024,
           let json = try? JSONSerialization.jsonObject(with: data) {
            if let record = json as? [String: Any] {
                try report.collect(record, model: model)
            } else if let records = json as? [[String: Any]] {
                for (index, record) in records.enumerated() {
                    if index.isMultiple(of: 128) { try Task.checkCancellation() }
                    try report.collect(record, model: model)
                }
            }
        }
        // A temperature, uptime or generic event counter alone can also belong
        // to another subsystem. Require at least one battery-specific signal.
        guard report.values.keys.contains(where: Report.isBatteryField) else { throw Failure.noBattery }
        let fileStamp = stamp(filename.replacingOccurrences(of: "Analytics-", with: "", options: .anchored))
        guard let day = report.header?.day ?? fileStamp?.day else { throw Failure.noDate }
        let time = report.header?.time ?? (fileStamp?.day == day ? fileStamp?.time : nil) ?? 0
        if let start = report.start, let days = daysBetween(start, day), days == 1 {
            return BatteryDay(id: start, time: time + 86_400, values: report.values)
        }
        return BatteryDay(id: day, time: time, values: report.values)
    }

    /// iOS closes a daily report at midnight UTC and dates the file by the local time
    /// of that moment. East of Greenwich that is already the next day, so the readings
    /// belong to the day before the one in the filename. `startTimestamp` names the day
    /// the report opened. A start further back belongs to a report over several days,
    /// which keeps its own date.
    private static func daysBetween(_ start: String, _ end: String) -> Int? {
        guard let from = BatteryDay.date(start), let to = BatteryDay.date(end) else { return nil }
        return Calendar(identifier: .gregorian).dateComponents([.day], from: from, to: to).day
    }

    private typealias Stamp = (day: String, time: Int?)

    private static func stamp(_ text: String) -> Stamp? {
        let day = String(text.prefix(10))
        guard BatteryDay.date(day) != nil else { return nil }
        let suffix = text.dropFirst(10)
        guard let clock = suffix.prefixMatch(of: /[ T-]([0-9]{2}):?([0-9]{2}):?([0-9]{2})/),
              let h = Int(clock.1), h < 24, let m = Int(clock.2), m < 60,
              let s = Int(clock.3), s < 60 else { return (day, nil) }
        return (day, h * 3600 + m * 60 + s)
    }

    private struct Report {
        var header: Stamp?
        /// First day the report covers, from its metadata line.
        var start: String?
        var values: [String: Double] = [:]

        static func isBatteryField(_ name: String) -> Bool {
            switch name {
            case "ChemID", "TotalOperatingTime", "TemperatureSamples", "AverageTemperature",
                 "MaximumTemperature", "MinimumTemperature", "WeekMfd": false
            default: !name.hasPrefix("SafetyEvent")
            }
        }

        mutating func collect(_ record: [String: Any], model: String) throws {
            if header == nil, let timestamp = record["timestamp"] as? String {
                header = stamp(timestamp)
            }
            if start == nil, let opened = record["startTimestamp"] as? String {
                start = stamp(opened)?.day
            }
            // Recognise explicit product identifiers, never infer identity from a
            // serial or device ID. Some reports carry no usable model at all.
            for key in ["product", "modelCode", "deviceModel", "productType", "model"] {
                if let product = record[key] as? String,
                   product.wholeMatch(of: /(?:iPhone|iPad|Watch|iPod)[0-9]+,[0-9]+/) != nil,
                   model != "unknown", product != model {
                    throw Failure.otherModel
                }
            }
            let message = record["message"] as? [String: Any] ?? record
            let prefix = "last_value_"
            var readings: [String: Double] = [:]
            for (field, raw) in message {
                let prefixed = field.hasPrefix(prefix)
                let key = prefixed ? String(field.dropFirst(prefix.count)) : field
                guard let bounds = BatteryDay.ranges[key],
                      let value = Self.numeric(raw, field: key), bounds.contains(value),
                      key.contains("Temperature") || key == "MaximumCapacityPercent" || value.rounded() == value
                else { continue }
                if prefixed || readings[key] == nil { readings[key] = value }
            }
            guard !readings.isEmpty else { return }
            // Filter generic thermal statistics from named, unrelated events.
            if let name = record["name"] as? String, !name.localizedCaseInsensitiveContains("battery"),
               !readings.keys.contains(where: Self.isBatteryField) { return }
            values.merge(readings) { _, latest in latest }
        }

        static func numeric(_ raw: Any, field: String) -> Double? {
            if let number = raw as? NSNumber {
                if CFGetTypeID(number) == CFBooleanGetTypeID(), field != "BatterySerialChanged" { return nil }
                return number.doubleValue
            }
            if let text = raw as? String { return Double(text) }
            return nil
        }
    }
}
