import Foundation

/// Keeps the charge history in Application Support, as two files: the finished sessions,
/// and the one in progress.
///
/// Two, because a charge is saved every thirty seconds and only the open session has
/// changed. With all of them in one file, a full history — sixty sessions of up to 1,500
/// samples, well over ten megabytes — was encoded and written out again each time, for as
/// long as the phone charged.
///
/// Everything happens on one serial queue, in the order it was asked for, and off the
/// main thread. Writes are coalesced: a save issued while one is already queued replaces
/// it, so a burst of calls costs one encode.
///
/// `@unchecked Sendable` because the checker cannot see the confinement: every mutable
/// member is touched only from inside `queue`.
nonisolated final class SessionStore: @unchecked Sendable {
    struct Loaded: Sendable {
        /// Finished sessions, newest first. The one a crash or a force quit left open is
        /// among them, closed at its last sample.
        var sessions: [ChargeSession]
        /// True when `sessions` holds something the history file does not.
        var hasRecovered = false
        /// What to tell a reader of Raw data, when a file could not be decoded.
        var warnings: [String] = []
    }

    private enum OpenSession {
        case write(ChargeSession)
        case remove
    }

    private let finishedFile: JSONFile<[ChargeSession]>
    private let openFile: JSONFile<ChargeSession>
    private let queue = DispatchQueue(label: "org.zhaohe.MiniWatts.sessions", qos: .utility)
    /// Guarded by `queue`. Each holds at most the newest pending write.
    private var pendingFinished: [ChargeSession]?
    private var pendingOpen: OpenSession?
    /// Guarded by `queue`. Told about a write that failed, and with nil once one succeeds.
    private var onProblem: (@Sendable (String?) -> Void)?

    init(directory: URL = .applicationSupportDirectory) {
        finishedFile = JSONFile(url: directory.appending(path: "charge-sessions.json"))
        openFile = JSONFile(url: directory.appending(path: "charge-session-open.json"))
    }

    func reportProblems(to handler: @escaping @Sendable (String?) -> Void) {
        queue.async { self.onProblem = handler }
    }

    /// Reads both files. Throws when one is there and cannot be read, in which case
    /// nothing may be saved: it would replace a history that is probably fine.
    func load() async throws -> Loaded {
        try await withCheckedThrowingContinuation { continuation in
            // Ahead of the queue's own priority: someone may be looking at History. At utility
            // a busy machine left the page saying there were no charges for over a minute.
            queue.async(qos: .userInitiated, flags: .enforceQoS) {
                continuation.resume(with: Result { try self.read() })
            }
        }
    }

    /// Replaces the finished sessions, and settles what the open file should hold
    /// afterwards. In that order: a session that has just ended is in the history before
    /// it leaves the open file, and `read()` drops the copy if both are found.
    func save(finished: [ChargeSession], open: ChargeSession?) {
        queue.async {
            self.pendingFinished = finished
            self.pendingOpen = open.map(OpenSession.write) ?? OpenSession.remove
            self.queue.async { self.drain() }
        }
    }

    func save(open: ChargeSession) {
        queue.async {
            self.pendingOpen = .write(open)
            self.queue.async { self.drain() }
        }
    }

    // MARK: On the queue

    private func read() throws -> Loaded {
        var loaded = Loaded(sessions: [])
        switch try finishedFile.read() {
        case .missing: break
        // Up to 1.9 the session in progress was kept in this file as well.
        case .value(let sessions): loaded.sessions = sessions.map { $0.closedAtLastSample() }
        case .setAside(let backup): loaded.warnings.append(Self.warning(backup))
        }
        switch try openFile.read() {
        case .missing: break
        case .value(let open):
            if !loaded.sessions.contains(where: { $0.id == open.id }) {
                loaded.sessions.append(open.closedAtLastSample())
            }
            loaded.hasRecovered = true
        case .setAside(let backup): loaded.warnings.append(Self.warning(backup))
        }
        loaded.sessions = loaded.sessions.filter(\.isWorthKeeping).sorted { $0.start > $1.start }
        return loaded
    }

    private static func warning(_ backup: URL) -> String {
        "Session history could not be decoded; the original was kept as \(backup.lastPathComponent)."
    }

    private func drain() {
        guard pendingFinished != nil || pendingOpen != nil else { return }
        do {
            if let finished = pendingFinished {
                try finishedFile.write(finished)
                pendingFinished = nil
            }
            switch pendingOpen {
            case .write(let session): try openFile.write(session)
            case .remove: try openFile.remove()
            case nil: break
            }
            pendingOpen = nil
            onProblem?(nil)
        } catch {
            // Whatever did not make it stays pending and goes with the next save.
            onProblem?("Session history could not be saved: \(error.localizedDescription)")
        }
    }
}
