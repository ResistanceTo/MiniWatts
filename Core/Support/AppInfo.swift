import Foundation

nonisolated enum AppInfo {
    /// "1.6.0 (412)": the release tag and the commit count, which `build-ipa.sh` writes
    /// into the bundle. A build run from Xcode carries the project file's 1.0 (1).
    static var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? Formatting.placeholder
        guard let build = info?["CFBundleVersion"] as? String else { return version }
        return "\(version) (\(build))"
    }

    static let repository = URL(string: "https://github.com/ResistanceTo/MiniWatts")!
}
