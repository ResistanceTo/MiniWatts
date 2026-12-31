import Foundation
import Testing

@Suite("Charge history")
struct ChargeHistoryTests {
    private let directory: TemporaryDirectory
    private let store: SessionStore
    private let history: ChargeHistory

    init() throws {
        directory = try TemporaryDirectory()
        store = SessionStore(directory: directory.url)
        history = ChargeHistory(store: store)
    }

    /// What another launch would find.
    private func onDisk() async throws -> SessionStore.Loaded {
        await store.settle()
        return try await SessionStore(directory: directory.url).load()
    }

    private func write(_ sessions: [ChargeSession]) throws {
        try JSONEncoder().encode(sessions).write(to: directory.file(SessionStore.finishedFile))
    }

    @Test("A first launch loads nothing and writes nothing")
    func startsEmpty() async throws {
        await history.load()
        await store.settle()
        #expect(history.isLoaded && history.sessions.isEmpty && history.warnings.isEmpty)
        #expect(try directory.files().isEmpty)
    }

    @Test("A finished charge is kept and leaves the open file")
    func finishes() async throws {
        await history.load()
        var session = ChargeSession.open()
        history.saveOpen(session)
        await store.settle()
        #expect(directory.exists(SessionStore.openFile))
        session.end = session.start.addingTimeInterval(700)
        history.finish(session)
        #expect(history.sessions == [session])
        let stored = try await onDisk()
        #expect(stored.sessions == [session] && !stored.hasRecovered)
    }

    @Test("One that is not worth keeping leaves the open file as well")
    func dropsWorthless() async throws {
        await history.load()
        let session = ChargeSession.open(from: 50, to: 50)
        history.saveOpen(session)
        await store.settle()
        #expect(directory.exists(SessionStore.openFile))
        history.finish(session)
        await store.settle()
        #expect(history.sessions.isEmpty)
        #expect(!directory.exists(SessionStore.openFile))
    }

    @Test("A session recovered from a crash moves into the history on disk")
    func adoptsRecovered() async throws {
        let open = ChargeSession.open(lasting: 615)
        store.save(open: open)
        await store.settle()
        await history.load()
        #expect(history.sessions == [open.closedAtLastSample()])
        await store.settle()
        #expect(!directory.exists(SessionStore.openFile))
        #expect(try await onDisk().sessions == [open.closedAtLastSample()])
    }

    @Test("A history that cannot be read is not written over, and is read once it can be")
    func waitsForUnreadableFile() async throws {
        let path = directory.file(SessionStore.finishedFile)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        await history.load()
        #expect(!history.isLoaded)
        #expect(history.warnings.count == 1)
        let fresh = ChargeSession.finished(at: 9000)
        history.finish(fresh)
        history.saveOpen(.open(at: 20_000))
        await store.settle()
        #expect(try directory.files().map(\.lastPathComponent) == [SessionStore.finishedFile])

        // As after the first unlock: the same launch tries again.
        try FileManager.default.removeItem(at: path)
        let old = ChargeSession.finished()
        try write([old])
        await history.load()
        #expect(history.isLoaded && history.warnings.isEmpty)
        #expect(history.sessions == [fresh, old])
        let stored = try await onDisk()
        #expect(stored.sessions.map(\.start) == [20_000, 9000, 0].map { Tick.start.addingTimeInterval($0) })
        #expect(stored.hasRecovered)
    }

    @Test("A corrupt history is set aside, said so, and the next charge starts a new one")
    func replacesCorruptFile() async throws {
        try directory.write("broken", to: SessionStore.finishedFile)
        await history.load()
        #expect(history.isLoaded && history.warnings.count == 1)
        let session = ChargeSession.finished()
        history.finish(session)
        #expect(try await onDisk().sessions == [session])
        #expect(try directory.files(startingWith: "charge-sessions.corrupt-").count == 1)
    }

    @Test("A charge that ended while the file was being read is merged with it")
    func mergesDuringLoad() async throws {
        let old = ChargeSession.finished(), fresh = ChargeSession.finished(at: 9000)
        try write([old])
        let loading = Task { await history.load() }
        await Task.yield()
        history.finish(fresh)
        await loading.value
        #expect(history.sessions == [fresh, old])
        #expect(try await onDisk().sessions == [fresh, old])
    }

    @Test("Deleting everything while the file is being read deletes what is in it", arguments: [false, true])
    func deletesDuringLoad(hasStarted: Bool) async throws {
        try write([.finished(), .finished(at: 9000)])
        let loading = Task { await history.load() }
        if hasStarted { await Task.yield() }
        history.deleteAll()
        await loading.value
        #expect(history.sessions.isEmpty)
        #expect(try await onDisk().sessions.isEmpty)
    }

    @Test("Deleting one or all of them reaches the disk")
    func deletes() async throws {
        let sessions = [ChargeSession.finished(at: 9000), .finished()]
        try write(sessions)
        await history.load()
        history.saveOpen(.open(at: 20_000))
        history.delete(sessions[0])
        #expect(history.sessions == [sessions[1]])
        #expect(try await onDisk().sessions.map(\.start) == [20_000, 0].map { Tick.start.addingTimeInterval($0) })
        history.deleteAll()
        #expect(try await onDisk().sessions.isEmpty)
        #expect(!directory.exists(SessionStore.openFile))
    }

    @Test("Sixty sessions are kept, in memory as on disk, and the oldest go first")
    func keepsLimit() async throws {
        let sessions = (0..<62).map { ChargeSession.finished(at: Double($0) * 4000) }
        try write(Array(sessions.prefix(61)))
        await history.load()
        #expect(history.sessions.count == ChargeHistory.limit)
        #expect(history.sessions.last == sessions[1])
        history.finish(sessions[61])
        #expect(history.sessions.map(\.id) == sessions[2...].reversed().map(\.id))
        #expect(try await onDisk().sessions.map(\.id) == history.sessions.map(\.id))
        // The one in progress does not count against them.
        history.saveOpen(.open(at: 999_000))
        #expect(try await onDisk().sessions.count == ChargeHistory.limit + 1)
    }

    @Test("A write that fails is said, and goes with the next one that works")
    func reportsFailedSave() async throws {
        await history.load()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.url.path)
        let session = ChargeSession.finished()
        history.finish(session)
        await store.settle()
        await waitForWarnings { !$0.isEmpty }
        #expect(history.warnings.first?.hasPrefix("Session history could not be saved") == true)

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.url.path)
        history.saveOpen(.open(at: 9000))
        #expect(try await onDisk().sessions.contains(session))
        await waitForWarnings { $0.isEmpty }
        #expect(history.warnings.isEmpty)
    }

    /// The store tells the history on the main actor, a turn or two after the write.
    private func waitForWarnings(_ condition: ([String]) -> Bool) async {
        for _ in 0..<1000 where !condition(history.warnings) { await Task.yield() }
    }

    @Test("Resistances are compared across the cables of one charger")
    func comparesPathFits() async {
        await history.load()
        func session(_ start: TimeInterval, milliohms: Double?, adapter: String? = "A", wireless: Bool = false) -> ChargeSession {
            var session = ChargeSession.finished(at: start, adapter: adapter)
            session.pathMilliohms = milliohms
            session.isWireless = wireless
            return session
        }
        let first = session(0, milliohms: 300), second = session(4000, milliohms: 120)
        let others = [session(8000, milliohms: 90, adapter: "B"), session(12_000, milliohms: nil),
                      session(16_000, milliohms: 50, wireless: true), session(20_000, milliohms: 70, adapter: nil)]
        for session in others + [first] { history.finish(session) }
        // One row is no comparison.
        #expect(history.pathFitsSharingAdapter(with: first).isEmpty)
        history.finish(second)
        #expect(history.pathFitsSharingAdapter(with: first) == [second, first])
        for session in others { #expect(history.pathFitsSharingAdapter(with: session).isEmpty) }
        // A write still queued would put the directory back after it has been removed.
        await store.settle()
    }
}
