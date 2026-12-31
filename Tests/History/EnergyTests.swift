import Foundation
import Testing

@Suite("Integral over time")
struct TrapezoidIntegralTests {
    /// Adds `samples`, each at so many seconds.
    private func integral(_ samples: [(TimeInterval, Double?)]) -> TrapezoidIntegral {
        samples.reduce(into: TrapezoidIntegral()) { $0.add($1.1, at: Tick.start.addingTimeInterval($1.0)) }
    }

    @Test("A steady 3,600 W is a watt-hour a second")
    func integratesConstant() {
        let integral = integral((0...10).map { (Double($0), 3600) })
        #expect(near(integral.total, 10))
        #expect(integral.seconds == 10)
    }

    @Test("Between two readings the rate is taken as a straight line")
    func integratesRamp() {
        #expect(near(integral([(0, 0), (10, 7200)]).total, 10))
    }

    @Test("Ten seconds between two readings is still watching, eleven is not")
    func leavesOutGaps() {
        #expect(integral([(0, 10), (10, 10)]).seconds == 10)
        let gap = integral([(0, 10), (11, 10), (12, 10)])
        #expect(gap.seconds == 1)
        #expect(near(gap.total, 10 / 3600))
    }

    @Test("A missing reading is missing time, on both sides of it, and never a zero")
    func leavesOutMissing() {
        let integral = integral([(0, 3600), (1, 3600), (2, nil), (3, 3600), (4, 3600)])
        #expect(integral.seconds == 2)
        #expect(near(integral.total, 2))
    }

    @Test("A clock set back adds nothing and picks up from there")
    func survivesClockSetBack() {
        let integral = integral([(100, 3600), (101, 3600), (50, 3600), (51, 3600), (51, 3600)])
        #expect(integral.seconds == 2)
        #expect(near(integral.total, 2))
    }
}

@Suite("Energy of a charge")
struct EnergyAccumulatorTests {
    private var energy = EnergyAccumulator()

    @Test("Both rails are integrated, and the charge into the cell with them")
    mutating func integratesBothRails() {
        for seconds in 0...360 {
            energy.add(Tick(seconds: Double(seconds), input: .init(9, 2), cell: .init(4, 3)).snapshot)
        }
        let totals = energy.totals
        #expect(near(totals.inputWattHours, 1.8))
        #expect(near(totals.batteryWattHours, 1.2))
        #expect(near(totals.batteryMilliAmpHours, 300, within: 1e-6))
        #expect(totals.integratedSeconds == 360)
        #expect(near(totals.chargePathEfficiencyPercent, 1.2 / 1.8 * 100))
        #expect(near(totals.unaccountedWattHours, 0.6))
        #expect(near(totals.averageInputWatts, 18))
    }

    @Test("A gap of eleven seconds is left out of every total")
    mutating func leavesOutGap() {
        for seconds in [0, 1, 12, 13] { energy.add(Tick(seconds: Double(seconds), input: .init(9, 2), cell: .init(4, 3)).snapshot) }
        #expect(energy.totals.integratedSeconds == 2)
        #expect(energy.totals.inputMeasuredSeconds == 2)
        #expect(near(energy.totals.inputWattHours, 18 * 2 / 3600))
    }

    @Test("Efficiency compares the two rails over the stretch where both answered")
    mutating func pairsRails() {
        // The input rail drops out halfway.
        for seconds in 0...200 {
            energy.add(Tick(seconds: Double(seconds), input: seconds <= 100 ? .init(9, 2) : nil, cell: .init(4, 3)).snapshot)
        }
        let totals = energy.totals
        #expect(totals.inputMeasuredSeconds == 100)
        #expect(totals.batteryMeasuredSeconds == 200)
        #expect(totals.integratedSeconds == 200)
        #expect(near(totals.pairedInputWattHours, 0.5))
        #expect(near(totals.pairedBatteryWattHours, 12 * 100 / 3600))
        // The two full totals would have said 100 %.
        #expect(near(totals.chargePathEfficiencyPercent, 12 / 18 * 100))
    }

    @Test("A rail that never answered has no total, rather than a total of zero")
    mutating func saysNothingWithoutRail() {
        for seconds in 0...10 { energy.add(Tick(seconds: Double(seconds)).snapshot) }
        let totals = energy.totals
        #expect(totals.integratedSeconds == 10)
        #expect(totals.measuredInputWattHours == nil)
        #expect(totals.measuredBatteryWattHours == nil)
        #expect(totals.measuredBatteryMilliAmpHours == nil)
        #expect(totals.chargePathEfficiencyPercent == nil)
        #expect(totals.unaccountedWattHours == nil)
        #expect(totals.averageInputWatts == nil)
    }

    @Test("Current out of the cell counts as nothing going in")
    mutating func clampsDischarge() {
        for seconds in 0...10 { energy.add(Tick(seconds: Double(seconds), cell: .init(4, -1)).snapshot) }
        #expect(energy.totals.batteryWattHours == 0)
        #expect(energy.totals.measuredBatteryWattHours == 0)
    }
}
