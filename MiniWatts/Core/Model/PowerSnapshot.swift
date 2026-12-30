import Foundation

/// Confidence state for the system's charge-hold decision.
///
/// A missing battery-current sensor is evidence we do not have, rather than
/// evidence that charging is being held. Keeping that distinction prevents the
/// UI from presenting an inferred hold as a fact.
nonisolated enum ChargeHoldState: String, Codable, Hashable, Sendable {
    case held
    case notHeld
    case unknown
}

/// One advertised USB-PD / HVC power profile from the adapter's menu.
nonisolated struct PDProfile: Identifiable, Hashable {
    /// Whether the charger holds one voltage, or lets the phone pick one in a range.
    /// Inferred from the entry's place in the menu — see `PowerSnapshot.adapterProfiles`.
    enum Kind: Hashable {
        case fixed
        /// Adjustable voltage supply, up to 20 V (USB PD 3.2).
        case sprAVS
        /// Adjustable voltage supply above 20 V.
        case eprAVS
    }

    let index: Int
    /// The voltage of a fixed profile, the top of the range of an adjustable one.
    let voltageMillivolts: Int
    let currentMilliamps: Int
    var kind: Kind = .fixed

    var id: Int { index }
    var isAdjustable: Bool { kind != .fixed }
    var volts: Double { Double(voltageMillivolts) / 1000 }
    var amps: Double { Double(currentMilliamps) / 1000 }
    var watts: Double { volts * amps }

    /// The bottom of an adjustable range comes from the USB PD standard, not from iOS,
    /// which reports the top alone.
    var label: String {
        switch kind {
        case .fixed: String(format: "%.1f V × %.2f A", volts, amps)
        case .sprAVS: String(format: "9–%.0f V × %.2f A", volts, amps)
        case .eprAVS: String(format: "15–%.0f V × %.2f A", volts, amps)
        }
    }
}

/// The voltage and current ceiling in force, as the adapter dictionary reports them.
///
/// On a fixed profile this repeats the menu entry. On an adjustable one it does not:
/// an iPhone 18 Pro on a 9–20 V entry read 18.0 V here with 17.52 V at the port.
nonisolated struct PDContract: Hashable {
    let voltageMillivolts: Int
    let currentMilliamps: Int

    var volts: Double { Double(voltageMillivolts) / 1000 }
    var amps: Double { Double(currentMilliamps) / 1000 }
    var watts: Double { volts * amps }
    var label: String { String(format: "%.1f V × %.2f A", volts, amps) }
}

/// Every temperature sensor that sits in one zone of the phone.
nonisolated struct ZoneTemperatures: Identifiable, Hashable {
    let zone: ThermalZone
    /// Every reading in the zone, hottest first, calibration constants last.
    let readings: [HIDSensors.Reading]
    /// The one number that stands for the zone — on the heat map and in the zone's
    /// header. The hottest *live* reading, except in the battery zone, where it is
    /// the median: the same figure `PowerSnapshot.batteryTemperature` gives, so the
    /// map's battery pin and the Battery readout beside it cannot disagree. Nil when
    /// the zone has nothing but calibration constants in it.
    let representative: Double?

    var id: ThermalZone { zone }
}

/// One reading of everything the app can learn about power, merged from four sources:
/// - `registry`:   IOKit `IOPMPowerSource` (complete on the simulator, two keys on iOS)
/// - `powerSource`: powerd's battery description
/// - `adapterDetails`: powerd's adapter description, including the PD profile menu
/// - `sensors`: PMU / charger readings from `IOHIDEventSystemClient`
///
/// Everything derived from `sensors` is resolved once, here in `init`, and stored.
/// It used to be computed on every access, which read well but meant a SwiftUI body
/// asking for the battery temperature four times did four linear scans of forty-odd
/// readings and called `SensorCatalog.zone(for:)` — which lowercases and splits the
/// name — once per sensor per scan. At one snapshot a second and several bodies per
/// snapshot that added up to real work in the render pass. The raw dictionaries stay
/// computed: those are single hash lookups.
/// SensorProbe hands this immutable snapshot to the main actor. Its raw IOKit
/// property-list dictionaries are bridged to Swift dictionaries and no caller
/// mutates their values after construction.
/// TODO: model raw diagnostics as typed Sendable values and remove @unchecked.
nonisolated struct PowerSnapshot: @unchecked Sendable {
    let date: Date
    let registry: [String: Any]
    let powerSource: [String: Any]?
    let adapterDetails: [String: Any]?
    let sensors: [HIDSensors.Reading]
    let chargeStatus: [String: Any]?
    /// When `registry` was filled from Remote Pairing (`RemoteBattery`) rather than the
    /// sandbox's two keys, the moment that reading arrived. Nil for a sandbox-only
    /// snapshot — always in the widget extension.
    let remoteReadAt: Date?

    // MARK: - Derived from the sensors, resolved once

    /// `sensors` with each SMC key's copies merged into one reading — see
    /// `mergingCopies`. Everything derived below is read from this list; `sensors`
    /// stays as the services reported it, for Raw data.
    let readings: [HIDSensors.Reading]

    /// Every temperature sensor, in the order the services were enumerated.
    let temperatures: [HIDSensors.Reading]
    /// Temperature sensors grouped by where they sit in the phone.
    let temperaturesByZone: [ZoneTemperatures]
    /// The hottest live sensor anywhere in the phone.
    let hottestSensor: HIDSensors.Reading?
    /// Temperature values that were present in the raw HID stream but were not
    /// safe to use as a derived reading. The raw sensor remains available in the
    /// Debug screen so a model-specific mapping can be investigated later.
    let temperatureWarnings: [String]
    /// Live battery-zone readings used to calculate the representative battery
    /// temperature. Keeping every reading makes the aggregation visible in the UI.
    let batteryTemperatureReadings: [HIDSensors.Reading]

    let usbInputVoltage: Double?
    let usbInputCurrent: Double?
    let wirelessInputVoltage: Double?
    let wirelessInputCurrent: Double?
    let batteryRailVoltage: Double?
    let batteryRailCurrent: Double?

    /// Power arriving from the adapter, in watts. Voltage × current at the port,
    /// or at the coil when charging wirelessly.
    ///
    /// Wireless usually stops at nil on purpose. powerd does report the pad's
    /// voltage and current, but those are the negotiated ceiling and do not move
    /// with the draw, so there is no honest input figure to put on the dial. With
    /// Remote Pairing the gauge's telemetry has one: see `inputTelemetry`.
    ///
    /// Also nil when the sensors answered but their product cannot be the whole
    /// input — see `partialInputWatts`.
    let inputWatts: Double?
    /// What the input sensors multiply out to when that cannot be all of the input:
    /// more power is reaching the cell than they account for. nil whenever
    /// `inputWatts` is trusted, or there was nothing to multiply.
    ///
    /// An iPad Pro M1 showed 6.41 W "from charger" beside 16.6 W into the cell, and
    /// an iPhone 18 Pro Max read 21.8 W while an inline meter on the same cable read
    /// 14.55 V × 2.99 A — the voltage right, the current half. On those models
    /// `IQ0u` evidently sees one of several input paths. Which one is not known, so
    /// the figure is kept for Raw data and for saying why the input is missing, and
    /// is otherwise treated as no reading: nothing is integrated or derived from it.
    let partialInputWatts: Double?
    /// Set when `inputWatts` is the gauge's own telemetry rather than a sensor pair:
    /// a wireless charge read through Remote Pairing. See `wirelessTelemetry`.
    let inputTelemetry: InputTelemetry?
    /// Power crossing into (+) or out of (−) the battery, in watts.
    let batteryWatts: Double?

    private let zoneHottest: [ThermalZone: HIDSensors.Reading]
    /// Whether the HID cell-current rail is the figure to use (see `batteryWatts`).
    private let railCurrentPreferred: Bool
    /// Whether a second USB-C input current sensor (`QQ0u`) was found and added to
    /// `usbInputCurrent`. When true the half-reading caution no longer applies.
    private let countsAuxInputCurrent: Bool
    /// Set by `PowerMonitor` after a short debounce. Standalone reads (widgets,
    /// Shortcuts) leave this nil and use the sensor evidence directly.
    private var holdStateOverride: ChargeHoldState?

    init(date: Date = .now,
         registry: [String: Any] = [:],
         powerSource: [String: Any]? = nil,
         adapterDetails: [String: Any]? = nil,
         sensors: [HIDSensors.Reading] = [],
         chargeStatus: [String: Any]? = nil,
         remoteReadAt: Date? = nil) {
        self.date = date
        self.remoteReadAt = remoteReadAt
        self.registry = registry
        self.powerSource = powerSource
        self.adapterDetails = adapterDetails
        self.sensors = sensors
        self.chargeStatus = chargeStatus
        self.holdStateOverride = nil
        let externalConnected = Self.externalConnected(registry: registry, powerSource: powerSource)
        let readings = Self.mergingCopies(sensors)
        self.readings = readings

        // Names repeat — an iPhone 17 reports four separate sensors all called
        // "gas gauge battery" — so first wins, which is what a linear `first(where:)`
        // over the service list used to do. Lookups go by SMC key first; the name is
        // the fallback for a service that publishes no key.
        var byName: [String: HIDSensors.Reading] = [:]
        var byKey: [String: HIDSensors.Reading] = [:]
        var temperatures: [HIDSensors.Reading] = []
        var temperatureWarnings: [String] = []
        for reading in readings {
            if byName[reading.name] == nil { byName[reading.name] = reading }
            if !reading.key.isEmpty, byKey[reading.key] == nil { byKey[reading.key] = reading }
            // A reading on the temperature page that no phone could produce is not a
            // temperature — it is a sentinel or a raw counter, and it used to be drawn
            // on the heat map as if it were a reading. It stays in `sensors`, which
            // Raw data shows unedited, and out of everything that treats a number as
            // degrees.
            guard reading.kind == .temperature else { continue }
            guard HIDSensors.plausibleCelsius.contains(reading.value) else {
                temperatureWarnings.append(Self.temperatureWarning(for: reading, reason: "outside the plausible Celsius range"))
                continue
            }
            if let reason = Self.derivedTemperatureRejectionReason(for: reading,
                                                                    allSensors: readings,
                                                                    externalConnected: externalConnected) {
                temperatureWarnings.append(Self.temperatureWarning(for: reading, reason: reason))
                continue
            }
            temperatures.append(reading)
        }
        self.temperatures = temperatures
        self.temperatureWarnings = temperatureWarnings

        /// The reading for an SMC key, or failing that the first one with this name.
        func sensor(_ key: String, _ name: String) -> Double? {
            (byKey[key] ?? byName[name])?.value
        }
        func rail(_ kind: HIDSensors.Kind, _ fragments: [String]) -> Double? {
            readings.first { reading in
                reading.kind == kind && fragments.contains { reading.name.localizedCaseInsensitiveContains($0) }
            }?.value
        }

        let usbVoltage = sensor("VQ0u", "Charger VQ0u") ?? rail(.voltage, ["VQ0u"])
        let usbCurrent = sensor("IQ0u", "Charger IQ0u") ?? rail(.current, ["IQ0u"])
        // On iPhone19,x above ~30 W the USB-C input splits across two current-sense
        // channels: `IQ0u` reports one and `QQ0u` the other (issue #16: 1.513 A + ~1.39 A
        // against a 2.99 A meter reading). Add the second only when the port is live on a
        // wired charger and the reading is plausible; elsewhere `QQ0u` is absent or zero.
        let auxUSBInputCurrent = readings.first { $0.key == "QQ0u" && $0.kind == .current }?.value
        let countsAux = externalConnected && (usbVoltage ?? 0) > 0.5 && usbCurrent != nil
            && (auxUSBInputCurrent.map { $0 > 0.05 && $0 < 20 } ?? false)
        let combinedUSBCurrent = usbCurrent.map { $0 + (countsAux ? (auxUSBInputCurrent ?? 0) : 0) }
        // Matched on the rail rather than the full name: "Q1u" is the charge IC's
        // second upstream port, which is where the wireless coil lands. Naming varies
        // between phone models, and a current sensor for this rail may not exist at
        // all — on the models checked so far only the voltage is exposed.
        let coilVoltage = byKey["VQ1u"]?.value ?? rail(.voltage, ["Q1u"])
        let coilCurrent = byKey["IQ1u"]?.value ?? rail(.current, ["Q1u"])
        let cellCurrent = sensor("IQ0B", "Charger IQ0B") ?? rail(.current, ["IQ0B"])
        let cellVoltage = sensor("VQ0l", "Charger VQ0l")
            ?? sensor("VP0u", "PMU VP0u")
            ?? rail(.voltage, ["VQ0l", "VP0u"])

        usbInputVoltage = usbVoltage
        usbInputCurrent = combinedUSBCurrent
        countsAuxInputCurrent = countsAux
        wirelessInputVoltage = coilVoltage
        wirelessInputCurrent = coilCurrent
        batteryRailVoltage = cellVoltage
        batteryRailCurrent = cellCurrent

        let sensedInputWatts: Double?
        if let voltage = usbVoltage, let current = combinedUSBCurrent, voltage > 0.5 {
            sensedInputWatts = voltage * current
        } else if let voltage = coilVoltage, let current = coilCurrent, voltage > 0.5 {
            sensedInputWatts = voltage * current
        } else {
            sensedInputWatts = nil
        }

        let registryVoltage = Self.int("Voltage", in: registry).map { Double($0) / 1000 }
        let registryCurrent = Self.int("InstantAmperage", in: registry).map { Double($0) / 1000 }
        // The HID rail first. On a phone the registry only has `Voltage` and
        // `InstantAmperage` when they came through Remote Pairing, and there they trail
        // the rail by 15–20 s: fine on battery, where no rail current exists and the
        // registry turns the discharge figure from an estimate into a measurement, but a
        // charge's power steps would show up twenty seconds late. The simulator has no
        // rails, so there the registry (the Mac's battery) answers as before.
        // A rail that reads exactly zero on battery is no reading of the discharge.
        let railAnswers = cellCurrent.map { externalConnected || $0 != 0 || registryCurrent == nil } ?? false
        self.railCurrentPreferred = railAnswers
        let cellWatts: Double?
        if railAnswers, let current = cellCurrent, let voltage = cellVoltage ?? registryVoltage {
            cellWatts = current * voltage
        } else if let current = registryCurrent, let voltage = registryVoltage ?? cellVoltage {
            cellWatts = voltage * current
        } else {
            cellWatts = nil
        }
        batteryWatts = cellWatts

        let telemetry = sensedInputWatts == nil && externalConnected
            ? Self.wirelessTelemetry(registry: registry, at: date,
                                     coilPowered: (coilVoltage ?? 0) > 1 && (usbVoltage ?? 0) < 1)
            : nil
        inputTelemetry = telemetry
        if let telemetry {
            // Not put through `exceedsInput`: the cell rail is live and this is not, so
            // a load step would blank the input for as long as the telemetry trails.
            inputWatts = telemetry.inputWatts
            partialInputWatts = nil
        } else if let sensed = sensedInputWatts, let cell = cellWatts, Self.exceedsInput(cell: cell, input: sensed) {
            inputWatts = nil
            partialInputWatts = sensed
        } else {
            inputWatts = sensedInputWatts
            partialInputWatts = nil
        }

        // One pass over the temperature sensors: `SensorCatalog.zone(for:)` lowercases
        // and splits the name, so it is called exactly once per sensor per snapshot.
        var grouped: [ThermalZone: [HIDSensors.Reading]] = [:]
        var hottestByZone: [ThermalZone: HIDSensors.Reading] = [:]
        var hottestOverall: HIDSensors.Reading?
        for reading in temperatures {
            let zone = SensorCatalog.zone(for: reading.name)
            grouped[zone, default: []].append(reading)
            guard Self.isLiveTemperature(reading) else { continue }
            if reading.value > (hottestByZone[zone]?.value ?? -.greatestFiniteMagnitude) {
                hottestByZone[zone] = reading
            }
            if reading.value > (hottestOverall?.value ?? -.greatestFiniteMagnitude) {
                hottestOverall = reading
            }
        }
        zoneHottest = hottestByZone
        hottestSensor = hottestOverall
        let batteryReadings = (grouped[.battery] ?? [])
            .filter(Self.isLiveTemperature)
            .sorted { $0.value < $1.value }
        batteryTemperatureReadings = batteryReadings
        let batteryMedian = Self.median(batteryReadings.map(\.value))
        temperaturesByZone = grouped
            .map { zone, readings in
                ZoneTemperatures(
                    zone: zone,
                    // Live readings first, hottest first within each half. A
                    // calibration constant sinking to the bottom of its own zone is
                    // the point: it is still listed, it just never leads.
                    readings: readings.sorted { left, right in
                        let leftLive = Self.isLiveTemperature(left)
                        let rightLive = Self.isLiveTemperature(right)
                        if leftLive != rightLive { return leftLive }
                        return left.value > right.value
                    },
                    representative: zone == .battery ? batteryMedian : hottestByZone[zone]?.value
                )
            }
            .sorted { $0.zone.order < $1.zone.order }
    }

    // MARK: - Charge state

    var isCharging: Bool {
        if registry["IsCharging"] != nil { return bool("IsCharging", in: registry) }
        return bool("Is Charging", in: powerSource)
    }

    var externalConnected: Bool {
        Self.externalConnected(registry: registry, powerSource: powerSource)
    }

    var fullyCharged: Bool {
        if registry["FullyCharged"] != nil { return bool("FullyCharged", in: registry) }
        if bool("Is Charged", in: powerSource) { return true }
        return externalConnected && !isCharging && (percent ?? 0) >= 100
    }

    var isFinishingCharge: Bool { bool("Is Finishing Charge", in: powerSource) }
    var lowPowerMode: Bool { bool("LPM Active", in: powerSource) }
    var percent: Int? { int("CurrentCapacity", in: registry) ?? int("Current Capacity", in: powerSource) }

    /// e.g. "Charging On Hold". Privileged on iOS, so usually nil there.
    var chargeStatusText: String? { chargeStatus?["chargeStatus"] as? String }

    /// The direct evidence available in this snapshot, before the monitor's
    /// hysteresis filter is applied.
    var measuredHoldState: ChargeHoldState {
        if let text = chargeStatusText {
            let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return normalized == "charging on hold" || normalized == "on hold" ? .held : .notHeld
        }
        guard externalConnected, !isCharging, !fullyCharged,
              let level = percent, level >= 50, level < 100 else { return .notHeld }
        // The merged current, not the HID rail alone. On a phone they are the same
        // number. Where the registry answers instead — the simulator — the rail is
        // absent, and asking only the rail called the hold unknown beside a cell
        // current reading of 0.00 A on the same screen.
        guard let current = batteryCurrent else { return .unknown }
        return abs(current) < 0.3 ? .held : .notHeld
    }

    /// The debounced state in the main app, or the measured state for a
    /// standalone snapshot.
    var holdState: ChargeHoldState { holdStateOverride ?? measuredHoldState }

    mutating func setHoldStateOverride(_ state: ChargeHoldState?) {
        holdStateOverride = state
    }

    var isChargingOnHold: Bool { holdState == .held }

    var holdIsUnknown: Bool {
        holdState == .unknown
    }

    var holdIsInferred: Bool { chargeStatusText == nil && isChargingOnHold }

    var statusText: LocalizedStringResource {
        if isChargingOnHold { return "Charging on hold" }
        if fullyCharged && externalConnected { return "Full" }
        if isCharging { return isFinishingCharge ? "Finishing charge" : "Charging" }
        if externalConnected { return "Plugged in, not charging" }
        return "On battery"
    }

    /// Minutes to full while charging, to empty otherwise.
    var timeRemainingMinutes: Int? {
        if let value = int("TimeRemaining", in: registry), value > 0, value != 65535 { return value }
        let key = isCharging ? "Time to Full Charge" : "Time to Empty"
        if let value = int(key, in: powerSource), value > 0 { return value }
        return nil
    }

    // MARK: - Registry electricals (simulator / macOS only)

    var registryVoltage: Double? { int("Voltage", in: registry).map { Double($0) / 1000 } }
    /// Positive while charging, negative while discharging.
    var registryCurrent: Double? { int("InstantAmperage", in: registry).map { Double($0) / 1000 } }
    /// Hundredths of a degree on every model checked — but a model that scales it
    /// differently would put a nonsense number on the Power tab, so it goes through
    /// the same plausibility check as the HID sensors.
    var registryTemperature: Double? {
        int("Temperature", in: registry)
            .map { Double($0) / 100 }
            .flatMap { HIDSensors.plausibleCelsius.contains($0) ? $0 : nil }
    }
    var cycleCount: Int? { int("CycleCount", in: registry) ?? int("CycleCount", in: batteryData) }
    var designCapacity: Int? { int("DesignCapacity", in: registry) ?? int("DesignCapacity", in: batteryData) }
    var maxCapacity: Int? {
        int("AppleRawMaxCapacity", in: registry) ?? int("AppleRawMaxCapacity", in: batteryData)
            ?? int("NominalChargeCapacity", in: registry) ?? int("NominalChargeCapacity", in: batteryData)
    }

    // MARK: - Precise charge (Remote Pairing)

    /// True when the registry came through Remote Pairing.
    var isRemote: Bool { remoteReadAt != nil }

    /// The gas gauge's own dictionary. On iOS through diagnostics_relay several keys
    /// that the Mac keeps at the top level (`DesignCapacity`, `AppleRawMaxCapacity`)
    /// live only in here.
    var batteryData: [String: Any]? { registry["BatteryData"] as? [String: Any] }

    /// Charge left in the cell, mAh, at the gauge's own 1 mAh resolution.
    var remainingMilliampHours: Int? {
        int("AppleRawCurrentCapacity", in: batteryData)
            ?? int("TrueRemainingCapacity", in: batteryData)
            ?? int("AppleRawCurrentCapacity", in: registry)
    }

    /// Full-charge capacity the gauge currently believes in, mAh.
    var rawMaxMilliampHours: Int? {
        int("AppleRawMaxCapacity", in: batteryData) ?? int("AppleRawMaxCapacity", in: registry)
    }

    /// The mAh left as a share of the full charge, in percent. For measuring how fast
    /// the charge moves, and never shown as the level: iOS shows `CurrentCapacity`, which
    /// is on a scale of its own. A Mac read 3929 of 5022 mAh, 78.2 %, at a level of 80 %.
    var rawChargePercent: Double? {
        guard let remaining = remainingMilliampHours, let full = rawMaxMilliampHours, full > 0 else { return nil }
        return min(max(Double(remaining) / Double(full) * 100, 0), 100)
    }

    /// The gauge's own power figure, watts. Sign as `InstantAmperage` where the gauge
    /// gives one; the iOS 27 samples seen were all from a charge or from rest.
    var gaugeBatteryWatts: Double? { int("BatteryPower", in: batteryData).map { Double($0) / 1000 } }

    /// When the device last updated the registry (`UpdateTime`), only for a remote
    /// reading: 15–20 s behind on a charger, which is why the HID rails stay first.
    var registryUpdateDate: Date? {
        guard isRemote, let seconds = int("UpdateTime", in: registry), seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    var healthPercent: Double? {
        guard let maxCapacity, let designCapacity, designCapacity > 0 else { return nil }
        return Double(maxCapacity) / Double(designCapacity) * 100
    }

    // MARK: - Sensors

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
    static func mergingCopies(_ sensors: [HIDSensors.Reading]) -> [HIDSensors.Reading] {
        struct Identity: Hashable { let key: String; let kind: HIDSensors.Kind }
        var sums: [Identity: (total: Double, count: Int)] = [:]
        for reading in sensors where !reading.key.isEmpty {
            let identity = Identity(key: reading.key, kind: reading.kind)
            let sum = sums[identity] ?? (0, 0)
            sums[identity] = (sum.total + reading.value, sum.count + 1)
        }
        guard sums.values.contains(where: { $0.count > 1 }) else { return sensors }
        var emitted = Set<Identity>()
        return sensors.compactMap { reading in
            guard !reading.key.isEmpty else { return reading }
            let identity = Identity(key: reading.key, kind: reading.kind)
            guard emitted.insert(identity).inserted, let sum = sums[identity] else { return nil }
            guard sum.count > 1 else { return reading }
            return HIDSensors.Reading(name: reading.name,
                                      kind: reading.kind,
                                      value: sum.total / Double(sum.count),
                                      key: reading.key,
                                      index: reading.index)
        }
    }

    /// How many services were folded into another one's reading by `mergingCopies`.
    var mergedCopyCount: Int { sensors.count - readings.count }

    /// The device's model identifier, e.g. "iPhone19,7". In the simulator, the model
    /// being simulated.
    static let modelIdentifier: String = {
        // Inside a simulator `uname` reports the Mac's architecture, so the
        // simulated model identifier is taken from the environment instead.
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return simulated
        }
        var info = utsname()
        guard uname(&info) == 0 else { return "unknown" }
        // `info.machine` is a fixed-size C array; mirroring it avoids taking an
        // overlapping pointer to the struct that is still being written.
        return Mirror(reflecting: info.machine).children.reduce(into: "") { result, element in
            guard let byte = element.value as? Int8, byte != 0 else { return }
            result.append(Character(UnicodeScalar(UInt8(byte))))
        }
    }()

    /// The iPhone 18 Pro generation (iPhone19,x), where wired charging above about
    /// 30 W reads about half on every sensor this app can see.
    ///
    /// Measured by two MiniWatts users with an inline meter and a charger display (#10,
    /// #16 — iPhone19,7, 14.55 V × 2.99 A against `IQ0u` 1.513 A) and by ChargeSpeed's
    /// author on their own 18 Pro Max, who also saw `IQ0B` halve at the same tick as
    /// `IQ0u`. That is why `partialInputWatts` cannot catch it: the cell side reads
    /// short too, so it never exceeds the input. Readings agreed at 14 W and 26 W, and
    /// one user reports they agree again above about 70 %. The inference — a second
    /// charging path with no readable sensor — is not verified.
    static let readsHalfAtHighPower = modelIdentifier.hasPrefix("iPhone19,")

    /// True when the half reading *can* apply: an 18 Pro on a wired adapter whose
    /// negotiated profile offers more than 30 W.
    ///
    /// A caution, not a detection. Nothing the sensors report tells the two modes
    /// apart: ChargeSpeed tried "metered current pinned at half the contract" and
    /// removed it after it nearly fired on an ordinary pause at 1.5 A. The level-rate
    /// check in `PowerMonitor` is what can tell, minutes later.
    ///
    /// On an adjustable profile this goes by the top of its range rather than by the
    /// voltage of the moment: the phone moves that as it charges, and the caution
    /// would come and go with it.
    var mayReadHalfInput: Bool {
        guard Self.readsHalfAtHighPower, externalConnected, !adapterIsWireless,
              !countsAuxInputCurrent,
              let watts = activeProfile?.watts ?? negotiatedContract?.watts else { return false }
        return watts > 30
    }

    /// The hottest live sensor in a zone. Nil when the zone is absent, or holds
    /// nothing but calibration constants.
    func temperature(in zone: ThermalZone) -> Double? { zoneHottest[zone]?.value }

    /// The sensor behind `temperature(in:)`, so a readout can name its own source.
    func hottestSensor(in zone: ThermalZone) -> HIDSensors.Reading? { zoneHottest[zone] }

    /// `PMU tcal` read exactly 51.8 °C in every sample taken from an iPhone 17,
    /// while each neighbouring die moved several degrees between those same
    /// samples — so it is a calibration constant, not a live temperature. It stays
    /// in the zone lists, where being flat is visible, but it is kept out of
    /// anything that ranks sensors by heat, which it would otherwise win forever.
    private static func isLiveTemperature(_ reading: HIDSensors.Reading) -> Bool {
        !reading.name.localizedCaseInsensitiveContains("tcal")
    }

    /// Whether more power is reaching the cell than the input sensors account for.
    ///
    /// Energy only flows one way through a charger, so a cell figure above the input
    /// figure means the input figure is short. The margins are there because the two
    /// rails are separate sensors read a moment apart: a load step can put the cell
    /// briefly ahead by a few percent. The cases this exists for are not close —
    /// the cell side was 1.8× and 2.6× the input.
    private static func exceedsInput(cell: Double, input: Double) -> Bool {
        cell > input * 1.2 && cell - input > 1.5
    }

    /// The rail number in a charge-IC die sensor's name: "0" in `Charger TQ0d`, "2"
    /// in the `Charger TQ2d` an iPad Pro reports. nil for any other sensor.
    private static func chargeDieRail(in lowercasedName: String) -> Substring? {
        guard let prefix = lowercasedName.range(of: "tq") else { return nil }
        let tail = lowercasedName[prefix.upperBound...]
        let digits = tail.prefix(while: \.isNumber)
        let rest = tail.dropFirst(digits.count)
        guard !digits.isEmpty, rest.first == "d", !(rest.dropFirst().first?.isLetter ?? false) else { return nil }
        return digits
    }

    /// Some models expose a sentinel on the temperature usage page that is still
    /// inside the broad physical range. Keep it in the raw dump, but do not let it
    /// become the phone's hottest component or battery temperature.
    private static func derivedTemperatureRejectionReason(
        for reading: HIDSensors.Reading,
        allSensors: [HIDSensors.Reading],
        externalConnected: Bool
    ) -> String? {
        // An iPhone 11 lists nine sensors at exactly 0.0 °C — the camera dies, `AMC
        // ODTS`, `TV1s`–`TV5s` — in a 22 °C room beside neighbours at 25–33 °C. That
        // is a sensor that is switched off, not a part at freezing point. Exactly
        // zero only: a phone that really is that cold does not sit on the number.
        if reading.value == 0 {
            return "exactly 0.0 °C, which is what an unpowered sensor reports"
        }
        let name = reading.name.lowercased()
        if name.contains("tdev"), reading.value < -10 {
            return "below the plausible temperature of a powered die"
        }
        // Any rail, not only Q0: an iPhone 11 idles at `TQ0d` 97.5 °C beside a 29 °C
        // `TQ0j`, and an iPad Pro M1 does the same on `TQ2d`. Each die is checked
        // against the junction sensor of its own rail.
        guard let rail = Self.chargeDieRail(in: name), reading.value > 85 else { return nil }
        let junction = allSensors.first {
            $0.kind == .temperature
                && $0.name.localizedCaseInsensitiveContains("tq\(rail)j")
                && HIDSensors.plausibleCelsius.contains($0.value)
        }?.value
        guard externalConnected, let junction, junction >= 60 else {
            return "high charge-IC die value without a matching live junction reading"
        }
        return nil
    }

    private static func temperatureWarning(for reading: HIDSensors.Reading, reason: String) -> String {
        "[\(reading.index)] \(reading.name) = \(reading.formatted) — excluded from derived temperatures: \(reason)"
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }

    var batteryTemperature: Double? {
        registryTemperature ?? Self.median(batteryTemperatureReadings.map(\.value))
    }
    var chargerTemperature: Double? { temperature(in: .charger) }
    var socTemperature: Double? { temperature(in: .soc) }

    /// True when power is arriving over the coil rather than the port.
    var isWirelessInput: Bool { (wirelessInputVoltage ?? 0) > 1 && (usbInputVoltage ?? 0) < 1 }

    // MARK: - Merged power

    /// The rail first, the registry second: see `batteryWatts`. Swapped from the old
    /// order changes nothing without Remote Pairing — on a phone the registry has no
    /// electricals, in the simulator there are no rails.
    var batteryVoltage: Double? { batteryRailVoltage ?? registryVoltage }
    var batteryCurrent: Double? {
        railCurrentPreferred ? (batteryRailCurrent ?? registryCurrent) : (registryCurrent ?? batteryRailCurrent)
    }

    /// The battery power to set against `inputWatts`. Telemetry trails the cell rail by
    /// up to half a minute, so it is compared with its own battery figure, taken at the
    /// same moment, and not with the live one.
    var batteryWattsBesideInput: Double? { inputTelemetry?.batteryWatts ?? batteryWatts }

    /// What the gauge says is coming in and where it goes, in watts.
    struct InputTelemetry: Hashable, Sendable {
        let inputWatts: Double
        let batteryWatts: Double?
    }

    /// Oldest telemetry still shown as the present input.
    private static let telemetryMaximumAge: TimeInterval = 60

    /// Wireless input from `PowerTelemetryData`, which only Remote Pairing can read: no
    /// phone checked has a coil current sensor. On a Qi2 pad `SystemPowerIn` equalled
    /// `SystemVoltageIn` × `SystemCurrentIn`, and `BatteryPower` + `SystemLoad`. It is
    /// milliwatts, and moves only when the registry does, every 15–20 s.
    private static func wirelessTelemetry(registry: [String: Any], at date: Date,
                                          coilPowered: Bool) -> InputTelemetry? {
        let adapter = (registry["AdapterDetails"] as? [String: Any])
            ?? (registry["AppleRawAdapterDetails"] as? [String: Any])
        guard coilPowered || bool("IsWireless", in: adapter),
              let telemetry = registry["PowerTelemetryData"] as? [String: Any],
              let input = int("SystemPowerIn", in: telemetry), input > 0, input < 100_000,
              let updated = int("UpdateTime", in: registry),
              abs(date.timeIntervalSince1970 - TimeInterval(updated)) <= telemetryMaximumAge else { return nil }
        return InputTelemetry(inputWatts: Double(input) / 1000,
                              batteryWatts: int("BatteryPower", in: telemetry).map { Double($0) / 1000 })
    }

    /// Share of measured adapter power that reaches the cell. The remainder also
    /// includes the phone's own system load, so this is charge-path efficiency.
    var chargePathEfficiency: Double? {
        guard let inputWatts, inputWatts > 0.5, let batteryWatts = batteryWattsBesideInput, batteryWatts > 0 else { return nil }
        return min(batteryWatts / inputWatts, 1) * 100
    }

    /// Adapter power not observed at the battery rail. It is not a pure heat
    /// measurement: phone load and conversion loss are mixed together.
    var unaccountedPowerWatts: Double? {
        guard let inputWatts, let batteryWatts = batteryWattsBesideInput, inputWatts > batteryWatts else { return nil }
        return inputWatts - batteryWatts
    }

    // MARK: - Adapter

    var adapter: [String: Any]? {
        (registry["AdapterDetails"] as? [String: Any])
            ?? (registry["AppleRawAdapterDetails"] as? [String: Any])
            ?? adapterDetails
    }

    var adapterName: String? {
        (adapter?["Name"] as? String) ?? (adapter?["Description"] as? String)
    }

    var adapterManufacturer: String? { adapter?["Manufacturer"] as? String }
    var adapterModel: String? { adapter?["Model"].map { String(describing: $0) } }
    var adapterSerial: String? { adapter?["SerialString"] as? String }
    var adapterIsWireless: Bool { bool("IsWireless", in: adapter) || isWirelessInput }

    /// Millivolts the adapter reports. Wired chargers use `Voltage`; the wireless
    /// ones seen so far use `AdapterVoltage`.
    var adapterVoltageMillivolts: Int? {
        int("Voltage", in: adapter) ?? int("AdapterVoltage", in: adapter)
    }

    var adapterCurrentMilliamps: Int? { int("Current", in: adapter) }

    /// The adapter's negotiated ceiling, from its own voltage and current.
    ///
    /// Not a live measurement, and it must not be shown as one. Two MagSafe samples
    /// minutes apart both read 6800 mV × 661 mA while the current into the cell
    /// fell from 0.76 A to 0.51 A; over USB-C the same pair reads exactly the
    /// `UsbHvcMenu` profile's MaxVoltage × MaxCurrent — 5 V × 3 A — while the phone
    /// was drawing 3.9 W.
    var adapterCeilingWatts: Double? { negotiatedContract?.watts }

    /// The adapter's nameplate rating: what it says it can deliver in total.
    var adapterRatedWatts: Double? {
        if let watts = int("Watts", in: adapter) { return Double(watts) }
        return adapterCeilingWatts
    }

    var adapterSource: String? {
        if let text = adapter?["Source"] as? String { return text }
        if let number = adapter?["Source"] as? NSNumber { return "Source \(number.intValue)" }
        if adapterIsWireless { return "Wireless" }
        return externalConnected ? "USB-C" : nil
    }

    var adapterPowerTier: Int? { int("AdapterPowerTier", in: adapter) }

    // MARK: - The cable, by its effect

    /// The smallest input current at which a voltage drop means anything. Below it
    /// the phone is barely drawing, the drop is inside the sensor's noise, and
    /// dividing by the current turns that noise into a large resistance.
    static let measurableInputAmps = 0.15

    /// The negotiated voltage minus what is actually measured at the port.
    ///
    /// The subtrahend is a measurement; the minuend is the contract, which is a
    /// ceiling and not a reading (see `adapterCeilingWatts`). For a fixed PD profile
    /// those are the same number — the supply regulates to that voltage — so the
    /// difference is the drop across the cable and the two plugs. This is the quick
    /// answer that `PathResistanceMeter` deliberately refuses to give: no waiting for
    /// the current to move, at the cost of trusting the contract voltage.
    var inputVoltageDropVolts: Double? {
        // On an entry iOS lists without a voltage, whether the contract field follows
        // the supply is not known. On an AVS entry it does, so that one is not refused.
        guard !isWirelessInput, !isOnUnreportedProfile, let measured = usbInputVoltage, measured > 0.5,
              let contract = adapterVoltageMillivolts, contract > 0 else { return nil }
        return Double(contract) / 1000 - measured
    }

    /// Path resistance from a single sample: the drop divided by the current through
    /// it. Below `measurableInputAmps` there is no meaningful drop to
    /// divide, and dividing by a near-zero current would produce a large number out
    /// of nothing, so it goes nil instead.
    var inputPathMilliohms: Double? {
        guard partialInputWatts == nil, !mayReadHalfInput, let drop = inputVoltageDropVolts, drop > 0,
              let current = usbInputCurrent, current >= Self.measurableInputAmps
        else { return nil }
        return drop / current * 1000
    }

    /// What the phone is taking as a share of the current the adapter offered, 0…1.
    var inputCurrentUtilisation: Double? {
        // A current that may be half the real one would make a full-power charge look
        // like a phone holding back, and `isInputSagging` would blame the cable.
        guard !isWirelessInput, partialInputWatts == nil, !mayReadHalfInput, let current = usbInputCurrent,
              let ceiling = adapterCurrentMilliamps, ceiling > 0 else { return nil }
        return current / (Double(ceiling) / 1000)
    }

    /// True when the port voltage has collapsed well past what PD regulation allows
    /// *and* the phone is taking far less than it was offered.
    ///
    /// Either half alone is ordinary. A small drop is just cable resistance at a
    /// current worth drawing; a low draw on its own is what a full battery, a hot
    /// phone or a charging hold looks like. Together they are the signature of a
    /// charge IC holding the current down to keep the rail up — the phone cannot
    /// take more because taking more would pull the voltage lower still.
    ///
    /// 5% is the PD regulation tolerance for a fixed profile, so anything past it is
    /// the path rather than the supply. Measured on an iPhone 17 through a
    /// non-original cable into a Mac's USB-C port: a 5.00 V contract reading 4.23 V
    /// at the port — 15% down — while the phone drew 0.95 A of the 3 A on offer,
    /// with the battery at 65% and 35 °C. The caller still has to rule out heat and
    /// a nearly-full battery; neither is the snapshot's to know.
    ///
    /// Never on an adjustable profile. There the phone lowers the voltage on purpose,
    /// and a contract field one step behind the port would read as a collapse.
    var isInputSagging: Bool {
        guard activeProfile?.isAdjustable != true, let drop = inputVoltageDropVolts, drop > 0,
              let contract = adapterVoltageMillivolts, contract > 0,
              let utilisation = inputCurrentUtilisation else { return false }
        return drop / (Double(contract) / 1000) >= 0.05 && utilisation < 0.6
    }

    /// The adapter's PD menu in the charger's own order, unedited.
    private var adapterMenu: [(index: Int, millivolts: Int, milliamps: Int)] {
        guard let menu = adapter?["UsbHvcMenu"] as? [[String: Any]] else { return [] }
        return menu.enumerated().compactMap { offset, entry in
            guard let voltage = int("MaxVoltage", in: entry),
                  let current = int("MaxCurrent", in: entry) else { return nil }
            return (int("Index", in: entry) ?? offset, voltage, current)
        }
        .sorted { $0.index < $1.index }
    }

    /// Every profile the adapter advertised with a voltage and a current.
    ///
    /// iOS lists an adjustable supply (AVS) by the top of its range, so it looks like
    /// one more fixed profile: an iPhone 18 Pro listed 5, 9, 12, 15 and 20 V, then a
    /// second 20 V, and was running that one at 18 V (PR #38). Nothing marks it. What
    /// gives it away is the order USB PD prescribes:
    ///
    /// - Up to 20 V, fixed profiles come first, rising, one per voltage. A 15 or 20 V
    ///   entry that does not rise, or that follows an adjustable one, is an SPR AVS —
    ///   those two are the only tops the standard gives it.
    /// - Above 20 V the list starts over, fixed profiles first again. So a 28 V entry
    ///   after an adjustable one is still fixed; only a repeat is an EPR AVS. No menu
    ///   with an entry above 20 V has been seen on iOS, so this half is the standard's
    ///   word alone.
    ///
    /// The voltage of the moment is deliberately not used. It would find nothing the
    /// order misses, and an index that changes one tick before the voltage would turn
    /// a fixed profile into an adjustable one for that tick.
    var adapterProfiles: [PDProfile] {
        var highestFixed = 0
        var pastFixed = false
        var profiles: [PDProfile] = []
        for entry in adapterMenu {
            // All bits set is a placeholder: see `adapterUnreportedProfileIndices`.
            // Drawn as numbers it read "65.5 V × 65.53 A, 4295 W".
            if entry.millivolts == 0xFFFF || entry.milliamps == 0xFFFF {
                pastFixed = true
                continue
            }
            guard entry.millivolts > 0, entry.milliamps > 0 else { continue }

            let rises = entry.millivolts > highestFixed
            let kind: PDProfile.Kind
            if entry.millivolts > 20_000 {
                kind = rises ? .fixed : .eprAVS
            } else if pastFixed || !rises, entry.millivolts == 15_000 || entry.millivolts == 20_000 {
                kind = .sprAVS
                pastFixed = true
            } else {
                kind = .fixed
            }
            if kind == .fixed { highestFixed = max(highestFixed, entry.millivolts) }
            profiles.append(PDProfile(index: entry.index,
                                      voltageMillivolts: entry.millivolts,
                                      currentMilliamps: entry.milliamps,
                                      kind: kind))
        }
        return profiles.sorted {
            ($0.voltageMillivolts, $0.isAdjustable ? 1 : 0, $0.index)
                < ($1.voltageMillivolts, $1.isAdjustable ? 1 : 0, $1.index)
        }
    }

    /// The menu entries iOS lists as 65535 mV × 65535 mA, by index.
    ///
    /// Most likely adjustable supplies, and most likely PPS: an iPhone 18 Pro lists an
    /// AVS with its top voltage instead (PR #38). That is inferred, not read. The menu's two keys can only describe a fixed
    /// profile, one voltage and one current, and an adjustable one is a range. Both
    /// iPhone 18 Pro Max dumps in #16 came from a 45 W charger that listed its five
    /// fixed profiles and then two of these; USB PD always puts adjustable supplies
    /// after the fixed ones. Which kind each is, and its range, iOS does not say.
    var adapterUnreportedProfileIndices: [Int] {
        adapterMenu.filter { $0.millivolts == 0xFFFF || $0.milliamps == 0xFFFF }.map(\.index)
    }

    /// True when the phone's active profile is one of `adapterUnreportedProfileIndices`.
    ///
    /// No dump has been taken in that state, so nothing is known about what the rest
    /// of the adapter dictionary says then — whether `AdapterVoltage` follows the
    /// voltage the phone asks for, or stays put. On an adjustable supply the phone
    /// sets the voltage as it charges, so the cable figures, which need either a
    /// fixed contract voltage or a supply that holds still, are withheld.
    var isOnUnreportedProfile: Bool {
        guard let active = negotiatedProfileIndex else { return false }
        return adapterUnreportedProfileIndices.contains(active)
    }

    /// The menu index the phone is using, as the adapter dictionary reports it.
    var negotiatedProfileIndex: Int? { int("UsbHvcHvcIndex", in: adapter) }

    /// The menu entry in use. Nil when the active one is listed without a voltage.
    var activeProfile: PDProfile? {
        guard let active = negotiatedProfileIndex else { return nil }
        return adapterProfiles.first { $0.index == active }
    }

    /// The voltage and current agreed on. The adapter's own fields come before the
    /// menu, which for an adjustable profile only has the top of the range.
    var negotiatedContract: PDContract? {
        if let voltage = adapterVoltageMillivolts, let current = adapterCurrentMilliamps,
           voltage > 0, current > 0 {
            return PDContract(voltageMillivolts: voltage, currentMilliamps: current)
        }
        return activeProfile.map {
            PDContract(voltageMillivolts: $0.voltageMillivolts, currentMilliamps: $0.currentMilliamps)
        }
    }

    /// Whether a wired adapter negotiated over USB Power Delivery. Nil when there is no
    /// wired adapter, or nothing that says.
    ///
    /// Every PD charger in the dumps so far is described as "pd charger", an iPhone 11
    /// on a USB-A one as "usb charger" — with a one-line menu of its own, so having a
    /// menu settles nothing.
    var usesPowerDelivery: Bool? {
        guard externalConnected, !adapterIsWireless, let adapter else { return nil }
        let description = (adapter["Description"] as? String)?.lowercased() ?? ""
        if description.hasPrefix("pd") || adapterMenu.count > 1 { return true }
        return description.hasPrefix("usb") ? false : nil
    }

    /// How much of the adapter's rating is actually being used, 0…1.
    var adapterUtilisation: Double? {
        guard let inputWatts, let rated = adapterRatedWatts, rated > 0 else { return nil }
        return min(inputWatts / rated, 1)
    }

    // MARK: - Helpers

    private static func externalConnected(registry: [String: Any], powerSource: [String: Any]?) -> Bool {
        if registry["ExternalConnected"] != nil { return bool("ExternalConnected", in: registry) }
        if let state = powerSource?["Power Source State"] as? String { return state == "AC Power" }
        return bool("Raw External Connected", in: powerSource)
    }

    /// IOKit reports some signed 32-bit values as wrapped unsigned numbers
    /// (a −658 mA discharge arrives as 18446744073709550958).
    static func signed(_ number: NSNumber) -> Int {
        let value = number.int64Value
        if value > Int64(Int32.max) || value < Int64(Int32.min) {
            return Int(Int32(truncatingIfNeeded: value))
        }
        return Int(value)
    }

    private static func int(_ key: String, in dictionary: [String: Any]?) -> Int? {
        guard let dictionary, let number = dictionary[key] as? NSNumber else { return nil }
        return signed(number)
    }

    private func int(_ key: String, in dictionary: [String: Any]?) -> Int? {
        Self.int(key, in: dictionary)
    }

    private static func bool(_ key: String, in dictionary: [String: Any]?) -> Bool {
        guard let dictionary else { return false }
        if let value = dictionary[key] as? Bool { return value }
        if let number = dictionary[key] as? NSNumber { return number.boolValue }
        return false
    }

    private func bool(_ key: String, in dictionary: [String: Any]?) -> Bool {
        Self.bool(key, in: dictionary)
    }
}
