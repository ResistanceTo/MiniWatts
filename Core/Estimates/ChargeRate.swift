import Foundation

/// How fast the battery is filling or draining, and what that says about the time left.
nonisolated struct ChargeRate: Hashable, Sendable {
    /// What the rate was worked out from.
    enum Source: Hashable, Sendable {
        /// The level's whole-percent steps.
        case level
        /// The gauge's mAh, through a paired reading.
        case milliampHours
    }

    /// Positive while charging, negative while discharging.
    let watts: Double
    let source: Source
    /// Time to 80 % and to full. Nil while the level is not rising on a charger.
    let forecast: ChargeForecast?
}

/// What the battery is doing, as far as its rate is concerned. A slope measured in one of
/// these states says nothing about another, so each estimator starts again when it changes.
///
/// Held or full on a charger is a state of its own. Told apart by `isCharging` alone it
/// was the same as running on battery, and a level that dipped once during a three-hour
/// hold made the first estimate after unplugging a few hundredths of a watt.
nonisolated enum ChargeFlow: Hashable, Sendable {
    case charging
    case idleOnCharger
    case onBattery

    init(_ snapshot: PowerSnapshot) {
        if snapshot.isCharging {
            self = .charging
        } else {
            self = snapshot.externalConnected ? .idleOnCharger : .onBattery
        }
    }
}
