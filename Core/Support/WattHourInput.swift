import Foundation

/// A pack energy as someone types or pastes it.
nonisolated enum WattHourInput {
    /// Nil for anything that is not a pack energy, so that the stored value stays.
    ///
    /// The decimal pad types the region's own separator; a figure pasted from a spec page
    /// has a point, and in a region that writes a comma the point groups thousands. Read
    /// by the region alone, "36.59" became 3,659 in Germany and was then cut to 100 Wh.
    /// One separator followed by one or two digits is a decimal separator either way.
    static func parse(_ text: String, locale: Locale = .current) -> Double? {
        let text = text.trimmingCharacters(in: .whitespaces)
        let parts = text.split(omittingEmptySubsequences: false) { $0 == "." || $0 == "," }
        // Two of them group thousands, which no pack energy has. The parser would stop at the
        // second and make "1.234.567" 1.23.
        guard parts.count <= 2 else { return nil }
        let value: Double?
        if parts.count == 2, (1...2).contains(parts[1].count), text.allSatisfy({ $0.isNumber || $0 == "." || $0 == "," }) {
            value = try? Double("\(parts[0]).\(parts[1])", format: .number.locale(Locale(identifier: "en_US_POSIX")))
        } else {
            value = try? Double(text, format: .number.locale(locale))
        }
        guard let value, PackEnergy.plausibleWattHours.contains(value) else { return nil }
        return (value * 100).rounded() / 100
    }

    static func text(_ value: Double, locale: Locale = .current) -> String {
        value.formatted(.number.precision(.fractionLength(2)).grouping(.never).locale(locale))
    }
}
