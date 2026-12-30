import Foundation

/// Hides serial numbers in the text Raw data copies.
///
/// A dump is made to be pasted into a public issue, and the registry carries the
/// battery's own serial (`Serial`) and the charger's (`SerialString`). The charger's is
/// one level down, in `AdapterDetails` and in the array `AppleRawAdapterDetails`, so
/// this walks into dictionaries and arrays rather than looking at the top level only.
/// `ManufacturerData` is hidden with them: it is an opaque blob, and what is in it has
/// not been worked out.
///
/// The key stays and its value reads `<hidden>`, so a dump still says that the key was
/// there. Only the copied text goes through this; the page itself shows every value
/// unedited, to the person holding the phone.
nonisolated enum RawDataPrivacy {
    static let hidden = "<hidden>"

    static func isIdentifying(_ key: String) -> Bool {
        let key = key.lowercased()
        return key.contains("serial") || key == "manufacturerdata"
    }

    /// `value` as the dump writes it, with anything identifying under `key` hidden.
    static func text(_ value: Any, for key: String) -> String {
        String(describing: redacted(value, for: key))
    }

    private static func redacted(_ value: Any, for key: String) -> Any {
        if isIdentifying(key) { return hidden }
        if let dictionary = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (key, value) in dictionary { result[key] = redacted(value, for: key) }
            return result
        }
        if let array = value as? [Any] {
            return array.map { redacted($0, for: key) }
        }
        return value
    }
}
