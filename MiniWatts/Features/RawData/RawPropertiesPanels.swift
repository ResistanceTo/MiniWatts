import SwiftUI

/// One dictionary, key by key.
struct RawPropertiesPanel: View {
    let title: LocalizedStringResource
    let systemImage: String
    let query: String
    /// Called in this panel's body, so that what it reads of the monitor is this panel's
    /// dependency and not the page's.
    let properties: (PowerMonitor) -> RawProperties?
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let properties = properties(monitor)
        Panel(title, systemImage: systemImage, trailing: properties.map { Text("\($0.count) keys") }) {
            if let properties, !properties.isEmpty {
                RawRows(rows: [RawRow](properties), query: query)
            } else {
                EmptyNote(text: "Empty. On a device the sandbox filters most of this away; on the simulator it is the Mac's data.")
            }
        }
    }
}

/// Every power source powerd will admit to, which is where an accessory would
/// have to appear for any of this to be reachable without private entitlements.
struct RawPowerSourcesPanel: View {
    let query: String
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let sources = monitor.powerSources
        Panel("powerd power sources", systemImage: "list.bullet.rectangle",
              trailing: Text(verbatim: "\(sources.count)")) {
            if sources.isEmpty {
                EmptyNote(text: "powerd reported no power sources.")
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(sources.enumerated()), id: \.offset) { index, source in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: source.string("Name") ?? source.string("Type") ?? "source \(index)")
                                .mwCaption()
                            RawRows(rows: [RawRow](source), query: query)
                        }
                    }
                }
            }
        }
    }
}

struct RawDevicesPanel: View {
    let query: String
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let devices = monitor.devices
        Panel("BatteryCenter", systemImage: "square.stack.3d.up", trailing: Text("\(devices.count) devices")) {
            if devices.isEmpty {
                EmptyNote(text: monitor.batteryCenterStatus.diagnostic ?? "No devices reported.")
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(devices) { device in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: device.name).mwCaption()
                            RawRows(rows: [RawRow](device.raw), query: query)
                        }
                    }
                }
            }
        }
    }
}
