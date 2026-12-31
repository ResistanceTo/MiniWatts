import SwiftUI

/// The readings that were on the temperature page and are not temperatures, each with the
/// reason. As the model words it, in English and Celsius: it is the text of the raw dump.
struct ExcludedTemperatures: View {
    let exclusions: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(exclusions, id: \.self) { exclusion in
                Text(verbatim: exclusion)
                    .mwMono(size: 11)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
