import AppKit
import AVFAudio
import OSLog
import UserNotifications

@MainActor
final class TimerSounds {
    static let shared = TimerSounds()
    static let silent = "Silent"
    static let warnings = ["Tink", "Bottle", "Morse", "Purr"]
    static let endings = ["Glass", "Funk", "Submarine", "Sosumi", silent]

    private var alert: (player: AVAudioPlayer, isFinishSound: Bool)?
    private let soundsDirectory = FileManager.default.urls(for: .libraryDirectory, in: .systemDomainMask)
        .first?.appending(component: "Sounds", directoryHint: .isDirectory)
    private lazy var tickPlayer = Bundle.main.url(forResource: "Tick", withExtension: "wav")
        .flatMap { try? AVAudioPlayer(contentsOf: $0) }

    func play(_ cue: TimerCue, settings: TimerSettings) {
        switch cue {
        case .minute:
            play(named: settings.warningSound, volume: settings.volume)
        case .transition:
            play(named: "Basso", volume: settings.volume)
        case .finish:
            play(named: settings.finishSound, volume: settings.volume, finishPlays: settings.finishSoundPlays)
        case .tick:
            playTick(volume: settings.volume)
        }
    }

    private func play(named name: String, volume: Double, finishPlays: Int? = nil) {
        stopAlert()
        tickPlayer?.stop()
        guard name != Self.silent, volume > 0 else { return }
        guard let url = soundsDirectory?.appending(component: name + ".aiff", directoryHint: .notDirectory),
              let sound = try? AVAudioPlayer(contentsOf: url) else {
            NSSound.beep()
            return
        }
        sound.volume = Float(min(1, volume))
        sound.numberOfLoops = max(1, finishPlays ?? 1) - 1
        guard sound.play() else {
            NSSound.beep()
            return
        }
        alert = (player: sound, isFinishSound: finishPlays != nil)
    }

    func stopFinish() {
        if alert?.isFinishSound == true { stopAlert() }
    }

    private func stopAlert() {
        alert?.player.stop()
        alert = nil
    }

    private func playTick(volume: Double) {
        guard volume > 0, alert?.player.isPlaying != true, let tickPlayer else { return }
        tickPlayer.volume = Float(min(1, volume) * 0.16)
        tickPlayer.currentTime = 0
        tickPlayer.play()
    }
}

@MainActor
final class TimerNotifications: NSObject, UNUserNotificationCenterDelegate {
    private static let shared = TimerNotifications()
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "DialTimer",
                                       category: "Notifications")

    static func requestPermission() async -> Bool {
        let center = UNUserNotificationCenter.current()
        return (try? await center.requestAuthorization(options: [.alert])) ?? false
    }

    static func postFinish(label: String) {
        Task {
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .authorized else { return }
            center.delegate = shared
            let content = UNMutableNotificationContent()
            content.title = "Time’s up"
            content.body = label
            // The timer's selected finish sound plays independently of the banner.
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            do {
                try await center.add(request)
            } catch {
                logger.error("Could not post finish notification: \(error.localizedDescription)")
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
