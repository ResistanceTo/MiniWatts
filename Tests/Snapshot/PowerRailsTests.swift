import Foundation
import Testing

@Suite("Power rails")
struct PowerRailsTests {
    private func rails(_ sensors: [(name: String, key: String, kind: SensorReading.Kind, value: Double)]) -> PowerRails {
        let readings = sensors.enumerated().map {
            SensorReading(name: $1.name, kind: $1.kind, value: $1.value, key: $1.key, index: $0)
        }
        return PowerRails(zip(readings, SensorCatalog.traits(of: readings)).map { (reading: $0, traits: $1) })
    }

    @Test("The SMC key wins over the name")
    func looksUpByKeyFirst() {
        let rails = rails([("Charger VQ0u", "", .voltage, 5), ("renamed", "VQ0u", .voltage, 9), ("renamed", "IQ0u", .current, 2)])
        #expect(rails.usb == PowerRail(volts: 9, amps: 2))
        #expect(rails.usb.watts == 18)
    }

    @Test("A service without a key is found by its name, the first of several")
    func looksUpByName() {
        let rails = rails([("Charger IQ0B", "", .current, 1.5), ("Charger IQ0B", "", .current, 9), ("PMU VP0u", "", .voltage, 4)])
        #expect(rails.cell == PowerRail(volts: 4, amps: 1.5))
    }

    @Test("Failing both, the rail's name inside another name will do, if the kind is right")
    func looksUpByFragment() {
        let rails = rails([("Tristar vq0u raw", "", .current, 7), ("Tristar VQ0u raw", "", .voltage, 9), ("tristar iq0u", "", .current, 1),
                           ("PMU VP0u rail", "", .voltage, 4), ("PMU IQ0b rail", "", .current, 2)])
        #expect(rails.usb == PowerRail(volts: 9, amps: 1))
        #expect(rails.cell == PowerRail(volts: 4, amps: 2))
    }

    @Test("`VQ0l` is the battery side's voltage before `VP0u` is")
    func prefersChargerVoltage() {
        #expect(rails([("PMU VP0u", "VP0u", .voltage, 3.9), ("Charger VQ0l", "VQ0l", .voltage, 4.1)]).cell.volts == 4.1)
        #expect(rails([("PMU VP0u", "VP0u", .voltage, 3.9)]).cell.volts == 3.9)
    }

    @Test("A rail with half its sensors has no power")
    func needsBothForWatts() {
        // Every phone checked has the coil's voltage and no current to multiply it by.
        let rails = rails([("Charger VQ1u", "VQ1u", .voltage, 12)])
        #expect(rails.coil == PowerRail(volts: 12, amps: nil))
        #expect(rails.coil.watts == nil)
        #expect(rails.usb == PowerRail(volts: nil, amps: nil))
    }

    @Test("Power comes over the coil only while the port is dead", arguments: [
        (12, nil, true), (12, 0.2, true), (12, 9, false), (0.4, nil, false), (nil, nil, false),
    ] as [(Double?, Double?, Bool)])
    func detectsCoil(coil: Double?, port: Double?, expected: Bool) {
        let sensors = [coil.map { ("Charger VQ1u", "VQ1u", SensorReading.Kind.voltage, $0) },
                       port.map { ("Charger VQ0u", "VQ0u", SensorReading.Kind.voltage, $0) }].compactMap { $0 }
        #expect(rails(sensors.map { (name: $0.0, key: $0.1, kind: $0.2, value: $0.3) }).isCoilPowered == expected)
    }
}
