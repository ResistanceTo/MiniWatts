import SwiftUI
import UIKit

struct DeviceInfoPanel: View {
    @Environment(PowerMonitor.self) private var monitor
    @Environment(BatteryArchive.self) private var archive

    var body: some View {
        let gauge = monitor.snapshot.gauge
        Panel("Device", systemImage: DeviceForm.current.symbolName) {
            VStack(spacing: 0) {
                DetailRow(label: "Model identifier", value: monitor.deviceModelIdentifier)
                DetailRow(label: "System", value: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
                DetailRow(label: "HID sensors",
                          value: monitor.sensorsAvailable
                              ? String(localized: "available") : String(localized: "unavailable"))
                DetailRow(label: "Cycle count", value: gauge.cycleCount.map { Formatting.number($0) })
                DetailRow(label: "Battery health", value: gauge.healthPercent.map { Formatting.percent($0) })
                if let day = archive.days.first {
                    DetailRow(label: "Latest battery log", value: day.id)
                    DetailRow(label: "Cycles in log", value: day.cycles.map { Formatting.number($0) })
                    DetailRow(label: "Maximum capacity in log", value: day.maximumPercent.map { "\(Formatting.logged($0))%" })
                } else {
                    EmptyNote(text: "Import Analytics files under History → Battery archive to see cycle count and capacity when available.")
                }
            }
        }
    }
}
