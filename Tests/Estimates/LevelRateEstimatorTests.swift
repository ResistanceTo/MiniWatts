import Foundation
import Testing

@Suite("Rate from the level")
struct LevelRateEstimatorTests {
    private var estimator = LevelRateEstimator()
    private var pack = 15.0

    /// One tick every ten seconds from `start` up to `end`, the level going up or down as `level` says.
    private mutating func feed(_ start: TimeInterval, _ end: TimeInterval, connected: Bool = true, charging: Bool = true,
                               cell: Tick.Rail? = nil, level: (TimeInterval) -> Int?) {
        for seconds in stride(from: start, to: end, by: 10) {
            estimator.add(Tick(seconds: seconds, connected: connected, charging: charging, percent: level(seconds), cell: cell).snapshot,
                          packWattHours: pack)
        }
    }

    @Test("Two changes of the level make a rate, one does not")
    mutating func needsTwoChanges() {
        // 1 % a minute of 15 Wh. The level it starts at says nothing about when that began.
        feed(0, 90) { 50 + Int(($0 + 30) / 60) }
        #expect(estimator.rate == nil)
        feed(90, 100) { 50 + Int(($0 + 30) / 60) }
        #expect(near(estimator.rate?.watts, 9))
        #expect(estimator.rate?.source == .level)
        #expect(estimator.rate?.forecast?.step == 1)
        #expect(estimator.rate?.forecast?.percent == 52)
    }

    @Test("A level that moves in fives gives the same rate")
    mutating func readsFivePercentSteps() {
        feed(0, 700) { 50 + Int($0 / 300) * 5 }
        #expect(near(estimator.rate?.watts, 9))
        #expect(estimator.rate?.forecast?.step == 5)
    }

    @Test("On battery the rate is negative and there is no forecast")
    mutating func measuresDischarge() {
        feed(0, 800, connected: false, charging: false) { 50 - Int($0 / 360) }
        #expect(near(estimator.rate?.watts, -1.5))
        #expect(estimator.rate?.forecast == nil)
        #expect(estimator.check == nil)
    }

    @Test("A short hole the level sat still through costs nothing")
    mutating func keepsLogAcrossShortHole() {
        // Unwatched from 70 to 110 s, with the change at 120 still to come.
        feed(0, 71) { 50 + Int($0 / 60) }
        feed(110, 121) { 50 + Int($0 / 60) }
        #expect(near(estimator.rate?.watts, 9))
    }

    @Test("A change inside a hole has no known time, so the log starts again and the estimate stays up")
    mutating func restartsLogWhenLevelMovedUnseen() {
        feed(0, 121) { 50 + Int($0 / 60) }
        #expect(near(estimator.rate?.watts, 9))
        // Away from 120 to 200 s; the level is one higher on return.
        feed(200, 231) { _ in 53 }
        #expect(near(estimator.rate?.watts, 9))
        // From here a percent takes two minutes. The first change is a start, the next an end.
        feed(240, 351) { _ in 54 }
        #expect(near(estimator.rate?.watts, 9))
        feed(360, 361) { _ in 55 }
        #expect(near(estimator.rate?.watts, 4.5))
    }

    @Test("A hole over two minutes, or a clock set back, throws everything away", arguments: [250, -60])
    mutating func forgetsAcrossLongHole(resumed: TimeInterval) {
        feed(0, 121) { 50 + Int($0 / 60) }
        #expect(estimator.rate != nil)
        feed(resumed, resumed + 1) { _ in 52 }
        #expect(estimator.rate == nil)
    }

    @Test("A missing level throws everything away")
    mutating func forgetsWithoutLevel() {
        feed(0, 121) { 50 + Int($0 / 60) }
        feed(130, 131) { _ in nil }
        #expect(estimator.rate == nil)
        #expect(estimator.check == nil)
    }

    @Test("What the level did during a hold says nothing about the drain after unplugging")
    mutating func separatesHoldFromBattery() {
        // Three hours at the limit, with one dip.
        feed(0, 10_800, charging: false) { $0 < 5000 ? 80 : 79 }
        #expect(estimator.rate == nil)
        // Then on battery, six minutes a percent: 1.5 W.
        feed(10_800, 10_800 + 370, connected: false, charging: false) { 79 - Int(($0 - 10_800) / 360) }
        #expect(estimator.rate == nil)
        feed(10_800 + 370, 10_800 + 730, connected: false, charging: false) { 79 - Int(($0 - 10_800) / 360) }
        #expect(near(estimator.rate?.watts, -1.5))
    }

    @Test("Only the last six changes count, so the rate follows a slower charge")
    mutating func followsRecentRate() {
        feed(0, 601) { 50 + Int($0 / 60) }
        #expect(near(estimator.rate?.watts, 9))
        feed(610, 600 + 6 * 120 + 1) { 60 + Int(($0 - 600) / 120) }
        #expect(near(estimator.rate?.watts, 4.5))
    }

    @Test("A pack energy changed in Settings counts from the next tick")
    mutating func followsPackEnergy() {
        feed(0, 121) { 50 + Int($0 / 60) }
        #expect(near(estimator.rate?.watts, 9))
        pack = 30
        feed(130, 131) { 50 + Int($0 / 60) }
        #expect(near(estimator.rate?.watts, 18))
    }

    @Test("The level is set against the cell sensors over the same stretch", arguments: [
        (4.5, .sensorsShort), (9, .agrees), (6.2, .inconclusive),
    ] as [(Double, LevelRateCheck.Verdict)])
    mutating func checksCellSensors(cellWatts: Double, verdict: LevelRateCheck.Verdict) {
        // Three changes, 60 to 240 s: a 3 % rise at 9 W by the level.
        feed(0, 181, cell: .init(4, cellWatts / 4)) { 50 + Int($0 / 60) }
        #expect(estimator.check == nil)
        feed(190, 241, cell: .init(4, cellWatts / 4)) { 50 + Int($0 / 60) }
        #expect(estimator.check?.verdict == verdict)
        #expect(near(estimator.check?.cellWatts, cellWatts))
        #expect(near(estimator.check?.levelWatts, 9))
        #expect(estimator.check?.percentRise == 3)
    }
}
