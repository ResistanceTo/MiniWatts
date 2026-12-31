import SwiftUI

/// The system's own verdict, which gives the temperatures below it a context.
struct ThermalStatePanel: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let state = monitor.thermal.state
        Panel("System thermal state", systemImage: "cpu",
              trailing: Text(verbatim: Formatting.duration(monitor.thermalStateDuration))) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: state.symbol)
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(state.tint)
                        .frame(width: 40)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.title)
                            .mwReadout(size: 24)
                            .foregroundStyle(state.tint)
                        Text(state.chargingEffect).mwNote()
                    }
                }
                SeverityMeter(state: state)
                if monitor.snapshot.externalConnected, state.isThrottling {
                    Text("Charge power below the adapter's rating right now is expected: system thermal pressure may be limiting current.")
                        .font(.caption2)
                        .foregroundStyle(Color.mwDanger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Where the state sits among the four there are.
private struct SeverityMeter: View {
    let state: ProcessInfo.ThermalState

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.mwMuted.opacity(0.15))
                    Capsule()
                        .fill(LinearGradient(colors: [.mwBattery, .mwLoss, .mwDanger],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geometry.size.width * state.severity)
                }
            }
            .frame(height: 6)
            HStack {
                ForEach([ProcessInfo.ThermalState.nominal, .fair, .serious, .critical], id: \.rawValue) { step in
                    Text(step.title)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(step == state ? state.tint : .mwMuted)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .animation(.easeInOut(duration: 0.4), value: state)
        // The state is already read out above it.
        .accessibilityHidden(true)
    }
}

extension PowerMonitor {
    /// How long the system has been in its present thermal state.
    ///
    /// Counted to the reading and not to `Date.now`: nothing else a view shows about the
    /// state changes from one second to the next, so without the snapshot in it the figure
    /// would stand still. The state is polled a moment after the sensors, hence the floor.
    var thermalStateDuration: TimeInterval { max(snapshot.date.timeIntervalSince(thermal.stateSince), 0) }
}
