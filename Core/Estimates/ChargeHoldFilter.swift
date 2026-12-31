import Foundation

/// Steadies the inferred hold state.
///
/// A single HID sample can lose the battery-current rail while the phone is still
/// charging; requiring the opposite state to persist avoids flickering between “hold” and
/// “not charging”. Explicit unplug, charge and full transitions clear immediately.
///
/// The first reading of a run is taken as it stands; only a change from it has to
/// persist. Making the first one settle as well put thirty seconds of “hold status
/// unknown” on every cold launch during a real hold — which, with an 80 % charge limit,
/// is most launches — and `.unknown` is reserved for a missing current sensor, which that
/// was not: the sensor was answering, with zero.
nonisolated struct ChargeHoldFilter: Sendable {
    /// How long a changed state has to last before it is believed.
    static let settleTime: TimeInterval = 30

    private var settled: ChargeHoldState?
    private var candidate: (state: ChargeHoldState, since: Date)?

    /// The state to show for `snapshot`, given its own evidence and what came before.
    mutating func settle(_ snapshot: PowerSnapshot) -> ChargeHoldState {
        let observed = snapshot.holdState
        guard let current = settled, current != .unknown else {
            return adopt(observed)
        }
        if !snapshot.externalConnected || snapshot.isCharging || snapshot.fullyCharged {
            return adopt(.notHeld)
        }
        // While the current sensor is absent the last known state stands.
        if observed == .unknown || observed == current {
            candidate = nil
            return current
        }
        guard let candidate, candidate.state == observed else {
            candidate = (observed, snapshot.date)
            return current
        }
        return snapshot.date.timeIntervalSince(candidate.since) >= Self.settleTime ? adopt(observed) : current
    }

    private mutating func adopt(_ state: ChargeHoldState) -> ChargeHoldState {
        settled = state
        candidate = nil
        return state
    }
}
