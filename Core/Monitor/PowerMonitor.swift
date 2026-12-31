import Foundation
import Observation

/// Drives every probe on a one-second tick and publishes what came of it.
///
/// The work is elsewhere: `SensorProbe` reads, the estimators and `SessionRecorder` make
/// something of the readings, `ChargeHistory` keeps the finished charges. This owns them,
/// feeds each snapshot through them in order, and is the one object the UI watches for
/// anything that changes with the tick.
@Observable
final class PowerMonitor {
    // MARK: Published, every tick

    private(set) var snapshot = PowerSnapshot()
    /// The last three minutes, for the live charts.
    private(set) var live = LiveWindow()
    /// How fast the battery fills or drains: from the gauge's mAh through a paired
    /// reading where there is one, otherwise from the level.
    private(set) var rate: ChargeRate?
    /// The level's rise against the cell sensors over the same stretch, while
    /// charging. See `LevelRateCheck`.
    private(set) var levelRateCheck: LevelRateCheck?
    /// Resistance of the whole charging path — charger, cable, both plugs — inferred
    /// from how the port voltage sags as the current rises. Nil until the current
    /// has moved far enough for the fit to mean anything. See `PathResistanceMeter`.
    private(set) var pathResistance: PathResistanceEstimate?
    /// The charge in progress.
    private(set) var currentSession: ChargeSession?
    /// The paired reader's state as of the last tick. `RemoteBattery` is not observable;
    /// copying it here once a second is.
    private(set) var pairing: RemoteBattery.State

    // MARK: Published, for Raw data

    /// Every power source powerd reports, not just the internal battery.
    ///
    /// BatteryCenter is built on this same list — it has a `_BCPowerSourceController`
    /// and registers for power-source change notifications — so if accessories are
    /// reachable at all from a sandboxed app, they show up here. Nothing else reads it,
    /// and it must not be left out of a release build: see *Layout* in CLAUDE.md.
    private(set) var powerSources: [RawProperties] = []
    private(set) var devices: [ExternalBatteryDevice] = []
    private(set) var batteryCenterStatus: BatteryCenterBridge.Status = .notAsked
    /// Nil until the first tick has opened the sensors.
    private(set) var availability: SensorProbe.Availability?

    // MARK: Owned

    let settings: AppSettings
    let history: ChargeHistory
    let thermal = ThermalMonitor()

    /// Called at the end of every tick. `GlanceCoordinator` installs it and hands the
    /// reading on to the live activity, the widget and the floating meter.
    ///
    /// A closure rather than SwiftUI's `onChange`, which is what this used to be:
    /// view updates stop when the app leaves the screen, and off screen is exactly
    /// when the floating meter is the only thing still showing a number.
    @ObservationIgnored var onTick: ((PowerSnapshot) -> Void)?

    @ObservationIgnored private let remote: RemoteBattery
    @ObservationIgnored private let probe: SensorProbe
    @ObservationIgnored private lazy var batteryCenter = BatteryCenterBridge()
    @ObservationIgnored private var hold = ChargeHoldFilter()
    @ObservationIgnored private var levelRate = LevelRateEstimator()
    @ObservationIgnored private var gaugeRate = GaugeRateEstimator()
    @ObservationIgnored private var resistance = PathResistanceMeter()
    @ObservationIgnored private var recorder = SessionRecorder()

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var ticks = 0
    /// Not the wall clock, which can be set back.
    @ObservationIgnored private var lastSave: ContinuousClock.Instant?

    /// Seconds between two saves of the charge in progress.
    private static let saveInterval: Duration = .seconds(30)
    /// Ticks between two looks at the accessory list.
    private static let deviceInterval = 5

    init(settings: AppSettings = AppSettings(),
         history: ChargeHistory = ChargeHistory(),
         remote: RemoteBattery = RemoteBattery()) {
        self.settings = settings
        self.history = history
        self.remote = remote
        probe = SensorProbe(remote: remote)
        pairing = remote.state()
        remote.start()
        Task { await history.load() }
    }

    // MARK: Lifecycle

    func start() {
        guard task == nil else { return }
        // Tried again here when the files could not be read at launch.
        Task { await history.load() }
        task = Task { [weak self] in
            await self?.probe.resume()
            while let self, !Task.isCancelled {
                await self.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Stops the tick but leaves any open session open.
    ///
    /// This is what backgrounding does now. It used to close the session, which made
    /// the History tab close to useless: an overnight charge was recorded as a scatter
    /// of two-minute fragments instead of one session.
    func pause() {
        task?.cancel()
        task = nil
        saveOpenSession()
    }

    private func refresh() async {
        let sample = await probe.tick()
        guard !Task.isCancelled else { return }
        ticks += 1
        thermal.update()

        var current = sample.snapshot
        current.holdState = hold.settle(current)
        snapshot = current
        powerSources = sample.sources
        if availability != sample.availability { availability = sample.availability }
        if ticks % Self.deviceInterval == 1 { readDevices() }
        refreshPairingState()

        live.add(LiveSample(current))
        levelRate.add(current, packWattHours: packWattHours)
        gaugeRate.add(current)
        rate = gaugeRate.rate ?? levelRate.rate
        levelRateCheck = levelRate.check
        // The meter notices another charger for itself. The same one with another cable on
        // it, plugged in while the app was away, only shows in the level.
        if recorder.isAnotherCharge(current) { resistance = PathResistanceMeter() }
        resistance.add(current)
        pathResistance = resistance.estimate
        updateSession(current)
        onTick?(current)
    }

    /// One fresh reading for the Shortcuts action, with none of the tick's side effects.
    ///
    /// `refresh()` cannot be reused for this. It opens and samples charge sessions,
    /// feeds the resistance fit, drives the live activity and the widget through
    /// `onTick`, and republishes `snapshot`. Shortcuts wakes the app in the
    /// background — possibly every few minutes, for an automation — and each of those
    /// would leave a one-sample session in History. This reads and returns.
    func readNow() async -> PowerSnapshot { await probe.readNow() }

    private func readDevices() {
        let found = batteryCenter.read()
        if found != devices { devices = found }
        if batteryCenter.status != batteryCenterStatus { batteryCenterStatus = batteryCenter.status }
    }

    // MARK: Sessions

    private func updateSession(_ snapshot: PowerSnapshot) {
        let finished = recorder.add(snapshot, isThrottling: thermal.state.isThrottling, pathFit: resistance.estimate)
        currentSession = recorder.session
        if let finished {
            history.finish(finished)
            saveOpenSession()
        } else if currentSession != nil, lastSave.map({ $0.duration(to: .now) >= Self.saveInterval }) ?? true {
            saveOpenSession()
        }
    }

    private func saveOpenSession() {
        lastSave = .now
        history.saveOpen(currentSession)
    }

    /// Clears the history and the charge in progress with it. If a charger is connected
    /// the next tick starts a new one.
    func deleteAllSessions() {
        recorder.discard()
        currentSession = nil
        history.deleteAll()
    }

    // MARK: Pack energy

    /// Usable pack energy, used to turn %/h into watts. From the gauge where it can be
    /// read, otherwise the value in Settings.
    var packWattHours: Double {
        guard let design = snapshot.gauge.designMilliampHours, design > 0 else { return settings.batteryWattHours }
        return PackEnergy.wattHours(milliampHours: Double(design))
    }

    // MARK: Headline

    /// The number on the dial and the caption under it.
    ///
    /// Everything but the last fallback is `ChargeReading`'s, so the dial, the widget and
    /// the live activity cannot disagree. The rate estimate is only here because it is
    /// derived across several snapshots, and so is not one snapshot's to give.
    var headline: (watts: Double, caption: LocalizedStringResource)? {
        let reading = ChargeReading(snapshot)
        if let watts = reading.watts, let source = reading.source { return (watts, source.caption) }
        guard !snapshot.externalConnected, let rate else { return nil }
        switch rate.source {
        case .milliampHours: return (abs(rate.watts), "from battery (mAh rate)")
        case .level: return (abs(rate.watts), "from battery (%-rate estimate)")
        }
    }

    // MARK: Pairing

    func setPairingEnabled(_ enabled: Bool) {
        remote.isEnabled = enabled
        refreshPairingState()
    }

    /// Nil picks the endpoint automatically.
    func setPairingEndpoint(_ endpoint: RemoteEndpoint?) {
        remote.customEndpoint = endpoint
        refreshPairingState()
    }

    func importPairingFile(from url: URL) async throws {
        defer { refreshPairingState() }
        try await remote.importPairingFile(from: url)
    }

    func removePairingFile() throws {
        defer { refreshPairingState() }
        try remote.removePairingFile()
    }

    func retryPairing() {
        remote.retry()
        refreshPairingState()
    }

    /// The interface to ask for Local Network access on. See `LocalNetworkCheck`.
    var wifiInterfaceIndex: Int? { remote.wifiInterfaceIndex }

    private func refreshPairingState() {
        let state = remote.state()
        if state != pairing { pairing = state }
    }

    // MARK: Raw data

    /// False once the sensors have been opened and none was found.
    var sensorsAvailable: Bool { availability?.sensorCount != 0 }

    /// The paired reader's last answer, of any age.
    var latestPairedRegistry: RawProperties? { remote.latestReading()?.registry }

    var deviceModelIdentifier: String {
        #if targetEnvironment(simulator)
        "\(DeviceModel.identifier) (simulator)"
        #else
        DeviceModel.identifier
        #endif
    }

    /// One line per probe, built when Raw data asks. In English: it is pasted into issues.
    var diagnostics: [String] {
        var lines: [String] = []
        if let availability {
            lines.append("IOKit: \(availability.battery ? "loaded" : "unavailable")")
            lines.append("HID sensors: \(availability.hid ? "\(availability.sensorCount) services" : "unavailable")")
        } else {
            lines.append("IOKit and HID sensors: not read yet")
        }
        lines.append("BatteryCenter: \(batteryCenterStatus) via \(batteryCenter.controllerOrigin)")
        lines.append("Device: \(deviceModelIdentifier)")
        #if targetEnvironment(simulator)
        lines.append("Simulator: IOKit reads the Mac's battery, HID sensors are absent.")
        #endif
        return lines + history.warnings
    }

    /// Every HID service in the system.
    func hidInventory() async -> [HIDSensors.ServiceInfo] { await probe.inventory() }
}
