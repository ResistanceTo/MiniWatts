import SwiftUI

struct AboutPanel: View {
    var body: some View {
        Panel("About", systemImage: "info.circle") {
            VStack(alignment: .leading, spacing: 10) {
                // Asked for in #27: there was no way to tell from inside the app which
                // release was installed, and so whether a newer one was worth fetching.
                DetailRow(label: "Version", value: AppInfo.version)
                HStack(spacing: 10) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.mwAccent)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Free and open source")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Apache 2.0 licence. The whole app, widget included, is on GitHub.")
                            .mwNote()
                    }
                }
                repositoryLink
                    .padding(.bottom, 4)
                Text("MiniWatts reads the phone's own power management sensors through private frameworks — IOKit, IOHIDEventSystemClient and BatteryCenter. Nothing leaves the device and nothing is written outside the app's own container.")
                    .mwNote()
                Text("Those APIs are private, so this build is for sideloading only: it cannot pass App Store review, and any iOS update may change or remove what it reads.")
                    .mwNote()
                Text("Sensor names, scales and even which sensors exist differ from model to model, and nothing about them is documented. This build was written and checked on an iPhone Air (iPhone18,4). On another model a reading can be missing, or belong to something other than its name suggests. Values that are impossible are hidden rather than shown, but a wrong value that happens to look reasonable cannot be caught that way — so treat anything surprising as suspect, and please report it with your model identifier.")
                    .mwNote()
            }
        }
    }

    private var repositoryLink: some View {
        Link(destination: AppInfo.repository) {
            HStack(spacing: 8) {
                Text(verbatim: (AppInfo.repository.host() ?? "") + AppInfo.repository.path())
                    .mwMono(size: 12, weight: .medium)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.mwAccent)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
                    .fill(Color.mwAccent.opacity(0.1))
            )
        }
    }
}
