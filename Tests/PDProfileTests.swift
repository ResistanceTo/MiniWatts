// Run from the checkout on macOS with Xcode 26 or later:
// xcrun swiftc -swift-version 6 -default-isolation MainActor MiniWatts/Core/Model/{PowerSnapshot,Formatting}.swift MiniWatts/Core/Sensors/{HIDSensors,IOKitBattery,SensorCatalog}.swift MiniWatts/Shared/{TemperatureDisplay,ChargeReading,ReadingWording,WidgetSnapshot}.swift Tests/PDProfileTests.swift -o /tmp/test-pd && /tmp/test-pd
import Foundation

@main
struct PDProfileTests {
    static func snapshot(_ menu: [(Int, Int)], active: Int?, volts: Int, amps: Int, watts: Int,
                         description: String = "pd charger", port: (Double, Double)? = nil) -> PowerSnapshot {
        var adapter: [String: Any] = ["AdapterVoltage": volts, "Current": amps, "Watts": watts,
                                      "Description": description, "IsWireless": 0]
        adapter["UsbHvcHvcIndex"] = active
        // Listed backwards: the order that counts is `Index`, not the array's.
        adapter["UsbHvcMenu"] = menu.enumerated().reversed().map {
            ["Index": $0.offset, "MaxVoltage": $0.element.0, "MaxCurrent": $0.element.1]
        }
        let sensors = port.map {
            [HIDSensors.Reading(name: "Charger VQ0u", kind: .voltage, value: $0.0, key: "VQ0u", index: 0),
             HIDSensors.Reading(name: "Charger IQ0u", kind: .current, value: $0.1, key: "IQ0u", index: 1)]
        } ?? []
        return PowerSnapshot(powerSource: ["Power Source State": "AC Power"], adapterDetails: adapter, sensors: sensors)
    }

    static func labels(_ snapshot: PowerSnapshot) -> [String] {
        snapshot.adapterProfiles.map { "\($0.index) \($0.kind) \($0.label)" }
    }

    static func expect<T: Equatable>(_ got: T, _ wanted: T, line: Int = #line) {
        precondition(got == wanted, "line \(line): got \(got), wanted \(wanted)")
    }

    static func main() {
        let upTo15 = [(5000, 3000), (9000, 3000), (12000, 3000), (15000, 3000)]
        let unreported = (0xFFFF, 0xFFFF)

        // iPhone 18 Pro on SPR AVS (PR #38).
        var s = snapshot(upTo15 + [(20000, 3000), (20000, 3000)], active: 5, volts: 18000, amps: 3000, watts: 54,
                         port: (16.9, 0.9))
        expect(labels(s), ["0 fixed 5.0 V × 3.00 A", "1 fixed 9.0 V × 3.00 A", "2 fixed 12.0 V × 3.00 A",
                           "3 fixed 15.0 V × 3.00 A", "4 fixed 20.0 V × 3.00 A", "5 sprAVS 9–20 V × 3.00 A"])
        expect(s.activeProfile?.kind, .sprAVS)
        expect(s.negotiatedContract?.label, "18.0 V × 3.00 A")
        expect(s.adapterRatedWatts, 54)
        // The drop is measured from the voltage in force, not from the top of the range,
        // and 6 % down at a third of the current is not called a collapse.
        expect(s.inputVoltageDropVolts.map { ($0 * 100).rounded() }, 110)
        expect(s.isInputSagging, false)
        // The same reading on a fixed 18 V contract would be.
        s = snapshot(upTo15, active: nil, volts: 18000, amps: 3000, watts: 54, port: (16.9, 0.9))
        expect(s.isInputSagging, true)

        // iPhone 18 Pro Max, 45 W charger (#16): two entries without a voltage.
        s = snapshot(upTo15 + [(20000, 3500), unreported, unreported], active: 3, volts: 15000, amps: 3000, watts: 45)
        expect(s.adapterProfiles.map(\.kind), Array(repeating: .fixed, count: 5))
        expect(s.adapterUnreportedProfileIndices, [5, 6])
        expect(s.isOnUnreportedProfile, false)
        expect(s.usesPowerDelivery, true)
        // The same menu with one of those active, which no dump has shown.
        s = snapshot(upTo15 + [(20000, 3500), unreported, unreported], active: 5, volts: 11000, amps: 3000, watts: 45,
                     port: (10.8, 1))
        expect(s.isOnUnreportedProfile, true)
        expect(s.activeProfile, nil)
        expect(s.inputVoltageDropVolts, nil)

        // iPhone 17 Pro (#12) and iPad Pro M1 (#13): nothing adjustable.
        s = snapshot(upTo15 + [(20000, 5000)], active: 3, volts: 15000, amps: 3000, watts: 45)
        expect(s.adapterProfiles.contains(where: \.isAdjustable), false)
        s = snapshot([(5000, 3000), (9000, 3000), (15000, 2000), (20000, 1500)], active: 2, volts: 15000, amps: 2000, watts: 30)
        expect(s.adapterProfiles.contains(where: \.isAdjustable), false)
        expect(s.negotiatedContract?.label, "15.0 V × 2.00 A")

        // iPhone 11 on a USB-A charger (#14): a menu, and still not PD.
        s = snapshot([(5000, 500)], active: 0, volts: 5000, amps: 1500, watts: 8, description: "usb charger")
        expect(s.usesPowerDelivery, false)
        expect(s.negotiatedContract?.label, "5.0 V × 1.50 A")

        // A 30 W charger, whose AVS stops at 15 V.
        s = snapshot([(5000, 3000), (9000, 3000), (15000, 2000), (15000, 2000)], active: 3, volts: 12000, amps: 2000, watts: 24)
        expect(s.activeProfile?.label, "9–15 V × 2.00 A")

        // Above 20 V, from the standard alone: fixed again after an adjustable entry.
        s = snapshot([(5000, 3000), (9000, 3000), (15000, 3000), (20000, 5000), unreported, (20000, 5000),
                      (28000, 5000), (28000, 5000)], active: 6, volts: 28000, amps: 5000, watts: 140)
        expect(s.adapterProfiles.map(\.kind), [.fixed, .fixed, .fixed, .fixed, .sprAVS, .fixed, .eprAVS])
        expect(s.activeProfile?.kind, .fixed)

        // The index a tick ahead of the voltage does not make a fixed profile adjustable.
        s = snapshot(upTo15 + [(20000, 3000)], active: 4, volts: 15000, amps: 3000, watts: 60)
        expect(s.activeProfile?.kind, .fixed)

        print("PD profile tests passed")
    }
}
