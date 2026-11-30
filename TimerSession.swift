import Observation

@MainActor @Observable
final class TimerSession {
    var settings: TimerSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            applySettings()
            if settings.duration != oldValue.duration && countdown.phase == .finished {
                reset()
            }
        }
    }

    @ObservationIgnored private(set) lazy var countdown = Countdown { [weak self] cue in
        self?.play(cue)
    }

    init(settings: TimerSettings = .load()) {
        self.settings = settings
        applySettings()
    }

    var durationSeconds: Int? { timerSeconds(settings.duration) }

    var canEditDuration: Bool {
        countdown.phase == .ready || countdown.phase == .finished
    }

    func setDuration(_ seconds: Int) {
        if countdown.phase == .finished { reset() }
        settings.duration = seconds.isMultiple(of: 60) ? String(seconds / 60) : timeString(seconds)
    }

    func adjust(by seconds: Int) {
        if canEditDuration {
            setDuration(min(maximumTimerSeconds, max(1, (durationSeconds ?? 0) + seconds)))
        } else {
            countdown.adjust(by: seconds)
        }
    }

    func toggleRunning() {
        switch countdown.phase {
        case .running:
            countdown.pause()
        case .paused:
            countdown.resume()
        case .ready, .finished:
            guard let durationSeconds else { return }
            TimerSounds.shared.stopFinish()
            countdown.start(seconds: durationSeconds, rounds: settings.rounds,
                            breakSeconds: settings.breakMinutes * 60)
        }
    }

    func restart() {
        TimerSounds.shared.stopFinish()
        countdown.restart()
    }

    func reset() {
        TimerSounds.shared.stopFinish()
        countdown.reset()
    }

    private func applySettings() {
        countdown.warnAtMinute = settings.warnAtMinute
        countdown.keepAwake = settings.keepAwake
        countdown.ticksEnabled = settings.ticking
    }

    private func play(_ cue: TimerCue) {
        TimerSounds.shared.play(cue, warning: settings.warningSound,
                                finish: settings.finishSound, finishPlays: settings.finishSoundPlays,
                                volume: settings.volume)
        if cue == .finish && settings.desktopNotifications {
            TimerNotifications.postFinish(label: settings.taskLabel)
        }
    }
}
