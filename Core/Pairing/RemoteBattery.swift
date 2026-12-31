import Foundation
import Network

/// Precise battery data using an existing Lockdown or Remote Pairing record.
///
/// The sandbox sees two keys of `IOPMPowerSource` (see *Verified blocked*). lockdown's
/// `diagnostics_relay` service sees all of them — raw mAh, voltage, current, cycle count,
/// the charger's reasons — and an app can reach that service on its own phone.
///
/// - **Lockdown** connects to this device's own Wi-Fi address over lo0, with no VPN.
/// - **Remote Pairing** refuses a connection that comes from the device itself, so a
///   loopback has to bring it back from another address (see `autoHosts`). The listener's
///   port is assigned by the system and moves with updates, so it is found and
///   remembered, never assumed (see `PortScanPolicy`).
///
/// Runs on a thread of its own, every ten seconds, and never on the tick: one read is a
/// blocking network round trip, and a first connect is a handshake. The tick only takes
/// the latest result (`freshReading`), so a slow or dead endpoint costs it nothing.
///
/// A pairing the device rejects is reported as a failure. Nothing here can start
/// pair-setup or put a prompt on the screen.
///
/// One per process, owned by `PowerMonitor`. `@unchecked Sendable`: everything mutable is
/// in `shared`, behind `lock`; the connection itself never leaves the reader thread.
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

    /// Everything the UI shows about the reader.
    struct State: Equatable, Sendable {
        var status: Status = .notConfigured
        var readAt: Date?
        var keyCount = 0
        var duration: TimeInterval?
        var hasPairingFile = false
        var pairingKind: BatteryPairingFile.Kind?
        var isEnabled = false
        /// The endpoint typed in Settings, or nil for automatic.
        var customEndpoint: RemoteEndpoint?
        /// The endpoint the current or last connection used.
        var activeEndpoint: String?
    }

    /// Loopback hosts tried in turn when no endpoint is set, the last one that worked
    /// first. Both bring the connection back from another address, which Remote Pairing
    /// insists on, and both pass the whole 49152–65535 range through unchanged:
    /// - `10.7.0.1` — Surge iOS's WireGuard loopback module, or, with Surge iOS paused
    ///   behind a Surge Mac gateway, the gateway's relay for the same address;
    /// - `rp.loop` — the gateway forwarding straight to the phone's LAN address.
    static let autoHosts = ["10.7.0.1", "rp.loop"]
    /// Seconds between reads.
    private static let interval: TimeInterval = 10

    private enum Key {
        static let isEnabled = "remotePairingEnabled"
        static let endpoint = "remotePairingEndpoint"
        /// "host:port" of the last listener that answered, whichever way it was found.
        static let lastEndpoint = "remotePairingLastAutoEndpoint"
    }

    /// What the reader thread and everyone else share. `state` is the published part.
    private struct Shared {
        var state = State()
        var latest: PairedReading?
        /// Bumped whenever the configuration changes. The loop closes its session when it
        /// sees a new value, and drops the result of anything begun under an old one.
        var generation = 0
        var isStarted = false
        /// The network changed since the loop last looked.
        var networkChanged = false
        var sawFirstPath = false
        var scan = PortScanPolicy()
    }

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var shared = Shared()
    private let wake = DispatchSemaphore(value: 0)
    private let pathMonitor = NWPathMonitor()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        shared.state.isEnabled = defaults.bool(forKey: Key.isEnabled)
        shared.state.customEndpoint = defaults.string(forKey: Key.endpoint).flatMap(RemoteEndpoint.init(parsing:))
        shared.state.hasPairingFile = BatteryPairingFile.isStored
        shared.state.status = Self.idleStatus(of: shared.state)
    }

    /// The status before the loop has tried anything.
    private static func idleStatus(of state: State) -> Status {
        if !state.isEnabled { return .disabled }
        guard PairedBatterySession.isSupported else {
            return .failed(BatteryPairingFile.FileError.deviceRequired.localizedDescription)
        }
        return state.hasPairingFile ? .connecting : .notConfigured
    }

    // MARK: Configuration

    var isEnabled: Bool {
        get { lock.withLock { shared.state.isEnabled } }
        set {
            defaults.set(newValue, forKey: Key.isEnabled)
            reconfigure { $0.isEnabled = newValue }
        }
    }

    /// The endpoint set in Settings; nil means automatic.
    var customEndpoint: RemoteEndpoint? {
        get { lock.withLock { shared.state.customEndpoint } }
        set {
            defaults.set(newValue?.text, forKey: Key.endpoint)
            reconfigure { $0.customEndpoint = newValue }
        }
    }

    @concurrent
    func importPairingFile(from url: URL) async throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Checked before it replaces a pairing that works.
        let file = try BatteryPairingFile(reading: url)
        try file.save()
        reconfigure {
            $0.hasPairingFile = true
            $0.pairingKind = file.kind
        }
    }

    func removePairingFile() throws {
        try BatteryPairingFile.removeStored()
        reconfigure {
            $0.hasPairingFile = false
            $0.pairingKind = nil
        }
    }

    func retry() { reconfigure { _ in } }

    private func reconfigure(_ change: (inout State) -> Void) {
        lock.withLock {
            change(&shared.state)
            shared.generation += 1
            shared.latest = nil
            shared.scan.reset()
            shared.state.readAt = nil
            shared.state.keyCount = 0
            shared.state.duration = nil
            shared.state.activeEndpoint = nil
            shared.state.status = Self.idleStatus(of: shared.state)
        }
        wake.signal()
    }

    // MARK: Reading

    func state() -> State { lock.withLock { shared.state } }

    /// The latest reading of any age, for Raw data.
    func latestReading() -> PairedReading? { lock.withLock { shared.latest } }

    /// The latest reading, if it is young enough to be merged into a snapshot.
    func freshReading(at date: Date = .now) -> PairedReading? {
        latestReading().flatMap { $0.isFresh(at: date) ? $0 : nil }
    }

    /// Only used when the user explicitly asks to check Local Network access.
    var wifiInterfaceIndex: Int? {
        pathMonitor.currentPath.availableInterfaces.first { $0.type == .wifi }?.index
    }

    /// Starts the reader, once per process.
    func start() {
        guard PairedBatterySession.isSupported,
              lock.withLock({ defer { shared.isStarted = true }; return !shared.isStarted }) else { return }
        pathMonitor.pathUpdateHandler = { [weak self] _ in self?.networkPathChanged() }
        pathMonitor.start(queue: DispatchQueue(label: "MiniWatts.RemoteBattery.path"))
        let thread = Thread { [self] in run() }
        thread.name = "MiniWatts.RemoteBattery"
        thread.qualityOfService = .utility
        // Secondary threads get 512 KB by default; the Rust side runs its work on its own
        // 8 MB worker, this is headroom for the FFI frames and plist decoding.
        thread.stackSize = 4 << 20
        thread.start()
    }

    private func networkPathChanged() {
        let wakes = lock.withLock {
            // Only the changes matter; the first update describes the network as it is.
            // A cold start can race the first Wi-Fi path, though, so a direct connection
            // that is waiting for one is woken at once.
            guard shared.sawFirstPath else {
                shared.sawFirstPath = true
                return shared.state.pairingKind == .lockdown
            }
            shared.networkChanged = true
            return true
        }
        if wakes { wake.signal() }
    }

    // MARK: The reader thread

    /// An open connection and what it was opened with.
    private struct Connection {
        let session: PairedBatterySession
        let generation: Int
        let kind: BatteryPairingFile.Kind
        /// For Lockdown, this device's own address at the time.
        let address: String
    }

    /// What one pass of the loop starts from.
    private struct Pass {
        let generation: Int
        let state: State
        let networkChanged: Bool
    }

    private enum Next {
        case waitForInterval
        case waitForChange
        case again
    }

    private func run() {
        // Identify an existing record even while disabled, so Settings can name it. Off
        // the main thread, since it reads and parses a credential.
        if let file = try? BatteryPairingFile(reading: BatteryPairingFile.storedURL) {
            publish(for: 0) { $0.pairingKind = file.kind }
        }
        var connection: Connection?
        while true {
            // Signals add up. Without this, four changes during one slow open made the
            // next four waits return at once. Drained before the state is read, so a
            // change that comes in between still wakes the next wait.
            while wake.wait(timeout: .now()) == .success {}
            // This thread never ends, and with it neither would the pool of what Foundation
            // autoreleases on it.
            switch autoreleasepool(invoking: { pass(&connection) }) {
            case .again: break
            case .waitForChange: wake.wait()
            case .waitForInterval: _ = wake.wait(timeout: .now() + Self.interval)
            }
        }
    }

    private func pass(_ connection: inout Connection?) -> Next {
        let pass = lock.withLock {
            defer { shared.networkChanged = false }
            return Pass(generation: shared.generation, state: shared.state, networkChanged: shared.networkChanged)
        }
        if let open = connection, !isStillGood(open, in: pass) { connection = nil }
        if pass.state.status.pausesRetries { return .waitForChange }
        guard pass.state.isEnabled, pass.state.hasPairingFile else {
            connection = nil
            return .waitForChange
        }

        let started = Date.now
        let wasOpen = connection != nil
        if connection == nil {
            publish(for: pass.generation) { $0.status = .connecting }
            do {
                connection = try open(pass)
            } catch {
                publish(for: pass.generation) { $0.status = error.isDenied ? .denied(error.message) : .failed(error.message) }
                return error.isDenied ? .again : .waitForInterval
            }
        }
        // The configuration may have changed while the connection was being made.
        guard let open = connection, isCurrent(pass.generation) else { return .again }

        do throws(PairedBatteryError) {
            let registry = try open.session.readRegistry()
            guard registry.values.keys.contains(where: { !PairedReading.liveLocalKeys.contains($0) }) else {
                throw PairedBatteryError(message: String(localized: "Connected, but the device only returned standard battery fields."))
            }
            let reading = PairedReading(registry: registry, readAt: .now, duration: Date.now.timeIntervalSince(started))
            publish(for: pass.generation, reading: reading) {
                $0.status = .ok
                $0.readAt = reading.readAt
                $0.keyCount = registry.count
                $0.duration = reading.duration
            }
        } catch {
            // Pick again on the next pass rather than retrying the same session: a dropped
            // tunnel is how a switch between the two loopbacks shows up.
            connection = nil
            // A tunnel kept from an earlier read may have gone since, often while the app
            // was suspended. That is not a failure to show: reconnect at once. Only a read
            // on a fresh connection counts as one, which also means this cannot loop. A
            // Lockdown read has already done this for itself, see `Lockdown::read` in the
            // Rust library.
            if open.kind == .remote, wasOpen { return .again }
            publish(for: pass.generation) { $0.status = .failed(error.message) }
        }
        return .waitForInterval
    }

    /// Whether a kept connection may be read again.
    ///
    /// A network change matters to Lockdown only through this device's own address: the
    /// connection runs over lo0. Closing one closes its heartbeat, and iOS then ends every
    /// service of the pairing record about ten seconds later, the replacement's included —
    /// so a VPN coming up must not cost a working one. Remote Pairing goes through whichever
    /// loopback answers now, unless the user named one.
    private func isStillGood(_ connection: Connection, in pass: Pass) -> Bool {
        guard connection.generation == pass.generation else { return false }
        guard pass.networkChanged else { return true }
        switch connection.kind {
        case .lockdown: return LocalWiFiAddress.current(on: pathMonitor.currentPath) == connection.address
        case .remote: return pass.state.customEndpoint != nil
        }
    }

    private func open(_ pass: Pass) throws(PairedBatteryError) -> Connection {
        let file: BatteryPairingFile
        do {
            file = try BatteryPairingFile(reading: BatteryPairingFile.storedURL)
        } catch {
            throw PairedBatteryError(message: error.localizedDescription)
        }
        publish(for: pass.generation) { $0.pairingKind = file.kind }
        let address: String
        switch file.kind {
        case .lockdown:
            guard let own = LocalWiFiAddress.current(on: pathMonitor.currentPath) else {
                throw PairedBatteryError(message: String(localized: "Lockdown needs an IPv4 Wi-Fi address on this device. Connect to a Wi-Fi network with IPv4 and retry."))
            }
            address = own
        case .remote:
            address = try findEndpoint(pass).text
        }
        guard isCurrent(pass.generation) else { throw PairedBatteryError(message: "Configuration changed") }
        publish(for: pass.generation) {
            $0.status = .connecting
            $0.activeEndpoint = file.kind == .remote ? address : nil
        }
        do {
            let session = try PairedBatterySession(address: address, pairing: file.data)
            // Success here means diagnostics_relay opened. Connected is shown after a read.
            return Connection(session: session, generation: pass.generation, kind: file.kind, address: address)
        } catch {
            guard file.kind == .remote else { throw error }
            // The port answered as Remote Pairing, so it stays remembered: a failure past
            // the hello is the pairing, the lock or the tunnel, not a port that moved.
            throw PairedBatteryError(message: "\(address) — \(error.message)", isDenied: error.isDenied)
        }
    }

    /// The endpoint to connect to: exactly what the user typed when that names a port, and
    /// otherwise the listener's port as found through the hosts.
    ///
    /// The remembered port is tried first whatever the host, since it belongs to the phone
    /// and not to the route. It is remembered as soon as it answers the hello, so what a
    /// scan found survives an open that then fails for another reason, such as a locked
    /// phone, and is not scanned for again.
    private func findEndpoint(_ pass: Pass) throws(PairedBatteryError) -> RemoteEndpoint {
        let custom = pass.state.customEndpoint
        if let custom, custom.port != nil { return custom }

        let remembered = defaults.string(forKey: Key.lastEndpoint).flatMap(RemoteEndpoint.init(parsing:))
        var hosts = custom.map { [$0.host] } ?? Self.autoHosts
        if let host = remembered?.host, let index = hosts.firstIndex(of: host) {
            hosts.insert(hosts.remove(at: index), at: 0)
        }
        let now = Date.now
        let allowsScan = lock.withLock { shared.scan.allowsScan(at: now) }
        publish(for: pass.generation) { $0.status = .discovering; $0.activeEndpoint = nil }
        do {
            let found = try PairedBatterySession.discover(hosts: hosts, preferredPort: remembered?.port, scan: allowsScan)
            defaults.set(found.text, forKey: Key.lastEndpoint)
            lock.withLock { if shared.generation == pass.generation { shared.scan.reset() } }
            return found
        } catch {
            if allowsScan {
                lock.withLock { if shared.generation == pass.generation { shared.scan.scanFoundNothing(at: now) } }
            }
            throw error
        }
    }

    private func isCurrent(_ generation: Int) -> Bool { lock.withLock { shared.generation == generation } }

    /// Publishes what a pass learned, unless the configuration has changed since it began.
    private func publish(for generation: Int, reading: PairedReading? = nil, _ change: (inout State) -> Void) {
        lock.withLock {
            guard shared.generation == generation else { return }
            if let reading { shared.latest = reading }
            change(&shared.state)
            if shared.state.status.pausesRetries { shared.latest = nil }
        }
    }
}
