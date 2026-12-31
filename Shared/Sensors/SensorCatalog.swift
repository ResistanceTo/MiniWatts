import Foundation
import os

/// Where in the phone a temperature sensor sits.
///
/// Sensor names differ between iPhone models, so nothing is matched exactly:
/// every name falls into a zone by keyword, and anything unrecognised lands in
/// `.other` and is still shown. A new phone model degrades to a longer "other"
/// list rather than to an empty screen.
nonisolated enum ThermalZone: String, CaseIterable, Identifiable {
    case battery
    case charger
    case wirelessCoil
    case soc
    case storage
    case radio
    case display
    case camera
    case surface
    case other

    var id: String { rawValue }

    /// Display order, hottest-interest first.
    var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

/// What a sensor's name says about it. Worked out once per name: see `SensorCatalog.traits`.
nonisolated struct SensorTraits: Sendable {
    let lowercasedName: String
    let zone: ThermalZone
    /// `PMU tcal` read exactly 51.8 °C in every sample taken from an iPhone 17,
    /// while each neighbouring die moved several degrees between those same
    /// samples — so it is a calibration constant, not a live temperature. It stays
    /// in the zone lists, where being flat is visible, but it is kept out of
    /// anything that ranks sensors by heat, which it would otherwise win forever.
    let isCalibrationConstant: Bool
    /// The rail number in a charge-IC die sensor's name: "0" in `Charger TQ0d`, "2"
    /// in the `Charger TQ2d` an iPad Pro reports. Nil for any other sensor.
    let chargeDieRail: String?

    init(name: String) {
        lowercasedName = name.lowercased()
        zone = SensorCatalog.zone(for: name)
        isCalibrationConstant = lowercasedName.contains("tcal")
        chargeDieRail = Self.chargeDieRail(in: lowercasedName)
    }

    private static func chargeDieRail(in name: String) -> String? {
        guard let prefix = name.range(of: "tq") else { return nil }
        let tail = name[prefix.upperBound...]
        let digits = tail.prefix(while: \.isNumber)
        let rest = tail.dropFirst(digits.count)
        guard !digits.isEmpty, rest.first == "d", !(rest.dropFirst().first?.isLetter ?? false) else { return nil }
        return String(digits)
    }
}

nonisolated enum SensorCatalog {
    private static let known = OSAllocatedUnfairLock<[String: SensorTraits]>(initialState: [:])

    /// The traits of each reading, in order.
    ///
    /// Kept by name for the life of the process. A phone has under a hundred names and
    /// they never change, while classifying one means lowercasing it and splitting it into
    /// words — which every snapshot did afresh for every sensor, once a second.
    static func traits(of readings: [SensorReading]) -> [SensorTraits] {
        known.withLock { known in
            readings.map { reading in
                if let traits = known[reading.name] { return traits }
                let traits = SensorTraits(name: reading.name)
                known[reading.name] = traits
                return traits
            }
        }
    }

    /// Sorts a sensor name into a zone by whole words rather than by substring.
    ///
    /// Substring matching was wrong in both directions: "surface" contains "rf"
    /// and would have been filed as a radio, while "cellular" contains "cell" and
    /// would have been filed as the battery. Names are split into words and a word
    /// has to start with the keyword, which keeps "tdie1" matching "tdie" without
    /// letting "surface" match "rf".
    ///
    /// Run-together names are split as well — see `words(in:)` — and the CPU
    /// clusters, the image processor and the power manager's die sensors count as
    /// the SoC. An iPad Pro M1 (#13) lists `pACC MTR Temp Sensor2`–`9`, `eACC MTR …`
    /// and `ISP MTR Temp Sensor5`, and an iPhone 11 (#14) `pACC Temp Sensor0`, which
    /// read up to 53 °C there: all of them sat under "Other sensors", and a CPU
    /// cluster at 53 °C was missing from the SoC zone's figure.
    static func zone(for name: String) -> ThermalZone {
        let words = Self.words(in: name)
        func has(_ keywords: String...) -> Bool {
            keywords.contains { keyword in words.contains { $0.hasPrefix(keyword) } }
        }
        // Order matters: the first zone that matches wins, so the specific names
        // are tested before the ones that would also match something generic.
        if has("modem", "baseband", "wifi", "antenna", "cellular", "nfc", "uwb", "bt", "radio") { return .radio }
        if has("cam") { return .camera }
        if has("wlc", "coil", "magsafe", "wireless", "qi") { return .wirelessCoil }
        if has("charger", "chg", "tcpm", "usb", "vbus") { return .charger }
        if has("battery", "batt", "gauge", "gas", "cell", "pack") { return .battery }
        if has("nand", "ssd", "flash", "nvme") { return .storage }
        if has("display", "lcd", "oled", "backlight") { return .display }
        if has("tdie", "tcal", "soc", "cpu", "gpu", "ane", "pmu", "die",
               "pacc", "eacc", "isp", "mtr", "pmgr", "amc", "odts") { return .soc }
        if has("skin", "chassis", "enclosure", "front", "back", "rear", "case") { return .surface }
        return .other
    }

    /// The lowercased words of a sensor name: each run of letters and digits, plus the
    /// words inside a run-together one.
    ///
    /// An iPhone 11 names sensors `FrontCameraDie`, `CGRearCam` and `BCMLBSkin`. As
    /// single words those matched nothing, or the wrong thing — `frontcameradie`
    /// starts with "front" and was filed as chassis. Split at each change of case they
    /// are front · camera · die, cg · rear · cam and bcmlb · skin. The whole word is
    /// kept too, so a name that matched before still matches: `pACC` stays `pacc` as
    /// well as becoming p · acc. A capital followed by a digit does not split, so
    /// `TQ0d` stays one word.
    static func words(in name: String) -> [String] {
        var words: [String] = []
        for token in name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            let characters = Array(token)
            var parts: [String] = []
            var current = ""
            for (index, character) in characters.enumerated() {
                if character.isUppercase, !current.isEmpty, index > 0 {
                    let previous = characters[index - 1]
                    let next = index + 1 < characters.count ? characters[index + 1] : nil
                    if previous.isLowercase || (previous.isUppercase && next?.isLowercase == true) {
                        parts.append(current)
                        current = ""
                    }
                }
                current.append(character)
            }
            if !current.isEmpty { parts.append(current) }
            words.append(token.lowercased())
            if parts.count > 1 { words.append(contentsOf: parts.map { $0.lowercased() }) }
        }
        return words
    }
}
