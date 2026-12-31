import Foundation

/// Confidence state for the system's charge-hold decision.
///
/// A missing battery-current sensor is evidence we do not have, rather than
/// evidence that charging is being held. Keeping that distinction prevents the
/// UI from presenting an inferred hold as a fact.
nonisolated enum ChargeHoldState: Hashable, Sendable {
    case held
    case notHeld
    case unknown
}

/// One reading of everything the app can learn about power, merged from four sources:
/// - `registry`:   IOKit `IOPMPowerSource` (complete on the simulator, two keys on iOS,
///   complete again through a paired reading)
/// - `powerSource`: powerd's battery description
/// - `adapterDetails`: powerd's adapter description, including the PD profile menu
/// - `sensors`: PMU / charger readings from `IOHIDEventSystemClient`
///
/// Everything derived is resolved once, here in `init`, and stored. It used to be
/// computed on every access, which read well but meant a SwiftUI body asking for the
/// battery temperature four times did four linear scans of forty-odd readings. What is
/// left as a computed property is arithmetic on stored values.
///
/// The parts are value types of their own: `BatteryGauge` for the registry entry,
/// `PowerAdapter` for the charger, `PowerRails` and `TemperatureSummary` for the
/// sensors. This type is what needs more than one of them at a time.
nonisolated struct PowerSnapshot: Sendable {
    // MARK: As read

    let date: Date
    let registry: RawProperties
    let powerSource: RawProperties?
    let adapterDetails: RawProperties?
    let chargeStatus: RawProperties?
    /// Every sensor as its service reported it, for Raw data.
    let sensors: [SensorReading]
    /// When `registry` was filled from a paired reading (`RemoteBattery`) rather than the
    /// sandbox's two keys, the moment that reading arrived. Nil for a sandbox-only
    /// snapshot — always in the widget extension.
    let pairedReadAt: Date?

    // MARK: Derived

    /// How many services were folded into another one's reading. Everything derived from
    /// the sensors reads the merged list: see `SensorReading.mergingCopies`.
    let mergedCopyCount: Int
    let temperatures: TemperatureSummary
    let rails: PowerRails
    let gauge: BatteryGauge
    /// What the charger said about itself. Empty, not nil, when there is none.
    let adapter: PowerAdapter

    let externalConnected: Bool
    let isCharging: Bool
    let fullyCharged: Bool
    /// The level iOS shows, 0…100.
    let percent: Int?

    /// Power arriving from the adapter, in watts. Voltage × current at the port,
    /// or at the coil when charging wirelessly.
    ///
    /// Wireless usually stops at nil on purpose. powerd does report the pad's
    /// voltage and current, but those are the negotiated ceiling and do not move
    /// with the draw, so there is no honest input figure to put on the dial. With
    /// a paired reading the gauge's telemetry has one: see `inputTelemetry`.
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
    /// True when the half reading *can* apply: an 18 Pro on a wired adapter whose
    /// negotiated profile offers more than 30 W. See `DeviceModel.readsHalfAtHighPower`.
    ///
    /// A caution, not a detection. Nothing the sensors report tells the two modes
    /// apart: ChargeSpeed tried "metered current pinned at half the contract" and
    /// removed it after it nearly fired on an ordinary pause at 1.5 A. `LevelRateCheck`
    /// is what can tell, minutes later.
    ///
    /// On an adjustable profile this goes by the top of its range rather than by the
    /// voltage of the moment: the phone moves that as it charges, and the caution
    /// would come and go with it.
    let mayReadHalfInput: Bool
    /// Set when `inputWatts` is the gauge's own telemetry rather than a sensor pair:
    /// a wireless charge with a paired reading.
    let inputTelemetry: InputTelemetry?
    /// Power crossing into (+) or out of (−) the battery, in watts.
    let batteryWatts: Double?
    /// The rail first, the registry second, except where the rail cannot answer: see
    /// `init`. In the simulator there are no rails, so the registry always does.
    let batteryVolts: Double?
    let batteryAmps: Double?

    /// Whether charging is being held. The direct evidence of this snapshot until
    /// `PowerMonitor` replaces it with the debounced state; a standalone read, such as
    /// the widget's or a shortcut's, keeps the evidence.
    var holdState: ChargeHoldState

    init(date: Date = .now,
         registry: RawProperties = RawProperties(),
         powerSource: RawProperties? = nil,
         adapterDetails: RawProperties? = nil,
         sensors: [SensorReading] = [],
         chargeStatus: RawProperties? = nil,
         pairedReadAt: Date? = nil,
         readsHalfAtHighPower: Bool = DeviceModel.readsHalfAtHighPower) {
        self.date = date
        self.registry = registry
        self.powerSource = powerSource
        self.adapterDetails = adapterDetails
        self.chargeStatus = chargeStatus
        self.sensors = sensors
        self.pairedReadAt = pairedReadAt

        let connected = registry.bool("ExternalConnected")
            ?? powerSource?.string("Power Source State").map { $0 == "AC Power" }
            ?? powerSource?.bool("Raw External Connected") ?? false
        let charging = registry.bool("IsCharging") ?? powerSource?.bool("Is Charging") ?? false
        let percent = registry.int("CurrentCapacity") ?? powerSource?.int("Current Capacity")
        externalConnected = connected
        isCharging = charging
        self.percent = percent
        fullyCharged = registry.bool("FullyCharged")
            ?? (powerSource?.bool("Is Charged") == true || (connected && !charging && (percent ?? 0) >= 100))

        let merged = SensorReading.mergingCopies(sensors)
        let classified = zip(merged, SensorCatalog.traits(of: merged)).map { (reading: $0, traits: $1) }
        let rails = PowerRails(classified)
        let gauge = BatteryGauge(registry)
        // powerd's description is live and a paired registry's copy of it is not, so with one
        // of those powerd goes first. Otherwise the registry only has a copy where nothing
        // is filtered, in the simulator.
        let registryAdapter = registry.properties("AdapterDetails") ?? registry.properties("AppleRawAdapterDetails")
        let adapter = PowerAdapter((pairedReadAt == nil ? registryAdapter ?? adapterDetails : adapterDetails ?? registryAdapter)
                                       ?? RawProperties())
        mergedCopyCount = sensors.count - merged.count
        temperatures = TemperatureSummary(classified, externalConnected: connected)
        self.rails = rails
        self.gauge = gauge
        self.adapter = adapter

        // The HID rail first. On a phone the registry only has `Voltage` and
        // `InstantAmperage` when they came through a paired reading, and there they trail
        // the rail by 15–20 s: fine on battery, where no rail current exists and the
        // registry turns the discharge figure from an estimate into a measurement, but a
        // charge's power steps would show up twenty seconds late.
        // A rail that reads exactly zero on battery is no reading of the discharge.
        let railAnswers = rails.cell.amps.map { connected || $0 != 0 || gauge.amps == nil } ?? false
        let amps = railAnswers ? rails.cell.amps : gauge.amps
        // The voltage that goes with the current: from the same source where it has one.
        let voltsBesideAmps = railAnswers ? rails.cell.volts ?? gauge.volts : gauge.volts ?? rails.cell.volts
        let cellWatts = PowerRail(volts: voltsBesideAmps, amps: amps).watts
        batteryAmps = amps
        batteryVolts = rails.cell.volts ?? gauge.volts
        batteryWatts = cellWatts

        let sensedInput = [rails.usb, rails.coil].first { ($0.volts ?? 0) > 0.5 && $0.amps != nil }?.watts
        let telemetry = sensedInput == nil && connected
            ? InputTelemetry(registry: registry, at: date,
                             isWireless: rails.isCoilPowered || registryAdapter?.bool("IsWireless") == true)
            : nil
        inputTelemetry = telemetry
        if let telemetry {
            // Not put through `exceedsInput`: the cell rail is live and this is not, so
            // a load step would blank the input for as long as the telemetry trails.
            inputWatts = telemetry.inputWatts
            partialInputWatts = nil
        } else if let sensedInput, let cellWatts, Self.exceedsInput(cell: cellWatts, input: sensedInput) {
            inputWatts = nil
            partialInputWatts = sensedInput
        } else {
            inputWatts = sensedInput
            partialInputWatts = nil
        }

        let offeredWatts = adapter.activeProfile?.watts ?? adapter.contract?.watts ?? 0
        mayReadHalfInput = readsHalfAtHighPower && connected && offeredWatts > 30
            && !adapter.declaresWireless && !rails.isCoilPowered

        holdState = Self.holdEvidence(status: chargeStatus?.string("chargeStatus"),
                                      isIdleOnCharger: connected && !charging && !fullyCharged,
                                      percent: percent, amps: amps)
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

    private static func holdEvidence(status: String?, isIdleOnCharger: Bool,
                                     percent: Int?, amps: Double?) -> ChargeHoldState {
        if let status {
            let normalized = status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return normalized == "charging on hold" || normalized == "on hold" ? .held : .notHeld
        }
        guard isIdleOnCharger, let percent, (50..<100).contains(percent) else { return .notHeld }
        // The merged current, not the HID rail alone. On a phone they are the same
        // number. Where the registry answers instead — the simulator — the rail is
        // absent, and asking only the rail called the hold unknown beside a cell
        // current reading of 0.00 A on the same screen.
        guard let amps else { return .unknown }
        return abs(amps) < 0.3 ? .held : .notHeld
    }
}

// MARK: - Charge state

nonisolated extension PowerSnapshot {
    var isFinishingCharge: Bool { powerSource?.bool("Is Finishing Charge") ?? false }
    var lowPowerMode: Bool { powerSource?.bool("LPM Active") ?? false }

    var isChargingOnHold: Bool { holdState == .held }

    /// True when the hold was worked out from the phone's behaviour. powerd's own status
    /// — e.g. "Charging On Hold" — is privileged on iOS, so there it always is.
    var isHoldInferred: Bool { isChargingOnHold && chargeStatus?.string("chargeStatus") == nil }

    /// Minutes to full while charging, to empty otherwise.
    var timeRemainingMinutes: Int? {
        if let value = registry.int("TimeRemaining"), value > 0, value != 65535 { return value }
        guard let value = powerSource?.int(isCharging ? "Time to Full Charge" : "Time to Empty"), value > 0 else { return nil }
        return value
    }

    /// True when the registry came through a paired reading.
    var isPaired: Bool { pairedReadAt != nil }

    /// When the device last updated the registry (`UpdateTime`), only for a paired
    /// reading: 15–20 s behind on a charger, which is why the HID rails stay first.
    var registryUpdatedAt: Date? {
        guard isPaired, let seconds = registry.int("UpdateTime"), seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    /// The live sensors first, as for the voltage and the current: a paired registry
    /// trails them, and with the registry first the Battery readout and the battery's pin
    /// on the heat map were two different temperatures on one screen.
    var batteryTemperature: Double? { temperatures.battery ?? gauge.celsius }
    var chargerTemperature: Double? { temperatures.hottest(in: .charger)?.value }
    var socTemperature: Double? { temperatures.hottest(in: .soc)?.value }

    /// True when power is arriving over the coil rather than the port.
    var isWirelessInput: Bool { rails.isCoilPowered }
    /// The same, or the adapter says so.
    var isWireless: Bool { adapter.declaresWireless || isWirelessInput }
}

// MARK: - Where the power goes

nonisolated extension PowerSnapshot {
    /// What the gauge says is coming in and where it goes, in watts.
    struct InputTelemetry: Hashable, Sendable {
        let inputWatts: Double
        let batteryWatts: Double?

        /// Oldest telemetry still shown as the present input.
        private static let maximumAge: TimeInterval = 60

        /// Wireless input from `PowerTelemetryData`, which only a paired reading has: no
        /// phone checked has a coil current sensor. On a Qi2 pad `SystemPowerIn` equalled
        /// `SystemVoltageIn` × `SystemCurrentIn`, and `BatteryPower` + `SystemLoad`. It is
        /// milliwatts, and moves only when the registry does, every 15–20 s.
        init?(registry: RawProperties, at date: Date, isWireless: Bool) {
            guard isWireless,
                  let telemetry = registry.properties("PowerTelemetryData"),
                  let input = telemetry.thousandths("SystemPowerIn"), input > 0, input < 100,
                  let updated = registry.int("UpdateTime"),
                  abs(date.timeIntervalSince1970 - TimeInterval(updated)) <= Self.maximumAge else { return nil }
            inputWatts = input
            batteryWatts = telemetry.thousandths("BatteryPower")
        }
    }

    /// The battery power to set against `inputWatts`. Telemetry trails the cell rail by
    /// up to half a minute, so it is compared with its own battery figure, taken at the
    /// same moment, and not with the live one.
    var batteryWattsBesideInput: Double? { inputTelemetry?.batteryWatts ?? batteryWatts }

    /// Share of measured adapter power that reaches the cell. The remainder also
    /// includes the phone's own system load, so this is charge-path efficiency.
    var chargePathEfficiency: Double? {
        guard let inputWatts, inputWatts > 0.5, let battery = batteryWattsBesideInput, battery > 0 else { return nil }
        return min(battery / inputWatts, 1) * 100
    }

    /// Adapter power not observed at the battery rail. It is not a pure heat
    /// measurement: phone load and conversion loss are mixed together.
    var unaccountedPowerWatts: Double? {
        guard let inputWatts, let battery = batteryWattsBesideInput, inputWatts > battery else { return nil }
        return inputWatts - battery
    }

    /// How much of the adapter's rating is actually being used, 0…1.
    var adapterUtilisation: Double? {
        guard let inputWatts, let rated = adapter.ratedWatts, rated > 0 else { return nil }
        return min(inputWatts / rated, 1)
    }
}
