import SwiftUI

/// One row of a list in which one is in force: the charger's profiles, the sessions on one
/// charger. Marked like a radio button, and tinted when it is the one.
struct SelectableRow<Content: View>: View {
    let isActive: Bool
    var inactiveSymbol = "circle"
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: isActive ? "largecircle.fill.circle" : inactiveSymbol)
                .font(.system(size: 13))
                .foregroundStyle(isActive ? Color.mwAccent : Color.mwMuted.opacity(0.5))
                .accessibilityHidden(true)
            content()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
                .fill(isActive ? Color.mwAccent.opacity(0.12) : Color.mwMuted.opacity(0.06))
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
