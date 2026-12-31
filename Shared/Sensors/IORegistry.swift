import Foundation

/// Read-only access to the IOKit registry: matching services by class, and reading
/// their properties whole or one key at a time. Never opens a user client.
nonisolated final class IORegistry {
    /// An `io_object_t` that releases itself.
    final class Service {
        fileprivate let object: UInt32
        private let release: ObjectReleaseFn

        fileprivate init(_ object: UInt32, release: @escaping ObjectReleaseFn) {
            self.object = object
            self.release = release
        }

        deinit { _ = release(object) }
    }

    /// An IOReturn other than success.
    struct Failure: Error, Hashable {
        let code: kern_return_t

        /// The codes worth naming. `kIOReturnNotPrivileged` is the sandbox saying no.
        var text: String {
            let value = UInt32(bitPattern: code)
            let hex = String(format: "0x%08x", value)
            return Self.names[value].map { "\($0) (\(hex))" } ?? hex
        }

        private static let names: [UInt32: String] = [
            0xe000_02bc: "kIOReturnError",
            0xe000_02c0: "kIOReturnNoDevice",
            0xe000_02c1: "kIOReturnNotPrivileged",
            0xe000_02c2: "kIOReturnBadArgument",
            0xe000_02c7: "kIOReturnUnsupported",
            0xe000_02d9: "kIOReturnNotAttached",
            0xe000_02e2: "kIOReturnNotPermitted",
            0xe000_02f0: "kIOReturnNotFound",
        ]
    }

    private typealias ServiceMatchingFn =
        @convention(c) (UnsafePointer<CChar>) -> Unmanaged<CFDictionary>?
    private typealias GetMatchingServiceFn =
        @convention(c) (mach_port_t, CFDictionary?) -> UInt32
    private typealias GetMatchingServicesFn =
        @convention(c) (mach_port_t, CFDictionary?, UnsafeMutablePointer<UInt32>) -> kern_return_t
    private typealias IteratorNextFn = @convention(c) (UInt32) -> UInt32
    fileprivate typealias ObjectReleaseFn = @convention(c) (UInt32) -> kern_return_t
    private typealias CreatePropertiesFn =
        @convention(c) (UInt32, UnsafeMutablePointer<Unmanaged<CFDictionary>?>?, CFAllocator?, UInt32) -> kern_return_t
    private typealias CreatePropertyFn =
        @convention(c) (UInt32, CFString, CFAllocator?, UInt32) -> Unmanaged<CFTypeRef>?
    private typealias NameFn = @convention(c) (UInt32, UnsafeMutablePointer<CChar>) -> kern_return_t

    private let serviceMatching: ServiceMatchingFn
    private let getMatchingService: GetMatchingServiceFn
    private let getMatchingServices: GetMatchingServicesFn
    private let iteratorNext: IteratorNextFn
    private let objectRelease: ObjectReleaseFn
    private let createProperties: CreatePropertiesFn
    private let createProperty: CreatePropertyFn
    private let objectGetClass: NameFn?
    private let entryGetName: NameFn?

    init?(library: DynamicLibrary? = .ioKit) {
        guard let library,
              let serviceMatching = library.symbol("IOServiceMatching", as: ServiceMatchingFn.self),
              let getMatchingService = library.symbol("IOServiceGetMatchingService", as: GetMatchingServiceFn.self),
              let getMatchingServices = library.symbol("IOServiceGetMatchingServices", as: GetMatchingServicesFn.self),
              let iteratorNext = library.symbol("IOIteratorNext", as: IteratorNextFn.self),
              let objectRelease = library.symbol("IOObjectRelease", as: ObjectReleaseFn.self),
              let createProperties = library.symbol("IORegistryEntryCreateCFProperties", as: CreatePropertiesFn.self),
              let createProperty = library.symbol("IORegistryEntryCreateCFProperty", as: CreatePropertyFn.self)
        else { return nil }
        self.serviceMatching = serviceMatching
        self.getMatchingService = getMatchingService
        self.getMatchingServices = getMatchingServices
        self.iteratorNext = iteratorNext
        self.objectRelease = objectRelease
        self.createProperties = createProperties
        self.createProperty = createProperty
        objectGetClass = library.symbol("IOObjectGetClass", as: NameFn.self)
        entryGetName = library.symbol("IORegistryEntryGetName", as: NameFn.self)
    }

    // `IOServiceGetMatchingService(s)` consumes the +1 reference returned by
    // `IOServiceMatching`, so the dictionary is handed over unretained below rather than
    // letting ARC release it a second time. The port 0 is `kIOMainPortDefault`.

    /// The first service of a class.
    func firstService(matching className: String) -> Service? {
        guard let matching = serviceMatching(className) else { return nil }
        let object = getMatchingService(0, matching.takeUnretainedValue())
        return object == 0 ? nil : Service(object, release: objectRelease)
    }

    /// Up to `limit` services of a class. An unknown class matches nothing, which is an
    /// empty list and not a failure.
    func services(matching className: String, limit: Int) -> Result<[Service], Failure> {
        guard let matching = serviceMatching(className) else { return .success([]) }
        var iterator: UInt32 = 0
        let result = getMatchingServices(0, matching.takeUnretainedValue(), &iterator)
        guard result == KERN_SUCCESS else { return .failure(Failure(code: result)) }
        defer { _ = objectRelease(iterator) }
        var services: [Service] = []
        while services.count < limit {
            let object = iteratorNext(iterator)
            guard object != 0 else { break }
            services.append(Service(object, release: objectRelease))
        }
        return .success(services)
    }

    /// Every property of a service in one read. Complete on macOS and in the simulator;
    /// on a phone the sandbox filters it, key by key, and logs each denial.
    func properties(of service: Service) -> Result<[String: Any], Failure> {
        var properties: Unmanaged<CFDictionary>?
        let result = createProperties(service.object, &properties, kCFAllocatorDefault, 0)
        guard result == KERN_SUCCESS else { return .failure(Failure(code: result)) }
        return .success(properties?.takeRetainedValue() as? [String: Any] ?? [:])
    }

    /// One property by name, which is quiet where the whole-entry read is not.
    func property(_ key: String, of service: Service) -> Any? {
        createProperty(service.object, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    func className(of service: Service) -> String? { name(of: service, using: objectGetClass) }
    func entryName(of service: Service) -> String? { name(of: service, using: entryGetName) }

    /// `io_name_t` is a 128-byte C buffer; it has no Swift type without IOKit's
    /// headers, which iOS does not ship, so it is spelled out here.
    private func name(of service: Service, using function: NameFn?) -> String? {
        guard let function else { return nil }
        var buffer = [CChar](repeating: 0, count: 128)
        guard function(service.object, &buffer) == KERN_SUCCESS else { return nil }
        // Up to the terminator, then decoded: `String(cString:)` on an array is
        // deprecated, and the name is ASCII in practice but UTF-8 is what it is.
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let text = String(decoding: bytes, as: UTF8.self)
        return text.isEmpty ? nil : text
    }
}
