import Foundation
import Testing

@Suite("What sessions add up to")
struct SessionSummaryTests {
    private func session(input: Double, battery: Double, measured: Bool = true) -> ChargeSession {
        var session = ChargeSession.finished()
        session.totals.inputWattHours = input
        session.totals.batteryWattHours = battery
        session.totals.batteryMeasuredSeconds = measured ? 100 : 0
        if input > 0 {
            session.totals.pairedInputWattHours = input
            session.totals.pairedBatteryWattHours = battery
        }
        return session
    }

    @Test("The cell's share is of the energy, not the mean of the sessions' own shares")
    func weighsByEnergy() {
        // 50 % of a top-up and 90 % of a full charge are 88 %, not 70.
        let summary = SessionSummary([session(input: 1, battery: 0.5), session(input: 20, battery: 18)])
        #expect(near(summary.cellSharePercent, 88.095, within: 0.001))
        #expect(summary.count == 2)
        #expect(summary.deliveredWattHours == 21)
        #expect(summary.storedWattHours == 18.5)
    }

    @Test("A session without an input adds to what was stored and not to the share")
    func leavesOutUnmeasuredInput() {
        let summary = SessionSummary([session(input: 0, battery: 6), session(input: 10, battery: 8)])
        #expect(summary.deliveredWattHours == 10)
        #expect(summary.storedWattHours == 14)
        #expect(summary.cellSharePercent == 80)
    }

    @Test("A side nobody measured has no sum")
    func saysNothingWithoutMeasurements() {
        let summary = SessionSummary([session(input: 0, battery: 0, measured: false)])
        #expect(summary.count == 1)
        #expect(summary.deliveredWattHours == nil && summary.storedWattHours == nil && summary.cellSharePercent == nil)
        #expect(SessionSummary([]).count == 0)
    }
}
