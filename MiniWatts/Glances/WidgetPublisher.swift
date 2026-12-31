import Foundation
import WidgetKit

/// Keeps the widget extension supplied from the app side.
///
/// The extension reads the sensors itself at every refresh, so this is not what makes
/// the widget current. It does the two things the extension cannot:
/// - leaves the last finished charge in the App Group container — session history
///   lives in the app's own container, which the extension cannot see
/// - asks WidgetKit to refresh when something the widget shows has actually changed
///   (plugging in, unplugging, a charge finishing, the temperature unit) instead of
///   waiting out a refresh budget of roughly one every 15–60 minutes.
///
/// Reload requests made while the app is in the foreground do not count against that
/// budget, which is why they are made here, from the app's own tick. What is worth a write
/// or a reload is `WidgetPublishPolicy`'s to say.
final class WidgetPublisher {
    private let history: ChargeHistory
    private var policy = WidgetPublishPolicy()
    /// The last reading published. Nil until the first tick, and there is nothing to leave
    /// behind before that.
    private var latest: ChargeReading?
    private var temperatureUnit: TemperatureDisplayUnit?
    /// The last charge as an earlier run left it.
    private lazy var storedSession = WidgetSnapshot.load()?.lastSession

    init(history: ChargeHistory) {
        self.history = history
    }

    /// Called once per tick.
    func publish(_ reading: ChargeReading, temperatureUnit: TemperatureDisplayUnit) {
        latest = reading
        let snapshot = snapshot(of: reading)
        let action = policy.action(for: snapshot)
        if action != .none { write(snapshot) }
        // The widget reads the setting itself, but only when it is drawn again.
        let unitChanged = self.temperatureUnit.map { $0 != temperatureUnit } ?? false
        self.temperatureUnit = temperatureUnit
        if action == .writeAndReload || unitChanged { WidgetCenter.shared.reloadAllTimelines() }
    }

    /// Called as the app goes to the background, and as it stops reading there, so that the
    /// fallback the extension reads is as fresh as it can be.
    func flush() {
        guard let latest else { return }
        write(snapshot(of: latest))
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func snapshot(of reading: ChargeReading) -> WidgetSnapshot {
        // The history is still being read when the first tick comes. Until it is there, an
        // empty one says nothing about the last charge, and what an earlier run stored does.
        let last = history.sessions.first.map(WidgetSnapshot.Session.init)
        return WidgetSnapshot(reading: reading, lastSession: last ?? (history.isLoaded ? nil : storedSession))
    }

    private func write(_ snapshot: WidgetSnapshot) {
        // A false return is the normal case on a sideloaded copy whose signing tool
        // did not carry the App Group over; the extension then reads sensors only.
        snapshot.save()
    }
}
