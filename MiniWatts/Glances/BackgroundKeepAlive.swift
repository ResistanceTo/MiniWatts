import AVFoundation
import Foundation
import Observation
import UIKit

/// Keeps MiniWatts running in the background while a charge is in progress, by playing
/// silence through a mixable playback session.
///
/// Without it the app is suspended a few seconds after it leaves the screen, and with
/// it the tick, the HID sensors, the paired battery reads and the session recording all
/// stop, and an unplug that happens meanwhile is only noticed the next time the app runs.
///
/// It does not keep the Live Activity moving: iOS 27.3 refuses updates from a process
/// that is only playing background media, so the activity still shows as paused.
///
/// Silence is the cheapest way to stay running that a sideloaded app has. The `audio`
/// background mode is already declared for the floating meter; `.mixWithOthers` means
/// nothing else that is playing is stopped or ducked, and the volume is zero. It is
/// private-API-free but not App Store material, which this app never was.
///
/// When it runs is `KeepAlivePolicy`'s to say; this does the playing. After a stop in the
/// background the app suspends as it always did.
@Observable
final class BackgroundKeepAlive {
    private(set) var playback = KeepAlivePolicy.Playback.off
    /// Why the last start was refused, in the user's language. Nil once one succeeds.
    private(set) var lastError: String?

    var isRunning: Bool { playback != .off }

    @ObservationIgnored private let session: PlaybackSession
    @ObservationIgnored private var policy = KeepAlivePolicy()
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var observers: [NotificationObserver] = []

    init(session: PlaybackSession) {
        self.session = session
        observers = [
            NotificationObserver(AVAudioSession.interruptionNotification, reading: Self.interruption(in:)) { [weak self] in
                self?.interruptionDidChange($0)
            },
            NotificationObserver(AVAudioSession.mediaServicesWereResetNotification) { [weak self] in
                guard let self, isRunning else { return }
                start()
            },
        ]
    }

    /// Called once per tick with the stabilised snapshot. `mayStart` is whether iOS would
    /// let the app begin playback now: in front, or kept running by something else.
    func sync(_ snapshot: PowerSnapshot, isEnabled: Bool, inBackground: Bool, mayStart: Bool) {
        switch policy.action(for: snapshot, playback: playback, isEnabled: isEnabled,
                             inBackground: inBackground, mayStart: mayStart) {
        case .start: start()
        case .resume: resume()
        case .stop: stop()
        case .none: break
        }
    }

    // MARK: Start and stop

    /// Always with a new player: a restart of the media services leaves the old one dead.
    private func start() {
        do {
            try session.acquire(.keepAlive)
            let player = try AVAudioPlayer(data: Self.silence)
            player.numberOfLoops = -1
            player.volume = 0
            guard player.prepareToPlay(), player.play() else { throw PlaybackRefused() }
            self.player = player
            playback = .running
            lastError = nil
        } catch {
            player = nil
            playback = .off
            lastError = error.localizedDescription
            session.release(.keepAlive)
        }
    }

    private func stop() {
        // A few seconds of grace so whatever this tick set off — the Live Activity's
        // end, the session file — finishes before the process is suspended.
        let task = UIApplication.shared.beginBackgroundTask(withName: "MiniWatts.KeepAlive.stop")
        if task != .invalid {
            Task {
                try? await Task.sleep(for: .seconds(8))
                UIApplication.shared.endBackgroundTask(task)
            }
        }
        player?.stop()
        player = nil
        playback = .off
        session.release(.keepAlive)
    }

    private func resume() {
        do {
            try session.acquire(.keepAlive)
        } catch {
            // Still interrupted. The policy asks again in a while.
            lastError = error.localizedDescription
            return
        }
        if player?.play() == true {
            playback = .running
            lastError = nil
        } else {
            start()
        }
    }

    // MARK: Interruptions

    /// A phone call or another non-mixable session took the audio route, or gave it back.
    private func interruptionDidChange(_ type: AVAudioSession.InterruptionType?) {
        guard isRunning else { return }
        switch type {
        case .began: playback = .interrupted
        case .ended: resume()
        default: break
        }
    }

    nonisolated private static func interruption(in notification: Notification) -> AVAudioSession.InterruptionType? {
        (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
            .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
    }

    // MARK: Silence

    nonisolated private struct PlaybackRefused: LocalizedError {
        var errorDescription: String? { String(localized: "Silent playback was refused") }
    }

    /// One second of 8 kHz, 16-bit mono silence as a WAV file, looped forever.
    private static let silence: Data = {
        let sampleRate: UInt32 = 8_000
        let dataSize = sampleRate * 2
        var data = Data()
        func append(_ text: String) { data.append(contentsOf: text.utf8) }
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        append("RIFF"); append(36 + dataSize)
        append("WAVE")
        append("fmt "); append(UInt32(16))
        append(UInt16(1))                 // PCM
        append(UInt16(1))                 // mono
        append(sampleRate)
        append(sampleRate * 2)            // byte rate
        append(UInt16(2))                 // block align
        append(UInt16(16))                // bits per sample
        append("data"); append(dataSize)
        data.append(Data(count: Int(dataSize)))
        return data
    }()
}
