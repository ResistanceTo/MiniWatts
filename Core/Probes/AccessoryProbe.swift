import Foundation

/// Asks the IOKit registry for the accessory-manager family: the nodes iOS keeps
/// for whatever is plugged into the USB-C port.
///
/// This exists to settle one question that cannot be answered by reading headers:
/// **does anything in `IOAccessoryManager` survive the app sandbox?** The answer
/// decides whether MiniWatts can ever name the charger's own manufacturer, model
/// and serial, report the port's connect type and current limit, or say anything
/// at all about the cable — everything issue #7 asked for.
///
/// Where the names come from. `/usr/lib/libIOAccessoryManager.dylib` is on every
/// iPhone; disassembling it (iOS 27, iPhone18,4) shows that its getters are not
/// user-client calls at all — `IOAccessoryManagerGetUSBChargingVoltage` is
/// literally `IORegistryEntryCreateCFProperty(service, "IOAccessoryUSBChargingVoltage")`
/// followed by `CFNumberGetValue`, and `IOAccessoryManagerGetUSBConnectType` is a
/// bulk `IORegistryEntryCreateCFProperties` plus two dictionary lookups. So there
/// is nothing to gain from calling those functions with guessed signatures: read
/// the same registry keys directly, which is what this does. `IOServiceMatching`
/// is called with the literal `"IOAccessoryManager"` in that library, so the class
/// name below is measured rather than assumed; the rest of the candidate classes
/// and every key is a string lifted from the same binary's `__cstring` section.
///
/// Both a bulk fetch and a per-key fetch are made for each service, and both are
/// recorded. The sandbox filters `IOPMPowerSource` down to two keys rather than
/// refusing it outright, so "the dictionary came back" is not the same question as
/// "this key came back", and a probe that only did one of the two could report a
/// wall that is not there.
///
/// Nothing here writes, opens a user client, or has a side effect: every call is a
/// registry read. A class that does not exist returns an empty iterator, which is
/// a result and not an error — the report keeps those rows so the dump says which
/// of macOS's USB-PD nodes iOS does not have.
nonisolated enum AccessoryProbe {
    // MARK: Report

    struct KeyReading: Identifiable, Hashable, Sendable {
        let key: String
        /// nil when the key returned nothing: absent, or filtered away.
        let value: ProbedValue?
        var id: String { key }
    }

    struct ServiceReading: Identifiable, Hashable, Sendable {
        let matchedClass: String
        let index: Int
        /// What the service calls itself, which may be a subclass of the matched name.
        let className: String
        let name: String
        /// Everything `IORegistryEntryCreateCFProperties` returned.
        let bulk: [String: ProbedValue]
        /// Set when the bulk fetch failed outright, as an IOReturn.
        let bulkError: String?
        /// The targeted reads, including the ones that came back empty.
        let keys: [KeyReading]
        var id: String { "\(matchedClass)#\(index)" }

        var readableKeys: [KeyReading] { keys.filter { $0.value != nil } }
    }

    struct ClassReading: Identifiable, Hashable, Sendable {
        let className: String
        /// Set when the match itself was refused, as opposed to matching nothing.
        let matchError: String?
        let services: [ServiceReading]
        var id: String { className }
    }

    struct Report: Hashable, Sendable {
        /// Whether `libIOAccessoryManager.dylib` loaded, and how many of the
        /// getters below it still exports. Presence only — none of them is called.
        let library: String
        let symbols: [String: Bool]
        let classes: [ClassReading]

        var serviceCount: Int { classes.reduce(0) { $0 + $1.services.count } }
        var readableKeyCount: Int {
            classes.reduce(0) { $0 + $1.services.reduce(0) { $0 + $1.readableKeys.count } }
        }
        /// The one-line verdict, which is the whole point of running this.
        var headline: String {
            guard serviceCount > 0 else { return "No accessory service matched." }
            return "\(serviceCount) services, \(readableKeyCount) keys readable."
        }
    }

    // MARK: What to ask for

    /// Candidate registry classes. The first group is iOS's own accessory family,
    /// taken from `libIOAccessoryManager`'s string table — only `IOAccessoryManager`
    /// is known to be a class there, the others may turn out to be property keys,
    /// in which case they simply match nothing. The second group is what WhatCable
    /// reads on macOS: the USB-PD port-partner and cable e-marker nodes, listed so
    /// the dump states plainly whether iOS publishes them at all.
    private static let classNames = [
        "IOAccessoryManager",
        "IOAccessoryPort",
        "IOAccessoryDevicePort",
        "IOAccessoryPrimaryDevicePort",
        "IOAccessoryIDBusTransport",
        "IOPortTransportStateCC",
        "IOPortTransportComponentCCUSBPDSOP",
        "IOPortTransportComponentCCUSBPDSOPp",
        "IOPortFeaturePowerSource",
        "AppleHPMDeviceHALType3",
        "AppleHPMLDCMType2",
    ]

    /// Every key worth asking each matched service for. The `IOAccessory*` names
    /// are verbatim from `libIOAccessoryManager`; the trailing group is what the
    /// macOS USB-PD nodes carry, including the `Metadata` dictionary whose `VDOs`
    /// array is the cable's e-marker.
    private static let keyNames = [
        "IOAccessoryUSBConnectType",
        "IOAccessoryUSBConnectTypePublished",
        "IOAccessoryUSBActive",
        "IOAccessoryUSBChargingVoltage",
        "IOAccessoryUSBCurrentLimit",
        "IOAccessoryUSBCurrentLimitBase",
        "IOAccessoryUSBCurrentLimitMaximum",
        "IOAccessoryUSBCurrentLimitOffset",
        "IOAccessoryPowerMode",
        "IOAccessoryActivePowerMode",
        "IOAccessorySupportedPowerModes",
        "IOAccessoryPowerCurrentLimits",
        "IOAccessorySleepPowerCurrentLimit",
        "IOAccessoryDetect",
        "IOAccessoryID",
        "IOAccessoryDigitalID",
        "IOAccessoryAccessoryManufacturer",
        "IOAccessoryAccessoryName",
        "IOAccessoryAccessoryModelNumber",
        "IOAccessoryAccessorySerialNumber",
        "IOAccessoryAccessoryFirmwareVersion",
        "IOAccessoryAccessoryHardwareVersion",
        "IOAccessoryAccessoryPPID",
        "IOAccessoryAccessoryVersionInfo",
        "IOAccessoryManagerType",
        "IOAccessoryManagerAccessoryDeviceUID",
        "IOAccessoryManagerSleepPower",
        "IOAccessoryTransportType",
        "IOAccessoryPortStreamType",
        "IOAccessoryPortManagerPrimaryPort",
        "IOAccessoryInterfaceDeviceInfo",
        "FeaturesSupported",
        "TransportType",
        "Metadata",
        "Vendor ID",
        "Product ID",
        "Vendor ID (SOP1)",
        "Product ID (SOP1)",
        "Specification Revision",
    ]

    /// Read-only getters in `libIOAccessoryManager`, checked for presence with
    /// `dlsym` and never called. Whether the symbol is still exported says which
    /// iOS version removed what — the same way `+sharedInstance` disappearing from
    /// `BCBatteryDeviceController` was the whole story on the Devices tab.
    private static let symbolNames = [
        "IOAccessoryManagerGetUSBConnectType",
        "IOAccessoryManagerGetUSBConnectTypePublished",
        "IOAccessoryManagerGetUSBChargingVoltage",
        "IOAccessoryManagerGetUSBCurrentLimit",
        "IOAccessoryManagerGetUSBCurrentLimitMaximum",
        "IOAccessoryManagerGetAccessoryID",
        "IOAccessoryManagerGetDigitalID",
        "IOAccessoryManagerGetType",
        "IOAccessoryManagerGetPowerMode",
        "IOAccessoryManagerGetActivePowerMode",
        "IOAccessoryManagerCopyDeviceInfo",
        "IOAccessoryManagerCopyAccessoryDeviceUID",
        "IOAccessoryManagerGetServiceWithPrimaryPort",
        "IOAccessoryManagerLDCMGetMeasurementStatus",
        "IOAccessoryEAInterfaceCopyDeviceVendorName",
        "IOAccessoryEAInterfaceCopyDeviceSerialNumber",
    ]

    // MARK: Probe

    /// A registry family with an unexpected number of nodes is interesting, but the debug
    /// page is not the place to render hundreds of them.
    private static let serviceLimit = 16

    /// Nil when IOKit itself could not be opened. Off the main actor: it is eleven class
    /// matches and up to thirty-nine reads for each service found.
    @concurrent
    static func run() async -> Report? {
        guard let registry = IORegistry() else { return nil }
        let library = DynamicLibrary(path: "/usr/lib/libIOAccessoryManager.dylib")
        let symbols = Dictionary(uniqueKeysWithValues: symbolNames.map { ($0, library?.exports($0) ?? false) })
        let status = library == nil
            ? "libIOAccessoryManager.dylib did not load"
            : "libIOAccessoryManager.dylib loaded, \(symbols.values.count { $0 })/\(symbolNames.count) getters exported"
        return Report(library: status, symbols: symbols, classes: classNames.map { read(class: $0, in: registry) })
    }

    private static func read(class className: String, in registry: IORegistry) -> ClassReading {
        switch registry.services(matching: className, limit: serviceLimit) {
        case .failure(let failure):
            ClassReading(className: className, matchError: failure.text, services: [])
        case .success(let services):
            ClassReading(className: className, matchError: nil, services: services.enumerated().map { index, service in
                read(service, matchedClass: className, index: index, in: registry)
            })
        }
    }

    private static func read(_ service: IORegistry.Service, matchedClass: String, index: Int,
                             in registry: IORegistry) -> ServiceReading {
        var bulk: [String: ProbedValue] = [:]
        var bulkError: String?
        switch registry.properties(of: service) {
        case .success(let properties):
            for (key, value) in properties { bulk[key] = ProbedValue(value, for: key, describe: describe) }
        case .failure(let failure):
            bulkError = failure.text
        }
        return ServiceReading(matchedClass: matchedClass,
                              index: index,
                              className: registry.className(of: service) ?? matchedClass,
                              name: registry.entryName(of: service) ?? "?",
                              bulk: bulk,
                              bulkError: bulkError,
                              keys: keyNames.map { key in
                                  KeyReading(key: key, value: registry.property(key, of: service)
                                      .map { ProbedValue($0, for: key, describe: describe) })
                              })
    }

    /// Data is hexed rather than described: a digital ID or an e-marker VDO array
    /// is the one thing here worth seeing byte for byte, and `String(describing:)`
    /// renders it as a byte count.
    private static func describe(_ value: Any) -> String {
        if let data = value as? Data {
            let hex = data.prefix(64).map { String(format: "%02x", $0) }.joined()
            return data.count > 64 ? "<\(hex)… \(data.count) bytes>" : "<\(hex)>"
        }
        let text = String(describing: value).replacingOccurrences(of: "\n", with: " ")
        return text.count > 240 ? String(text.prefix(240)) + "…" : text
    }
}
