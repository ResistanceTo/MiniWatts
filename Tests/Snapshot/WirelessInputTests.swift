import Foundation
import Testing

/// Wireless input from the gauge's telemetry, which only a paired reading has.
@Suite("Wireless input")
struct WirelessInputTests {
    /// The Qi2 reading these figures come from, with the cell rail stepped away from it.
    private func snapshot(wireless: Bool = true, connected: Bool = true, age: Int = 15,
                          telemetry: Bool = true, usb: Tick.Rail? = nil) -> PowerSnapshot {
        var registry: [String: Any] = [
            "IsCharging": connected, "UpdateTime": Int(Tick.start.timeIntervalSince1970) - age,
            "AdapterDetails": ["IsWireless": wireless, "Watts": 15, "Description": "mpp chg"],
        ]
        if telemetry {
            registry["PowerTelemetryData"] = ["SystemPowerIn": 14882, "BatteryPower": 9568, "SystemLoad": 5314]
        }
        return Tick(connected: connected, input: usb, cell: .init(4, 5), registry: registry, isPaired: true).snapshot
    }

    @Test("Live cell power above the trailing input does not blank the input")
    func keepsTelemetryBesideLiveCell() {
        let snapshot = snapshot()
        #expect(snapshot.inputWatts == 14.882)
        #expect(snapshot.partialInputWatts == nil)
        #expect(snapshot.batteryWatts == 20)
        #expect(ChargeReading(snapshot).source == .magSafe)
    }

    @Test("Efficiency and the remainder compare the telemetry with its own battery figure")
    func comparesWithinTelemetry() {
        let snapshot = snapshot()
        #expect(snapshot.batteryWattsBesideInput == 9.568)
        #expect(near(snapshot.chargePathEfficiency, 64.29, within: 0.01))
        #expect(near(snapshot.unaccountedPowerWatts, 5.314))
    }

    @Test("Nothing is made up from telemetry that is old, absent, wired or from before an unplug")
    func inventsNothing() {
        #expect(snapshot(age: 60).inputWatts == 14.882)
        #expect(snapshot(age: 61).inputWatts == nil)
        #expect(snapshot(telemetry: false).inputWatts == nil)
        #expect(ChargeReading(snapshot(telemetry: false)).source == .intoBattery)
        #expect(snapshot(wireless: false).inputWatts == nil)
        #expect(snapshot(connected: false).inputWatts == nil)
    }

    @Test("A wired sensor pair always wins")
    func prefersSensors() {
        let wired = snapshot(wireless: false, usb: .init(9, 2.5))
        #expect(wired.inputWatts == 22.5)
        #expect(wired.inputTelemetry == nil)
    }
}
