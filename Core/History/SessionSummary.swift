import Foundation

/// What a set of sessions adds up to.
nonisolated struct SessionSummary: Hashable, Sendable {
    let count: Int
    /// Nil when no session measured that side.
    let deliveredWattHours: Double?
    let storedWattHours: Double?
    /// Share of the measured adapter energy that reached the cell, 0…100. Of the energy,
    /// not the mean of each session's own percentage: that gave a two-minute top-up the
    /// same say as a full charge.
    let cellSharePercent: Double?

    init(_ sessions: [ChargeSession]) {
        func sum(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) }
        count = sessions.count
        deliveredWattHours = sum(sessions.compactMap(\.totals.measuredInputWattHours))
        storedWattHours = sum(sessions.compactMap(\.totals.measuredBatteryWattHours))
        var paired = EnergyTotals()
        paired.pairedInputWattHours = sessions.reduce(0) { $0 + $1.totals.pairedInputWattHours }
        paired.pairedBatteryWattHours = sessions.reduce(0) { $0 + $1.totals.pairedBatteryWattHours }
        cellSharePercent = paired.chargePathEfficiencyPercent
    }
}
