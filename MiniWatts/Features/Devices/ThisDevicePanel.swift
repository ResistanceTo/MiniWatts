import SwiftUI

/// The device MiniWatts is running on, beside its accessories.
struct ThisDevicePanel: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let snapshot = monitor.snapshot
        // An iPad was shown with an iPhone's glyph (#13).
        let symbol = DeviceForm.current.symbolName
        Panel("This device", systemImage: symbol, trailing: Text(verbatim: monitor.deviceModelIdentifier)) {
            VStack(spacing: 12) {
                HStack(alignment: .center, spacing: 14) {
                    Image(systemName: symbol)
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(Color.mwAccent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snapshot.statusText)
                            .font(.system(size: 14, weight: .semibold))
                        Text(snapshot.externalConnected ? "\(Formatting.watts(snapshot.inputWatts)) W in" : "on battery")
                            .mwMono(size: 11)
                            .foregroundStyle(Color.mwMuted)
                    }
                    Spacer()
                    LevelReadout(percent: snapshot.percent, size: 30)
                }
                CapsuleBar(fraction: snapshot.percent.map { Double($0) / 100 }, tint: .mwLevel(snapshot.percent),
                           height: 7, glows: snapshot.isCharging)
            }
        }
    }
}
