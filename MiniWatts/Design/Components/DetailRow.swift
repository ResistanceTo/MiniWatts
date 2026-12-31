import SwiftUI

/// Label on the left, value on the right, hidden entirely when there is no value.
///
/// The label is a `Text` for the same reason `Panel.trailing` is: a detail row shows
/// copy on the Adapter page ("Manufacturer") and a raw IOKit key on the Raw data page
/// (`AppleRawAdapterDetails`), and only one of those may reach the string catalog.
/// Which it is, is knowable at the call site and nowhere else — hence two initialisers
/// rather than one `String` that silently took the non-localising `Text` overload and
/// opted every label out of translation.
struct DetailRow: View {
    private let label: Text
    /// Always a measured or reported value — a serial number, a wattage, a
    /// timestamp — so never translated.
    let value: String?

    /// A translated label.
    init(label: LocalizedStringResource, value: String?) {
        self.label = Text(label)
        self.value = value
    }

    /// A hardware name or dictionary key, shown exactly as the system reported it.
    init(rawLabel: String, value: String?) {
        self.label = Text(verbatim: rawLabel)
        self.value = value
    }

    /// The transport a charge arrived over. Copy, but it is a *value* rather than a
    /// label, so it is resolved to a `String` here. Two separate `String(localized:)`
    /// calls rather than one wrapped around a ternary: the extractor reads literals
    /// at the call site, not through a branch.
    static func transportName(wireless: Bool) -> String {
        wireless ? String(localized: "Wireless") : String(localized: "USB-C")
    }

    /// Nested IOKit dictionaries arrive as long multi-line strings; those get their
    /// own left-aligned block instead of being crushed into the right column.
    private var isLong: Bool {
        guard let value else { return false }
        return value.count > 34 || value.contains("\n")
    }

    var body: some View {
        if let value, !value.isEmpty {
            Group {
                if isLong {
                    VStack(alignment: .leading, spacing: 3) {
                        label
                            .font(.system(size: 13))
                            .foregroundStyle(Color.mwMuted)
                        Text(verbatim: value)
                            .mwMono(size: 11)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(alignment: .firstTextBaseline) {
                        label
                            .font(.system(size: 13))
                            .foregroundStyle(Color.mwMuted)
                        Spacer(minLength: 12)
                        Text(verbatim: value)
                            .mwMono(size: 12)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.mwCardStroke).frame(height: 0.5)
            }
        }
    }
}
