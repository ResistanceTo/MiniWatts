import Foundation

/// Turns the tick's snapshots into charge sessions: opens one when a charger appears,
/// samples it, and closes it when the charger goes.
///
/// A session ends when the *charger* does, not when the app leaves the foreground. The
/// recorder simply is not called while the app is suspended; the energy integral leaves
/// the gap out, and `integratedSeconds` says how much of the charge was watched.
nonisolated struct SessionRecorder: Sendable {
    /// Points kept per session. Longer sessions are thinned in place as they grow.
    static let sampleLimit = 1_500
    /// Seconds between recorded points, until the session is thinned.
    static let sampleInterval: TimeInterval = 5
    /// How far the level may fall across a hole on one charger. Past it the phone was
    /// taken off in between: a weak charger under load loses a little, not this much.
    static let largestDropOnCharger = 5

    /// The charge in progress.
    private(set) var session: ChargeSession?

    private var energy = EnergyAccumulator()
    private var hasLevel = false
    private var sampleSpacing = Self.sampleInterval
    /// The charger as last identified, so that a different one is noticed.
    private var adapterIdentity: PowerAdapter.Identity?
    /// The last snapshot that saw a charger, and how far into the session it was. A
    /// session is closed there rather than at the snapshot that first finds the charger
    /// gone: unplug while the app is suspended and that one comes hours later.
    private var last: (date: Date, elapsed: TimeInterval)?

    /// Feeds one snapshot, and returns the session it brought to an end, if any.
    ///
    /// `pathFit` is what `PathResistanceMeter` made of the same connection.
    mutating func add(_ snapshot: PowerSnapshot, isThrottling: Bool,
                      pathFit: PathResistanceEstimate?) -> ChargeSession? {
        guard snapshot.externalConnected else { return close() }
        let finished = isAnotherCharge(snapshot) ? close() : nil
        record(snapshot, isThrottling: isThrottling, pathFit: pathFit)
        return finished
    }

    /// Drops the charge in progress. The next snapshot on a charger starts another.
    mutating func discard() { self = SessionRecorder() }

    /// Whether the phone was taken off one charger and put on another, or put back much
    /// later, while the app was not looking.
    func isAnotherCharge(_ snapshot: PowerSnapshot) -> Bool {
        guard let session, let last,
              snapshot.date.timeIntervalSince(last.date) > TrapezoidIntegral.longestStep else { return false }
        if adapterIdentity?.conflicts(with: snapshot.adapter.identity) == true { return true }
        if hasLevel, let percent = snapshot.percent, percent < session.endPercent - Self.largestDropOnCharger { return true }
        return false
    }

    private mutating func close() -> ChargeSession? {
        defer { self = SessionRecorder() }
        guard var session, let last else { return nil }
        session.end = session.start.addingTimeInterval(last.elapsed)
        return session
    }

    private mutating func record(_ snapshot: PowerSnapshot, isThrottling: Bool, pathFit: PathResistanceEstimate?) {
        var session = self.session ?? ChargeSession(start: snapshot.date, percent: snapshot.percent,
                                                    isWireless: snapshot.isWireless)
        // Let go of the stored copy, so that appending a sample below does not duplicate
        // the whole array.
        self.session = nil
        defer { self.session = session }

        // Time in the session, which only ever moves forwards: a clock set back would
        // otherwise repeat offsets that are already taken.
        let step = last.map { snapshot.date.timeIntervalSince($0.date) } ?? 0
        let elapsed = (last?.elapsed ?? 0) + max(step, 0)
        last = (snapshot.date, elapsed)

        // The level, the adapter and the coil can each turn up a beat after the plug
        // event — the charger's sensors are only looked for once it is seen — so all of
        // them are filled in whenever they first become available.
        if let percent = snapshot.percent {
            if !hasLevel { session.startPercent = percent }
            hasLevel = true
            session.endPercent = percent
        }
        session.adapterName = session.adapterName ?? snapshot.adapter.name
        session.adapterRatedWatts = session.adapterRatedWatts ?? snapshot.adapter.ratedWatts
        adapterIdentity = snapshot.adapter.identity
        if snapshot.isWireless { session.isWireless = true }

        energy.add(snapshot)
        session.totals = energy.totals
        session.peakInputWatts = max(session.peakInputWatts, snapshot.inputWatts ?? 0)
        session.peakBatteryWatts = max(session.peakBatteryWatts, snapshot.batteryWatts ?? 0)
        if let temperature = snapshot.batteryTemperature {
            session.peakBatteryTemperature = max(session.peakBatteryTemperature ?? temperature, temperature)
        }
        // Long gaps are left out here for the reason the energy leaves them out: the app
        // cannot know what happened while it was suspended.
        if isThrottling, step > 0, step <= TrapezoidIntegral.longestStep { session.throttledSeconds += step }
        // On every tick rather than at close: a session that ends while the app is
        // suspended is closed without another reading.
        session.recordPathFit(pathFit)

        // Not before the level is known: a point cannot say so, and would draw it at 0 %.
        guard hasLevel, session.samples.last.map({ elapsed - $0.offset >= sampleSpacing }) ?? true else { return }
        session.samples.append(ChargeSample(offset: elapsed,
                                            inputWatts: snapshot.inputWatts,
                                            batteryWatts: snapshot.batteryWatts,
                                            percent: snapshot.percent ?? session.endPercent,
                                            batteryTemperature: snapshot.batteryTemperature,
                                            hottestTemperature: snapshot.temperatures.hottest?.value,
                                            throttled: isThrottling))
        // A very long charge is thinned: every other point goes, and from then on points
        // are taken half as often, so the spacing stays even over the whole curve.
        if session.samples.count > Self.sampleLimit {
            session.samples = stride(from: 0, to: session.samples.count, by: 2).map { session.samples[$0] }
            sampleSpacing *= 2
        }
    }
}
