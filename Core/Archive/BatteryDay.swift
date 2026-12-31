import Foundation

/// The day a report covers, usually the one before the date in its filename (see
/// `AnalyticsLog.parse`). A yyyy-MM-dd key keeps it stable across travel and does
/// not turn yesterday's log into today's reading on a later import.
nonisolated struct BatteryDay: Identifiable, Codable, Equatable, Sendable {
    let id: String
    private(set) var values: [String: Double]

    // Two reports for one date can disagree or carry disjoint fields. Track the
    // local time per value, in seconds from the start of the day the report covers, so
    // importing an older partial file cannot undo a newer one.
    private var times: [String: Int]

    init(id: String, time: Int, values: [String: Double]) {
        self.id = id
        self.values = values
        times = values.mapValues { _ in time }
    }

    static func date(_ key: String) -> Date? {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), (2000...2099).contains(year),
              let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let components = DateComponents(calendar: Calendar(identifier: .gregorian),
                                        year: year, month: month, day: day, hour: 12)
        return components.isValidDate ? components.date : nil
    }

    var date: Date { Self.date(id) ?? .distantPast }

    func merging(_ other: Self) -> Self {
        var result = self
        for (key, value) in other.values {
            let time = other.times[key] ?? 0
            if time >= (times[key] ?? 0) {
                result.values[key] = value
                result.times[key] = time
            }
        }
        return result
    }

    /// What is left of a saved day once anything this build does not accept is dropped,
    /// or nil when nothing is. One field whose range has since been narrowed, or that
    /// is no longer read, must not cost the rest of the archive.
    func validated(as key: String) -> Self? {
        guard id == key, Self.date(id) != nil else { return nil }
        var result = self
        result.values = values.filter { Self.ranges[$0.key]?.contains($0.value) == true }
        result.times = times.filter { result.values[$0.key] != nil }
        return result.values.isEmpty ? nil : result
    }

    var cycles: Int? { values["CycleCount"].map(Int.init) }
    var capacity: Double? { values["NominalChargeCapacity"] }
    var maximumPercent: Double? { values["MaximumCapacityPercent"] }
    var resistance: Double? { values["WeightedRa"] }

    /// The cycle at which Qmax was last updated, or nil when the log cannot say.
    /// The gauge appears to keep this count in one byte, so it starts over at 256:
    /// on a battery past that, a small number may stand for itself or for 256 more.
    /// Only a value that can mean a single cycle is returned.
    var lastQmaxCycle: Int? {
        guard let cycles, let last = values["CycleCountLastQmax"].map(Int.init),
              last <= cycles, last > 255 || last + 256 > cycles else { return nil }
        return last
    }

    var levelRange: ClosedRange<Double>? {
        guard let low = values["DailyMinSoc"], let high = values["DailyMaxSoc"], low <= high else { return nil }
        return low...high
    }

    func capacityPercent(relativeTo key: String) -> Double? {
        guard let capacity, let reference = values[key], reference > 0 else { return nil }
        return 100 * capacity / reference
    }

    var raIndices: [Int] { (1...15).filter { values["RaTable_\($0)"] != nil } }
    var safetyCounters: [Double] { (0...18).compactMap { values["SafetyEvent\($0)"] } }

    /// Accept only the named numeric fields. Keep the original scale for inspection.
    static let ranges: [String: ClosedRange<Double>] = {
        var result: [String: ClosedRange<Double>] = [:]
        for key in ["DesignCapacity", "NominalChargeCapacity", "AppleRawMaxCapacity",
                    "MaximumFCC", "MinimumFCC", "NCCMin", "NCCMax", "QmaxCell0",
                    "MaximumQmax", "MinimumQmax"] {
            result[key] = 1...50_000
        }
        for key in ["CycleCount", "CycleCountLastQmax", "LifetimeUPOCount", "KioskModeHighSocDays",
                    "WeightedRa", "ChemicalWeightedRa", "WeekMfd"] {
            result[key] = 0...65_534
        }
        for key in ["ChemID", "GasGaugeFirmwareVersion", "TemperatureSamples", "TotalOperatingTime"] {
            result[key] = 0...4_294_967_294
        }
        for key in ["MinimumPackVoltage", "MaximumPackVoltage"] { result[key] = 1...30_000 }
        for key in ["MaximumChargeCurrent", "MaximumDischargeCurrent"] { result[key] = -50_000...50_000 }
        for key in ["AverageTemperature", "MaximumTemperature", "MinimumTemperature",
                    "MaximumPackTemperature", "MinimumPackTemperature"] {
            result[key] = -5_000...10_000
        }
        for key in ["DailyMinSoc", "DailyMaxSoc"] { result[key] = 0...100 }
        result["MaximumCapacityPercent"] = 1...150
        result["BatterySerialChanged"] = 0...1
        for index in 1...15 { result["RaTable_\(index)"] = 0...65_534 }
        for index in 0...18 { result["SafetyEvent\(index)"] = 0...4_294_967_294 }
        return result
    }()
}
