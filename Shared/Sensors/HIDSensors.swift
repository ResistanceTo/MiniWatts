import Foundation

/// Reads Apple's vendor power and temperature sensors through the private
/// `IOHIDEventSystemClient` API.
///
/// On iOS a sandboxed process may create exactly one client; every additional
/// client in the same process returns NaN for every service. So a single
/// instance is created at launch and reused for the life of the app.
///
/// Two vendor usage pages carry what we want:
///   0xff08  AppleVendorPowerSensor  usage 2 = current (A), usage 3 = voltage (V)
///   0xff00  AppleVendor             usage 5 = temperature (°C)
///
/// Names seen on recent iPhones (they vary by model, so nothing here is hardcoded
/// as required — see `SensorCatalog` for the classification):
///   Charger VQ0u / IQ0u    USB-C input voltage / current
///   Charger VQ1u / IQ1u    wireless (MagSafe) input voltage / current
///   Charger IQ0B           current delivered into the battery
///   Charger VQ0l, PMU VP0u battery-side voltage
///   gas gauge battery      battery temperature
///   Charger TQ0j / TQ0d    charger junction / die temperature
///   PMU tdie1…n            SoC die temperatures
///
/// Each service is an `AppleSMCKeysEndpoint` whose `LocationID` is the four-letter
/// SMC key in ASCII (0x49513075 = "IQ0u"). The key is the stable identifier, the
/// name is not: names repeat across keys (`PMU tdie1` is both TP1b and TP1l), and
/// iOS 27 publishes every key through two services. `SensorReading.mergingCopies`
/// folds those copies together; this layer reports them as they come.
nonisolated final class HIDSensors {
    /// One HID service as the system reports it, before any value is read.
    struct ServiceInfo: Identifiable, Hashable, Sendable {
        let name: String
        let usagePage: Int
        let usage: Int
        /// Names and usage pairs can repeat. Keep the discovery index in the
        /// identity so Raw data does not collapse duplicate services into one row.
        let index: Int
        var id: String { "\(index)#\(name)#\(usagePage)#\(usage)" }
    }

    private typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    private typealias SetMatchingFn = @convention(c) (CFTypeRef, CFDictionary?) -> Void
    private typealias CopyServicesFn = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias CopyPropertyFn = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEventFn = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
    private typealias GetFloatFn = @convention(c) (CFTypeRef, Int32) -> Double

    private static let powerEventType: Int64 = 25       // kIOHIDEventTypePower
    private static let temperatureEventType: Int64 = 15 // kIOHIDEventTypeTemperature
    static let powerUsagePage = 0xff08
    static let vendorUsagePage = 0xff00

    private struct Service {
        let ref: CFTypeRef
        let name: String
        let key: String
        let usagePage: Int
        let usage: Int
        let eventType: Int64
    }

    private let client: CFTypeRef
    private let setMatching: SetMatchingFn
    private let copyServices: CopyServicesFn
    private let copyProperty: CopyPropertyFn
    private let copyEvent: CopyEventFn
    private let getFloat: GetFloatFn
    private var services: [Service] = []

    init?(library: DynamicLibrary? = .ioKit) {
        guard let library,
              let create = library.symbol("IOHIDEventSystemClientCreate", as: CreateFn.self),
              let setMatching = library.symbol("IOHIDEventSystemClientSetMatching", as: SetMatchingFn.self),
              let copyServices = library.symbol("IOHIDEventSystemClientCopyServices", as: CopyServicesFn.self),
              let copyProperty = library.symbol("IOHIDServiceClientCopyProperty", as: CopyPropertyFn.self),
              let copyEvent = library.symbol("IOHIDServiceClientCopyEvent", as: CopyEventFn.self),
              let getFloat = library.symbol("IOHIDEventGetFloatValue", as: GetFloatFn.self),
              let client = create(kCFAllocatorDefault)?.takeRetainedValue()
        else { return nil }
        self.client = client
        self.setMatching = setMatching
        self.copyServices = copyServices
        self.copyProperty = copyProperty
        self.copyEvent = copyEvent
        self.getFloat = getFloat
        rescan()
    }

    var serviceCount: Int { services.count }

    /// Re-enumerates the sensor services. Cheap enough to call every few seconds;
    /// the charger's sensors only appear once something is plugged in.
    func rescan() {
        var found: [Service] = []
        // Every service on the power page, not just the handful we name: unknown
        // rails still carry usable volts and amps and are worth showing.
        found += discover(matching: ["PrimaryUsagePage": Self.powerUsagePage],
                          eventType: Self.powerEventType)
        // Temperature sensors. The whole matrix, so wireless coils, NAND and every
        // PMU die show up alongside the battery.
        found += discover(matching: ["PrimaryUsagePage": Self.vendorUsagePage, "PrimaryUsage": 5],
                          eventType: Self.temperatureEventType)
        services = found
    }

    /// Current value of every discovered sensor. Sensors that return NaN (nothing
    /// plugged in, rail powered down) are skipped rather than shown as zero.
    ///
    /// Nothing else is filtered here: the Raw data screen shows this list and says it
    /// is unedited. Values that cannot be temperatures are dropped a layer up, where
    /// `TemperatureSummary` decides what counts as one — see `SensorReading.plausibleCelsius`.
    func read() -> [SensorReading] {
        services.enumerated().compactMap { index, service in
            guard let event = copyEvent(service.ref, service.eventType, 0, 0)?.takeRetainedValue() else { return nil }
            let value = getFloat(event, Int32(service.eventType << 16))
            guard value.isFinite else { return nil }
            return SensorReading(name: service.name,
                           kind: SensorReading.Kind(rawValue: service.usage) ?? .other,
                           value: value,
                           key: service.key,
                           index: index)
        }
    }

    /// Every HID service in the system, matched or not. Debug view only: this is how
    /// the sensor names above were found in the first place, and how they get found
    /// again on a phone model this app has never seen.
    func fullInventory() -> [ServiceInfo] {
        // nil, not an empty dictionary: an empty matching dictionary matches
        // nothing, which is why this used to come back empty and the button in the
        // debug view looked dead.
        let all = discover(matching: nil, eventType: 0).enumerated().map { index, service in
            ServiceInfo(name: service.name,
                        usagePage: service.usagePage,
                        usage: service.usage,
                        index: index)
        }
        rescan() // the matching dictionary is client state; put it back
        return all.sorted { ($0.usagePage, $0.usage, $0.name) < ($1.usagePage, $1.usage, $1.name) }
    }

    /// The four-character SMC key packed into a `LocationID`, or "" when the number is
    /// not four printable ASCII characters — not every service on these pages is an
    /// SMC endpoint, and a sequential location must not turn into a made-up key.
    static func smcKey(_ location: UInt32) -> String {
        let bytes = withUnsafeBytes(of: location.bigEndian) { Array($0) }
        guard location != 0, bytes.allSatisfy({ (0x20...0x7e).contains($0) }) else { return "" }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func discover(matching: [String: Any]?, eventType: Int64) -> [Service] {
        setMatching(client, matching as CFDictionary?)
        let refs = copyServices(client)?.takeRetainedValue() as? [CFTypeRef] ?? []
        return refs.map { ref in
            func number(_ key: String) -> Int {
                (copyProperty(ref, key as CFString)?.takeRetainedValue() as? NSNumber)?.intValue ?? 0
            }
            let name = copyProperty(ref, "Product" as CFString)?.takeRetainedValue() as? String ?? "?"
            let location = (copyProperty(ref, "LocationID" as CFString)?.takeRetainedValue() as? NSNumber)?.uint32Value ?? 0
            return Service(ref: ref,
                           name: name,
                           key: Self.smcKey(location),
                           usagePage: number("PrimaryUsagePage"),
                           usage: number("PrimaryUsage"),
                           eventType: eventType)
        }
    }
}
