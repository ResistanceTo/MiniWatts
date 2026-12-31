import Foundation

/// When the Remote Pairing listener's port may be looked for.
///
/// The system assigns the port and keeps it until the phone restarts, so it is found once
/// and remembered. Looking for it means connecting to every port from 49152 up on this
/// device, which is not something to do on every ten-second retry in the background.
nonisolated struct PortScanPolicy: Hashable, Sendable {
    /// After a scan that finds nothing the next one waits this long, doubling each time.
    static let shortestWait: TimeInterval = 60
    static let longestWait: TimeInterval = 15 * 60

    private var nextAllowed: Date = .distantPast
    private var wait = Self.shortestWait

    func allowsScan(at date: Date) -> Bool { date >= nextAllowed }

    mutating func scanFoundNothing(at date: Date) {
        nextAllowed = date.addingTimeInterval(wait)
        wait = min(wait * 2, Self.longestWait)
    }

    /// The listener answered, or something changed that makes a new scan worthwhile.
    mutating func reset() { self = PortScanPolicy() }
}
