import Foundation
import Testing

@Suite("Keeping the app alive through a charge")
struct KeepAlivePolicyTests {
    private var policy = KeepAlivePolicy()

    private func charging(_ seconds: TimeInterval) -> PowerSnapshot { Tick(seconds: seconds).snapshot }
    private func unplugged(_ seconds: TimeInterval) -> PowerSnapshot { Tick(seconds: seconds, connected: false).snapshot }
    /// At an 80 % limit: plugged in and taking nothing.
    private func idle(_ seconds: TimeInterval) -> PowerSnapshot {
        Tick(seconds: seconds, charging: false, percent: 80, cell: .init(4.1, 0)).snapshot
    }

    private mutating func action(_ snapshot: PowerSnapshot, _ playback: KeepAlivePolicy.Playback, isEnabled: Bool = true,
                                 inBackground: Bool = false, mayStart: Bool = true) -> KeepAlivePolicy.Action {
        policy.action(for: snapshot, playback: playback, isEnabled: isEnabled, inBackground: inBackground, mayStart: mayStart)
    }

    @Test("It starts on a charger, switched on, when iOS would let it")
    mutating func starts() {
        #expect(action(charging(0), .off, isEnabled: false) == .none)
        #expect(action(charging(1), .off, inBackground: true, mayStart: false) == .none)
        #expect(action(unplugged(2), .off) == .none)
        #expect(action(charging(3), .off) == .start)
        #expect(action(charging(4), .running) == .none)
    }

    @Test("A refused start is tried again after ten seconds, clock set back or not")
    mutating func retriesStart() {
        #expect(action(charging(0), .off) == .start)
        #expect(action(charging(9), .off) == .none)
        #expect(action(charging(10), .off) == .start)
        #expect(action(charging(-3600), .off) == .start)
    }

    @Test("It stops five seconds after the charger goes, in front or not", arguments: [false, true])
    mutating func stopsAfterUnplug(inBackground: Bool) {
        #expect(action(unplugged(0), .running, inBackground: inBackground) == .none)
        #expect(action(unplugged(4), .running, inBackground: inBackground) == .none)
        #expect(action(unplugged(5), .running, inBackground: inBackground) == .stop)
    }

    @Test("A cable that is only reseated does not stop it")
    mutating func ridesOverReseat() {
        #expect(action(unplugged(0), .running) == .none)
        #expect(action(charging(4), .running) == .none)
        #expect(action(unplugged(5), .running) == .none)
        #expect(action(unplugged(9), .running) == .none)
        #expect(action(unplugged(10), .running) == .stop)
    }

    @Test("In the background it gives up after three minutes of taking no charge")
    mutating func stopsWhenIdleInBackground() {
        #expect(action(idle(0), .running, inBackground: true) == .none)
        #expect(action(idle(179), .running, inBackground: true) == .none)
        #expect(action(idle(180), .running, inBackground: true) == .stop)
    }

    @Test("In front it does not, but it stops as soon as the app leaves")
    mutating func waitsInFront() {
        #expect(action(idle(0), .running) == .none)
        #expect(action(idle(600), .running) == .none)
        #expect(action(idle(601), .running, inBackground: true) == .stop)
    }

    @Test("A pause in the charge starts the three minutes again")
    mutating func restartsIdleCount() {
        #expect(action(idle(0), .running, inBackground: true) == .none)
        #expect(action(charging(100), .running, inBackground: true) == .none)
        #expect(action(idle(110), .running, inBackground: true) == .none)
        #expect(action(idle(280), .running, inBackground: true) == .none)
        #expect(action(idle(290), .running, inBackground: true) == .stop)
    }

    @Test("It does not start for a phone that has long been held, until it charges again")
    mutating func waitsForCharge() {
        #expect(action(idle(0), .off, isEnabled: false) == .none)
        #expect(action(idle(200), .off) == .none)
        #expect(action(charging(201), .off) == .start)
    }

    @Test("Stopped for taking no charge, it stays stopped though iOS would let it start")
    mutating func staysStoppedWhileHeld() {
        // The floating meter being up is what lets it start from the background.
        #expect(action(idle(0), .running, inBackground: true) == .none)
        #expect(action(idle(180), .running, inBackground: true) == .stop)
        #expect(action(idle(181), .off, inBackground: true) == .none)
        #expect(action(idle(600), .off, inBackground: true) == .none)
        #expect(action(charging(601), .off, inBackground: true) == .start)
    }

    @Test("Switched off, it stops at once")
    mutating func stopsWhenDisabled() {
        #expect(action(charging(0), .running, isEnabled: false) == .stop)
        #expect(action(charging(1), .interrupted, isEnabled: false) == .stop)
    }

    @Test("After an interruption it tries to pick up again every ten seconds")
    mutating func resumes() {
        #expect(action(charging(0), .off) == .start)
        #expect(action(charging(5), .interrupted) == .none)
        #expect(action(charging(10), .interrupted) == .resume)
        #expect(action(charging(11), .interrupted) == .none)
        #expect(action(charging(20), .interrupted) == .resume)
        // Unless there is nothing left to watch.
        #expect(action(unplugged(30), .interrupted) == .resume)
        #expect(action(unplugged(35), .interrupted) == .stop)
    }
}
