import Foundation
import Testing

@Suite("Noticing a charger come and go")
struct PlugWatchTests {
    private var watch = PlugWatch()

    private func date(_ seconds: TimeInterval) -> Date { Tick.start.addingTimeInterval(seconds) }
    private mutating func add(_ seconds: TimeInterval, _ isConnected: Bool) -> Bool {
        watch.add(isConnected: isConnected, at: date(seconds))
    }

    @Test("The first look has nothing to compare with")
    mutating func firstLook() {
        #expect(!add(0, true))
        #expect(!add(1, true))
        #expect(watch.changedAt == nil)
    }

    @Test("A change is dated from the last look before it")
    mutating func datesChange() {
        _ = add(0, false)
        #expect(add(1, true))
        #expect(!add(2, true))
        #expect(watch.changedAt == date(0))
    }

    @Test("Unplugged while suspended, a reading taken before the app woke still counts")
    mutating func datesLateChange() {
        _ = add(0, true)
        #expect(add(3600, false))
        #expect(watch.changedAt == date(0))
    }

    @Test("A clock set back does not leave a change in the future")
    mutating func survivesClockSetBack() {
        _ = add(0, false)
        _ = add(1, true)
        #expect(!add(-3600, true))
        #expect(watch.changedAt == nil)
        // Nor does one set back across the change itself.
        #expect(add(-7200, false))
        #expect(watch.changedAt == date(-7200))
    }
}
