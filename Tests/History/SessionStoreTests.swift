import Foundation
import Testing

@Suite("Session files")
struct SessionStoreTests {
    private let directory: TemporaryDirectory
    private let store: SessionStore

    init() throws {
        directory = try TemporaryDirectory()
        store = SessionStore(directory: directory.url)
    }

    @Test("With no files there are no sessions and nothing to say")
    func readsNothing() async throws {
        let loaded = try await store.load()
        #expect(loaded.sessions.isEmpty && loaded.warnings.isEmpty && !loaded.hasRecovered)
        #expect(try directory.files().isEmpty)
    }

    @Test("What was saved comes back, newest first")
    func roundTrips() async throws {
        let older = ChargeSession.finished(at: 0), newer = ChargeSession.finished(at: 9000)
        store.save(finished: [older, newer], open: nil)
        await store.settle()
        #expect(try await SessionStore(directory: directory.url).load().sessions == [newer, older])
        #expect(!directory.exists(SessionStore.openFile))
    }

    @Test("A session left open is recovered, closed at its last sample")
    func recoversOpenSession() async throws {
        let open = ChargeSession.open(at: 9000, lasting: 615), finished = ChargeSession.finished()
        store.save(finished: [finished], open: open)
        await store.settle()
        let loaded = try await store.load()
        #expect(loaded.hasRecovered)
        #expect(loaded.sessions == [open.closedAtLastSample(), finished])
    }

    @Test("Killed between the two writes, the session that had just ended is there once")
    func dropsDuplicate() async throws {
        let open = ChargeSession.open()
        store.save(open: open)
        await store.settle()
        var ended = open
        ended.end = open.start.addingTimeInterval(700)
        try JSONEncoder().encode([ended]).write(to: directory.file(SessionStore.finishedFile))
        let loaded = try await store.load()
        #expect(loaded.sessions == [ended])
        // So that the leftover is cleared away.
        #expect(loaded.hasRecovered)
    }

    @Test("Until 1.9 the open session was in the one file with the rest")
    func closesOpenSessionInOldFile() async throws {
        let open = ChargeSession.open(at: 9000, lasting: 615), finished = ChargeSession.finished()
        try JSONEncoder().encode([open, finished]).write(to: directory.file(SessionStore.finishedFile))
        let loaded = try await store.load()
        #expect(loaded.sessions == [open.closedAtLastSample(), finished])
        #expect(loaded.sessions.first?.duration == 615)
    }

    @Test("A file that cannot be decoded is moved aside once, and kept", arguments: [SessionStore.finishedFile, SessionStore.openFile])
    func setsAsideCorruptFile(name: String) async throws {
        try directory.write("broken", to: name)
        let loaded = try await store.load()
        let backup = try #require(try directory.files().first)
        #expect(loaded.sessions.isEmpty)
        #expect(loaded.warnings.count == 1)
        #expect(loaded.warnings.first?.contains(backup.lastPathComponent) == true)
        #expect(backup.lastPathComponent.hasPrefix(name.replacing(".json", with: ".corrupt-")))
        #expect(try Data(contentsOf: backup) == Data("broken".utf8))
        #expect(try await store.load().warnings.isEmpty)
        #expect(try directory.files().count == 1)
    }

    @Test("A corrupt open session does not cost the finished ones")
    func keepsFinishedBesideCorruptOpen() async throws {
        let finished = ChargeSession.finished()
        store.save(finished: [finished], open: nil)
        await store.settle()
        try directory.write("broken", to: SessionStore.openFile)
        let loaded = try await store.load()
        #expect(loaded.sessions == [finished])
        #expect(loaded.warnings.count == 1)
    }

    @Test("A file that is there and cannot be read is an error, and stays where it is", arguments: [SessionStore.finishedFile, SessionStore.openFile])
    func refusesUnreadableFile(name: String) async throws {
        try FileManager.default.createDirectory(at: directory.file(name), withIntermediateDirectories: true)
        await #expect(throws: (any Error).self) { try await store.load() }
        #expect(try directory.files().map(\.lastPathComponent) == [name])
    }

    @Test("Of a burst of saves the last one counts")
    func coalescesSaves() async throws {
        let sessions = (0..<20).map { ChargeSession.finished(at: Double($0) * 4000) }
        for count in 1...20 { store.save(finished: Array(sessions.prefix(count)), open: nil) }
        await store.settle()
        #expect(try await store.load().sessions.count == 20)
    }
}
