import Foundation

nonisolated extension RemoteBattery.Status {
    /// The state in a word or two, without the reason for a failure.
    var title: LocalizedStringResource {
        switch self {
        case .disabled: "Off"
        case .notConfigured: "Not configured"
        case .discovering: "Finding the Remote Pairing port…"
        case .connecting: "Connecting…"
        case .ok: "Connected"
        case .denied: "Direct connection blocked"
        case .failed: "Failed"
        }
    }

    /// The same with the reason after it, which is the library's own English text.
    var text: String {
        switch self {
        case .denied(let reason): String(localized: title) + " · " + reason
        case .failed(let reason): String(localized: "Failed: \(reason)")
        default: String(localized: title)
        }
    }
}
