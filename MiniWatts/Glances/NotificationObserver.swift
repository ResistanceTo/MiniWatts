import Foundation

/// Watches one notification, on the main actor, for as long as this object is kept.
///
/// A main-actor class cannot tidy up after itself here: its `deinit` is nonisolated and may
/// not touch its own stored tokens. It keeps these instead, and they go when it does.
nonisolated final class NotificationObserver {
    private let token: any NSObjectProtocol

    /// `read` takes what the handler needs out of the notification, which is not `Sendable`
    /// and cannot be handed to the main actor whole.
    init<Value: Sendable>(_ name: Notification.Name,
                          reading read: @escaping @Sendable (Notification) -> Value,
                          handler: @escaping @MainActor (Value) -> Void) {
        token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { notification in
            let value = read(notification)
            MainActor.assumeIsolated { handler(value) }
        }
    }

    convenience init(_ name: Notification.Name, handler: @escaping @MainActor () -> Void) {
        self.init(name, reading: { _ in }, handler: { _ in handler() })
    }

    deinit { NotificationCenter.default.removeObserver(token) }
}
