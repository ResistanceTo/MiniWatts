import SwiftUI

struct DevicesView: View {
    @Environment(PowerMonitor.self) private var monitor

    var body: some View {
        PageScaffold("Devices", glow: .mwWireless) {
            let groups = DeviceGroup.grouping(monitor.devices)
            ThisDevicePanel()
            ForEach(groups) { DeviceCard(group: $0) }
            if groups.isEmpty { accessoriesPlaceholder }
        }
    }

    /// The accessory list is real code and renders whenever BatteryCenter answers, but on
    /// current iOS it never does from a sandboxed app: the framework loads, the controller is
    /// built, and `connectedDevices` comes back empty while the system's own Batteries widget
    /// shows the same devices.
    ///
    /// So the section says that, rather than promising the feature is on its way: what is in
    /// the way is a denied XPC call, not an unwritten screen. The same words whatever went
    /// wrong, because from outside they cannot be told apart; which step failed is in Raw data.
    private var accessoriesPlaceholder: some View {
        Panel("Accessories", systemImage: "airpods") {
            EmptyNote(text: "Accessory battery levels aren't available on this version of iOS.")
        }
    }
}
