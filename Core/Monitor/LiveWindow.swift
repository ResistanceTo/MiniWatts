import Foundation

/// One point in the rolling live chart.
nonisolated struct LiveSample: Identifiable, Hashable, Sendable {
    let date: Date
    let inputWatts: Double?
    let batteryWatts: Double?
    let hottestTemperature: Double?
    var id: Date { date }

    init(_ snapshot: PowerSnapshot) {
        date = snapshot.date
        inputWatts = snapshot.inputWatts
        batteryWatts = snapshot.batteryWatts
        hottestTemperature = snapshot.temperatures.hottest?.value
    }
}

/// The last three minutes of readings. By the clock, not by count: after half an hour in
/// the background, 180 readings reached back over all of it.
nonisolated struct LiveWindow: Hashable, Sendable {
    static let length: TimeInterval = 180

    private(set) var samples: [LiveSample] = []

    mutating func add(_ sample: LiveSample) {
        // Later than the new one means the clock was set back.
        samples.removeAll { sample.date.timeIntervalSince($0.date) >= Self.length || $0.date >= sample.date }
        samples.append(sample)
    }
}
