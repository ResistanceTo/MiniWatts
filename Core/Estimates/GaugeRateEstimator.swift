import Foundation

/// The rate and the forecast from the gauge's mAh, when a paired reading supplies it.
///
/// The level moves in whole percents — in fives, in the sandbox — so `LevelRateEstimator`
/// needs two changes and minutes before it says anything. The gauge counts in mAh: a few
/// minutes of it is a rate, on battery or on a charger. Timed by the registry's own
/// `UpdateTime`, not by when the reading arrived here, because the registry refreshes
/// every 15–20 s on its own clock.
nonisolated struct GaugeRateEstimator: Sendable {
    /// How far back the rate looks.
    private static let window: TimeInterval = 300
    /// A hole long enough that the charge state may have changed unseen inside it.
    private static let longestHole: TimeInterval = 360

    /// Nil while there is too little to go on, and the level's own estimate stands.
    private(set) var rate: ChargeRate?

    /// One entry per distinct registry update.
    private var log: [Sample] = []
    private struct Sample {
        let date: Date
        let level: Int
        let milliampHours: Int
        let chargePercent: Double
        let volts: Double?
    }
    private var flow: ChargeFlow?

    mutating func add(_ snapshot: PowerSnapshot) {
        guard let milliampHours = snapshot.gauge.remainingMilliampHours,
              let chargePercent = snapshot.gauge.chargePercent,
              let level = snapshot.percent,
              let updated = snapshot.registryUpdatedAt else {
            self = GaugeRateEstimator()
            return
        }
        let flow = ChargeFlow(snapshot)
        let hole = log.last.map { updated.timeIntervalSince($0.date) } ?? 0
        if flow != self.flow || hole < 0 || hole > Self.longestHole {
            self = GaugeRateEstimator()
            self.flow = flow
        }
        if log.last?.date != updated {
            log.append(Sample(date: updated, level: level, milliampHours: milliampHours,
                              chargePercent: chargePercent, volts: snapshot.gauge.volts ?? snapshot.rails.cell.volts))
            log.removeAll { updated.timeIntervalSince($0.date) > Self.window }
            rate = estimate(isCharging: snapshot.isCharging)
        }
    }

    private func estimate(isCharging: Bool) -> ChargeRate? {
        guard let first = log.first, let last = log.last else { return nil }
        let span = last.date.timeIntervalSince(first.date)
        let gained = last.milliampHours - first.milliampHours
        // A minute and a few mAh, or the quantisation of the gauge is the rate.
        guard span >= 60, abs(gained) >= 3 || span >= 180 else { return nil }
        let volts = log.compactMap(\.volts)
        let meanVolts = volts.isEmpty ? PackEnergy.nominalCellVolts : volts.reduce(0, +) / Double(volts.count)
        return ChargeRate(watts: Double(gained) / 1000 / (span / 3600) * meanVolts,
                          source: .milliampHours,
                          forecast: isCharging && gained > 0
                              ? ChargeForecast(milliampHourSamples: log.map { ($0.date, $0.level, $0.chargePercent, $0.milliampHours) })
                              : nil)
    }
}
