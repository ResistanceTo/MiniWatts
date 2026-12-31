import Foundation
import Observation

/// The finished charges, newest first, and their copy on disk.
///
/// A class of its own rather than part of `PowerMonitor`, so that a view showing the
/// history depends on the history and not on the tick.
@Observable
final class ChargeHistory {
    /// Sessions kept; older ones are dropped oldest first.
    static let limit = 60

    private(set) var sessions: [ChargeSession] = []
    /// False until the files have been read. Nothing is written before then: a save that
    /// landed first would overwrite the whole history with whatever this run has.
    private(set) var isLoaded = false
    /// What went wrong with the files, for Raw data.
    var warnings: [String] { loadWarnings + [saveWarning].compactMap { $0 } }

    private var loadWarnings: [String] = []
    private var saveWarning: String?

    @ObservationIgnored private let store: SessionStore
    @ObservationIgnored private var isLoading = false
    /// Something changed before the load had finished.
    @ObservationIgnored private var needsSave = false
    /// The load is asynchronous, so a delete that lands while it is still in flight would
    /// otherwise have the file's contents merged back in on top of it a moment later.
    @ObservationIgnored private var discardsStored = false
    @ObservationIgnored private var open: ChargeSession?

    init(store: SessionStore = SessionStore()) {
        self.store = store
        store.reportProblems { [weak self] problem in
            Task { @MainActor in
                guard let self, self.saveWarning != problem else { return }
                self.saveWarning = problem
            }
        }
    }

    /// Reads the files and merges them in. Called again when an earlier attempt could not
    /// read them.
    func load() async {
        guard !isLoaded, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let stored = try await store.load()
            loadWarnings = stored.warnings
            if !discardsStored {
                // A charge may have started and finished while the file was being read, so
                // merge rather than assign, keeping whatever this run has already recorded.
                let known = Set(sessions.map(\.id) + [open?.id].compactMap { $0 })
                sessions = trimmed(sessions + stored.sessions.filter { !known.contains($0.id) })
            }
            isLoaded = true
            if needsSave || stored.hasRecovered || discardsStored { save() }
        } catch {
            loadWarnings = ["Session history could not be read, so nothing is being saved: \(error.localizedDescription)"]
        }
    }

    /// Adds a charge that has just ended, if it is worth keeping. Saved either way: the
    /// session was on disk as the open one, and has to leave it even when it is dropped.
    func finish(_ session: ChargeSession) {
        open = nil
        if session.isWorthKeeping { sessions = trimmed(sessions + [session]) }
        save()
    }

    /// Puts the charge in progress on disk, so that a crash costs at most the time since.
    func saveOpen(_ session: ChargeSession?) {
        open = session
        guard isLoaded else { return }
        if needsSave { save() } else if let session { store.save(open: session) }
    }

    func delete(_ session: ChargeSession) {
        sessions.removeAll { $0.id == session.id }
        save()
    }

    /// Removes everything, the charge in progress included.
    func deleteAll() {
        if !isLoaded { discardsStored = true }
        sessions.removeAll()
        open = nil
        save()
    }

    private func save() {
        needsSave = !isLoaded
        if isLoaded { store.save(finished: sessions, open: open) }
    }

    private func trimmed(_ sessions: [ChargeSession]) -> [ChargeSession] {
        Array(sessions.sorted { $0.start > $1.start }.prefix(Self.limit))
    }

    /// Every recorded session on the same adapter that produced a path-resistance
    /// fit, including this one, lowest resistance first.
    ///
    /// This is the comparison the number is actually for. A path resistance on its
    /// own is hard to judge — it carries the charger's regulation and both sets of
    /// contacts as well as the cable — but the same charger measured through two
    /// cables differs only by the cable and the plugs, so the difference between two
    /// rows here is the thing a user can act on.
    ///
    /// Matched on the adapter's own name, which is hardware and is compared verbatim.
    /// Wireless sessions are excluded: there is no cable in them to compare.
    func pathFitsSharingAdapter(with session: ChargeSession) -> [ChargeSession] {
        // This session has to be in the comparison for the comparison to be about it.
        // Without a fit of its own it would be a list of other sessions under a
        // heading that claims to say something about this one.
        guard let adapter = session.adapterName, !session.isWireless,
              session.pathMilliohms != nil else { return [] }
        let matching = sessions.filter {
            $0.adapterName == adapter && !$0.isWireless && $0.pathMilliohms != nil
        }
        // One row is not a comparison; it is the same number again.
        guard matching.count > 1 else { return [] }
        return matching.sorted { ($0.pathMilliohms ?? 0) < ($1.pathMilliohms ?? 0) }
    }
}
