import Foundation
import IOKit.pwr_mgt
import Observation

enum TimerPhase { case ready, running, paused, finished }
enum TimerCue { case minute, transition, finish, tick }

let maximumTimerHours = 24
let maximumTimerMinutes = maximumTimerHours * 60
let maximumTimerSeconds = maximumTimerMinutes * 60

func timerSeconds(_ text: String, clampingToLimit: Bool = false) -> Int? {
    let duration = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let match = duration.wholeMatch(of: /([0-9]+)(?::([0-5][0-9])(?::([0-5][0-9]))?)?/),
          let leading = Int(match.1) else { return nil }
    let middle = match.2.flatMap { Int($0) } ?? 0
    let last = match.3.flatMap { Int($0) }
    let unit = last == nil ? 60 : 3_600
    let extraSeconds = if let last { middle * 60 + last } else { middle }
    guard leading <= maximumTimerSeconds / unit else {
        return clampingToLimit ? maximumTimerSeconds : nil
    }
    let seconds = leading * unit + extraSeconds
    if seconds > maximumTimerSeconds { return clampingToLimit ? maximumTimerSeconds : nil }
    return seconds > 0 ? seconds : nil
}

func timeString(_ seconds: Int) -> String {
    if seconds >= 3_600 {
        return String(format: "%d:%02d:%02d", seconds / 3_600, seconds / 60 % 60, seconds % 60)
    }
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
}

@MainActor
private final class DisplayWakeLock {
    private var assertion: IOPMAssertionID?
    private var releaseTask: Task<Void, Error>?

    func acquire() -> Bool {
        cancelScheduledRelease()
        if assertion != nil { return true }
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Dial Timer countdown" as CFString, &id
        )
        guard result == kIOReturnSuccess else { return false }
        assertion = id
        return true
    }

    func release() {
        cancelScheduledRelease()
        guard let assertion else { return }
        IOPMAssertionRelease(assertion)
        self.assertion = nil
    }

    func release(after delay: Duration) {
        cancelScheduledRelease()
        guard assertion != nil else { return }
        releaseTask = Task { [weak self] in
            try await Task.sleep(for: delay)
            try Task.checkCancellation()
            self?.release()
        }
    }

    private func cancelScheduledRelease() {
        releaseTask?.cancel()
        releaseTask = nil
    }

    isolated deinit { release() }
}

@MainActor @Observable
final class Countdown {
    static let finishWakeGraceSeconds = 30
    private static let maximumRounds = 99

    private enum MinuteWarning { case waiting, armed, played }

    private(set) var phase = TimerPhase.ready
    private(set) var finishedAt: ContinuousClock.Instant?
    private(set) var remaining = 0
    private(set) var duration = 0
    private(set) var wakeUnavailable = false
    private(set) var round = 1
    private(set) var rounds = 1
    private(set) var isBreak = false
    var canExtend: Bool {
        (phase == .running || phase == .paused) && extensionBudget > .zero
    }

    var warnAtMinute = true
    var ticksEnabled = false
    var keepAwake = true {
        didSet {
            if keepAwake != oldValue && (phase == .running || !keepAwake) {
                setDisplayAwake(keepAwake)
            }
        }
    }

    @ObservationIgnored private var workDuration = 0
    @ObservationIgnored private var breakDuration = 0
    @ObservationIgnored private var deadline: ContinuousClock.Instant?
    @ObservationIgnored private var timeLeft = Duration.zero
    private var extensionBudget = Duration.zero
    @ObservationIgnored private var minuteWarning = MinuteWarning.waiting
    @ObservationIgnored private var ticker: Task<Void, Error>?
    private let wake = DisplayWakeLock()
    private let cue: @MainActor (TimerCue) -> Void

    init(cue: @escaping @MainActor (TimerCue) -> Void) {
        self.cue = cue
    }

    static func sequenceSeconds(workSeconds: Int, rounds: Int, breakSeconds: Int) -> Int {
        let count = min(maximumRounds, max(1, rounds))
        // Keep over-limit inputs detectable without risking overflow in the sum.
        let work = min(maximumTimerSeconds + 1, max(0, workSeconds))
        let rest = min(maximumTimerSeconds + 1, max(0, breakSeconds))
        return work * count + rest * (count - 1)
    }

    func start(seconds: Int, rounds: Int = 1, breakSeconds: Int = 0,
               now: ContinuousClock.Instant = .now) {
        guard seconds > 0, phase != .running,
              Self.sequenceSeconds(workSeconds: seconds, rounds: rounds, breakSeconds: breakSeconds)
                  <= maximumTimerSeconds else { return }
        workDuration = seconds
        breakDuration = min(maximumTimerSeconds, max(0, breakSeconds))
        self.rounds = min(Self.maximumRounds, max(1, rounds))
        prepareFirstRound()
        run(now: now)
    }

    func resume(now: ContinuousClock.Instant = .now) {
        guard phase == .paused else { return }
        run(now: now, enteringFirstSecond: false)
    }

    func restart(now: ContinuousClock.Instant = .now) {
        guard workDuration > 0 else { return }
        reset()
        run(now: now)
    }

    func adjust(by seconds: Int, now: ContinuousClock.Instant = .now) {
        guard seconds != 0 else { return }
        if phase == .running { tick(now: now) }
        guard phase == .running || phase == .paused else { return }

        let offset = max(-maximumTimerSeconds, min(maximumTimerSeconds, seconds))
        let floor = min(.seconds(1), timeLeft)
        let adjusted = max(floor, timeLeft + .seconds(offset))
        let change = min(adjusted - timeLeft, extensionBudget)
        timeLeft += change
        extensionBudget -= change
        if phase == .running { deadline = now.advanced(by: timeLeft) }
        remaining = roundedSecondsLeft
        duration = max(duration, remaining)
        if !isBreak && remaining > 60 && minuteWarning == .waiting {
            minuteWarning = .armed
        }
        if phase == .running { emitCue() }
    }

    private func run(now: ContinuousClock.Instant, enteringFirstSecond: Bool = true) {
        deadline = now.advanced(by: timeLeft)
        setDisplayAwake(keepAwake)
        phase = .running
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try await Task.sleep(for: .milliseconds(200))
                try Task.checkCancellation()
                guard let self else { return }
                self.tick()
            }
        }
        if enteringFirstSecond { emitCue(enteredSecond: true) }
    }

    func tick(now: ContinuousClock.Instant = .now) {
        guard var stageEnd = deadline else { return }
        var changedStage = false
        while now >= stageEnd {
            guard advanceStage() else {
                remaining = 0
                stopTicker()
                finishedAt = stageEnd
                phase = .finished
                wake.release(after: .seconds(Self.finishWakeGraceSeconds))
                wakeUnavailable = false
                cue(.finish)
                return
            }
            // Advance from the old deadline so delayed updates cannot stretch a round or break.
            stageEnd = stageEnd.advanced(by: .seconds(duration))
            changedStage = true
        }
        deadline = stageEnd
        timeLeft = now.duration(to: stageEnd)
        let seconds = roundedSecondsLeft
        let enteredSecond = seconds < remaining
        if remaining != seconds { remaining = seconds }
        emitCue(transition: changedStage, enteredSecond: enteredSecond)
    }

    func pause(now: ContinuousClock.Instant = .now) {
        guard phase == .running else { return }
        tick(now: now)
        guard phase == .running else { return }
        stopRunning()
        phase = .paused
    }

    func reset() {
        stopRunning()
        prepareFirstRound()
        phase = .ready
    }

    private var roundedSecondsLeft: Int {
        let parts = timeLeft.components
        return Int(parts.seconds) + (parts.attoseconds > 0 ? 1 : 0)
    }

    private func prepareFirstRound() {
        finishedAt = nil
        round = 1
        isBreak = false
        duration = workDuration
        remaining = workDuration
        timeLeft = .seconds(workDuration)
        let scheduled = Self.sequenceSeconds(workSeconds: workDuration, rounds: rounds, breakSeconds: breakDuration)
        extensionBudget = .seconds(maximumTimerSeconds - scheduled)
        minuteWarning = workDuration > 60 ? .armed : .waiting
    }

    private func advanceStage() -> Bool {
        guard round < rounds else { return false }
        isBreak = !isBreak && breakDuration > 0
        if !isBreak { round += 1 }
        duration = isBreak ? breakDuration : workDuration
        minuteWarning = !isBreak && duration > 60 ? .armed : .waiting
        return true
    }

    private func emitCue(transition: Bool = false, enteredSecond: Bool = false) {
        let reachedMinute = minuteWarning == .armed && remaining <= 60
        if reachedMinute { minuteWarning = .waiting }
        if transition {
            cue(.transition)
        } else if reachedMinute && warnAtMinute {
            minuteWarning = .played
            cue(.minute)
        } else if enteredSecond && ticksEnabled && (1...3).contains(remaining) {
            cue(.tick)
        }
    }

    private func setDisplayAwake(_ enabled: Bool) {
        if enabled {
            wakeUnavailable = !wake.acquire()
        } else {
            wake.release()
            wakeUnavailable = false
        }
    }

    private func stopRunning() {
        stopTicker()
        setDisplayAwake(false)
    }

    private func stopTicker() {
        ticker?.cancel()
        ticker = nil
        deadline = nil
    }

    deinit { ticker?.cancel() }
}
