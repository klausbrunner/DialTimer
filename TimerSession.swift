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

    var durationSeconds: Int? { settings.durationInput.seconds }

    var canEditDuration: Bool {
        countdown.phase == .ready || countdown.phase == .finished
    }

    var exceedsSequenceLimit: Bool { configuredSequence?.exceedsLimit ?? false }

    var canIncreaseDuration: Bool {
        canEditDuration ? editableDurationSeconds < maximumTimerSeconds : countdown.canExtend
    }

    private var editableDurationSeconds: Int { settings.durationInput.editableSeconds }

    private var configuredSequence: TimerSequence? {
        guard let durationSeconds else { return nil }
        return TimerSequence(workSeconds: durationSeconds, rounds: settings.rounds, breakSeconds: settings.breakSeconds)
    }

    func setDuration(_ seconds: Int) {
        if countdown.phase == .finished { reset() }
        let duration = min(maximumTimerSeconds, max(1, seconds))
        settings.duration = duration < 3_600 && duration.isMultiple(of: 60)
            ? String(duration / 60)
            : timeString(duration)
    }

    func adjust(by seconds: Int) {
        if canEditDuration {
            let offset = max(-maximumTimerSeconds, min(maximumTimerSeconds, seconds))
            setDuration(editableDurationSeconds + offset)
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
            guard let sequence = configuredSequence, !sequence.exceedsLimit else { return }
            TimerSounds.shared.stopFinish()
            countdown.start(sequence)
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
        TimerSounds.shared.play(cue, settings: settings)
        if cue == .finish && settings.desktopNotifications {
            TimerNotifications.postFinish(label: settings.taskLabel)
        }
    }
}
