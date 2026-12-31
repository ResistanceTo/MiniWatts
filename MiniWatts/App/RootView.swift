import SwiftUI

/// The five tabs. Everything that goes on besides — the tick, the glances, the screen — is
/// `GlanceCoordinator`'s: this reads nothing that changes every tick, or the tab view and
/// all under it would re-run once a second.
struct RootView: View {
    private enum Page: Hashable {
        case power
        case thermal
        case adapter
        case devices
        case history
    }

    @Environment(BatteryArchive.self) private var archive
    @Environment(FloatingMeterController.self) private var floatingMeter
    @State private var selection = Page.power
    @State private var showsArchive = false
    @State private var historyID = UUID()

    var body: some View {
        TabView(selection: $selection) {
            TabPage { DashboardView() }
                .tabItem { Label("Power", systemImage: "bolt.fill") }
                .tag(Page.power)
            TabPage { ThermalView() }
                .tabItem { Label("Thermal", systemImage: "thermometer.medium") }
                .tag(Page.thermal)
            TabPage { AdapterView() }
                .tabItem { Label("Adapter", systemImage: "powerplug.fill") }
                .tag(Page.adapter)
            TabPage { DevicesView() }
                .tabItem { Label("Devices", systemImage: "square.stack.3d.up.fill") }
                .tag(Page.devices)
            TabPage { SessionsView(showsArchive: $showsArchive).id(historyID) }
                .tabItem { Label("History", systemImage: "chart.xyaxis.line") }
                .tag(Page.history)
        }
        .tint(.mwAccent)
        // The layer Picture in Picture draws from has to be on screen for the system
        // to open a window from it, so it sits here, a few points across, for the
        // life of the app. Nothing is ever read off it here.
        .background(alignment: .topLeading) {
            FloatingMeterStage(controller: floatingMeter)
                .frame(width: 16, height: 9)
                .opacity(0.02)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .task { await archive.load() }
        .onOpenURL(perform: open)
    }

    /// An analytics log, handed over from Files or the share sheet.
    private func open(_ url: URL) {
        guard url.isFileURL else { return }
        showsArchive = true
        historyID = UUID() // Leave a pushed charge detail when opening a log.
        selection = .history
        Task { await archive.ingest([.file(url, openedInApp: true)], shared: true) }
    }
}
