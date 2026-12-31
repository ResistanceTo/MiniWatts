import Foundation
import os

/// Reads the sensors from inside the widget extension, at refresh time.
///
/// This is the widget's primary source. The App Group container the app writes to
/// may not exist on a re-signed sideloaded copy, and even where it does, the app is
/// rarely running — so the extension does its own read, with the same IOKit and HID
/// code the app uses.
nonisolated enum ReadingProbe {
    /// Created on the first refresh and kept: the extension's process can outlive a
    /// refresh, and a second reader in it would read nothing. Unchecked because the
    /// reader is not `Sendable`; every use of it is inside the lock.
    private static let reader = OSAllocatedUnfairLock<SnapshotReader?>(uncheckedState: nil)

    /// Nil when nothing at all answered — no powerd, no registry, no sensors.
    static func read() -> ChargeReading? {
        reader.withLockUnchecked { reader in
            if let reader {
                reader.rescan()
            } else {
                reader = SnapshotReader()
            }
            guard let snapshot = reader?.read().snapshot,
                  snapshot.powerSource != nil || !snapshot.registry.isEmpty || !snapshot.sensors.isEmpty
            else { return nil }
            return ChargeReading(snapshot)
        }
    }
}
