import SwiftUI

struct TimerOptions: View {
    @Binding var settings: TimerSettings
    let canEditRotation: Bool

    private enum Section: String, CaseIterable {
        case display = "Display"
        case rounds = "Rounds"
        case alerts = "Alerts"
    }

    private enum NotificationRequest { case idle, requesting, denied }

    @ViewState private var section = Section.display
    @ViewState private var notificationRequest = NotificationRequest.idle

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Options", selection: $section) {
                ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch section {
            case .display: displayOptions
            case .rounds: rotationOptions
            case .alerts: alertOptions
            }
        }
        .padding(16)
        .frame(width: 350)
    }

    private var displayOptions: some View {
        VStack(alignment: .leading, spacing: 11) {
            TextField("Task label (optional)", text: $settings.taskLabel)
                .accessibilityLabel("Task label")
            Picker("Display style", selection: $settings.displayStyle) {
                ForEach(TimerDisplayStyle.allCases) { Text($0.title).tag($0) }
            }
            Picker("Dial scale", selection: $settings.dialMinutes) {
                ForEach(MinuteDial.standardScales, id: \.self) { Text(MinuteDial.scaleLabel(for: $0)).tag($0) }
            }
            .disabled(settings.displayStyle != .disc)
            .help("The dial uses a larger scale when the timer exceeds this duration.")
            Toggle("Show digital countdown", isOn: $settings.showDigits)
            Toggle("Change colour near the end", isOn: $settings.colourWarning)
            Toggle("Keep the display awake", isOn: $settings.keepAwake)
                .help("Keeps the display awake while the timer runs and for \(Countdown.finishWakeGraceSeconds) seconds after it ends.")
        }
    }

    private var rotationOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Stepper("Rounds: \(settings.rounds)", value: $settings.rounds, in: 1...99)
                .disabled(!canEditRotation)
            Stepper("Break between rounds: \(settings.breakMinutes) min", value: $settings.breakMinutes,
                    in: 0...TimerSettings.maximumBreakMinutes)
                .disabled(settings.rounds == 1 || !canEditRotation)
            Text(canEditRotation
                 ? "Each round uses the timer’s set duration. A zero-minute break starts the next round immediately."
                 : "Reset the timer to change the rotation.")
                .foregroundStyle(.secondary)
                .font(.callout)
        }
    }

    private var alertOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                soundRow("1 minute left", choices: TimerSounds.warnings, selection: $settings.warningSound)
                soundRow("Time’s up", choices: TimerSounds.endings, selection: $settings.finishSound,
                         finishPlays: settings.finishSoundPlays)
            }
            Picker("Play finish sound", selection: $settings.finishSoundPlays) {
                ForEach(TimerSettings.finishSoundPlayCounts, id: \.self) { plays in
                    Text(plays == 1 ? "Once" : "\(plays) times").tag(plays)
                }
            }
            .disabled(settings.finishSound == TimerSounds.silent)
            Slider(value: $settings.volume, in: 0...1) { Text("Volume") }
                .accessibilityValue("\(Int(settings.volume * 100)) percent")
            Toggle("Tick in the last 3 seconds", isOn: $settings.ticking)
            // Passing the setter method directly can crash Swift 6.3 during code generation.
            Toggle("Desktop notification at finish", isOn: Binding(
                get: { settings.desktopNotifications },
                set: { enabled in setNotifications(enabled) }
            ))
                .disabled(notificationRequest == .requesting)
            if notificationRequest == .denied {
                Text("Allow Dial Timer in System Settings → Notifications to enable desktop alerts.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func soundRow(_ title: String, choices: [String], selection: Binding<String>,
                          finishPlays: Int? = nil) -> some View {
        GridRow {
            Text(title)
            Picker(title, selection: selection) {
                ForEach(choices, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .frame(width: 125)
            Button {
                TimerSounds.shared.play(named: selection.wrappedValue,
                                        volume: settings.volume, finishPlays: finishPlays)
            } label: {
                Image(systemName: "speaker.wave.2")
            }
            .disabled(selection.wrappedValue == TimerSounds.silent)
            .accessibilityLabel("Preview \(title) sound")
            .help("Preview sound")
        }
    }

    private func setNotifications(_ enabled: Bool) {
        guard enabled else {
            settings.desktopNotifications = false
            notificationRequest = .idle
            return
        }
        notificationRequest = .requesting
        Task { @MainActor in
            let granted = await TimerNotifications.requestPermission()
            settings.desktopNotifications = granted
            notificationRequest = granted ? .idle : .denied
        }
    }
}
