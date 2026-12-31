import SwiftUI

/// A horizontal bar filled to a fraction. A nil fraction is a reading that is missing and
/// draws the empty track, never a sliver of colour that would read as zero.
struct CapsuleBar: View {
    /// 0…1
    let fraction: Double?
    let tint: Color
    var height: CGFloat = 5
    /// A soft light under the fill, for something that is charging.
    var glows = false

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.mwMuted.opacity(0.15))
                if let fraction {
                    Capsule()
                        .fill(Theme.gradient(tint))
                        // Never narrower than it is tall, or a low value stops being a capsule.
                        .frame(width: max(height, geometry.size.width * min(max(fraction, 0), 1)))
                        .shadow(color: glows ? tint.opacity(0.5) : .clear, radius: 5)
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
