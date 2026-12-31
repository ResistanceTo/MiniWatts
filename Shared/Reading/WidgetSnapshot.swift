import Foundation

/// What the app leaves behind for the widget extension, in the App Group container.
///
/// This is the fallback, not the main source. The extension reads the sensors
/// itself at every refresh; this file only supplies what a single refresh cannot
/// know — the last finished charge — and a last reading for when the extension's
/// own read comes back empty.
///
/// The container may not exist at all. An App Group entitlement survives a signed
/// build from Xcode, but re-signing tools vary in whether they carry it over, so on
/// a sideloaded copy `containerURL` can be nil. Every caller treats that as normal.
nonisolated struct WidgetSnapshot: Codable, Hashable, Sendable {
    /// A finished charge, reduced to what fits on a widget.
    struct Session: Codable, Hashable, Sendable {
        var startPercent: Int
        var endPercent: Int
        /// Nil when the cell side was never measured.
        var storedWattHours: Double?
        var efficiencyPercent: Double?
    }

    var reading: ChargeReading
    var lastSession: Session?

    static let groupIdentifier = "group.org.zhaohe.MiniWatts"
    private static let filename = "widget-snapshot.json"

    private static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier)?
            .appendingPathComponent(filename)
    }

    static func load() -> WidgetSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    /// Returns false when there is no container to write into.
    @discardableResult
    func save() -> Bool {
        guard let url = Self.fileURL, let data = try? JSONEncoder().encode(self) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }
}
