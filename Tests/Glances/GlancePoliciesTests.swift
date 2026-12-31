import Foundation
import Testing

@Suite("Updating the live activity")
struct ActivityUpdatePolicyTests {
    private var policy = ActivityUpdatePolicy()

    private func state(_ seconds: TimeInterval, watts: Double = 18, metric: LiveActivityMetric = .chargingPower) -> ChargeActivityContentState {
        ChargeActivityContentState(Tick(seconds: seconds, input: .init(9, watts / 9), adapter: Charger.usbC20W).snapshot,
                                   selectedMetric: metric, temperatureUnit: .celsius)
    }

    @Test("A change goes out at most every five seconds")
    mutating func spacesUpdates() {
        #expect(policy.shouldSend(state(0)) == true)
        #expect(policy.shouldSend(state(4, watts: 12)) == false)
        #expect(policy.shouldSend(state(5, watts: 12)) == true)
        #expect(policy.shouldSend(state(9, watts: 18)) == false)
    }

    @Test("Without a change it goes out every twenty, to push the stale date forward")
    mutating func sendsHeartbeat() {
        #expect(policy.shouldSend(state(0)) == true)
        #expect(policy.shouldSend(state(5)) == false)
        #expect(policy.shouldSend(state(19)) == false)
        #expect(policy.shouldSend(state(20)) == true)
        #expect(policy.shouldSend(state(39)) == false)
    }

    @Test("The wait counts from the last one sent, not the last one offered")
    mutating func countsFromLastSent() {
        #expect(policy.shouldSend(state(0)) == true)
        for second in 1...4 { #expect(policy.shouldSend(state(Double(second), watts: Double(second))) == false) }
        #expect(policy.shouldSend(state(5, watts: 5)) == true)
    }

    @Test("A clock set back does not silence it")
    mutating func survivesClockSetBack() {
        #expect(policy.shouldSend(state(3600)) == true)
        #expect(policy.shouldSend(state(0)) == true)
        #expect(policy.shouldSend(state(1)) == false)
    }

    @Test("The state it was started with counts as sent, and after the end the next one is the first")
    mutating func resets() {
        policy.reset(to: state(0))
        #expect(policy.shouldSend(state(4, watts: 12)) == false)
        policy.reset(to: nil)
        #expect(policy.shouldSend(state(4, watts: 12)) == true)
    }

    @Test("A reading that still rounds to the same decimal is no change")
    func comparesAtOneDecimal() {
        #expect(!state(0, watts: 18.04).differs(from: state(0, watts: 18)))
        #expect(state(0, watts: 18.06).differs(from: state(0, watts: 18)))
        #expect(state(0, metric: .socTemperature).differs(from: state(0)))
        var lost = state(0)
        lost.reading.watts = nil
        #expect(lost.differs(from: state(0)) && state(0).differs(from: lost))
        #expect(!lost.differs(from: lost))
    }
}

@Suite("Writing the widget's fallback")
struct WidgetPublishPolicyTests {
    private var policy = WidgetPublishPolicy()

    private func snapshot(_ seconds: TimeInterval, connected: Bool = true, percent: Int = 50,
                          session: WidgetSnapshot.Session? = nil) -> WidgetSnapshot {
        WidgetSnapshot(reading: ChargeReading(Tick(seconds: seconds, connected: connected, percent: percent).snapshot), lastSession: session)
    }

    private let session = WidgetSnapshot.Session(startPercent: 20, endPercent: 80, storedWattHours: 9, efficiencyPercent: 80)

    @Test("Once a minute, whatever the reading does")
    mutating func writesOnceAMinute() {
        #expect(policy.action(for: snapshot(0)) == .writeAndReload)
        #expect(policy.action(for: snapshot(1, percent: 51)) == .none)
        #expect(policy.action(for: snapshot(59)) == .none)
        #expect(policy.action(for: snapshot(60)) == .write)
        #expect(policy.action(for: snapshot(119)) == .none)
        #expect(policy.action(for: snapshot(120)) == .write)
    }

    @Test("At once, with a refresh, on a plug event and for a finished charge")
    mutating func reloadsOnEvents() {
        #expect(policy.action(for: snapshot(0, connected: false)) == .writeAndReload)
        #expect(policy.action(for: snapshot(1)) == .writeAndReload)
        #expect(policy.action(for: snapshot(2, connected: false, session: session)) == .writeAndReload)
        #expect(policy.action(for: snapshot(3, connected: false, session: session)) == .none)
        // Deleted from the history again.
        #expect(policy.action(for: snapshot(4, connected: false)) == .writeAndReload)
    }

    @Test("A clock set back does not silence it")
    mutating func survivesClockSetBack() {
        #expect(policy.action(for: snapshot(3600)) == .writeAndReload)
        #expect(policy.action(for: snapshot(0)) == .write)
    }
}
