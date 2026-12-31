import Foundation
import Testing

@Suite("Recording a charge")
struct SessionRecorderTests {
    private var recorder = SessionRecorder()

    /// Feeds a tick every `step` seconds and returns the sessions that ended on the way.
    @discardableResult
    private mutating func feed(_ seconds: ClosedRange<Double>, every step: Double = 1, isThrottling: Bool = false,
                               pathFit: PathResistanceEstimate? = nil,
                               _ tick: (Double) -> Tick = { _ in Tick(input: .init(9, 2), cell: .init(4, 3), adapter: Charger.usbC20W) }) -> [ChargeSession] {
        stride(from: seconds.lowerBound, through: seconds.upperBound, by: step).compactMap { second in
            var tick = tick(second)
            tick.seconds = second
            return recorder.add(tick.snapshot, isThrottling: isThrottling, pathFit: pathFit)
        }
    }

    private mutating func unplug(at seconds: Double) -> ChargeSession? {
        feed(seconds...seconds) { _ in Tick(connected: false) }.first
    }

    @Test("A session runs from the plug to the last tick that saw a charger")
    mutating func recordsCharge() throws {
        #expect(feed(0...60).isEmpty)
        #expect(recorder.session?.end == nil)
        let ended = unplug(at: 61)
        let session = try #require(ended)
        #expect(session.start == Tick.start)
        #expect(session.duration == 60)
        #expect(session.totals.integratedSeconds == 60)
        #expect(session.peakInputWatts == 18 && session.peakBatteryWatts == 12)
        #expect(session.samples.map(\.offset) == Array(stride(from: 0, through: 60, by: 5)))
        #expect(recorder.session == nil)
        #expect(unplug(at: 62) == nil)
    }

    @Test("The name, the level and the wireless flag may come a tick late")
    mutating func fillsInLate() throws {
        feed(0...0) { _ in Tick(percent: nil) }
        #expect(recorder.session?.adapterName == nil)
        feed(1...10) { _ in Tick(percent: 47, coilVolts: 12, adapter: ["Name": "MagSafe Charger", "Watts": 25]) }
        let session = try #require(recorder.session)
        #expect(session.adapterName == "MagSafe Charger")
        #expect(session.adapterRatedWatts == 25)
        #expect(session.isWireless)
        #expect(session.startPercent == 47 && session.endPercent == 47)
        #expect(session.gainedPercent == 0)
    }

    @Test("What was filled in is not overwritten")
    mutating func keepsFirstName() {
        feed(0...10)
        feed(11...20) { _ in Tick(percent: 52, adapter: Charger.usbC35W) }
        #expect(recorder.session?.adapterName == "20W USB-C Power Adapter")
        #expect(recorder.session?.adapterRatedWatts == 20)
        #expect(recorder.session?.startPercent == 50 && recorder.session?.endPercent == 52)
    }

    @Test("A sample taken before the level is known does not say 0 %")
    mutating func neverSamplesUnknownLevel() {
        feed(0...0) { _ in Tick(percent: nil) }
        feed(1...10) { _ in Tick(percent: 47) }
        #expect(recorder.session?.samples.contains { $0.percent == 0 } == false)
    }

    @Test("A level that goes missing holds at the last one")
    mutating func holdsLevel() {
        feed(0...10) { _ in Tick(percent: 47) }
        feed(11...20) { _ in Tick(percent: nil) }
        #expect(recorder.session?.endPercent == 47)
        #expect(recorder.session?.samples.map(\.percent) == Array(repeating: 47, count: 5))
    }

    @Test("Time in the background on one charger is part of the session, and not of what was measured")
    mutating func spansSuspension() throws {
        feed(0...30)
        #expect(feed(3630...3660).isEmpty)
        let ended = unplug(at: 3661)
        let session = try #require(ended)
        #expect(session.duration == 3660)
        #expect(session.totals.integratedSeconds == 60)
    }

    @Test("Unplugged while in the background, it ends where it was last seen charging")
    mutating func endsAtLastSight() {
        feed(0...30)
        #expect(unplug(at: 7200)?.duration == 30)
    }

    @Test("Another charger after a hole is another charge")
    mutating func splitsOnSwappedCharger() throws {
        feed(0...30)
        let finished = feed(3600...3600) { _ in Tick(adapter: Charger.usbC35W) }
        #expect(finished.count == 1)
        #expect(finished.first?.duration == 30)
        #expect(finished.first?.adapterName == "20W USB-C Power Adapter")
        #expect(recorder.session?.start == Tick.start.addingTimeInterval(3600))
        #expect(recorder.session?.adapterName == "35W Dual USB-C Power Adapter")
    }

    @Test("A charger that has not named itself again yet is not another one")
    mutating func waitsForIdentity() {
        feed(0...30)
        #expect(feed(3600...3600) { _ in Tick() }.isEmpty)
        #expect(recorder.session?.start == Tick.start)
    }

    @Test("A level over five points lower after a hole means the phone was taken off", arguments: [(45, false), (44, true)])
    mutating func splitsOnDroppedLevel(percent: Int, splits: Bool) {
        feed(0...30)
        #expect(feed(3600...3600) { _ in Tick(percent: percent, adapter: Charger.usbC20W) }.isEmpty == !splits)
        #expect(recorder.session?.startPercent == (splits ? 44 : 50))
    }

    @Test("Without a hole the same drop is a weak charger under load")
    mutating func toleratesWatchedDrop() {
        feed(0...30)
        #expect(feed(31...31) { _ in Tick(percent: 40, adapter: Charger.usbC20W) }.isEmpty)
    }

    @Test("A long charge is thinned in place and stays evenly spaced")
    mutating func thinsTwice() throws {
        // 1,501 points at five seconds, then 750 more at ten: each time every other one goes.
        feed(0...7495, every: 5)
        #expect(recorder.session?.samples.count == 1500)
        feed(7500...7500, every: 5)
        #expect(recorder.session?.samples.count == 751)
        feed(7505...15_000, every: 5)
        let samples = try #require(recorder.session).samples
        #expect(samples.count == 751)
        #expect(samples.first?.offset == 0 && samples.last?.offset == 15_000)
        #expect(Set(zip(samples, samples.dropFirst()).map { $1.offset - $0.offset }) == [20])
        // The energy does not go by the points.
        #expect(near(recorder.session?.totals.integratedSeconds, 15_000))
    }

    @Test("A clock set back an hour neither repeats an offset nor stops the sampling")
    mutating func survivesClockSetBack() throws {
        feed(0...60)
        #expect(feed((-3540)...(-3480)).isEmpty)
        let ended = unplug(at: -3479)
        let session = try #require(ended)
        #expect(session.duration == 120)
        #expect(session.totals.integratedSeconds == 120)
        let offsets = session.samples.map(\.offset)
        #expect(offsets == Array(stride(from: 0, through: 120, by: 5)))
    }

    @Test("Throttled time is what was watched of it")
    mutating func countsThrottling() {
        feed(0...10, isThrottling: true)
        feed(11...20)
        feed(3600...3605, isThrottling: true)
        #expect(recorder.session?.throttledSeconds == 15)
        #expect(recorder.session?.samples.map(\.throttled) == [true, true, true, false, false, true, true])
    }

    @Test("The fit is taken on every tick, since a session may end without another reading")
    mutating func recordsPathFit() {
        let fit = PathResistanceEstimate(milliohms: 200, sampleCount: 30, currentSpread: 1, fitQuality: 1)
        feed(0...5, pathFit: fit)
        #expect(unplug(at: 4000)?.pathMilliohms == 200)
    }

    @Test("Discarded in mid-charge, the next tick starts another")
    mutating func discards() {
        feed(0...30)
        recorder.discard()
        #expect(recorder.session == nil)
        #expect(feed(31...31).isEmpty)
        #expect(recorder.session?.start == Tick.start.addingTimeInterval(31))
        #expect(recorder.session?.totals.integratedSeconds == 0)
    }
}
