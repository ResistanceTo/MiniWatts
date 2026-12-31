import SwiftUI

/// Delivered, stored and where the difference went, for one charge. The Power page and
/// History show the same figures at their own sizes.
struct EnergyMetrics: View {
    let totals: EnergyTotals
    /// History has room for the remainder and the percent gained.
    var gainedPercent: Int?
    var size: CGFloat = 20

    var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Metric(caption: "Delivered", value: Formatting.number(totals.measuredInputWattHours, decimals: 2),
                       unit: "Wh", tint: .mwAccent, size: size)
                Metric(caption: "Stored", value: Formatting.number(totals.measuredBatteryWattHours, decimals: 2),
                       unit: "Wh", tint: .mwBattery, size: size)
                if gainedPercent != nil {
                    Metric(caption: "Load + loss", value: Formatting.number(totals.unaccountedWattHours, decimals: 2),
                           unit: "Wh", tint: .mwLoss, size: size)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                Metric(caption: "Into cell", value: Formatting.number(totals.measuredBatteryMilliAmpHours, decimals: 0),
                       unit: "mAh", size: size)
                Metric(caption: "Cell share", value: Formatting.number(totals.chargePathEfficiencyPercent, decimals: 0),
                       unit: "%", tint: .mwLoss, size: size)
                if let gainedPercent {
                    Metric(caption: "Gained", value: "+\(gainedPercent)", unit: "%", tint: .mwBattery, size: size)
                }
            }
        }
    }
}
