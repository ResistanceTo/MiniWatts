import AppIntents
import SwiftUI

@main
struct MiniWattsApp: App {
    private let settings: AppSettings
    private let monitor: PowerMonitor
    private let archive: BatteryArchive
    /// One per process, and alive for as long as the app is: the layer Picture in
    /// Picture draws from cannot come and go with a settings sheet.
    private let floatingMeter: FloatingMeterController
    private let keepAlive: BackgroundKeepAlive
    /// No view needs it. It is kept here so that it lives as long as the app.
    private let glances: GlanceCoordinator

    init() {
        let settings = AppSettings()
        let monitor = PowerMonitor(settings: settings, history: ChargeHistory())
        let archive = BatteryArchive()
        let playback = PlaybackSession()
        let floatingMeter = FloatingMeterController(settings: settings, playback: playback)
        let keepAlive = BackgroundKeepAlive(session: playback)
        self.settings = settings
        self.monitor = monitor
        self.archive = archive
        self.floatingMeter = floatingMeter
        self.keepAlive = keepAlive
        glances = GlanceCoordinator(monitor: monitor, floatingMeter: floatingMeter, keepAlive: keepAlive)

        // The Shortcuts action runs in this process — launched in the background, with
        // no scene, when the app is not already running — and has to read through this
        // monitor's sensors rather than open its own: a process gets one working HID
        // client, and a second one reads NaN. Registered here because `init` is the
        // one place that runs on every launch, scene or no scene.
        AppDependencyManager.shared.add(dependency: monitor)
        AppDependencyManager.shared.add(dependency: archive)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .environment(monitor)
                .environment(archive)
                .environment(floatingMeter)
                .environment(keepAlive)
        }
    }
}
