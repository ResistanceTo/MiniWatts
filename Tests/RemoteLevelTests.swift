// Run from the checkout on macOS with Xcode 26 or later:
// xcrun swiftc -swift-version 6 -default-isolation MainActor MiniWatts/Core/Model/{ChargeForecast,RawDataPrivacy}.swift Tests/RemoteLevelTests.swift -o /tmp/test-remote-level && /tmp/test-remote-level
import Foundation

@main
struct RemoteLevelTests {
    static let start = Date(timeIntervalSince1970: 1_798_459_845)

    static func expect<T: Equatable>(_ got: T, _ wanted: T, line: Int = #line) {
        precondition(got == wanted, "line \(line): got \(got), wanted \(wanted)")
    }

    /// One sample a minute, gaining `rise` raw points each, at the levels given.
    static func forecast(levels: [Int], raw: Double, rise: Double) -> ChargeForecast? {
        ChargeForecast(milliampHourSamples: levels.enumerated().map { index, level in
            (start.addingTimeInterval(Double(index) * 60), level, raw + Double(index) * rise,
             3000 + Int((Double(index) * rise * 50).rounded()))
        })
    }

    static func seconds(_ forecast: ChargeForecast?, to target: Int, from level: Int, after: TimeInterval) -> Int? {
        forecast.map { Int($0.secondsRemaining(to: target, from: level, at: start.addingTimeInterval(after)).rounded()) }
    }

    static func main() {
        // A point a minute; the level has just reached 72 while the mAh say 70.2 %.
        // Eight minutes to 80 on the status bar, not nearly ten.
        let below = forecast(levels: [70, 71, 72], raw: 68.2, rise: 1)
        expect(below?.percent, 72)
        expect(seconds(below, to: 80, from: 72, after: 120), 480)
        // Time at the level comes off, and never more than that one step.
        expect(seconds(below, to: 80, from: 72, after: 150), 450)
        expect(seconds(below, to: 80, from: 72, after: 900), 420)
        // 80 to 100 costs 57.5 units: 10 × 2 + 5 × 3 + 5 × 4.5.
        expect(seconds(below, to: 100, from: 72, after: 120), 480 + 3450)

        // Reaching the target is the level's call, whatever the mAh say.
        expect(seconds(forecast(levels: [78, 79, 80], raw: 76.2, rise: 1), to: 80, from: 80, after: 120), 0)

        // Measured past 80 %, where a point costs two: 2 points in 120 s is 30 s a unit.
        expect(forecast(levels: [82, 83, 84], raw: 80.2, rise: 1)?.secondsPerUnit, 30)

        // Nothing from a level that is not rising, or from less than a minute.
        expect(forecast(levels: [72, 72, 72], raw: 70, rise: 0), nil)
        expect(forecast(levels: [72], raw: 70, rise: 1), nil)

        // Serials are hidden at every depth; the key and its neighbours stay.
        let charger: [String: Any] = ["SerialString": "C4H000000000", "Watts": 20]
        expect(RawDataPrivacy.text("F5D000000000", for: "Serial"), "<hidden>")
        expect(RawDataPrivacy.text(Data([1, 2, 3]) as NSData, for: "ManufacturerData"), "<hidden>")
        for text in [RawDataPrivacy.text(charger, for: "AdapterDetails"),
                     RawDataPrivacy.text([charger] as NSArray, for: "AppleRawAdapterDetails"),
                     RawDataPrivacy.text(["Inner": charger] as NSDictionary, for: "Outer")] {
            expect(text.contains("C4H000000000"), false)
            expect(text.contains("SerialString"), true)
            expect(text.contains("<hidden>"), true)
            expect(text.contains("20"), true)
        }
        expect(RawDataPrivacy.text(80, for: "CurrentCapacity"), "80")
        print("ok")
    }
}
