import CoreLocation
import Foundation
import Observation

/// A second reason to run in the background, alongside `BackgroundKeepAlive`'s silence:
/// coarse location updates, only while the keep-alive is running.
///
/// Silence alone keeps the process running, but `liveactivitiesd` refuses Live Activity
/// updates from a process that is "only playing background media", so the Lock Screen
/// shows the activity as paused once its stale date passes. Background location is the
/// experiment: a process receiving location updates in the background is not "only"
/// playing media.
///
/// It costs as little as Core Location allows: three-kilometre accuracy (cell and
/// Wi-Fi, no GPS), no distance-driven callbacks to speak of, and it runs only while the
/// keep-alive does — a charger connected and the app opened once. It needs When In Use
/// permission and starts from the foreground, which is where the keep-alive starts too;
/// `showsBackgroundLocationIndicator` puts the arrow in the status bar so it is never
/// running unseen. Off by default.
@Observable
final class BackgroundLocation: NSObject, CLLocationManagerDelegate {
    static let shared = BackgroundLocation()

    private(set) var isRunning = false
    private(set) var authorization: CLAuthorizationStatus
    private(set) var lastError: String?

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            if isEnabled, authorization == .notDetermined {
                manager.requestWhenInUseAuthorization()
            }
            if !isEnabled { stop() }
        }
    }

    var isAuthorized: Bool {
        authorization == .authorizedWhenInUse || authorization == .authorizedAlways
    }

    @ObservationIgnored private let manager = CLLocationManager()

    private static let enabledKey = "useBackgroundLocationWhileCharging"

    private override init() {
        isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager.distanceFilter = 3_000
        manager.activityType = .other
        manager.pausesLocationUpdatesAutomatically = false
    }

    /// Called once per tick, after the keep-alive. Follows it: runs while it runs, and
    /// only starts from the foreground, which When In Use permission requires.
    func sync(keepAliveRunning: Bool, isForeground: Bool) {
        guard isEnabled, keepAliveRunning else {
            stop()
            return
        }
        guard !isRunning, isForeground, isAuthorized else { return }
        start()
    }

    private func start() {
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
        isRunning = true
        lastError = nil
    }

    private func stop() {
        guard isRunning else { return }
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        isRunning = false
    }

    // MARK: CLLocationManagerDelegate

    // The manager was made on the main thread, so its callbacks arrive there.

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated {
            self.authorization = status
            if !self.isAuthorized { self.stop() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager,
                                     didUpdateLocations locations: [CLLocation]) {
        // The fixes themselves are not used; receiving them is the point.
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let message = error.localizedDescription
        MainActor.assumeIsolated {
            self.lastError = message
        }
    }
}
