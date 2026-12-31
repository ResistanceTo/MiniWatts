import Foundation

/// Reads the sensors off the main actor.
///
/// The process's one `SnapshotReader` belongs to this actor, so a tick, a Shortcuts read
/// and Raw data's inventory queue up behind each other and never use the single HID client
/// at the same time. It is created on the first read rather than at launch: opening IOKit
/// and enumerating the services on the main thread came out of the time to the first frame.
actor SensorProbe {
    struct Sample: Sendable {
        let snapshot: PowerSnapshot
        /// Every power source powerd reports, not just the internal battery.
        let sources: [RawProperties]
        let availability: Availability
    }

    /// What answered when it was opened, for Raw data.
    struct Availability: Hashable, Sendable {
        let battery: Bool
        let hid: Bool
        let sensorCount: Int
    }

    /// Ticks between two looks for new services, when nothing was plugged in or out.
    private static let rescanInterval = 15

    private let remote: RemoteBattery
    private lazy var reader = SnapshotReader()
    private var ticks = 0
    private var needsRescan = false
    private var plug = PlugWatch()

    init(remote: RemoteBattery) {
        self.remote = remote
    }

    /// One reading for the tick. After a plug event the services are looked for again,
    /// and the new ones are in the following sample.
    func tick() -> Sample {
        if needsRescan {
            needsRescan = false
            reader.rescan()
        }
        ticks += 1
        let (snapshot, sources) = read()
        let plugChanged = plug.add(isConnected: snapshot.externalConnected, at: snapshot.date)
        if plugChanged || ticks.isMultiple(of: Self.rescanInterval) { reader.rescan() }
        return Sample(snapshot: snapshot, sources: sources,
                      availability: Availability(battery: reader.isBatteryAvailable,
                                                 hid: reader.isHIDAvailable,
                                                 sensorCount: reader.serviceCount))
    }

    /// The ticks are about to start, or to start again after a pause. A charger may have come
    /// or gone since the services were last listed, by a tick or by a Shortcuts read in a
    /// process that has not ticked yet, so that list is not to be trusted.
    func resume() {
        needsRescan = true
    }

    /// Shortcuts needs a fresh reading even while the tick is paused, and a fresh list to
    /// go with it: a charger plugged in since the last tick has no sensors in the old one.
    func readNow() -> PowerSnapshot {
        reader.rescan()
        return read().snapshot
    }

    func inventory() -> [HIDSensors.ServiceInfo] { reader.inventory() }

    private func read() -> (snapshot: PowerSnapshot, sources: [RawProperties]) {
        // Read by `RemoteBattery`'s own thread; this only takes the latest result, so a
        // dead endpoint never slows the tick.
        reader.read(paired: remote.freshReading(), lastPlugChange: plug.changedAt)
    }
}
