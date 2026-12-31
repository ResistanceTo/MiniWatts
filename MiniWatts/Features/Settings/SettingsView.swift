import SwiftUI

/// The settings sheet. One panel to a file; each binds to `AppSettings`, or asks the
/// monitor, for itself.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                Backdrop(glow: .mwAccent, glowIntensity: 0.6)
                PanelScroll(layout: .single) {
                    RecordingPanel()
                    UnitsPanel()
                    GlancesPanel()
                    FloatingMeterPanel()
                    BatteryEnergyPanel()
                    PairingPanel()
                    DeviceInfoPanel()
                    AboutPanel()
                    RawDataLink()
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }.tint(.mwAccent)
                }
            }
        }
    }
}

/// In the distributed ipa too, not just Debug builds. It used to be `#if DEBUG`
/// on the grounds that a raw dump is a development tool — but the probes it runs
/// answer questions that can only be answered on hardware this project does not
/// have, and every one of those answers has arrived as a dump pasted by someone
/// running the release build. Kept at the bottom of Settings, behind a link that
/// says what it is, so nobody meets it by accident.
private struct RawDataLink: View {
    var body: some View {
        NavigationLink {
            RawDataView()
        } label: {
            Panel {
                HStack(spacing: 10) {
                    Image(systemName: "ladybug")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.mwMuted)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Raw data")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("Every value the probes returned, unedited.")
                            .font(.caption)
                            .foregroundStyle(Color.mwMuted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.mwMuted)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
    }
}
