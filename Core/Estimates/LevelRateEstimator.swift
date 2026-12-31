import Foundation

/// The rate from how fast the battery level moves, which is the only way to see discharge
/// power without a paired reading: no discharge-current sensor is exposed to a sandboxed
/// app.
///
/// Tracks the moments the level changed. Two changes are needed, because the first time a
/// level is seen lands somewhere inside a percent.
nonisolated struct LevelRateEstimator: Sendable {
    /// A longer hole in the observations throws the log away.
    static let longestHole: TimeInterval = 120

    private(set) var rate: ChargeRate?
    /// The level's rise against the cell sensors over the same stretch, while charging.
    private(set) var check: LevelRateCheck?

    /// A moment the level changed, with the running cell-sensor energy at that moment, so
    /// the level's rise and the sensors can be compared over one stretch.
    private struct Change {
        let date: Date
        let percent: Int
        let cell: TrapezoidIntegral
    }

    /// The last few changes, and before them the level the log started at — which is not a
    /// change, and is never used as a time.
    private var log: [Change] = []
    private static let logLimit = 7
    private var flow: ChargeFlow?
    private var lastObservation: Date?
    /// Running integral of the cell sensors' watts while charging. Only differences
    /// between two log entries are ever used.
    private var cell = TrapezoidIntegral()

    mutating func add(_ snapshot: PowerSnapshot, packWattHours: Double) {
        cell.add(snapshot.isCharging ? snapshot.batteryWatts : nil, at: snapshot.date)
        guard let percent = snapshot.percent else {
            restart()
            return
        }

        // What a hole in the observations costs depends on what happened in it, so
        // the log is not thrown away on every pause: two changes take minutes to
        // arrive, and someone who only ever glances at the app would never see an
        // estimate at all.
        if let lastObservation {
            let hole = snapshot.date.timeIntervalSince(lastObservation)
            if hole > Self.longestHole || hole < 0 {
                // The app was suspended or the source clock moved. A slope across
                // that hole would look like a near-zero discharge rate.
                restart()
            } else if hole > TrapezoidIntegral.longestStep, log.last?.percent != percent {
                // A short hole, and the level moved somewhere inside it. When is
                // not known — only that it was before now — and stamping it now
                // would shorten the next step and overstate the rate. Start again
                // from this level. The last estimate stays up; it is at most two
                // minutes old.
                log.removeAll()
            }
            // A short hole the level sat still through has lost nothing.
        }
        lastObservation = snapshot.date

        let flow = ChargeFlow(snapshot)
        if flow != self.flow {
            restart()
            self.flow = flow
            lastObservation = snapshot.date
        }
        if log.last?.percent != percent {
            log.append(Change(date: snapshot.date, percent: percent, cell: cell))
            if log.count > Self.logLimit { log.removeFirst() }
        }
        // Not only when the level has moved: the pack energy can be changed in Settings.
        estimate(isCharging: snapshot.isCharging, packWattHours: packWattHours)
    }

    private mutating func restart() {
        log.removeAll()
        rate = nil
        check = nil
        flow = nil
        lastObservation = nil
    }

    private mutating func estimate(isCharging: Bool, packWattHours: Double) {
        let changes = log.dropFirst()
        guard changes.count >= 2, let first = changes.first, let last = changes.last else { return }
        let hours = last.date.timeIntervalSince(first.date) / 3600
        guard hours > 0 else { return }
        let watts = Double(last.percent - first.percent) / 100 * packWattHours / hours
        rate = ChargeRate(watts: watts, source: .level,
                          forecast: isCharging ? ChargeForecast(levelChanges: changes.map { ($0.date, $0.percent) }) : nil)
        guard isCharging else { return }
        // Leaves the last result up when this stretch cannot say anything.
        check = LevelRateCheck(levelWatts: watts, percentRise: last.percent - first.percent,
                               span: last.date.timeIntervalSince(first.date),
                               cellWattHours: last.cell.total - first.cell.total,
                               watched: last.cell.seconds - first.cell.seconds,
                               packWattHours: packWattHours) ?? check
    }
}
