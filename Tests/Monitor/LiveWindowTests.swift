import Foundation
import Testing

@Suite("The last three minutes")
struct LiveWindowTests {
    private var window = LiveWindow()

    private mutating func add(_ seconds: some Sequence<Int>) {
        for second in seconds { window.add(LiveSample(Tick(seconds: Double(second), input: .init(9, 1)).snapshot)) }
    }

    private var offsets: [Int] { window.samples.map { Int($0.date.timeIntervalSince(Tick.start)) } }

    @Test("It holds three minutes of ticks")
    mutating func slides() {
        add(0...179)
        #expect(offsets == Array(0...179))
        add(180...300)
        #expect(offsets == Array(121...300))
    }

    @Test("It goes by the clock, so a long absence empties it and a short one leaves a hole")
    mutating func forgetsAbsence() {
        add(0...100)
        add([200])
        #expect(offsets == Array(21...100) + [200])
        add([2000])
        #expect(offsets == [2000])
    }

    @Test("A clock set back drops what now lies ahead")
    mutating func survivesClockSetBack() {
        add(100...110)
        add([105, 106])
        #expect(offsets == [100, 101, 102, 103, 104, 105, 106])
    }

    @Test("A sample keeps a missing reading as missing")
    func keepsGaps() {
        let sample = LiveSample(Tick(input: .init(9, 1), celsius: [("PMU tcal", 51.8)]).snapshot)
        #expect(sample.inputWatts == 9)
        #expect(sample.batteryWatts == nil)
        #expect(sample.hottestTemperature == nil)
    }
}

@Suite("Thermal state")
struct ThermalStateTests {
    @Test("The system is limiting power from `.serious` up", arguments: [
        (.nominal, false), (.fair, false), (.serious, true), (.critical, true),
    ] as [(ProcessInfo.ThermalState, Bool)])
    func throttles(state: ProcessInfo.ThermalState, isThrottling: Bool) {
        #expect(state.isThrottling == isThrottling)
    }

    @Test("Each state is worse than the one before")
    func rises() {
        let severities = [ProcessInfo.ThermalState.nominal, .fair, .serious, .critical].map(\.severity)
        #expect(severities == severities.sorted() && Set(severities).count == 4)
    }
}
