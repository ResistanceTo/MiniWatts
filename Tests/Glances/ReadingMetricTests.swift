import Foundation
import Testing

@Suite("What the Shortcuts action returns")
struct ReadingMetricTests {
    private static let all: [ReadingMetric] = [.batteryTemperature, .socTemperature, .hottestTemperature, .chargingPower, .chargeLevel]

    @Test("The raw values are in people's shortcuts")
    func keepsRawValues() {
        #expect(Self.all.map(\.rawValue)
            == ["batteryTemperature", "socTemperature", "hottestTemperature", "chargingPower", "chargeLevel"])
    }

    @Test("A missing reading is no value and never 0, or a cutoff would leave the charger on")
    func returnsNothingWithoutReading() {
        let silent = Tick(percent: nil, celsius: [("PMU tcal", 51.8), ("Charger TQ0j", -9199.4), ("gas gauge battery", 0)]).snapshot
        for metric in Self.all { #expect(metric.value(in: silent) == nil, "\(metric)") }
    }

    @Test("Unplugged, the charging power is known: nothing is charging")
    func returnsZeroPowerOnBattery() {
        let unplugged = Tick(connected: false, percent: 0, cell: .init(3.9, -1)).snapshot
        #expect(ReadingMetric.chargingPower.value(in: unplugged) == 0)
        #expect(ReadingMetric.chargeLevel.value(in: unplugged) == 0)
        #expect(ReadingMetric.batteryTemperature.value(in: unplugged) == nil)
    }

    @Test("Each one is the snapshot's own figure")
    func returnsReadings() {
        let snapshot = Tick(percent: 64, input: .init(9, 2), celsius: [("gas gauge battery", 31), ("PMU tdie1", 44), ("NAND CH0", 46)]).snapshot
        #expect(Self.all.map { $0.value(in: snapshot) } == [31, 44, 46, 18, 64])
    }

    @Test("Shortcuts prints what it is given, so it is given one decimal, or two for watts")
    func rounds() {
        #expect(ReadingMetric.batteryTemperature.present(36.203125, in: .celsius) == 36.2)
        #expect(ReadingMetric.socTemperature.present(36.203125, in: .fahrenheit) == 97.2)
        #expect(ReadingMetric.chargingPower.present(12.3449, in: .fahrenheit) == 12.34)
        #expect(ReadingMetric.chargeLevel.present(64, in: .fahrenheit) == 64)
    }
}
