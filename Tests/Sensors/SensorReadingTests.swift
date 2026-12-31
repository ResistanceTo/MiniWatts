import Foundation
import Testing

@Suite("Sensor readings")
struct SensorReadingTests {
    private func reading(_ name: String, _ kind: SensorReading.Kind, _ value: Double, key: String = "", index: Int) -> SensorReading {
        SensorReading(name: name, kind: kind, value: value, key: key, index: index)
    }

    @Test("Two copies of a key are averaged into the first one, never summed")
    func averagesCopies() {
        // An iPhone 18 Pro Max on iOS 27: 4.502 and 4.626 A.
        let merged = SensorReading.mergingCopies([
            reading("Charger IQ0B", .current, 4.502, key: "IQ0B", index: 3),
            reading("Charger VQ0u", .voltage, 9, key: "VQ0u", index: 4),
            reading("Charger IQ0B", .current, 4.626, key: "IQ0B", index: 40),
        ])
        #expect(merged.map(\.key) == ["IQ0B", "VQ0u"])
        #expect(merged.map(\.index) == [3, 4])
        #expect(near(merged[0].value, 4.564))
        #expect(merged[1].value == 9)
    }

    @Test("Any number of copies weigh the same")
    func averagesThree() {
        let copies = [1.0, 2, 6].enumerated().map { reading("a", .voltage, $1, key: "VP0u", index: $0) }
        #expect(SensorReading.mergingCopies(copies).map(\.value) == [3])
    }

    @Test("One name on two keys is two sensors")
    func keepsKeysApart() {
        // `PMU tdie1` is both TP1b and TP1l.
        let dies = [reading("PMU tdie1", .temperature, 40, key: "TP1b", index: 0),
                    reading("PMU tdie1", .temperature, 44, key: "TP1l", index: 1)]
        #expect(SensorReading.mergingCopies(dies) == dies)
    }

    @Test("One key on two usage pages is two sensors")
    func keepsKindsApart() {
        let pair = [reading("a", .voltage, 4, key: "XQ0u", index: 0), reading("a", .current, 2, key: "XQ0u", index: 1)]
        #expect(SensorReading.mergingCopies(pair) == pair)
    }

    @Test("Services that publish no key are left alone, however alike")
    func keepsKeyless() {
        let gauges = (0..<4).map { reading("gas gauge battery", .temperature, 30, index: $0) }
        let merged = SensorReading.mergingCopies(gauges)
        #expect(merged == gauges)
        #expect(Set(merged.map(\.id)).count == 4)
    }

    @Test("A value is written with a point in every region")
    func formatsForDumps() {
        #expect(reading("a", .current, 4.5024, index: 0).formatted == "4.502 A")
        #expect(reading("a", .voltage, 9, index: 0).formatted == "9.000 V")
        #expect(reading("a", .temperature, 36.24, index: 0).formatted == "36.2 °C")
        #expect(reading("a", .other, 0.5, index: 0).formatted == "0.500")
    }

    @Test("An SMC key is four printable characters, or nothing", arguments: [
        (0x4951_3075, "IQ0u"), (0x5647_3042, "VG0B"), (0, ""), (1, ""), (0x4951_3000, ""), (0x4951_307F, ""),
    ] as [(UInt32, String)])
    func decodesKey(location: UInt32, key: String) {
        #expect(HIDSensors.smcKey(location) == key)
    }
}
