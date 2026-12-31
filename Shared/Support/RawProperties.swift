import Foundation

/// One property list exactly as IOKit, powerd or the paired reader returned it, with
/// typed access to its values.
///
/// `@unchecked Sendable`, and the only place that claim is made: the values are bridged
/// property-list objects (strings, numbers, data, dates, arrays and dictionaries of the
/// same), nothing hands out a mutable reference to them, and nothing mutates one after
/// it has been wrapped here.
nonisolated struct RawProperties: @unchecked Sendable {
    let values: [String: Any]

    init(_ values: [String: Any] = [:]) { self.values = values }

    var isEmpty: Bool { values.isEmpty }
    var count: Int { values.count }
    var sortedKeys: [String] { values.keys.sorted() }

    subscript(key: String) -> Any? { values[key] }

    func string(_ key: String) -> String? { values[key] as? String }
    func bool(_ key: String) -> Bool? { (values[key] as? NSNumber)?.boolValue }
    func int(_ key: String) -> Int? { (values[key] as? NSNumber).map(Self.signed) }

    /// A value reported in thousandths: mV, mA or mW as V, A or W.
    func thousandths(_ key: String) -> Double? { int(key).map { Double($0) / 1000 } }

    func properties(_ key: String) -> RawProperties? { (values[key] as? [String: Any]).map(RawProperties.init) }
    func list(_ key: String) -> [RawProperties] { (values[key] as? [[String: Any]] ?? []).map(RawProperties.init) }

    /// IOKit reports some signed 32-bit values as wrapped unsigned numbers
    /// (a −658 mA discharge arrives as 18446744073709550958).
    private static func signed(_ number: NSNumber) -> Int {
        let value = number.int64Value
        if value > Int64(Int32.max) || value < Int64(Int32.min) {
            return Int(Int32(truncatingIfNeeded: value))
        }
        return Int(value)
    }
}
