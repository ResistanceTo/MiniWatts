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
/// The cost is the reason for the stop rules. It runs only while there is something
/// to watch:
/// - it starts while MiniWatts is in front and a charger is connected — iOS will not
///   let a suspended app start playing, so a charger connected while the app is
///   suspended is only picked up the next time the app is opened;
/// - it stops `unplugGrace` after the charger comes out, foreground or not;
/// - in the background it also stops once the phone has been plugged in but not
///   charging — full, held at 80 %, or refused — for `idleGrace` (three minutes);
/// - it stops when switched off in Settings.
/// After a stop in the background the app suspends as it always did.
@Observable
final class BackgroundKeepAlive {
    static let shared = BackgroundKeepAlive()

    enum Phase: Equatable {
        case off
        case running
        /// A phone call or another non-mixable session took the audio route. Playback
        /// resumes when the interruption ends, or on the next tick.
        case interrupted
    }

    enum StopReason: Equatable {
        case unplugged
        case idle
        case disabled
    }

    /// Unplugged this long and the keep-alive stops. Rides over a MagSafe puck being
    /// nudged or a cable being reseated.
    static let unplugGrace: TimeInterval = 5
    /// Plugged in but not taking charge — full, held, refused — this long, in the
    /// background, and it stops. Long enough to ride over the PMU pausing for a moment,
    /// short enough that a phone parked at 80 % overnight is not kept up for nothing.
    static let idleGrace: TimeInterval = 3 * 60

    private(set) var phase: Phase = .off
    private(set) var lastError: String?
    private(set) var lastStop: (reason: StopReason, date: Date)?

    var isRunning: Bool { phase != .off }

    var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var unpluggedSince: Date?
    @ObservationIgnored private var idleSince: Date?
    @ObservationIgnored private var lastStartAttempt: Date = .distantPast
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// Whether the floating meter is up, as of the last tick. Its window needs the same
    /// audio session, so neither side deactivates it while the other still runs.
    @ObservationIgnored private(set) var floatingMeterRunning = false

    private static let enabledKey = "keepRunningInBackgroundWhileCharging"
    /// A refused start is retried no sooner than this.
    private static let retryInterval: TimeInterval = 10

    private init() {
        isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        observe()
    }

    // MARK: Tick

    /// Called once per tick with the stabilised snapshot. Returns why it stopped, on
    /// the tick it stopped; the caller decides what that means for the monitor.
    @discardableResult
    func sync(_ snapshot: PowerSnapshot,
              isForeground: Bool,
              floatingMeterRunning: Bool) -> StopReason? {
        self.floatingMeterRunning = floatingMeterRunning
        let now = snapshot.date

        if snapshot.externalConnected {
            unpluggedSince = nil
        } else if unpluggedSince == nil {
            unpluggedSince = now
        }
        let takingCharge = snapshot.externalConnected
            && snapshot.isCharging
            && !snapshot.isChargingOnHold
            && !snapshot.fullyCharged
        if takingCharge || !snapshot.externalConnected {
            idleSince = nil
        } else if idleSince == nil {
            idleSince = now
        }
        let idleTooLong = idleSince.map { now.timeIntervalSince($0) >= Self.idleGrace } ?? false

        guard isEnabled else {
            if isRunning { stop(.disabled); return .disabled }
            return nil
        }

        if isRunning {
            if let since = unpluggedSince, now.timeIntervalSince(since) >= Self.unplugGrace {
                stop(.unplugged)
                return .unplugged
            }
            if !isForeground, idleTooLong {
                stop(.idle)
                return .idle
            }
            if phase == .interrupted, now.timeIntervalSince(lastStartAttempt) >= Self.retryInterval {
                lastStartAttempt = now
                resumeAfterInterruption()
            }
            return nil
        }

        // Starting needs the app to be allowed to begin playback: in front, or already
        // kept running by the floating meter.
        guard snapshot.externalConnected, !idleTooLong,
              isForeground || floatingMeterRunning,
              now.timeIntervalSince(lastStartAttempt) >= Self.retryInterval else { return nil }
        lastStartAttempt = now
        start()
        return nil
    }

    // MARK: Start and stop

    private func start() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let player = try AVAudioPlayer(data: Self.silence)
            player.numberOfLoops = -1
            player.volume = 0
            guard player.prepareToPlay(), player.play() else {
                throw KeepAliveError.playbackRefused
            }
            self.player = player
            phase = .running
            lastError = nil
        } catch {
            player = nil
            phase = .off
            lastError = error.localizedDescription
        }
    }

    private func stop(_ reason: StopReason) {
        // A few seconds of grace so whatever this tick set off — the Live Activity's
        // end, the session file — finishes before the process is suspended.
        let task = UIApplication.shared.beginBackgroundTask(withName: "MiniWatts.KeepAlive.stop")
        if task != .invalid {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                UIApplication.shared.endBackgroundTask(task)
            }
        }
        player?.stop()
        player = nil
        phase = .off
        lastStop = (reason, .now)
        unpluggedSince = nil
        idleSince = nil
        if !floatingMeterRunning {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    private func resumeAfterInterruption() {
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if let player, player.play() {
                phase = .running
                lastError = nil
            } else {
                // The player did not survive (a media-services reset, for one): build a
                // new one rather than wait on it.
                player = nil
                start()
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: Interruptions

    private func observe() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            MainActor.assumeIsolated {
                guard let self, self.isRunning, let type else { return }
                switch type {
                case .began:
                    self.phase = .interrupted
                case .ended:
                    self.lastStartAttempt = .now
                    self.resumeAfterInterruption()
                @unknown default:
                    break
                }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isRunning else { return }
                self.player = nil
                self.start()
            }
        })
    }

    // MARK: Silence

    private enum KeepAliveError: LocalizedError {
        case playbackRefused
        var errorDescription: String? { "Silent playback was refused" }
    }

    /// One second of 8 kHz, 16-bit mono silence as a WAV file, looped forever.
    private static let silence: Data = {
        let sampleRate: UInt32 = 8_000
        let samples = Int(sampleRate)
        let dataSize = UInt32(samples * 2)
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36) + dataSize)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16))
        append(UInt16(1))                 // PCM
        append(UInt16(1))                 // mono
        append(sampleRate)
        append(sampleRate * 2)            // byte rate
        append(UInt16(2))                 // block align
        append(UInt16(16))                // bits per sample
        data.append(contentsOf: Array("data".utf8)); append(dataSize)
        data.append(Data(count: Int(dataSize)))
        return data
    }()
}
