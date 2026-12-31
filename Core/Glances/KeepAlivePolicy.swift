import Foundation

/// When `BackgroundKeepAlive` plays and when it stops. Running costs battery, so it runs
/// only while there is something to watch:
/// - it starts while MiniWatts may begin playback and a charger is connected — iOS will
///   not let a suspended app start playing, so a charger connected while the app is
///   suspended is only picked up the next time the app is opened;
/// - it stops `unplugGrace` after the charger comes out, foreground or not;
/// - in the background it also stops once the phone has been plugged in but not
///   charging — full, held at 80 %, or refused — for `idleGrace`;
/// - it stops when switched off in Settings.
nonisolated struct KeepAlivePolicy: Sendable {
    enum Action: Hashable, Sendable {
        case start
        /// Playback was interrupted; try to pick it up again.
        case resume
        case stop
        case none
    }

    enum Playback: Hashable, Sendable {
        case off
        case running
        case interrupted
    }

    /// Unplugged this long and it stops. Rides over a MagSafe puck being nudged or a cable
    /// being reseated.
    static let unplugGrace: TimeInterval = 5
    /// Plugged in but not taking charge this long, in the background, and it stops. Long
    /// enough to ride over the PMU pausing for a moment, short enough that a phone parked
    /// at 80 % overnight is not kept up for nothing.
    static let idleGrace: TimeInterval = 3 * 60
    /// A refused start or resume is tried again no sooner than this.
    static let retryInterval: TimeInterval = 10

    private var unpluggedSince: Date?
    private var idleSince: Date?
    private var lastAttempt: Date = .distantPast

    /// `inBackground` is the app being off screen, not merely inactive: with Control
    /// Center pulled down it is still being looked at. `mayStart` is whether iOS would let
    /// it begin playback now.
    mutating func action(for snapshot: PowerSnapshot, playback: Playback, isEnabled: Bool,
                         inBackground: Bool, mayStart: Bool) -> Action {
        let now = snapshot.date
        let connected = snapshot.externalConnected
        unpluggedSince = connected ? nil : unpluggedSince ?? now
        let takingCharge = snapshot.isCharging && !snapshot.isChargingOnHold && !snapshot.fullyCharged
        idleSince = connected && !takingCharge ? idleSince ?? now : nil
        let idleTooLong = Self.has(Self.idleGrace, passedSince: idleSince, at: now)

        guard playback != .off else {
            guard isEnabled, connected, !idleTooLong, mayStart, canRetry(at: now) else { return .none }
            lastAttempt = now
            return .start
        }
        // What it was stopped for is kept: with the floating meter up it could start again on
        // the very next tick, and a phone held at 80 % went round every three minutes.
        if !isEnabled || Self.has(Self.unplugGrace, passedSince: unpluggedSince, at: now)
            || (inBackground && idleTooLong) {
            return .stop
        }
        guard playback == .interrupted, canRetry(at: now) else { return .none }
        lastAttempt = now
        return .resume
    }

    private func canRetry(at date: Date) -> Bool {
        abs(date.timeIntervalSince(lastAttempt)) >= Self.retryInterval
    }

    private static func has(_ grace: TimeInterval, passedSince date: Date?, at now: Date) -> Bool {
        date.map { now.timeIntervalSince($0) >= grace } ?? false
    }
}
