import Foundation

/// What the Shortcuts action can return: the four readings the live activity offers, under
/// the same names and taken from the same snapshot fields — so "SoC temperature" in a
/// shortcut is the number the Dynamic Island shows — plus the charge level, which an
/// automation wants and the live activity has no need to be told.
///
/// The raw values are in people's shortcuts.
nonisolated enum ReadingMetric: String, CaseIterable, Sendable {
    case batteryTemperature
    case socTemperature
    case hottestTemperature
    case chargingPower
    case chargeLevel

    /// The reading in its own unit — °C, W or % — or nil when there is none.
    ///
    /// Nil is load-bearing. The automation this exists for is a cutoff: charger off
    /// above 40 °C. A missing reading handed over as 0, or as the last value seen, makes
    /// that comparison false for as long as the sensor stays silent, and the charger
    /// stays on — it fails open, and silently, which is the one way a safety cutoff
    /// must never fail. Returned as no value, Shortcuts' "does not have any value" can
    /// catch it and switch the plug off anyway. It is also what the rest of the app
    /// already does: a missing reading renders as a dash, never as 0.
    func value(in snapshot: PowerSnapshot) -> Double? {
        switch self {
        case .batteryTemperature: snapshot.batteryTemperature
        case .socTemperature: snapshot.socTemperature
        case .hottestTemperature: snapshot.temperatures.hottest?.value
        // Unplugged is not a missing reading but a known zero: nothing is charging.
        // Plugged in and unmeasured is the case that stays nil. The figure itself
        // is `ChargeReading`'s, which is what the live activity and widget show.
        case .chargingPower: snapshot.externalConnected ? ChargeReading(snapshot).watts : 0
        case .chargeLevel: snapshot.percent.map(Double.init)
        }
    }

    /// Converted and rounded for Shortcuts, which prints whatever it is given: a raw
    /// sensor value arrives as 36.203125. One decimal for temperatures, which is what
    /// the app shows, and two for watts.
    func present(_ value: Double, in unit: TemperatureDisplayUnit) -> Double {
        switch self {
        case .batteryTemperature, .socTemperature, .hottestTemperature:
            (unit.value(fromCelsius: value) * 10).rounded() / 10
        case .chargingPower:
            (value * 100).rounded() / 100
        case .chargeLevel:
            value
        }
    }
}
