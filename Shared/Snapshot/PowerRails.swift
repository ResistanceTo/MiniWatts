import Foundation

/// One pair of voltage and current sensors.
nonisolated struct PowerRail: Hashable, Sendable {
    let volts: Double?
    let amps: Double?

    var watts: Double? {
        guard let volts, let amps else { return nil }
        return volts * amps
    }
}

/// The three rails around the charge IC, picked out of the HID sensors.
nonisolated struct PowerRails: Hashable, Sendable {
    /// The USB-C port: `Charger VQ0u` × `IQ0u`.
    let usb: PowerRail
    /// The charge IC's second upstream port, which is where the wireless coil lands. On
    /// the models checked so far only its voltage is exposed, never a current.
    let coil: PowerRail
    /// The battery side: `Charger VQ0l` (or `PMU VP0u`) × `IQ0B`, + into the cell.
    let cell: PowerRail

    /// True when power is arriving over the coil rather than the port.
    var isCoilPowered: Bool { (coil.volts ?? 0) > 1 && (usb.volts ?? 0) < 1 }

    /// `sensors` are the merged readings, one per SMC key, with their traits.
    init(_ sensors: [(reading: SensorReading, traits: SensorTraits)]) {
        // Names repeat — an iPhone 17 reports four separate sensors all called "gas gauge
        // battery" — so the first one wins. Lookups go by SMC key first; the name is the
        // fallback for a service that publishes no key.
        var byName: [String: Double] = [:]
        var byKey: [String: Double] = [:]
        for (reading, _) in sensors {
            if byName[reading.name] == nil { byName[reading.name] = reading.value }
            if !reading.key.isEmpty, byKey[reading.key] == nil { byKey[reading.key] = reading.value }
        }
        func sensor(_ key: String, _ name: String) -> Double? { byKey[key] ?? byName[name] }
        /// Naming varies between phone models, so the last resort is the first sensor of
        /// the right kind with the rail anywhere in its name.
        func rail(_ kind: SensorReading.Kind, _ fragments: String...) -> Double? {
            sensors.first { reading, traits in
                reading.kind == kind && fragments.contains { traits.lowercasedName.contains($0) }
            }?.reading.value
        }

        usb = PowerRail(volts: sensor("VQ0u", "Charger VQ0u") ?? rail(.voltage, "vq0u"),
                        amps: sensor("IQ0u", "Charger IQ0u") ?? rail(.current, "iq0u"))
        // Matched on "Q1u" rather than on a full name, which differs between models.
        coil = PowerRail(volts: byKey["VQ1u"] ?? rail(.voltage, "q1u"),
                         amps: byKey["IQ1u"] ?? rail(.current, "q1u"))
        cell = PowerRail(volts: sensor("VQ0l", "Charger VQ0l") ?? sensor("VP0u", "PMU VP0u")
                             ?? rail(.voltage, "vq0l", "vp0u"),
                         amps: sensor("IQ0B", "Charger IQ0B") ?? rail(.current, "iq0b"))
    }
}
