import Foundation
import Testing

@Suite("Charge forecast from the level")
struct LevelForecastTests {
    /// Typed, so that a comparison with an optional time is one of times.
    private let minute: TimeInterval = 60

    private func forecast(_ changes: [(TimeInterval, Int)]) -> ChargeForecast? {
        ChargeForecast(levelChanges: changes.map { (Tick.start.addingTimeInterval($0), $1) })
    }

    private func seconds(_ forecast: ChargeForecast?, to target: Int, from level: Int, after: TimeInterval) -> TimeInterval? {
        forecast?.secondsRemaining(to: target, from: level, at: Tick.start.addingTimeInterval(after))
    }

    @Test("Below 80 % the measured rate is carried forward, above it the curve makes it slower")
    func forecastsBothTargets() {
        let forecast = forecast([(0, 50), (60, 51)])
        #expect(seconds(forecast, to: 80, from: 51, after: 60) == 29 * minute)
        // 80 to 100 costs 57.5 units: 10 × 2 + 5 × 3 + 5 × 4.5.
        #expect(seconds(forecast, to: 100, from: 51, after: 60) == (29 + 57.5) * minute)
    }

    @Test("50 to 80 % in 27 minutes means about 52 for the rest")
    func matchesReportedPhones() {
        let forecast = forecast([(0, 50), (27 * 60, 80)])
        #expect(near(seconds(forecast, to: 100, from: 80, after: 27 * 60).map { $0 / 60 }, 51.75))
    }

    @Test("Time at the present level comes off, but no more than one step takes")
    func takesOffElapsedTime() {
        let ones = forecast([(0, 50), (60, 51)])
        #expect(seconds(ones, to: 80, from: 51, after: 90) == 28.5 * minute)
        #expect(seconds(ones, to: 80, from: 51, after: 1000) == 28 * minute)
        // In fives a step is five times as long.
        let fives = forecast([(0, 50), (300, 55), (600, 60)])
        #expect(fives?.step == 5)
        #expect(seconds(fives, to: 80, from: 60, after: 800) == 1000)
        #expect(seconds(fives, to: 80, from: 60, after: 5000) == 900)
        // A clock set back adds nothing.
        #expect(seconds(ones, to: 80, from: 51, after: -100) == 29 * minute)
    }

    @Test("Nothing comes off for a level the forecast did not see arrive")
    func keepsWholeTimeForUnknownArrival() {
        #expect(seconds(forecast([(0, 50), (60, 51)]), to: 80, from: 55, after: 500) == 25 * minute)
    }

    @Test("A rate measured past 80 % is not taken for the full rate")
    func weighsMeasuredStretch() {
        #expect(forecast([(0, 84), (120, 85)])?.secondsPerUnit == 60)
        #expect(forecast([(0, 79), (180, 81)])?.secondsPerUnit == 60)
    }

    @Test("At the target there is nothing left")
    func endsAtTarget() {
        #expect(seconds(forecast([(0, 79), (60, 80)]), to: 80, from: 80, after: 60) == 0)
        #expect(seconds(forecast([(0, 79), (60, 80)]), to: 80, from: 85, after: 60) == 0)
    }

    @Test("One change, a level that fell and a rise in no time are no forecast")
    func refusesWithoutRise() {
        #expect(forecast([]) == nil)
        #expect(forecast([(0, 50)]) == nil)
        #expect(forecast([(0, 50), (60, 50)]) == nil)
        #expect(forecast([(0, 50), (60, 49)]) == nil)
        #expect(forecast([(60, 50), (60, 51)]) == nil)
    }
}

@Suite("Charge forecast from the gauge")
struct GaugeForecastTests {
    /// One sample a minute, gaining `rise` raw points each, at the levels given.
    private func forecast(levels: [Int], raw: Double, rise: Double) -> ChargeForecast? {
        ChargeForecast(milliampHourSamples: levels.enumerated().map { index, level in
            (Tick.start.addingTimeInterval(Double(index) * 60), level, raw + Double(index) * rise,
             3000 + Int((Double(index) * rise * 50).rounded()))
        })
    }

    private func seconds(_ forecast: ChargeForecast?, to target: Int, from level: Int, after: TimeInterval) -> Int? {
        forecast.map { Int($0.secondsRemaining(to: target, from: level, at: Tick.start.addingTimeInterval(after)).rounded()) }
    }

    @Test("The mAh give the rate and the level gives the place")
    func countsFromLevel() {
        // A point a minute; the level has just reached 72 while the mAh say 70.2 %.
        // Eight minutes to 80 on the status bar, not nearly ten.
        let below = forecast(levels: [70, 71, 72], raw: 68.2, rise: 1)
        #expect(below?.percent == 72)
        #expect(seconds(below, to: 80, from: 72, after: 120) == 480)
        #expect(seconds(below, to: 100, from: 72, after: 120) == 480 + 3450)
        #expect(below?.measuredMilliampHours == 100)
        #expect(below?.measuredRise == 2)
        #expect(below?.measuredSpan == 120)
    }

    @Test("Time at the level comes off, and never more than that one step")
    func takesOffElapsedTime() {
        let below = forecast(levels: [70, 71, 72], raw: 68.2, rise: 1)
        #expect(seconds(below, to: 80, from: 72, after: 150) == 450)
        #expect(seconds(below, to: 80, from: 72, after: 900) == 420)
    }

    @Test("Reaching the target is the level's call, whatever the mAh say")
    func endsByLevel() {
        #expect(seconds(forecast(levels: [78, 79, 80], raw: 76.2, rise: 1), to: 80, from: 80, after: 120) == 0)
    }

    @Test("Measured past 80 %, where a point costs two, two points in 120 s is 30 s a unit")
    func weighsMeasuredStretch() {
        #expect(forecast(levels: [82, 83, 84], raw: 80.2, rise: 1)?.secondsPerUnit == 30)
    }

    @Test("Nothing from a level that is not rising, or from less than a minute")
    func refusesWithoutRise() {
        #expect(forecast(levels: [72, 72, 72], raw: 70, rise: 0) == nil)
        #expect(forecast(levels: [72], raw: 70, rise: 1) == nil)
        #expect(ChargeForecast(milliampHourSamples: [(Tick.start, 72, 70, 3000), (Tick.start.addingTimeInterval(59), 73, 71, 3050)]) == nil)
    }
}
