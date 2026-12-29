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
    @Published private(set) var records: [PomodoroRecord] = []

    init() {
        // Opening the screen is a reconciliation entrance:
        // an auto-started phase is saved and synced to every
        // surface, not only shown here.
        let result = PomodoroSyncCoordinator.reconcile(
            source: "ポモドーロ画面")
        settings = result.settings
        state = result.state
        records = PomodoroStore.loadRecords()
    }

    func refresh() {
        // Runs every second while the screen is open. The
        // coordinator only re-syncs when the phase actually
        // changed, so the phase-end notification is not
        // deleted and re-added each second (which could race
        // its firing); the ambient player sync stays
        // idempotent inside it.
        let result = PomodoroSyncCoordinator.reconcile(
            source: "ポモドーロ画面")
        // Assigning the same values every second rebuilt
        // the whole form and could make the start button
        // feel frozen. Only publish actual changes; the
        // countdown text itself is rendered by iOS.
        if result.settings != settings {
            settings = result.settings
        }
        if result.state != state {
            // Records only grow when a phase rolls over;
            // a state change without a phase / count change
            // (pause, resume) does not re-read them all.
            let mayHaveRecorded =
                result.state.phase != state.phase
                || result.state.completedFocusCount
                    != state.completedFocusCount
            state = result.state
            if mayHaveRecorded {
                records = PomodoroStore.loadRecords()
            }
        }
    }

    func refreshRecords() {
        records = PomodoroStore.loadRecords()
    }

    func deleteRecords(_ recordsToDelete: [PomodoroRecord]) {
        PomodoroStore.deleteRecords(
            ids: recordsToDelete.map(\.id))
        records = PomodoroStore.loadRecords()
    }

    func restoreRecords(_ recordsToRestore: [PomodoroRecord]) {
        PomodoroStore.restoreRecords(recordsToRestore)
        records = PomodoroStore.loadRecords()
    }

    func updateSettings(_ newSettings: PomodoroSettings) {
        settings = newSettings.normalized
        // Saving settings reconciles through the coordinator
        // (notification, ambient, Live Activity, widgets,
        // Watch). The started-entry activity keeps its own
        // sync because its content is not Pomodoro's.
        PomodoroStore.saveSettings(settings)
        state = PomodoroStore.loadEffectiveState()
        StartedEntryLiveActivityActionHandler.syncCurrentStored()
    }

    func perform(_ action: String) {
        // perform reconciles through the coordinator.
        // Settings do not change here (the per-second
        // refresh picks up outside changes), and records
        // only grow when a step finishes, so starting,
        // pausing and resuming do not re-read them all.
        let mayRecord = action == "end"
            || action == "startBreak"
            || (action == "startFocus"
                && state.phase == .awaitingFocus)
        let newState = PomodoroStore.perform(action: action)
        if newState != state { state = newState }
        if mayRecord {
            let newRecords = PomodoroStore.loadRecords()
            if newRecords != records { records = newRecords }
        }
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
    /// Downloaded ambient kinds, refreshed when the
    /// screen appears and after download / delete.
    @State private var downloadedAmbientSounds:
        Set<PomodoroAmbientSound> = []
    @State private var downloadingAmbientSounds:
        Set<PomodoroAmbientSound> = []
    @State private var ambientDownloadError: String?
    /// Whether AlarmKit may currently schedule, for the
    /// note under the phase-end announcement choices.
    /// Nil before iOS 26, where the alarm kind cannot
    /// ring at all.
    @State private var endAlarmAuthorized: Bool?
    @State private var showingRecords = false
    /// Last appearance context this screen synced with.
    /// State/settings changes are already reconciled by
    /// the coordinator inside the operation, so this
    /// screen only re-syncs when the appearance it adds
    /// (character, theme, photo, lock display) changes.
    @State private var lastSyncedContext:
        PomodoroLiveActivityDisplayContext?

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

                Section("終了時の知らせ") {
                    endAlertRows(
                        title: "集中が終わったとき",
                        soundTitle: "集中終了の音",
                        alert: model.settings
                            .effectiveFocusEndAlert,
                        keyPath: \.focusEndAlert)
                    endAlertRows(
                        title: "休憩が終わったとき",
                        soundTitle: "休憩終了の音",
                        alert: model.settings
                            .effectiveBreakEndAlert,
                        keyPath: \.breakEndAlert)
                    Text("音だけ鳴らすは、アプリが動いているときだけ鳴ります。アプリが止められていると鳴らないことがあります。通常通知と音だけ鳴らすは通知全体スイッチに従い、マナーモードでも音源を鳴らすは通知全体がオフでも鳴ります。マナーモードでも鳴らす場合はアラーム表示と停止ボタンが出て、止めるまで音が繰り返されることがあります。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if model.settings.effectiveFocusEndAlert.mode
                            == .alarm
                        || model.settings.effectiveBreakEndAlert.mode
                            == .alarm {
                        Text(endAlarmNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(cardColor)

                Section("環境音") {
                    HStack(spacing: 8) {
                        Picker("集中中の環境音",
                               selection: ambientBinding) {
                            // Only 「なし」 and downloaded
                            // kinds can be chosen. A current
                            // selection that is not
                            // downloaded (preset applied, or
                            // carried over) stays listed so
                            // the choice itself is kept.
                            ForEach(selectableAmbientSounds,
                                    id: \.self) {
                                Text($0.label).tag($0)
                            }
                        }
                        // The preview button beside the picker
                        // makes the automatic style a menu.
                        // With this many sounds, that menu can
                        // open around a lower choice such as
                        // campfire and leave the first choices
                        // unreachable. A pushed list always
                        // scrolls back to 「なし」.
                        .pickerStyle(.navigationLink)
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
                                  == .none
                                  || !downloadedAmbientSounds
                                    .contains(model.settings
                                        .ambientSound))
                        .accessibilityLabel(
                            previewingAmbient
                                ? "試し聴きを止める"
                                : "環境音を試し聴きする")
                    }
                    if model.settings.ambientSound != .none,
                       !downloadedAmbientSounds.contains(
                           model.settings.ambientSound) {
                        Text("選択中の「\(model.settings.ambientSound.label)」は未ダウンロードのため鳴りません。下のダウンロードアイコンで取得すると鳴るようになります。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    ForEach(PomodoroAmbientSound
                                .downloadableCases,
                            id: \.self) { sound in
                        ambientDownloadRow(sound)
                    }
                    if let ambientDownloadError {
                        Text(ambientDownloadError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    Text("集中中だけ流れます。ダウンロードした環境音だけ選べて、再生アイコンで試し聴きできます。")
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
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        model.refreshRecords()
                        showingRecords = true
                    } label: {
                        Image(systemName: "list.bullet.rectangle")
                    }
                    .accessibilityLabel("記録一覧")
                }
            }
            .sheet(isPresented: $showingRecords) {
                PomodoroRecordListView(model: model)
            }
            .onAppear {
                customFocusText = String(model.settings.focusMinutes)
                if pendingPresetID == nil {
                    pendingPresetID =
                        model.settings.selectedPresetID
                        ?? model.settings.presets.first?.id
                }
                model.refresh()
                downloadedAmbientSounds =
                    PomodoroAmbientDownloadStore
                        .downloadedSounds()
                endAlarmAuthorized = PomodoroStore
                    .endAlarmAuthorizationGranted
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
                // Pick up widget actions and finished phases
                // while open. Do not also sync the Live
                // Activity here: refresh reconciles a phase
                // change, and onChange below syncs the new
                // state/settings. The extra every-second sync
                // queued diagnostic writes and ActivityKit
                // work behind the start button.
                model.refresh()
            }
            // Appearance changes only: state/settings are
            // reconciled by the operation itself.
            .onChange(of: liveActivityDisplayContext) {
                _, _ in syncLiveActivity()
            }
            .alert("プリセットを追加",
                   isPresented: $addingPreset) {
                TextField("名前", text: $presetNameText)
                Button("追加") {
                    var addedID: UUID?
                    update { settings in
                        addedID = settings
                            .addPresetFromCurrent(
                                name: presetNameText)?.id
                    }
                    if let addedID {
                        pendingPresetID = addedID
                    }
                }
                .disabled(addingPresetNameHasConflict)
                Button("キャンセル", role: .cancel) {}
            } message: {
                if addingPresetNameHasConflict {
                    Text("同じ名前のプリセットがあります。別の名前を入力してください。")
                } else {
                    Text("今の時間・自動開始・環境音・終了時の知らせを登録します。")
                }
            }
            .alert("プリセットを修正",
                   isPresented: Binding(
                    get: { editingPreset != nil },
                    set: { if !$0 { editingPreset = nil } })) {
                TextField("名前", text: $presetNameText)
                Button("保存") {
                    if let preset = editingPreset {
                        update { settings in
                            settings.updatePresetFromCurrent(
                                id: preset.id,
                                name: presetNameText)
                        }
                    }
                    editingPreset = nil
                }
                .disabled(editingPresetNameHasConflict)
                Button("キャンセル", role: .cancel) {
                    editingPreset = nil
                }
            } message: {
                if editingPresetNameHasConflict {
                    Text("同じ名前のプリセットがあります。別の名前を入力してください。")
                } else {
                    Text("今の時間・自動開始・環境音・終了時の知らせで上書きします。")
                }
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
        // Same coordinator, with this screen's appearance
        // context for the Live Activity. Skipped when the
        // context is unchanged: the operation itself has
        // already reconciled the state.
        let context = liveActivityDisplayContext
        guard context != lastSyncedContext else { return }
        lastSyncedContext = context
        PomodoroSyncCoordinator.reconcile(
            source: "ポモドーロ画面",
            displayContext: context)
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

    private var addingPresetNameHasConflict: Bool {
        model.settings.hasPresetNameConflict(presetNameText)
    }

    private var editingPresetNameHasConflict: Bool {
        guard let editingPreset else { return false }
        return model.settings.hasPresetNameConflict(
            presetNameText, editingPresetID: editingPreset.id)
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
        return "時間・自動開始・環境音・終了時の知らせの組み合わせです。"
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

    /// The two rows for one phase end, through the
    /// shared announcement rows the time-signal editor
    /// also uses.
    @ViewBuilder
    private func endAlertRows(
        title: String,
        soundTitle: String,
        alert: PomodoroEndAlertSettings,
        keyPath: WritableKeyPath<
            PomodoroSettings, PomodoroEndAlertSettings?>
    ) -> some View {
        AnnouncementSettingsRows(
            title: title,
            soundTitle: soundTitle,
            alert: Binding(
                get: {
                    model.settings[keyPath: keyPath] ?? .default
                },
                set: { newValue in
                    update { settings in
                        settings[keyPath: keyPath] = newValue
                    }
                }),
            onModeChanged: { mode in
                if mode == .alarm {
                    // Ask at choosing time, so the prompt
                    // does not first appear at a phase end.
                    Task { @MainActor in
                        endAlarmAuthorized = await PomodoroStore
                            .requestEndAlarmAuthorization()
                        // Authorization may have just been
                        // granted for a running phase whose
                        // alarm could not be reserved yet.
                        PomodoroSyncCoordinator.reconcile(
                            source: "終了アラーム許可",
                            forceSync: true)
                    }
                }
            })
    }

    private var endAlarmNote: String {
        AnnouncementAlarmScheduler.authorizationNote(
            granted: endAlarmAuthorized)
    }

    private func toggleAmbientPreview() {
        if previewingAmbient {
            previewingAmbient = false
            PomodoroAmbientSoundPlayer.shared.stopPreview()
        } else if model.settings.ambientSound != .none,
                  downloadedAmbientSounds.contains(
                      model.settings.ambientSound) {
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

    /// 「なし」, the downloaded kinds, and the current
    /// selection even when it is not downloaded yet.
    private var selectableAmbientSounds:
        [PomodoroAmbientSound] {
        PomodoroAmbientSound.allCases.filter {
            $0 == .none
                || downloadedAmbientSounds.contains($0)
                || $0 == model.settings.ambientSound
        }
    }

    private func ambientDownloadRow(
        _ sound: PomodoroAmbientSound
    ) -> some View {
        HStack(spacing: 8) {
            Text(sound.label)
            Spacer(minLength: 0)
            if downloadingAmbientSounds.contains(sound) {
                ProgressView()
            } else if downloadedAmbientSounds
                        .contains(sound) {
                Button {
                    deleteAmbientSound(sound)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(
                    "\(sound.label)を削除する")
            } else {
                Button {
                    downloadAmbientSound(sound)
                } label: {
                    Image(systemName:
                            "arrow.down.circle")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(
                    "\(sound.label)をダウンロードする")
            }
        }
    }

    private func downloadAmbientSound(
        _ sound: PomodoroAmbientSound
    ) {
        ambientDownloadError = nil
        downloadingAmbientSounds.insert(sound)
        Task { @MainActor in
            do {
                try await PomodoroAmbientDownloadStore
                    .download(sound)
                downloadedAmbientSounds =
                    PomodoroAmbientDownloadStore
                        .downloadedSounds()
            } catch {
                ambientDownloadError =
                    "\(sound.label)をダウンロードできませんでした。通信状態を確認して、もう一度お試しください。"
            }
            downloadingAmbientSounds.remove(sound)
        }
    }

    private func deleteAmbientSound(
        _ sound: PomodoroAmbientSound
    ) {
        PomodoroAmbientSoundPlayer.shared
            .stopIfPlaying(sound)
        if previewingAmbient,
           model.settings.ambientSound == sound {
            previewingAmbient = false
        }
        PomodoroAmbientDownloadStore.delete(sound)
        downloadedAmbientSounds =
            PomodoroAmbientDownloadStore.downloadedSounds()
        // Deleting the selected kind keeps the selection,
        // the same as applying a preset whose sound is not
        // downloaded: it stays silent, the settings screen
        // shows the download guidance, and downloading it
        // again makes it play as selected.
    }

    private var ambientBinding: Binding<PomodoroAmbientSound> {
        Binding(
            get: { model.settings.ambientSound },
            set: { value in
                // Undownloaded kinds cannot be chosen here;
                // a preset can still carry one in.
                guard value == .none
                    || downloadedAmbientSounds
                        .contains(value) else { return }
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

/// Finished Pomodoro steps, newest first, one step per row.
/// Deleting is a left swipe with a five-second undo, the same
/// shape as the other lists.
struct PomodoroRecordListView: View {
    @ObservedObject var model: PomodoroViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var deletedRecords: [PomodoroRecord] = []
    @State private var showsDeleteDisplayedConfirmation = false
    @State private var undoToken = UUID()
    /// Search conditions, state only: never saved as a
    /// setting, so reset and backup are unchanged. Every
    /// opening starts from the last seven days (today and
    /// the six days before it) and no step chosen, which
    /// shows every step.
    @State private var rangeStart: Date =
        DateRangeFilter.lastSevenDays(endingOn: Date()).first
    @State private var rangeEnd: Date =
        DateRangeFilter.lastSevenDays(endingOn: Date()).second
    @State private var selectedPhases: Set<PomodoroPhase> = []
    /// Condition area starts folded to one summary line
    /// every opening; the open state is not saved.
    @State private var showsConditions = false

    private var conditionSummary: (range: String, phases: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d"
        let range = "\(formatter.string(from: rangeStart))"
            + "〜\(formatter.string(from: rangeEnd))"
        let phases = selectedPhases.isEmpty
            ? "全ステップ"
            : [PomodoroPhase.focus, .breakTime, .longBreak]
                .filter { selectedPhases.contains($0) }
                .map(\.label)
                .joined(separator: "/")
        return (range, phases)
    }

    private var filteredRecords: [PomodoroRecord] {
        let filter = DateRangeFilter(
            first: rangeStart, second: rangeEnd)
        return model.records.filter { record in
            filter.contains(day: record.startedAt)
                && (selectedPhases.isEmpty
                    || selectedPhases.contains(record.phase))
        }
    }

    /// The search conditions win first: the day dividers
    /// only split the already-filtered records, by the
    /// actual calendar day each step started (no
    /// day-boundary adjustment), newest day first. The
    /// count on each divider is the filtered count for
    /// that day. Order inside a day stays as filtered.
    private struct RecordGroup: Identifiable {
        let day: Date
        let records: [PomodoroRecord]
        var id: Date { day }
    }

    private var groupedRecords: [RecordGroup] {
        var byDay: [Date: [PomodoroRecord]] = [:]
        for record in filteredRecords {
            let day = Calendar.current.startOfDay(
                for: record.startedAt)
            byDay[day, default: []].append(record)
        }
        return byDay.keys.sorted(by: >).map { day in
            RecordGroup(day: day, records: byDay[day] ?? [])
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        showsConditions.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Text(conditionSummary.range)
                                .lineLimit(1)
                                .fixedSize(
                                    horizontal: true,
                                    vertical: false)
                            Text("・\(conditionSummary.phases)")
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 0)
                            Text("\(filteredRecords.count)件")
                                .lineLimit(1)
                                .fixedSize(
                                    horizontal: true,
                                    vertical: false)
                            Image(systemName: showsConditions
                                  ? "chevron.up"
                                  : "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        "検索条件 \(conditionSummary.range) \(conditionSummary.phases) \(filteredRecords.count)件")
                    .accessibilityHint(showsConditions
                        ? "タップで条件を閉じる"
                        : "タップで条件を開く")
                    if showsConditions {
                    DateRangeFilterRow(first: $rangeStart,
                                       second: $rangeEnd)
                    HStack(spacing: 6) {
                        ForEach(
                            [PomodoroPhase.focus, .breakTime,
                             .longBreak],
                            id: \.self
                        ) { phase in
                            Button {
                                if selectedPhases.contains(phase) {
                                    selectedPhases.remove(phase)
                                } else {
                                    selectedPhases.insert(phase)
                                }
                            } label: {
                                Text(phase.label)
                                    .lineLimit(1)
                            }
                            .buttonStyle(.bordered)
                            .tint(selectedPhases.contains(phase)
                                  ? .accentColor : .gray)
                            .accessibilityLabel(
                                "\(phase.label)を\(selectedPhases.contains(phase) ? "検索条件から外す" : "検索条件に入れる")")
                        }
                        Spacer(minLength: 0)
                        Button("条件を消す", role: .destructive) {
                            let range = DateRangeFilter
                                .lastSevenDays(endingOn: Date())
                            rangeStart = range.first
                            rangeEnd = range.second
                            selectedPhases = []
                        }
                        .buttonStyle(.borderless)
                        .lineLimit(1)
                    }
                    if selectedPhases.isEmpty {
                        Text("ステップ指定なし（すべて表示）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Text("\(filteredRecords.count)件表示中")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button("表示中を全部消す",
                               role: .destructive) {
                            showsDeleteDisplayedConfirmation = true
                        }
                        .buttonStyle(.borderless)
                        .lineLimit(1)
                        .disabled(filteredRecords.isEmpty)
                    }
                    }
                }
                if filteredRecords.isEmpty {
                    Section {
                        Text(model.records.isEmpty
                             ? "まだ記録がありません"
                             : "条件に合う記録はありません")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(groupedRecords) { group in
                        Section {
                            ForEach(group.records) { record in
                                recordRow(record)
                                    .swipeActions(
                                        edge: .trailing,
                                        allowsFullSwipe: true
                                    ) {
                                        Button(role: .destructive) {
                                            delete(record)
                                        } label: {
                                            Label("削除",
                                                  systemImage: "trash")
                                        }
                                    }
                                    .listRowInsets(EdgeInsets(
                                        top: 4, leading: 16,
                                        bottom: 4, trailing: 16))
                            }
                        } header: {
                            ListSectionHeaderView(
                                title: ListDayTitle.text(
                                    for: group.day),
                                count: group.records.count)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("記録一覧")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
            // Alert, not confirmationDialog: the dialog
            // form dropped the cancel button on device
            // (only the delete button showed), while an
            // alert always shows both.
            .alert(
                "表示中の記録を全部消しますか？",
                isPresented: $showsDeleteDisplayedConfirmation
            ) {
                Button("\(filteredRecords.count)件を削除",
                       role: .destructive) {
                    delete(filteredRecords)
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("検索条件で表示中の\(filteredRecords.count)件だけを消します。表示されていない記録は消えません。削除後5秒間取り消せます。")
            }
            .overlay(alignment: .bottom) {
                if !deletedRecords.isEmpty {
                    HStack(spacing: 12) {
                        Text(deletedRecords.count == 1 ? "記録を削除しました" : "\(deletedRecords.count)件の記録を削除しました")
                        Button("取り消す") { undoDelete() }
                            .fontWeight(.semibold)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(radius: 4, y: 2)
                    .padding(.bottom, 12)
                }
            }
            .onAppear { model.refreshRecords() }
        }
    }

    /// Same words as before, in the shared list row
    /// appearance. No photo and no chevron: a record row
    /// has nowhere to navigate to.
    private func recordRow(_ record: PomodoroRecord) -> some View {
        ListRowContentView(
            text: "\(dateRangeText(record))　\(record.phase.label) \(durationText(record.totalSeconds))",
            subtitle: record.pausedSeconds > 0
                ? "うち\(durationText(record.pausedSeconds))一時停止"
                : "",
            isPreview: false,
            showsChevron: false)
    }

    private func delete(_ record: PomodoroRecord) {
        delete([record])
    }

    /// One record and the displayed set share the same
    /// delete / undo path and the same five-second undo.
    private func delete(_ records: [PomodoroRecord]) {
        guard !records.isEmpty else { return }
        model.deleteRecords(records)
        deletedRecords = records
        let token = UUID()
        undoToken = token
        Task { @MainActor in
            try? await Task.sleep(
                nanoseconds: 5_000_000_000)
            if undoToken == token {
                deletedRecords = []
            }
        }
    }

    private func undoDelete() {
        guard !deletedRecords.isEmpty else { return }
        model.restoreRecords(deletedRecords)
        deletedRecords = []
        undoToken = UUID()
    }

    private func dateRangeText(_ record: PomodoroRecord) -> String {
        let day = DateFormatter()
        day.dateFormat = "M/d"
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        let start = "\(day.string(from: record.startedAt)) \(time.string(from: record.startedAt))"
        if Calendar.current.isDate(
            record.startedAt, inSameDayAs: record.endedAt) {
            return "\(start)〜\(time.string(from: record.endedAt))"
        }
        return "\(start)〜\(day.string(from: record.endedAt)) \(time.string(from: record.endedAt))"
    }

    private func durationText(_ seconds: Int) -> String {
        let value = max(0, seconds)
        if value >= 3600 {
            return String(
                format: "%d:%02d:%02d",
                value / 3600, (value % 3600) / 60, value % 60)
        }
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

/// Ambient sound for focus phases. Each kind is a
/// downloaded 90-second loop file (see
/// PomodoroAmbientDownloadStore); nothing is synthesised
/// or bundled. A selected kind whose file is not on the
/// device (preset applied before downloading, or carried
/// over from before downloads existed) simply stays
/// silent, with no error; the settings screen is the one
/// place that guides the user to download it. Plays only
/// while a focus phase is running and not paused. The
/// playback audio session with mixWithOthers keeps it
/// going in the background (UIBackgroundModes audio)
/// without stopping other apps' audio; it does ignore the
/// silent switch, like other background audio. A work item
/// at the phase end re-syncs, so the sound stops (or
/// follows an auto-started phase) even while the app stays
/// backgrounded. After an auto-started focus that follows
/// a break with no sound playing, the app may be suspended
/// and the sound only resumes on the next foreground sync;
/// the timer state itself still advances by the clock.
@MainActor
final class PomodoroAmbientSoundPlayer {
    static let shared = PomodoroAmbientSoundPlayer()

    private var ambientPlayer: AVAudioPlayer?
    private var currentSound: PomodoroAmbientSound = .none
    private var phaseEndWorkItem: DispatchWorkItem?
    /// Players for announcement sounds (the sound-only
    /// kind and the settings preview). Separate from the
    /// ambient player so they can ring over the ambient
    /// sound instead of replacing it, and kept as a list
    /// so several time signals at the same time each
    /// ring instead of replacing one another.
    private var announcementSoundPlayers: [AVAudioPlayer] = []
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
            // sync must not stop it. The phase-end work
            // item below is still armed.
            if currentSound != previewSound
                || ambientPlayer?.isPlaying != true {
                start(previewSound)
            }
            armPhaseEndWorkItem(state: state)
            return
        }
        if shouldPlay {
            if currentSound != settings.ambientSound
                || ambientPlayer?.isPlaying != true {
                start(settings.ambientSound)
            }
        } else {
            stop()
        }
        armPhaseEndWorkItem(state: state)
    }

    /// Arms the one phase-end work item for a running
    /// phase, whichever announcement kind is chosen: at
    /// the phase end it plays the sound-only kind (the
    /// only kind with no system reservation) and then
    /// reconciles everything (next-phase announcement,
    /// ambient stop/restart, Live Activity, widgets,
    /// Watch). It only fires while this process is alive
    /// (foreground, or kept alive by the ambient sound);
    /// no silent audio is played to keep the app alive,
    /// so a stopped app simply does not ring, with no
    /// notification substituted.
    private func armPhaseEndWorkItem(state: PomodoroState) {
        phaseEndWorkItem?.cancel()
        phaseEndWorkItem = nil
        guard state.phase.isRunningPhase, !state.isPaused,
              let endsAt = state.endsAt,
              endsAt > Date() else { return }
        let phase = state.phase
        let workItem = DispatchWorkItem {
            Task { @MainActor in
                PomodoroAmbientSoundPlayer.shared
                    .phaseEndReached(phase: phase, endsAt: endsAt)
            }
        }
        phaseEndWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now()
                + max(0, endsAt.timeIntervalSinceNow) + 0.1,
            execute: workItem)
    }

    private func phaseEndReached(
        phase: PomodoroPhase, endsAt: Date
    ) {
        // Play only for the phase this work item was
        // armed for, and only near its end: a work item
        // delayed past a suspension must not ring late
        // for a phase that ended long ago, and a phase
        // that was paused, ended or replaced in the
        // meantime must not ring at all.
        let stored = PomodoroStore.loadState()
        let settings = PomodoroStore.loadSettings()
        let alert = settings.endAlert(for: phase)
        let masterEnabled =
            NotificationMasterStore.currentValue() ?? true
        if stored.phase == phase,
           let storedEndsAt = stored.endsAt,
           abs(storedEndsAt.timeIntervalSince(endsAt)) < 1,
           Date().timeIntervalSince(endsAt) < 10,
           alert.mode == .soundOnly, masterEnabled {
            playAnnouncementSound(alert.sound)
        }
        PomodoroSyncCoordinator.reconcile(
            source: "段階終了", forceSync: true)
    }

    /// Plays an announcement sound now. Used by the
    /// sound-only kind (Pomodoro phase end and time
    /// signals) and by the settings preview, so every
    /// entrance rings identically. The playback session
    /// mixes with other audio (and with the ambient
    /// sound) and ignores the silent switch, like the
    /// ambient sound.
    func playAnnouncementSound(_ sound: AnnouncementSound) {
        guard sound != .none else { return }
        let file = sound.fileName as NSString
        guard let url = Bundle.main.url(
            forResource: file.deletingPathExtension,
            withExtension: file.pathExtension),
              let player = try? AVAudioPlayer(contentsOf: url)
        else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(
            .playback, mode: .default,
            options: [.mixWithOthers])
        try? session.setActive(true)
        announcementSoundPlayers.removeAll { !$0.isPlaying }
        announcementSoundPlayers.append(player)
        player.play()
    }

    /// Plays a downloaded sound for preview from the
    /// ambient row, whatever the timer is doing. An
    /// undownloaded kind cannot be previewed.
    func preview(_ sound: PomodoroAmbientSound) {
        guard sound != .none,
              PomodoroAmbientDownloadStore
                .isDownloaded(sound) else {
            stopPreview()
            return
        }
        previewSound = sound
        if currentSound != sound
            || ambientPlayer?.isPlaying != true {
            start(sound)
        }
    }

    func stopPreview() {
        previewSound = .none
        // Hand back to the timer's own rule: a running
        // focus phase keeps its sound, anything else stops.
        syncCurrent()
    }

    /// Stops the ambient sound if it is the given kind;
    /// used when its file is deleted from the settings row.
    func stopIfPlaying(_ sound: PomodoroAmbientSound) {
        if previewSound == sound {
            previewSound = .none
        }
        if currentSound == sound {
            stop()
        }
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
        // Not downloaded: stay silent, no error. The
        // selection itself is kept.
        guard let url = PomodoroAmbientDownloadStore
                .localURL(for: sound),
              FileManager.default.fileExists(atPath: url.path),
              let player = try? AVAudioPlayer(contentsOf: url)
        else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(
            .playback, mode: .default,
            options: [.mixWithOthers])
        try? session.setActive(true)
        player.numberOfLoops = -1
        player.prepareToPlay()
        guard player.play() else { return }
        ambientPlayer = player
        currentSound = sound
    }

    private func stop() {
        ambientPlayer?.stop()
        ambientPlayer = nil
        currentSound = .none
    }
}
