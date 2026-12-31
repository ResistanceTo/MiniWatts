import SwiftUI

/// One line of Raw data: a name exactly as the system gives it, and what it returned.
struct RawRow: Identifiable, Hashable {
    let name: String
    let value: String
    var id: String { name }

    /// Case-insensitive substring match against the name and the value. The lists here run
    /// to seventy-odd sensors and dictionaries of fifty keys, which is not something to
    /// read top to bottom looking for one rail.
    func matches(_ query: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query) || value.localizedCaseInsensitiveContains(query)
    }
}

extension [RawRow] {
    init(_ properties: RawProperties) {
        self = properties.sortedKeys.map { RawRow(name: $0, value: String(describing: properties[$0] ?? "")) }
    }

    /// As shown, identifiers included: this is the page, not the copied text.
    init(_ values: [String: ProbedValue]) {
        self = values.sorted { $0.key < $1.key }.map { RawRow(name: $0.key, value: $0.value.shown) }
    }

    func matching(_ query: String) -> [RawRow] {
        query.isEmpty ? self : filter { $0.matches(query) }
    }
}

/// The rows that match the search field.
struct RawRows: View {
    let rows: [RawRow]
    let query: String

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows.matching(query)) { row in
                DetailRow(rawLabel: row.name, value: row.value)
            }
        }
    }
}
