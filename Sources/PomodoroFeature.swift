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
        PomodoroLiveActivityManager.sync(state: state, settings: settings)
        StartedEntryLiveActivityActionHandler.syncCurrentStored()
        WidgetCenter.shared.reloadAllTimelines()
    }

    func perform(_ action: String) {
        state = PomodoroStore.perform(action: action)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

struct PomodoroView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var model = PomodoroViewModel()
    @StateObject private var rewardPoints = RewardPointsStore()
    @AppStorage("pocketLink.themeColor") private var themeColorRaw = "teal"
    @AppStorage("pocketLink.character") private var characterRaw = "bear"
    @AppStorage("pocketLink.characterDisplayMode") private var characterDisplayModeRaw = "large"
    @AppStorage("pocketLink.widgetShowCharacter") private var widgetShowCharacter = true
    @AppStorage("pocketLink.bearAccessory") private var bearAccessory = "season"
    @AppStorage("pocketLink.bearScarfColor") private var bearScarfColorRaw = "theme"
    @State private var customFocusText = ""

    private var seasonalTheme: SeasonalThemeDefinition { rewardPoints.resolvedTheme }
    private var themeColor: Color {
        switch themeColorRaw {
        case "pink": return .pink
        case "orange": return .orange
        case "purple": return .purple
        case "blue": return .blue
        case "green": return .green
        case "pastelPink": return Color(red: 0.96, green: 0.62, blue: 0.75)
        case "mint": return Color(red: 0.45, green: 0.85, blue: 0.70)
        case "lavender": return Color(red: 0.70, green: 0.62, blue: 0.95)
        case "pastelYellow": return Color(red: 0.95, green: 0.80, blue: 0.35)
        case "strawberry": return Color(red: 0.94, green: 0.38, blue: 0.52)
        case "skySoda": return Color(red: 0.30, green: 0.72, blue: 0.92)
        case "cocoa": return Color(red: 0.55, green: 0.36, blue: 0.24)
        case "grapeSoda": return Color(red: 0.58, green: 0.42, blue: 0.88)
        default: return .teal
        }
    }
    private var scarfColor: Color {
        switch bearScarfColorRaw {
        case "red": return .red
        case "pink": return .pink
        case "blue": return .blue
        case "yellow": return .yellow
        case "lavender": return Color(red: 0.72, green: 0.62, blue: 0.95)
        case "mint": return Color(red: 0.45, green: 0.85, blue: 0.70)
        case "strawberry": return Color(red: 0.98, green: 0.62, blue: 0.72)
        default: return themeColor
        }
    }
    private var inkColor: Color {
        colorScheme == .dark ? .white : Color(hex: seasonalTheme.inkHex)
    }
    private var cardColor: Color {
        colorScheme == .dark
            ? Color(red: 0.15, green: 0.14, blue: 0.20).opacity(0.94)
            : Color.white.opacity(0.92)
    }
    private var actionColor: Color {
        colorScheme == .dark ? Color(hex: seasonalTheme.accentHex) : Color(hex: seasonalTheme.inkHex)
    }
    private var showsCharacter: Bool { characterDisplayModeRaw != "hidden" }
    private var liveActivityDisplayContext: PomodoroLiveActivityDisplayContext {
        PomodoroLiveActivityDisplayContext(
            characterID: characterRaw,
            showsCharacter: showsCharacter && widgetShowCharacter,
            themeSymbol: seasonalTheme.symbol,
            accentHex: PomodoroLiveActivityDisplayContext.themeColorHex(for: themeColorRaw)
                ?? seasonalTheme.accentHex,
            inkHex: seasonalTheme.inkHex,
            backgroundHex: seasonalTheme.backgroundHex,
            photo: SurfacePhotoStore.loadSettings(.liveActivity)
                ?? PhoneWidgetStore.loadSnapshot()?.defaults.liveActivityPhoto
                ?? SurfacePhotoSettings()
        )
    }

    private let presets = [5, 10, 15, 25, 50]

    var body: some View {
        NavigationStack {
            ZStack {
                SeasonalDecorationView(theme: seasonalTheme,
                                       specialBackgroundID: rewardPoints.specialBackgroundID)
                    .ignoresSafeArea()
                themeColor.opacity(colorScheme == .dark ? 0.10 : 0.07)
                    .ignoresSafeArea()
            Form {
                if !PomodoroStore.isAppGroupAvailable {
                    Section {
                        Label("ウィジェット共有が使えないため、ポモドーロはウィジェットと連動しません。",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    .listRowBackground(cardColor)
                }
                Section {
                    HStack(spacing: 14) {
                        if showsCharacter {
                            CharacterPortrait(
                                themeColor: themeColor,
                                happy: model.state.phase == .awaitingBreak,
                                accessory: bearAccessory,
                                scarfColor: scarfColor,
                                sleeping: model.state.phase.isBreak,
                                character: characterRaw,
                                size: characterDisplayModeRaw == "small" ? 76 : 96
                            )
                        }
                        VStack(alignment: showsCharacter ? .leading : .center, spacing: 8) {
                            Label(model.state.phase.label, systemImage: seasonalTheme.symbol)
                                .font(.headline)
                                .foregroundStyle(inkColor)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(themeColor.opacity(0.20), in: Capsule())
                                .overlay(Capsule().stroke(themeColor.opacity(0.45), lineWidth: 1))
                            timerText
                                .font(.system(size: 52, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(inkColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            if model.state.completedFocusCount > 0, model.state.phase != .idle {
                                Text("\(model.state.completedFocusCount)回終わり")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(inkColor.opacity(0.78))
                            }
                            actionButtons
                        }
                        .frame(maxWidth: .infinity, alignment: showsCharacter ? .leading : .center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .listRowBackground(cardColor)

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
                            .tint(model.settings.focusMinutes == minutes ? themeColor : .gray)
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
                .listRowBackground(cardColor)

                Section("休憩") {
                    Stepper("休憩 \(model.settings.breakMinutes)分",
                            value: binding(\.breakMinutes), in: 1...120)
                    Stepper("\(model.settings.longBreakEvery)回で長い休憩",
                            value: binding(\.longBreakEvery), in: 1...20)
                    Stepper("長い休憩 \(model.settings.longBreakMinutes)分",
                            value: binding(\.longBreakMinutes), in: 1...180)
                }
                .listRowBackground(cardColor)

                Section("ロック画面") {
                    Toggle("Live Activityを表示", isOn: liveActivityBinding)
                    Toggle("未完了タスクを表示し続ける", isOn: remainingLiveActivityBinding)
                    Text("ポモドーロと開始中のタスク・サイトを、ロック画面とDynamic Islandに表示します。未完了タスクはタグにかかわらず全件表示し、サイトは含みません。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .listRowBackground(cardColor)
            }
            .scrollContentBackground(.hidden)
            .tint(themeColor)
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
                syncLiveActivity()
            }
            .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
                // Pick up widget actions and finished phases while open.
                // The Live Activity manager ignores unchanged content,
                // so this does not send an update every second.
                model.refresh()
                syncLiveActivity()
            }
            .onChange(of: model.state) { _, _ in syncLiveActivity() }
            .onChange(of: model.settings) { _, _ in syncLiveActivity() }
        }
    }

    private func syncLiveActivity() {
        PomodoroLiveActivityManager.sync(
            state: model.state,
            settings: model.settings,
            displayContext: liveActivityDisplayContext
        )
    }

    private var liveActivityBinding: Binding<Bool> {
        Binding(
            get: { model.settings.liveActivityEnabled },
            set: { enabled in update { $0.liveActivityEnabled = enabled } }
        )
    }

    private var remainingLiveActivityBinding: Binding<Bool> {
        Binding(
            get: { model.settings.remainingLiveActivityEnabled },
            set: { enabled in update { $0.remainingLiveActivityEnabled = enabled } }
        )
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
            .tint(actionColor)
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
                .tint(actionColor)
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
                .tint(actionColor)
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
