import Foundation
import Testing

@Suite("Temperatures")
struct TemperatureSummaryTests {
    private func summary(_ sensors: [(String, Double)], connected: Bool = false) -> TemperatureSummary {
        let readings = sensors.enumerated().map { SensorReading(name: $1.0, kind: .temperature, value: $1.1, index: $0) }
        return TemperatureSummary(Array(zip(readings, SensorCatalog.traits(of: readings))).map { (reading: $0.0, traits: $0.1) },
                                  externalConnected: connected)
    }

    @Test("A calibration constant is listed last in its zone and never leads it")
    func ranksConstantsLast() throws {
        let summary = summary([("PMU tcal", 51.8), ("PMU tdie1", 41), ("PMU tdie2", 44)])
        let soc = try #require(summary.byZone.first)
        #expect(soc.zone == .soc)
        #expect(soc.readings.map(\.name) == ["PMU tdie2", "PMU tdie1", "PMU tcal"])
        #expect(soc.representative == 44)
        #expect(summary.hottest?.value == 44)
        #expect(summary.hottest(in: .soc)?.value == 44)
        #expect(summary.readings.count == 3)
        #expect(summary.exclusions.isEmpty)
    }

    @Test("A zone with nothing but a constant in it has no figure")
    func hasNoFigureFromConstants() {
        let summary = summary([("PMU tcal", 51.8)])
        #expect(summary.byZone.map(\.zone) == [.soc])
        #expect(summary.byZone.first?.representative == nil)
        #expect(summary.hottest == nil)
        #expect(summary.hottest(in: .soc) == nil)
    }

    @Test("Exactly 0.0 °C is a sensor that is switched off")
    func dropsZero() {
        // An iPhone 11, in a 22 °C room.
        let off = ["FrontCameraDie", "CGRearCam", "AMC ODTS", "TV1s", "TV2s", "TV3s", "TV4s", "TV5s"].map { ($0, 0.0) }
        let summary = summary(off + [("gas gauge battery", 25.1), ("BCMLBSkin", 0.1)])
        #expect(summary.exclusions.count == 8)
        #expect(summary.exclusions.allSatisfy { $0.contains("exactly 0.0 °C") })
        #expect(summary.byZone.map(\.zone) == [.battery, .surface])
    }

    @Test("A value no phone can have is dropped, with the reason and the sensor named", arguments: [-9199.4, -40.1, 150.1])
    func dropsImplausible(value: Double) {
        let summary = summary([("Charger TQ0j", value), ("PMU tdie1", 30)])
        #expect(summary.hottest(in: .charger) == nil)
        #expect(summary.exclusions.count == 1)
        #expect(summary.exclusions.first?.hasPrefix("[0] Charger TQ0j = ") == true)
        #expect(summary.exclusions.first?.contains("outside the plausible Celsius range") == true)
    }

    @Test("The ends of the plausible range are inside it", arguments: [-40.0, 150])
    func keepsPlausible(value: Double) {
        #expect(summary([("PMU tdie1", value)]).hottest?.value == value)
    }

    @Test("A hot charge-IC die counts only beside a hot junction on its own rail", arguments: [
        // An iPhone 11 idling: 97.5 °C beside a 29 °C junction.
        ([("Charger TQ0d", 97.5), ("Charger TQ0j", 29)], true, false),
        // An iPad Pro M1 does it on rail 2, whatever rail 0 says.
        ([("Charger TQ2d", 97.5), ("Charger TQ2j", 29), ("Charger TQ0j", 70)], true, false),
        ([("Charger TQ2d", 97.5), ("Charger TQ0j", 70)], true, false),
        ([("Charger TQ0d", 97.5), ("Charger TQ0j", 65)], true, true),
        // On battery nothing heats a charge IC.
        ([("Charger TQ0d", 97.5), ("Charger TQ0j", 65)], false, false),
        ([("Charger TQ0d", 85), ("Charger TQ0j", 29)], true, true),
    ] as [([(String, Double)], Bool, Bool)])
    func checksChargeDieAgainstJunction(sensors: [(String, Double)], connected: Bool, isKept: Bool) {
        let summary = summary(sensors, connected: connected)
        #expect(summary.readings.contains { $0.name == sensors[0].0 } == isKept)
        #expect(summary.exclusions.count == (isKept ? 0 : 1))
    }

    @Test("A `tdev` sensor far below freezing is a sentinel, another sensor is not")
    func dropsFrozenTdev() {
        let summary = summary([("PMU tdev1", -12), ("PMU tdev2", -9), ("PMU tdie1", -12)])
        #expect(summary.readings.map(\.name) == ["PMU tdev2", "PMU tdie1"])
    }

    @Test("The battery's temperature is the median of its sensors, and its zone shows the same")
    func takesBatteryMedian() throws {
        // TG0B is the one that runs hot.
        let four = summary([("gas gauge battery", 30.1), ("gas gauge battery", 44), ("gas gauge battery", 30.3), ("gas gauge battery", 30.2)])
        #expect(near(four.battery, 30.25))
        #expect(four.batteryReadings.map(\.value) == [30.1, 30.2, 30.3, 44])
        #expect(try #require(four.byZone.first).representative == four.battery)
        // It may still be the hottest sensor, under its own name.
        #expect(four.hottest?.index == 1)

        let three = summary([("gas gauge battery", 44), ("gas gauge battery", 30.1), ("gas gauge battery", 30.3)])
        #expect(three.battery == 30.3)
        #expect(summary([("PMU tdie1", 40)]).battery == nil)
    }

    @Test("Between equals the first one enumerated leads, so a tie does not change hands")
    func breaksTiesByOrder() {
        let summary = summary([("PMU tdie1", 30), ("PMU tdie2", 41), ("PMU tdie3", 41), ("PMU tdie4", 41)])
        #expect(summary.hottest?.index == 1)
        #expect(summary.hottest(in: .soc)?.index == 1)
        #expect(summary.byZone.first?.readings.map(\.index) == [1, 2, 3, 0])
    }

    @Test("Zones come in display order")
    func ordersZones() {
        let summary = summary([("TV1s", 25), ("NAND CH0", 30), ("PMU tdie1", 40), ("gas gauge battery", 30), ("Charger TQ0j", 33)])
        #expect(summary.byZone.map(\.zone) == [.battery, .charger, .soc, .storage, .other])
    }
}
