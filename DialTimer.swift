import AppKit
import SwiftUI

// The standalone Command Line Tools do not include the SwiftUI State macro plugin.
typealias ViewState<Value> = SwiftUI.State<Value>

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct DialTimerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Dial Timer", id: "timer") { TimerView() }
            .defaultSize(width: 640, height: 460)
            .windowResizability(.contentMinSize)
    }
}

struct TimerView: View {
    private enum HiddenControls { case fullScreen, locked }
    private static let presetMinutes = [1, 2, 3, 5, 10, 15, 20, 30, 45, 60, 120, 240, 480]

    @ViewState private var session = TimerSession()
    @FocusState private var editingDuration: Bool
    @ViewState private var showOptions = false
    @ViewState private var hiddenControls: HiddenControls?
    @GestureState private var dragScale: Int?

    private var timer: Countdown { session.countdown }
    private var settings: TimerSettings { session.settings }
    private var settingsBinding: Binding<TimerSettings> { Bindable(session).projectedValue.settings }
    private var canEditDuration: Bool { session.canEditDuration }
    private var seconds: Int { timer.phase == .ready ? session.durationSeconds ?? 0 : timer.remaining }
    private var referenceDuration: Int { timer.phase == .ready ? seconds : timer.duration }
    private var dialScale: Int {
        dragScale ?? MinuteDial.scale(for: max(seconds, referenceDuration), preferred: settings.dialMinutes)
    }
    private var fraction: Double { Double(seconds) / Double(max(referenceDuration, 1)) }
    private var tint: Color {
        let red = MinuteDial.red
        guard settings.colourWarning, seconds > 0 else { return red }
        if timer.isBreak { return Color(red: 0.16, green: 0.41, blue: 0.77) }
        if fraction <= 0.1 { return red }
        if fraction <= 0.25 || seconds <= 60 { return Color(red: 0.88, green: 0.49, blue: 0.07) }
        return Color(red: 0.13, green: 0.57, blue: 0.35)
    }
    private var primaryActionTitle: LocalizedStringKey {
        switch timer.phase {
        case .ready: "Start"
        case .running: "Pause"
        case .paused: "Resume"
        case .finished: "Start again"
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let besideDisplay = hiddenControls == nil && geometry.size.width >= 480
            let layout = besideDisplay
                ? AnyLayout(HStackLayout(spacing: 20))
                : AnyLayout(VStackLayout(spacing: 12))
            layout {
                timerDisplay
                if let hiddenControls {
                    Button(hiddenControls == .locked ? "Unlock controls" : "Show controls") {
                        self.hiddenControls = nil
                    }
                    .buttonStyle(.borderless)
                } else {
                    controls(besideDisplay: besideDisplay)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 360, minHeight: 340)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            if hiddenControls == nil { hideControls(.fullScreen) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            if hiddenControls == .fullScreen { hiddenControls = nil }
        }
        .onDisappear { session.reset() }
    }

    private var timerDisplay: some View {
        VStack(spacing: 8) {
            if !settings.taskLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(settings.taskLabel).font(.title2.weight(.semibold))
                    .lineLimit(2)
            }
            GeometryReader { metrics in
                let remainingText = timeString(seconds)
                let side = max(0, min(metrics.size.width, metrics.size.height / (settings.showDigits ? 1.28 : 1)))
                VStack(spacing: 0) {
                    if settings.displayStyle == .disc {
                        dial(side: side)
                    } else {
                        ProgressDisplay(fraction: fraction, style: settings.displayStyle, tint: tint)
                            .frame(width: metrics.size.width, height: min(90, metrics.size.height / 3))
                    }
                    if settings.showDigits {
                        Text(remainingText)
                            .font(.system(size: side * 0.21, weight: .medium))
                            .monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Time remaining")
                .accessibilityValue(remainingText)
            }
            status
        }
        .multilineTextAlignment(.center)
    }

    private func dial(side: CGFloat) -> some View {
        let canSetDial = canEditDuration && hiddenControls == nil
        return MinuteDial(remaining: seconds, scaleMinutes: dialScale, tint: tint)
            .frame(width: side, height: side)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($dragScale) { _, scale, _ in
                        // Keep the scale fixed even if the selected duration crosses a scale boundary.
                        if scale == nil { scale = dialScale }
                    }
                    .onChanged { drag in
                        guard let minutes = MinuteDial.minutes(at: drag.location, side: side, scale: dialScale) else {
                            return
                        }
                        setDuration(minutes * 60)
                    },
                including: canSetDial ? .all : .none
            )
            .help(canSetDial ? "Click or drag the dial to set whole minutes." : "Time remaining")
    }

    @ViewBuilder
    private var status: some View {
        if let finishedAt = timer.finishedAt {
            FinishStatus(finishedAt: finishedAt)
        } else if timer.rounds > 1 && timer.phase != .ready {
            Text(rotationStatus + (timer.phase == .paused ? " · Paused" : ""))
                .font(.headline).foregroundStyle(.secondary)
        } else if timer.phase == .paused {
            Text("Paused").foregroundStyle(.secondary)
        } else if timer.phase == .ready && session.durationSeconds == nil {
            Text("Enter minutes, m:ss or h:mm:ss, up to \(maximumTimerHours) hours.")
                .foregroundStyle(.secondary)
        }
        if canEditDuration && session.exceedsSequenceLimit {
            Text("The rounds and breaks must fit within \(maximumTimerHours) hours.")
                .foregroundStyle(.secondary)
        }
        if timer.wakeUnavailable {
            Text("macOS could not keep the display awake.").foregroundStyle(.orange)
        }
    }

    private var rotationStatus: String {
        timer.isBreak ? "Break · round \(timer.round) of \(timer.rounds) complete"
                      : "Round \(timer.round) of \(timer.rounds)"
    }

    private func controls(besideDisplay: Bool) -> some View {
        VStack(spacing: 10) {
            if besideDisplay {
                HStack {
                    Text("Duration").foregroundStyle(.secondary).fixedSize()
                    Spacer(minLength: 8)
                    presets
                }
                durationInput
            } else {
                HStack(spacing: 8) {
                    durationInput
                    presets
                }
            }
            countdownControls(stacked: besideDisplay)
            optionControls(stacked: besideDisplay)
        }
        .frame(width: besideDisplay ? 210 : nil)
    }

    private func countdownControls(stacked: Bool) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        let buttonWidth: CGFloat? = stacked ? .infinity : nil
        return layout {
            Button(action: toggleTimer) {
                Text(primaryActionTitle).frame(maxWidth: buttonWidth)
            }
            .buttonStyle(.borderedProminent)
            .disabled(canEditDuration && (session.durationSeconds == nil || session.exceedsSequenceLimit))
            .keyboardShortcut(.space, modifiers: [])
            HStack(spacing: 8) {
                Button {
                    editingDuration = false
                    session.restart()
                } label: {
                    Text("Restart").frame(maxWidth: buttonWidth)
                }
                .disabled(canEditDuration)
                .keyboardShortcut("r", modifiers: .command)
                .help("Start the full timer or rotation again immediately.")
                Button {
                    editingDuration = false
                    session.reset()
                } label: {
                    Text("Reset").frame(maxWidth: buttonWidth)
                }
                .disabled(timer.phase == .ready)
                .help("Stop and return to the set duration.")
            }
        }
    }

    private func optionControls(stacked: Bool) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        let buttonWidth: CGFloat? = stacked ? .infinity : nil
        return layout {
            Toggle("1-minute chime", isOn: settingsBinding.warnAtMinute)
                .toggleStyle(.checkbox)
                .fixedSize()
                .frame(maxWidth: buttonWidth, alignment: .leading)
            HStack(spacing: 8) {
                Button { showOptions.toggle() } label: {
                    Text("Options…").frame(maxWidth: buttonWidth)
                }
                .popover(isPresented: $showOptions) {
                    TimerOptions(settings: settingsBinding, canEditRotation: canEditDuration)
                }
                Button { hideControls(.locked) } label: { Image(systemName: "lock") }
                    .help("Lock the timer controls.")
                    .accessibilityLabel("Lock controls")
                Button {
                    NSApp.keyWindow?.toggleFullScreen(nil)
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }
                .help("Toggle full screen.")
                .accessibilityLabel("Toggle full screen")
            }
        }
    }

    private var durationInput: some View {
        HStack(spacing: 7) {
            Button("−1 min") { adjust(by: -60) }
                .fixedSize()
                .help("Take away one minute.")
            TextField("Duration", text: settingsBinding.duration)
                .frame(width: 65)
                .multilineTextAlignment(.center)
                .accessibilityLabel("Duration")
                .help("Enter minutes, m:ss or h:mm:ss.")
                .focused($editingDuration)
                .disabled(!canEditDuration)
                .onSubmit { if canEditDuration { toggleTimer() } }
            Button("+1 min") { adjust(by: 60) }
                .fixedSize()
                .disabled(!session.canIncreaseDuration)
                .help("Add up to one minute within the \(maximumTimerHours)-hour limit.")
        }
    }

    private var presets: some View {
        Menu("Presets") {
            ForEach(Self.presetMinutes, id: \.self) { minutes in
                Button(MinuteDial.scaleLabel(for: minutes)) { setDuration(minutes * 60) }
            }
        }
        .fixedSize()
        .disabled(!canEditDuration)
    }

    private func hideControls(_ mode: HiddenControls) {
        editingDuration = false
        showOptions = false
        hiddenControls = mode
    }

    private func setDuration(_ value: Int) {
        session.setDuration(value)
        editingDuration = false
    }

    private func adjust(by delta: Int) {
        editingDuration = false
        session.adjust(by: delta)
    }

    private func toggleTimer() {
        editingDuration = false
        session.toggleRunning()
    }
}

private struct FinishStatus: View {
    private static let ageLimitMinutes = 60
    let finishedAt: ContinuousClock.Instant
    @ViewState private var elapsedMinutes: Int?

    var body: some View {
        let minutes = elapsedMinutes ?? minutesSinceFinish(at: .now)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("Time’s up").font(.headline)
            if minutes < Self.ageLimitMinutes {
                Text(minutes == 0 ? "· Just now" : "· \(minutes) min ago")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .task(id: finishedAt) {
            try? await updateElapsedMinutes()
        }
    }

    private func updateElapsedMinutes() async throws {
        let clock = ContinuousClock()
        while !Task.isCancelled {
            let minutes = minutesSinceFinish(at: clock.now)
            elapsedMinutes = minutes
            guard minutes < Self.ageLimitMinutes else { return }
            let nextMinute = finishedAt + .seconds((minutes + 1) * 60)
            try await clock.sleep(until: nextMinute)
        }
    }

    private func minutesSinceFinish(at now: ContinuousClock.Instant) -> Int {
        Int(finishedAt.duration(to: now).components.seconds / 60)
    }
}
