import SwiftUI

/// A small status chip: charging state, thermal state, wireless badge.
struct Pill: View {
    /// Copy, or a formatted measurement. See `Panel.trailing`.
    let text: Text
    var systemImage: String?
    var tint: Color = .mwMuted

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).font(.system(size: 10, weight: .bold))
            }
            text
                .font(.system(size: 11, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            Capsule().fill(tint.opacity(0.14))
        )
        .overlay(
            Capsule().strokeBorder(tint.opacity(0.28), lineWidth: 0.5)
        )
    }
}

extension Pill {
    /// Marks a value the app worked out rather than read.
    static var inferred: Pill { Pill(text: Text("inferred"), systemImage: "questionmark.circle", tint: .mwLoss) }
    static var magSafe: Pill { Pill(text: Text("MagSafe"), systemImage: "wave.3.right", tint: .mwWireless) }
}
