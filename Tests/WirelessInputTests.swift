// Run from the checkout on macOS with Xcode 26 or later:
// xcrun swiftc -swift-version 6 -default-isolation MainActor MiniWatts/Core/Model/{PowerSnapshot,Formatting}.swift MiniWatts/Core/Sensors/{HIDSensors,IOKitBattery,SensorCatalog}.swift MiniWatts/Shared/{TemperatureDisplay,ChargeReading,ReadingWording,WidgetSnapshot}.swift Tests/WirelessInputTests.swift -o /tmp/test-wireless && /tmp/test-wireless
import Foundation

@main
struct WirelessInputTests {
    static let now = Date(timeIntervalSince1970: 1_798_459_845)

    /// The Qi2 reading these figures come from, with the cell rail stepped away from it.
    static func snapshot(wireless: Bool = true, connected: Bool = true, age: Int = 15,
                         telemetry: Bool = true, usb: (Double, Double)? = nil) -> PowerSnapshot {
        var registry: [String: Any] = [
            "ExternalConnected": connected, "IsCharging": connected, "UpdateTime": 1_798_459_845 - age,
            "AdapterDetails": ["IsWireless": wireless, "Watts": 15, "Description": "mpp chg"],
        ]
        if telemetry {
            registry["PowerTelemetryData"] = ["SystemPowerIn": 14882, "BatteryPower": 9568, "SystemLoad": 5314]
        }
        var sensors = [HIDSensors.Reading(name: "Charger IQ0B", kind: .current, value: 5, key: "IQ0B", index: 0),
                       HIDSensors.Reading(name: "Charger VQ0l", kind: .voltage, value: 4, key: "VQ0l", index: 1)]
        if let usb {
            sensors.append(HIDSensors.Reading(name: "Charger VQ0u", kind: .voltage, value: usb.0, key: "VQ0u", index: 2))
            sensors.append(HIDSensors.Reading(name: "Charger IQ0u", kind: .current, value: usb.1, key: "IQ0u", index: 3))
        }
        return PowerSnapshot(date: now, registry: registry, sensors: sensors, remoteReadAt: now)
    }

    static func expect<T: Equatable>(_ got: T, _ wanted: T, line: Int = #line) {
        precondition(got == wanted, "line \(line): got \(got), wanted \(wanted)")
    }

    static func main() {
        // Live cell power (20 W) above the trailing input must not blank the input.
        let s = snapshot()
        expect(s.inputWatts, 14.882)
        expect(s.partialInputWatts, nil)
        expect(s.batteryWatts, 20)
        expect(s.chargePathEfficiency.map { Int($0.rounded()) }, 64)
        expect(s.unaccountedPowerWatts.map { Int(($0 * 1000).rounded()) }, 5314)
        expect(ChargeReading(s).source, .magSafe)

        // Nothing invented: old, absent, wired or unplugged.
        expect(snapshot(age: 61).inputWatts, nil)
        expect(snapshot(telemetry: false).inputWatts, nil)
        expect(ChargeReading(snapshot(telemetry: false)).source, .intoBattery)
        expect(snapshot(wireless: false).inputWatts, nil)
        expect(snapshot(connected: false).inputWatts, nil)

        // A wired sensor pair always wins.
        let wired = snapshot(wireless: false, usb: (9, 2.5))
        expect(wired.inputWatts, 22.5)
        expect(wired.inputTelemetry, nil)

        // Issue #16, iPhone19,7 at 45 W: IQ0u reads one path, QQ0u the other.
        // Raw dump: VQ0u 14.296/14.282, IQ0u 1.513 x2, QQ0u 1.359/1.428.
        var dualSensors = [
            HIDSensors.Reading(name: "Charger VQ0l", kind: .voltage, value: 4.25, key: "VQ0l", index: 0),
            HIDSensors.Reading(name: "Charger IQ0B", kind: .current, value: 4.564, key: "IQ0B", index: 1),
            HIDSensors.Reading(name: "Charger VQ0u", kind: .voltage, value: 14.296, key: "VQ0u", index: 2),
            HIDSensors.Reading(name: "Charger VQ0u", kind: .voltage, value: 14.282, key: "VQ0u", index: 3),
            HIDSensors.Reading(name: "Charger IQ0u", kind: .current, value: 1.513, key: "IQ0u", index: 4),
            HIDSensors.Reading(name: "Charger IQ0u", kind: .current, value: 1.513, key: "IQ0u", index: 5),
            HIDSensors.Reading(name: "Charger QQ0u", kind: .current, value: 1.359, key: "QQ0u", index: 6),
            HIDSensors.Reading(name: "Charger QQ0u", kind: .current, value: 1.428, key: "QQ0u", index: 7),
        ]
        let dualRegistry: [String: Any] = [
            "ExternalConnected": true, "IsCharging": true,
            "AdapterDetails": ["IsWireless": false, "Watts": 45, "Description": "pd charger",
                               "Current": 3000, "Voltage": 15000],
        ]
        let dual = PowerSnapshot(date: now, registry: dualRegistry, sensors: dualSensors)
        expect(String(format: "%.3f", dual.usbInputCurrent ?? 0), "2.906")
        expect(String(format: "%.2f", dual.inputWatts ?? 0), "41.53")

        // QQ0u absent: the old single-path product is untouched.
        dualSensors.removeAll { $0.key == "QQ0u" }
        let single = PowerSnapshot(date: now, registry: dualRegistry, sensors: dualSensors)
        expect(String(format: "%.3f", single.usbInputCurrent ?? 0), "1.513")
        expect(String(format: "%.2f", single.inputWatts ?? 0), "21.62")
        print("ok")
    }
}
