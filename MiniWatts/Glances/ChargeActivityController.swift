import ActivityKit
import Foundation

/// Starts, feeds and ends the charging live activity.
///
/// Driven only by the app's own tick, so it only moves while the app runs. ActivityKit
/// will not start an activity from the background and there is no push channel (see
/// `ChargeActivityAttributes`). That shapes everything here:
/// - an activity is only ever started while the app is in front
/// - every update carries a stale date a little past the next expected update, so once
///   the app is suspended the Lock Screen marks the reading paused instead of passing
///   off an old number as live
/// - it ends when the charger comes out — which, if that happens while the app is
///   suspended, the app only learns on its next tick. The stale date covers the gap,
///   and the End button (`EndChargeActivityIntent`) lets the user close it meanwhile.
final class ChargeActivityController {
    private var activity: Activity<ChargeActivityAttributes>?
    /// Start of the first charge this run saw `activity` with. Not taken from its attributes:
    /// one adopted after a relaunch began before anything this run has recorded, and is right
    /// to say so.
    private var firstCharge: Date?
    private var hasAdopted = false
    private var updates = ActivityUpdatePolicy()
    private var lastStartAttempt: Date = .distantPast

    /// After a refused start — too many activities, the user switched them off —
    /// wait this long before trying again rather than asking every second.
    private static let retryInterval: TimeInterval = 30
    /// How long the final state stays up after unplugging: "unplugged at 86 %" is worth a
    /// glance.
    private static let finalStateDuration: TimeInterval = 120

    /// Called once per tick. `chargeStart` is when the charge in progress began, as far as
    /// the app saw. That can be well before the activity: it may be switched on, or first
    /// be allowed to start, in the middle of a charge.
    func sync(_ state: ChargeActivityContentState, chargeStart: Date?, isEnabled: Bool, mayStart: Bool) {
        adoptExistingActivities()
        guard isEnabled else {
            end(with: state, dismissal: .immediate)
            return
        }
        guard state.reading.externalConnected else {
            end(with: state, dismissal: .after(state.date.addingTimeInterval(Self.finalStateDuration)))
            return
        }
        if let activity, activity.activityState == .active || activity.activityState == .stale {
            firstCharge = firstCharge ?? chargeStart
            var state = state
            if chargeStart != firstCharge { state.chargeStart = chargeStart }
            update(activity, with: state)
        } else if mayStart {
            start(with: state, chargeStart: chargeStart ?? state.date)
        }
    }

    /// An activity outlives the app being killed. The first sync after launch picks up
    /// one left behind and ends any others, rather than starting a duplicate.
    private func adoptExistingActivities() {
        guard !hasAdopted else { return }
        hasAdopted = true
        let existing = Activity<ChargeActivityAttributes>.activities
        activity = existing.first
        for id in existing.dropFirst().map(\.id) {
            Task { await Self.end(id, nil, dismissal: .immediate) }
        }
    }

    private func start(with state: ChargeActivityContentState, chargeStart: Date) {
        // The distance either way: a clock set back is not a reason to wait until it
        // catches up.
        guard abs(state.date.timeIntervalSince(lastStartAttempt)) >= Self.retryInterval,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        lastStartAttempt = state.date
        do {
            activity = try Activity.request(attributes: ChargeActivityAttributes(startedAt: chargeStart),
                                            content: Self.content(for: state),
                                            pushType: nil)
            firstCharge = chargeStart
            updates.reset(to: state)
        } catch {
            // Refused: not frontmost after all, activities disabled, or the system
            // limit reached. Tried again after `retryInterval`.
        }
    }

    private func update(_ activity: Activity<ChargeActivityAttributes>, with state: ChargeActivityContentState) {
        guard updates.shouldSend(state) else { return }
        let content = Self.content(for: state)
        let id = activity.id
        Task { await Self.update(id, content) }
    }

    private func end(with state: ChargeActivityContentState, dismissal: ActivityUIDismissalPolicy) {
        guard let activity else { return }
        self.activity = nil
        firstCharge = nil
        updates.reset(to: nil)
        let final = ActivityContent(state: state, staleDate: nil)
        let id = activity.id
        Task { await Self.end(id, final, dismissal: dismissal) }
    }

    private static func content(for state: ChargeActivityContentState) -> ActivityContent<ChargeActivityContentState> {
        ActivityContent(state: state, staleDate: state.date.addingTimeInterval(ActivityUpdatePolicy.staleAfter))
    }

    // `Activity` is not `Sendable`, and its `update` and `end` are nonisolated async.
    // Calling them on an instance that lives on the main actor — held in a property, or
    // just looked up from main-actor code — sends it off the actor, and Swift 6 refuses
    // to compile that. So the lookup and the call happen together off the actor: only an
    // id and the content, which are both `Sendable`, cross over.

    @concurrent
    nonisolated private static func update(_ id: String,
                                           _ content: ActivityContent<ChargeActivityContentState>) async {
        await activity(id)?.update(content)
    }

    @concurrent
    nonisolated private static func end(_ id: String,
                                        _ content: ActivityContent<ChargeActivityContentState>?,
                                        dismissal: ActivityUIDismissalPolicy) async {
        await activity(id)?.end(content, dismissalPolicy: dismissal)
    }

    nonisolated private static func activity(_ id: String) -> Activity<ChargeActivityAttributes>? {
        Activity<ChargeActivityAttributes>.activities.first { $0.id == id }
    }
}
