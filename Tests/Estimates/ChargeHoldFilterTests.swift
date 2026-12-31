import Foundation
import Testing

@Suite("Hold state over time")
struct ChargeHoldFilterTests {
    private var filter = ChargeHoldFilter()

    /// Plugged in at 80 % and not charging, with `amps` into the cell.
    private func idle(_ seconds: TimeInterval, amps: Double?) -> PowerSnapshot {
        Tick(seconds: seconds, charging: false, percent: 80, cell: .init(4.1, amps)).snapshot
    }

    private func charging(_ seconds: TimeInterval) -> PowerSnapshot {
        Tick(seconds: seconds, percent: 80, cell: .init(4.1, 2)).snapshot
    }

    @Test("The first reading of a run is taken as it stands")
    mutating func adoptsFirst() {
        #expect(filter.settle(idle(0, amps: 0)) == .held)
    }

    @Test("A change has to last thirty seconds")
    mutating func waitsForChange() {
        #expect(filter.settle(charging(0)) == .notHeld)
        #expect(filter.settle(idle(1, amps: 0)) == .notHeld)
        #expect(filter.settle(idle(30, amps: 0)) == .notHeld)
        #expect(filter.settle(idle(31, amps: 0)) == .held)
    }

    @Test("Going back in between starts the wait again")
    mutating func restartsWait() {
        #expect(filter.settle(charging(0)) == .notHeld)
        #expect(filter.settle(idle(1, amps: 0)) == .notHeld)
        #expect(filter.settle(idle(20, amps: 1)) == .notHeld)
        #expect(filter.settle(idle(21, amps: 0)) == .notHeld)
        #expect(filter.settle(idle(50, amps: 0)) == .notHeld)
        #expect(filter.settle(idle(51, amps: 0)) == .held)
    }

    @Test("While the current sensor is silent the last known state stands")
    mutating func ridesOverMissingSensor() {
        #expect(filter.settle(idle(0, amps: 0)) == .held)
        #expect(filter.settle(idle(1, amps: nil)) == .held)
        #expect(filter.settle(idle(100, amps: nil)) == .held)
    }

    @Test("Unknown gives way to the first reading there is")
    mutating func leavesUnknown() {
        #expect(filter.settle(idle(0, amps: nil)) == .unknown)
        #expect(filter.settle(idle(1, amps: 0)) == .held)
    }

    @Test("Charging, unplugging and a full battery end a hold at once")
    mutating func endsAtOnce() {
        for (index, end) in [charging(1), Tick(seconds: 1, connected: false, percent: 80).snapshot,
                             Tick(seconds: 1, charging: false, percent: 100, cell: .init(4.1, 0)).snapshot].enumerated() {
            filter = ChargeHoldFilter()
            #expect(filter.settle(idle(0, amps: 0)) == .held)
            #expect(filter.settle(end) == .notHeld, "case \(index)")
        }
    }
}
