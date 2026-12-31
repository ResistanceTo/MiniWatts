import Foundation

/// Why the phone is drawing less than the charger offers, and what the cable has to do
/// with it. One answer: the Adapter page used to weigh the same evidence in three places
/// with three thresholds, and could call a low draw ordinary battery chemistry right above
/// a banner blaming the cable for it.
nonisolated struct ChargePathDiagnosis: Hashable, Sendable {
    /// The most likely reason for a low draw. The innocent explanations come first: heat,
    /// a hold and a nearly full battery each explain it on their own, and what is left is
    /// a phone that would take more if the voltage could stand it.
    enum Cause: Hashable, Sendable {
        case throttling
        case hold
        case taper
        case wireless
        case sagging
        case unexplained
    }

    /// Resistance of the path, and how it was arrived at.
    struct Resistance: Hashable, Sendable {
        let milliohms: Double
        /// Nil when it came from one sample rather than from a fit.
        let fit: PathResistanceEstimate?
    }

    /// Nil when the draw is close to what the adapter offers, or cannot be measured.
    let cause: Cause?
    /// The port voltage has collapsed and nothing else accounts for it.
    var isSagging: Bool { cause == .sagging }
    /// The fit wins when it exists: it needs no reference voltage, so it is the better
    /// number whenever the current has moved enough to produce one.
    let resistance: Resistance?

    /// Below this share of the rating the draw is worth explaining.
    static let ordinaryUtilisation = 0.75
    /// Where charging starts to slow down by itself.
    static let taperStart = ChargeForecast.taperStart

    init(_ snapshot: PowerSnapshot, isThrottling: Bool, fit: PathResistanceEstimate?) {
        resistance = fit.map { Resistance(milliohms: $0.milliohms, fit: $0) }
            ?? snapshot.inputPathMilliohms.map { Resistance(milliohms: $0, fit: nil) }

        let isLow = snapshot.adapterUtilisation.map { $0 < Self.ordinaryUtilisation } ?? false
        if !isLow && !snapshot.isInputSagging {
            cause = nil
        } else if isThrottling {
            cause = .throttling
        } else if snapshot.isChargingOnHold {
            cause = .hold
        } else if let percent = snapshot.percent, percent > Self.taperStart {
            cause = .taper
        } else if snapshot.isWireless {
            cause = .wireless
        } else {
            cause = snapshot.isInputSagging ? .sagging : .unexplained
        }
    }
}

/// How much of the iPhone 18 Pro's half reading applies right now: the caution that it can
/// happen, and the battery level's answer once there is one. See
/// `PowerSnapshot.mayReadHalfInput` and `LevelRateCheck`. None of it changes a number.
nonisolated enum InputShortfall: Hashable, Sendable {
    /// It can happen here, and nothing has settled it yet.
    case possible
    /// The level is rising far faster than the cell sensors account for.
    case confirmed(LevelRateCheck)
    /// The level agrees with the sensors, which also settles the caution.
    case ruledOut(LevelRateCheck)
    /// The check ran and says neither. The caution, where there is one, stands.
    case undecided(LevelRateCheck, isPossible: Bool)

    /// Nil when there is nothing to say.
    init?(_ snapshot: PowerSnapshot, check: LevelRateCheck?) {
        guard let check else {
            guard snapshot.mayReadHalfInput else { return nil }
            self = .possible
            return
        }
        switch check.verdict {
        case .sensorsShort: self = .confirmed(check)
        case .agrees: self = .ruledOut(check)
        case .inconclusive: self = .undecided(check, isPossible: snapshot.mayReadHalfInput)
        }
    }

    /// Whether the figures on screen may be, or are, too low.
    var isWarning: Bool {
        switch self {
        case .possible, .confirmed: true
        case .ruledOut: false
        case .undecided(_, let isPossible): isPossible
        }
    }
}
