import Foundation

/// Battery and power-adapter state from IOKit: the `IOPMPowerSource` registry entry
/// and powerd's own descriptions.
///
/// IOKit is private on iOS, which is the reason MiniWatts can never pass App Store
/// review. What actually survives the iOS sandbox (verified on iOS 26):
/// - `IOPMPowerSource` registry: only `BatteryInstalled` and `ExternalConnected`.
/// - powerd `IOPSCopyPowerSourcesInfo`: percent, charging flags, low power mode.
/// - powerd `IOPSCopyExternalPowerAdapterDetails`: the full USB-PD handshake.
/// - `IOPSCopyChargeStatus`: refused (kIOReturnNotPrivileged), kept for the record.
nonisolated final class IOKitBattery {
    private typealias CopyPowerSourcesInfoFn = @convention(c) () -> Unmanaged<CFTypeRef>?
    private typealias CopyPowerSourcesListFn = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias GetPowerSourceDescriptionFn =
        @convention(c) (CFTypeRef, CFTypeRef) -> Unmanaged<CFDictionary>?
    private typealias CopyAdapterDetailsFn = @convention(c) () -> Unmanaged<CFDictionary>?
    private typealias CopyChargeStatusFn =
        @convention(c) (UnsafeMutablePointer<Unmanaged<CFTypeRef>?>) -> Int32

    private static let serviceClass = "IOPMPowerSource"

    private let registry: IORegistry
    private let copyPowerSourcesInfo: CopyPowerSourcesInfoFn?
    private let copyPowerSourcesList: CopyPowerSourcesListFn?
    private let powerSourceDescription: GetPowerSourceDescriptionFn?
    private let copyAdapterDetails: CopyAdapterDetailsFn?
    /// Nil once it has refused: see `readChargeStatus()`.
    private var copyChargeStatus: CopyChargeStatusFn?

    init?() {
        guard let library = DynamicLibrary.ioKit, let registry = IORegistry(library: library) else { return nil }
        self.registry = registry
        copyPowerSourcesInfo = library.symbol("IOPSCopyPowerSourcesInfo")
        copyPowerSourcesList = library.symbol("IOPSCopyPowerSourcesList")
        powerSourceDescription = library.symbol("IOPSGetPowerSourceDescription")
        copyAdapterDetails = library.symbol("IOPSCopyExternalPowerAdapterDetails")
        copyChargeStatus = library.symbol("IOPSCopyChargeStatus")
    }

    /// The whole `IOPMPowerSource` entry. Complete on macOS and in the simulator,
    /// filtered to two keys on a real iPhone.
    func readRegistry() -> RawProperties {
        guard let service = registry.firstService(matching: Self.serviceClass),
              case .success(let properties) = registry.properties(of: service) else { return RawProperties() }
        return RawProperties(properties)
    }

    /// Named properties of the entry, one read each.
    ///
    /// The whole-entry read is denied key by key on iOS, and each denial is a kernel
    /// `deny(1) iokit-get-properties` line in the log, about twenty a tick. When a paired
    /// reading already supplies the full entry only the two live keys are wanted, and
    /// asking for them by name is quiet.
    func readRegistry(keys: [String]) -> RawProperties {
        guard let service = registry.firstService(matching: Self.serviceClass) else { return RawProperties() }
        return RawProperties(keys.reduce(into: [:]) { result, key in
            result[key] = registry.property(key, of: service)
        })
    }

    /// One description per power source from powerd.
    func readPowerSources() -> [RawProperties] {
        guard let copyPowerSourcesInfo, let copyPowerSourcesList, let powerSourceDescription,
              let blob = copyPowerSourcesInfo()?.takeRetainedValue(),
              let list = copyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return [] }
        return list.compactMap {
            (powerSourceDescription(blob, $0)?.takeUnretainedValue() as? [String: Any]).map(RawProperties.init)
        }
    }

    /// The connected adapter's description, including the advertised USB-PD profile menu.
    func readAdapterDetails() -> RawProperties? {
        (copyAdapterDetails?()?.takeRetainedValue() as? [String: Any]).map(RawProperties.init)
    }

    private static let notPrivileged = Int32(bitPattern: 0xe000_02c1) // kIOReturnNotPrivileged

    /// powerd's charge status, e.g. `chargeStatus = "Charging On Hold"`.
    ///
    /// Privileged on iOS; kept because it works on macOS and in the simulator. A process
    /// does not gain the privilege while it runs, so after one refusal it is not asked again.
    func readChargeStatus() -> RawProperties? {
        guard let copyChargeStatus else { return nil }
        var out: Unmanaged<CFTypeRef>?
        let result = copyChargeStatus(&out)
        if result == Self.notPrivileged { self.copyChargeStatus = nil }
        guard result == 0 else { return nil }
        return (out?.takeRetainedValue() as? [String: Any]).map(RawProperties.init)
    }
}
