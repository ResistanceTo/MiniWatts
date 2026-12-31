import Foundation

/// The time integral of a rate that is sampled about once a second and sometimes not at
/// all: watts into watt-hours, amps into amp-hours.
///
/// An interval counts only when it was read at both ends and is no longer than
/// `longestStep`. A gap is left out rather than extrapolated across, and `seconds` says
/// how much was actually watched — so a missing reading shows as missing time and is
/// never taken for zero.
nonisolated struct TrapezoidIntegral: Sendable {
    /// Longest gap between two ticks that still counts as watching continuously.
    static let longestStep: TimeInterval = 10

    /// In units of the rate times hours.
    private(set) var total = 0.0
    private(set) var seconds: TimeInterval = 0
    private var previous: (date: Date, rate: Double)?

    mutating func add(_ rate: Double?, at date: Date) {
        defer { previous = rate.map { (date, $0) } }
        guard let previous, let rate else { return }
        let step = date.timeIntervalSince(previous.date)
        guard step > 0, step <= Self.longestStep else { return }
        total += (previous.rate + rate) / 2 * step / 3600
        seconds += step
    }
}
