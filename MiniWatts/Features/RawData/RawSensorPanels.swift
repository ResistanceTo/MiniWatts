import SwiftUI

/// What each probe says about itself.
struct RawDiagnosticsPanel: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        Panel("Probes", systemImage: "stethoscope") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(monitor.diagnostics, id: \.self) { line in
                    Text(verbatim: line).mwMono(size: 11).foregroundStyle(Color.mwMuted)
                }
            }
        }
    }
}

struct RawSensorsPanel: View {
    let query: String
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let sensors = monitor.snapshot.sensors
        Panel("Live sensors", systemImage: "sensor", trailing: Text(verbatim: "\(sensors.count)")) {
            if sensors.isEmpty {
                EmptyNote(text: "No sensors returned a finite value.")
            } else {
                RawRows(rows: sensors.sortedByName.map { RawRow(name: $0.label, value: $0.formatted) }, query: query)
            }
        }
    }
}

struct RawExclusionsPanel: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        let exclusions = monitor.snapshot.temperatures.exclusions
        Panel("Derived temperature filters", systemImage: "thermometer.variable.and.figure") {
            if exclusions.isEmpty {
                EmptyNote(text: "No temperature readings were excluded from derived values.")
            } else {
                ExcludedTemperatures(exclusions: exclusions)
            }
        }
    }
}

/// Every HID service, listed on request.
struct RawInventoryPanel: View {
    @Binding var inventory: [HIDSensors.ServiceInfo]
    let query: String
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        Panel("HID service inventory", systemImage: "list.number",
              trailing: inventory.isEmpty ? nil : Text(verbatim: "\(inventory.count)")) {
            VStack(alignment: .leading, spacing: 10) {
                if inventory.isEmpty {
                    Button {
                        Task { inventory = await monitor.hidInventory() }
                    } label: {
                        Label("Enumerate every HID service", systemImage: "magnifyingglass")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .tint(.mwAccent)
                    EmptyNote(text: "Lists every service the HID event system exposes, matched or not, with its usage page and usage. This is how the power and temperature sensors were found in the first place.")
                } else {
                    // Not `RawRows`: names repeat here, and only the service tells them apart.
                    ForEach(inventory.filter { RawRow(name: $0.name, value: $0.usageText).matches(query) }) { service in
                        HStack {
                            Text(verbatim: service.name).mwMono(size: 11).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(verbatim: service.usageText)
                                .mwMono(size: 10)
                                .foregroundStyle(Color.mwMuted)
                        }
                        .padding(.vertical, 2)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}
