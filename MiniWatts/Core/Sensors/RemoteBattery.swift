import Foundation
import Network
#if !targetEnvironment(simulator)
import MiniWattsRP
#endif

/// Precise battery data using an existing Lockdown or Remote Pairing record.
/// Lockdown connects to this device's own Wi-Fi address over lo0, with no VPN.
/// Only Remote Pairing uses endpoint discovery and the RSD tunnel.
///
/// The sandbox sees two keys of `IOPMPowerSource` (see *Verified blocked*). lockdown's
/// `diagnostics_relay` service sees all of them — raw mAh, voltage, current, cycle count,
/// the charger's reasons — and an app can reach that service on its own phone through a
/// loopback. The device refuses a Remote Pairing connection that comes from itself, so the
/// loopback has to bring it back from another address: Surge iOS's WireGuard loopback
/// module answers on `10.7.0.1`, a Surge Mac gateway on `rp.loop` (see `autoHosts`). The
/// listener's port is assigned by the system and moves with updates, so it is discovered
/// (see `discoverEndpoint`) and remembered, never assumed.
/// The Rust library in `RemoteBattery/` pair-verifies with a pairing file the user
/// imports, builds the RSD tunnel and asks for the registry entry.
///
/// Runs on a thread of its own, every ten seconds, and never on the tick: one read is a
/// blocking network round trip, and a first connect is a handshake. The tick only takes
/// the latest result (`freshReading`), so a slow or dead endpoint costs it nothing.
///
/// A pairing the device rejects is reported as a failure. Nothing here
/// can start pair-setup or put a prompt on the screen.
///
/// The pairing file is a credential for this device: it is kept in Application Support,
/// protected until first unlock, validated at import and on load, and never logged
/// or shown.
nonisolated final class RemoteBattery: @unchecked Sendable {
    enum Status: Equatable, Sendable {
        /// The switch in Settings is off.
        case disabled
        /// No pairing file has been imported.
        case notConfigured
        /// Looking for the port the Remote Pairing listener is on.
        case discovering
        case connecting
        case ok
        /// The OS denied a direct connection. Only Retry or a configuration
        /// change should try it again, even if a network notification is queued.
        case denied(String)
        case failed(String)

        var pausesRetries: Bool {
            if case .denied = self { return true }
            return false
        }

        var failureDetail: String? {
            switch self {
            case .denied(let reason), .failed(let reason): reason
            default: nil
            }
        }
    }

    /// One registry dictionary, exactly as diagnostics_relay returned it.
    /// TODO: a typed Sendable property-list value, as for `SensorProbe.Result`.
    struct Reading: @unchecked Sendable {
        let registry: [String: Any]
        /// When this process received it. The device's own sampling time is the
        /// registry's `UpdateTime`, which runs 15–20 s behind on a charger.
        let readAt: Date
        /// How long the read took, connect included when there was one.
        let duration: TimeInterval
        /// Whether the read had to open a connection first.
        let reconnected: Bool
    }

    struct State: Equatable, Sendable {
        var status: Status
        var readAt: Date?
        var keyCount: Int
        var duration: TimeInterval?
        var hasPairingFile: Bool
        var pairingKind: BatteryPairingFile.Kind?
        var isEnabled: Bool
        /// The endpoint typed in Settings, or nil for automatic.
        var customEndpoint: String?
        /// The endpoint the current or last connection used.
        var activeEndpoint: String?
    }

    static let shared = RemoteBattery()

    /// Loopback hosts tried in turn when no endpoint is set, the last one that worked
    /// first. Both bring the connection back from another address, which Remote Pairing
    /// insists on, and both pass the whole 49152–65535 range through unchanged:
    /// - `10.7.0.1` — Surge iOS's WireGuard loopback module, or, with Surge iOS paused
    ///   behind a Surge Mac gateway, the gateway's relay for the same address;
    /// - `rp.loop` — the gateway forwarding straight to the phone's LAN address.
    static let autoHosts = ["10.7.0.1", "rp.loop"]
    /// A scan for the port that finds nothing is not repeated sooner than this, doubling
    /// up to `maximumScanBackoff`; a launch, a settings change or a success clears it.
    /// Keeps a dead loopback from turning every ten-second retry into 16 000 connects in
    /// the background. The remembered port is still tried on every retry, so a loopback
    /// that comes back is picked up at once.
    static let minimumScanBackoff: TimeInterval = 60
    static let maximumScanBackoff: TimeInterval = 15 * 60
    /// Seconds between reads.
    static let interval: TimeInterval = 10
    /// A reading older than this is not merged into a snapshot.
    static let freshness: TimeInterval = 60

    private static let enabledKey = "remotePairingEnabled"
    private static let endpointKey = "remotePairingEndpoint"
    private static let lastAutoEndpointKey = "remotePairingLastAutoEndpoint"
    private static let endpointMigrationKey = "remotePairingEndpointAutoMigrated"

    private let lock = NSLock()
    private var status: Status = .notConfigured
    private var latest: Reading?
    private var pairingKind: BatteryPairingFile.Kind?
    /// Bumped whenever the configuration changes; the loop closes its session when it
    /// sees a new value, so a new endpoint or pairing file takes effect on the next read.
    private var generation = 0
    private var started = false
    private let wake = DispatchSemaphore(value: 0)
    private var activeEndpoint: String?
    /// Refresh the Wi-Fi address or automatic gateway after network changes.
    private var reselectPending = false
    private var sawFirstPath = false
    private var nextScanAllowed: Date = .distantPast
    private var scanBackoff: TimeInterval = 60
    private let pathMonitor = NWPathMonitor()

    /// Only used when the user explicitly asks to check Local Network access.
    var wifiInterfaceIndex: Int? {
        pathMonitor.currentPath.availableInterfaces.first { $0.type == .wifi }?.index
    }

    private init() {
        // Builds before automatic selection stored the old fixed default whenever the field
        // was applied unchanged. That value is the first automatic candidate anyway, so it
        // is cleared once rather than pinning the phone to a loopback that may be gone.
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: Self.endpointMigrationKey) {
            if defaults.string(forKey: Self.endpointKey) == "10.7.0.1:49152" {
                defaults.removeObject(forKey: Self.endpointKey)
            }
            defaults.set(true, forKey: Self.endpointMigrationKey)
        }
        status = Self.initialStatus()
    }

    private static func initialStatus() -> Status {
        if !UserDefaults.standard.bool(forKey: enabledKey) { return .disabled }
        #if targetEnvironment(simulator)
        return .failed(BatteryPairingFile.FileError.deviceRequired.localizedDescription)
        #else
        return FileManager.default.fileExists(atPath: pairingURL.path) ? .connecting : .notConfigured
        #endif
    }

    // MARK: Configuration

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.enabledKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            configurationChanged()
        }
    }

    /// The endpoint set in Settings; nil (an empty field) means automatic.
    var customEndpoint: String? {
        get {
            let stored = UserDefaults.standard.string(forKey: Self.endpointKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (stored?.isEmpty ?? true) ? nil : stored
        }
        set {
            let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            UserDefaults.standard.set(trimmed.isEmpty ? nil : trimmed, forKey: Self.endpointKey)
            configurationChanged()
        }
    }

    /// "host:port" split; the port is nil when there is none, or it does not parse.
    static func split(_ endpoint: String) -> (host: String, port: UInt16?) {
        guard let colon = endpoint.lastIndex(of: ":"),
              let port = UInt16(endpoint[endpoint.index(after: colon)...]), port > 0 else {
            return (endpoint, nil)
        }
        return (String(endpoint[..<colon]), port)
    }

    /// The endpoint the last automatic connection used, if any.
    private var rememberedEndpoint: (host: String, port: UInt16?)? {
        UserDefaults.standard.string(forKey: Self.lastAutoEndpointKey).map(Self.split)
    }


    static var pairingURL: URL {
        URL.applicationSupportDirectory
            .appendingPathComponent("RemotePairing", isDirectory: true)
            .appendingPathComponent("pairing.plist")
    }

    var hasPairingFile: Bool { FileManager.default.fileExists(atPath: Self.pairingURL.path) }

    @concurrent
    func importPairingFile(from url: URL) async throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file = try BatteryPairingFile(reading: url)
        try file.save(to: Self.pairingURL)
        configurationChanged(imported: file.kind)
    }

    func removePairingFile() throws {
        if hasPairingFile { try FileManager.default.removeItem(at: Self.pairingURL) }
        configurationChanged()
    }

    func retry() { configurationChanged() }

    private func configurationChanged(imported: BatteryPairingFile.Kind? = nil) {
        lock.withLock {
            generation += 1
            status = Self.initialStatus()
            if let imported { pairingKind = imported }
            if !hasPairingFile { pairingKind = nil }
            activeEndpoint = nil
            nextScanAllowed = .distantPast
            scanBackoff = Self.minimumScanBackoff
            latest = nil
        }
        wake.signal()
    }

    // MARK: Reading

    /// Starts the background loop once per process.
    func start() {
        let shouldStart = lock.withLock { () -> Bool in
            guard !started else { return false }
            started = true
            return true
        }
        guard shouldStart else { return }
        // A file imported by an earlier build carries complete protection, which locks
        // it away with the screen. Relax it once, here, while the app is in front.
        if hasPairingFile {
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: Self.pairingURL.path)
        }
        pathMonitor.pathUpdateHandler = { [weak self] _ in
            guard let self else { return }
            // Only the changes matter; the first update describes the network as it is.
            let isChange = self.lock.withLock { () -> Bool in
                defer { self.sawFirstPath = true }
                // A cold start can race the first Wi-Fi path. Wake a waiting direct
                // connection immediately, without tearing down a working session.
                guard self.sawFirstPath else { return self.pairingKind == .lockdown }
                // Reconnect through whichever loopback answers now. The port is not looked
                // for again: remotepairingdeviced keeps it until it restarts, which in
                // practice means the phone restarting, and the remembered port is tried
                // first anyway.
                self.reselectPending = true
                return true
            }
            if isChange { self.wake.signal() }
        }
        pathMonitor.start(queue: DispatchQueue(label: "MiniWatts.RemoteBattery.path"))
        let thread = Thread { [self] in self.run() }
        thread.name = "MiniWatts.RemoteBattery"
        thread.qualityOfService = .utility
        // Secondary threads get 512 KB by default; the Rust side runs its work on its own
        // 8 MB worker, this is headroom for the FFI frames and plist decoding.
        thread.stackSize = 4 << 20
        thread.start()
    }

    /// The latest reading, if it is younger than `freshness`.
    func freshReading(now: Date = .now) -> Reading? {
        lock.withLock {
            guard let latest, now.timeIntervalSince(latest.readAt) <= Self.freshness else { return nil }
            return latest
        }
    }

    /// The latest reading of any age, for Raw data.
    func latestReading() -> Reading? { lock.withLock { latest } }

    func state() -> State {
        let (status, latest, active, kind) = lock.withLock {
            (self.status, self.latest, self.activeEndpoint, self.pairingKind)
        }
        return State(status: status,
                     readAt: latest?.readAt,
                     keyCount: latest?.registry.count ?? 0,
                     duration: latest?.duration,
                     hasPairingFile: hasPairingFile,
                     pairingKind: kind,
                     isEnabled: isEnabled,
                     customEndpoint: kind == .lockdown ? nil : customEndpoint,
                     activeEndpoint: active)
    }

    private func set(_ status: Status, generation: Int) {
        lock.withLock {
            guard generation == self.generation else { return }
            self.status = status
        }
    }

    private func run() {
        #if targetEnvironment(simulator)
        return
        #else
        // Identify an existing record even while disabled. No network work or
        // credential parsing on the main thread.
        if hasPairingFile, let file = try? BatteryPairingFile(reading: Self.pairingURL) {
            lock.withLock {
                if generation == 0 { pairingKind = file.kind }
            }
        }
        var session: OpaquePointer?
        var sessionGeneration = -1
        func closeSession() {
            if let open = session { mwrp_session_close(open) }
            session = nil
        }
        while true {
            let (generation, reselect, kind, paused) = lock.withLock {
                defer { reselectPending = false }
                return (self.generation, reselectPending, self.pairingKind, self.status.pausesRetries)
            }
            if session != nil, sessionGeneration != generation { closeSession() }
            if session != nil, reselect, kind == .lockdown || customEndpoint == nil { closeSession() }
            if paused {
                _ = wake.wait(timeout: .distantFuture)
                continue
            }
            guard isEnabled else {
                closeSession()
                set(.disabled, generation: generation)
                _ = wake.wait(timeout: .distantFuture)
                continue
            }
            guard hasPairingFile else {
                closeSession()
                set(.notConfigured, generation: generation)
                _ = wake.wait(timeout: .distantFuture)
                continue
            }
            let started = Date()
            var reconnected = false
            if session == nil {
                set(.connecting, generation: generation)
                reconnected = true
                switch open(generation: generation) {
                case .success(let opened):
                    session = opened
                    sessionGeneration = generation
                case .denied(let message):
                    lock.withLock {
                        guard self.generation == generation else { return }
                        latest = nil
                        status = .denied(message)
                    }
                    continue
                case .failure(let message):
                    set(.failed(message), generation: generation)
                    _ = wake.wait(timeout: .now() + Self.interval)
                    continue
                }
            } else if mwrp_session_is_connected(session) == 0 {
                set(.connecting, generation: generation)
                reconnected = true
            }
            guard let currentSession = session,
                  lock.withLock({ self.generation == generation }) else { continue }
            switch read(currentSession) {
            case .success(let registry):
                let reading = Reading(registry: registry, readAt: .now,
                                      duration: Date().timeIntervalSince(started),
                                      reconnected: reconnected)
                lock.withLock {
                    // A configuration change during the read makes it stale.
                    guard self.generation == generation else { return }
                    latest = reading
                    status = .ok
                }
            case .failure(let message):
                // Pick again on the next pass rather than retrying the same session: a
                // dropped tunnel is how a switch between the two loopbacks shows up. The
                // remembered port is tried first, and only if it no longer answers is the
                // port looked for again.
                closeSession()
                // A tunnel kept from an earlier read may have gone since, often while the
                // app was suspended. That is not a failure to show: reconnect at once. Only
                // a read on a fresh connection counts as one, which also means this cannot
                // loop. A Lockdown read has already done this for itself, see `read` in
                // lib.rs.
                if kind == .remote, !reconnected { continue }
                set(.failed(message), generation: generation)
            }
            _ = wake.wait(timeout: .now() + Self.interval)
        }
        #endif
    }

    private enum Outcome<T> {
        case success(T)
        case failure(String)
    }

    #if !targetEnvironment(simulator)
    private static func takeError(_ pointer: UnsafeMutablePointer<CChar>?) -> String {
        guard let pointer else { return "unknown error" }
        defer { mwrp_free_string(pointer) }
        return String(cString: pointer)
    }

    private enum OpenResult {
        case success(OpaquePointer)
        case denied(String)
        case failure(String)
    }

    private func open(generation: Int) -> OpenResult {
        let file: BatteryPairingFile
        do {
            file = try BatteryPairingFile(reading: Self.pairingURL)
        } catch {
            return .failure(error.localizedDescription)
        }
        let stillCurrent = lock.withLock {
            guard self.generation == generation else { return false }
            pairingKind = file.kind
            return true
        }
        guard stillCurrent else { return .failure("Configuration changed") }
        let endpoint: String
        let custom = file.kind == .remote ? customEndpoint.map(Self.split) : nil
        switch file.kind {
        case .lockdown:
            guard let address = LocalWiFiAddress.current(on: pathMonitor.currentPath) else {
                return .failure(String(localized: "Lockdown needs an IPv4 Wi-Fi address on this device. Connect to a Wi-Fi network with IPv4 and retry."))
            }
            endpoint = address
        case .remote:
            if let custom, let port = custom.port {
                endpoint = "\(custom.host):\(port)"
            } else {
                switch discoverEndpoint(customHost: custom?.host, generation: generation) {
                case .success(let found): endpoint = found
                case .failure(let message):
                    lock.withLock { if self.generation == generation { activeEndpoint = nil } }
                    return .failure(message)
                }
            }
        }
        let current = lock.withLock {
            guard self.generation == generation else { return false }
            status = .connecting
            activeEndpoint = file.kind == .lockdown ? nil : endpoint
            return true
        }
        guard current else { return .failure("Configuration changed") }
        var error: UnsafeMutablePointer<CChar>?
        var denied: Int32 = 0
        let session = file.data.withUnsafeBytes { raw -> OpaquePointer? in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            return endpoint.withCString {
                mwrp_session_open_with_status($0, base, raw.count, &denied, &error)
            }
        }
        // Success here means diagnostics_relay opened. Show Connected only after a read.
        if let session {
            if file.kind == .remote, custom == nil {
                UserDefaults.standard.set(endpoint, forKey: Self.lastAutoEndpointKey)
            }
            return .success(session)
        }
        if denied != 0 { return .denied(Self.takeError(error)) }
        if file.kind == .lockdown { return .failure(Self.takeError(error)) }
        // The port answered as Remote Pairing, so it stays remembered: a failure past the
        // hello is the pairing, the lock or the tunnel, not a port that moved.
        return .failure("\(endpoint) — \(Self.takeError(error))")
    }

    /// Finds the Remote Pairing listener: the remembered port through each host first
    /// (milliseconds), then — only when it does not answer, and not while backed off —
    /// every port from 49152 up listening on 127.0.0.1, each checked with an RPPairing hello
    /// through the hosts (about two seconds). Ports are listed on 127.0.0.1 because a
    /// proxy's TUN accepts every connect to `10.7.0.1`. See `mwrp_discover`.
    private func discoverEndpoint(customHost: String?, generation: Int) -> Outcome<String> {
        let remembered = rememberedEndpoint
        var hosts = customHost.map { [$0] } ?? Self.autoHosts
        if customHost == nil, let host = remembered?.host, let index = hosts.firstIndex(of: host) {
            hosts.insert(hosts.remove(at: index), at: 0)
        }
        let preferred = customHost == nil ? (remembered?.port ?? 0) : 0
        let now = Date()
        let allowScan = lock.withLock { now >= nextScanAllowed }
        set(.discovering, generation: generation)
        var error: UnsafeMutablePointer<CChar>?
        let found = hosts.joined(separator: ",").withCString {
            mwrp_discover($0, preferred, allowScan ? 1 : 0, &error)
        }
        if let found {
            defer { mwrp_free_string(found) }
            let endpoint = String(cString: found)
            lock.withLock { if self.generation == generation { scanBackoff = Self.minimumScanBackoff } }
            // Remembered as soon as it answers the hello, so a scan's result survives an
            // open that fails for another reason (a locked phone) and is not scanned for again.
            if customHost == nil {
                UserDefaults.standard.set(endpoint, forKey: Self.lastAutoEndpointKey)
            }
            return .success(endpoint)
        }
        if allowScan {
            lock.withLock {
                guard self.generation == generation else { return }
                nextScanAllowed = now.addingTimeInterval(scanBackoff)
                scanBackoff = min(scanBackoff * 2, Self.maximumScanBackoff)
            }
        }
        return .failure(Self.takeError(error))
    }

    private func read(_ session: OpaquePointer) -> Outcome<[String: Any]> {
        var bytes: UnsafeMutablePointer<UInt8>?
        var length = 0
        var error: UnsafeMutablePointer<CChar>?
        guard mwrp_session_read(session, &bytes, &length, &error) == 0, let bytes else {
            return .failure(Self.takeError(error))
        }
        let data = Data(bytes: bytes, count: length)
        mwrp_free_bytes(bytes, length)
        guard let registry = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return .failure("IORegistry reply was not a dictionary")
        }
        guard registry.keys.contains(where: { !Self.liveLocalKeys.contains($0) }) else {
            return .failure(String(localized: "Connected, but the device only returned standard battery fields."))
        }
        return .success(registry)
    }
    #endif

    // MARK: Merging

    /// The keys a sandboxed read of `IOPMPowerSource` still returns on iOS, and so the
    /// only ones read locally while Remote Pairing supplies the rest.
    static let liveLocalKeys = ["BatteryInstalled", "ExternalConnected"]

    /// Keys that describe the moment rather than the battery. When the remote reading
    /// disagrees with the sandbox about whether a charger is connected, it predates a
    /// plug or unplug, and these are dropped from it rather than shown stale.
    private static let momentaryKeys: Set<String> = [
        "IsCharging", "FullyCharged", "ExternalConnected", "ExternalChargeCapable",
        "InstantAmperage", "Amperage", "Voltage", "AppleRawBatteryVoltage",
        "TimeRemaining", "AvgTimeToEmpty", "AdapterDetails", "AppleRawAdapterDetails",
        "AppleRawExternalConnected", "ChargerData", "PowerTelemetryData", "PowerDistribution",
    ]

    /// The remote registry under the sandbox's own keys. The sandbox's two keys
    /// (`BatteryInstalled`, `ExternalConnected`) are live; the remote copy can be 20 s
    /// old, so the local value wins wherever both have one.
    static func merge(local: [String: Any], remote: [String: Any]) -> [String: Any] {
        var merged = remote
        let localExternal = (local["ExternalConnected"] as? NSNumber)?.boolValue
        let remoteExternal = (remote["ExternalConnected"] as? NSNumber)?.boolValue
        if let localExternal, let remoteExternal, localExternal != remoteExternal {
            for key in momentaryKeys { merged.removeValue(forKey: key) }
        }
        for (key, value) in local { merged[key] = value }
        return merged
    }
}

private extension UserDefaults {
    nonisolated func bool(forKey key: String, default fallback: Bool) -> Bool {
        object(forKey: key) as? Bool ?? fallback
    }
}
