import Foundation
import Testing

@Suite("Numbers as text")
struct FormattingTests {
    /// The tests run in whatever region the machine is set to.
    private let point = Locale.current.decimalSeparator ?? "."

    @Test("A missing value is a bare dash, without its unit")
    func writesDash() {
        #expect(Formatting.number(nil as Double?, decimals: 1) == "—")
        #expect(Formatting.number(nil as Int?) == "—")
        #expect(Formatting.quantity(nil, decimals: 1, "V") == "—")
        #expect(Formatting.watts(nil) == "—")
        #expect(Formatting.wattHours(nil) == "—")
        #expect(Formatting.percent(nil) == "—")
        #expect(TemperatureDisplayUnit.fahrenheit.number(nil) == "—")
    }

    @Test("A zero that was measured is a zero")
    func writesZero() {
        #expect(Formatting.watts(0) == "0\(point)00")
        #expect(Formatting.percent(0) == "0%")
    }

    @Test("Numbers use the region's separator and are never grouped")
    func writesNumbers() {
        #expect(Formatting.number(1234.56, decimals: 1) == "1234\(point)6")
        #expect(Formatting.number(5022) == "5022")
        #expect(Formatting.quantity(4.2, decimals: 2, "V") == "4\(point)20 V")
        #expect(Formatting.percent(88.095) == "88%")
    }

    @Test("Watts have two decimals under ten, energy three under one")
    func picksDecimals() {
        #expect(Formatting.watts(9.5) == "9\(point)50")
        #expect(Formatting.watts(-9.5) == "-9\(point)50")
        #expect(Formatting.watts(18.24) == "18\(point)2")
        #expect(Formatting.wattHours(0.1234) == "0\(point)123 Wh")
        #expect(Formatting.wattHours(12.345) == "12\(point)35 Wh" || Formatting.wattHours(12.345) == "12\(point)34 Wh")
    }

    @Test("Durations", arguments: [
        (38, "38s"), (59.6, "1m 00s"), (252, "4m 12s"), (3600, "1h 00m"), (3840, "1h 04m"), (3659, "1h 00m"), (0, "0s"),
        (-1, "—"), (.nan, "—"), (.infinity, "—"),
    ] as [(TimeInterval, String)])
    func writesDuration(seconds: TimeInterval, text: String) {
        #expect(Formatting.duration(seconds) == text)
    }

    @Test("A countdown is in whole minutes and never says none are left")
    func countsDown() {
        let minute = Formatting.countdown(60)
        #expect(Formatting.countdown(0) == minute)
        #expect(Formatting.countdown(29) == minute)
        #expect(Formatting.countdown(89) == minute)
        #expect(Formatting.countdown(91) == Formatting.countdown(120))
        #expect(Formatting.countdown(120) != minute)
        #expect(Formatting.countdown(98 * 60) == Duration.seconds(98 * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow)))
    }
}

@Suite("Temperature unit")
struct TemperatureDisplayTests {
    private let point = Locale.current.decimalSeparator ?? "."

    @Test("Celsius is what is measured, and is converted when written")
    func converts() {
        #expect(TemperatureDisplayUnit.celsius.value(fromCelsius: 100) == 100)
        #expect(TemperatureDisplayUnit.fahrenheit.value(fromCelsius: 100) == 212)
        #expect(TemperatureDisplayUnit.fahrenheit.value(fromCelsius: -40) == -40)
        #expect(TemperatureDisplayUnit.celsius.reading(36.44) == "36\(point)4 °C")
        #expect(TemperatureDisplayUnit.fahrenheit.reading(36.44) == "97\(point)6 °F")
        #expect(TemperatureDisplayUnit.fahrenheit.number(37, decimals: 0) == "99")
    }

    @Test("A choice is itself, and automatic is the region's")
    func resolves() {
        #expect(TemperatureUnitSetting.celsius.resolved == .celsius)
        #expect(TemperatureUnitSetting.fahrenheit.resolved == .fahrenheit)
        #expect(TemperatureUnitSetting.automatic.resolved == .regional)
    }

    @Test("The colour steps are the ones at 28, 34, 39 and 44 °C", arguments: [
        (-9, .cold), (27.9, .cold), (28, .cool), (33.9, .cool), (34, .warm), (38.9, .warm), (39, .hot), (43.9, .hot), (44, .veryHot), (97, .veryHot),
    ] as [(Double, TemperatureStep)])
    func stepsColours(celsius: Double, step: TemperatureStep) {
        #expect(TemperatureStep(celsius: celsius) == step)
    }

    @Test("Every step has a colour of its own in both appearances")
    func keepsColoursApart() {
        #expect(Set(TemperatureStep.allCases.map(\.colors.light)).count == TemperatureStep.allCases.count)
        #expect(Set(TemperatureStep.allCases.map(\.colors.dark)).count == TemperatureStep.allCases.count)
    }
}
