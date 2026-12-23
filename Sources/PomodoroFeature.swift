import Combine
import SwiftUI
import WidgetKit

/// In-app Pomodoro screen. The timer is independent from cards/tasks;
/// only the current session state and settings are stored (in the
/// widget App Group, shared with the Pomodoro widget).
@MainActor
final class PomodoroViewModel: ObservableObject {
    @Published private(set) var settings: PomodoroSettings
    @Published private(set) var state: PomodoroState

    init() {
        settings = PomodoroStore.loadSettings()
        state = PomodoroStore.loadEffectiveState()
    }

    func refresh() {
        settings = PomodoroStore.loadSettings()
        state = PomodoroStore.loadEffectiveState()
        PomodoroStore.schedulePhaseEndNotification(for: state)
    }

    func updateSettings(_ newSettings: PomodoroSettings) {
        settings = newSettings.normalized
        PomodoroStore.saveSettings(settings)
        WidgetCenter.shared.reloadAllTimelines()
    }

    func perform(_ action: String) {
        state = PomodoroStore.perform(action: action)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

struct PomodoroView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = PomodoroViewModel()
    @State private var customFocusText = ""

    private let presets = [5, 10, 15, 25, 50]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 8) {
                        Text(model.state.phase.label)
                            .font(.headline)
                        timerText
                            .font(.system(size: 54, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        if model.state.completedFocusCount > 0, model.state.phase != .idle {
                            Text("\(model.state.completedFocusCount)回終わり")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        actionButtons
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }

                Section("集中時間") {
                    HStack(spacing: 6) {
                        ForEach(presets, id: \.self) { minutes in
                            Button {
                                update { $0.focusMinutes = minutes }
                            } label: {
                                Text("\(minutes)分")
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .buttonStyle(.bordered)
                            .tint(model.settings.focusMinutes == minutes ? .teal : .gray)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    HStack {
                        Text("自由入力")
                        Spacer()
                        TextField("分", text: $customFocusText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 70)
                        Text("分")
                            .foregroundStyle(.secondary)
                        Button("設定") {
                            if let minutes = Int(customFocusText), (1...240).contains(minutes) {
                                update { $0.focusMinutes = minutes }
                            }
                        }
                        .disabled(Int(customFocusText).map { !(1...240).contains($0) } ?? true)
                    }
                }

                Section("休憩") {
                    Stepper("休憩 \(model.settings.breakMinutes)分",
                            value: binding(\.breakMinutes), in: 1...120)
                    Stepper("\(model.settings.longBreakEvery)回で長い休憩",
                            value: binding(\.longBreakEvery), in: 1...20)
                    Stepper("長い休憩 \(model.settings.longBreakMinutes)分",
                            value: binding(\.longBreakMinutes), in: 1...180)
                }
            }
            .navigationTitle("ポモドーロ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
            .onAppear {
                customFocusText = String(model.settings.focusMinutes)
                model.refresh()
            }
            .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
                // Pick up widget actions and finished phases while open.
                model.refresh()
            }
        }
    }

    @ViewBuilder
    private var timerText: some View {
        let state = model.state
        if state.phase.isRunningPhase, !state.isPaused, let endsAt = state.endsAt {
            Text(timerInterval: Date()...max(Date(), endsAt), countsDown: true)
        } else if state.phase.isRunningPhase {
            Text(PomodoroStore.formatRemaining(state.remainingSeconds()))
        } else if state.phase == .idle {
            Text(PomodoroStore.formatRemaining(model.settings.focusMinutes * 60))
        } else {
            Text("0:00")
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        switch model.state.phase {
        case .idle:
            Button {
                model.perform("startFocus")
            } label: {
                HStack(spacing: 6) { Image(systemName: "play.fill"); Text("始める") }
            }
            .buttonStyle(.borderedProminent)
        case .focus, .breakTime, .longBreak:
            HStack(spacing: 10) {
                Button {
                    model.perform("togglePause")
                } label: {
                    HStack(spacing: 6) { Image(systemName: model.state.isPaused ? "play.fill" : "pause.fill"); Text(model.state.isPaused ? "再開" : "一時停止") }
                }
                .buttonStyle(.bordered)
                Button(role: .destructive) {
                    model.perform("end")
                } label: {
                    HStack(spacing: 6) { Image(systemName: "stop.fill"); Text("終わる") }
                }
                .buttonStyle(.bordered)
            }
        case .awaitingBreak:
            HStack(spacing: 10) {
                Button {
                    model.perform("startBreak")
                } label: {
                    HStack(spacing: 6) { Image(systemName: "cup.and.saucer.fill"); Text("休憩する") }
                }
                .buttonStyle(.borderedProminent)
                Button {
                    model.perform("end")
                } label: {
                    HStack(spacing: 6) { Image(systemName: "stop.fill"); Text("終わる") }
                }
                .buttonStyle(.bordered)
            }
        case .awaitingFocus:
            HStack(spacing: 10) {
                Button {
                    model.perform("startFocus")
                } label: {
                    HStack(spacing: 6) { Image(systemName: "play.fill"); Text("始める") }
                }
                .buttonStyle(.borderedProminent)
                Button {
                    model.perform("end")
                } label: {
                    HStack(spacing: 6) { Image(systemName: "stop.fill"); Text("終わる") }
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func binding(_ keyPath: WritableKeyPath<PomodoroSettings, Int>) -> Binding<Int> {
        Binding(
            get: { model.settings[keyPath: keyPath] },
            set: { value in update { $0[keyPath: keyPath] = value } }
        )
    }

    private func update(_ change: (inout PomodoroSettings) -> Void) {
        var settings = model.settings
        change(&settings)
        model.updateSettings(settings)
        customFocusText = String(model.settings.focusMinutes)
    }
}
