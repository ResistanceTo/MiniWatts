import Foundation

/// Notices a charger coming or going, and dates it for the paired readings.
nonisolated struct PlugWatch: Sendable {
    /// The earliest the charger can have last come or gone: the last look that still saw it
    /// as it was before. What the gauge sampled before this may describe the old state.
    ///
    /// Not the look that found out. After a suspension that is the moment of waking, and a
    /// reading taken in between, which is perfectly good, would be turned down as too old.
    private(set) var changedAt: Date?

    private var last: (date: Date, isConnected: Bool)?

    /// Returns whether the charger came or went since the last look.
    mutating func add(isConnected: Bool, at date: Date) -> Bool {
        defer { last = (date, isConnected) }
        // The clock was set back. Every reading would be older than this until it caught up.
        if let changedAt, changedAt > date { self.changedAt = nil }
        guard let last, last.isConnected != isConnected else { return false }
        changedAt = min(last.date, date)
        return true
    }
}
