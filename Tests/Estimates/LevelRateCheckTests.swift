import Foundation
import Testing

@Suite("Level against sensors")
struct LevelRateCheckTests {
    private func check(levelWatts: Double = 10, rise: Int = 5, span: TimeInterval = 300, cellWatts: Double = 10,
                       watched: TimeInterval = 300) -> LevelRateCheck? {
        LevelRateCheck(levelWatts: levelWatts, percentRise: rise, span: span,
                       cellWattHours: cellWatts * watched / 3600, watched: watched, packWattHours: 21.75)
    }

    @Test("The bands are wide, because the inputs are coarse", arguments: [
        (2.0, .sensorsShort), (1.6, .sensorsShort), (1.59, .inconclusive), (1.31, .inconclusive), (1.3, .agrees),
        (1.0, .agrees), (0.7, .agrees), (0.69, .inconclusive),
    ] as [(Double, LevelRateCheck.Verdict)])
    func judgesRatio(ratio: Double, verdict: LevelRateCheck.Verdict) {
        // Eight watts and an hour divide without rounding, so the edges are the edges.
        let check = LevelRateCheck(levelWatts: ratio * 8, percentRise: 5, span: 3600, cellWattHours: 8, watched: 3600, packWattHours: 21.75)
        #expect(check?.verdict == verdict)
    }

    @Test("A stretch that cannot say anything gives no check")
    func refusesThinStretches() {
        #expect(check() != nil)
        #expect(check(rise: 2) == nil)
        #expect(check(rise: 3) != nil)
        #expect(check(span: 89, watched: 89) == nil)
        #expect(check(span: 90, watched: 90) != nil)
        // At least nine tenths of it watched.
        #expect(check(watched: 270) != nil)
        #expect(check(watched: 269) == nil)
        #expect(check(cellWatts: 0.99) == nil)
        #expect(check(cellWatts: 0) == nil)
        #expect(check(levelWatts: 0) == nil)
        #expect(check(levelWatts: -3) == nil)
    }

    @Test("The cell's figure is its mean over the time it was watched")
    func averagesWatchedTime() {
        #expect(near(check(cellWatts: 12, watched: 280)?.cellWatts, 12))
    }
}
