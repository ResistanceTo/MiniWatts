import Foundation
import Testing

@Suite("Rate from the gauge's mAh")
struct GaugeRateEstimatorTests {
    private var estimator = GaugeRateEstimator()

    /// A paired reading whose gauge was last updated at `updated`.
    private func paired(_ updated: TimeInterval, milliampHours: Int, level: Int = 60, volts: Int? = 4000,
                        connected: Bool = true, charging: Bool = true) -> PowerSnapshot {
        var registry: [String: Any] = [
            "UpdateTime": Int(Tick.start.timeIntervalSince1970 + updated),
            "BatteryData": ["AppleRawCurrentCapacity": milliampHours, "AppleRawMaxCapacity": 5000],
        ]
        registry["Voltage"] = volts
        // It arrives some seconds after the gauge took it.
        return Tick(seconds: updated + 12, connected: connected, charging: charging, percent: level, registry: registry, isPaired: true).snapshot
    }

    @Test("A minute of it is a rate")
    mutating func measuresCharge() {
        // 10 mAh every 20 s is 1.8 A.
        for index in 0..<3 { estimator.add(paired(Double(index) * 20, milliampHours: 3000 + index * 10)) }
        #expect(estimator.rate == nil)
        estimator.add(paired(60, milliampHours: 3030))
        #expect(near(estimator.rate?.watts, 7.2))
        #expect(estimator.rate?.source == .milliampHours)
        #expect(estimator.rate?.forecast?.measuredMilliampHours == 30)
    }

    @Test("On battery it is negative and there is no forecast")
    mutating func measuresDischarge() {
        for index in 0..<4 {
            estimator.add(paired(Double(index) * 20, milliampHours: 3000 - index * 2, connected: false, charging: false))
        }
        // 6 mAh in a minute at 4 V.
        #expect(near(estimator.rate?.watts, -1.44))
        #expect(estimator.rate?.forecast == nil)
    }

    @Test("A few mAh need three minutes before they are a rate")
    mutating func waitsOutQuantisation() {
        for index in 0..<9 { estimator.add(paired(Double(index) * 20, milliampHours: 3000 - index / 4, connected: false, charging: false)) }
        #expect(estimator.rate == nil)
        estimator.add(paired(180, milliampHours: 2998, connected: false, charging: false))
        #expect(near(estimator.rate?.watts, -0.16))
    }

    @Test("The same gauge update read twice is one update")
    mutating func ignoresRepeats() {
        for _ in 0..<5 { estimator.add(paired(0, milliampHours: 3000)) }
        for _ in 0..<5 { estimator.add(paired(60, milliampHours: 3030)) }
        #expect(near(estimator.rate?.watts, 7.2))
    }

    @Test("The rate looks back five minutes and no further")
    mutating func slidesWindow() {
        for index in 0...15 { estimator.add(paired(Double(index) * 20, milliampHours: 3000 + index * 10)) }
        #expect(near(estimator.rate?.watts, 7.2))
        // Half as fast from here on. After five minutes nothing of the first half is left.
        for index in 1...15 { estimator.add(paired(300 + Double(index) * 20, milliampHours: 3150 + index * 5)) }
        #expect(near(estimator.rate?.watts, 3.6))
    }

    @Test("Without a voltage the charge is costed at the nominal one")
    mutating func costsAtNominalVoltage() {
        estimator.add(paired(0, milliampHours: 3000, volts: nil))
        estimator.add(paired(60, milliampHours: 3030, volts: nil))
        #expect(near(estimator.rate?.watts, 1.8 * 3.87))
    }

    @Test("Losing the gauge ends the estimate at once")
    mutating func endsWithoutGauge() {
        estimator.add(paired(0, milliampHours: 3000))
        estimator.add(paired(60, milliampHours: 3030))
        #expect(estimator.rate != nil)
        estimator.add(Tick(seconds: 80, percent: 60).snapshot)
        #expect(estimator.rate == nil)
    }

    @Test("A gauge that steps back, or is gone for over six minutes, starts again", arguments: [20, 421])
    mutating func startsAgain(resumed: TimeInterval) {
        estimator.add(paired(0, milliampHours: 3000))
        estimator.add(paired(60, milliampHours: 3030))
        #expect(estimator.rate != nil)
        estimator.add(paired(resumed, milliampHours: 3040))
        #expect(estimator.rate == nil)
    }

    @Test("Unplugging starts again")
    mutating func startsAgainOnUnplug() {
        estimator.add(paired(0, milliampHours: 3000))
        estimator.add(paired(60, milliampHours: 3030))
        estimator.add(paired(80, milliampHours: 3030, connected: false, charging: false))
        #expect(estimator.rate == nil)
    }
}
