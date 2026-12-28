import AVFoundation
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
        let previous = state
        state = PomodoroStore.loadEffectiveState()
        // Only reschedule when the state actually changed; this runs
        // every second while the screen is open, and deleting and
        // re-adding the notification each time can race its firing.
        if state != previous {
            PomodoroStore.schedulePhaseEndNotification(for: state)
        }
        PomodoroAmbientSoundPlayer.shared.sync(
            state: state, settings: settings)
    }

    func updateSettings(_ newSettings: PomodoroSettings) {
        settings = newSettings.normalized
        PomodoroStore.saveSettings(settings)
        PomodoroAmbientSoundPlayer.shared.sync(
            state: state, settings: settings)
        PomodoroLiveActivityManager.sync(state: state, settings: settings)
        StartedEntryLiveActivityActionHandler.syncCurrentStored()
        WidgetCenter.shared.reloadAllTimelines()
    }

    func perform(_ action: String) {
        state = PomodoroStore.perform(action: action)
        PomodoroAmbientSoundPlayer.shared.sync(
            state: state, settings: settings)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

struct PomodoroView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var model = PomodoroViewModel()
    @StateObject private var rewardPoints = RewardPointsStore()
    @AppStorage(AppSettings.key(.themeColor)) private var themeColorRaw = AppSettings.defaultString(.themeColor)
    @AppStorage(AppSettings.key(.character)) private var characterRaw = AppSettings.defaultString(.character)
    @AppStorage(AppSettings.key(.characterDisplayMode)) private var characterDisplayModeRaw = AppSettings.defaultString(.characterDisplayMode)
    @AppStorage(AppSettings.key(.widgetShowCharacter)) private var widgetShowCharacter = AppSettings.defaultBool(.widgetShowCharacter)
    @AppStorage(AppSettings.key(.bearAccessory)) private var bearAccessory = AppSettings.defaultString(.bearAccessory)
    @AppStorage(AppSettings.key(.bearScarfColor)) private var bearScarfColorRaw = AppSettings.defaultString(.bearScarfColor)
    @State private var customFocusText = ""
    /// The preset chosen in the dropdown. Choosing alone
    /// changes nothing; the apply button copies it into the
    /// active values. Kept apart from
    /// `settings.selectedPresetID` (the last applied one).
    @State private var pendingPresetID: UUID?
    @State private var addingPreset = false
    @State private var editingPreset: PomodoroPreset?
    @State private var deletingPreset: PomodoroPreset?
    @State private var presetNameText = ""
    @State private var previewingAmbient = false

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
        if seasonalTheme.id == SeasonalThemeCatalog.none.id { return .primary }
        if seasonalTheme.isPlain { return Color(hex: seasonalTheme.onBackgroundHex) }
        return colorScheme == .dark ? .white : Color(hex: seasonalTheme.inkHex)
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
                ?? SurfacePhotoSettings(),
            appLockDisplayRaw: AppLockStore.currentConfig()
                .effectiveWidgetDisplay.rawValue
        )
    }

    private let presets = [5, 10, 15, 25, 50]

    /// The one row of focus-time buttons, shown as is at the
    /// standard text size and inside a horizontal scroll view
    /// when the text is larger than standard.
    private var focusPresetButtons: some View {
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
    }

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
                        Label("共有不可のため、ポモドーロはウィジェットと連動しません。",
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
                            PomodoroTomatoLabel(text: model.state.phase.label, iconSize: 20)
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

                Section("プリセット") {
                    HStack(spacing: 8) {
                        Menu {
                            ForEach(model.settings.presets) { preset in
                                Button {
                                    pendingPresetID = preset.id
                                } label: {
                                    if pendingPresetID == preset.id {
                                        Label(preset.name,
                                              systemImage: "checkmark")
                                    } else {
                                        Text(preset.name)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                VStack(alignment: .leading,
                                       spacing: 1) {
                                    Text(pendingPreset?.name
                                         ?? "プリセットなし")
                                        .lineLimit(1)
                                    if let pendingPreset,
                                       pendingPreset.name
                                           != pendingPreset
                                               .defaultName {
                                        Text(pendingPreset
                                                .defaultName)
                                            .font(.caption)
                                            .foregroundStyle(
                                                .secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                                Image(systemName:
                                        "chevron.up.chevron.down")
                                    .font(.caption.weight(
                                        .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .disabled(model.settings.presets.isEmpty)
                        .accessibilityLabel("プリセットを選ぶ")
                        presetIconButton(
                            "arrow.down.circle", label: "反映",
                            disabled: pendingPreset == nil
                        ) {
                            if let pendingPreset {
                                update {
                                    $0.selectPreset(pendingPreset)
                                }
                            }
                        }
                        presetIconButton(
                            "plus", label: "追加"
                        ) {
                            presetNameText = model.settings
                                .presetFromCurrent().defaultName
                            addingPreset = true
                        }
                        presetIconButton(
                            "pencil", label: "修正",
                            disabled: pendingPreset == nil
                        ) {
                            if let pendingPreset {
                                presetNameText = pendingPreset.name
                                editingPreset = pendingPreset
                            }
                        }
                        presetIconButton(
                            "trash", label: "削除",
                            disabled: pendingPreset == nil,
                            destructive: true
                        ) {
                            deletingPreset = pendingPreset
                        }
                    }
                    Text(presetCaption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .listRowBackground(cardColor)

                Section("集中時間") {
                    // Larger than standard, the five buttons no
                    // longer fit the row, so the same row scrolls
                    // sideways instead of squeezing them.
                    if dynamicTypeSize.isLargerThanStandard {
                        ScrollView(.horizontal, showsIndicators: false) {
                            focusPresetButtons
                        }
                    } else {
                        focusPresetButtons
                            .frame(maxWidth: .infinity)
                    }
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

                Section("自動開始") {
                    Toggle("集中が終わったら休憩を始める",
                           isOn: boolBinding(\.autoStartBreakAfterFocus))
                    Toggle("休憩が終わったら集中を始める",
                           isOn: boolBinding(\.autoStartFocusAfterBreak))
                }
                .listRowBackground(cardColor)

                Section("環境音") {
                    HStack(spacing: 8) {
                        Picker("集中中の環境音",
                               selection: ambientBinding) {
                            ForEach(PomodoroAmbientSound.allCases,
                                    id: \.self) {
                                Text($0.label).tag($0)
                            }
                        }
                        Button {
                            toggleAmbientPreview()
                        } label: {
                            Image(systemName: previewingAmbient
                                  ? "stop.circle.fill"
                                  : "play.circle.fill")
                                .font(.title3)
                        }
                        .buttonStyle(.borderless)
                        .disabled(model.settings.ambientSound
                                  == .none)
                        .accessibilityLabel(
                            previewingAmbient
                                ? "試し聴きを止める"
                                : "環境音を試し聴きする")
                    }
                    Text("集中中だけ流れます。再生アイコンで試し聴きできます。")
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
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
            .onAppear {
                customFocusText = String(model.settings.focusMinutes)
                if pendingPresetID == nil {
                    pendingPresetID =
                        model.settings.selectedPresetID
                        ?? model.settings.presets.first?.id
                }
                model.refresh()
                syncLiveActivity()
            }
            .onDisappear {
                if previewingAmbient {
                    previewingAmbient = false
                    PomodoroAmbientSoundPlayer.shared
                        .stopPreview()
                }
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
            .alert("プリセットを追加",
                   isPresented: $addingPreset) {
                TextField("名前", text: $presetNameText)
                Button("追加") {
                    let name = presetNameText
                        .trimmingCharacters(
                            in: .whitespacesAndNewlines)
                    var addedID: UUID?
                    update { settings in
                        let preset = settings.presetFromCurrent(
                            name: name.isEmpty ? nil : name)
                        settings.presets.append(preset)
                        settings.selectedPresetID = preset.id
                        addedID = preset.id
                    }
                    pendingPresetID = addedID
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("今の時間・自動開始・環境音を登録します。")
            }
            .alert("プリセットを修正",
                   isPresented: Binding(
                    get: { editingPreset != nil },
                    set: { if !$0 { editingPreset = nil } })) {
                TextField("名前", text: $presetNameText)
                Button("保存") {
                    if let preset = editingPreset {
                        let name = presetNameText
                            .trimmingCharacters(
                                in: .whitespacesAndNewlines)
                        update { settings in
                            if let index = settings.presets
                                .firstIndex(
                                    where: { $0.id == preset.id }) {
                                settings.presets[index] =
                                    settings.presetFromCurrent(
                                        id: preset.id,
                                        name: name.isEmpty
                                            ? nil : name)
                                settings.selectedPresetID =
                                    preset.id
                            }
                        }
                    }
                    editingPreset = nil
                }
                Button("キャンセル", role: .cancel) {
                    editingPreset = nil
                }
            } message: {
                Text("今の時間・自動開始・環境音で上書きします。")
            }
            .confirmationDialog(
                "プリセットを削除しますか？",
                isPresented: Binding(
                    get: { deletingPreset != nil },
                    set: { if !$0 { deletingPreset = nil } }),
                titleVisibility: .visible
            ) {
                Button("削除", role: .destructive) {
                    if let preset = deletingPreset {
                        deletePreset(preset)
                    }
                    deletingPreset = nil
                }
                Button("キャンセル", role: .cancel) {
                    deletingPreset = nil
                }
            } message: {
                Text(deletingPreset?.name ?? "")
            }
        }
    }

    private func syncLiveActivity() {
        PomodoroLiveActivityManager.sync(
            state: model.state,
            settings: model.settings,
            displayContext: liveActivityDisplayContext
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
                    HStack(spacing: 6) { Image(systemName: model.state.isPaused ? "play.fill" : "pause.fill"); Text(model.state.isPaused ? "再開" : "停止") }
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

    private var pendingPreset: PomodoroPreset? {
        model.settings.presets.first {
            $0.id == pendingPresetID
        } ?? model.settings.selectedPreset
            ?? model.settings.presets.first
    }

    private var presetCaption: String {
        guard let pendingPreset else {
            return "＋で今の設定を登録できます。"
        }
        if pendingPreset.id
            != model.settings.selectedPresetID {
            return "選んだだけでは変わりません。反映で切り替えます。"
        }
        if !model.settings.activeValuesMatchSelectedPreset {
            return "今の設定はプリセットと違います。修正で上書きできます。"
        }
        return "時間・自動開始・環境音の組み合わせです。"
    }

    private func presetIconButton(
        _ systemImage: String, label: String,
        disabled: Bool = false, destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(destructive ? Color.red : themeColor)
        .disabled(disabled)
        .accessibilityLabel(label)
    }

    private func toggleAmbientPreview() {
        if previewingAmbient {
            previewingAmbient = false
            PomodoroAmbientSoundPlayer.shared.stopPreview()
        } else if model.settings.ambientSound != .none {
            previewingAmbient = true
            PomodoroAmbientSoundPlayer.shared.preview(
                model.settings.ambientSound)
        }
    }

    private func deletePreset(_ preset: PomodoroPreset) {
        update { settings in
            settings.presets.removeAll { $0.id == preset.id }
            if settings.selectedPresetID == preset.id {
                // Keep the active values as they are; the
                // applied selection simply goes away.
                settings.selectedPresetID = nil
            }
        }
        pendingPresetID = model.settings.selectedPresetID
            ?? model.settings.presets.first?.id
    }

    private func boolBinding(
        _ keyPath: WritableKeyPath<PomodoroSettings, Bool>
    ) -> Binding<Bool> {
        Binding(
            get: { model.settings[keyPath: keyPath] },
            set: { value in update { $0[keyPath: keyPath] = value } }
        )
    }

    private var ambientBinding: Binding<PomodoroAmbientSound> {
        Binding(
            get: { model.settings.ambientSound },
            set: { value in
                update { $0.ambientSound = value }
                if previewingAmbient {
                    if value == .none {
                        previewingAmbient = false
                        PomodoroAmbientSoundPlayer.shared
                            .stopPreview()
                    } else {
                        PomodoroAmbientSoundPlayer.shared
                            .preview(value)
                    }
                }
            }
        )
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

/// Ambient sound for focus phases, synthesized from noise so
/// no audio files (and no third-party recordings) are bundled:
/// rain, waves, wind, a stream, forest birds, white noise, a
/// campfire, cafe murmur (plain, rainy and lively) and a
/// library are all shaped noise with slow level changes and
/// small synthesized events (chirps, crackles, clinks, page
/// swishes); no voices or recordings are reproduced. Plays
/// only while a focus phase is running and not
/// paused. The playback audio session with mixWithOthers
/// keeps it going in the background (UIBackgroundModes audio)
/// without stopping other apps' audio; it does ignore the
/// silent switch, like other background audio. A work item at
/// the phase end re-syncs, so the sound stops (or follows an
/// auto-started phase) even while the app stays backgrounded.
/// After an auto-started focus that follows a break with no
/// sound playing, the app may be suspended and the sound only
/// resumes on the next foreground sync; the timer state
/// itself still advances by the clock.
@MainActor
final class PomodoroAmbientSoundPlayer {
    static let shared = PomodoroAmbientSoundPlayer()

    private var engine: AVAudioEngine?
    private var currentSound: PomodoroAmbientSound = .none
    private var phaseEndWorkItem: DispatchWorkItem?
    /// A sound being previewed from the settings row. It
    /// plays outside a focus phase until stopped, the
    /// screen closes, or a running focus phase takes over
    /// with its own sound.
    private var previewSound: PomodoroAmbientSound = .none

    private init() {}

    func sync(state: PomodoroState, settings: PomodoroSettings) {
        let shouldPlay = settings.ambientSound != .none
            && state.phase == .focus && !state.isPaused
        if shouldPlay {
            previewSound = .none
        } else if previewSound != .none {
            // A preview is playing on purpose; the periodic
            // sync must not stop it.
            if currentSound != previewSound
                || engine?.isRunning != true {
                start(previewSound)
            }
            return
        }
        phaseEndWorkItem?.cancel()
        phaseEndWorkItem = nil
        if shouldPlay {
            if currentSound != settings.ambientSound
                || engine?.isRunning != true {
                start(settings.ambientSound)
            }
            if let endsAt = state.endsAt {
                let workItem = DispatchWorkItem { [weak self] in
                    Task { @MainActor in
                        guard let self else { return }
                        let state = PomodoroStore.loadEffectiveState()
                        PomodoroStore.schedulePhaseEndNotification(
                            for: state)
                        self.sync(
                            state: state,
                            settings: PomodoroStore.loadSettings())
                    }
                }
                phaseEndWorkItem = workItem
                DispatchQueue.main.asyncAfter(
                    deadline: .now()
                        + max(0, endsAt.timeIntervalSinceNow) + 0.1,
                    execute: workItem)
            }
        } else {
            stop()
        }
    }

    /// Plays a sound for preview from the ambient row,
    /// whatever the timer is doing.
    func preview(_ sound: PomodoroAmbientSound) {
        guard sound != .none else {
            stopPreview()
            return
        }
        previewSound = sound
        if currentSound != sound || engine?.isRunning != true {
            start(sound)
        }
    }

    func stopPreview() {
        previewSound = .none
        // Hand back to the timer's own rule: a running
        // focus phase keeps its sound, anything else stops.
        syncCurrent()
    }

    /// Re-reads the store and syncs; for entrances outside the
    /// Pomodoro screen (launch, foreground, widget actions).
    func syncCurrent() {
        sync(
            state: PomodoroStore.loadEffectiveState(),
            settings: PomodoroStore.loadSettings())
    }

    private func start(_ sound: PomodoroAmbientSound) {
        stop()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            return
        }
        let engine = AVAudioEngine()
        let format = AVAudioFormat(
            standardFormatWithSampleRate: 44_100, channels: 1)!
        let generator = AmbientNoiseGenerator(sound: sound)
        let source = AVAudioSourceNode { _, _, frameCount, audioBufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            for buffer in buffers {
                guard let samples = buffer.mData?
                    .assumingMemoryBound(to: Float.self) else { continue }
                for frame in 0..<Int(frameCount) {
                    samples[frame] = generator.nextSample()
                }
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0.5
        do {
            try engine.start()
        } catch {
            return
        }
        self.engine = engine
        currentSound = sound
    }

    private func stop() {
        engine?.stop()
        engine = nil
        currentSound = .none
    }
}

/// Per-sample noise shaping for the ambient sounds. Called on
/// the audio render thread; all state is plain values touched
/// only there.
private final class AmbientNoiseGenerator {
    private let sound: PomodoroAmbientSound
    private var lowPass: Float = 0
    private var slowerLowPass: Float = 0
    private var murmurLowPass: Float = 0
    private var murmurSlower: Float = 0
    private var impulse: Float = 0
    private var clinkPhase: Double = 0
    private var clinkLevel: Float = 0
    private var clinkFrequency: Double = 2_400
    private var swishLevel: Float = 0
    private var phase: Double = 0
    private var randomState: UInt64 = 0x9E3779B97F4A7C15

    init(sound: PomodoroAmbientSound) {
        self.sound = sound
    }

    private func whiteNoise() -> Float {
        // xorshift64*: deterministic, no allocation, no locking.
        randomState ^= randomState >> 12
        randomState ^= randomState << 25
        randomState ^= randomState >> 27
        let value = (randomState &* 0x2545F4914F6CDD1D) >> 40
        return Float(value) / Float(1 << 23) - 1
    }

    /// A second, decorrelated noise value for event
    /// triggers, derived from the same generator state.
    private func triggerNoise() -> Float {
        whiteNoise()
    }

    private func rainSample(_ white: Float) -> Float {
        lowPass += 0.18 * (white - lowPass)
        let patter = 0.9 + 0.1 * Float(sin(phase * 2 * .pi * 0.7))
        return lowPass * 0.55 * patter
    }

    private func windSample(_ white: Float) -> Float {
        lowPass += 0.05 * (white - lowPass)
        slowerLowPass += 0.004 * (white - slowerLowPass)
        let wander = 0.55 + 0.45 * Float(
            sin(phase * 2 * .pi * 0.07)
                * sin(phase * 2 * .pi * 0.023 + 1.3))
        return (lowPass - slowerLowPass) * 1.6 * wander
    }

    /// Cafe murmur: slow, voice-band shaped noise with a
    /// wandering level and occasional soft clinks. No
    /// actual voices are synthesized; it reads as distant
    /// bustle. `liveliness` raises the level, the wander
    /// speed and how often clinks happen.
    private func cafeSample(
        _ white: Float, liveliness: Float
    ) -> Float {
        murmurLowPass += 0.03 * (white - murmurLowPass)
        murmurSlower += 0.003 * (white - murmurSlower)
        let wanderSpeed = 0.11 + 0.10 * Double(liveliness)
        let wander = 0.65 + 0.35 * Float(
            sin(phase * 2 * .pi * wanderSpeed)
                * sin(phase * 2 * .pi * 0.041 + 0.7))
        var sample = (murmurLowPass - murmurSlower)
            * (1.5 + 0.9 * liveliness) * wander
        // Occasional cup/dish clink: a short decaying sine.
        if clinkLevel < 0.001,
           triggerNoise() > 0.99994 - 0.00004 * liveliness {
            clinkLevel = 0.10 + 0.06 * liveliness
            clinkFrequency = 1_800
                + Double(abs(triggerNoise())) * 2_200
            clinkPhase = 0
        }
        if clinkLevel >= 0.001 {
            clinkPhase += clinkFrequency / 44_100
            sample += clinkLevel
                * Float(sin(clinkPhase * 2 * .pi))
            clinkLevel *= 0.99955
        }
        return sample
    }

    func nextSample() -> Float {
        let white = whiteNoise()
        phase += 1.0 / 44_100.0
        let sample: Float
        switch sound {
        case .none:
            sample = 0
        case .rain:
            // Softened hiss with a faint patter wobble.
            sample = rainSample(white)
        case .waves:
            // Deep noise swelling roughly every nine seconds.
            lowPass += 0.012 * (white - lowPass)
            slowerLowPass += 0.002 * (lowPass - slowerLowPass)
            let swell = 0.45 + 0.55 * Float(
                0.5 + 0.5 * sin(phase * 2 * .pi / 9 - .pi / 2))
            sample = slowerLowPass * 28 * swell
        case .wind:
            // Band-shaped noise with a slow wandering level.
            sample = windSample(white)
        case .stream:
            // Brighter, bubbling water: band noise whose
            // level ripples faster than rain.
            lowPass += 0.09 * (white - lowPass)
            slowerLowPass += 0.008 * (white - slowerLowPass)
            let ripple = 0.75 + 0.25 * Float(
                sin(phase * 2 * .pi * 1.7)
                    * sin(phase * 2 * .pi * 0.43 + 2.1))
            sample = (lowPass - slowerLowPass) * 1.15 * ripple
        case .forest:
            // Soft wind under occasional bird chirps: short
            // sine sweeps in a repeating, sparse pattern.
            var value = windSample(white) * 0.45
            let cycle = phase.truncatingRemainder(
                dividingBy: 7.3)
            if cycle < 0.55 {
                let chirpTime = cycle
                    .truncatingRemainder(dividingBy: 0.18)
                if chirpTime < 0.11 {
                    let envelope = Float(
                        sin(chirpTime / 0.11 * .pi))
                    let frequency = 2_600
                        + 900 * sin(chirpTime / 0.11 * .pi)
                    value += 0.045 * envelope * Float(
                        sin(phase * 2 * .pi * frequency))
                }
            }
            sample = value
        case .whiteNoise:
            sample = white * 0.22
        case .campfire:
            // Low rumble with random crackle impulses.
            lowPass += 0.008 * (white - lowPass)
            if triggerNoise() > 0.99982 {
                impulse = 0.35
                    + 0.4 * abs(triggerNoise())
            }
            impulse *= 0.996
            let crackle = impulse * white
            let flicker = 0.8 + 0.2 * Float(
                sin(phase * 2 * .pi * 0.31)
                    * sin(phase * 2 * .pi * 0.13 + 1.1))
            sample = lowPass * 9 * flicker + crackle * 0.5
        case .cafe:
            sample = cafeSample(white, liveliness: 0.35)
        case .rainyCafe:
            // Rain on the window over a quieter murmur.
            sample = rainSample(white) * 0.75
                + cafeSample(white, liveliness: 0.2) * 0.8
        case .library:
            // Near-silence: faint room tone and an
            // occasional soft page swish.
            lowPass += 0.01 * (white - lowPass)
            if swishLevel < 0.001, triggerNoise() > 0.99997 {
                swishLevel = 0.16
            }
            swishLevel *= 0.99988
            slowerLowPass += 0.06 * (white - slowerLowPass)
            sample = lowPass * 2.2
                + slowerLowPass * swishLevel
        case .livelyCafe:
            sample = cafeSample(white, liveliness: 1)
        }
        return min(0.9, max(-0.9, sample))
    }
}
