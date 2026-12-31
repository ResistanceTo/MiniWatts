import Foundation

/// When the live activity is worth an update. Its reading moves every second; ActivityKit
/// is told every few.
nonisolated struct ActivityUpdatePolicy: Sendable {
    /// How long past an update its reading still counts as current. Updates go out
    /// every few seconds; this tolerates a couple of missed ones and no more.
    static let staleAfter: TimeInterval = 45
    /// Minimum spacing between updates.
    static let shortestInterval: TimeInterval = 5
    /// An update goes out at least this often, if only to push the stale date forward.
    static let longestInterval: TimeInterval = 20

    private var last: ChargeActivityContentState?

    /// Whether to send `state` now. A yes counts it as sent.
    mutating func shouldSend(_ state: ChargeActivityContentState) -> Bool {
        if let last {
            let elapsed = state.date.timeIntervalSince(last.date)
            // A negative wait is a clock set back, not a reason to stay quiet until it
            // catches up.
            if (0..<Self.shortestInterval).contains(elapsed) { return false }
            if (0..<Self.longestInterval).contains(elapsed), !state.differs(from: last) { return false }
        }
        last = state
        return true
    }

    /// The activity was started with this state, or has ended.
    mutating func reset(to state: ChargeActivityContentState?) { last = state }
}

/// When the widget's fallback file is written, and when WidgetKit is asked to refresh.
nonisolated struct WidgetPublishPolicy: Sendable {
    enum Action: Hashable, Sendable {
        case none
        case write
        case writeAndReload
    }

    /// Seconds between two writes when nothing the widget shows has changed.
    static let interval: TimeInterval = 60

    private var last: WidgetSnapshot?

    /// At most one write a minute, and at once with a refresh on a plug event or when the
    /// last finished charge has changed.
    mutating func action(for snapshot: WidgetSnapshot) -> Action {
        let changed = last?.reading.externalConnected != snapshot.reading.externalConnected
            || last?.lastSession != snapshot.lastSession
        let elapsed = last.map { snapshot.reading.date.timeIntervalSince($0.reading.date) } ?? .infinity
        // A negative wait is a clock set back, not a reason to stay quiet until it catches up.
        guard changed || elapsed < 0 || elapsed >= Self.interval else { return .none }
        last = snapshot
        return changed ? .writeAndReload : .write
    }
}
