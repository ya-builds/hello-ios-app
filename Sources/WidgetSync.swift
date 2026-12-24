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
    static func publish(_ snapshot: PhoneWidgetSnapshot) {
        PhoneWidgetStore.saveSnapshot(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func drainPendingActions() -> [PhoneWidgetAction] {
        PhoneWidgetStore.drainPendingActions()
    }
}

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
            ok = SurfacePhotoStore.saveSettings(settings, for: kind) && ok
            ok = SurfacePhotoStore.saveImageData(loadData(kind), for: kind) && ok
        }
        return ok
    }
}

/// Live Activity settings, shown at the bottom of the combined
/// widget / Live Activity category. Stored in the existing
/// Pomodoro settings so defaults and export/import keep working
/// unchanged.
struct LiveActivitySettingsRows: View {
    @Binding var liveActivityPhoto: SurfacePhotoSettings
    var onPhotoChange: () -> Void = {}
    @State private var pomodoroSettings = PomodoroStore.loadSettings()

    var body: some View {
        Group {
            Divider()
            Text("Live Activity")
                .font(.headline)
            Toggle("ポモドーロを表示", isOn: pomodoroLiveActivityBinding)
            Toggle("開始中のサイト／タスクを表示",
                   isOn: startedEntryLiveActivityBinding)
            Toggle("未完了タスクを表示", isOn: remainingLiveActivityBinding)
            Toggle("0件でも表示し続ける",
                   isOn: remainingKeepWhenZeroBinding)
                .padding(.leading, 16)
                .disabled(!pomodoroSettings.remainingLiveActivityEnabled)
            Text("Dynamic Islandの小さい表示")
                .font(.subheadline.weight(.semibold))
            Picker("前に出すもの",
                   selection: dynamicIslandBinding(
                       \.dynamicIslandPriorityMode
                   )) {
                Text("自動（状況で切り替え）")
                    .tag(DynamicIslandPriorityMode.automatic)
                Text("ポモドーロを優先")
                    .tag(DynamicIslandPriorityMode.pomodoro)
                Text("開始中を優先")
                    .tag(DynamicIslandPriorityMode.startedEntry)
                Text("未完了タスクを優先")
                    .tag(DynamicIslandPriorityMode.remainingTasks)
            }
            .tint(.primary)
            Toggle("タスク名を表示",
                   isOn: binding(\.liveActivityShowsTaskNames))
            Picker("ポモドーロ",
                   selection: dynamicIslandBinding(
                       \.pomodoroDynamicIslandDisplay
                   )) {
                Text("キャラクター＋残り時間")
                    .tag(PomodoroDynamicIslandDisplay.characterAndTime)
                Text("残り時間だけ")
                    .tag(PomodoroDynamicIslandDisplay.timeOnly)
                Text("集中・休憩＋残り時間")
                    .tag(PomodoroDynamicIslandDisplay.phaseAndTime)
            }
            .tint(.primary)
            .disabled(!pomodoroSettings.pomodoroLiveActivityEnabled)
            Picker("開始中のサイト／タスク",
                   selection: dynamicIslandBinding(
                       \.startedEntryDynamicIslandDisplay
                   )) {
                Text("名前＋時間")
                    .tag(StartedEntryDynamicIslandDisplay.titleAndTime)
                Text("時間だけ")
                    .tag(StartedEntryDynamicIslandDisplay.timeOnly)
                Text("キャラクター＋時間")
                    .tag(StartedEntryDynamicIslandDisplay.characterAndTime)
            }
            .tint(.primary)
            .disabled(!pomodoroSettings.startedEntryLiveActivityEnabled)
            Picker("未完了タスク",
                   selection: dynamicIslandBinding(
                       \.remainingDynamicIslandDisplay
                   )) {
                Text("直近タスク＋件数")
                    .tag(RemainingDynamicIslandDisplay.nextTaskAndCount)
                Text("件数だけ")
                    .tag(RemainingDynamicIslandDisplay.countOnly)
                Text("キャラクター＋件数")
                    .tag(RemainingDynamicIslandDisplay.characterAndCount)
            }
            .tint(.primary)
            .disabled(!pomodoroSettings.remainingLiveActivityEnabled)
            Text("ロック画面とDynamic Islandに表示します。未完了タスクはタグにかかわらず全件表示し、サイトは含みません。タスク名を隠すと「タスク1」のような表示になりますが、ボタンはそのまま使えます。")
                .font(.caption)
                .foregroundStyle(.secondary)
            DisclosureGroup("Live Activityの背景写真") {
                SurfacePhotoSettingsView(
                    kind: .liveActivity,
                    title: "Live Activity用",
                    aspectRatio: 3.4,
                    settings: $liveActivityPhoto
                ) { onPhotoChange() }
            }
        }
        .onAppear {
            // Pick up values restored by import or changed elsewhere
            // while this settings screen was not shown.
            pomodoroSettings = PomodoroStore.loadSettings()
        }
    }

    private var pomodoroLiveActivityBinding: Binding<Bool> {
        binding(\.pomodoroLiveActivityEnabled)
    }

    private var startedEntryLiveActivityBinding: Binding<Bool> {
        binding(\.startedEntryLiveActivityEnabled)
    }

    private var remainingLiveActivityBinding: Binding<Bool> {
        binding(\.remainingLiveActivityEnabled)
    }

    private var remainingKeepWhenZeroBinding: Binding<Bool> {
        binding(\.remainingLiveActivityKeepWhenZeroEnabled)
    }

    private func dynamicIslandBinding<Value>(
        _ keyPath: WritableKeyPath<PomodoroSettings, Value>
    ) -> Binding<Value> {
        Binding(
            get: { pomodoroSettings[keyPath: keyPath] },
            set: { value in
                updatePomodoroSettings { $0[keyPath: keyPath] = value }
            }
        )
    }

    private func binding(
        _ keyPath: WritableKeyPath<PomodoroSettings, Bool>
    ) -> Binding<Bool> {
        Binding(
            get: { pomodoroSettings[keyPath: keyPath] },
            set: { enabled in
                updatePomodoroSettings { $0[keyPath: keyPath] = enabled }
            }
        )
    }

    private func updatePomodoroSettings(
        _ mutate: (inout PomodoroSettings) -> Void
    ) {
        var settings = PomodoroStore.loadSettings()
        mutate(&settings)
        settings = settings.normalized
        pomodoroSettings = settings
        PomodoroStore.saveSettings(settings)
        PomodoroLiveActivityManager.sync(
            state: PomodoroStore.loadEffectiveState(),
            settings: settings
        )
        StartedEntryLiveActivityActionHandler.syncCurrentStored()
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// In-app widget settings. These are the defaults a newly added
/// widget starts from; each widget's own long-press configuration
/// ("automatic" there means these values) wins for that widget.
struct PhoneWidgetSettingsSection: View {
    @Binding var isExpanded: Bool
    let tags: [String]
    @Binding var tag: String
    @Binding var scope: String
    @Binding var includeOptional: Bool
    @Binding var background: String
    @Binding var showCharacter: Bool
    @Binding var showRowBackground: Bool
    @Binding var homeActionMode: String
    @Binding var lockActionMode: String
    let theme: SeasonalThemeDefinition
    let specialBackgroundID: String
    let characterID: String
    /// Character hidden in the app: the preview (like an automatic
    /// widget) shows no character even if the toggle is on.
    var characterHidden: Bool = false
    let tagColorRaw: String
    let themeColorRaw: String
    let previewEntries: [PhoneWidgetEntry]
    @Binding var widgetPhoto: SurfacePhotoSettings
    @Binding var liveActivityPhoto: SurfacePhotoSettings
    var onChange: () -> Void = {}
    /// Photo chosen/removed/adjusted: republish and refresh Live
    /// Activities so the new placement shows straight away.
    var onPhotoChange: () -> Void = {}

    var body: some View {
        DisclosureGroup("ウィジェット／Live Activity", isExpanded: $isExpanded) {
            if !PhoneWidgetAppGroup.isAvailable {
                Label("ウィジェット共有が使えません。署名プロファイルにApp Groupが含まれていないため、一覧とポモドーロはアプリと連動しません。",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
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
                Text("残り全部").tag("all")
                Text("今日の対象だけ").tag("today")
            }
            .tint(.primary)
            Toggle("任意サイトを含める", isOn: $includeOptional)
            Picker("背景", selection: $background) {
                Text("季節テーマ").tag("seasonal")
                Text("タグ色").tag("tag")
                Text("アプリと合わせる").tag("app")
                Text("写真").tag("photo")
                Text("シンプル").tag("simple")
            }
            .tint(.primary)
            Toggle("キャラクターを表示", isOn: $showCharacter)
            Toggle("行背景を表示", isOn: $showRowBackground)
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
                Text("即時").tag("immediate")
                Text("二段階").tag("twoStep")
                Text("表示のみ").tag("displayOnly")
            }
            .tint(.primary)
            Picker("ロック画面の操作", selection: $lockActionMode) {
                Text("即時").tag("immediate")
                Text("二段階").tag("twoStep")
                Text("表示のみ").tag("displayOnly")
            }
            .tint(.primary)
            Text("ここは新しいウィジェットの初期値です。置いたウィジェットは長押しの「ウィジェットを編集」で、タグ・背景・操作などを個別に変えられます。肉球が済み、足跡が今日はやらないです。")
                .font(.caption)
                .foregroundStyle(.secondary)
            LiveActivitySettingsRows(
                liveActivityPhoto: $liveActivityPhoto
            ) { onPhotoChange() }
        }
        .onChange(of: tag) { _, _ in onChange() }
        .onChange(of: scope) { _, _ in onChange() }
        .onChange(of: includeOptional) { _, _ in onChange() }
        .onChange(of: background) { _, _ in onChange() }
        .onChange(of: showCharacter) { _, _ in onChange() }
        .onChange(of: showRowBackground) { _, _ in onChange() }
        .onChange(of: homeActionMode) { _, _ in onChange() }
        .onChange(of: lockActionMode) { _, _ in onChange() }
    }

    private var preview: some View {
        ZStack(alignment: .bottomTrailing) {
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
                                              accessory: "season", sleeping: true,
                                              character: characterID, size: 52)
                        }
                        Text("今日はおしまい")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(previewInkColor)
                        Spacer()
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    ForEach(Array(previewEntries.prefix(3)), id: \.id) { entry in
                        HStack(spacing: 5) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.title).font(.headline.weight(.semibold)).lineLimit(1)
                                    .foregroundStyle(previewRowTextColor)
                                if !entry.memo.isEmpty {
                                    Text(entry.memo).font(.caption)
                                        .foregroundStyle(showRowBackground ? theme.palette(darkAppearance: false).secondary : previewRowTextColor.opacity(0.85))
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 4)
                            if homeActionMode != "displayOnly" {
                            if entry.startedAt != nil || entry.kind == "task" {
                                // Match the widget: tasks get a start
                                // button, started entries a pause
                                // button, and sites neither.
                                Image(systemName: entry.startedAt != nil ? "pause.fill" : "play.fill")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 34, height: 34)
                                    .background(Color(hex: theme.accentHex), in: Circle())
                                    .accessibilityLabel(entry.startedAt != nil
                                                        ? "\(entry.title)を一時停止する"
                                                        : "\(entry.title)を開始する")
                            }
                            Image(systemName: "pawprint.fill")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(Color(hex: theme.accentHex), in: Circle())
                                .accessibilityLabel("\(entry.title)を済みにする")
                            Image(systemName: "shoeprints.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(Color(hex: theme.inkHex).opacity(0.65))
                                .frame(width: 34, height: 34)
                                .background(Color.white.opacity(0.85), in: Circle())
                                .accessibilityLabel("\(entry.title)を今日はやらない")
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        // Match the medium widget's row height.
                        .frame(height: 42)
                        .background(showRowBackground ? theme.palette(darkAppearance: false).card.opacity(0.96) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
            .padding(6)

            if showCharacter, !characterHidden, !previewEntries.isEmpty {
                // Match the medium widget: very small, bottom-right.
                CharacterPortrait(themeColor: Color(hex: theme.accentHex), happy: true,
                                  accessory: "season", sleeping: false,
                                  character: characterID, size: 20)
                    .opacity(0.95)
                    .allowsHitTesting(false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 3)
                    .padding(.bottom, 3)
            }
        }
        .frame(height: 168)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .id("\(tag)|\(scope)|\(includeOptional)|\(background)|\(showCharacter)|\(showRowBackground)|\(homeActionMode)|\(lockActionMode)|\(widgetPhoto.version)|\(widgetPhoto.enabled)|\(widgetPhoto.mode)|\(widgetPhoto.scale)|\(widgetPhoto.offsetX)|\(widgetPhoto.offsetY)|\(previewEntries.map(\.id).joined(separator: ","))")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("ウィジェットの見本")
    }

    private var previewRowTextColor: Color {
        if showRowBackground {
            return theme.palette(darkAppearance: false).text
        }
        if background == "simple" {
            return .primary
        }
        return previewInkColor
    }

    private var previewInkColor: Color {
        switch background {
        case "tag", "app": return .white
        case "simple": return .primary
        default: return theme.onBackgroundColor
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
                Label("ウィジェット共有が使えないため、写真はこのアプリ内にだけ保存され、ウィジェットとLive Activityには表示されません。",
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
                Text("全体表示").tag("fit")
                Text("いっぱい").tag("fill")
                Text("位置と拡大率").tag("adjust")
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
