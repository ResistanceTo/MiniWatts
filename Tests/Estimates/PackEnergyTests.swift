import Foundation
import Testing

@Suite("Pack energy")
struct PackEnergyTests {
    @Test("Only models with a checked figure have a rating", arguments: [
        ("iPhone19,3", 21.75), ("iPhone19,7", 21.75), ("iPhone18,2", 19.7), ("iPhone18,4", nil), ("iPad13,4", nil),
    ] as [(String, Double?)])
    func ratesModels(model: String, wattHours: Double?) {
        #expect(PackEnergy.rating(for: model)?.wattHours == wattHours)
    }

    @Test("mAh are costed at 3.87 V")
    func costsMilliampHours() {
        #expect(near(PackEnergy.wattHours(milliampHours: 5088), 19.69056))
    }

    @Test("A log suggests a figure for a phone, to two decimals")
    func suggestsFromLog() {
        func suggestion(_ capacity: Double?, isPhone: Bool = true) -> Double? {
            PackEnergy.suggestion(from: BatteryDay(id: "2026-01-02", time: 0, values: capacity.map { ["NominalChargeCapacity": $0] } ?? [:]),
                                  isPhone: isPhone)
        }
        #expect(suggestion(5088) == 19.69)
        #expect(suggestion(nil) == nil)
        // Under a watt-hour is no phone, and a tablet's cells may be wired differently.
        #expect(suggestion(100) == nil)
        #expect(suggestion(5088, isPhone: false) == nil)
    }

    @Test("The largest iPad's pack is plausible")
    func acceptsLargestPack() {
        #expect(PackEnergy.plausibleWattHours.contains(40.88))
        #expect(!PackEnergy.plausibleWattHours.contains(0.99))
    }
}
