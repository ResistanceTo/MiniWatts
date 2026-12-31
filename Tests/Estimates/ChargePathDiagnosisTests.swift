import Foundation
import Testing

@Suite("Why the draw is low")
struct ChargePathDiagnosisTests {
    /// An iPhone 17 through a poor cable: 15 % down and a third of the current.
    private func sagging(percent: Int = 65) -> Tick {
        Tick(percent: percent, input: .init(4.23, 0.95), cell: .init(4, 0.6), adapter: Charger.fiveVolts)
    }

    private func cause(_ snapshot: PowerSnapshot, isThrottling: Bool = false) -> ChargePathDiagnosis.Cause? {
        ChargePathDiagnosis(snapshot, isThrottling: isThrottling, fit: nil).cause
    }

    @Test("A voltage that gave way is the cause when nothing else explains the draw")
    func blamesPathLast() {
        let diagnosis = ChargePathDiagnosis(sagging().snapshot, isThrottling: false, fit: nil)
        #expect(diagnosis.cause == .sagging)
        #expect(diagnosis.isSagging)
    }

    @Test("Heat, a hold and a nearly full battery each explain it first")
    func prefersInnocentCauses() {
        #expect(cause(sagging().snapshot, isThrottling: true) == .throttling)
        var held = sagging().snapshot
        held.holdState = .held
        #expect(cause(held) == .hold)
        #expect(cause(held, isThrottling: true) == .throttling)
        #expect(cause(sagging(percent: 81).snapshot) == .taper)
        #expect(cause(sagging(percent: 80).snapshot) == .sagging)
        #expect(!ChargePathDiagnosis(sagging(percent: 81).snapshot, isThrottling: false, fit: nil).isSagging)
    }

    @Test("A low draw at a steady voltage has no explanation here")
    func admitsUnexplained() {
        #expect(cause(Tick(percent: 65, input: .init(4.95, 0.95), adapter: Charger.fiveVolts).snapshot) == .unexplained)
    }

    @Test("A wireless pad is its own explanation")
    func explainsWireless() {
        let pad = Tick(coilVolts: 12, adapter: ["Description": "mpp chg", "IsWireless": 1, "Watts": 25],
                       registry: ["UpdateTime": Int(Tick.start.timeIntervalSince1970),
                                  "PowerTelemetryData": ["SystemPowerIn": 9000, "BatteryPower": 6000]],
                       isPaired: true).snapshot
        #expect(pad.inputWatts == 9)
        #expect(cause(pad) == .wireless)
    }

    @Test("A draw near the rating, or one that cannot be measured, needs none")
    func staysSilent() {
        // Not even with the system throttling: there is nothing to explain.
        #expect(cause(Tick(input: .init(9, 1.7), adapter: Charger.usbC20W).snapshot, isThrottling: true) == nil)
        #expect(cause(Tick(adapter: Charger.usbC20W).snapshot, isThrottling: true) == nil)
        #expect(cause(Tick().snapshot, isThrottling: true) == nil)
    }

    @Test("The fit is a better resistance than a single sample")
    func prefersFit() {
        let fit = PathResistanceEstimate(milliohms: 240, sampleCount: 60, currentSpread: 0.8, fitQuality: 0.97)
        #expect(ChargePathDiagnosis(sagging().snapshot, isThrottling: false, fit: fit).resistance == .init(milliohms: 240, fit: fit))
        let single = ChargePathDiagnosis(sagging().snapshot, isThrottling: false, fit: nil).resistance
        #expect(near(single?.milliohms, 810.526, within: 0.001))
        #expect(single?.fit == nil)
        #expect(ChargePathDiagnosis(Tick().snapshot, isThrottling: false, fit: nil).resistance == nil)
    }
}

@Suite("Whether the input reads short")
struct InputShortfallTests {
    private func check(ratio: Double) throws -> LevelRateCheck {
        try #require(LevelRateCheck(levelWatts: ratio * 10, percentRise: 5, span: 300, cellWattHours: 10 * 300 / 3600,
                                    watched: 300, packWattHours: 21.75))
    }

    @Test("The level's answer decides, one way or the other")
    func followsCheck() throws {
        let short = try check(ratio: 2), agreeing = try check(ratio: 1)
        #expect(InputShortfall(Tick().snapshot, check: short) == .confirmed(short))
        #expect(InputShortfall(Tick().snapshot, check: agreeing) == .ruledOut(agreeing))
        #expect(InputShortfall(Tick().snapshot, check: short)?.isWarning == true)
        #expect(InputShortfall(Tick().snapshot, check: agreeing)?.isWarning == false)
    }

    @Test("An answer that says neither warns only where the half reading can happen")
    func staysUndecided() throws {
        let between = try check(ratio: 1.45)
        #expect(InputShortfall(Tick().snapshot, check: between) == .undecided(between, isPossible: false))
        #expect(InputShortfall.undecided(between, isPossible: false).isWarning == false)
        #expect(InputShortfall.undecided(between, isPossible: true).isWarning)
        #expect(InputShortfall.possible.isWarning)
    }

    @Test("Without a check a phone that reads its whole input has nothing to say")
    func staysSilent() {
        #expect(InputShortfall(Tick().snapshot, check: nil) == nil)
    }
}
