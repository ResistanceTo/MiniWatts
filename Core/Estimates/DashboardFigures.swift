import Foundation

/// What the Power page works out before it can draw: how long is left, and what the dial is
/// measured against.
nonisolated enum DashboardFigures {
    enum TimeRemaining: Hashable, Sendable {
        case toFull(TimeInterval)
        case toEmpty(TimeInterval)
    }

    /// The level a charge is counted from. Nil on hold, full, or on battery: there is
    /// nothing to count down to.
    static func chargingLevel(_ snapshot: PowerSnapshot) -> Int? {
        guard snapshot.externalConnected, snapshot.isCharging, !snapshot.isChargingOnHold,
              let percent = snapshot.percent, percent < 100 else { return nil }
        return percent
    }

    /// While charging, the forecast's own figure, so that the battery panel and the forecast
    /// panel below it cannot disagree. The gauge's `TimeRemaining`, readable through a paired
    /// reading, is not a substitute: it said 46 min at 15 % and still 46 min at 27 %. Without
    /// one, powerd's figure stands in until there is a forecast, where powerd gives any.
    ///
    /// On battery, the gauge's figure or powerd's. On a charger that is not charging the
    /// battery, nothing: it is neither filling nor emptying.
    static func timeRemaining(_ snapshot: PowerSnapshot, forecast: ChargeForecast?) -> TimeRemaining? {
        let reported = snapshot.timeRemainingMinutes.map { TimeInterval($0) * 60 }
        guard snapshot.isCharging else {
            return snapshot.externalConnected ? nil : reported.map(TimeRemaining.toEmpty)
        }
        guard let level = chargingLevel(snapshot) else { return nil }
        if let forecast {
            return .toFull(forecast.secondsRemaining(to: 100, from: level, at: snapshot.date))
        }
        return snapshot.isPaired ? nil : reported.map(TimeRemaining.toFull)
    }

    /// Full scale of the dial, in watts: the adapter's nameplate when it declares one, so the
    /// dial shows how much of the charger is actually being used.
    static func dialFullScale(_ snapshot: PowerSnapshot) -> Double {
        guard snapshot.externalConnected else { return 15 }
        // With no input reading the dial is showing battery-side watts, which never exceed
        // what the adapter can supply — but a low wireless ceiling would put the needle near
        // full for an ordinary trickle, so there is a floor under it.
        if snapshot.inputWatts == nil { return max(snapshot.adapter.ratedWatts ?? 25, 10) }
        return max(snapshot.adapter.ratedWatts ?? 30, 5)
    }
}
