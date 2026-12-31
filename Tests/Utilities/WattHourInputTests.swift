import Foundation
import Testing

@Suite("Pack energy as typed")
struct WattHourInputTests {
    private nonisolated static let regions = ["en_US", "de_DE", "fr_FR", "zh_CN"]

    @Test("One separator before one or two digits is a decimal separator in any region", arguments: regions)
    func readsEitherSeparator(region: String) {
        let locale = Locale(identifier: region)
        // "36.59" from a spec page became 3,659 in Germany, and was then cut to 100.
        #expect(WattHourInput.parse("36.59", locale: locale) == 36.59)
        #expect(WattHourInput.parse("36,59", locale: locale) == 36.59)
        #expect(WattHourInput.parse("19.7", locale: locale) == 19.7)
        #expect(WattHourInput.parse(" 15 ", locale: locale) == 15)
    }

    @Test("What is not a pack energy is nothing, so the stored value stays", arguments: regions)
    func refusesOtherText(region: String) {
        let locale = Locale(identifier: region)
        for text in ["", "abc", "0", "0.99", "101", "3659", "-20"] {
            #expect(WattHourInput.parse(text, locale: locale) == nil, "\(text)")
        }
    }

    @Test("A number is read whole or not at all", arguments: regions)
    func refusesHalfNumbers(region: String) {
        // Not as far as its second separator, which gives 1.23.
        #expect(WattHourInput.parse("1.234.567", locale: Locale(identifier: region)) == nil)
        #expect(WattHourInput.parse("1,234,567", locale: Locale(identifier: region)) == nil)
    }

    @Test("Three digits after the separator are the region's to read")
    func followsRegionForGroups() {
        #expect(WattHourInput.parse("21.751", locale: Locale(identifier: "en_US")) == 21.75)
        // In Germany that is twenty-one thousand.
        #expect(WattHourInput.parse("21.751", locale: Locale(identifier: "de_DE")) == nil)
        #expect(WattHourInput.parse("21,751", locale: Locale(identifier: "de_DE")) == 21.75)
        #expect(WattHourInput.parse("21,751", locale: Locale(identifier: "en_US")) == nil)
    }

    @Test("The field reads back what it wrote", arguments: regions, [1, 15, 21.75, 40.88, 100])
    func roundTrips(region: String, value: Double) {
        let locale = Locale(identifier: region)
        #expect(WattHourInput.parse(WattHourInput.text(value, locale: locale), locale: locale) == value)
    }

    @Test("It writes the region's own separator")
    func writesRegionSeparator() {
        #expect(WattHourInput.text(21.75, locale: Locale(identifier: "en_US")) == "21.75")
        #expect(WattHourInput.text(15, locale: Locale(identifier: "de_DE")) == "15,00")
    }
}
