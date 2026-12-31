import Foundation

/// One sensor's value at one moment, as its HID service reported it.
nonisolated struct SensorReading: Identifiable, Hashable, Sendable {
    enum Kind: Int, Sendable {
        case current = 2
        case voltage = 3
        case temperature = 5
        case other = 0
    }

    let name: String
    let kind: Kind
    let value: Double
    /// SMC key from the service's `LocationID`, e.g. "IQ0u". Empty when the service
    /// does not publish one, or it is not four printable characters.
    var key: String = ""
    /// Position in the service list. Names repeat — an iPhone 17 reports four
    /// separate sensors all called "gas gauge battery" — so the index is what
    /// makes a row identifiable.
    let index: Int
    var id: String { "\(index)#\(name)" }

    /// For Raw data and the exclusion list: Celsius, which is what the sensor returned, and
    /// a decimal point in every region.
    var formatted: String {
        switch kind {
        case .current: String(format: "%.3f A", value)
        case .voltage: String(format: "%.3f V", value)
        case .temperature: String(format: "%.1f °C", value)
        case .other: String(format: "%.3f", value)
        }
    }

    /// What a temperature sensor on a phone can physically report.
    ///
    /// NaN is not the only way a sensor says "nothing here". Reports from models this
    /// app has never run on include a charge IC reading −9199.4 °C, which is a
    /// sentinel or a raw counter that happens to sit on the temperature page — and the
    /// app dutifully printed it as a temperature. A reading outside this range is not
    /// a cold phone, it is a sensor that does not mean what its usage page says, so it
    /// is dropped and the value shows as absent.
    ///
    /// Only temperature is checked. Volts and amps do have sentinels, but no derived
    /// value reads those rails, and a range tight enough to catch one would risk hiding
    /// a real rail on a model nobody here has seen.
    static let plausibleCelsius = -40.0...150.0

    /// One reading per SMC key: the copies of a key averaged, in the position of its
    /// first copy. Readings without a key pass through untouched.
    ///
    /// iOS 27 publishes every key through two services — an iPhone 18 Pro Max dump has
    /// `Charger IQ0B` at 4.502 and 4.626 A, and every other sensor twice as well. They
    /// are one signal read a moment apart, not two paths to be added: ChargeSpeed found
    /// a single service read twice 2 ms apart varies as much as the two copies differ,
    /// the static ALS key reads identically on both, and users with inline meters saw
    /// one copy match the meter at 14–30 W. So the copies are averaged, never summed.
    ///
    /// The kind is part of the identity because a key is only meaningful on its page.
    static func mergingCopies(_ sensors: [SensorReading]) -> [SensorReading] {
        struct Identity: Hashable { let key: String; let kind: Kind }
        var positions: [Identity: Int] = [:]
        var merged: [SensorReading] = []
        var copies: [Int] = []
        merged.reserveCapacity(sensors.count)
        copies.reserveCapacity(sensors.count)
        for reading in sensors {
            let identity = Identity(key: reading.key, kind: reading.kind)
            if !reading.key.isEmpty, let position = positions[identity] {
                let first = merged[position]
                merged[position] = SensorReading(name: first.name, kind: first.kind,
                                                 value: first.value + reading.value,
                                                 key: first.key, index: first.index)
                copies[position] += 1
            } else {
                if !reading.key.isEmpty { positions[identity] = merged.count }
                merged.append(reading)
                copies.append(1)
            }
        }
        for (position, count) in copies.enumerated() where count > 1 {
            let sum = merged[position]
            merged[position] = SensorReading(name: sum.name, kind: sum.kind, value: sum.value / Double(count),
                                             key: sum.key, index: sum.index)
        }
        return merged
    }
}
