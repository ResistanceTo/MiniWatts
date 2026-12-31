import Foundation

/// Every temperature sensor that sits in one zone of the phone.
nonisolated struct ZoneTemperatures: Identifiable, Hashable, Sendable {
    let zone: ThermalZone
    /// Every reading in the zone, hottest first, calibration constants last.
    let readings: [SensorReading]
    /// The one number that stands for the zone — on the heat map and in the zone's
    /// header. The hottest *live* reading, except in the battery zone, where it is
    /// the median, so the map's battery pin and the Battery readout beside it cannot
    /// disagree. Nil when the zone has nothing but calibration constants in it.
    let representative: Double?

    var id: ThermalZone { zone }
}

/// The phone's temperature sensors: which of them mean what they say, grouped by where
/// they sit, and the figures that stand for the whole phone and for its battery.
nonisolated struct TemperatureSummary: Sendable {
    /// Every usable reading, in the order the services were enumerated.
    let readings: [SensorReading]
    let byZone: [ZoneTemperatures]
    /// The hottest live sensor anywhere in the phone.
    let hottest: SensorReading?
    /// Values that were on the temperature page but were not safe to use as one, each
    /// with the reason. The raw sensor stays in Raw data, so a model-specific mapping
    /// can be investigated later.
    let exclusions: [String]
    /// The live battery-zone readings `battery` is the median of, coolest first. Kept so
    /// that the aggregation is visible in the UI.
    let batteryReadings: [SensorReading]
    /// The median of `batteryReadings`. One duplicate service reporting a high value
    /// cannot become the phone's battery temperature that way.
    let battery: Double?

    private let hottestByZone: [ThermalZone: SensorReading]

    /// The hottest live sensor in a zone. Nil when the zone is absent, or holds nothing
    /// but calibration constants.
    func hottest(in zone: ThermalZone) -> SensorReading? { hottestByZone[zone] }

    /// `sensors` are the merged readings, one per SMC key, with their traits.
    init(_ sensors: [(reading: SensorReading, traits: SensorTraits)], externalConnected: Bool) {
        let candidates = sensors.filter { $0.reading.kind == .temperature }
        var usable: [SensorReading] = []
        var live: [SensorReading] = []
        var exclusions: [String] = []
        var grouped: [ThermalZone: (live: [SensorReading], constant: [SensorReading])] = [:]
        for candidate in candidates {
            let (reading, traits) = candidate
            if let reason = Self.rejectionReason(for: reading, traits: traits, among: candidates,
                                                 externalConnected: externalConnected) {
                exclusions.append("[\(reading.index)] \(reading.name) = \(reading.formatted) — excluded from derived temperatures: \(reason)")
                continue
            }
            usable.append(reading)
            if traits.isCalibrationConstant {
                grouped[traits.zone, default: ([], [])].constant.append(reading)
            } else {
                live.append(reading)
                grouped[traits.zone, default: ([], [])].live.append(reading)
            }
        }

        // Live readings first, hottest first within each half. A calibration constant
        // sinking to the bottom of its own zone is the point: it is still listed, it
        // just never leads.
        let sorted = grouped.mapValues { group in
            (live: group.live.sorted(by: Self.isHotter), constant: group.constant.sorted(by: Self.isHotter))
        }
        let batteryReadings = Array((sorted[.battery]?.live ?? []).reversed())
        let battery = Self.median(ofSorted: batteryReadings.map(\.value))

        readings = usable
        self.exclusions = exclusions
        self.batteryReadings = batteryReadings
        self.battery = battery
        hottestByZone = sorted.compactMapValues(\.live.first)
        hottest = live.min(by: Self.isHotter)
        byZone = sorted
            .map { zone, group in
                ZoneTemperatures(zone: zone,
                                 readings: group.live + group.constant,
                                 representative: zone == .battery ? battery : group.live.first?.value)
            }
            .sorted { $0.zone.order < $1.zone.order }
    }

    /// Why a value on the temperature page is not a temperature, or nil when it is one.
    ///
    /// Some models expose a sentinel that is still inside the broad physical range. It
    /// stays in the raw dump, but must not become the phone's hottest component or its
    /// battery temperature.
    private static func rejectionReason(for reading: SensorReading,
                                        traits: SensorTraits,
                                        among candidates: [(reading: SensorReading, traits: SensorTraits)],
                                        externalConnected: Bool) -> String? {
        guard SensorReading.plausibleCelsius.contains(reading.value) else {
            return "outside the plausible Celsius range"
        }
        // An iPhone 11 lists nine sensors at exactly 0.0 °C — the camera dies, `AMC
        // ODTS`, `TV1s`–`TV5s` — in a 22 °C room beside neighbours at 25–33 °C. That
        // is a sensor that is switched off, not a part at freezing point. Exactly
        // zero only: a phone that really is that cold does not sit on the number.
        if reading.value == 0 {
            return "exactly 0.0 °C, which is what an unpowered sensor reports"
        }
        if traits.lowercasedName.contains("tdev"), reading.value < -10 {
            return "below the plausible temperature of a powered die"
        }
        // Any rail, not only Q0: an iPhone 11 idles at `TQ0d` 97.5 °C beside a 29 °C
        // `TQ0j`, and an iPad Pro M1 does the same on `TQ2d`. Each die is checked
        // against the junction sensor of its own rail.
        guard let rail = traits.chargeDieRail, reading.value > 85 else { return nil }
        let junction = candidates.first {
            $0.traits.lowercasedName.contains("tq\(rail)j")
                && SensorReading.plausibleCelsius.contains($0.reading.value)
        }?.reading.value
        guard externalConnected, let junction, junction >= 60 else {
            return "high charge-IC die value without a matching live junction reading"
        }
        return nil
    }

    /// Hottest first, and between equals the one enumerated first, so that a tie does not
    /// change hands from one snapshot to the next.
    private static func isHotter(_ left: SensorReading, _ right: SensorReading) -> Bool {
        (left.value, right.index) > (right.value, left.index)
    }

    private static func median(ofSorted values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let middle = values.count / 2
        return values.count.isMultiple(of: 2) ? (values[middle - 1] + values[middle]) / 2 : values[middle]
    }
}
