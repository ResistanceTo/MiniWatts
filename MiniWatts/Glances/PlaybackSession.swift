import AVFoundation

/// The app's one audio session, shared by the two features that need it active: the floating
/// meter, which Picture in Picture will not open without, and the background keep-alive.
///
/// Mixed, and silent: both need a playback session to exist, not to be heard. Without
/// `.mixWithOthers` it would stop whatever else is playing.
///
/// Each feature takes and gives back its own hold and knows nothing of the other. The
/// session is deactivated when the last hold goes, and never while one is left: that would
/// close the floating window, or let iOS suspend the app.
final class PlaybackSession {
    enum Holder: Hashable {
        case floatingMeter
        case keepAlive
    }

    private var holders: Set<Holder> = []

    /// Activates the session, whether or not anyone holds it already: a phone call or a
    /// restart of the media services deactivates it behind its holders' backs.
    func acquire(_ holder: Holder) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try session.setActive(true)
        holders.insert(holder)
    }

    /// Does nothing for a feature that has no hold, so it can follow any failed start.
    func release(_ holder: Holder) {
        guard holders.remove(holder) != nil, holders.isEmpty else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }
}
