import Foundation

struct TimerSettings: Codable, Equatable {
    private static let key = "timerSettings"
    static let finishSoundPlayCounts = 1...10
    static let maximumBreakMinutes = 60

    var duration = "15"
    var taskLabel = ""
    var rounds = 1
    var breakMinutes = 0
    var displayStyle = TimerDisplayStyle.disc
    var dialMinutes = MinuteDial.defaultScaleMinutes
    var showDigits = true
    var colourWarning = false
    var warnAtMinute = true
    var ticking = false
    var keepAwake = true
    var desktopNotifications = false
    var warningSound = "Tink"
    var finishSound = "Glass"
    private var savedFinishSoundPlays: Int?
    var volume = 1.0

    var durationInput: DurationInput { DurationInput(duration) }
    var breakSeconds: Int { min(Self.maximumBreakMinutes, max(0, breakMinutes)) * 60 }

    var finishSoundPlays: Int {
        get {
            guard let savedFinishSoundPlays,
                  Self.finishSoundPlayCounts.contains(savedFinishSoundPlays) else { return 3 }
            return savedFinishSoundPlays
        }
        set { savedFinishSoundPlays = newValue }
    }

    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: key),
              var settings = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        if case .exceedsLimit = settings.durationInput {
            settings.duration = timeString(maximumTimerSeconds)
            settings.save()
        }
        return settings
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
