import SwiftUI

/// A titled panel. Everything on every screen sits in one of these.
struct Panel<Content: View>: View {
    var title: LocalizedStringResource?
    var systemImage: String?
    /// Either translated copy — `Text("…")` — or a measured value that must never
    /// be looked up in the string catalog — `Text(verbatim:)`. Panels carry both:
    /// "12 sensors" is copy, an `iPhone17,2` or a `4.8 W` reading is not. Keeping
    /// this a `Text` puts that choice at the call site, where it is knowable.
    var trailing: Text?
    /// Outlines the panel, for one that wants to be noticed.
    var accent: Color?
    @ViewBuilder var content: () -> Content

    init(_ title: LocalizedStringResource? = nil,
         systemImage: String? = nil,
         trailing: Text? = nil,
         accent: Color? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.trailing = trailing
        self.accent = accent
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if title != nil || trailing != nil {
                HStack(spacing: 6) {
                    if let systemImage {
                        Image(systemName: systemImage)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.mwMuted)
                    }
                    if let title {
                        Text(title).mwCaption()
                    }
                    Spacer(minLength: 8)
                    if let trailing {
                        trailing
                            .mwMono(size: 11)
                            .foregroundStyle(Color.mwMuted)
                    }
                }
            }
            content()
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(Color.mwCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(accent?.opacity(0.42) ?? .mwCardStroke, lineWidth: 1)
        )
    }
}
