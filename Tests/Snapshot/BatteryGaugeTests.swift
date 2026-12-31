import Foundation
import Testing

@Suite("Battery gauge")
struct BatteryGaugeTests {
    @Test("The two keys the sandbox leaves say nothing about the battery")
    func isEmptyInSandbox() {
        let gauge = BatteryGauge(RawProperties(["BatteryInstalled": true, "ExternalConnected": true]))
        #expect(gauge.volts == nil && gauge.amps == nil && gauge.celsius == nil && gauge.cycleCount == nil)
        #expect(gauge.healthPercent == nil && gauge.chargePercent == nil && gauge.remainingMilliampHours == nil)
    }

    @Test("Through diagnostics_relay the capacities are inside `BatteryData`")
    func readsNestedKeys() {
        let gauge = BatteryGauge(RawProperties([
            "Voltage": 3921, "InstantAmperage": NSNumber(value: UInt64(18_446_744_073_709_550_958)), "Temperature": 2989,
            "BatteryData": ["CycleCount": 87, "DesignCapacity": 4685, "AppleRawCurrentCapacity": 3100,
                            "TrueRemainingCapacity": 3000, "AppleRawMaxCapacity": 4500],
        ]))
        #expect(gauge.volts == 3.921)
        #expect(gauge.amps == -0.658)
        #expect(gauge.celsius == 29.89)
        #expect(gauge.cycleCount == 87)
        #expect(gauge.designMilliampHours == 4685)
        #expect(gauge.remainingMilliampHours == 3100)
        #expect(gauge.fullMilliampHours == 4500)
        #expect(near(gauge.healthPercent, 4500 / 4685 * 100))
    }

    @Test("A Mac keeps them at the top level")
    func readsTopLevelKeys() {
        // 3929 of 5022 mAh, at a level of 80 %.
        let gauge = BatteryGauge(RawProperties(["CurrentCapacity": 80, "AppleRawCurrentCapacity": 3929, "AppleRawMaxCapacity": 5022,
                                                "DesignCapacity": 6075, "CycleCount": 12]))
        #expect(near(gauge.chargePercent, 78.2, within: 0.05))
        #expect(gauge.designMilliampHours == 6075)
        #expect(gauge.cycleCount == 12)
    }

    @Test("Without the raw full capacity the nominal one is what health is judged by, and only health")
    func fallsBackToNominalCapacity() {
        let gauge = BatteryGauge(RawProperties(["NominalChargeCapacity": 4000, "DesignCapacity": 5000,
                                                "BatteryData": ["AppleRawCurrentCapacity": 2000]]))
        #expect(gauge.healthPercent == 80)
        #expect(gauge.fullMilliampHours == nil)
        #expect(gauge.chargePercent == nil)
    }

    @Test("A share of the charge stays within 0 and 100, and nothing is divided by zero")
    func staysInRange() {
        func percent(_ remaining: Int, of full: Int) -> Double? {
            BatteryGauge(RawProperties(["AppleRawCurrentCapacity": remaining, "AppleRawMaxCapacity": full])).chargePercent
        }
        #expect(percent(5100, of: 5000) == 100)
        #expect(percent(-20, of: 5000) == 0)
        #expect(percent(3000, of: 0) == nil)
        #expect(BatteryGauge(RawProperties(["AppleRawMaxCapacity": 5000, "DesignCapacity": 0])).healthPercent == nil)
    }

    @Test("A temperature on another scale is no temperature")
    func checksTemperature() {
        #expect(BatteryGauge(RawProperties(["Temperature": 30_250])).celsius == nil)
        #expect(BatteryGauge(RawProperties(["Temperature": 3025])).celsius == 30.25)
    }
}
