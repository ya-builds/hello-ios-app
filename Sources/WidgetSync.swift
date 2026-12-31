import PhotosUI
import SwiftUI
import UIKit
import WidgetKit

/// iPhone side of the home/lock-screen widget sync. The app publishes
/// a snapshot (today plus the next several logical days) into the App
/// Group and asks WidgetKit to reload; done/skip actions taken in the
/// widget are queued in the App Group and applied by ContentView on
/// launch, foreground and state refresh, mirroring the Watch flow.
enum PhoneWidgetSync {
    /// Returns whether the snapshot content changed (and a
    /// timeline reload was requested). False also covers an
    /// unavailable App Group, where nothing could be saved.
    @discardableResult
    static func publish(
        _ snapshot: PhoneWidgetSnapshot,
        diagnostic: BackgroundDiagnosticRun? = nil
    ) -> Bool {
        diagnostic?.stageStart("ウィジェット発行")
        diagnostic?.stageStart("ウィジェット用データ保存")
        let changed = PhoneWidgetStore.saveSnapshot(snapshot)
        if PhoneWidgetStore.isAppGroupAvailable {
            diagnostic?.stageEnd(
                "ウィジェット用データ保存",
                counts: "変化=\(changed ? 1 : 0)")
        } else {
            diagnostic?.fail(
                stage: "ウィジェット用データ保存",
                reason: "AppGroup不可")
        }
        if changed {
            diagnostic?.stageStart("WidgetKit再読み込み要求")
            WidgetCenter.shared.reloadAllTimelines()
            diagnostic?.stageEnd("WidgetKit再読み込み要求")
        } else {
            diagnostic?.skip(
                stage: "WidgetKit再読み込み要求",
                reason: PhoneWidgetStore.isAppGroupAvailable
                    ? "変化なし" : "AppGroup不可")
        }
        diagnostic?.stageEnd(
            "ウィジェット発行",
            counts: "変化=\(changed ? 1 : 0)")
        return changed
    }

    static func drainPendingActions() -> [PhoneWidgetAction] {
        PhoneWidgetStore.drainPendingActions()
    }
}

/// Picker rows drawn from the one choice list in AppSettings,
/// so a setting's choices and their order cannot drift
/// between the settings screen, menus and backup messages.
/// The tag type matches the picker's selection type.
// Setting pickers list AppSettings.choices(...) inline with
// ForEach and tag each row: wrapping the rows in a custom
// subview can hide the tags from the picker's selection
// label, so the rows stay direct children of each Picker.

/// App-local copies of the widget / Live Activity background
/// photos. The app keeps its own copy (so choosing and adjusting a
/// photo still works, and export can include it, when App Group
/// sharing is unavailable) and mirrors a small JPEG plus the
/// placement settings into the App Group for the extension.
enum SurfacePhotoLocalStore {
    private static func fileURL(_ kind: SurfacePhotoKind) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(kind.fileName)
    }

    static func loadImage(_ kind: SurfacePhotoKind) -> UIImage? {
        guard let data = loadData(kind) else { return nil }
        return UIImage(data: data)
    }

    static func loadData(_ kind: SurfacePhotoKind) -> Data? {
        try? Data(contentsOf: fileURL(kind))
    }

    /// Resizes to a surface-appropriate size before saving: widgets
    /// and Live Activities have tight memory limits, so the original
    /// photo is never shared as-is.
    @discardableResult
    static func save(_ image: UIImage, for kind: SurfacePhotoKind) -> Bool {
        let maxSide: CGFloat = kind == .widget ? 900 : 1200
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let target = CGSize(width: max(1, image.size.width * scale),
                            height: max(1, image.size.height * scale))
        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let data = resized.jpegData(compressionQuality: 0.78) else { return false }
        return saveData(data, for: kind)
    }

    @discardableResult
    static func saveData(_ data: Data, for kind: SurfacePhotoKind) -> Bool {
        guard let image = UIImage(data: data) else { return false }
        // Re-encode through save() so imported data is also shrunk.
        let maxSide: CGFloat = kind == .widget ? 900 : 1200
        if max(image.size.width, image.size.height) > maxSide {
            return save(image, for: kind)
        }
        do {
            try data.write(to: fileURL(kind), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func remove(_ kind: SurfacePhotoKind) {
        try? FileManager.default.removeItem(at: fileURL(kind))
    }

    /// Mirrors both photos and their placement into the App Group.
    /// Returns false when sharing is unavailable; the local copies
    /// stay, and the next publish retries.
    @discardableResult
    static func syncToAppGroup(widget: SurfacePhotoSettings,
                               liveActivity: SurfacePhotoSettings) -> Bool {
        guard SurfacePhotoStore.isAvailable else { return false }
        let pairs: [(SurfacePhotoKind, SurfacePhotoSettings)] = [
            (.widget, widget), (.liveActivity, liveActivity)
        ]
        var ok = true
        for (kind, settings) in pairs {
            let alreadyShared =
                SurfacePhotoStore.loadSettings(kind)
                    == settings.normalized
                && FileManager.default.fileExists(
                    atPath: fileURL(kind).path)
                    == SurfacePhotoStore.hasImageData(kind)
            ok = SurfacePhotoStore.saveSettings(settings, for: kind) && ok
            if !alreadyShared {
                ok = SurfacePhotoStore.saveImageData(
                    loadData(kind), for: kind) && ok
            }
        }
        return ok
    }
}

/// Live Activity settings, in their own category next to the
/// widget settings. Stored in the existing Pomodoro settings so
/// defaults and export/import keep working unchanged.
///
/// 共通 and ポモドーロ stay in the Live Activity disclosure.
/// 未完了のサイト／タスク and 開始中のサイト／タスク share
/// one settings screen; each entry shows only that kind's set,
/// with the same items in the same places. Settings that
/// affect both surfaces
/// (for example 直近の範囲) sit in the common place above the
/// two surface sections on that screen; only items that exist
/// on one surface go in that surface's section, so no setting
/// is specific to one screen's wording and none is duplicated.
/// Both kinds edit the same stored values through shared
/// components, so defaults, reset and backup/restore are
/// unchanged. The sections are separate small views: putting
/// every surface in one disclosure made the Swift compiler
/// unable to type-check the settings expression in time.
enum LiveActivitySettingsSurface {
    case lockScreen
    case dynamicIsland
}

/// Saves a settings change and re-syncs every Live Activity,
/// so a change (for example the name character limit) shows
/// in Dynamic Island straight away.
func updateLiveActivitySettings(
    _ settings: Binding<PomodoroSettings>,
    _ mutate: (inout PomodoroSettings) -> Void
) {
    var updated = PomodoroStore.loadSettings()
    mutate(&updated)
    updated = updated.normalized
    settings.wrappedValue = updated
    // Saving reconciles the Pomodoro Live Activity, widget
    // timelines, notification, ambient sound and Watch
    // through the one coordinator, with the newest values.
    PomodoroStore.saveSettings(updated)
    // Reconciles started entries and remaining tasks with the
    // new settings, so changes reach Dynamic Island at once.
    StartedEntryLiveActivityActionHandler.syncCurrentStored()
}

func liveActivitySettingsBinding<Value>(
    _ settings: Binding<PomodoroSettings>,
    _ keyPath: WritableKeyPath<PomodoroSettings, Value>
) -> Binding<Value> {
    Binding(
        get: { settings.wrappedValue[keyPath: keyPath] },
        set: { value in
            updateLiveActivitySettings(settings) {
                $0[keyPath: keyPath] = value
            }
        }
    )
}

/// Section heading with the 使用 switch at its right end.
/// With an expansion binding, tapping the heading expands or
/// collapses the section; without one it is a plain heading
/// for the separate screen. The switch only flips the
/// display on/off.
struct LiveActivitySectionHeader: View {
    let title: String
    var isExpanded: Binding<Bool>? = nil
    @Binding var isOn: Bool
    var switchDisabled: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            if let isExpanded {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isExpanded.wrappedValue.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Image(systemName: isExpanded.wrappedValue
                              ? "chevron.down" : "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Text(title)
                    .font(.headline)
                Spacer(minLength: 8)
            }
            HStack(spacing: 6) {
                Text("使用")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Toggle("", isOn: $isOn)
                    .labelsHidden()
                    .disabled(switchDisabled)
                    .accessibilityLabel("\(title)を使用")
            }
        }
        .padding(.top, 8)
    }
}

/// Sub-heading inside a kind's set of settings: 共通 (both
/// surfaces), Live Activity, or Dynamic Island.
struct LiveActivitySubheading: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 4)
    }
}

/// Sample state for the remaining preview, shared by the
/// Lock Screen and Dynamic Island previews so both can show
/// the two zero cases side by side: near-none-but-remaining
/// and nothing remaining at all. Preview only; never saved.
enum RemainingPreviewMode: CaseIterable {
    case normal
    case overdue
    case nearZero
    case allZero

    var label: String {
        switch self {
        case .normal: return "通常"
        case .overdue: return "超過"
        case .nearZero: return "直近0"
        case .allZero: return "未完0"
        }
    }

    /// Nothing in the list, so the 0件のとき Dynamic Island
    /// settings apply in the preview, as they do for real.
    var hasNoDisplayContent: Bool {
        self == .nearZero || self == .allZero
    }
}

/// One Live Activity / Dynamic Island preview row.
struct LiveActivityPreviewRow: View {
    let kind: LiveActivityPreviewView.Kind
    var surface: LiveActivitySettingsSurface = .lockScreen
    let settings: PomodoroSettings
    let theme: SeasonalThemeDefinition
    let characterID: String
    let showsCharacter: Bool
    let photo: SurfacePhotoSettings
    let previewEntries: [PhoneWidgetEntry]
    var overduePreview: Bool = false
    /// Remaining preview sample state (通常／超過／直近0／未完0).
    var remainingPreviewMode: RemainingPreviewMode = .normal
    /// Remaining Lock Screen preview only: show the tomato
    /// button, or hide it as while Pomodoro is running.
    /// Preview state only; never saved.
    var remainingPreviewShowsPomodoroButton: Bool = true

    var body: some View {
        LiveActivityPreviewView(
            kind: kind,
            surface: surface,
            settings: settings,
            overduePreview: overduePreview,
            remainingPreviewMode: remainingPreviewMode,
            remainingPreviewShowsPomodoroButton:
                remainingPreviewShowsPomodoroButton,
            theme: theme,
            characterID: characterID,
            showsCharacter: showsCharacter,
            photo: photo,
            previewEntries: previewEntries)
            // A new identity per preview state, so the
            // list row height is re-measured when the
            // sample switches (通常 / 超過 / 直近0 / 未完0)
            // instead of keeping the previous height and
            // clipping the content.
            .id("\(kind)-\(surface)-\(overduePreview)"
                + "-\(remainingPreviewMode)"
                + "-\(remainingPreviewShowsPomodoroButton)"
                + "-\(settings.remainingLockShowsTomatoButton)"
                + "-\(settings.remainingLockCharacterSize.rawValue)")
            .listRowInsets(EdgeInsets(top: 8, leading: 12,
                                      bottom: 8, trailing: 12))
    }
}

/// Which kind the shared remaining/started settings screen
/// is editing. The screen is the same; only the values differ.
enum RemainingStartedKind {
    case remaining
    case started

    var title: String {
        switch self {
        case .remaining: return "未完了のサイト／タスク"
        case .started: return "開始中のサイト／タスク"
        }
    }

    var previewKind: LiveActivityPreviewView.Kind {
        switch self {
        case .remaining: return .remaining
        case .started: return .started
        }
    }

    var rightTimeLabel: String {
        switch self {
        case .remaining: return "開始時刻"
        case .started: return "経過時間"
        }
    }

    var defaultFixedText: String {
        switch self {
        case .remaining: return "未完"
        case .started: return "開始"
        }
    }
}

/// 共通 / ポモドーロ in the Live Activity disclosure, plus the
/// two entries to the shared 未完了・開始中 screen. Each entry
/// opens the same screen showing only that kind.
struct LiveActivitySettingsRows: View {
    let tags: [String]
    @Binding var liveActivityPhoto: SurfacePhotoSettings
    var theme: SeasonalThemeDefinition
    var characterID: String
    var showsCharacter: Bool
    var previewEntries: [PhoneWidgetEntry]
    var onPhotoChange: () -> Void = {}
    @Binding var pomodoroSettings: PomodoroSettings
    @State private var expandedSection: String?

    var body: some View {
        Group {
            LiveActivityCommonSettingsSection(
                liveActivityPhoto: $liveActivityPhoto,
                pomodoroSettings: $pomodoroSettings,
                isExpanded: expansionBinding("common"),
                onPhotoChange: onPhotoChange)
            LiveActivityPomodoroSettingsSection(
                liveActivityPhoto: liveActivityPhoto,
                theme: theme,
                characterID: characterID,
                showsCharacter: showsCharacter,
                previewEntries: previewEntries,
                pomodoroSettings: $pomodoroSettings,
                isExpanded: expansionBinding("pomodoro"))
            remainingStartedEntry(kind: .remaining)
            remainingStartedEntry(kind: .started)
        }
        .onAppear {
            // Pick up values restored by import or changed
            // elsewhere while this screen was not shown.
            pomodoroSettings = PomodoroStore.loadSettings()
        }
    }

    /// One entry row to the shared screen, showing that kind.
    private func remainingStartedEntry(
        kind: RemainingStartedKind
    ) -> some View {
        NavigationLink {
            RemainingStartedLiveActivitySettingsScreen(
                kind: kind,
                tags: tags,
                liveActivityPhoto: liveActivityPhoto,
                theme: theme,
                characterID: characterID,
                showsCharacter: showsCharacter,
                previewEntries: previewEntries,
                pomodoroSettings: $pomodoroSettings)
        } label: {
            Text(kind.title)
        }
    }

    private func expansionBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { expandedSection == id },
            set: { expanded in
                expandedSection = expanded ? id : nil
            }
        )
    }
}

/// 共通: the overall switch, which activity comes first in
/// Dynamic Island, task-name visibility and the background
/// photo. These affect both surfaces, so they stay here
/// rather than in either surface's section.
struct LiveActivityCommonSettingsSection: View {
    @Binding var liveActivityPhoto: SurfacePhotoSettings
    @Binding var pomodoroSettings: PomodoroSettings
    @Binding var isExpanded: Bool
    var onPhotoChange: () -> Void = {}

    var body: some View {
        Group {
            LiveActivitySectionHeader(
                title: "共通",
                isExpanded: $isExpanded,
                isOn: liveActivitySettingsBinding(
                    $pomodoroSettings, \.allLiveActivitiesEnabled))
            if isExpanded {
                Picker("前に出すもの",
                       selection: liveActivitySettingsBinding(
                           $pomodoroSettings,
                           \.dynamicIslandPriorityMode)) {
                    Text("自動（状況で切り替え）")
                        .tag(DynamicIslandPriorityMode.automatic)
                    Text("ポモドーロを優先")
                        .tag(DynamicIslandPriorityMode.pomodoro)
                    Text("開始中を優先")
                        .tag(DynamicIslandPriorityMode.startedEntry)
                    Text("未完了のサイト／タスクを優先")
                        .tag(DynamicIslandPriorityMode.remainingTasks)
                }
                .tint(.primary)
                .disabled(!pomodoroSettings.allLiveActivitiesEnabled)
                Toggle("タスク名を表示",
                       isOn: liveActivitySettingsBinding(
                           $pomodoroSettings,
                           \.liveActivityShowsTaskNames))
                    .disabled(!pomodoroSettings.allLiveActivitiesEnabled)
                DisclosureGroup("Live Activityの背景写真") {
                    SurfacePhotoSettingsView(
                        kind: .liveActivity,
                        title: "Live Activity用",
                        aspectRatio: 3.4,
                        settings: $liveActivityPhoto
                    ) { onPhotoChange() }
                }
                .disabled(!pomodoroSettings.allLiveActivitiesEnabled)
                SettingsExplanationView("Live Activity：ロック画面とDynamic Islandの表示です。タスク名を隠すと「タスク1」のような表示になりますが、ボタンはそのまま使えます。未完了と開始中の表示は、下の2つの入口から設定できます。どちらも同じ設定画面で、選んだ方だけを表示します。")
            }
        }
    }
}

/// ポモドーロ: kept out of the separate screen, with its Lock
/// Screen and Dynamic Island items and both previews here.
struct LiveActivityPomodoroSettingsSection: View {
    var liveActivityPhoto: SurfacePhotoSettings
    var theme: SeasonalThemeDefinition
    var characterID: String
    var showsCharacter: Bool
    var previewEntries: [PhoneWidgetEntry]
    @Binding var pomodoroSettings: PomodoroSettings
    @Binding var isExpanded: Bool

    private var isEnabled: Bool {
        pomodoroSettings.effectivePomodoroLiveActivityEnabled
    }

    var body: some View {
        Group {
            LiveActivitySectionHeader(
                title: "ポモドーロ",
                isExpanded: $isExpanded,
                isOn: liveActivitySettingsBinding(
                    $pomodoroSettings,
                    \.pomodoroLiveActivityEnabled),
                switchDisabled:
                    !pomodoroSettings.allLiveActivitiesEnabled)
            if isExpanded {
                if isEnabled {
                    LiveActivityPreviewRow(
                        kind: .pomodoro,
                        settings: pomodoroSettings,
                        theme: theme,
                        characterID: characterID,
                        showsCharacter: showsCharacter,
                        photo: liveActivityPhoto,
                        previewEntries: previewEntries)
                }
                Toggle("常に表示",
                       isOn: liveActivitySettingsBinding(
                           $pomodoroSettings,
                           \.pomodoroLiveActivityAlwaysShow))
                    .disabled(!isEnabled)
                // Lock Screen only, like the other kinds'
                // character size; the island keeps its fixed
                // character.
                LockCharacterSizePicker(
                    selection: liveActivitySettingsBinding(
                        $pomodoroSettings,
                        \.pomodoroLockCharacterSize))
                    .disabled(!isEnabled)
                if isEnabled {
                    LiveActivityPreviewRow(
                        kind: .pomodoro,
                        surface: .dynamicIsland,
                        settings: pomodoroSettings,
                        theme: theme,
                        characterID: characterID,
                        showsCharacter: showsCharacter,
                        photo: liveActivityPhoto,
                        previewEntries: previewEntries)
                }
                Picker("Dynamic Islandの表示",
                       selection: liveActivitySettingsBinding(
                           $pomodoroSettings,
                           \.pomodoroDynamicIslandDisplay)) {
                    Text("キャラクター＋残り時間")
                        .tag(PomodoroDynamicIslandDisplay
                            .characterAndTime)
                    Text("トマト＋残り時間")
                        .tag(PomodoroDynamicIslandDisplay.tomatoAndTime)
                    Text("残り時間だけ")
                        .tag(PomodoroDynamicIslandDisplay.timeOnly)
                    Text("集中・休憩＋残り時間")
                        .tag(PomodoroDynamicIslandDisplay.phaseAndTime)
                    Text("アイコンだけ")
                        .tag(PomodoroDynamicIslandDisplay.iconOnly)
                }
                .tint(.primary)
                .disabled(!isEnabled)
            }
        }
    }
}

/// The shared remaining/started settings screen. It shows only
/// the kind chosen at the entry, with the same items in the
/// same places for both kinds: 共通, ロック画面・Live Activity,
/// Dynamic Island（小さい表示）, ウィジェット. Items that exist
/// for one kind only stay in place, fixed off and unchangeable,
/// for the other kind.
struct RemainingStartedLiveActivitySettingsScreen: View {
    var kind: RemainingStartedKind
    var tags: [String]
    var liveActivityPhoto: SurfacePhotoSettings
    var theme: SeasonalThemeDefinition
    var characterID: String
    var showsCharacter: Bool
    var previewEntries: [PhoneWidgetEntry]
    @Binding var pomodoroSettings: PomodoroSettings
    // The fixed-text assist sheet is owned here, on the List
    // itself. Attaching it inside the rows (a Group in a List
    // section, where modifiers apply to every row) made the
    // sheet dismiss itself right after opening and took the
    // whole settings screen back to the list with it.
    @State private var editingFixedTextSide:
        LiveActivityFixedTextSide?

    private var kindDisplayBinding:
        Binding<LiveActivityKindDisplaySettings> {
        switch kind {
        case .remaining:
            return liveActivitySettingsBinding(
                $pomodoroSettings, \.remainingDisplaySettings)
        case .started:
            return liveActivitySettingsBinding(
                $pomodoroSettings, \.startedDisplaySettings)
        }
    }

    private func fixedTextBinding(
        _ side: LiveActivityFixedTextSide
    ) -> Binding<String> {
        switch side {
        case .left: return kindDisplayBinding.fixedText
        case .right: return kindDisplayBinding.rightFixedText
        case .zeroLeft:
            return liveActivitySettingsBinding(
                $pomodoroSettings,
                \.remainingZeroDisplaySettings).fixedText
        case .zeroRight:
            return liveActivitySettingsBinding(
                $pomodoroSettings,
                \.remainingZeroDisplaySettings).rightFixedText
        }
    }

    var body: some View {
        List {
            RemainingStartedKindSettingsSection(
                kind: kind,
                tags: tags,
                liveActivityPhoto: liveActivityPhoto,
                theme: theme,
                characterID: characterID,
                showsCharacter: showsCharacter,
                previewEntries: previewEntries,
                pomodoroSettings: $pomodoroSettings,
                editingFixedTextSide: $editingFixedTextSide)
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            pomodoroSettings = PomodoroStore.loadSettings()
        }
        .sheet(item: $editingFixedTextSide) { side in
            LiveActivityFixedTextAssistView(
                title: side == .left || side == .zeroLeft
                    ? "左側の固定テキスト" : "右側の固定テキスト",
                text: fixedTextBinding(side),
                defaultText: side == .zeroLeft
                    ? "完了"
                    : side == .left ? kind.defaultFixedText : nil,
                values: LiveActivityDynamicIslandSettingsRows
                    .sampleValues(
                        kind: kind,
                        settings: side == .zeroLeft
                            || side == .zeroRight
                            ? pomodoroSettings
                                .remainingZeroDisplaySettings
                            : kindDisplayBinding.wrappedValue,
                        previewEntries: previewEntries))
        }
    }
}

/// Which fixed text the assist sheet edits.
enum LiveActivityFixedTextSide: String, Identifiable {
    case left
    case right
    /// 0件のとき Dynamic Island fixed texts (remaining only).
    case zeroLeft
    case zeroRight
    var id: String { rawValue }
}

struct RemainingStartedKindSettingsSection: View {
    var kind: RemainingStartedKind
    var tags: [String]
    var liveActivityPhoto: SurfacePhotoSettings
    var theme: SeasonalThemeDefinition
    var characterID: String
    var showsCharacter: Bool
    var previewEntries: [PhoneWidgetEntry]
    @Binding var pomodoroSettings: PomodoroSettings
    @Binding var editingFixedTextSide: LiveActivityFixedTextSide?
    // Each preview carries its own 通常／超過 switch, attached
    // to that preview, so it does not read as a setting that
    // splits the whole screen.
    @State private var lockOverduePreview = false
    @State private var islandOverduePreview = false
    @State private var lockRemainingPreviewMode:
        RemainingPreviewMode = .normal
    @State private var islandRemainingPreviewMode:
        RemainingPreviewMode = .normal
    /// Tomato button in the remaining Lock Screen zero
    /// preview: shown, or hidden as while Pomodoro runs.
    /// Preview state only; never saved.
    @State private var lockRemainingPreviewShowsPomodoroButton = true
    @State private var widgetOverduePreview = false

    private var isEnabled: Bool {
        switch kind {
        case .remaining:
            return pomodoroSettings
                .effectiveRemainingLiveActivityEnabled
        case .started:
            return pomodoroSettings
                .effectiveStartedEntryLiveActivityEnabled
        }
    }

    private var enabledBinding: Binding<Bool> {
        switch kind {
        case .remaining:
            return liveActivitySettingsBinding(
                $pomodoroSettings, \.remainingLiveActivityEnabled)
        case .started:
            return liveActivitySettingsBinding(
                $pomodoroSettings, \.startedEntryLiveActivityEnabled)
        }
    }

    private var kindDisplayBinding:
        Binding<LiveActivityKindDisplaySettings> {
        switch kind {
        case .remaining:
            return liveActivitySettingsBinding(
                $pomodoroSettings, \.remainingDisplaySettings)
        case .started:
            return liveActivitySettingsBinding(
                $pomodoroSettings, \.startedDisplaySettings)
        }
    }

    private var overdueColorBinding: Binding<RemainingOverdueColor> {
        switch kind {
        case .remaining:
            return liveActivitySettingsBinding(
                $pomodoroSettings, \.remainingOverdueColor)
        case .started:
            return liveActivitySettingsBinding(
                $pomodoroSettings, \.startedOverdueColor)
        }
    }

    /// Remaining only; the started-entry screen passes nil
    /// and shows no tomato row.
    private var remainingTomatoButtonBinding: Binding<Bool>? {
        kind == .remaining
            ? liveActivitySettingsBinding(
                $pomodoroSettings,
                \.remainingLockShowsTomatoButton)
            : nil
    }

    private var widgetShowsTimeBinding: Binding<Bool> {
        switch kind {
        case .remaining:
            return liveActivitySettingsBinding(
                $pomodoroSettings, \.remainingWidgetShowsTime)
        case .started:
            return liveActivitySettingsBinding(
                $pomodoroSettings, \.startedWidgetShowsTime)
        }
    }

    var body: some View {
        Section {
            headerAndCommonRows
            lockScreenRows
            dynamicIslandRows
            widgetRows
        }
    }

    /// 通常／超過 switch shown directly above one preview.
    private func previewStatePicker(
        _ selection: Binding<Bool>
    ) -> some View {
        HStack(spacing: 8) {
            Text("表示例")
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker("表示例", selection: selection) {
                Text("通常").tag(false)
                Text("超過").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    /// 通常／超過／直近0／未完0 switch for the remaining
    /// preview, shared by the Lock Screen and Dynamic Island
    /// previews so the two zero cases read the same in both.
    private func remainingPreviewStatePicker(
        _ selection: Binding<RemainingPreviewMode>
    ) -> some View {
        HStack(spacing: 8) {
            Text("表示例")
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker("表示例", selection: selection) {
                ForEach(RemainingPreviewMode.allCases,
                        id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    /// トマトあり／なし switch for the remaining Lock
    /// Screen zero preview, so the Pomodoro-running state
    /// (no tomato button, its place kept beside the
    /// character) can be seen in settings as on device.
    /// Preview state only, distinct from the saved
    /// 「トマトを表示」 setting: shown only while
    /// that setting is on, because with it off there is
    /// no button and no place kept to preview.
    private func remainingPreviewTomatoPicker(
        _ selection: Binding<Bool>
    ) -> some View {
        HStack(spacing: 8) {
            Text("トマト")
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker("トマト", selection: selection) {
                Text("あり").tag(true)
                Text("なし（実行中）").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    @ViewBuilder
    private var headerAndCommonRows: some View {
        LiveActivitySectionHeader(
            title: kind.title,
            isOn: enabledBinding,
            switchDisabled:
                !pomodoroSettings.allLiveActivitiesEnabled)
        LiveActivitySubheading(title: "共通")
        RemainingStartedCommonRows(
            kind: kind,
            tags: tags,
            isEnabled: isEnabled,
            overdueColor: overdueColorBinding,
            pomodoroSettings: $pomodoroSettings)
    }

    @ViewBuilder
    private var lockScreenRows: some View {
        LiveActivitySubheading(title: "ロック画面・Live Activity")
        if isEnabled {
            if kind == .remaining {
                remainingPreviewStatePicker(
                    $lockRemainingPreviewMode)
                if lockRemainingPreviewMode
                    .hasNoDisplayContent,
                   pomodoroSettings
                    .remainingLockShowsTomatoButton {
                    remainingPreviewTomatoPicker(
                        $lockRemainingPreviewShowsPomodoroButton)
                }
            } else {
                previewStatePicker($lockOverduePreview)
            }
            LiveActivityPreviewRow(
                kind: kind.previewKind,
                settings: pomodoroSettings,
                theme: theme,
                characterID: characterID,
                showsCharacter: showsCharacter,
                photo: liveActivityPhoto,
                previewEntries: previewEntries,
                overduePreview: lockOverduePreview,
                remainingPreviewMode: lockRemainingPreviewMode,
                remainingPreviewShowsPomodoroButton:
                    lockRemainingPreviewShowsPomodoroButton)
        }
        LiveActivityLockSettingsRows(
            kind: kind, settings: kindDisplayBinding,
            remainingTomatoButton: remainingTomatoButtonBinding)
            .disabled(!isEnabled)
    }

    @ViewBuilder
    private var dynamicIslandRows: some View {
        LiveActivitySubheading(
            title: "Dynamic Island（小さい表示）")
        if isEnabled {
            if kind == .remaining {
                remainingPreviewStatePicker(
                    $islandRemainingPreviewMode)
            } else {
                previewStatePicker($islandOverduePreview)
            }
            LiveActivityPreviewRow(
                kind: kind.previewKind,
                surface: .dynamicIsland,
                settings: pomodoroSettings,
                theme: theme,
                characterID: characterID,
                showsCharacter: showsCharacter,
                photo: liveActivityPhoto,
                previewEntries: previewEntries,
                overduePreview: islandOverduePreview,
                remainingPreviewMode: islandRemainingPreviewMode)
        }
        LiveActivityDynamicIslandSettingsRows(
            settings: kindDisplayBinding,
            kind: kind,
            previewEntries: previewEntries,
            editingSide: $editingFixedTextSide)
            .disabled(!isEnabled)
        if kind == .remaining {
            zeroDynamicIslandRows
        }
    }

    /// 0件のとき Dynamic Island rows (remaining only): follow
    /// the normal items, or the same items set separately.
    /// Greyed out while 「0件でも表示し続ける」 is off, because
    /// the activity itself ends at zero then.
    @ViewBuilder
    private var zeroDynamicIslandRows: some View {
        let keepWhenZero = pomodoroSettings
            .remainingLiveActivityKeepWhenZeroEnabled
        Picker("0件のとき", selection: zeroModeBinding) {
            Text("通常の設定に従う")
                .tag(RemainingZeroDynamicIslandMode.followNormal)
            Text("個別に設定する")
                .tag(RemainingZeroDynamicIslandMode.custom)
        }
        .tint(.primary)
        .disabled(!isEnabled || !keepWhenZero)
        if pomodoroSettings.remainingZeroDynamicIsland.mode
            == .custom {
            LiveActivityDynamicIslandSettingsRows(
                settings: liveActivitySettingsBinding(
                    $pomodoroSettings,
                    \.remainingZeroDisplaySettings),
                kind: kind,
                previewEntries: previewEntries,
                editingSide: zeroEditingSideBinding)
                .disabled(!isEnabled || !keepWhenZero)
        }
        SettingsExplanationView("0件のとき：Dynamic Islandだけの表示設定です。一覧に出す内容が0件のときだけ効き、ロック画面とウィジェットは変わりません。「0件でも表示し続ける」がオフのときは表示自体が消えるため、設定できません。")
    }

    private var zeroModeBinding:
        Binding<RemainingZeroDynamicIslandMode> {
        Binding(
            get: {
                pomodoroSettings.remainingZeroDynamicIsland.mode
            },
            set: { mode in
                updateLiveActivitySettings($pomodoroSettings) {
                    if mode == .custom,
                       !$0.remainingZeroDynamicIsland
                        .hasBeenCustomized {
                        // Start from the current normal items;
                        // this is the user's own switch, not a
                        // conversion of existing settings. The
                        // zero left fixed text keeps its own
                        // initial value (完了 for new settings,
                        // the saved value for existing ones)
                        // instead of the normal 未完.
                        let zeroFixedText =
                            $0.remainingZeroDynamicIsland.fixedText
                        $0.remainingZeroDisplaySettings =
                            $0.remainingDisplaySettings
                        $0.remainingZeroDynamicIsland.fixedText =
                            zeroFixedText
                    }
                    $0.remainingZeroDynamicIsland.mode = mode
                }
            })
    }

    /// The shared rows report .left / .right; map them onto
    /// the zero fixed texts.
    private var zeroEditingSideBinding:
        Binding<LiveActivityFixedTextSide?> {
        Binding(
            get: { editingFixedTextSide },
            set: { side in
                switch side {
                case .left: editingFixedTextSide = .zeroLeft
                case .right: editingFixedTextSide = .zeroRight
                default: editingFixedTextSide = side
                }
            })
    }

    @ViewBuilder
    private var widgetRows: some View {
        LiveActivitySubheading(title: "ウィジェット")
        previewStatePicker($widgetOverduePreview)
        WidgetKindPreview(
            kind: kind, settings: pomodoroSettings,
            overduePreview: widgetOverduePreview)
            .listRowInsets(EdgeInsets(
                top: 8, leading: 12, bottom: 8, trailing: 12))
        WidgetKindSettingsRows(
            kind: kind, showsTime: widgetShowsTimeBinding)
    }
}

/// 共通 rows: items that affect every surface. 直近 and
/// 0件でも表示し続ける belong to the remaining kind; for the
/// started kind they stay in place, fixed off and disabled.
struct RemainingStartedCommonRows: View {
    var kind: RemainingStartedKind
    var tags: [String]
    var isEnabled: Bool
    @Binding var overdueColor: RemainingOverdueColor
    @Binding var pomodoroSettings: PomodoroSettings
    @State private var nearMinutesText = "120"
    @FocusState private var nearMinutesFocused: Bool

    private var isRemaining: Bool { kind == .remaining }
    private var nearEnabled: Bool {
        isRemaining && isEnabled
            && pomodoroSettings.remainingTaskSelectionMode == .near
    }

    var body: some View {
        Group {
            Picker("表示するタグ",
                   selection: liveActivitySettingsBinding(
                       $pomodoroSettings,
                       isRemaining
                           ? \.remainingLiveActivityTag
                           : \.startedLiveActivityTag)) {
                Text("すべて").tag("すべて")
                ForEach(tags, id: \.self) { name in
                    Text(name).tag(name)
                }
                Text("なし").tag("なし")
            }
            .tint(.primary)
            .disabled(!isEnabled)
            if isRemaining {
                Toggle("0件でも表示し続ける",
                       isOn: liveActivitySettingsBinding(
                           $pomodoroSettings,
                           \.remainingLiveActivityKeepWhenZeroEnabled))
                    .disabled(!isEnabled)
            } else {
                Toggle("0件でも表示し続ける",
                       isOn: .constant(false))
                    .disabled(true)
            }
            if isRemaining {
                Picker("表示するもの",
                       selection: liveActivitySettingsBinding(
                           $pomodoroSettings,
                           \.remainingTaskSelectionMode)) {
                    Text("上から1件")
                        .tag(RemainingTaskSelectionMode.first)
                    Text("直近")
                        .tag(RemainingTaskSelectionMode.near)
                }
                .tint(.primary)
                .disabled(!isEnabled)
            } else {
                Picker("表示するもの",
                       selection: .constant(
                           RemainingTaskSelectionMode.near)) {
                    Text("上から1件")
                        .tag(RemainingTaskSelectionMode.first)
                    Text("直近")
                        .tag(RemainingTaskSelectionMode.near)
                }
                .tint(.primary)
                .disabled(true)
            }
            HStack(spacing: 6) {
                Text("直近の範囲")
                Spacer(minLength: 8)
                TextField("分", text: $nearMinutesText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                    .focused($nearMinutesFocused)
                    .onSubmit { commitNearMinutes() }
                    .onChange(of: nearMinutesFocused) { _, focused in
                        if !focused { commitNearMinutes() }
                    }
                Text("分")
                    .foregroundStyle(.secondary)
                Stepper("", value: nearMinutesBinding,
                        in: 1...1440, step: 10)
                    .labelsHidden()
            }
            .disabled(!nearEnabled)
            Picker("直近の優先",
                   selection: liveActivitySettingsBinding(
                       $pomodoroSettings,
                       \.remainingNearPriority)) {
                Text("開始時刻優先")
                    .tag(RemainingNearPriority.startTime)
                Text("期限優先")
                    .tag(RemainingNearPriority.deadline)
            }
            .tint(.primary)
            .disabled(!nearEnabled)
            Picker("直近がないとき",
                   selection: liveActivitySettingsBinding(
                       $pomodoroSettings,
                       \.remainingNearFallbackToFirst)) {
                Text("出さない").tag(false)
                Text("上から1件を出す").tag(true)
            }
            .tint(.primary)
            .disabled(!nearEnabled)
            SettingsExplanationView("直近の並び：近い時刻のものから順に出します。開始時刻か期限が範囲内（過ぎたものも含む）のタスクと、開始時刻のあるサイトを近い順に出します。優先する時刻がないものは後ろに回ります。ウィジェットでも同じ並びになります。")
            OverdueColorPicker(selection: $overdueColor)
            Text(commonExplanation)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear {
            nearMinutesText = String(
                pomodoroSettings.remainingNearMinutes)
        }
    }

    private var commonExplanation: String {
        switch kind {
        case .remaining:
            return "タグにかかわらず全件が対象です。開始時刻のないサイトは直近の対象になりません。超過の色はロック画面・Dynamic Island・ウィジェットに効きます。"
        case .started:
            return "目安時間を過ぎると、ロック画面・Dynamic Island・ウィジェットで超過の色になります。目安がないものは色が変わりません。"
        }
    }

    private var nearMinutesBinding: Binding<Int> {
        Binding(
            get: { pomodoroSettings.remainingNearMinutes },
            set: { minutes in
                let clamped = min(max(minutes, 1), 1440)
                nearMinutesText = String(clamped)
                updateLiveActivitySettings($pomodoroSettings) {
                    $0.remainingNearMinutes = clamped
                }
            }
        )
    }

    private func commitNearMinutes() {
        guard isRemaining,
              let minutes = Int(
                nearMinutesText.trimmingCharacters(in: .whitespaces))
        else {
            nearMinutesText = String(
                pomodoroSettings.remainingNearMinutes)
            return
        }
        nearMinutesBinding.wrappedValue = minutes
    }
}

/// ウィジェット section of one kind's set: the same item for
/// both kinds, separate values. A placed widget's
/// long-press 時刻表示 can override this for that widget
/// only; that long-press choice stays outside settings
/// reset and backup.
struct WidgetKindSettingsRows: View {
    var kind: RemainingStartedKind
    @Binding var showsTime: Bool

    var body: some View {
        Toggle("時刻を表示", isOn: $showsTime)
        SettingsExplanationView("ウィジェットの時刻表示：開始時刻だけ名前の横に出ます。開始時刻があるものは「9:00」のように出て、期限は出ません。置いたウィジェットを長押ししたときの「時刻表示」で、そのウィジェットだけ表示する・表示しないに変えられます。長押しで変えた設定は、設定の初期化とバックアップの対象外です。開始時刻のないサイトもウィジェットには出ますが、直近の対象にはなりません。")
    }
}

/// Widget preview for one kind, following 時刻を表示 and
/// 超過の色, with the 通常／超過 switch applied to the first row.
struct WidgetKindPreview: View {
    var kind: RemainingStartedKind
    var settings: PomodoroSettings
    var overduePreview: Bool

    private var rows: [(title: String, time: String?)] {
        switch kind {
        case .remaining:
            return [("勉強サイトの続きをやる", "9:00"),
                    ("英単語", "10:00"),
                    ("散歩", nil)]
        case .started:
            return [("勉強サイトの続きをやる", "9:00"),
                    ("英単語", "9:30")]
        }
    }

    private var showsTime: Bool {
        kind == .remaining
            ? settings.remainingWidgetShowsTime
            : settings.startedWidgetShowsTime
    }

    private var overdueColor: Color? {
        guard overduePreview else { return nil }
        let color = kind == .remaining
            ? settings.remainingOverdueColor
            : settings.startedOverdueColor
        return color.hex.map { Color(hex: $0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(rows.enumerated()), id: \.offset) {
                index, row in
                SurfaceTitlePriorityRow(spacing: 5) {
                    Text(row.title)
                        .surfaceTitleClipped()
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(
                            index == 0 ? (overdueColor ?? .primary)
                                : .primary)
                        .lineLimit(1)
                } trailing: {
                    HStack(spacing: 5) {
                        if showsTime, let time = row.time {
                            Text(time)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(
                                    index == 0
                                        ? (overdueColor ?? .secondary)
                                        : .secondary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        // The widget's default buttons, judged by
                        // the shared rule: 再生・済み always, and
                        // a started row shows 開始中 because
                        // 一時停止 starts hidden in the
                        // long-press settings.
                        let buttons = phoneWidgetRowButtons(
                            entry: PhoneWidgetEntry(
                                id: "task-preview", kind: "task",
                                title: row.title, memo: "",
                                tags: [], isOptional: false,
                                isTodayTarget: true,
                                isOptionalTodayScope: false,
                                sortIndex: index),
                            started: kind == .started,
                            displayOnly: false,
                            showsPause: false,
                            additional: .none)
                        ForEach(Array(buttons.slots.enumerated()),
                                id: \.offset) { _, slot in
                            switch slot {
                            case .action(let action):
                                Image(systemName: action.symbolName)
                                    .font(.system(
                                        size: action == .start
                                            || action == .pause
                                            ? 19 : 17,
                                        weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 32, height: 32)
                                    .background(
                                        action.widgetColor(
                                            overdueColor:
                                                index == 0
                                                ? overdueColor
                                                : nil)
                                            ?? Color.white
                                                .opacity(0.9),
                                        in: Circle())
                                    .accessibilityLabel(
                                        "\(row.title)を\(action.accessibilityVerb)")
                            case .startedLabel:
                                Text("開始中")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.teal)
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .frame(height: 42)
                .background(
                    Color.secondary.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("ウィジェットの表示例")
    }
}

/// 超過の色（薄い赤 / 赤 / オレンジ / 色なし）, shared by each
/// kind's common settings and the list display settings. The
/// values are stored separately per kind (and for the list);
/// only the choices and wording are common.
struct OverdueColorPicker: View {
    @Binding var selection: RemainingOverdueColor

    var body: some View {
        Picker("超過の色", selection: $selection) {
            ForEach(RemainingOverdueColor.allCases, id: \.self) { color in
                Text(color.label).tag(color)
            }
        }
        .tint(.primary)
    }
}

/// キャラクターの大きさ（なし / 小 / 標準 / 大）for a Lock
/// Screen Live Activity, shared by the Pomodoro section and the
/// common started-entry / remaining-task rows so the choices and
/// wording cannot drift apart.
struct LockCharacterSizePicker: View {
    @Binding var selection: RemainingLockCharacterSize

    var body: some View {
        Picker("キャラクターの大きさ", selection: $selection) {
            Text("なし").tag(RemainingLockCharacterSize.none)
            Text("小").tag(RemainingLockCharacterSize.small)
            Text("標準").tag(RemainingLockCharacterSize.standard)
            Text("大").tag(RemainingLockCharacterSize.large)
        }
        .tint(.primary)
    }
}

/// ロック画面・Live Activity rows for one kind: display
/// content, row count and sizes. The same items for both
/// kinds with separate values; the started row count is fixed
/// at one and cannot be changed. Sizes also apply to the
/// expanded Dynamic Island, capped to fit there.
struct LiveActivityLockSettingsRows: View {
    var kind: RemainingStartedKind
    @Binding var settings: LiveActivityKindDisplaySettings
    /// Remaining Lock Screen only. Nil for started entries,
    /// whose tomato display is unchanged and has no row.
    var remainingTomatoButton: Binding<Bool>? = nil

    var body: some View {
        Group {
            Text("表示内容")
            Toggle("名前", isOn: .constant(true))
                .padding(.leading, 16)
                .disabled(true)
            contentToggle("時刻", .time)
            contentToggle("タグ", .tag)
            contentToggle("目安", .estimate)
            contentToggle("メモ", .memo)
            HStack(spacing: 6) {
                Text("表示行数")
                Spacer(minLength: 8)
                Text("\(kind == .started ? 1 : settings.lockRowCount)行")
                    .foregroundStyle(.secondary)
                if kind == .started {
                    Stepper("", value: .constant(1), in: 1...5)
                        .labelsHidden()
                        .disabled(true)
                } else {
                    Stepper("", value: $settings.lockRowCount,
                            in: 1...5)
                        .labelsHidden()
                }
            }
            .padding(.leading, 16)
            Picker("文字の大きさ", selection: $settings.lockTextSize) {
                Text("小").tag(RemainingLockTextSize.small)
                Text("標準").tag(RemainingLockTextSize.standard)
                Text("大").tag(RemainingLockTextSize.large)
            }
            .tint(.primary)
            .padding(.leading, 16)
            Picker("ボタンの大きさ",
                   selection: $settings.lockButtonSize) {
                Text("小").tag(RemainingLockButtonSize.small)
                Text("標準").tag(RemainingLockButtonSize.standard)
                Text("大").tag(RemainingLockButtonSize.large)
            }
            .tint(.primary)
            .padding(.leading, 16)
            Toggle("一時停止ボタンを表示",
                   isOn: $settings.liveActivityShowsPause)
                .padding(.leading, 16)
            Picker("追加の操作",
                   selection: $settings.liveActivityAdditionalAction) {
                Text("なし").tag(PhoneWidgetAdditionalAction.none)
                Text("今日はやらない")
                    .tag(PhoneWidgetAdditionalAction.skip)
                Text("明日にする")
                    .tag(PhoneWidgetAdditionalAction.tomorrow)
            }
            .tint(.primary)
            .padding(.leading, 16)
            SettingsExplanationView("ロック画面のボタン：再生と済みは常に出ます。一時停止と追加の操作は、ロック画面とDynamic Islandの展開表示だけに効きます（小さい表示・最小表示にはボタンがありません）。サイトでは「明日にする」の代わりに「今日はやらない」が出て、日付なしタスクでは出ません。ウィジェットの長押し設定とは別です。")
                .padding(.leading, 16)
            LockCharacterSizePicker(
                selection: $settings.lockCharacterSize)
                .padding(.leading, 16)
            if kind == .remaining,
               let remainingTomatoButton {
                Toggle("トマトを表示",
                       isOn: remainingTomatoButton)
                    .padding(.leading, 16)
                SettingsExplanationView("トマト表示：オフでは場所も残しません。オフにすると、未完了のロック画面でトマトの場所も残しません。キャラクターの大きさも「なし」のときは、一番下の行がなくなって上の行に高さが回ります。Dynamic Islandは変わりません。")
                    .padding(.leading, 16)
            }
        }
    }

    private func contentToggle(
        _ title: String, _ item: LiveActivityDisplayContent
    ) -> some View {
        Toggle(title, isOn: Binding(
            get: { settings.displayContent.contains(item) },
            set: { enabled in
                if enabled {
                    settings.displayContent.insert(item)
                } else {
                    settings.displayContent.remove(item)
                }
                settings.displayContent.insert(.name)
            }))
            .padding(.leading, 16)
    }
}

/// Dynamic Island（小さい表示）rows for one kind: left side
/// (name / character / icon / fixed text, combinable),
/// 表示する文字数, right side (count / time / fixed text /
/// none) and this kind's own count pattern. The same items
/// for both kinds, with separate values.
struct LiveActivityDynamicIslandSettingsRows: View {
    @Binding var settings: LiveActivityKindDisplaySettings
    var kind: RemainingStartedKind
    var previewEntries: [PhoneWidgetEntry] = []
    @Binding var editingSide: LiveActivityFixedTextSide?

    var body: some View {
        Group {
            Text("Dynamic Islandの左側")
            Toggle("名前", isOn: leadingItemBinding(.name))
                .padding(.leading, 16)
            Toggle("固定テキスト", isOn: leadingItemBinding(.fixedText))
                .padding(.leading, 16)
            if settings.leadingItems.contains(.fixedText) {
                fixedTextRow(text: settings.fixedText) {
                    editingSide = .left
                }
                .padding(.leading, 32)
            }
            Toggle("キャラクター", isOn: leadingItemBinding(.character))
                .padding(.leading, 16)
            Toggle("アイコン", isOn: leadingItemBinding(.icon))
                .padding(.leading, 16)
            HStack(spacing: 6) {
                Text("表示する文字数")
                Spacer(minLength: 8)
                Text("\(settings.nameCharacterLimit)文字")
                    .foregroundStyle(.secondary)
                Stepper("", value: $settings.nameCharacterLimit,
                        in: 1...10)
                    .labelsHidden()
            }
            .padding(.leading, 16)
            Picker("Dynamic Islandの右側",
                   selection: $settings.rightDisplay) {
                Text("件数").tag(LiveActivityRightDisplay.count)
                Text(kind.rightTimeLabel)
                    .tag(LiveActivityRightDisplay.time)
                Text("固定テキスト")
                    .tag(LiveActivityRightDisplay.fixedText)
                Text("なし").tag(LiveActivityRightDisplay.none)
            }
            .tint(.primary)
            if settings.rightDisplay == .fixedText {
                fixedTextRow(text: settings.rightFixedText) {
                    editingSide = .right
                }
                .padding(.leading, 16)
            }
            Picker("件数の書き方",
                   selection: $settings.countDisplay) {
                Text("2/3件")
                    .tag(RemainingCountDisplay.nearAndTotal)
                Text("2件")
                    .tag(RemainingCountDisplay.plainCount)
                Text("残2件")
                    .tag(RemainingCountDisplay.remainingNear)
                Text("残2")
                    .tag(RemainingCountDisplay.remainingShort)
                Text("2")
                    .tag(RemainingCountDisplay.numberOnly)
            }
            .tint(.primary)
            .padding(.leading, 16)
            .disabled(!countPatternIsUsed)
            if settings.leadingItems.isEmpty
                && settings.rightDisplay == .none {
                Text("Dynamic Islandには出ません（ロック画面だけに出ます）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// The count pattern drives the count right side and the
    /// fixed-text %2 value on either side.
    private var countPatternIsUsed: Bool {
        settings.rightDisplay == .count
            || settings.fixedText.contains("%2")
            || settings.rightFixedText.contains("%2")
    }

    private func fixedTextRow(
        text: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(text.isEmpty ? "固定テキスト" : text)
                    .foregroundStyle(
                        text.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Sample values for the assist preview, following this
    /// kind's count pattern and name length. 超過 is shown as
    /// on so %A / %B can be seen in the preview.
    static func sampleValues(
        kind: RemainingStartedKind,
        settings: LiveActivityKindDisplaySettings,
        previewEntries: [PhoneWidgetEntry]
    ) -> LiveActivityFixedTextValues {
        let count: String
        switch (kind, settings.countDisplay) {
        case (.remaining, .nearAndTotal): count = "2/3件"
        case (.remaining, .plainCount): count = "2件"
        case (.remaining, .remainingNear): count = "残2件"
        case (.remaining, .remainingShort): count = "残2"
        case (.remaining, _): count = "2"
        case (.started, .nearAndTotal): count = "1/3件"
        case (.started, .plainCount): count = "1件"
        case (.started, .remainingNear): count = "残1件"
        case (.started, .remainingShort): count = "残1"
        case (.started, _): count = "1"
        }
        return LiveActivityFixedTextValues(
            taskName: dynamicIslandName(
                previewEntries.first?.title ?? "勉強サイトの続きをやる",
                limit: settings.nameCharacterLimit),
            count: count,
            time: kind == .remaining ? "9:00" : "5:00",
            deadline: "18:00",
            estimate: "30分",
            doneCount: "3",
            targetCount: "8",
            nextTaskName: dynamicIslandName(
                previewEntries.dropFirst().first?.title ?? "英単語",
                limit: settings.nameCharacterLimit),
            nextStartTime: "10:00",
            isOverdue: true)
    }

    private func leadingItemBinding(
        _ item: RemainingDynamicIslandLeadingItems
    ) -> Binding<Bool> {
        Binding(
            get: { settings.leadingItems.contains(item) },
            set: { enabled in
                if enabled {
                    settings.leadingItems.insert(item)
                } else {
                    settings.leadingItems.remove(item)
                }
            }
        )
    }
}

/// Input assist for one fixed text, shared by the left and
/// right sides and by remaining and started entries: the
/// input and its expanded preview on top, one button per
/// format value below. Tapping a button appends its % form
/// to the end of the input. The left side returns to its
/// default when emptied; the right side stays empty.
struct LiveActivityFixedTextAssistView: View {
    @Environment(\.dismiss) private var dismiss
    var title: String
    @Binding var text: String
    /// 未完 / 開始 / 完了 (0件のとき) for the left side,
    /// nil for the right side.
    var defaultText: String?
    var values: LiveActivityFixedTextValues
    @State private var draft: String
    @FocusState private var focused: Bool

    init(title: String, text: Binding<String>,
         defaultText: String?,
         values: LiveActivityFixedTextValues) {
        self.title = title
        self._text = text
        self.defaultText = defaultText
        self.values = values
        self._draft = State(initialValue: text.wrappedValue)
    }

    private static let tokens: [(label: String, token: String)] = [
        ("タスク名", "%1"), ("件数", "%2"), ("時間", "%3"),
        ("期限", "%4"), ("目安", "%5"), ("終わった件数", "%6"),
        ("総件数", "%7"), ("次のタスク名", "%8"),
        ("次の開始時刻", "%9"), ("超過", "%A"), ("超", "%B"),
        ("%", "%%"),
    ]

    private static let examples = ["未完 %2", "%B%1", "%6/%7"]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    // Editing stays in the draft: writing each
                    // change into the settings binding saved and
                    // synced the settings (and rebuilt this
                    // screen) while the sheet was open. The
                    // draft is committed on 完了, or when the
                    // sheet is swiped away.
                    TextField("固定テキスト", text: $draft)
                        .focused($focused)
                    HStack(spacing: 8) {
                        Text("表示例")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(previewText.isEmpty
                             ? "（何も出ません）" : previewText)
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                    }
                }
                Section("入れるもの") {
                    LazyVGrid(
                        columns: [GridItem(
                            .adaptive(minimum: 92), spacing: 8)],
                        spacing: 8
                    ) {
                        ForEach(Self.tokens, id: \.token) { item in
                            Button(item.label) {
                                draft += item.token
                            }
                            .buttonStyle(.bordered)
                        }
                        Button("空白") { draft += " " }
                            .buttonStyle(.bordered)
                        Button("最後の1文字を消す") {
                            if !draft.isEmpty { draft.removeLast() }
                        }
                        .buttonStyle(.bordered)
                    }
                    .listRowInsets(EdgeInsets(
                        top: 8, leading: 12, bottom: 8, trailing: 12))
                }
                Section("見本") {
                    ForEach(Self.examples, id: \.self) { example in
                        Button {
                            draft = example
                        } label: {
                            HStack(spacing: 8) {
                                Text(example)
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 8)
                                Text(LiveActivityFixedTextFormat.expand(
                                    example, values: values))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") {
                        commit()
                        dismiss()
                    }
                }
            }
            .onAppear {
                focused = true
            }
            .onDisappear { commit() }
        }
        .presentationDetents([.medium, .large])
    }

    private var previewText: String {
        LiveActivityFixedTextFormat.expand(draft, values: values)
    }

    private func commit() {
        if let defaultText,
           draft.trimmingCharacters(
            in: .whitespacesAndNewlines).isEmpty {
            text = defaultText
        } else {
            text = draft
        }
    }
}

/// In-app widget settings. These are the defaults a newly added
/// widget starts from; each widget's own long-press configuration
/// ("automatic" there means these values) wins for that widget.
struct PhoneWidgetSettingsSection: View {
    @Binding var isExpanded: Bool
    @Binding var liveActivityExpanded: Bool
    let tags: [String]
    @Binding var tag: String
    @Binding var scope: String
    @Binding var includeOptional: Bool
    @Binding var background: String
    @Binding var showCharacter: Bool
    @Binding var showRowBackground: Bool
    @Binding var homeActionMode: String
    @Binding var lockActionMode: String
    @Binding var fontSize: String
    @Binding var textColor: String
    let theme: SeasonalThemeDefinition
    let specialBackgroundID: String
    let characterID: String
    /// Character hidden in the app: the preview (like an automatic
    /// widget) shows no character even if the toggle is on.
    var characterHidden: Bool = false
    let tagColorRaw: String
    let themeColorRaw: String
    /// The accessory and scarf colour chosen in the app, so
    /// the preview character matches the real widget.
    let accessoryID: String
    let scarfColor: Color
    let previewEntries: [PhoneWidgetEntry]
    @Binding var widgetPhoto: SurfacePhotoSettings
    @Binding var liveActivityPhoto: SurfacePhotoSettings
    var onChange: () -> Void = {}
    /// Photo chosen/removed/adjusted: republish and refresh Live
    /// Activities so the new placement shows straight away.
    var onPhotoChange: () -> Void = {}
    /// Shared with the Live Activity rows and the separate
    /// 未完了・開始中 screen, so every section edits the same
    /// stored values.
    @State private var pomodoroSettings = PomodoroStore.loadSettings()

    var body: some View {
        Group {
        DisclosureGroup("ウィジェット", isExpanded: $isExpanded) {
            if !PhoneWidgetAppGroup.isAvailable {
                Label("共有不可。署名プロファイルにApp Groupが含まれていないため、一覧とポモドーロはアプリと連動しません。",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Text(AppGroupResolver.signedGroupsDiagnostic)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            } else if let snapshot = PhoneWidgetStore.loadSnapshot() {
                Label("共有できています（\(snapshot.days.first?.entries.count ?? 0)件・\(snapshot.generatedAt.formatted(date: .omitted, time: .shortened))更新）",
                      systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Label("共有先は使えますが、まだ一覧が公開されていません。",
                      systemImage: "clock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            preview
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            Picker("表示するタグ", selection: $tag) {
                Text("すべて").tag("すべて")
                ForEach(tags, id: \.self) { name in Text(name).tag(name) }
                Text("なし").tag("なし")
            }
            .tint(.primary)
            Picker("表示範囲", selection: $scope) {
                ForEach(AppSettings.choices(.widgetScope),
                        id: \.value) { choice in
                    Text(choice.label).tag(choice.value)
                }
            }
            .tint(.primary)
            Toggle("任意サイトを含める", isOn: $includeOptional)
            Picker("背景", selection: $background) {
                ForEach(AppSettings.choices(.widgetBackground),
                        id: \.value) { choice in
                    Text(choice.label).tag(choice.value)
                }
            }
            .tint(.primary)
            Toggle("キャラクターを表示", isOn: $showCharacter)
            Toggle("行背景を表示", isOn: $showRowBackground)
            Picker(AppSettings.label(.widgetFontSize),
                   selection: $fontSize) {
                ForEach(AppSettings.choices(.widgetFontSize),
                        id: \.value) { choice in
                    Text(choice.label).tag(choice.value)
                }
            }
            .tint(.primary)
            Picker(AppSettings.label(.widgetTextColor),
                   selection: $textColor) {
                ForEach(AppSettings.choices(.widgetTextColor),
                        id: \.value) { choice in
                    Text(choice.label).tag(choice.value)
                }
            }
            .tint(.primary)
            DisclosureGroup("ウィジェットの背景写真") {
                SurfacePhotoSettingsView(
                    kind: .widget,
                    title: "ウィジェット用",
                    aspectRatio: 2.1,
                    settings: $widgetPhoto
                ) {
                    // Choosing a widget photo also selects it as the
                    // widget background, so it shows without hunting
                    // for the background picker.
                    if widgetPhoto.enabled { background = "photo" }
                    onPhotoChange()
                }
            }
            Picker("ホーム画面の操作", selection: $homeActionMode) {
                ForEach(AppSettings.choices(.widgetHomeActionMode),
                        id: \.value) { choice in
                    Text(choice.label).tag(choice.value)
                }
            }
            .tint(.primary)
            Picker("ロック画面の操作", selection: $lockActionMode) {
                ForEach(AppSettings.choices(.widgetLockActionMode),
                        id: \.value) { choice in
                    Text(choice.label).tag(choice.value)
                }
            }
            .tint(.primary)
            SettingsExplanationView("ウィジェット初期値：新しいウィジェットの文字・色・操作です。文字サイズ・色はアプリ本体の文字サイズとは別設定です。置いたウィジェットは長押しで個別に変えられ、長押しで個別に変えた設定は、設定の初期化とバックアップの対象外です。再生と肉球（済み）は、表示のみのとき以外は常に表示されます。一時停止は長押しで表示に変えられます（最初は表示しません）。追加操作は長押しで、なし（最初）・今日はやらない（月）・明日にする（カレンダー）から1つ選べます。サイトでは明日にするの代わりに今日はやらないになり、日付のないタスクでは明日にするは表示されません。アイコンサイズは、一覧・ポモドーロ・歩数・今日の一言の長押しで、自動（最初、文字サイズに合わせます）・小・標準・大・特大から選べます。自動以外は文字サイズを変えてもアイコンの大きさは変わりません。キャラクターと写真の大きさは変わりません。")
        }
        DisclosureGroup("Live Activity", isExpanded: $liveActivityExpanded) {
            LiveActivitySettingsRows(
                tags: tags,
                liveActivityPhoto: $liveActivityPhoto,
                theme: theme,
                characterID: characterID,
                showsCharacter: showCharacter && !characterHidden,
                previewEntries: previewEntries,
                onPhotoChange: { onPhotoChange() },
                pomodoroSettings: $pomodoroSettings)
        }
        }
        .onChange(of: tag) { _, _ in onChange() }
        .onChange(of: scope) { _, _ in onChange() }
        .onChange(of: includeOptional) { _, _ in onChange() }
        .onChange(of: background) { _, _ in onChange() }
        .onChange(of: showCharacter) { _, _ in onChange() }
        .onChange(of: showRowBackground) { _, _ in onChange() }
        .onChange(of: homeActionMode) { _, _ in onChange() }
        .onChange(of: lockActionMode) { _, _ in onChange() }
        .onChange(of: fontSize) { _, _ in onChange() }
        .onChange(of: textColor) { _, _ in onChange() }
    }

    private var preview: some View {
        ZStack(alignment: .bottomLeading) {
            switch background {
            case "photo" where widgetPhoto.enabled:
                if let photo = SurfacePhotoLocalStore.loadImage(.widget) {
                    CustomBackgroundView(image: photo, mode: widgetPhoto.mode,
                                         scale: widgetPhoto.scale,
                                         offsetX: widgetPhoto.offsetX,
                                         offsetY: widgetPhoto.offsetY)
                    Color.white.opacity(0.45)
                } else {
                    SeasonalDecorationView(theme: theme, specialBackgroundID: specialBackgroundID, keepsPastelInDarkMode: true)
                }
            case "simple":
                Color(.systemBackground)
            case "tag":
                LinearGradient(colors: [previewTagColor, previewTagColor.opacity(0.82)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            case "app":
                LinearGradient(colors: [previewAppColor, previewAppColor.opacity(0.82)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            default:
                SeasonalDecorationView(theme: theme, specialBackgroundID: specialBackgroundID, keepsPastelInDarkMode: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                if previewEntries.isEmpty {
                    HStack(spacing: 8) {
                        if showCharacter, !characterHidden {
                            CharacterPortrait(themeColor: Color(hex: theme.accentHex), happy: false,
                                              accessory: accessoryID, scarfColor: scarfColor,
                                              sleeping: true,
                                              character: characterID, size: 52)
                        }
                        Text("今日はおしまい")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(previewInkColor)
                        Spacer()
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    ForEach(Array(orderedPreviewEntries.prefix(3)), id: \.id) { entry in
                        SurfaceTitlePriorityRow(spacing: 5) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.title).font(.headline.weight(.semibold)).lineLimit(1)
                                    .surfaceTitleClipped()
                                    .foregroundStyle(previewOverdueColor(entry) ?? previewRowTextColor)
                                if !entry.memo.isEmpty {
                                    Text(entry.memo).font(.caption)
                                        .foregroundStyle(previewSecondaryTextColor(showRowBackground ? theme.palette(darkAppearance: false).secondary : previewRowTextColor.opacity(0.85)))
                                        .lineLimit(1)
                                }
                            }
                        } trailing: {
                            HStack(spacing: 5) {
                                if let timeText = previewTimeText(entry) {
                                    Text(timeText)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(previewOverdueColor(entry) ?? previewRowTextColor.opacity(0.85))
                                        .lineLimit(1)
                                        .fixedSize()
                                }
                                // Match the widget's default icons
                                // and order, judged by the shared
                                // rule: 再生・済み always, 一時停止
                                // hidden and no additional action
                                // until the long-press settings say
                                // otherwise. Icon size follows the
                                // font size, as 自動 does; the
                                // character behind does not scale.
                                let buttons = phoneWidgetRowButtons(
                                    entry: entry,
                                    started: entry.startedAt != nil,
                                    displayOnly:
                                        homeActionMode == "displayOnly",
                                    showsPause: false,
                                    additional: .none)
                                ForEach(
                                    Array(buttons.slots.enumerated()),
                                    id: \.offset) { _, slot in
                                    switch slot {
                                    case .action(let action):
                                        Image(
                                            systemName: action.symbolName)
                                            .font(.system(
                                                size: (action == .start
                                                       || action == .pause
                                                       ? 20 : 18)
                                                    * previewIconScale,
                                                weight: .bold))
                                            .foregroundStyle(.white)
                                            .frame(
                                                width: 34
                                                    * previewIconScale,
                                                height: 34
                                                    * previewIconScale)
                                            .background(
                                                action.widgetColor(
                                                    overdueColor:
                                                        previewOverdueColor(entry))
                                                    ?? Color.white
                                                        .opacity(0.9),
                                                in: Circle())
                                            .accessibilityLabel(
                                                "\(entry.title)を\(action.accessibilityVerb)")
                                    case .startedLabel:
                                        Text("開始中")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(
                                                resolvedPreviewTextColor(
                                                    .teal))
                                            .lineLimit(1)
                                            .fixedSize()
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        // Match the medium widget's row height,
                        // growing instead of clipping when the
                        // font (and with it the icons) is large.
                        .frame(minHeight: 42)
                        .background(showRowBackground ? theme.palette(darkAppearance: false).card.opacity(0.96) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
            .padding(6)
            .environment(\.dynamicTypeSize, previewDynamicTypeSize)

            if showCharacter, !characterHidden, !previewEntries.isEmpty {
                // Match the medium widget: large in the
                // bottom-left, away from the right-aligned
                // time and buttons, faded like a background.
                CharacterPortrait(themeColor: Color(hex: theme.accentHex), happy: true,
                                  accessory: accessoryID, scarfColor: scarfColor,
                                  sleeping: false,
                                  character: characterID, size: 118)
                    .opacity(0.22)
                    .allowsHitTesting(false)
                    .offset(x: -18, y: 18)
            }
        }
        .frame(height: 168)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .id("\(tag)|\(scope)|\(includeOptional)|\(background)|\(showCharacter)|\(showRowBackground)|\(homeActionMode)|\(lockActionMode)|\(fontSize)|\(textColor)|\(accessoryID)|\(widgetPhoto.version)|\(widgetPhoto.enabled)|\(widgetPhoto.mode)|\(widgetPhoto.scale)|\(widgetPhoto.offsetX)|\(widgetPhoto.offsetY)|\(previewEntries.map(\.id).joined(separator: ","))|\(pomodoroSettings.remainingWidgetShowsTime)|\(pomodoroSettings.startedWidgetShowsTime)|\(pomodoroSettings.remainingOverdueColor.rawValue)|\(pomodoroSettings.startedOverdueColor.rawValue)")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("ウィジェットの見本")
    }

    /// The preview follows the widget's 直近 order inside the
    /// chosen tag/scope filter.
    private var orderedPreviewEntries: [PhoneWidgetEntry] {
        guard pomodoroSettings.remainingTaskSelectionMode == .near
        else { return previewEntries }
        return previewEntries.nearOrdered(
            isStarted: { $0.startedAt != nil },
            rangeMinutes: pomodoroSettings.remainingNearMinutes,
            priority: pomodoroSettings.remainingNearPriority,
            now: Date())
    }

    /// The preview follows the same per-kind 時刻を表示 /
    /// 超過の色 settings as the widget itself.
    private func previewTimeText(_ entry: PhoneWidgetEntry) -> String? {
        let started = entry.startedAt != nil
        let shows = started
            ? pomodoroSettings.startedWidgetShowsTime
            : pomodoroSettings.remainingWidgetShowsTime
        guard shows else { return nil }
        return entry.startTimeDisplayText(on: Date())
    }

    private func previewOverdueColor(_ entry: PhoneWidgetEntry) -> Color? {
        let started = entry.startedAt != nil
        guard entry.isOverdue(
            startedAt: started ? entry.startedAt : nil, now: Date())
        else { return nil }
        let color = started ? pomodoroSettings.startedOverdueColor
            : pomodoroSettings.remainingOverdueColor
        guard let hex = color.hex else { return nil }
        return Color(hex: hex)
    }

    /// The preview follows the widget's 文字サイズ choices
    /// (小 / 標準 / 大 / 特大) through Dynamic Type, so the
    /// semantic fonts above grow and shrink like the widget.
    private var previewDynamicTypeSize: DynamicTypeSize {
        switch fontSize {
        case "small": return .medium
        case "large": return .xLarge
        case "extraLarge": return .xxLarge
        default: return .large
        }
    }

    /// Icon scale in the preview: the long-press icon size
    /// starts at 自動, which follows the font size, so the
    /// preview icons take the font size's own scale (the
    /// same values the widget's font scaling uses).
    private var previewIconScale: CGFloat {
        switch fontSize {
        case "small": return 0.85
        case "large": return 1.15
        case "extraLarge": return 1.3
        default: return 1
        }
    }

    /// ウィジェットの文字の色: white / black win over the
    /// automatic background-matched colour, as in the widget.
    private func resolvedPreviewTextColor(
        _ automatic: Color
    ) -> Color {
        switch textColor {
        case "white": return .white
        case "black": return .black
        default: return automatic
        }
    }

    private func previewSecondaryTextColor(
        _ automatic: Color
    ) -> Color {
        switch textColor {
        case "white": return Color.white.opacity(0.78)
        case "black": return Color.black.opacity(0.68)
        default: return automatic
        }
    }

    private var previewRowTextColor: Color {
        if showRowBackground {
            return resolvedPreviewTextColor(
                theme.palette(darkAppearance: false).text)
        }
        if background == "simple" {
            return resolvedPreviewTextColor(.primary)
        }
        return previewInkColor
    }

    private var previewInkColor: Color {
        switch background {
        case "tag", "app":
            return resolvedPreviewTextColor(.white)
        case "simple":
            return resolvedPreviewTextColor(.primary)
        default:
            return resolvedPreviewTextColor(
                theme.onBackgroundColor)
        }
    }

    private var previewTagColor: Color {
        switch tagColorRaw {
        case "blue": return .blue
        case "green": return .green
        case "orange": return .orange
        case "pink": return .pink
        case "purple": return .purple
        case "gray": return .gray
        default: return Color(hex: theme.accentHex)
        }
    }

    private var previewAppColor: Color {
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
        default: return .teal
        }
    }
}


/// Photo picker + placement editor for one surface, shown inside
/// the widget settings section. Widget and Live Activity photos are
/// edited separately because their shapes differ.
struct SurfacePhotoSettingsView: View {
    let kind: SurfacePhotoKind
    let title: String
    let aspectRatio: CGFloat
    @Binding var settings: SurfacePhotoSettings
    var onChange: () -> Void = {}

    @State private var pickerItem: PhotosPickerItem?
    @State private var message: String?
    @GestureState private var dragTranslation: CGSize = .zero
    @GestureState private var magnification: CGFloat = 1

    private var image: UIImage? {
        _ = settings.version
        return SurfacePhotoLocalStore.loadImage(kind)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("\(title)の写真を背景にする", isOn: $settings.enabled)
                .disabled(image == nil && !settings.enabled)
                .onChange(of: settings.enabled) { _, _ in onChange() }

            if !PhoneWidgetAppGroup.isAvailable {
                Label("共有不可のため、写真はこのアプリ内にだけ保存され、ウィジェットとLive Activityには表示されません。",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if let image {
                GeometryReader { geo in
                    ZStack {
                        CustomBackgroundView(
                            image: image,
                            mode: settings.mode,
                            scale: settings.scale * Double(magnification),
                            offsetX: settings.offsetX + Double(dragTranslation.width / max(geo.size.width, 1)),
                            offsetY: settings.offsetY + Double(dragTranslation.height / max(geo.size.height, 1))
                        )
                        Color.white.opacity(0.35)
                    }
                }
                .aspectRatio(aspectRatio, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.secondary.opacity(0.35), lineWidth: 1))
                .gesture(
                    DragGesture()
                        .updating($dragTranslation) { value, state, _ in
                            if settings.mode == "adjust" { state = value.translation }
                        }
                        .onEnded { value in
                            guard settings.mode == "adjust" else { return }
                            settings.offsetX = max(-1, min(1, settings.offsetX + Double(value.translation.width / 260)))
                            settings.offsetY = max(-1, min(1, settings.offsetY + Double(value.translation.height / 160)))
                            onChange()
                        }
                )
                .simultaneousGesture(
                    MagnificationGesture()
                        .updating($magnification) { value, state, _ in
                            if settings.mode == "adjust" { state = value }
                        }
                        .onEnded { value in
                            guard settings.mode == "adjust" else { return }
                            settings.scale = max(0.5, min(3, settings.scale * Double(value)))
                            onChange()
                        }
                )
            } else {
                Text("まだ写真が選ばれていません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            PhotosPicker(selection: $pickerItem, matching: .images) {
                Label(image == nil ? "写真を選ぶ" : "写真を変える", systemImage: "photo")
            }
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let selected = UIImage(data: data),
                       SurfacePhotoLocalStore.save(selected, for: kind) {
                        settings.version += 1
                        settings.enabled = true
                        message = nil
                        onChange()
                    } else {
                        message = "写真を保存できませんでした。"
                    }
                    pickerItem = nil
                }
            }

            Picker("表示範囲", selection: $settings.mode) {
                ForEach(AppSettings.choices(.surfacePhotoMode),
                        id: \.value) { choice in
                    Text(choice.label).tag(choice.value)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: settings.mode) { _, _ in onChange() }

            if settings.mode == "adjust" {
                VStack(alignment: .leading, spacing: 8) {
                    Text("プレビューをドラッグ・ピンチしても調整できます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    sliderRow(title: "拡大率", value: $settings.scale, range: 0.5...3)
                    sliderRow(title: "左右", value: $settings.offsetX, range: -1...1)
                    sliderRow(title: "上下", value: $settings.offsetY, range: -1...1)
                    Button("位置と拡大率を戻す") {
                        settings.scale = 1
                        settings.offsetX = 0
                        settings.offsetY = 0
                        onChange()
                    }
                    .font(.caption.weight(.semibold))
                }
            }

            if image != nil {
                Button(role: .destructive) {
                    SurfacePhotoLocalStore.remove(kind)
                    settings.version += 1
                    settings.enabled = false
                    onChange()
                } label: {
                    Label("\(title)の写真を削除", systemImage: "trash")
                }
            }

            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
    }

    private func sliderRow(title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.caption.weight(.semibold))
                .frame(width: 52, alignment: .leading)
            Slider(value: value, in: range) { editing in
                if !editing { onChange() }
            }
        }
    }
}

/// Live Activity / Dynamic Island previews in settings. The
/// content is the shared drawing from LiveActivityViews.swift with
/// sample data and the current character, theme, photo and display
/// settings, so it matches the real Lock Screen and island.
struct LiveActivityPreviewView: View {
    enum Kind {
        case pomodoro
        case started
        case remaining
    }

    let kind: Kind
    /// Lock Screen preview on the Live Activity screen, island
    /// preview on the Dynamic Island surface.
    var surface: LiveActivitySettingsSurface = .lockScreen
    let settings: PomodoroSettings
    var overduePreview: Bool = false
    var remainingPreviewMode: RemainingPreviewMode = .normal
    /// Remaining Lock Screen preview only; see the row.
    var remainingPreviewShowsPomodoroButton: Bool = true
    let theme: SeasonalThemeDefinition
    let characterID: String
    let showsCharacter: Bool
    let photo: SurfacePhotoSettings
    let previewEntries: [PhoneWidgetEntry]

    var body: some View {
        Group {
            switch kind {
            case .pomodoro: pomodoroPreview
            case .started: startedPreview
            case .remaining: remainingPreview
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Live ActivityとDynamic Islandの表示例")
    }

    private var pomodoroPreview: some View {
        previewBlock {
            if surface == .lockScreen {
                lockPreview(backgroundHex: pomodoroState.backgroundHex) {
                    PomodoroLiveActivityLockContent(state: pomodoroState,
                                                    interactive: false)
                }
            } else {
                islandPreview(pieces: IslandPreviewPieces(
                    PomodoroDynamicIslandPieces(state: pomodoroState,
                                                interactive: false)))
            }
        }
    }

    private var startedPreview: some View {
        previewBlock {
            if surface == .lockScreen {
                lockPreview(backgroundHex: startedState.backgroundHex) {
                    StartedEntryLiveActivityLockContent(
                        state: startedState, entryID: "task-preview-0",
                        kind: "task", interactive: false)
                }
            } else {
                islandPreview(pieces: IslandPreviewPieces(
                    StartedEntryDynamicIslandPieces(
                        state: startedState, entryID: "task-preview-0",
                        kind: "task", interactive: false)))
            }
        }
    }

    private var remainingPreview: some View {
        previewBlock {
            if surface == .lockScreen {
                // Zero samples fill the preview height
                // without the frame centring them, so the
                // preview shows the content's own vertical
                // centring as on the real Lock Screen
                // instead of hiding a failure behind the
                // frame. Normal samples keep the centred
                // frame as before.
                lockPreview(
                    backgroundHex: remainingState.backgroundHex,
                    fillsHeight:
                        remainingPreviewMode.hasNoDisplayContent) {
                    RemainingLiveActivityLockContent(
                        state: remainingState, interactive: false,
                        previewShowsPomodoroButton:
                            remainingPreviewShowsPomodoroButton)
                }
            } else {
                islandPreview(pieces: IslandPreviewPieces(
                    RemainingDynamicIslandPieces(
                        state: remainingState, interactive: false,
                        previewShowsPomodoroButton: true)))
            }
            if surface == .dynamicIsland,
               remainingState.effectiveLeadingItems.isEmpty
                && remainingState.effectiveRightDisplay == .none {
                Text("小さい表示は空っぽです（Dynamic Islandには出ません）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Sample states

    /// Same lock-display condition as the real activity,
    /// shared by all three kinds so no preview can show
    /// buttons the real one hides (or the reverse).
    private var previewAppLockDisplayRaw: String {
        AppLockStore.currentConfig()
            .effectiveWidgetDisplay.rawValue
    }

    private var pomodoroState: PomodoroLiveActivityAttributes.ContentState {
        let focus = max(1, settings.focusMinutes)
        return .init(
            phaseRaw: PomodoroPhase.focus.rawValue,
            startedAt: Date().addingTimeInterval(-300),
            endsAt: Date().addingTimeInterval(TimeInterval(focus * 60 - 300)),
            pausedRemainingSeconds: nil,
            phaseDurationSeconds: focus * 60,
            completedFocusCount: 1,
            characterID: characterID,
            showsCharacter: showsCharacter,
            themeSymbol: theme.symbol,
            accentHex: theme.accentHex,
            inkHex: theme.inkHex,
            backgroundHex: theme.backgroundHex,
            photo: photo,
            dynamicIslandDisplayRaw: settings.pomodoroDynamicIslandDisplay.rawValue,
            appLockDisplayRaw: previewAppLockDisplayRaw,
            lockCharacterSizeRaw:
                settings.pomodoroLockCharacterSize.rawValue)
    }

    private var startedState: StartedEntryLiveActivityAttributes.ContentState {
        let entry = previewEntries.first
        let now = Date()
        // 通常: 5 minutes into a 30-minute estimate.
        // 超過: 35 minutes in, past the estimate.
        let startedAt = now.addingTimeInterval(
            overduePreview ? -2100 : -300)
        let items = [
            StartedEntryLiveActivityItem(
                entryID: "task-preview-0", kind: "task",
                title: "勉強サイトの続きをやる",
                memo: entry?.memo ?? "メモの例",
                tag: entry?.tags.first ?? "勉強",
                startedAt: startedAt, estimateMinutes: 30,
                deadlineAt: now.addingTimeInterval(3 * 3600),
                scheduledStartAt: now.addingTimeInterval(-1800),
                canPostponeToTomorrow: true),
            StartedEntryLiveActivityItem(
                entryID: "task-preview-1", kind: "task",
                title: "英単語", memo: "", tag: "勉強",
                startedAt: now.addingTimeInterval(-600),
                estimateMinutes: 20,
                scheduledStartAt: now.addingTimeInterval(3600),
                canPostponeToTomorrow: true),
            StartedEntryLiveActivityItem(
                entryID: "site-preview-2", kind: "site",
                title: "散歩", memo: "", tag: "生活",
                startedAt: now.addingTimeInterval(-900),
                estimateMinutes: nil),
        ]
        return .init(
            title: items[0].title,
            memo: items[0].memo,
            tag: items[0].tag,
            startedAt: startedAt,
            estimateMinutes: 30,
            characterID: characterID,
            showsCharacter: showsCharacter,
            themeSymbol: theme.symbol,
            accentHex: theme.accentHex,
            inkHex: theme.inkHex,
            backgroundHex: theme.backgroundHex,
            photo: photo,
            dynamicIslandDisplayRaw:
                settings.legacyStartedEntryDynamicIslandDisplay.rawValue,
            showsTaskNames: settings.liveActivityShowsTaskNames,
            dynamicIslandNameCharacterLimit:
                settings.startedEntryNameCharacterLimit,
            appLockDisplayRaw: previewAppLockDisplayRaw,
            leadingItemsRaw: settings.startedLeadingItems.rawNames,
            rightDisplayRaw: settings.startedRightDisplay.rawValue,
            overdueColorRaw: settings.startedOverdueColor.rawValue,
            lockRowCount: 1,
            lockTextSizeRaw: settings.startedLockTextSize.rawValue,
            lockButtonSizeRaw: settings.startedLockButtonSize.rawValue,
            lockCharacterSizeRaw:
                settings.startedLockCharacterSize.rawValue,
            startedCount: items.count,
            items: items,
            selectedEntryID: items[0].entryID,
            totalCount: 3,
            countDisplayRaw: settings.startedIslandCountDisplay.rawValue,
            displayContentRaw: settings.startedDisplayContent.rawNames,
            fixedText: settings.startedFixedText,
            rightFixedText: settings.startedRightFixedText,
            formatDoneCount: 3,
            formatTargetCount: 8,
            showsPauseButton:
                settings.startedLiveActivityShowsPause,
            additionalActionRaw: settings
                .startedLiveActivityAdditionalAction.rawValue)
    }

    private var remainingState: RemainingLiveActivityAttributes.ContentState {
        // Sample pool with start times, so the preview shows
        // the start time and (in near mode) the near/total
        // counts at the chosen range. In the 超過 preview the
        // first entry is past its start time; otherwise it
        // starts soon. The second starts within the range and
        // the rest are outside it.
        let range = TimeInterval(
            min(max(settings.remainingNearMinutes, 1), 1440) * 60)
        let now = Date()
        let sampleTitles = ["勉強サイトの続きをやる", "英単語", "散歩",
                            "買い物", "部屋の片付け"]
        let pool = (0..<5).map { index -> RemainingLiveActivityTask in
            let entry = previewEntries.indices.contains(index)
                ? previewEntries[index] : nil
            let start: Date?
            switch index {
            case 0:
                start = now.addingTimeInterval(
                    remainingPreviewMode == .overdue
                        ? -1800 : 1800)
            case 1: start = now.addingTimeInterval(range / 2)
            default: start = now.addingTimeInterval(range * 2)
            }
            return RemainingLiveActivityTask(
                id: "task-preview-\(index)",
                title: index == 0 ? sampleTitles[0]
                    : (entry?.title ?? sampleTitles[index]),
                tag: entry?.tags.first ?? "勉強",
                memo: entry?.memo ?? "メモの例",
                estimateMinutes: entry?.estimateMinutes ?? 30,
                startedAt: nil,
                scheduledStartAt: start,
                deadlineAt: index == 0
                    ? now.addingTimeInterval(3 * 3600) : nil,
                canPostponeToTomorrow: true)
        }
        let selection = RemainingLiveActivitySelection.select(
            pool: pool, settings: settings, now: now)
        // Zero samples: nothing in the list, so the zero
        // Dynamic Island settings show in the preview in
        // both cases, as they do for real. 直近0 keeps the
        // sample pool as the remaining total and forces near
        // mode for the sample, even when the user picks
        // 上から1件; 未完0 has nothing remaining at all.
        let zeroSample = remainingPreviewMode.hasNoDisplayContent
        return .init(
            remainingCount: remainingPreviewMode == .allZero
                ? 0 : selection.totalCount,
            nextTitle: zeroSample ? "" : selection.nextTitle,
            nextTitles: zeroSample ? [] : selection.nextTitles,
            nextTasks: zeroSample ? [] : selection.displayTasks,
            nextTag: zeroSample ? "" : selection.nextTag,
            characterID: characterID,
            showsCharacter: showsCharacter,
            themeSymbol: theme.symbol,
            accentHex: theme.accentHex,
            inkHex: theme.inkHex,
            backgroundHex: theme.backgroundHex,
            photo: photo,
            dynamicIslandDisplayRaw: settings.legacyRemainingDynamicIslandDisplay.rawValue,
            showsTaskNames: settings.liveActivityShowsTaskNames,
            dynamicIslandNameCharacterLimit:
                settings.remainingNameCharacterLimit,
            appLockDisplayRaw: previewAppLockDisplayRaw,
            nearCount: zeroSample ? 0 : selection.nearCount,
            selectionModeRaw: remainingPreviewMode == .nearZero
                ? RemainingTaskSelectionMode.near.rawValue
                : selection.mode.rawValue,
            countDisplayRaw: settings.remainingIslandCountDisplay.rawValue,
            leadingDisplayRaw: settings
                .remainingDynamicIslandLeadingItems
                .approximateSingleChoiceRawValue,
            leadingItemsRaw: settings
                .remainingDynamicIslandLeadingItems.rawNames,
            lockRowCount: settings.remainingLockRowCount,
            lockTextSizeRaw: settings.remainingLockTextSize.rawValue,
            lockButtonSizeRaw: settings.remainingLockButtonSize.rawValue,
            lockCharacterSizeRaw:
                settings.remainingLockCharacterSize.rawValue,
            overdueColorRaw: settings.remainingOverdueColor.rawValue,
            displayContentRaw: settings.remainingDisplayContent.rawNames,
            fixedText: settings.remainingFixedText,
            rightDisplayRaw: settings.remainingRightDisplay.rawValue,
            rightFixedText: settings.remainingRightFixedText,
            nextTaskTitle: zeroSample
                ? nil : selection.nextTask?.title,
            nextTaskStartAt: zeroSample
                ? nil : selection.nextTask?.scheduledStartAt,
            formatDoneCount: 3,
            formatTargetCount: 8,
            zeroDynamicIslandSettings:
                settings.remainingZeroDynamicIsland,
            showsPauseButton:
                settings.remainingLiveActivityShowsPause,
            additionalActionRaw: settings
                .remainingLiveActivityAdditionalAction.rawValue,
            lockShowsTomatoButton:
                settings.remainingLockShowsTomatoButton)
    }

    // MARK: Layout

    private func previewBlock<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            content()
        }
    }

    /// Lock Screen card: the shared content on the activity tint.
    /// Measured like the real Lock Screen: iOS caps a Lock
    /// Screen Live Activity at about 160pt (the same cap
    /// the remaining-rows height budget is derived from),
    /// the card keeps that full height, and the content
    /// keeps its ideal height centred vertically inside
    /// it, as on the real Lock Screen. The 直近0 / 未完0
    /// sample fills the height instead, so its one-row
    /// layout computes its own top margin from the full
    /// 160pt, as on the real Lock Screen; the same
    /// centring applies to the Pomodoro and started
    /// previews sharing this frame. The row
    /// identity below also changes with the preview
    /// state, so the list re-measures the row height on
    /// every switch.
    private func lockPreview<Content: View>(
        backgroundHex: [String],
        fillsHeight: Bool = false,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            // Filling content (the remaining zero sample)
            // keeps the full preview height and centres
            // itself; other content keeps its ideal height
            // centred by the frame, as before.
            .fixedSize(horizontal: false,
                       vertical: !fillsHeight)
            .frame(maxWidth: .infinity,
                   minHeight: fillsHeight ? 160 : nil,
                   maxHeight: 160,
                   alignment: fillsHeight
                       ? .topLeading : .leading)
            .background(Color(hex: backgroundHex.last ?? "FFFFFF"))
            .clipShape(RoundedRectangle(cornerRadius: 24))
            .clipped()
            .allowsHitTesting(false)
    }

    /// Dynamic Island expanded and compact shapes, using
    /// the same pieces as the real island on a black island shape.
    /// The minimal shape is not previewed here.
    private func islandPreview(pieces: IslandPreviewPieces) -> some View {
        VStack(spacing: 6) {
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    pieces.expandedLeading
                    pieces.expandedCenter
                    Spacer(minLength: 8)
                    pieces.expandedTrailing
                }
                pieces.expandedBottom
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .foregroundStyle(.white)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 36))
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    pieces.compactLeading
                    Circle().fill(Color.gray.opacity(0.5))
                        .frame(width: 18, height: 18)
                    pieces.compactTrailing
                }
                .padding(.horizontal, 14)
                .frame(height: 36)
                .foregroundStyle(.white)
                .background(Color.black, in: Capsule())
                Spacer(minLength: 0)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Type-erased Dynamic Island pieces for the settings preview.
struct IslandPreviewPieces {
    let expandedLeading: AnyView
    let expandedCenter: AnyView
    let expandedTrailing: AnyView
    let expandedBottom: AnyView
    let compactLeading: AnyView
    let compactTrailing: AnyView

    init(_ pieces: PomodoroDynamicIslandPieces) {
        expandedLeading = AnyView(pieces.expandedLeading)
        expandedCenter = AnyView(pieces.expandedCenter)
        expandedTrailing = AnyView(pieces.expandedTrailing)
        expandedBottom = AnyView(pieces.expandedBottom)
        compactLeading = AnyView(pieces.compactLeading)
        compactTrailing = AnyView(pieces.compactTrailing)
    }

    init(_ pieces: StartedEntryDynamicIslandPieces) {
        expandedLeading = AnyView(pieces.expandedLeading)
        expandedCenter = AnyView(pieces.expandedCenter)
        expandedTrailing = AnyView(pieces.expandedTrailing)
        expandedBottom = AnyView(pieces.expandedBottom)
        compactLeading = AnyView(pieces.compactLeading)
        compactTrailing = AnyView(pieces.compactTrailing)
    }

    init(_ pieces: RemainingDynamicIslandPieces) {
        expandedLeading = AnyView(pieces.expandedLeading)
        expandedCenter = AnyView(pieces.expandedCenter)
        expandedTrailing = AnyView(pieces.expandedTrailing)
        expandedBottom = AnyView(pieces.expandedBottom)
        compactLeading = AnyView(pieces.compactLeading)
        compactTrailing = AnyView(pieces.compactTrailing)
    }
}
