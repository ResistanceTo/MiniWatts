import SwiftUI

/// The charger's USB-PD menu, with the entry in use marked.
struct ProfilesPanel: View {
    let adapter: PowerAdapter

    var body: some View {
        let unreported = adapter.unreportedProfileIndices
        let count = adapter.profiles.count + unreported.count
        Panel("Advertised profiles", systemImage: "list.bullet.rectangle",
              trailing: count == 0 ? nil : Text(verbatim: Formatting.number(count))) {
            if count == 0 {
                EmptyNote(text: "This adapter published no PD profile menu. Legacy USB-A chargers and some wireless pads report only a single voltage and current.")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(adapter.profiles) { profile in
                        let isActive = profile.index == adapter.activeProfileIndex
                        ProfileRow(profile: profile, isActive: isActive, contract: isActive ? adapter.contract : nil)
                    }
                    if adapter.profiles.contains(where: \.isAdjustable) {
                        Text("iOS lists the AVS profile like a fixed one, by its highest voltage alone. USB PD puts adjustable supplies after the fixed ones and never offers the same fixed voltage twice, so its place in the list is what gives it away. The bottom of the range is the standard's figure.")
                            .mwNote()
                            .padding(.top, 2)
                    }
                    ForEach(unreported, id: \.self) { index in
                        UnreportedProfileRow(isActive: index == adapter.activeProfileIndex)
                    }
                    if !unreported.isEmpty {
                        Text("iOS lists these with no voltage or current. A fixed profile always has both, and USB PD puts adjustable supplies — PPS, and AVS on newer chargers — after every fixed one, so that is most likely what they are. Which kind, and over what range, iOS does not say.")
                            .mwNote()
                            .padding(.top, 2)
                    }
                }
            }
        }
    }
}

private struct ProfileRow: View {
    let profile: PDProfile
    let isActive: Bool
    /// What was agreed on, when this is the active profile. Shown on an adjustable one,
    /// where it is not the figure in the menu.
    let contract: PDContract?

    var body: some View {
        SelectableRow(isActive: isActive) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text(verbatim: profile.label())
                        .mwMono(size: 13, weight: isActive ? .semibold : .regular)
                    Spacer()
                    Text(verbatim: Self.text(watts: profile.watts))
                        .mwReadout(size: 14, weight: .semibold)
                        .foregroundStyle(isActive ? Color.mwAccent : .mwMuted)
                }
                if profile.isAdjustable {
                    HStack(spacing: 6) {
                        Pill(text: Text(verbatim: profile.kind == .eprAVS ? "EPR AVS" : "SPR AVS"), tint: .mwAccent)
                        Pill.inferred
                    }
                    if let contract {
                        Text("Now at \(contract.label()) · \(Self.text(watts: contract.watts))")
                            .font(.caption)
                            .foregroundStyle(Color.mwAccent)
                    }
                }
            }
        }
    }

    /// Whole watts where they are whole: 15 V × 3.50 A is 52.5 W, not 52.
    private static func text(watts: Double) -> String {
        Formatting.quantity(watts, decimals: abs(watts - watts.rounded()) < 0.05 ? 0 : 1, "W")
    }
}

/// A menu entry iOS reports with no voltage or current. See `PDMenuEntry.isUnreported` for why
/// it reads as an adjustable supply, and why that is marked inferred.
private struct UnreportedProfileRow: View {
    let isActive: Bool

    var body: some View {
        SelectableRow(isActive: isActive, inactiveSymbol: "circle.dashed") {
            HStack(spacing: 10) {
                Text("Adjustable · range not reported")
                    .font(.system(size: 13, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? Color.primary : .mwMuted)
                Spacer(minLength: 6)
                Pill.inferred
            }
        }
    }
}
