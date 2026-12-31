import Foundation

/// Hides what identifies a device in the text Raw data copies.
///
/// A dump is made to be pasted into a public issue, and the registry carries the
/// battery's own serial (`Serial`) and the charger's (`SerialString`). The charger's is
/// one level down, in `AdapterDetails` and in the array `AppleRawAdapterDetails`, so
/// this walks into dictionaries and arrays rather than looking at the top level only.
/// `ManufacturerData` is hidden with them: it is an opaque blob, and what is in it has
/// not been worked out. So are the identifiers an accessory would carry, which today's
/// iOS returns none of; the probes for them are kept for the day one does.
///
/// The key stays and its value reads `<hidden>`, so a dump still says that the key was
/// there. Only the copied text goes through this; the page itself shows every value
/// unedited, to the person holding the phone.
nonisolated enum RawDataPrivacy {
    static let hidden = "<hidden>"

    /// Whole keys, lowercased.
    private static let identifyingKeys: Set<String> = [
        "manufacturerdata", "ioaccessorydigitalid", "macaddress", "mac address",
        "identifier", "accessoryidentifier", "matchidentifier",
    ]
    /// Words anywhere in a key. Words and not fragments: "uid" is also in "Liquid", and
    /// the liquid-detection nodes are among the ones being probed.
    private static let identifyingWords: Set<String> = ["uid", "udid", "uuid", "ppid"]

    static func isIdentifying(_ key: String) -> Bool {
        let lowercased = key.lowercased()
        return lowercased.contains("serial") || identifyingKeys.contains(lowercased)
            || !identifyingWords.isDisjoint(with: SensorCatalog.words(in: key))
    }

    /// `value` as the dump writes it, with anything identifying under `key` hidden.
    static func text(_ value: Any, for key: String) -> String {
        String(describing: redacted(value, for: key))
    }

    static func redacted(_ value: Any, for key: String) -> Any {
        if isIdentifying(key) { return hidden }
        if let dictionary = value as? [String: Any] {
            return Dictionary(uniqueKeysWithValues: dictionary.map { ($0, redacted($1, for: $0)) })
        }
        if let array = value as? [Any] {
            return array.map { redacted($0, for: key) }
        }
        return value
    }
}

/// A value read by a probe, as text twice over: as it came, for the page, and with
/// anything identifying hidden, for the dump. Made while the value still has its
/// structure, because once it is a string nothing can look inside it.
nonisolated struct ProbedValue: Hashable, Sendable {
    let shown: String
    let shareable: String

    /// `isPersonal` hides a value that identifies someone whatever its key is called.
    init(_ value: Any, for key: String, isPersonal: Bool = false,
         describe: (Any) -> String = { String(describing: $0) }) {
        shown = describe(value)
        shareable = isPersonal ? RawDataPrivacy.hidden : describe(RawDataPrivacy.redacted(value, for: key))
    }
}
