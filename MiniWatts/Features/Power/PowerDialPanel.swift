import SwiftUI

/// The dial, and the state of the charge in a row of pills under it.
struct PowerDialPanel: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let snapshot = monitor.snapshot
        // Worked out on every access, so read once.
        let headline = monitor.headline
        Panel {
            VStack(spacing: 14) {
                PowerRing(inputWatts: headline?.watts,
                          // Without an input figure the dial is already showing this one.
                          batteryWatts: snapshot.externalConnected && snapshot.inputWatts != nil ? snapshot.batteryWatts : nil,
                          fullScale: DashboardFigures.dialFullScale(snapshot),
                          caption: headline?.caption,
                          tint: monitor.powerTint)
                    .padding(.top, 4)
                StatusPills()
            }
        }
    }
}

private struct StatusPills: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let snapshot = monitor.snapshot
        let thermal = monitor.thermal
        FlowRow(spacing: 6) {
            Pill(text: Text(snapshot.statusText),
                 systemImage: snapshot.externalConnected ? "bolt.fill" : "battery.50",
                 tint: snapshot.externalConnected ? .mwAccent : .mwMuted)
            if snapshot.isWireless { Pill.magSafe }
            switch InputShortfall(snapshot, check: monitor.levelRateCheck) {
            case .confirmed:
                Pill(text: Text("reading low"), systemImage: "exclamationmark.triangle.fill", tint: .mwDanger)
            case let shortfall? where shortfall.isWarning:
                Pill(text: Text("may read half"), systemImage: "exclamationmark.triangle", tint: .mwLoss)
            default:
                EmptyView()
            }
            if snapshot.isHoldInferred { Pill.inferred }
            if snapshot.holdState == .unknown {
                Pill(text: Text("hold status unknown"), systemImage: "questionmark.circle", tint: .mwLoss)
            }
            if thermal.lowPowerMode || snapshot.lowPowerMode {
                Pill(text: Text("Low Power"), systemImage: "battery.25", tint: .mwLoss)
            }
            Pill(text: Text(thermal.state.title), systemImage: thermal.state.symbol, tint: thermal.state.tint)
        }
    }
}
