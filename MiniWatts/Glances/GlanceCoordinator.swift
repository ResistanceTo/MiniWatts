import UIKit

/// Runs everything that shows a reading outside the app's own pages — the floating meter,
/// the live activity, the widget — and the keep-alive that lets them go on in the
/// background, and starts and stops the tick that feeds them all.
///
/// Fed from the tick rather than from a view: SwiftUI stops updating views once the app is
/// off screen, and off screen is exactly where the floating meter earns its keep. Each
/// surface throttles itself; this only hands over the reading.
///
/// It goes by the whole app's state, not by a window's. On an iPad with two windows open,
/// closing one used to stop the readings in the other. The app's own notifications are
/// posted once for all of them, and not at all when Shortcuts launches the app in the
/// background without a window — so nothing starts ticking there.
final class GlanceCoordinator {
    private let monitor: PowerMonitor
    private let floatingMeter: FloatingMeterController
    private let keepAlive: BackgroundKeepAlive
    private let liveActivity = ChargeActivityController()
    private let widgets: WidgetPublisher
    private var observers: [NotificationObserver] = []

    init(monitor: PowerMonitor, floatingMeter: FloatingMeterController, keepAlive: BackgroundKeepAlive) {
        self.monitor = monitor
        self.floatingMeter = floatingMeter
        self.keepAlive = keepAlive
        widgets = WidgetPublisher(history: monitor.history)

        monitor.onTick = { [weak self] in self?.tick($0) }
        floatingMeter.onWindowChange = { [weak self] in self?.floatingWindowDidChange() }
        observers = [
            NotificationObserver(UIApplication.didBecomeActiveNotification) { [weak self] in
                self?.monitor.start()
            },
            NotificationObserver(UIApplication.didEnterBackgroundNotification) { [weak self] in
                self?.didEnterBackground()
            },
        ]
    }

    // MARK: Tick

    private func tick(_ snapshot: PowerSnapshot) {
        let settings = monitor.settings
        let appState = UIApplication.shared.applicationState

        floatingMeter.update(FloatingMeterData(snapshot, thermalState: monitor.thermal.state,
                                               temperatureUnit: settings.temperatureUnit))
        liveActivity.sync(ChargeActivityContentState(snapshot, selectedMetric: settings.liveActivityMetric,
                                                     temperatureUnit: settings.temperatureUnit),
                          chargeStart: monitor.currentSession?.start,
                          isEnabled: settings.showsLiveActivity,
                          mayStart: appState == .active)
        widgets.publish(ChargeReading(snapshot), temperatureUnit: settings.temperatureUnit)
        // After the live activity has been told about an unplug, so its end goes out before
        // the process can be suspended.
        keepAlive.sync(snapshot, isEnabled: settings.keepsRunningInBackground,
                       inBackground: appState == .background,
                       mayStart: appState == .active || floatingMeter.isRunning)
        updateIdleTimer()
        suspendIfNothingRuns()
    }

    // MARK: Background

    /// Something keeps the process running off screen, so the sensors can still be read:
    /// the floating window keeps a live number up, or the keep-alive holds on until the
    /// charger comes out. Either way the charge is recorded through a locked screen.
    private var runsInBackground: Bool { floatingMeter.isRunning || keepAlive.isRunning }

    private func didEnterBackground() {
        updateIdleTimer()
        // Even when the tick goes on. The Home Screen, and the widget on it, is what is
        // looked at next.
        if runsInBackground { widgets.flush() } else { suspend() }
    }

    /// Sensor reads are pointless while suspended, so the tick stops — but an open charge
    /// session stays open. It ends when the charger comes out, not when the app goes off
    /// screen.
    private func suspend() {
        monitor.pause()
        widgets.flush()
    }

    /// In the background, iOS suspends the process as soon as nothing keeps it running, and
    /// that would be in the middle of a read with the last half minute of the charge
    /// unsaved. So every tick ends by checking, whatever it was that stopped.
    private func suspendIfNothingRuns() {
        guard UIApplication.shared.applicationState == .background, !runsInBackground else { return }
        suspend()
    }

    /// The window can open after the wait for it was given up, and by then the tick may have
    /// stopped. And when it closes, iOS need not leave time for another tick.
    private func floatingWindowDidChange() {
        if floatingMeter.isRunning { monitor.start() } else { suspendIfNothingRuns() }
    }

    // MARK: Screen

    /// Holds the screen on, but only while it is actually earning something: the app
    /// is in front and the phone is plugged in. Keeping a battery instrument awake on
    /// battery would be a poor joke.
    private func updateIdleTimer() {
        let app = UIApplication.shared
        let staysOn = monitor.settings.keepsScreenAwake && monitor.snapshot.externalConnected
            && app.applicationState == .active
        if app.isIdleTimerDisabled != staysOn { app.isIdleTimerDisabled = staysOn }
    }
}
