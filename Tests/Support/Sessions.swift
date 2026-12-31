import Foundation

extension ChargeSession {
    /// A finished charge that started `start` seconds after `Tick.start` and is worth keeping.
    static func finished(at start: TimeInterval = 0, lasting duration: TimeInterval = 3600, from first: Int = 40, to last: Int = 60,
                         adapter: String? = "20W USB-C Power Adapter") -> ChargeSession {
        var session = ChargeSession(start: Tick.start.addingTimeInterval(start), percent: first, isWireless: false)
        session.endPercent = last
        session.adapterName = adapter
        session.samples = [.at(0, input: 18, battery: 12, percent: first), .at(duration, input: 18, battery: 12, percent: last)]
        session.end = session.start.addingTimeInterval(duration)
        return session
    }

    /// The same, as a crash would leave it.
    static func open(at start: TimeInterval = 0, lasting duration: TimeInterval = 600, from first: Int = 40, to last: Int = 50) -> ChargeSession {
        var session = finished(at: start, lasting: duration, from: first, to: last)
        session.end = nil
        return session
    }
}

extension ChargeSample {
    static func at(_ offset: TimeInterval, input: Double? = nil, battery: Double? = nil, percent: Int = 50,
                   throttled: Bool = false) -> ChargeSample {
        ChargeSample(offset: offset, inputWatts: input, batteryWatts: battery, percent: percent,
                     batteryTemperature: nil, hottestTemperature: nil, throttled: throttled)
    }
}

extension SessionStore {
    nonisolated static let finishedFile = "charge-sessions.json"
    nonisolated static let openFile = "charge-session-open.json"

    /// Waits for everything asked of the store so far. A save queues its write behind
    /// itself, so the first of the two reads may come before it and the second cannot.
    func settle() async {
        _ = try? await load()
        _ = try? await load()
    }
}
