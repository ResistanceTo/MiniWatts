import Foundation
import Testing

@Suite("Path resistance")
struct PathResistanceMeterTests {
    private var meter = PathResistanceMeter()

    /// The current steps through 0.5 to 1.5 A and never gives the same pair twice running.
    private nonisolated static func amps(_ index: Int) -> Double { 0.5 + Double(index % 11) * 0.1 }

    /// Ticks behind a path of `milliohms` on a supply that holds `supply` volts.
    private mutating func feed(_ ticks: Int, from first: Int = 0, milliohms: Double = 200, supply: Double = 9,
                               adapter: [String: Any] = Charger.usbC20W, amps: (Int) -> Double = { Self.amps($0) }) {
        for index in first..<(first + ticks) {
            let amps = amps(index)
            meter.add(Tick(seconds: Double(index), input: .init(supply - amps * milliohms / 1000, amps), adapter: adapter).snapshot)
        }
    }

    @Test("Five ticks to settle, 24 to measure, and the slope is the resistance")
    mutating func findsSlope() {
        feed(28)
        #expect(meter.estimate == nil)
        feed(1, from: 28)
        #expect(near(meter.estimate?.milliohms, 200, within: 1e-6))
        #expect(meter.estimate?.sampleCount == 24)
        #expect(near(meter.estimate?.currentSpread, 1))
        #expect(near(meter.estimate?.fitQuality, 1, within: 1e-6))
    }

    @Test("The supply's own voltage does not matter")
    mutating func ignoresSetpoint() {
        feed(40, milliohms: 85, supply: 8.73)
        #expect(near(meter.estimate?.milliohms, 85, within: 1e-6))
    }

    @Test("The same pair read twice is one sample")
    mutating func skipsRepeats() {
        // Each reading seen twice, so the 24th comes with the 51st tick and not the 29th.
        feed(50) { 0.5 + Double($0 / 2 % 11) * 0.1 }
        #expect(meter.estimate == nil)
        feed(1, from: 50) { 0.5 + Double($0 / 2 % 11) * 0.1 }
        #expect(meter.estimate?.sampleCount == 24)
    }

    @Test("Without enough movement in the current there is no answer")
    mutating func needsSpread() {
        feed(300) { 1 + Double($0 % 10) * 0.02 }
        #expect(meter.estimate == nil)
    }

    @Test("Below 0.15 A nothing is counted")
    mutating func needsCurrent() {
        feed(300) { 0.05 + Double($0 % 9) * 0.01 }
        #expect(meter.estimate == nil)
    }

    @Test("A voltage that rises with the current is not a resistance")
    mutating func refusesRisingVoltage() {
        feed(60, milliohms: -200)
        #expect(meter.estimate == nil)
    }

    @Test("A new contract starts a new fit")
    mutating func restartsOnContract() {
        feed(40)
        #expect(meter.estimate != nil)
        let fifteen: [String: Any] = Charger.usbC20W.merging(["Voltage": 15000, "Current": 1330]) { $1 }
        feed(1, from: 40, supply: 15, adapter: fifteen)
        #expect(meter.estimate == nil)
        feed(27, from: 41, milliohms: 150, supply: 15, adapter: fifteen)
        #expect(meter.estimate == nil)
        feed(1, from: 68, milliohms: 150, supply: 15, adapter: fifteen)
        #expect(near(meter.estimate?.milliohms, 150, within: 1e-6))
    }

    @Test("A tick that cannot be measured keeps the estimate and starts a clean fit")
    mutating func survivesPartialTick() {
        feed(40)
        let before = meter.estimate
        // More into the cell than the port accounts for: the current is not all of it.
        let partial = Tick(seconds: 40, input: .init(8.9, 0.72), cell: .init(4.2, 3.95), adapter: Charger.usbC20W).snapshot
        #expect(partial.partialInputWatts != nil)
        meter.add(partial)
        #expect(meter.estimate == before)
        feed(28, from: 41, milliohms: 300)
        #expect(meter.estimate == before)
        feed(1, from: 69, milliohms: 300)
        #expect(near(meter.estimate?.milliohms, 300, within: 1e-6))
        #expect(meter.estimate?.sampleCount == 24)
    }

    @Test("An estimate does not outlive its cable")
    mutating func forgetsOnUnplug() {
        feed(40)
        meter.add(Tick(seconds: 40, connected: false).snapshot)
        #expect(meter.estimate == nil)
    }

    @Test("A wireless pad does not inherit it, even when the unplug was never seen")
    mutating func forgetsOnWireless() {
        for pad in [Tick(seconds: 4000, coilVolts: 12), Tick(seconds: 4000, adapter: Charger.pad)] {
            meter = PathResistanceMeter()
            feed(40)
            #expect(meter.estimate != nil)
            meter.add(pad.snapshot)
            #expect(meter.estimate == nil)
        }
    }

    @Test("Nor does another charger on the same contract")
    mutating func forgetsOnAnotherCharger() {
        feed(40)
        let other = Charger.usbC20W.merging(["SerialString": "C4H000000099"]) { $1 }
        // On its first tick it cannot be measured, so nothing else would clear the estimate.
        meter.add(Tick(seconds: 4000, input: .init(8.9, 0.72), cell: .init(4.2, 3.95), adapter: other).snapshot)
        #expect(meter.estimate == nil)
    }

    @Test("Heat in the path goes with the square of the current")
    func costsPath() {
        #expect(near(PathResistanceEstimate.lossWatts(milliohms: 200, at: 2), 0.8))
        #expect(near(PathResistanceEstimate.lossWatts(milliohms: 200, at: 1), 0.2))
    }
}
