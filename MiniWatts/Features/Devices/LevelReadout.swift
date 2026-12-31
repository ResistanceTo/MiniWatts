import SwiftUI

/// A battery level as a large number, for this device and for each accessory.
struct LevelReadout: View {
    let percent: Int?
    /// The accessory reports a coarse level, which the system's own widget marks the same way.
    var isApproximate = false
    let size: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            if isApproximate, percent != nil { sign("~") }
            Text(Formatting.number(percent))
                .mwReadout(size: size)
                .foregroundStyle(percent == nil ? Color.mwMuted : .primary)
            sign("%")
        }
        .accessibilityElement(children: .combine)
    }

    private func sign(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: size / 2, weight: .medium, design: .rounded))
            .foregroundStyle(Color.mwMuted)
    }
}
