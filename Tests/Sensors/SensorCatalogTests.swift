import Foundation
import Testing

@Suite("Sensor names")
struct SensorCatalogTests {
    @Test("A name falls into the zone its words say", arguments: [
        ("gas gauge battery", .battery),
        ("Charger TQ0d", .charger), ("Charger TQ0j", .charger), ("ext_vbus", .charger),
        ("WLC coil", .wirelessCoil), ("Wireless Coil Temp", .wirelessCoil),
        ("PMU tdie1", .soc), ("PMU tcal", .soc), ("PMU2 tdie4", .soc), ("PMGR SOC Die Temp Sensor0", .soc),
        ("NAND CH0 temp", .storage),
        ("Backlight", .display),
        ("cellular PA", .radio), ("WiFi module", .radio),
        // Run-together names from an iPhone 11 (#14).
        ("FrontCameraDie", .camera), ("CGRearCam", .camera), ("BCMLBSkin", .surface), ("AMC ODTS", .soc),
        // CPU clusters and the image processor: the iPhone 11 and an iPad Pro M1 (#13).
        ("pACC Temp Sensor0", .soc), ("pACC MTR Temp Sensor2", .soc), ("eACC MTR Temp Sensor0", .soc),
        ("ISP MTR Temp Sensor5", .soc),
        ("TV1s", .other), ("ALS", .other),
    ] as [(String, ThermalZone)])
    func sortsIntoZones(name: String, zone: ThermalZone) {
        #expect(SensorCatalog.zone(for: name) == zone)
    }

    @Test("A keyword inside a word does not count")
    func matchesWholeWords() {
        // "surface" contains "rf", and "cellular" contains "cell".
        #expect(SensorCatalog.zone(for: "surface temp") != .radio)
        #expect(SensorCatalog.zone(for: "cellular") != .battery)
    }

    @Test("Run-together names are split at a change of case, and kept whole as well", arguments: [
        ("FrontCameraDie", ["frontcameradie", "front", "camera", "die"]),
        ("CGRearCam", ["cgrearcam", "cg", "rear", "cam"]),
        ("BCMLBSkin", ["bcmlbskin", "bcmlb", "skin"]),
        ("pACC Temp Sensor0", ["pacc", "p", "acc", "temp", "sensor0"]),
        ("Charger TQ0d", ["charger", "tq0d"]),
        ("gas gauge battery", ["gas", "gauge", "battery"]),
        ("acc_pwr", ["acc", "pwr"]),
        ("", []),
    ] as [(String, [String])])
    func splitsWords(name: String, words: [String]) {
        #expect(SensorCatalog.words(in: name) == words)
    }

    @Test("Only a charge-IC die sensor has a rail", arguments: [
        ("Charger TQ0d", "0"), ("Charger TQ2d", "2"), ("Charger TQ0j", nil), ("PMU tdie1", nil), ("Charger TQd", nil),
    ] as [(String, String?)])
    func findsChargeDieRail(name: String, rail: String?) {
        #expect(SensorTraits(name: name).chargeDieRail == rail)
    }

    @Test("Traits come back in the order of the readings, the second time as the first")
    func keepsOrder() {
        let readings = ["PMU tcal", "gas gauge battery", "PMU tcal"].enumerated().map {
            SensorReading(name: $1, kind: .temperature, value: 30, index: $0)
        }
        for _ in 0..<2 {
            let traits = SensorCatalog.traits(of: readings)
            #expect(traits.map(\.zone) == [.soc, .battery, .soc])
            #expect(traits.map(\.isCalibrationConstant) == [true, false, true])
        }
    }
}
