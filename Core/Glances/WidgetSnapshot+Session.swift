import Foundation

nonisolated extension WidgetSnapshot.Session {
    /// What the widget shows of a finished charge.
    init(_ session: ChargeSession) {
        self.init(startPercent: session.startPercent,
                  endPercent: session.endPercent,
                  storedWattHours: session.totals.measuredBatteryWattHours,
                  efficiencyPercent: session.totals.chargePathEfficiencyPercent)
    }
}
