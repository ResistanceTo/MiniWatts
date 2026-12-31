import Foundation

/// One second of a phone, described by the few figures a test is about, and turned into the
/// snapshot the app would have built from them.
///
/// The parts come from where they do on a phone: the two live keys from the registry, the
/// level and the charging flag from powerd, the rails from the HID sensors.
struct Tick {
    /// The moment `seconds` counts from.
    nonisolated static let start = Date(timeIntervalSince1970: 1_798_459_845)

    struct Rail {
        var volts: Double?
        var amps: Double?

        init(_ volts: Double?, _ amps: Double?) {
            self.volts = volts
            self.amps = amps
        }
    }

    var seconds: TimeInterval = 0
    var connected = true
    var charging = true
    var percent: Int? = 50
    /// The USB-C port's sensors.
    var input: Rail?
    /// The battery rail's.
    var cell: Rail?
    /// The wireless coil's voltage. No phone checked has a current sensor to go with it.
    var coilVolts: Double?
    /// Temperature sensors by name.
    var celsius: [(name: String, value: Double)] = []
    /// powerd's description of the charger.
    var adapter: [String: Any]?
    /// More of the registry entry, as a paired reading or the simulator has it.
    var registry: [String: Any] = [:]
    /// powerd's charge status, which a phone refuses to give.
    var chargeStatus: String?
    var isPaired = false
    /// An iPhone 18 Pro's fault, whatever the tests run on.
    var readsHalfAtHighPower = false

    var date: Date { Self.start.addingTimeInterval(seconds) }

    var snapshot: PowerSnapshot {
        var source: [String: Any] = ["Type": "InternalBattery", "Is Charging": connected && charging,
                                     "Power Source State": connected ? "AC Power" : "Battery Power"]
        source["Current Capacity"] = percent
        return PowerSnapshot(date: date,
                             registry: RawProperties(registry.merging(["ExternalConnected": connected]) { given, _ in given }),
                             powerSource: RawProperties(source),
                             adapterDetails: adapter.map(RawProperties.init),
                             sensors: sensors,
                             chargeStatus: chargeStatus.map { RawProperties(["chargeStatus": $0]) },
                             pairedReadAt: isPaired ? date : nil,
                             readsHalfAtHighPower: readsHalfAtHighPower)
    }

    private var sensors: [SensorReading] {
        let rails: [(String, SensorReading.Kind, Double?)] = [
            ("VQ0u", .voltage, input?.volts), ("IQ0u", .current, input?.amps),
            ("VQ1u", .voltage, coilVolts),
            ("VQ0l", .voltage, cell?.volts), ("IQ0B", .current, cell?.amps),
        ]
        let read = rails.compactMap { key, kind, value in value.map { (name: "Charger \(key)", kind: kind, value: $0, key: key) } }
            + celsius.map { (name: $0.name, kind: .temperature, value: $0.value, key: "") }
        return read.enumerated().map { index, sensor in
            SensorReading(name: sensor.name, kind: sensor.kind, value: sensor.value, key: sensor.key, index: index)
        }
    }
}

/// Chargers as powerd describes them.
enum Charger {
    static let usbC20W: [String: Any] = [
        "Name": "20W USB-C Power Adapter", "Description": "pd charger", "SerialString": "C4H000000001",
        "Voltage": 9000, "Current": 2220, "Watts": 20,
    ]
    static let usbC35W: [String: Any] = [
        "Name": "35W Dual USB-C Power Adapter", "Description": "pd charger", "SerialString": "C4H000000002",
        "Voltage": 9000, "Current": 3000, "Watts": 35,
    ]
    static let pad: [String: Any] = ["Description": "mpp chg", "IsWireless": 1, "AdapterVoltage": 6800, "Current": 661]
    /// A 5 V, 3 A port, which is what a Mac offers.
    static let fiveVolts: [String: Any] = ["Description": "pd charger", "Voltage": 5000, "Current": 3000, "Watts": 15]
}

/// Whether two figures are the same but for rounding in the last place.
func near(_ value: Double?, _ expected: Double, within tolerance: Double = 1e-9) -> Bool {
    value.map { abs($0 - expected) <= tolerance } ?? false
}
