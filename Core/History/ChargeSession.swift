import Foundation

/// One point on a session's charge curve.
nonisolated struct ChargeSample: Codable, Hashable, Identifiable, Sendable {
    /// Seconds since the session started.
    let offset: TimeInterval
    /// Nil means that rail was unavailable for that sample. Older session files
    /// contain numeric values here and decode unchanged through Optional.
    let inputWatts: Double?
    let batteryWatts: Double?
    let percent: Int
    let batteryTemperature: Double?
    let hottestTemperature: Double?
    /// True while `ProcessInfo.thermalState` was `.serious` or `.critical`.
    let throttled: Bool

    var id: TimeInterval { offset }
}

/// Everything recorded between plugging in and unplugging.
nonisolated struct ChargeSession: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let start: Date
    var end: Date?
    var startPercent: Int
    var endPercent: Int
    var totals = EnergyTotals()
    var samples: [ChargeSample] = []
    /// 0 when that rail never answered. See `measuredPeakInputWatts`.
    var peakInputWatts = 0.0
    var peakBatteryWatts = 0.0
    var peakBatteryTemperature: Double?
    var adapterName: String?
    var adapterRatedWatts: Double?
    var isWireless: Bool
    /// Seconds spent with the system thermally throttling.
    var throttledSeconds: TimeInterval = 0
    /// Best path-resistance fit made during the session, milliohms — the charger's
    /// regulation, the cable and both plugs together. See `PathResistanceMeter`.
    ///
    /// Optional, and often nil: wireless sessions have no cable to measure, and a
    /// session whose current never moved never produced a fit. Optional also keeps
    /// the file backward compatible — `decodeIfPresent` reads a history written
    /// before this existed.
    var pathMilliohms: Double?
    /// How many samples that fit rested on, so a thin fit is not read as equal to a
    /// solid one when two sessions are compared.
    var pathSamples: Int?

    init(start: Date, percent: Int?, isWireless: Bool) {
        id = UUID()
        self.start = start
        startPercent = percent ?? 0
        endPercent = percent ?? 0
        self.isWireless = isWireless
    }

    var duration: TimeInterval { (end ?? .now).timeIntervalSince(start) }
    var gainedPercent: Int { max(endPercent - startPercent, 0) }

    /// Share of the session spent under thermal throttling, 0…1.
    var throttledFraction: Double {
        guard duration > 0 else { return 0 }
        return min(throttledSeconds / duration, 1)
    }

    /// Nil when the adapter side was never measured — every wireless charge, and
    /// anything recorded where the input rail does not answer. The stored peak is
    /// 0 then, and a row reading "0.00 W" beside a 60 W charge curve said the
    /// charger delivered nothing.
    var measuredPeakInputWatts: Double? {
        totals.measuredInputWattHours != nil && peakInputWatts > 0 ? peakInputWatts : nil
    }

    var measuredPeakBatteryWatts: Double? {
        totals.measuredBatteryWattHours != nil ? peakBatteryWatts : nil
    }

    /// A stretch of being plugged in that moved no energy is a cable reseat, or a
    /// phone sitting at 100 %, not a charge worth keeping.
    ///
    /// The cell side counts too. On a wireless pad the input is not measurable, and with
    /// a level that moves in fives a five-minute top-up left no other trace.
    var isWorthKeeping: Bool {
        gainedPercent > 0 || totals.inputWattHours > 0.001 || totals.batteryWattHours > 0.05
    }

    /// A session left open by a crash or a force quit, closed at its last recorded point
    /// rather than resumed. One that is already closed comes back as it is.
    func closedAtLastSample() -> ChargeSession {
        guard end == nil else { return self }
        var closed = self
        closed.end = start.addingTimeInterval(samples.last?.offset ?? 0)
        return closed
    }

    /// Takes the fit if it rests on at least as much as whatever is already stored.
    ///
    /// A session outlives a renegotiation, and the meter resets on one: a 5 V stretch
    /// and a 9 V stretch each produce their own fit of the same physical path. The
    /// later fit starts from nothing, so replacing unconditionally would trade a fit
    /// made over an hour for one made over ten seconds. The better-supported one wins,
    /// whichever came first.
    mutating func recordPathFit(_ estimate: PathResistanceEstimate?) {
        guard let estimate, estimate.sampleCount >= (pathSamples ?? 0) else { return }
        pathMilliohms = estimate.milliohms
        pathSamples = estimate.sampleCount
    }
}
