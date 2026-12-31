import SwiftUI

/// Used wherever a probe legitimately has nothing to report, or a reading needs a caution
/// beside it.
struct EmptyNote: View {
    let text: LocalizedStringResource
    var systemImage: String = "info.circle"

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.mwMuted)
                .accessibilityHidden(true)
            Text(text).mwNote(.footnote)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
