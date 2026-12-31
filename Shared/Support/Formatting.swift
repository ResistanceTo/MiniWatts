import Foundation

/// The one place a measurement is turned into text. Numbers follow the region's decimal
/// separator. A value that is nil is written as `placeholder`: a missing reading shows as
/// a dash, never as 0.
///
/// Raw data and the text it copies do not go through here. They keep a point everywhere,
/// so that dumps from different regions can be compared: see `SensorReading.formatted`.
nonisolated enum Formatting {
    static let placeholder = "—"

    static func number(_ value: Double?, decimals: Int) -> String {
        value.map { $0.formatted(.number.precision(.fractionLength(decimals)).grouping(.never)) } ?? placeholder
    }

    static func number(_ value: Int?) -> String {
        value.map { $0.formatted(.number.grouping(.never)) } ?? placeholder
    }

    /// With a point in every region, for text that is compared between them.
    static func posix(_ value: Double, decimals: Int) -> String { String(format: "%.\(decimals)f", value) }

    /// The number with its unit, or the bare dash when there is no number.
    static func quantity(_ value: Double?, decimals: Int, _ unit: String) -> String {
        value == nil ? placeholder : "\(number(value, decimals: decimals)) \(unit)"
    }

    /// Two decimals under ten watts, one above.
    static func watts(_ value: Double?) -> String {
        number(value, decimals: abs(value ?? 0) < 10 ? 2 : 1)
    }

    static func wattHours(_ value: Double?) -> String {
        quantity(value, decimals: (value ?? 0) < 1 ? 3 : 2, "Wh")
    }

    static func percent(_ value: Double?) -> String {
        value == nil ? placeholder : "\(number(value, decimals: 0))%"
    }

    /// "1h 04m", "4m 12s", "38s"
    static func duration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return placeholder }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 { return String(format: "%dh %02dm", hours, minutes) }
        if minutes > 0 { return String(format: "%dm %02ds", minutes, secs) }
        return "\(secs)s"
    }

    /// Time still to go: "38m", "1h 38m", in the locale's own words for hours and minutes.
    /// Never under a minute: a countdown to "0m" reads as already there.
    static func countdown(_ seconds: TimeInterval) -> String {
        Duration.seconds(max((seconds / 60).rounded(), 1) * 60)
            .formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    static func timestamp(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    static func clock(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute().second())
    }
}
