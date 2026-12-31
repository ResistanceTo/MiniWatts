import Foundation
import Testing

@Suite("Charge sessions")
struct ChargeSessionTests {
    @Test("A session is worth keeping when the level rose or either side measured energy", arguments: [
        (0, 0.0, 0.0, false), (1, 0, 0, true), (-3, 0, 0, false), (0, 0.0011, 0, true), (0, 0.001, 0, false),
        // A top-up on a wireless pad, with a level that moves in fives.
        (0, 0, 0.051, true), (0, 0, 0.05, false),
    ] as [(Int, Double, Double, Bool)])
    func judgesWorth(gained: Int, input: Double, battery: Double, expected: Bool) {
        var session = ChargeSession(start: Tick.start, percent: 50, isWireless: false)
        session.endPercent = 50 + gained
        session.totals.inputWattHours = input
        session.totals.batteryWattHours = battery
        #expect(session.isWorthKeeping == expected)
    }

    @Test("A session left open is closed at its last sample, and a closed one is left alone")
    func closesOpenSession() {
        #expect(ChargeSession.open(lasting: 615).closedAtLastSample().duration == 615)
        #expect(ChargeSession(start: Tick.start, percent: 50, isWireless: false).closedAtLastSample().duration == 0)
        let finished = ChargeSession.finished()
        #expect(finished.closedAtLastSample() == finished)
    }

    @Test("Of two fits of one path the better supported is kept, whichever came first")
    func keepsBetterFit() {
        func fit(_ milliohms: Double, _ samples: Int) -> PathResistanceEstimate {
            PathResistanceEstimate(milliohms: milliohms, sampleCount: samples, currentSpread: 1, fitQuality: 1)
        }
        var session = ChargeSession.finished()
        session.recordPathFit(fit(200, 1000))
        session.recordPathFit(fit(900, 24))
        session.recordPathFit(nil)
        #expect(session.pathMilliohms == 200 && session.pathSamples == 1000)
        session.recordPathFit(fit(210, 1000))
        #expect(session.pathMilliohms == 210)
    }

    @Test("A peak of a side that was never measured is no peak")
    func hidesUnmeasuredPeaks() {
        var session = ChargeSession.finished()
        #expect(session.measuredPeakInputWatts == nil && session.measuredPeakBatteryWatts == nil)
        session.peakInputWatts = 18
        session.peakBatteryWatts = 12
        session.totals.inputWattHours = 5
        session.totals.batteryMeasuredSeconds = 100
        #expect(session.measuredPeakInputWatts == 18 && session.measuredPeakBatteryWatts == 12)
    }

    @Test("Time under throttling is a share of the session and never more than all of it")
    func sharesThrottling() {
        var session = ChargeSession.finished(lasting: 1000)
        session.throttledSeconds = 250
        #expect(session.throttledFraction == 0.25)
        session.throttledSeconds = 5000
        #expect(session.throttledFraction == 1)
    }
}

/// What is on people's phones already.
@Suite("Session files from earlier versions")
struct SessionFileTests {
    private func decode(_ json: String) throws -> ChargeSession { try JSONDecoder().decode(ChargeSession.self, from: Data(json.utf8)) }

    /// 1.4 wrote no per-rail coverage, and a reading it did not have as 0.
    private func before15(input: Double, peak: Double, sample: Double) -> String {
        """
        {"id":"6B29FC40-CA47-1067-B31D-00DD010662DA","start":760000000,"end":760003600,"startPercent":20,"endPercent":55,
         "totals":{"inputWattHours":\(input),"batteryWattHours":8,"batteryMilliAmpHours":1900,"integratedSeconds":3000},
         "samples":[{"offset":0,"inputWatts":\(sample),"batteryWatts":10,"percent":20,"batteryTemperature":30.5,"hottestTemperature":38,"throttled":false},
                    {"offset":5,"inputWatts":0,"batteryWatts":10,"percent":20,"throttled":true}],
         "peakInputWatts":\(peak),"peakBatteryWatts":15.1,"adapterName":"20W USB-C Power Adapter","adapterRatedWatts":20,
         "isWireless":false,"throttledSeconds":12}
        """
    }

    @Test("Before 1.5 both rails were integrated together, so the totals are the pair")
    func decodesBefore15() throws {
        let session = try decode(before15(input: 10, peak: 18.5, sample: 18.5))
        #expect(session.duration == 3600)
        #expect(session.samples.count == 2)
        #expect(session.totals.inputMeasuredSeconds == 3000)
        #expect(session.totals.batteryMeasuredSeconds == 3000)
        #expect(session.totals.batteryCurrentMeasuredSeconds == 3000)
        #expect(session.totals.chargePathEfficiencyPercent == 80)
        #expect(session.totals.unaccountedWattHours == 2)
        #expect(session.pathMilliohms == nil)
        #expect(session.measuredPeakInputWatts == 18.5)
    }

    @Test("A wireless charge from before 1.5 has an input of 0 that means not measured")
    func decodesWirelessBefore15() throws {
        let session = try decode(before15(input: 0, peak: 0, sample: 0))
        #expect(session.totals.measuredInputWattHours == nil)
        #expect(session.totals.inputMeasuredSeconds == 0)
        #expect(session.totals.averageInputWatts == nil)
        #expect(session.totals.chargePathEfficiencyPercent == nil)
        #expect(session.totals.measuredBatteryWattHours == 8)
        #expect(session.measuredPeakInputWatts == nil)
        #expect(!Sparkline(session).isInput)
    }

    @Test("A charge written by 1.9 comes back field for field")
    func decodes19() throws {
        let session = try decode("""
        {"id":"6B29FC40-CA47-1067-B31D-00DD010662DA","start":820000000,"end":820003600,"startPercent":20,"endPercent":55,
         "totals":{"inputWattHours":10,"batteryWattHours":8,"batteryMilliAmpHours":1900,"integratedSeconds":3000,"inputMeasuredSeconds":2500,
                   "batteryMeasuredSeconds":2900,"batteryCurrentMeasuredSeconds":2950,"pairedInputWattHours":9,"pairedBatteryWattHours":7.2},
         "samples":[{"offset":0,"percent":20,"throttled":false},
                    {"offset":5,"inputWatts":18.5,"batteryWatts":14,"percent":20,"batteryTemperature":30.5,"hottestTemperature":38,"throttled":true}],
         "peakInputWatts":18.5,"peakBatteryWatts":15.1,"peakBatteryTemperature":33.2,"adapterName":"20W USB-C Power Adapter",
         "adapterRatedWatts":20,"isWireless":false,"throttledSeconds":12,"pathMilliohms":212.5,"pathSamples":640}
        """)
        #expect(session.start == Date(timeIntervalSinceReferenceDate: 820_000_000))
        #expect(session.samples.first?.inputWatts == nil)
        #expect(session.totals.inputMeasuredSeconds == 2500)
        #expect(session.totals.batteryMeasuredSeconds == 2900)
        #expect(session.totals.batteryCurrentMeasuredSeconds == 2950)
        #expect(session.totals.chargePathEfficiencyPercent == 80)
        #expect(session.peakBatteryTemperature == 33.2)
        #expect(session.pathMilliohms == 212.5 && session.pathSamples == 640)
        // And it is written the way it was read.
        #expect(try JSONDecoder().decode(ChargeSession.self, from: JSONEncoder().encode(session)) == session)
    }
}
