import ActivityKit
import AppIntents
import SwiftUI
import UIKit
import WidgetKit

// MARK: - Configuration

struct WidgetTagEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "タグ")
    static var defaultQuery = WidgetTagQuery()

    var id: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(id)")
    }
}

struct WidgetTagQuery: EntityStringQuery {
    private var tagNames: [String] {
        let snapshotTags = PhoneWidgetStore.loadSnapshot()?.tags.map(\.name) ?? []
        return ["すべて"] + snapshotTags + ["なし"]
    }

    func entities(for identifiers: [String]) async throws -> [WidgetTagEntity] {
        identifiers.map { WidgetTagEntity(id: $0) }
    }

    func entities(matching string: String) async throws -> [WidgetTagEntity] {
        tagNames
            .filter { string.isEmpty || $0.localizedCaseInsensitiveContains(string) }
            .map { WidgetTagEntity(id: $0) }
    }

    func suggestedEntities() async throws -> [WidgetTagEntity] {
        tagNames.map { WidgetTagEntity(id: $0) }
    }
}

enum WidgetScopeOption: String, AppEnum {
    case automatic, all, today
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "表示範囲")
    static var caseDisplayRepresentations: [WidgetScopeOption: DisplayRepresentation] = [
        .automatic: "アプリの設定に従う",
        .all: "残り全部",
        .today: "今日の対象だけ"
    ]
}

enum WidgetIncludeOptionalOption: String, AppEnum {
    case automatic, yes, no
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "任意サイト")
    static var caseDisplayRepresentations: [WidgetIncludeOptionalOption: DisplayRepresentation] = [
        .automatic: "アプリの設定に従う",
        .yes: "含める",
        .no: "含めない"
    ]
}

enum WidgetBackgroundOption: String, AppEnum {
    case automatic, seasonal, tag, app, photo, simple
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "背景")
    static var caseDisplayRepresentations: [WidgetBackgroundOption: DisplayRepresentation] = [
        .automatic: "アプリの設定に従う",
        .seasonal: "季節テーマ",
        .tag: "タグ色",
        .app: "アプリと合わせる",
        .photo: "写真",
        .simple: "シンプル"
    ]
}

enum WidgetCharacterOption: String, AppEnum {
    case automatic, on, off
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "キャラクター")
    static var caseDisplayRepresentations: [WidgetCharacterOption: DisplayRepresentation] = [
        .automatic: "アプリの設定に従う",
        .on: "表示する",
        .off: "表示しない"
    ]
}

enum WidgetRowBackgroundOption: String, AppEnum {
    case automatic, on, off
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "行背景")
    static var caseDisplayRepresentations: [WidgetRowBackgroundOption: DisplayRepresentation] = [
        .automatic: "自動（アプリの設定）",
        .on: "あり",
        .off: "なし"
    ]
}

enum WidgetActionOption: String, AppEnum {
    case automatic, immediate, twoStep, displayOnly
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "操作")
    static var caseDisplayRepresentations: [WidgetActionOption: DisplayRepresentation] = [
        .automatic: "アプリの設定に従う",
        .immediate: "即時",
        .twoStep: "二段階",
        .displayOnly: "変更なし（表示だけ）"
    ]
}

enum WidgetFontSizeOption: String, AppEnum {
    case small, standard, large, extraLarge
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "文字サイズ")
    static var caseDisplayRepresentations: [WidgetFontSizeOption: DisplayRepresentation] = [
        .small: "小",
        .standard: "標準",
        .large: "大",
        .extraLarge: "特大"
    ]

    var scale: CGFloat {
        switch self {
        case .small: return 0.85
        case .standard: return 1
        case .large: return 1.15
        case .extraLarge: return 1.3
        }
    }
}

/// Scales a home-screen widget's whole content (text, icons and
/// buttons together) by laying it out in a proportionally smaller
/// or larger box and scaling that box back to the widget size.
/// Lock-screen families pass a scale of 1 and are unchanged.
private struct WidgetFontScaleModifier: ViewModifier {
    var scale: CGFloat

    func body(content: Content) -> some View {
        if scale == 1 {
            content
        } else {
            GeometryReader { geometry in
                content
                    .frame(width: geometry.size.width / scale,
                           height: geometry.size.height / scale)
                    .scaleEffect(scale, anchor: .topLeading)
            }
        }
    }
}

extension View {
    func widgetFontScale(_ scale: CGFloat) -> some View {
        modifier(WidgetFontScaleModifier(scale: scale))
    }
}

struct HelloWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "毎日ちょっとずつ"
    static var description = IntentDescription("表示するタグ、背景、操作の仕方を選べます。")

    @Parameter(title: "表示するタグ")
    var tag: WidgetTagEntity?

    @Parameter(title: "表示範囲", default: .automatic)
    var scope: WidgetScopeOption

    @Parameter(title: "任意サイト", default: .automatic)
    var includeOptional: WidgetIncludeOptionalOption

    @Parameter(title: "背景", default: .automatic)
    var background: WidgetBackgroundOption

    @Parameter(title: "キャラクター", default: .automatic)
    var character: WidgetCharacterOption

    @Parameter(title: "行背景", default: .automatic)
    var rowBackground: WidgetRowBackgroundOption

    @Parameter(title: "操作", default: .automatic)
    var actionMode: WidgetActionOption

    @Parameter(title: "文字サイズ", default: .standard)
    var fontSize: WidgetFontSizeOption

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary {
            \.$tag
            \.$scope
            \.$includeOptional
            \.$background
            \.$character
            \.$rowBackground
            \.$actionMode
            \.$fontSize
        }
    }
}

// MARK: - Done / skip action

struct HelloWidgetActionIntent: AppIntent {
    static var title: LocalizedStringResource = "済み・今日はやらない"
    static var isDiscoverable = false

    @Parameter(title: "項目")
    var entryID: String

    @Parameter(title: "操作")
    var action: String

    @Parameter(title: "論理日")
    var logicalDayEpoch: Double

    @Parameter(title: "操作方式")
    var mode: String

    init() {
        entryID = ""
        action = "done"
        logicalDayEpoch = 0
        mode = "immediate"
    }

    init(entryID: String, action: String, logicalDay: Date, mode: String) {
        self.entryID = entryID
        self.action = action
        self.logicalDayEpoch = logicalDay.timeIntervalSince1970
        self.mode = mode
    }

    func perform() async throws -> some IntentResult {
        // Face ID lock: actions are allowed only while titles show.
        guard AppLockStore.loadSharedConfig().allowsWidgetActions else {
            return .result()
        }
        let logicalDay = Date(timeIntervalSince1970: logicalDayEpoch)
        if mode == "twoStep", action != "start" {
            let confirmation = PhoneWidgetStore.loadConfirmation()
            let matches = confirmation?.entryID == entryID
                && confirmation?.action == action
                && confirmation?.logicalDay == logicalDay
            if !matches {
                PhoneWidgetStore.saveConfirmation(
                    PhoneWidgetConfirmation(entryID: entryID, action: action,
                                            logicalDay: logicalDay, createdAt: Date())
                )
                WidgetCenter.shared.reloadAllTimelines()
                return .result()
            }
        }
        PhoneWidgetStore.saveConfirmation(nil)
        let now = Date()
        let actionID = UUID()
        PhoneWidgetStore.enqueueAction(
            PhoneWidgetAction(id: actionID, entryID: entryID, action: action,
                              logicalDay: logicalDay, createdAt: now)
        )
        // Done/skip leaves a message with an undo button in the
        // row's place for about ten seconds (home-screen widget).
        if action == "done" || action == "skip",
           let snapshot = PhoneWidgetStore.loadSnapshot(),
           let day = snapshot.days.first(where: { $0.logicalDay == logicalDay }),
           var entry = day.entries.first(where: { $0.id == entryID }) {
            if entry.startedAt == nil {
                entry.startedAt = PhoneWidgetStore.startedAt(
                    entryID: entryID, logicalDay: logicalDay)
            }
            PhoneWidgetStore.saveFeedback(PhoneWidgetFeedback(
                id: actionID, action: action, logicalDay: logicalDay,
                entry: entry, createdAt: now,
                expiresAt: now.addingTimeInterval(10)))
        }
        // Try to reflect the start/finish in a Live Activity straight
        // away. If iOS rejects starting one from the widget extension,
        // the app reconciles when it next opens or returns foreground.
        if action == "start" {
            if let entry = PhoneWidgetStore.loadSnapshot()?.days
                .flatMap(\.entries)
                .first(where: { $0.id == entryID }) {
                await StartedEntryLiveActivityManager.upsertAndWait(
                    item: StartedEntryLiveActivityItem(
                        entryID: entry.id,
                        kind: entry.kind,
                        title: entry.title,
                        memo: entry.memo,
                        tag: entry.tags.first ?? "",
                        startedAt: entry.startedAt ?? now,
                        estimateMinutes: entry.estimateMinutes
                    ),
                    enabled: PomodoroStore.loadSettings().startedEntryLiveActivityEnabled
                )
            }
        } else if action == "done" || action == "skip" || action == "pause" {
            await StartedEntryLiveActivityManager.shared.end(entryID: entryID)
        }
        await syncRemainingLiveActivity(now: now)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// Keeps the remaining-task Live Activity in step with widget
/// actions, using every pending task in the snapshot minus the
/// ones already acted on. Sites are excluded.
private func syncRemainingLiveActivity(now: Date) async {
    // Keep the remaining-task activity in step with widget
    // actions too, using every pending task in the snapshot
    // minus the ones already acted on. Sites are excluded.
    if let snapshot = PhoneWidgetStore.loadSnapshot(),
       let day = snapshot.day(for: now) {
        let remaining = day.entries.filter {
            $0.kind == "task"
                && !PhoneWidgetStore.isActed(entryID: $0.id, logicalDay: day.logicalDay)
        }
        // Pausing a task completes that occurrence and creates a
        // remaining task when the app applies the action, so each
        // pending pause still counts as one incomplete task.
        let pausedTaskIDs = Set(PhoneWidgetStore.loadPendingActions()
            .filter { $0.action == "pause" && $0.entryID.hasPrefix("task-") }
            .map(\.entryID))
        let pausedTasks = day.entries.filter {
            $0.kind == "task" && pausedTaskIDs.contains($0.id)
        }
        let remainingCount = remaining.count + pausedTasks.count
        // Keep the snapshot order so a paused task stays in its
        // original place among the next three names.
        let orderedRemaining = day.entries.filter {
            $0.kind == "task"
                && (!PhoneWidgetStore.isActed(entryID: $0.id, logicalDay: day.logicalDay)
                    || pausedTaskIDs.contains($0.id))
        }
        await RemainingLiveActivityManager.syncAndWait(
            remainingCount: remainingCount,
            nextTitle: orderedRemaining.first?.title ?? "",
            nextTitles: orderedRemaining.prefix(3).map(\.title),
            nextTasks: orderedRemaining.prefix(3).map { entry in
                RemainingLiveActivityTask(
                    id: entry.id,
                    title: entry.title,
                    tag: entry.tags.first ?? "",
                    startedAt: pausedTaskIDs.contains(entry.id)
                        ? nil
                        : entry.startedAt
                            ?? PhoneWidgetStore.startedAt(
                                entryID: entry.id,
                                logicalDay: day.logicalDay
                            )
                )
            },
            nextTag: orderedRemaining.first?.tags.first ?? "",
            enabled: PomodoroStore.loadSettings()
                .showsRemainingLiveActivity(remainingCount: remainingCount),
            staleDate: snapshot.days.first { $0.validFrom > now }?.validFrom
        )
    }
}

/// Undo button on a done/skip feedback row in the home-screen
/// widget. Drops the queued action, or queues a reverse action
/// when the app already applied it.
struct HelloWidgetUndoIntent: AppIntent {
    static var title: LocalizedStringResource = "取り消し"
    static var isDiscoverable = false

    @Parameter(title: "操作")
    var feedbackID: String

    init() { feedbackID = "" }
    init(feedbackID: UUID) { self.feedbackID = feedbackID.uuidString }

    func perform() async throws -> some IntentResult {
        guard AppLockStore.loadSharedConfig().allowsWidgetActions,
              let id = UUID(uuidString: feedbackID),
              let feedback = PhoneWidgetStore.undoFeedback(id: id) else {
            return .result()
        }
        let now = Date()
        // The entry had been started before done/skip ended its
        // Live Activity; bring that activity back.
        if let startedAt = feedback.entry.startedAt {
            await StartedEntryLiveActivityManager.upsertAndWait(
                item: StartedEntryLiveActivityItem(
                    entryID: feedback.entry.id,
                    kind: feedback.entry.kind,
                    title: feedback.entry.title,
                    memo: feedback.entry.memo,
                    tag: feedback.entry.tags.first ?? "",
                    startedAt: startedAt,
                    estimateMinutes: feedback.entry.estimateMinutes
                ),
                enabled: PomodoroStore.loadSettings().startedEntryLiveActivityEnabled
            )
        }
        await syncRemainingLiveActivity(now: now)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

// MARK: - Inline date

/// "12/24(水)" for the lock-screen inline widget, which sits where
/// iOS normally shows the date, so the date stays visible.
private func inlineDateText(for date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ja_JP")
    formatter.dateFormat = "M/d"
    let weekdays = ["日", "月", "火", "水", "木", "金", "土"]
    let weekday = Calendar.current.component(.weekday, from: date)
    return "\(formatter.string(from: date))(\(weekdays[weekday - 1]))"
}

/// Midnights up to `limit`, so an inline widget's date rolls over at
/// midnight even when the logical day starts later (e.g. 5:00).
private func midnights(after now: Date, upTo limit: Date) -> [Date] {
    var result: [Date] = []
    var day = Calendar.current.startOfDay(for: now)
    while result.count < 8 {
        guard let next = Calendar.current.date(byAdding: .day, value: 1, to: day) else { break }
        if next > limit { break }
        result.append(next)
        day = next
    }
    return result
}

// MARK: - Timeline

struct HelloWidgetEntry: TimelineEntry {
    var date: Date
    var snapshot: PhoneWidgetSnapshot?
    var configuration: HelloWidgetConfigurationIntent
}

struct HelloWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> HelloWidgetEntry {
        HelloWidgetEntry(date: Date(), snapshot: PhoneWidgetStore.loadSnapshot(),
                         configuration: HelloWidgetConfigurationIntent())
    }

    func snapshot(for configuration: HelloWidgetConfigurationIntent, in context: Context) async -> HelloWidgetEntry {
        HelloWidgetEntry(date: Date(), snapshot: PhoneWidgetStore.loadSnapshot(),
                         configuration: configuration)
    }

    func timeline(for configuration: HelloWidgetConfigurationIntent, in context: Context) async -> Timeline<HelloWidgetEntry> {
        let now = Date()
        let snapshot = PhoneWidgetStore.loadSnapshot()
        var dates = [now]
        if let snapshot {
            // Switch at each logical-day rollover the snapshot covers,
            // even if the app is not opened in between.
            dates += snapshot.days.map(\.validFrom).filter { $0 > now }
        }
        let refresh = snapshot?.days.last.map {
            Calendar.current.date(byAdding: .day, value: 1, to: $0.validFrom) ?? now.addingTimeInterval(3600)
        } ?? now.addingTimeInterval(3600)
        dates += midnights(after: now, upTo: refresh)
        // Feedback rows disappear (and the next row slides up)
        // when their ten seconds run out.
        dates += PhoneWidgetStore.loadFeedbacks().map(\.expiresAt).filter { $0 > now }
        let entries = Array(Set(dates)).sorted().map {
            HelloWidgetEntry(date: $0, snapshot: snapshot, configuration: configuration)
        }
        return Timeline(entries: entries, policy: .after(max(refresh, now.addingTimeInterval(900))))
    }
}

// MARK: - Resolved configuration

private struct ResolvedWidgetConfig {
    var tag: String
    var tagDeleted: Bool
    var scope: String
    var includeOptional: Bool
    var background: String
    var showCharacter: Bool
    var showRowBackground: Bool
    var actionMode: String
}

private func resolveConfig(entry: HelloWidgetEntry, family: WidgetFamily) -> ResolvedWidgetConfig {
    let defaults = entry.snapshot?.defaults ?? PhoneWidgetDefaults()
    let config = entry.configuration
    let tag = config.tag?.id ?? defaults.tag
    let knownTags = Set((entry.snapshot?.tags.map(\.name) ?? []) + ["すべて", "なし"])
    let isLock = family == .accessoryCircular || family == .accessoryRectangular || family == .accessoryInline
    return ResolvedWidgetConfig(
        tag: tag,
        tagDeleted: entry.snapshot != nil && !knownTags.contains(tag),
        scope: config.scope == .automatic ? defaults.scope : config.scope.rawValue,
        includeOptional: config.includeOptional == .automatic
            ? defaults.includeOptional
            : config.includeOptional == .yes,
        background: config.background == .automatic ? defaults.background : config.background.rawValue,
        // "Automatic" follows the app: the widget character toggle
        // and the character-hidden setting both apply. Choosing
        // 表示する on this widget itself is an explicit override.
        showCharacter: config.character == .automatic
            ? defaults.showCharacter
                && entry.snapshot?.characterDisplayModeRaw != "hidden"
            : config.character == .on,
        showRowBackground: config.rowBackground == .automatic
            ? (defaults.showRowBackground ?? true)
            : config.rowBackground == .on,
        // Face ID lock: no actions while titles are hidden.
        actionMode: (entry.snapshot?.appLockDisplay ?? .show) != .show
            ? "displayOnly"
            : (config.actionMode == .automatic
                ? (isLock ? defaults.lockActionMode : defaults.homeActionMode)
                : config.actionMode.rawValue)
    )
}

private func matchesConfig(_ item: PhoneWidgetEntry, config: ResolvedWidgetConfig) -> Bool {
    let tagMatches: Bool
    switch config.tag {
    case "すべて": tagMatches = true
    case "なし": tagMatches = item.tags.isEmpty
    default: tagMatches = item.tags.contains(config.tag)
    }
    guard tagMatches else { return false }
    if config.scope == "today" {
        return item.isTodayTarget || (config.includeOptional && item.isOptionalTodayScope)
    }
    return !(item.isOptional && !config.includeOptional)
}

private func visibleEntries(entry: HelloWidgetEntry, config: ResolvedWidgetConfig) -> (day: PhoneWidgetDay?, entries: [PhoneWidgetEntry]) {
    guard let snapshot = entry.snapshot, !config.tagDeleted,
          let day = snapshot.day(for: entry.date) else {
        return (nil, [])
    }
    let filtered = day.entries.filter { item in
        matchesConfig(item, config: config)
            && !PhoneWidgetStore.isActed(entryID: item.id, logicalDay: day.logicalDay)
    }
    return (day, filtered)
}

/// One home-screen row: a normal entry, or the feedback message
/// standing in a done/skipped row's place.
private struct HomeRow: Identifiable {
    var entry: PhoneWidgetEntry
    var feedback: PhoneWidgetFeedback?
    var id: String { feedback.map { "feedback-\($0.id.uuidString)" } ?? entry.id }
}

private func homeRows(entry: HelloWidgetEntry, config: ResolvedWidgetConfig) -> (day: PhoneWidgetDay?, rows: [HomeRow]) {
    guard let snapshot = entry.snapshot, !config.tagDeleted,
          let day = snapshot.day(for: entry.date) else {
        return (nil, [])
    }
    let feedbacks = PhoneWidgetStore.activeFeedbacks(at: entry.date)
        .filter { $0.logicalDay == day.logicalDay && matchesConfig($0.entry, config: config) }
    var rows: [HomeRow] = []
    var placedFeedbackIDs: Set<UUID> = []
    for item in day.entries where matchesConfig(item, config: config) {
        if let feedback = feedbacks.first(where: { $0.entry.id == item.id }) {
            rows.append(HomeRow(entry: item, feedback: feedback))
            placedFeedbackIDs.insert(feedback.id)
        } else if !PhoneWidgetStore.isActed(entryID: item.id, logicalDay: day.logicalDay) {
            rows.append(HomeRow(entry: item, feedback: nil))
        }
    }
    // The app may already have applied the action and published a
    // snapshot without the entry; the message still holds its
    // place (by the row's old position) until it expires.
    for feedback in feedbacks where !placedFeedbackIDs.contains(feedback.id) {
        let index = min(max(feedback.entry.sortIndex, 0), rows.count)
        rows.insert(HomeRow(entry: feedback.entry, feedback: feedback), at: index)
    }
    // Rows brought back by undo whose entry is not in the latest
    // snapshot yet.
    for restored in PhoneWidgetStore.loadRestoredEntries()
    where restored.logicalDay == day.logicalDay
        && matchesConfig(restored.entry, config: config)
        && !rows.contains(where: { $0.entry.id == restored.entry.id })
        && !PhoneWidgetStore.isActed(entryID: restored.entry.id, logicalDay: day.logicalDay) {
        let index = min(max(restored.entry.sortIndex, 0), rows.count)
        rows.insert(HomeRow(entry: restored.entry, feedback: nil), at: index)
    }
    return (day, rows)
}

// MARK: - Views

struct HelloWidgetView: View {
    var entry: HelloWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    private var config: ResolvedWidgetConfig { resolveConfig(entry: entry, family: family) }
    private var theme: SeasonalThemeDefinition {
        guard let snapshot = entry.snapshot else {
            return SeasonalThemeCatalog.spring
        }
        if snapshot.themeMode == "manual" {
            return SeasonalThemeCatalog.definition(id: snapshot.selectedThemeID)
        }
        if let event = SeasonalThemeCatalog.eventInPeriod(on: entry.date) {
            return event
        }
        let season = SeasonalThemeCatalog.seasonID(for: entry.date)
        let available = season == snapshot.initialFreeThemeID
            || snapshot.unlockedThemeIDs.contains("theme:\(season)")
        return SeasonalThemeCatalog.definition(id: available ? season : snapshot.initialFreeThemeID)
    }

    var body: some View {
        let result = visibleEntries(entry: entry, config: config)
        Group {
            if (entry.snapshot?.appLockDisplay ?? .show) == .hide {
                lockedView
            } else if (entry.snapshot?.appLockDisplay ?? .show) == .countOnly {
                countOnlyView(count: result.entries.count)
            } else {
            switch family {
            case .accessoryCircular:
                circularView(count: result.entries.count)
            case .accessoryRectangular:
                rectangularView(day: result.day, entries: result.entries)
            case .accessoryInline:
                inlineView(count: result.entries.count)
            default:
                homeView(day: result.day, entries: result.entries)
            }
            }
        }
        .widgetFontScale(family == .systemMedium || family == .systemLarge
                         ? entry.configuration.fontSize.scale : 1)
        .containerBackground(for: .widget) { backgroundView }
        .widgetURL(tagURL)
    }

    private var tagURL: URL? {
        let encoded = config.tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        return URL(string: "mainichi-chotto://tag/\(encoded)")
    }

    /// Face ID lock, 内容を隠す: character and a lock note only.
    private var lockedView: some View {
        VStack(spacing: 4) {
            if family == .accessoryInline {
                Label("ロック中", systemImage: "lock.fill")
            } else {
                Image(systemName: "lock.fill")
                    .font(.title3.weight(.bold))
                if family != .accessoryCircular {
                    Text("ロック中")
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                }
            }
        }
        .foregroundStyle(family == .accessoryCircular
                         || family == .accessoryRectangular
                         || family == .accessoryInline
                         ? Color.primary
                         : theme.onBackgroundColor)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel("ロック中")
    }

    /// Face ID lock, 件数だけ表示: the remaining count, no titles.
    private func countOnlyView(count: Int) -> some View {
        Group {
            switch family {
            case .accessoryCircular:
                circularView(count: count)
            case .accessoryInline:
                Label("\(inlineDateText(for: entry.date)) あと\(count)件",
                      systemImage: "pawprint.fill")
            case .accessoryRectangular:
                HStack(spacing: 4) {
                    Image(systemName: "pawprint.fill")
                        .font(.subheadline.weight(.bold))
                    Text("残り\(count)件")
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: .topLeading)
            default:
                HStack(spacing: 10) {
                    if config.showCharacter {
                        WidgetCharacterFace(
                            characterID: entry.snapshot?.characterID ?? "bear",
                            sleeping: count == 0,
                            size: family == .systemLarge ? 76 : 58,
                            accent: Color(hex: theme.accentHex))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(count == 0 ? "今日はおしまい" : "残り\(count)件")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(theme.onBackgroundColor)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(family == .systemLarge ? 8 : 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: .leading)
            }
        }
        .accessibilityLabel("残り\(count)件")
    }

    @ViewBuilder
    private var backgroundView: some View {
        switch family {
        case .accessoryCircular, .accessoryRectangular, .accessoryInline:
            AccessoryWidgetBackground()
        default:
            switch config.background {
            case "simple":
                Color(.systemBackground)
            case "tag":
                LinearGradient(colors: [tagColor, tagColor.opacity(0.82)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            case "app":
                LinearGradient(colors: [appColor, appColor.opacity(0.82)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            case "photo":
                if let photo = entry.snapshot?.defaults.widgetPhoto, photo.enabled,
                   SurfacePhotoStore.loadImageData(.widget) != nil {
                    ZStack {
                        SurfacePhotoBackgroundView(kind: .widget, settings: photo, veilOpacity: 0.45)
                        LiveActivitySeasonalDecorations(theme: theme)
                    }
                } else {
                    WidgetSeasonalBackground(theme: theme,
                                             specialBackgroundID: entry.snapshot?.specialBackgroundID ?? "standard")
                }
            default:
                WidgetSeasonalBackground(theme: theme,
                                         specialBackgroundID: entry.snapshot?.specialBackgroundID ?? "standard")
            }
        }
    }

    private var tagColor: Color {
        let raw = entry.snapshot?.tags.first { $0.name == config.tag }?.colorRaw ?? ""
        switch raw {
        case "blue": return .blue
        case "green": return .green
        case "orange": return .orange
        case "pink": return .pink
        case "purple": return .purple
        case "gray": return .gray
        default: return Color(hex: theme.accentHex)
        }
    }

    private var appColor: Color {
        switch entry.snapshot?.themeColorRaw ?? "teal" {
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

    // Home screen

    private func homeView(day: PhoneWidgetDay?, entries: [PhoneWidgetEntry]) -> some View {
        let limit = family == .systemLarge ? 5 : 3
        let rows = homeRows(entry: entry, config: config).rows
        let mediumCharacter = family != .systemLarge && config.showCharacter && !rows.isEmpty && !config.tagDeleted
        return ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: family == .systemLarge ? 6 : 4) {
                if config.tagDeleted {
                    Spacer()
                } else if entry.snapshot == nil {
                    Text(PhoneWidgetStore.isAppGroupAvailable
                         ? "アプリを開いてください"
                         : "共有設定が使えません")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(theme.onBackgroundColor)
                    Spacer()
                } else if rows.isEmpty {
                    HStack(spacing: 10) {
                        if config.showCharacter {
                            WidgetCharacterFace(characterID: entry.snapshot?.characterID ?? "bear",
                                                sleeping: true, size: family == .systemLarge ? 76 : 58,
                                                accent: Color(hex: theme.accentHex))
                        }
                        Text("今日はおしまい")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(theme.onBackgroundColor)
                        Spacer()
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    ForEach(Array(rows.prefix(limit))) { row in
                        if let feedback = row.feedback {
                            feedbackRow(feedback: feedback)
                        } else {
                            homeRow(item: row.entry, day: day)
                        }
                    }
                    if family == .systemLarge {
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(family == .systemLarge ? 8 : 6)
            // Medium: stretch the rows to fill the whole height
            // instead of leaving empty space above them.
            .frame(maxWidth: family == .systemMedium ? .infinity : nil,
                   maxHeight: family == .systemMedium ? .infinity : nil,
                   alignment: .topLeading)

            if mediumCharacter {
                // Very small, tucked into the bottom-right corner so
                // every row keeps the full width.
                WidgetCharacterFace(characterID: entry.snapshot?.characterID ?? "bear",
                                    sleeping: false, size: 20,
                                    accent: Color(hex: theme.accentHex))
                    .opacity(0.95)
                    .allowsHitTesting(false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 3)
                    .padding(.bottom, 3)
            }

            if family == .systemLarge, config.showCharacter, !rows.isEmpty, !config.tagDeleted {
                WidgetCharacterFace(characterID: entry.snapshot?.characterID ?? "bear",
                                    sleeping: false, size: 66,
                                    accent: Color(hex: theme.accentHex))
                    .padding(.trailing, 2)
                    .opacity(0.95)
                    .allowsHitTesting(false)
            }
        }
    }

    /// 「済みにしました　取り消し」 standing in the row's place
    /// for about ten seconds after a done/skip tap.
    private func feedbackRow(feedback: PhoneWidgetFeedback) -> some View {
        let isDone = feedback.action == "done"
        return HStack(spacing: family == .systemLarge ? 7 : 5) {
            Image(systemName: isDone ? "pawprint.fill" : "shoeprints.fill")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Color(hex: theme.accentHex))
            Text(isDone ? "済みにしました" : "今日はやらないにしました")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(rowTextColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            Button(intent: HelloWidgetUndoIntent(feedbackID: feedback.id)) {
                Text("取り消し")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(hex: theme.accentHex), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(feedback.entry.title)の\(isDone ? "済み" : "今日はやらない")を取り消す")
        }
        .padding(.horizontal, family == .systemLarge ? 8 : 6)
        .padding(.vertical, family == .systemLarge ? 7 : 3)
        .frame(height: family == .systemMedium || family == .systemLarge ? nil : 42)
        .frame(maxHeight: family == .systemMedium ? .infinity : nil)
        .background(config.showRowBackground ? theme.cardColor(darkAppearance: colorScheme == .dark).opacity(0.96) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 14))
    }

    private func homeRow(item: PhoneWidgetEntry, day: PhoneWidgetDay?) -> some View {
        HStack(spacing: family == .systemLarge ? 7 : 5) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(rowTextColor)
                    .lineLimit(1)
                if !item.memo.isEmpty {
                    Text(item.memo)
                        .font(.caption)
                        .foregroundStyle(config.showRowBackground ? theme.cardSecondaryColor(darkAppearance: colorScheme == .dark) : rowTextColor.opacity(0.85))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if isStarted(item: item, day: day) {
                if config.actionMode != "displayOnly", let day {
                    actionButton(item: item, day: day, action: "pause")
                } else {
                    Text("開始中")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.teal)
                }
            } else if item.kind == "task", config.actionMode != "displayOnly", let day {
                // Sites open from the row tap, so only tasks need a
                // start button; the freed space goes to the title.
                actionButton(item: item, day: day, action: "start")
            }
            if config.actionMode != "displayOnly", let day {
                actionButton(item: item, day: day, action: "done")
                actionButton(item: item, day: day, action: "skip")
            }
        }
        .padding(.horizontal, family == .systemLarge ? 8 : 6)
        .padding(.vertical, family == .systemLarge ? 7 : 3)
        // Medium: rows stretch to fill the widget height evenly.
        .frame(height: family == .systemMedium || family == .systemLarge ? nil : 42)
        .frame(maxHeight: family == .systemMedium ? .infinity : nil)
        .background(config.showRowBackground ? theme.cardColor(darkAppearance: colorScheme == .dark).opacity(0.96) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 14))
    }

    /// Without the white row background the title sits directly on
    /// the widget background, so follow that background's text color.
    private var rowTextColor: Color {
        if config.showRowBackground {
            return theme.cardTextColor(darkAppearance: colorScheme == .dark)
        }
        if config.background == "simple" {
            return .primary
        }
        return theme.onBackgroundColor
    }

    private func isStarted(item: PhoneWidgetEntry, day: PhoneWidgetDay?) -> Bool {
        if item.startedAt != nil { return true }
        guard let day else { return false }
        return PhoneWidgetStore.startedAt(entryID: item.id, logicalDay: day.logicalDay) != nil
    }

    private func actionButton(item: PhoneWidgetEntry, day: PhoneWidgetDay, action: String) -> some View {
        let confirmation = PhoneWidgetStore.loadConfirmation()
        let confirming = config.actionMode == "twoStep"
            && confirmation?.entryID == item.id
            && confirmation?.action == action
            && confirmation?.logicalDay == day.logicalDay
        let isDone = action == "done"
        let isStart = action == "start"
        let isPause = action == "pause"
        return Button(intent: HelloWidgetActionIntent(entryID: item.id, action: action,
                                                      logicalDay: day.logicalDay,
                                                      mode: config.actionMode)) {
            ZStack {
                Circle()
                    .fill(confirming
                          ? Color.orange
                          : (isDone || isStart || isPause ? Color(hex: theme.accentHex) : Color.white.opacity(0.9)))
                Image(systemName: confirming ? "checkmark" : (isStart ? "play.fill" : (isPause ? "pause.fill" : (isDone ? "pawprint.fill" : "shoeprints.fill"))))
                    .font(.system(size: isDone ? 18 : 16, weight: .bold))
                    .foregroundStyle(isDone || isStart || isPause || confirming
                                     ? Color.white
                                     : Color(hex: theme.inkHex).opacity(0.65))
            }
            .frame(width: family == .systemLarge ? 40 : 34, height: family == .systemLarge ? 40 : 34)
            .overlay {
                if confirming {
                    Circle().stroke(Color.orange, lineWidth: 2.5)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(confirming
                            ? "\(item.title)を\(isPause ? "一時停止" : (isDone ? "済み" : "今日はやらない"))で確定する"
                            : "\(item.title)を\(isStart ? "開始する" : (isPause ? "一時停止する" : (isDone ? "済みにする" : "今日はやらない")))")
        .accessibilityHint(config.actionMode == "twoStep" && !confirming && !isStart && !isPause
                           ? "もう一度押すと確定します"
                           : "")
    }

    // Lock screen

    private func circularView(count: Int) -> some View {
        VStack(spacing: 1) {
            Image(systemName: "pawprint.fill")
                .font(.system(size: 17, weight: .bold))
            Text("\(count)")
                .font(.title3.weight(.bold))
        }
        .accessibilityLabel("\(config.tag)の残り\(count)件")
    }

    private func rectangularView(day: PhoneWidgetDay?, entries: [PhoneWidgetEntry]) -> some View {
        // The accessory frame itself is fixed by iOS, so use its full
        // width for the title and give the actions their own bottom row.
        // Each button then gets a much wider tap target than the old
        // 30pt circles squeezed beside the text.
        VStack(alignment: .leading, spacing: 3) {
            if entries.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "pawprint.fill")
                        .font(.subheadline.weight(.bold))
                    Text(config.tagDeleted ? "" : "今日はおしまい")
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if !config.tagDeleted {
                        Text(config.tag)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "pawprint.fill")
                        .font(.subheadline.weight(.bold))
                    Text(entries[0].title)
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    Text("\(config.tag) 残り\(entries.count)件")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                if config.actionMode != "displayOnly", let day, let first = entries.first {
                    HStack(spacing: 6) {
                        if isStarted(item: first, day: day) {
                            lockActionButton(item: first, day: day, action: "pause")
                        } else if first.kind == "task" {
                            // Sites open from the row tap, so only
                            // tasks need a start button here.
                            lockActionButton(item: first, day: day, action: "start")
                        }
                        lockActionButton(item: first, day: day, action: "done")
                        lockActionButton(item: first, day: day, action: "skip")
                    }
                } else {
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
    }

    private func lockActionButton(item: PhoneWidgetEntry, day: PhoneWidgetDay, action: String) -> some View {
        let confirmation = PhoneWidgetStore.loadConfirmation()
        let confirming = config.actionMode == "twoStep"
            && confirmation?.entryID == item.id
            && confirmation?.action == action
            && confirmation?.logicalDay == day.logicalDay
        let isDone = action == "done"
        let isStart = action == "start"
        let isPause = action == "pause"
        return Button(intent: HelloWidgetActionIntent(entryID: item.id, action: action,
                                                      logicalDay: day.logicalDay,
                                                      mode: config.actionMode)) {
            Image(systemName: confirming ? "checkmark" : (isStart ? "play.fill" : (isPause ? "pause.fill" : (isDone ? "pawprint.fill" : "shoeprints.fill"))))
                .font(.system(size: 20, weight: .bold))
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(confirming ? Color.orange.opacity(0.85) : Color.white.opacity(0.18),
                            in: Capsule())
                .overlay {
                    Capsule()
                        .stroke(confirming ? Color.orange : Color.white.opacity(0.35),
                                lineWidth: confirming ? 2 : 1)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(confirming
                            ? "\(item.title)を\(isPause ? "一時停止" : (isDone ? "済み" : "今日はやらない"))で確定する"
                            : "\(item.title)を\(isStart ? "開始する" : (isPause ? "一時停止する" : (isDone ? "済みにする" : "今日はやらない")))")
        .accessibilityHint(config.actionMode == "twoStep" && !confirming && !isStart && !isPause
                           ? "もう一度押すと確定します"
                           : "")
    }

    private func inlineView(count: Int) -> some View {
        let dateText = inlineDateText(for: entry.date)
        return Label(config.tagDeleted ? dateText : "\(dateText) \(config.tag) あと\(count)件",
                     systemImage: "pawprint.fill")
            .accessibilityLabel(config.tagDeleted
                                ? dateText
                                : "\(dateText)、\(config.tag)の残り\(count)件")
    }
}

/// User-chosen background photo for a widget / Live Activity,
/// read from the App Group container. A veil sits over the
/// photo so the foreground text and white cards stay readable; the
/// character is drawn by the foreground views as before.
struct SurfacePhotoBackgroundView: View {
    let kind: SurfacePhotoKind
    let settings: SurfacePhotoSettings
    var veilOpacity: Double = 0.45
    var veilColor: Color = .white

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.white
                if settings.enabled,
                   let data = SurfacePhotoStore.loadImageData(kind),
                   let image = UIImage(data: data) {
                    photoImage(image, size: geo.size)
                }
                veilColor.opacity(veilOpacity)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func photoImage(_ image: UIImage, size: CGSize) -> some View {
        switch settings.mode {
        case "fit":
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: size.width, height: size.height)
        case "adjust":
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .scaleEffect(CGFloat(max(0.5, min(3, settings.scale))))
                .offset(x: CGFloat(settings.offsetX) * size.width * 0.35,
                        y: CGFloat(settings.offsetY) * size.height * 0.35)
                .clipped()
        default:
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
        }
    }
}

extension View {
    /// Live Activity lock-screen photo background. Falls back to
    /// the activity background tint when no photo is enabled.
    func liveActivityPhotoBackground(_ settings: SurfacePhotoSettings?) -> some View {
        background {
            if let settings, settings.enabled,
               SurfacePhotoStore.loadImageData(.liveActivity) != nil {
                SurfacePhotoBackgroundView(
                    kind: .liveActivity,
                    settings: settings,
                    veilOpacity: 0.45,
                    veilColor: .black
                )
            }
        }
    }
}

/// Seasonal gradient and decorations for the widget, drawn with
/// shapes and symbols (no sample screenshots).
struct WidgetSeasonalBackground: View {
    let theme: SeasonalThemeDefinition
    var specialBackgroundID: String = "standard"

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if theme.id == SeasonalThemeCatalog.none.id {
                    Color(.systemBackground)
                } else {
                    LinearGradient(
                        colors: theme.backgroundHex.map { Color(hex: $0) },
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                }
                ForEach(0..<(theme.isPlain ? 0 : (specialBackgroundID == "standard" ? 18 : 28)), id: \.self) { index in
                    let symbols = specialBackgroundID == "starry"
                        ? ["star.fill", "sparkles", "moon.fill"]
                        : (specialBackgroundID == "petalSnow"
                            ? ["camera.macro", "snowflake", "heart.fill", "sparkles"]
                            : theme.decorationSymbols)
                    Image(systemName: symbols[index % symbols.count])
                        .font(.system(size: 15 + CGFloat(index % 4) * 5, weight: .bold))
                        .foregroundStyle(Color(hex: theme.decorationHexes[index % theme.decorationHexes.count]).opacity(0.92))
                        .shadow(color: Color.white.opacity(0.55), radius: 2, x: 0, y: 1)
                        .rotationEffect(.degrees(Double(index % 7) * 18 - 40))
                        .position(x: geo.size.width * (0.05 + 0.9 * Double((index * 73 + 19) % 97) / 97),
                                  y: geo.size.height * (0.05 + 0.9 * Double((index * 41 + 7) % 89) / 89))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Seasonal decorations around the edge of a Live Activity lock
/// screen view. The activity background tint alone showed no theme
/// at all, so scatter the theme symbols along the perimeter where
/// they do not sit under the text or buttons.
struct LiveActivitySeasonalDecorations: View {
    let theme: SeasonalThemeDefinition

    init(backgroundHex: [String]) {
        theme = SeasonalThemeCatalog.definition(backgroundHex: backgroundHex)
    }

    init(theme: SeasonalThemeDefinition) {
        self.theme = theme
    }

    @ViewBuilder
    var body: some View {
        if theme.isPlain {
            EmptyView()
        } else {
        GeometryReader { geo in
            let spots: [(CGFloat, CGFloat)] = [
                (0.03, 0.10), (0.10, 0.92), (0.24, 0.04), (0.42, 0.96),
                (0.60, 0.04), (0.78, 0.94), (0.93, 0.08), (0.97, 0.55),
                (0.03, 0.52), (0.88, 0.96), (0.16, 0.06), (0.70, 0.05),
            ]
            ForEach(0..<spots.count, id: \.self) { index in
                Image(systemName: theme.decorationSymbols[index % theme.decorationSymbols.count])
                    .font(.system(size: 15 + CGFloat(index % 3) * 5, weight: .bold))
                    .foregroundStyle(Color(hex: theme.decorationHexes[index % theme.decorationHexes.count]).opacity(0.85))
                    .shadow(color: Color.white.opacity(0.5), radius: 2, x: 0, y: 1)
                    .rotationEffect(.degrees(Double(index % 7) * 18 - 40))
                    .position(x: geo.size.width * spots[index].0,
                              y: geo.size.height * spots[index].1)
            }
        }
        .accessibilityHidden(true)
        }
    }
}

/// Lock-screen Live Activity text colour. Seasonal themes keep the
/// white text; plain light themes need dark text, and a photo
/// background (dark veil) always keeps white.
private func liveActivityForeground(backgroundHex: [String],
                                    photo: SurfacePhotoSettings?) -> Color {
    if photo?.enabled == true { return .white }
    let theme = SeasonalThemeCatalog.definition(backgroundHex: backgroundHex)
    // The activity background tint is the theme colour itself
    // (light grey for "テーマなし") even in dark mode, so keep
    // the fixed on-background colour here instead of .primary.
    return theme.isPlain ? Color(hex: theme.onBackgroundHex) : .white
}

/// Small drawn character face for the widget.
struct WidgetCharacterFace: View {
    var characterID: String = "bear"
    var sleeping: Bool = false
    var size: CGFloat = 56
    var accent: Color = .pink

    private var bodyColor: Color {
        switch characterID {
        case "cat": return Color(red: 0.98, green: 0.72, blue: 0.42)
        case "rabbit", "sheep": return Color(red: 0.98, green: 0.94, blue: 0.92)
        case "penguin": return Color(red: 0.30, green: 0.36, blue: 0.48)
        case "bird": return Color(red: 0.55, green: 0.80, blue: 0.95)
        case "panda": return .white
        case "hamster": return Color(red: 0.96, green: 0.80, blue: 0.58)
        case "frog": return Color(red: 0.55, green: 0.82, blue: 0.55)
        default: return Color(red: 0.78, green: 0.55, blue: 0.36)
        }
    }

    var body: some View {
        ZStack {
            // Ears
            Circle().fill(bodyColor)
                .frame(width: size * 0.34, height: size * 0.34)
                .offset(x: -size * 0.30, y: -size * 0.32)
            Circle().fill(bodyColor)
                .frame(width: size * 0.34, height: size * 0.34)
                .offset(x: size * 0.30, y: -size * 0.32)
            Circle().fill(Color.pink.opacity(0.65))
                .frame(width: size * 0.16, height: size * 0.16)
                .offset(x: -size * 0.30, y: -size * 0.32)
            Circle().fill(Color.pink.opacity(0.65))
                .frame(width: size * 0.16, height: size * 0.16)
                .offset(x: size * 0.30, y: -size * 0.32)
            // Head
            Ellipse().fill(bodyColor)
                .frame(width: size * 0.92, height: size * 0.82)
            Ellipse().fill(Color.white.opacity(0.92))
                .frame(width: size * 0.46, height: size * 0.34)
                .offset(y: size * 0.16)
            // Eyes
            if sleeping {
                Capsule().fill(Color.brown)
                    .frame(width: size * 0.14, height: 2.5)
                    .offset(x: -size * 0.18, y: -size * 0.06)
                Capsule().fill(Color.brown)
                    .frame(width: size * 0.14, height: 2.5)
                    .offset(x: size * 0.18, y: -size * 0.06)
                Text("Zzz")
                    .font(.system(size: size * 0.26, weight: .bold))
                    .foregroundStyle(accent)
                    .offset(x: size * 0.48, y: -size * 0.42)
            } else {
                Circle().fill(Color.brown)
                    .frame(width: size * 0.09, height: size * 0.11)
                    .offset(x: -size * 0.18, y: -size * 0.06)
                Circle().fill(Color.brown)
                    .frame(width: size * 0.09, height: size * 0.11)
                    .offset(x: size * 0.18, y: -size * 0.06)
            }
            // Nose and cheeks
            Ellipse().fill(Color.brown)
                .frame(width: size * 0.14, height: size * 0.10)
                .offset(y: size * 0.10)
            Circle().fill(Color.pink.opacity(0.55))
                .frame(width: size * 0.18, height: size * 0.13)
                .offset(x: -size * 0.32, y: size * 0.14)
            Circle().fill(Color.pink.opacity(0.55))
                .frame(width: size * 0.18, height: size * 0.13)
                .offset(x: size * 0.32, y: size * 0.14)
        }
        .frame(width: size * 1.12, height: size * 1.08)
        .accessibilityHidden(true)
    }
}

extension SeasonalThemeDefinition {
    /// Text colour on the theme background. "テーマなし" follows
    /// the system appearance (its background is the system
    /// background), so dark mode needs light text; solid colours
    /// and seasonal themes keep their fixed colour.
    var onBackgroundColor: Color {
        id == SeasonalThemeCatalog.none.id ? .primary : Color(hex: onBackgroundHex)
    }

    /// Card colours from the shared theme palette, matching the app.
    func cardColor(darkAppearance: Bool) -> Color {
        Color(hex: cardPaletteHex(darkAppearance: darkAppearance).background)
    }
    func cardTextColor(darkAppearance: Bool) -> Color {
        Color(hex: cardPaletteHex(darkAppearance: darkAppearance).text)
    }
    func cardSecondaryColor(darkAppearance: Bool) -> Color {
        Color(hex: cardPaletteHex(darkAppearance: darkAppearance).secondary)
    }
}

extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

struct HelloWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "HelloWidget",
                               intent: HelloWidgetConfigurationIntent.self,
                               provider: HelloWidgetProvider()) { entry in
            HelloWidgetView(entry: entry)
        }
        .configurationDisplayName("毎日ちょっとずつ")
        .description("指定したタグの残りを表示して、肉球で済み、足跡で今日はやらないにできます。")
        .supportedFamilies([.systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct HelloWidgetBundle: WidgetBundle {
    var body: some Widget {
        HelloWidget()
        PomodoroWidget()
        HealthStepsWidget()
        DailyNoteWidget()
        StandByWidget()
        PomodoroLiveActivity()
        StartedEntryLiveActivity()
        RemainingLiveActivity()
    }
}


struct PomodoroWidgetIntent: AppIntent {
    static var title: LocalizedStringResource = "ポモドーロを操作"
    static var isDiscoverable = false

    @Parameter(title: "操作")
    var action: String

    init() { action = "startFocus" }
    init(action: String) { self.action = action }

    func perform() async throws -> some IntentResult {
        // Face ID lock: widget actions are allowed only while the
        // widget display is そのまま表示 (same rule as done/skip).
        guard AppLockStore.loadSharedConfig().allowsWidgetActions else {
            return .result()
        }
        _ = PomodoroStore.perform(action: action)
        await PomodoroLiveActivityManager.syncCurrentAndWait()
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct PomodoroWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "ポモドーロ"
    static var description = IntentDescription("文字サイズを選べます。")

    @Parameter(title: "文字サイズ", default: .standard)
    var fontSize: WidgetFontSizeOption

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary {
            \.$fontSize
        }
    }
}

struct PomodoroWidgetEntry: TimelineEntry {
    var date: Date
    var settings: PomodoroSettings
    var state: PomodoroState
    var snapshot: PhoneWidgetSnapshot? = nil
    var isAppGroupAvailable: Bool = true
    var configuration: PomodoroWidgetConfigurationIntent = PomodoroWidgetConfigurationIntent()
}

struct PomodoroWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> PomodoroWidgetEntry {
        PomodoroWidgetEntry(date: Date(), settings: PomodoroSettings(), state: PomodoroState())
    }

    func snapshot(for configuration: PomodoroWidgetConfigurationIntent,
                  in context: Context) async -> PomodoroWidgetEntry {
        makeEntry(at: Date(), configuration: configuration)
    }

    func timeline(for configuration: PomodoroWidgetConfigurationIntent,
                  in context: Context) async -> Timeline<PomodoroWidgetEntry> {
        let now = Date()
        var entries = [makeEntry(at: now, configuration: configuration)]
        let state = entries[0].state
        if let endsAt = state.endsAt, state.pausedRemainingSeconds == nil, endsAt > now {
            entries.append(makeEntry(at: endsAt, configuration: configuration))
        }
        // Roll the inline date over at midnight.
        let midnight = Calendar.current.date(
            byAdding: .day, value: 1,
            to: Calendar.current.startOfDay(for: now)) ?? now.addingTimeInterval(3600)
        if entries.last.map({ $0.date < midnight }) ?? true {
            entries.append(makeEntry(at: midnight, configuration: configuration))
        }
        return Timeline(entries: entries, policy: .after(midnight))
    }

    private func makeEntry(at date: Date,
                           configuration: PomodoroWidgetConfigurationIntent) -> PomodoroWidgetEntry {
        let settings = PomodoroStore.loadSettings()
        // Do not persist here: entries are also built for future dates
        // (phase end, midnight), and persisting their effective state
        // would finish the timer early in the app.
        let state = PomodoroStore.loadState().effective(at: date)
        return PomodoroWidgetEntry(date: date, settings: settings, state: state,
                                   snapshot: PhoneWidgetStore.loadSnapshot(),
                                   isAppGroupAvailable: PomodoroStore.isAppGroupAvailable,
                                   configuration: configuration)
    }
}

struct PomodoroWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    var entry: PomodoroWidgetEntry

    private var state: PomodoroState { entry.state.effective(at: entry.date) }

    private var theme: SeasonalThemeDefinition {
        guard let snapshot = entry.snapshot else { return SeasonalThemeCatalog.spring }
        if snapshot.themeMode == "manual" {
            return SeasonalThemeCatalog.definition(id: snapshot.selectedThemeID)
        }
        if let event = SeasonalThemeCatalog.eventInPeriod(on: entry.date) {
            return event
        }
        let season = SeasonalThemeCatalog.seasonID(for: entry.date)
        let available = season == snapshot.initialFreeThemeID
            || snapshot.unlockedThemeIDs.contains("theme:\(season)")
        return SeasonalThemeCatalog.definition(id: available ? season : snapshot.initialFreeThemeID)
    }

    private var appColor: Color {
        switch entry.snapshot?.themeColorRaw ?? "teal" {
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

    private var inkColor: Color { theme.cardTextColor(darkAppearance: colorScheme == .dark) }
    private var isAccessory: Bool {
        family == .accessoryCircular || family == .accessoryRectangular || family == .accessoryInline
    }
    private var showsCharacter: Bool {
        (entry.snapshot?.defaults.showCharacter ?? true)
            && entry.snapshot?.characterDisplayModeRaw != "hidden"
    }

    private var lockDisplay: AppLockWidgetDisplay {
        entry.snapshot?.appLockDisplay ?? .show
    }

    var body: some View {
        Group {
            if lockDisplay == .hide {
                if family == .accessoryInline {
                    Label("ロック中", systemImage: "lock.fill")
                } else {
                    VStack(spacing: 4) {
                        Image(systemName: "lock.fill")
                            .font(.title3.weight(.bold))
                        if family != .accessoryCircular {
                            Text("ロック中")
                                .font(.headline.weight(.semibold))
                                .lineLimit(1)
                        }
                    }
                }
            } else if !entry.isAppGroupAvailable {
                Text(family == .accessoryInline || family == .accessoryCircular
                     ? "共有不可"
                     : "共有設定が使えません")
                    .font(.subheadline.weight(.bold))
                    .multilineTextAlignment(.center)
                    .padding(8)
            } else {
            switch family {
            case .accessoryInline:
                // Timer text so the remaining time counts down on
                // the Lock Screen instead of freezing at the entry.
                if let endsAt = state.endsAt, state.pausedRemainingSeconds == nil,
                   state.phase.isRunningPhase {
                    Text("\(inlineDateText(for: entry.date)) \(state.phase.label) ")
                        + Text(timerInterval: entry.date...max(entry.date, endsAt),
                               countsDown: true)
                } else {
                    Text("\(inlineDateText(for: entry.date)) \(state.phase.label) \(remainingText)")
                }
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        TomatoIcon(size: 15)
                        accessoryRemainingText
                            .font(.caption.monospacedDigit().weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
            case .accessoryRectangular:
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        PomodoroTomatoLabel(text: state.phase.label, iconSize: 16)
                            .font(.subheadline.weight(.bold))
                        accessoryRemainingText
                            .font(.title2.monospacedDigit().weight(.bold))
                    }
                    Spacer(minLength: 4)
                    actionButtons(compact: true)
                        .frame(width: 104)
                }
            default:
                Group {
                    if family == .systemSmall {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                if showsCharacter {
                                    WidgetCharacterFace(
                                        characterID: entry.snapshot?.characterID ?? "bear",
                                        sleeping: state.phase.isBreak,
                                        size: 38,
                                        accent: appColor
                                    )
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 4) {
                                        TomatoIcon(size: 22)
                                        if state.phase != .idle {
                                            Text(state.phase.label)
                                                .font(.headline.weight(.bold))
                                                .lineLimit(1)
                                        }
                                        if state.completedFocusCount > 0 {
                                            Text("\(state.completedFocusCount)回")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(theme.cardSecondaryColor(darkAppearance: colorScheme == .dark))
                                        }
                                    }
                                    remainingView
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            actionButtons(compact: true)
                        }
                    } else {
                        HStack(spacing: 10) {
                            if showsCharacter {
                                WidgetCharacterFace(
                                    characterID: entry.snapshot?.characterID ?? "bear",
                                    sleeping: state.phase.isBreak,
                                    size: 64,
                                    accent: appColor
                                )
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 5) {
                                    TomatoIcon(size: 24)
                                    Text(state.phase.label)
                                        .font(.title3.weight(.semibold))
                                        .lineLimit(1)
                                    Spacer(minLength: 2)
                                    if state.completedFocusCount > 0 {
                                        Text("\(state.completedFocusCount)回")
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(theme.cardSecondaryColor(darkAppearance: colorScheme == .dark))
                                    }
                                }
                                remainingView
                                actionButtons(compact: false)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(family == .systemSmall ? 10 : 12)
                .background(theme.cardColor(darkAppearance: colorScheme == .dark).opacity(0.96), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(appColor.opacity(0.45), lineWidth: 1.5))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            }
        }
        .foregroundStyle(isAccessory ? Color.primary : (lockDisplay == .hide || !entry.isAppGroupAvailable ? theme.onBackgroundColor : inkColor))
        .widgetFontScale(isAccessory ? 1 : entry.configuration.fontSize.scale)
        .widgetURL(URL(string: "mainichi-chotto://pomodoro"))
        .containerBackground(for: .widget) {
            if isAccessory {
                AccessoryWidgetBackground()
            } else if let photo = entry.snapshot?.defaults.widgetPhoto, photo.enabled,
                      SurfacePhotoStore.loadImageData(.widget) != nil {
                ZStack {
                    SurfacePhotoBackgroundView(kind: .widget, settings: photo, veilOpacity: 0.30)
                    LiveActivitySeasonalDecorations(theme: theme)
                }
            } else {
                ZStack {
                    WidgetSeasonalBackground(
                        theme: theme,
                        specialBackgroundID: entry.snapshot?.specialBackgroundID ?? "standard"
                    )
                    appColor.opacity(0.10)
                }
            }
        }
    }

    @ViewBuilder
    private var remainingView: some View {
        if let endsAt = state.endsAt, state.pausedRemainingSeconds == nil,
           state.phase == .focus || state.phase == .breakTime || state.phase == .longBreak {
            Text(timerInterval: entry.date...max(entry.date, endsAt), countsDown: true)
                .font(.system(size: family == .systemSmall ? 34 : 44,
                              weight: .bold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        } else {
            Text(remainingText)
                .font(.system(size: family == .systemSmall ? 34 : 44,
                              weight: .bold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private var remainingText: String {
        if state.phase == .idle {
            return PomodoroStore.formatRemaining(entry.settings.focusMinutes * 60)
        }
        return PomodoroStore.formatRemaining(state.remainingSeconds(at: entry.date))
    }

    /// Lock-screen remaining time that iOS counts down itself;
    /// a plain string would freeze until the next timeline entry.
    @ViewBuilder
    private var accessoryRemainingText: some View {
        if let endsAt = state.endsAt, state.pausedRemainingSeconds == nil,
           state.phase.isRunningPhase {
            Text(timerInterval: entry.date...max(entry.date, endsAt),
                 countsDown: true)
        } else {
            Text(remainingText)
        }
    }

    @ViewBuilder
    private func actionButtons(compact: Bool) -> some View {
        // Face ID lock count-only: time only, no buttons.
        if lockDisplay == .show {
        // Compact surfaces stack the buttons: side by side, the
        // labels truncated and each target was narrow.
        let layout = compact
            ? AnyLayout(VStackLayout(spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            switch state.phase {
            case .idle, .awaitingFocus:
                intentButton(action: "startFocus", title: "始める", icon: "play.fill", compact: compact)
            case .awaitingBreak:
                intentButton(action: "startBreak", title: "休憩する", icon: "cup.and.saucer.fill", compact: compact)
                intentButton(action: "end", title: "終わる", icon: "stop.fill", compact: compact)
            case .focus, .breakTime, .longBreak:
                intentButton(action: "togglePause",
                             title: state.pausedRemainingSeconds == nil ? "一時停止" : "再開",
                             icon: state.pausedRemainingSeconds == nil ? "pause.fill" : "play.fill",
                             compact: compact)
                intentButton(action: "end", title: "終わる", icon: "stop.fill", compact: compact)
            }
        }
        }
    }

    private func intentButton(action: String, title: String, icon: String, compact: Bool) -> some View {
        Button(intent: PomodoroWidgetIntent(action: action)) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.bold))
                Text(title)
                    .font(compact ? .subheadline.weight(.bold) : .headline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: compact ? 34 : 40)
            .background(Color(hex: theme.accentHex), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

struct PomodoroWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "PomodoroWidget",
                               intent: PomodoroWidgetConfigurationIntent.self,
                               provider: PomodoroWidgetProvider()) { entry in
            PomodoroWidgetView(entry: entry)
        }
        .configurationDisplayName("ポモドーロ")
        .description("集中と休憩を切り替えます。")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

// MARK: - Health steps widget

struct HealthStepsWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "歩数"
    static var description = IntentDescription("文字サイズを選べます。")

    @Parameter(title: "文字サイズ", default: .standard)
    var fontSize: WidgetFontSizeOption

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary {
            \.$fontSize
        }
    }
}

struct HealthStepsWidgetEntry: TimelineEntry {
    var date: Date
    var snapshot: PhoneWidgetSnapshot?
    var isAppGroupAvailable: Bool = true
    var configuration: HealthStepsWidgetConfigurationIntent = HealthStepsWidgetConfigurationIntent()

    var health: HealthStepsDisplaySnapshot? { snapshot?.healthSteps }
    var dayBoundaryMinutes: Int { snapshot?.dayBoundaryMinutes ?? 0 }
    var isCurrent: Bool {
        health?.isCurrent(at: date, dayBoundaryMinutes: dayBoundaryMinutes) ?? false
    }
}

struct HealthStepsWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> HealthStepsWidgetEntry {
        HealthStepsWidgetEntry(date: Date(), snapshot: nil)
    }

    func snapshot(for configuration: HealthStepsWidgetConfigurationIntent,
                  in context: Context) async -> HealthStepsWidgetEntry {
        makeEntry(at: Date(), configuration: configuration)
    }

    func timeline(for configuration: HealthStepsWidgetConfigurationIntent,
                  in context: Context) async -> Timeline<HealthStepsWidgetEntry> {
        let now = Date()
        let entry = makeEntry(at: now, configuration: configuration)
        // No HealthKit access here: the app refreshes the shared copy
        // on launch / foreground / rollover and reloads timelines.
        // Wake at the next logical-day boundary so yesterday's steps
        // stop being presented as today's.
        let next = HealthStepsDisplaySnapshot.nextBoundary(
            after: now, dayBoundaryMinutes: entry.dayBoundaryMinutes)
        return Timeline(entries: [entry, makeEntry(at: next, configuration: configuration)],
                        policy: .after(next))
    }

    private func makeEntry(at date: Date,
                           configuration: HealthStepsWidgetConfigurationIntent) -> HealthStepsWidgetEntry {
        HealthStepsWidgetEntry(date: date,
                               snapshot: PhoneWidgetStore.loadSnapshot(),
                               isAppGroupAvailable: PhoneWidgetAppGroup.isAvailable,
                               configuration: configuration)
    }
}

struct HealthStepsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    var entry: HealthStepsWidgetEntry

    private var health: HealthStepsDisplaySnapshot? { entry.health }
    private var isAccessory: Bool {
        family == .accessoryCircular || family == .accessoryRectangular || family == .accessoryInline
    }

    private var theme: SeasonalThemeDefinition {
        guard let snapshot = entry.snapshot else { return SeasonalThemeCatalog.spring }
        if snapshot.themeMode == "manual" {
            return SeasonalThemeCatalog.definition(id: snapshot.selectedThemeID)
        }
        if let event = SeasonalThemeCatalog.eventInPeriod(on: entry.date) {
            return event
        }
        let season = SeasonalThemeCatalog.seasonID(for: entry.date)
        let available = season == snapshot.initialFreeThemeID
            || snapshot.unlockedThemeIDs.contains("theme:\(season)")
        return SeasonalThemeCatalog.definition(id: available ? season : snapshot.initialFreeThemeID)
    }

    private var title: String { health?.periodTitle ?? "今日の歩数" }

    private var mainText: String {
        guard entry.isAppGroupAvailable else { return "共有不可" }
        guard let health, health.enabled else { return "連携オフ" }
        guard entry.isCurrent else { return "アプリを開いて更新" }
        guard let steps = health.steps else { return "取得できません" }
        return "\(steps.formatted())歩"
    }

    private var detailText: String {
        guard entry.isAppGroupAvailable else { return "共有設定が使えません" }
        guard let health, health.enabled else {
            return "ヘルスケア連携はオフです"
        }
        guard entry.isCurrent else {
            return "朝にアプリを開くと前日分も確認します"
        }
        guard let target = health.target else { return "目標を設定してください" }
        if health.achieved {
            return "目標\(target.formatted())歩・達成済み"
        }
        if let remaining = health.remainingSteps {
            return "目標\(target.formatted())歩・あと\(remaining.formatted())歩"
        }
        return "目標\(target.formatted())歩"
    }

    private var progress: Double {
        guard let health, entry.isCurrent,
              let steps = health.steps, let target = health.target, target > 0 else { return 0 }
        return min(1, Double(steps) / Double(target))
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                Label("\(title) \(mainText)", systemImage: "figure.walk")
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Image(systemName: health?.achieved == true && entry.isCurrent
                              ? "checkmark.circle.fill" : "figure.walk")
                            .font(.caption)
                        Text(shortText)
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                    }
                }
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Label(title, systemImage: "figure.walk")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(mainText)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(detailText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            default:
                VStack(alignment: .leading, spacing: family == .systemSmall ? 5 : 7) {
                    Label(title, systemImage: "figure.walk")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(theme.cardTextColor(darkAppearance: colorScheme == .dark))
                        .lineLimit(1)
                    Text(mainText)
                        .font(.system(size: family == .systemSmall ? 27 : 34,
                                      weight: .bold, design: .rounded))
                        .foregroundStyle(theme.cardTextColor(darkAppearance: colorScheme == .dark))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    ProgressView(value: progress)
                        .tint(Color(hex: theme.accentHex))
                    Text(detailText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.cardSecondaryColor(darkAppearance: colorScheme == .dark))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    if let health, health.enabled, entry.isCurrent {
                        Text("\(health.updatedAt.formatted(date: .omitted, time: .shortened))更新")
                            .font(.caption2)
                            .foregroundStyle(theme.cardSecondaryColor(darkAppearance: colorScheme == .dark))
                    }
                }
                .padding(family == .systemSmall ? 11 : 13)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(theme.cardColor(darkAppearance: colorScheme == .dark).opacity(0.96), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18)
                    .stroke(Color(hex: theme.accentHex).opacity(0.45), lineWidth: 1.5))
            }
        }
        .widgetFontScale(isAccessory ? 1 : entry.configuration.fontSize.scale)
        .widgetURL(URL(string: "mainichi-chotto://steps"))
        .containerBackground(for: .widget) {
            if isAccessory {
                AccessoryWidgetBackground()
            } else if let photo = entry.snapshot?.defaults.widgetPhoto, photo.enabled,
                      SurfacePhotoStore.loadImageData(.widget) != nil {
                ZStack {
                    SurfacePhotoBackgroundView(kind: .widget, settings: photo, veilOpacity: 0.30)
                    LiveActivitySeasonalDecorations(theme: theme)
                }
            } else {
                WidgetSeasonalBackground(
                    theme: theme,
                    specialBackgroundID: entry.snapshot?.specialBackgroundID ?? "standard")
            }
        }
    }

    private var shortText: String {
        guard let health, health.enabled, entry.isCurrent, let steps = health.steps else {
            return mainText
        }
        if steps >= 10_000 {
            return String(format: "%.1f万", Double(steps) / 10_000)
        }
        return steps.formatted()
    }
}

struct HealthStepsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "HealthStepsWidget",
                               intent: HealthStepsWidgetConfigurationIntent.self,
                               provider: HealthStepsWidgetProvider()) { entry in
            HealthStepsWidgetView(entry: entry)
        }
        .configurationDisplayName("歩数")
        .description("今日（週ごとの場合は今週）の歩数と目標を表示します。アプリを開いたときに更新されます。")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

// MARK: - Daily note widget

struct DailyNoteWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "今日の一言"
    static var description = IntentDescription("文字サイズを選べます。")

    @Parameter(title: "文字サイズ", default: .standard)
    var fontSize: WidgetFontSizeOption

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary {
            \.$fontSize
        }
    }
}

struct DailyNoteWidgetEntry: TimelineEntry {
    var date: Date
    var snapshot: PhoneWidgetSnapshot?
    var isAppGroupAvailable: Bool = true
    var configuration: DailyNoteWidgetConfigurationIntent = DailyNoteWidgetConfigurationIntent()

    var dayBoundaryMinutes: Int { snapshot?.dayBoundaryMinutes ?? 0 }
    /// Today's note only: after rollover the shared copy still holds
    /// yesterday's note until the app is opened, and it must not be
    /// presented as today's.
    var note: DailyNoteDisplaySnapshot? {
        guard let note = snapshot?.dailyNote,
              note.isCurrent(at: date, dayBoundaryMinutes: dayBoundaryMinutes)
        else { return nil }
        return note
    }
}

struct DailyNoteWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DailyNoteWidgetEntry {
        DailyNoteWidgetEntry(date: Date(), snapshot: nil)
    }

    func snapshot(for configuration: DailyNoteWidgetConfigurationIntent,
                  in context: Context) async -> DailyNoteWidgetEntry {
        makeEntry(at: Date(), configuration: configuration)
    }

    func timeline(for configuration: DailyNoteWidgetConfigurationIntent,
                  in context: Context) async -> Timeline<DailyNoteWidgetEntry> {
        let now = Date()
        let entry = makeEntry(at: now, configuration: configuration)
        // Wake at the next logical-day boundary so yesterday's note
        // switches to the empty guidance without the app opening.
        let next = HealthStepsDisplaySnapshot.nextBoundary(
            after: now, dayBoundaryMinutes: entry.dayBoundaryMinutes)
        return Timeline(entries: [entry, makeEntry(at: next, configuration: configuration)],
                        policy: .after(next))
    }

    private func makeEntry(at date: Date,
                           configuration: DailyNoteWidgetConfigurationIntent) -> DailyNoteWidgetEntry {
        DailyNoteWidgetEntry(date: date,
                             snapshot: PhoneWidgetStore.loadSnapshot(),
                             isAppGroupAvailable: PhoneWidgetAppGroup.isAvailable,
                             configuration: configuration)
    }
}

struct DailyNoteWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    var entry: DailyNoteWidgetEntry

    private var note: DailyNoteDisplaySnapshot? { entry.note }
    private var isAccessory: Bool {
        family == .accessoryCircular || family == .accessoryRectangular || family == .accessoryInline
    }
    private var lockDisplay: AppLockWidgetDisplay {
        entry.snapshot?.appLockDisplay ?? .show
    }
    private var photoImage: UIImage? {
        guard lockDisplay == .show, note?.hasPhoto == true,
              let data = DailyNoteWidgetPhotoStore.loadImageData() else { return nil }
        return UIImage(data: data)
    }
    private var memoText: String {
        if lockDisplay == .hide { return "ロック中" }
        if lockDisplay == .countOnly {
            return (note?.isEmpty ?? true) ? "まだありません" : "今日の一言があります"
        }
        guard entry.isAppGroupAvailable else { return "共有設定が使えません" }
        guard let note, !note.isEmpty else {
            return "タップして一言・写真を残す"
        }
        return note.memo.isEmpty ? "今日の写真" : note.memo
    }

    private var theme: SeasonalThemeDefinition {
        guard let snapshot = entry.snapshot else { return SeasonalThemeCatalog.spring }
        if snapshot.themeMode == "manual" {
            return SeasonalThemeCatalog.definition(id: snapshot.selectedThemeID)
        }
        if let event = SeasonalThemeCatalog.eventInPeriod(on: entry.date) {
            return event
        }
        let season = SeasonalThemeCatalog.seasonID(for: entry.date)
        let available = season == snapshot.initialFreeThemeID
            || snapshot.unlockedThemeIDs.contains("theme:\(season)")
        return SeasonalThemeCatalog.definition(id: available ? season : snapshot.initialFreeThemeID)
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                Label("今日の一言 \(memoText)", systemImage: "text.bubble")
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    if let photoImage {
                        Image(uiImage: photoImage)
                            .resizable()
                            .scaledToFill()
                            .clipShape(Circle())
                    } else {
                        Image(systemName: "text.bubble")
                            .font(.title3)
                    }
                }
            case .accessoryRectangular:
                HStack(spacing: 6) {
                    if let photoImage {
                        Image(uiImage: photoImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 36, height: 36)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Label("今日の一言", systemImage: "text.bubble")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text(memoText)
                            .font(.headline)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .systemMedium:
                HStack(spacing: 10) {
                    if let photoImage {
                        Image(uiImage: photoImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 110)
                            .frame(maxHeight: .infinity)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Label("今日の一言", systemImage: "text.bubble")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(theme.cardTextColor(darkAppearance: colorScheme == .dark))
                        Text(memoText)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(theme.cardTextColor(darkAppearance: colorScheme == .dark))
                            .lineLimit(4)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(theme.cardColor(darkAppearance: colorScheme == .dark).opacity(0.96), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18)
                    .stroke(Color(hex: theme.accentHex).opacity(0.45), lineWidth: 1.5))
            default:
                VStack(alignment: .leading, spacing: 6) {
                    Label("今日の一言", systemImage: "text.bubble")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(theme.cardTextColor(darkAppearance: colorScheme == .dark))
                        .lineLimit(1)
                    if let photoImage {
                        Image(uiImage: photoImage)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity)
                            .frame(height: 64)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    Text(memoText)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(theme.cardTextColor(darkAppearance: colorScheme == .dark))
                        .lineLimit(photoImage == nil ? 5 : 2)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                .padding(11)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(theme.cardColor(darkAppearance: colorScheme == .dark).opacity(0.96), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18)
                    .stroke(Color(hex: theme.accentHex).opacity(0.45), lineWidth: 1.5))
            }
        }
        .widgetFontScale(isAccessory ? 1 : entry.configuration.fontSize.scale)
        .widgetURL(URL(string: "mainichi-chotto://daily-note"))
        .containerBackground(for: .widget) {
            if isAccessory {
                AccessoryWidgetBackground()
            } else if let photo = entry.snapshot?.defaults.widgetPhoto, photo.enabled,
                      SurfacePhotoStore.loadImageData(.widget) != nil {
                ZStack {
                    SurfacePhotoBackgroundView(kind: .widget, settings: photo, veilOpacity: 0.30)
                    LiveActivitySeasonalDecorations(theme: theme)
                }
            } else {
                WidgetSeasonalBackground(
                    theme: theme,
                    specialBackgroundID: entry.snapshot?.specialBackgroundID ?? "standard")
            }
        }
    }
}

struct DailyNoteWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "DailyNoteWidget",
                               intent: DailyNoteWidgetConfigurationIntent.self,
                               provider: DailyNoteWidgetProvider()) { entry in
            DailyNoteWidgetView(entry: entry)
        }
        .configurationDisplayName("今日の一言")
        .description("今日の一言と写真を表示します。タップで入力・変更できます。")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

// MARK: - StandBy widget

/// StandBy (charging, landscape) display. StandBy shows
/// systemSmall widgets side by side, so this is a small widget
/// whose kind is chosen when it is placed: Pomodoro, remaining
/// count, or today's note and photo. It lives in the existing
/// widget extension, so no new App ID is used.
enum StandByWidgetKindOption: String, AppEnum {
    case pomodoro, remaining, dailyNote
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "種類")
    static var caseDisplayRepresentations: [StandByWidgetKindOption: DisplayRepresentation] = [
        .pomodoro: "ポモドーロ",
        .remaining: "残り件数",
        .dailyNote: "今日の一言と写真"
    ]
}

struct StandByConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "スタンバイ"
    static var description = IntentDescription("充電中に横向きで置いたときのスタンバイ表示です。ポモドーロ、残り件数、今日の一言と写真から選べます。")

    @Parameter(title: "種類", default: .pomodoro)
    var kind: StandByWidgetKindOption

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary {
            \.$kind
        }
    }
}

struct StandByEntry: TimelineEntry {
    var date: Date
    var configuration: StandByConfigurationIntent
    var snapshot: PhoneWidgetSnapshot?
    var settings: PomodoroSettings
    var state: PomodoroState
    var isAppGroupAvailable: Bool = true
}

struct StandByProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> StandByEntry {
        makeEntry(at: Date(), configuration: StandByConfigurationIntent())
    }

    func snapshot(for configuration: StandByConfigurationIntent,
                  in context: Context) async -> StandByEntry {
        makeEntry(at: Date(), configuration: configuration)
    }

    func timeline(for configuration: StandByConfigurationIntent,
                  in context: Context) async -> Timeline<StandByEntry> {
        let now = Date()
        let first = makeEntry(at: now, configuration: configuration)
        var dates = [now]
        // Switch to the awaiting-choice display when the phase ends.
        if let endsAt = first.state.endsAt,
           first.state.pausedRemainingSeconds == nil, endsAt > now {
            dates.append(endsAt)
        }
        // Remaining count and today's note roll over with the
        // logical day, even if the app is not opened in between.
        if let snapshot = first.snapshot {
            dates += snapshot.days.map(\.validFrom).filter { $0 > now }
        }
        let midnight = Calendar.current.date(
            byAdding: .day, value: 1,
            to: Calendar.current.startOfDay(for: now)) ?? now.addingTimeInterval(3600)
        dates.append(midnight)
        let entries = Array(Set(dates)).sorted().map {
            makeEntry(at: $0, configuration: configuration)
        }
        return Timeline(entries: entries,
                        policy: .after(max(midnight, now.addingTimeInterval(900))))
    }

    private func makeEntry(at date: Date,
                           configuration: StandByConfigurationIntent) -> StandByEntry {
        StandByEntry(
            date: date,
            configuration: configuration,
            snapshot: PhoneWidgetStore.loadSnapshot(),
            settings: PomodoroStore.loadSettings(),
            // Do not persist: future entries must not finish the
            // timer early in the app.
            state: PomodoroStore.loadState().effective(at: date),
            isAppGroupAvailable: PhoneWidgetAppGroup.isAvailable)
    }
}

struct StandByWidgetView: View {
    var entry: StandByEntry
    @Environment(\.widgetRenderingMode) private var renderingMode

    /// StandBy night mode renders widgets in a vibrant (red-tinted)
    /// style; follow it with a black background and light text
    /// instead of the seasonal colours.
    private var isNightStyle: Bool { renderingMode != .fullColor }

    private var lockDisplay: AppLockWidgetDisplay {
        entry.snapshot?.appLockDisplay ?? .show
    }
    /// Face ID lock: actions only while titles show, as decided
    /// for the other widgets.
    private var allowsActions: Bool { lockDisplay == .show }

    private var state: PomodoroState { entry.state.effective(at: entry.date) }

    private var theme: SeasonalThemeDefinition {
        guard let snapshot = entry.snapshot else { return SeasonalThemeCatalog.spring }
        if snapshot.themeMode == "manual" {
            return SeasonalThemeCatalog.definition(id: snapshot.selectedThemeID)
        }
        if let event = SeasonalThemeCatalog.eventInPeriod(on: entry.date) {
            return event
        }
        let season = SeasonalThemeCatalog.seasonID(for: entry.date)
        let available = season == snapshot.initialFreeThemeID
            || snapshot.unlockedThemeIDs.contains("theme:\(season)")
        return SeasonalThemeCatalog.definition(id: available ? season : snapshot.initialFreeThemeID)
    }

    private var foreground: Color {
        if isNightStyle { return .white }
        if theme.id == SeasonalThemeCatalog.none.id { return .primary }
        return Color(hex: theme.inkHex)
    }
    private var accent: Color {
        isNightStyle ? .red : Color(hex: theme.accentHex)
    }

    var body: some View {
        Group {
            if !entry.isAppGroupAvailable {
                Text("共有設定が使えません")
                    .font(.subheadline.weight(.bold))
                    .multilineTextAlignment(.center)
                    .padding(8)
            } else if lockDisplay == .hide {
                lockedView
            } else {
                switch entry.configuration.kind {
                case .pomodoro:
                    pomodoroView
                case .remaining:
                    remainingView
                case .dailyNote:
                    dailyNoteView
                }
            }
        }
        .foregroundStyle(foreground)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(for: .widget) {
            if isNightStyle {
                Color.black
            } else {
                WidgetSeasonalBackground(
                    theme: theme,
                    specialBackgroundID: entry.snapshot?.specialBackgroundID ?? "standard")
            }
        }
    }

    private var lockedView: some View {
        VStack(spacing: 6) {
            Image(systemName: "lock.fill")
                .font(.title.weight(.bold))
            Text("ロック中")
                .font(.headline.weight(.semibold))
        }
        .accessibilityLabel("ロック中")
    }

    // MARK: Pomodoro

    private var pomodoroView: some View {
        VStack(spacing: 8) {
            HStack(spacing: 5) {
                TomatoIcon(size: 22)
                Text(state.phase.label)
                    .font(.headline.weight(.bold))
                    .lineLimit(1)
                if state.completedFocusCount > 0 {
                    Text("\(state.completedFocusCount)回")
                        .font(.caption.weight(.bold))
                        .opacity(0.72)
                }
            }
            remainingTimeView
            if allowsActions {
                pomodoroButtons
            }
        }
        .padding(12)
        .widgetURL(URL(string: "mainichi-chotto://pomodoro"))
    }

    @ViewBuilder
    private var remainingTimeView: some View {
        if let endsAt = state.endsAt, state.pausedRemainingSeconds == nil,
           state.phase.isRunningPhase {
            Text(timerInterval: entry.date...max(entry.date, endsAt),
                 countsDown: true)
                .font(.system(size: 46, weight: .bold, design: .rounded)
                    .monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        } else {
            Text(remainingText)
                .font(.system(size: 46, weight: .bold, design: .rounded)
                    .monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }

    private var remainingText: String {
        if state.phase == .idle {
            return PomodoroStore.formatRemaining(entry.settings.focusMinutes * 60)
        }
        return PomodoroStore.formatRemaining(state.remainingSeconds(at: entry.date))
    }

    @ViewBuilder
    private var pomodoroButtons: some View {
        HStack(spacing: 8) {
            switch state.phase {
            case .idle, .awaitingFocus:
                pomodoroButton(action: "startFocus", title: "始める",
                               icon: "play.fill")
            case .awaitingBreak:
                pomodoroButton(action: "startBreak", title: "休憩する",
                               icon: "cup.and.saucer.fill")
                pomodoroButton(action: "end", title: "終わる",
                               icon: "stop.fill")
            case .focus, .breakTime, .longBreak:
                pomodoroButton(
                    action: "togglePause",
                    title: state.pausedRemainingSeconds == nil ? "一時停止" : "再開",
                    icon: state.pausedRemainingSeconds == nil ? "pause.fill" : "play.fill")
                pomodoroButton(action: "end", title: "終わる",
                               icon: "stop.fill")
            }
        }
    }

    private func pomodoroButton(action: String, title: String,
                                icon: String) -> some View {
        Button(intent: PomodoroWidgetIntent(action: action)) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.bold))
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(isNightStyle ? Color.red.opacity(0.85) : foreground,
                        in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    // MARK: Remaining count

    private var remainingCount: Int {
        // Same scope as the main widget with its default settings.
        let helloEntry = HelloWidgetEntry(
            date: entry.date, snapshot: entry.snapshot,
            configuration: HelloWidgetConfigurationIntent())
        let config = resolveConfig(entry: helloEntry, family: .systemMedium)
        return visibleEntries(entry: helloEntry, config: config).entries.count
    }

    private var remainingView: some View {
        VStack(spacing: 6) {
            if !isNightStyle,
               (entry.snapshot?.defaults.showCharacter ?? true),
               entry.snapshot?.characterDisplayModeRaw != "hidden" {
                WidgetCharacterFace(
                    characterID: entry.snapshot?.characterID ?? "bear",
                    sleeping: remainingCount == 0,
                    size: 64,
                    accent: accent)
            } else {
                Image(systemName: "pawprint.fill")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(accent)
            }
            Text(remainingCount == 0 ? "今日はおしまい" : "残り\(remainingCount)件")
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(12)
        .accessibilityLabel(remainingCount == 0
                            ? "今日はおしまい"
                            : "残り\(remainingCount)件")
    }

    // MARK: Today's note and photo

    private var note: DailyNoteDisplaySnapshot? {
        guard let note = entry.snapshot?.dailyNote,
              note.isCurrent(at: entry.date,
                             dayBoundaryMinutes: entry.snapshot?.dayBoundaryMinutes ?? 0)
        else { return nil }
        return note
    }

    private var dailyNoteView: some View {
        VStack(spacing: 6) {
            Label("今日の一言", systemImage: "text.bubble")
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
            if lockDisplay == .show, note?.hasPhoto == true,
               let data = DailyNoteWidgetPhotoStore.loadImageData(),
               let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: 72)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            Text(dailyNoteText)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
        }
        .padding(12)
        .widgetURL(URL(string: "mainichi-chotto://daily-note"))
    }

    private var dailyNoteText: String {
        // 件数だけ表示: presence only, no memo or photo.
        if lockDisplay == .countOnly {
            return (note?.isEmpty ?? true) ? "まだありません" : "今日の一言があります"
        }
        guard let note, !note.isEmpty else {
            return "タップして一言・写真を残す"
        }
        return note.memo.isEmpty ? "今日の写真" : note.memo
    }
}

struct StandByWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "StandByWidget",
                               intent: StandByConfigurationIntent.self,
                               provider: StandByProvider()) { entry in
            StandByWidgetView(entry: entry)
        }
        .configurationDisplayName("スタンバイ")
        .description("充電中に横向きで置いたときのスタンバイ表示です。ポモドーロ、残り件数、今日の一言と写真から選べます。")
        .supportedFamilies([.systemSmall])
    }
}

// MARK: - Pomodoro Live Activity

struct PomodoroLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PomodoroLiveActivityAttributes.self) { context in
            PomodoroLiveActivityLockView(context: context)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PomodoroLiveActivityCharacter(context: context, size: 44)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        PomodoroTomatoLabel(
                            text: context.state.effectivePhase(isStale: context.isStale).label,
                            iconSize: 22)
                            .font(.title3.weight(.semibold))
                            .lineLimit(1)
                        if effectiveCompletedCount(context) > 0 {
                            Text("\(effectiveCompletedCount(context))回終わり")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    PomodoroLiveActivityTimer(context: context)
                        .font(.title2.monospacedDigit().weight(.bold))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    PomodoroLiveActivityButtons(context: context)
                }
            } compactLeading: {
                switch context.state.dynamicIslandDisplay {
                case .characterAndTime:
                    PomodoroLiveActivityCharacter(context: context, size: 24)
                case .timeOnly:
                    EmptyView()
                case .phaseAndTime:
                    Text(context.state
                        .effectivePhase(isStale: context.isStale).label)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .frame(width: 64, alignment: .leading)
                }
            } compactTrailing: {
                if context.state.appLockDisplay == .hide {
                    Image(systemName: "lock.fill")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 52)
                } else {
                    PomodoroLiveActivityTimer(context: context)
                        .font(.subheadline.monospacedDigit().weight(.bold))
                        .frame(width: 52)
                }
            } minimal: {
                if context.state.appLockDisplay == .hide {
                    Image(systemName: "lock.fill")
                        .foregroundStyle(Color(hex: context.state.accentHex))
                } else {
                    TomatoIcon(size: 20)
                }
            }
            .keylineTint(Color(hex: context.state.accentHex))
        }
    }
}

extension PomodoroLiveActivityAttributes.ContentState {
    /// When the phase end passes while the app is closed, iOS marks
    /// the activity stale; show the awaiting-choice phase then.
    func effectivePhase(isStale: Bool) -> PomodoroPhase {
        guard isStale else { return phase }
        switch phase {
        case .focus: return .awaitingBreak
        case .breakTime, .longBreak: return .awaitingFocus
        default: return phase
        }
    }
}

/// Completed count including a focus phase that ended while the
/// activity was stale, matching effectivePhase.
private func effectiveCompletedCount(
    _ context: ActivityViewContext<PomodoroLiveActivityAttributes>
) -> Int {
    context.state.completedFocusCount
        + (context.isStale && context.state.phase == .focus ? 1 : 0)
}

private struct PomodoroLiveActivityCharacter: View {
    var context: ActivityViewContext<PomodoroLiveActivityAttributes>
    var size: CGFloat

    var body: some View {
        if context.state.showsCharacter {
            WidgetCharacterFace(
                characterID: context.state.characterID,
                sleeping: context.state.effectivePhase(isStale: context.isStale).isBreak,
                size: size,
                accent: Color(hex: context.state.accentHex)
            )
        } else {
            TomatoIcon(size: size * 0.8)
                .frame(width: size, height: size)
        }
    }
}

private struct PomodoroLiveActivityTimer: View {
    var context: ActivityViewContext<PomodoroLiveActivityAttributes>

    var body: some View {
        let state = context.state
        if state.phase.isRunningPhase, !state.isPaused,
           let endsAt = state.endsAt, endsAt > Date(), !context.isStale {
            // iOS advances this countdown itself; no frequent updates.
            Text(timerInterval: Date()...endsAt, countsDown: true)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        } else if let paused = state.pausedRemainingSeconds {
            Text(PomodoroStore.formatRemaining(paused))
                .lineLimit(1)
        } else {
            Text("0:00")
                .lineLimit(1)
        }
    }
}

private struct PomodoroLiveActivityButtons: View {
    var context: ActivityViewContext<PomodoroLiveActivityAttributes>

    var body: some View {
        if context.state.appLockDisplay == .show {
        HStack(spacing: 8) {
            switch context.state.effectivePhase(isStale: context.isStale) {
            case .focus, .breakTime, .longBreak:
                button(action: "togglePause",
                       title: context.state.isPaused ? "再開" : "一時停止",
                       icon: context.state.isPaused ? "play.fill" : "pause.fill")
                button(action: "end", title: "終わる", icon: "stop.fill")
            case .awaitingBreak:
                button(action: "startBreak", title: "休憩する", icon: "cup.and.saucer.fill")
                button(action: "end", title: "終わる", icon: "stop.fill")
            case .awaitingFocus:
                button(action: "startFocus", title: "始める", icon: "play.fill")
                button(action: "end", title: "終わる", icon: "stop.fill")
            case .idle:
                EmptyView()
            }
        }
        }
    }

    private func button(action: String, title: String, icon: String) -> some View {
        Button(intent: PomodoroLiveActivityIntent(action: action)) {
            Label(title, systemImage: icon)
                .font(.headline.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.white)
        .background(Color(hex: context.state.inkHex), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.45), lineWidth: 1))
        .accessibilityLabel(title)
    }
}

private struct PomodoroLiveActivityLockView: View {
    var context: ActivityViewContext<PomodoroLiveActivityAttributes>

    var body: some View {
        if context.state.appLockDisplay == .hide {
            HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                    .font(.title3.weight(.bold))
                Text("ロック中")
                    .font(.headline.weight(.semibold))
                Spacer(minLength: 0)
            }
            .padding(14)
            .foregroundStyle(liveActivityForeground(backgroundHex: context.state.backgroundHex,
                                                    photo: context.state.photo))
            .background { LiveActivitySeasonalDecorations(backgroundHex: context.state.backgroundHex) }
            .liveActivityPhotoBackground(context.state.photo)
            .activityBackgroundTint(Color(hex: context.state.backgroundHex.last ?? "FFFFFF"))
            .activitySystemActionForegroundColor(liveActivityForeground(backgroundHex: context.state.backgroundHex,
                                                                         photo: context.state.photo))
            .widgetURL(URL(string: "mainichi-chotto://pomodoro"))
        } else {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                PomodoroLiveActivityCharacter(context: context, size: 54)
                VStack(alignment: .leading, spacing: 3) {
                    PomodoroTomatoLabel(
                        text: context.state.effectivePhase(isStale: context.isStale).label,
                        iconSize: 24)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                    if effectiveCompletedCount(context) > 0 {
                        Text("\(effectiveCompletedCount(context))回終わり")
                            .font(.subheadline.weight(.semibold))
                            .opacity(0.88)
                    }
                    if context.state.isPaused {
                        Text("一時停止中")
                            .font(.subheadline.weight(.semibold))
                            .opacity(0.88)
                    }
                }
                Spacer(minLength: 8)
                PomodoroLiveActivityTimer(context: context)
                    .font(.system(size: 42, weight: .bold, design: .rounded).monospacedDigit())
            }
            if let endsAt = context.state.endsAt,
               context.state.phase.isRunningPhase,
               !context.state.isPaused,
               endsAt > Date(), !context.isStale {
                ProgressView(
                    timerInterval: endsAt.addingTimeInterval(
                        -TimeInterval(max(1, context.state.phaseDurationSeconds))
                    )...endsAt,
                    countsDown: false
                ) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .tint(Color(hex: context.state.accentHex))
            }
            PomodoroLiveActivityButtons(context: context)
        }
        .padding(14)
        .foregroundStyle(liveActivityForeground(backgroundHex: context.state.backgroundHex,
                                                photo: context.state.photo))
        .background { LiveActivitySeasonalDecorations(backgroundHex: context.state.backgroundHex) }
        .liveActivityPhotoBackground(context.state.photo)
        .activityBackgroundTint(Color(hex: context.state.backgroundHex.last ?? "FFFFFF"))
        .activitySystemActionForegroundColor(liveActivityForeground(backgroundHex: context.state.backgroundHex,
                                                                     photo: context.state.photo))
        .widgetURL(URL(string: "mainichi-chotto://pomodoro"))
        }
    }
}

// MARK: - Started site/task Live Activity

struct StartedEntryLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StartedEntryLiveActivityAttributes.self) { context in
            StartedEntryLiveActivityLockView(context: context)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    StartedEntryLiveActivityCharacter(context: context, size: 44)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text(startedDisplayTitle(context))
                            .font(.title3.weight(.semibold))
                            .lineLimit(2)
                        if !context.state.tag.isEmpty {
                            Text(context.state.tag)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    StartedEntryLiveActivityTimer(context: context)
                        .font(.title2.monospacedDigit().weight(.bold))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    StartedEntryLiveActivityButtons(context: context)
                }
            } compactLeading: {
                switch context.state.dynamicIslandDisplay {
                case .titleAndTime:
                    Text(startedDisplayTitle(context))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: 96, alignment: .leading)
                        .accessibilityLabel(startedDisplayTitle(context))
                case .timeOnly:
                    EmptyView()
                case .characterAndTime:
                    StartedEntryLiveActivityCharacter(context: context, size: 24)
                }
            } compactTrailing: {
                if context.state.appLockDisplay == .hide {
                    Image(systemName: "lock.fill")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 52)
                } else {
                    StartedEntryLiveActivityTimer(context: context)
                        .font(.subheadline.monospacedDigit().weight(.bold))
                        .frame(width: 52)
                }
            } minimal: {
                Image(systemName: context.attributes.kind == "task"
                      ? "checklist" : context.state.themeSymbol)
                    .foregroundStyle(Color(hex: context.state.accentHex))
            }
            .keylineTint(Color(hex: context.state.accentHex))
        }
    }
}

/// Title honouring the hide-names setting: a started entry reads
/// タスク or サイト instead of its real name.
private func startedDisplayTitle(
    _ context: ActivityViewContext<StartedEntryLiveActivityAttributes>
) -> String {
    if context.state.appLockDisplay == .hide {
        return "ロック中"
    }
    if context.state.showsTaskNames ?? true {
        return context.state.title
    }
    return context.attributes.kind == "task" ? "タスク" : "サイト"
}

private struct StartedEntryLiveActivityCharacter: View {
    var context: ActivityViewContext<StartedEntryLiveActivityAttributes>
    var size: CGFloat

    var body: some View {
        if context.state.showsCharacter {
            WidgetCharacterFace(
                characterID: context.state.characterID,
                sleeping: false,
                size: size,
                accent: Color(hex: context.state.accentHex)
            )
        } else {
            Image(systemName: context.attributes.kind == "task"
                  ? "checklist" : context.state.themeSymbol)
                .font(.system(size: size * 0.55, weight: .bold))
                .foregroundStyle(Color(hex: context.state.accentHex))
                .frame(width: size, height: size)
        }
    }
}

private struct StartedEntryLiveActivityTimer: View {
    var context: ActivityViewContext<StartedEntryLiveActivityAttributes>

    var body: some View {
        // With an estimate, count down to it; after it passes (stale)
        // and without an estimate, iOS counts elapsed time up itself.
        if let endsAt = context.state.estimateEndsAt,
           endsAt > Date(), !context.isStale {
            Text(timerInterval: Date()...endsAt, countsDown: true)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        } else {
            Text(context.state.startedAt, style: .timer)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

private struct StartedEntryLiveActivityButtons: View {
    var context: ActivityViewContext<StartedEntryLiveActivityAttributes>

    var body: some View {
        if context.state.appLockDisplay == .show {
        HStack(spacing: 8) {
            button(action: "complete", title: "完了", icon: "checkmark.circle.fill")
            button(action: "pause", title: "一時停止", icon: "pause.fill")
            button(action: "skip", title: "今日はやらない", icon: "moon.fill")
        }
        }
    }

    private func button(action: String, title: String, icon: String) -> some View {
        Button(intent: StartedEntryLiveActivityIntent(
            entryID: context.attributes.entryID,
            action: action
        )) {
            Label(title, systemImage: icon)
                .font(.headline.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.white)
        .background(Color(hex: context.state.inkHex), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.45), lineWidth: 1))
        .accessibilityLabel("\(startedDisplayTitle(context))を\(title)")
    }
}

private struct StartedEntryLiveActivityLockView: View {
    var context: ActivityViewContext<StartedEntryLiveActivityAttributes>

    private var estimateText: String? {
        guard let estimate = context.state.estimateMinutes else { return nil }
        if context.isStale { return "目安\(estimate)分を過ぎています" }
        return "目安\(estimate)分"
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                StartedEntryLiveActivityCharacter(context: context, size: 54)
                VStack(alignment: .leading, spacing: 3) {
                    Text(startedDisplayTitle(context))
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        if context.state.appLockDisplay == .show,
                           !context.state.tag.isEmpty {
                            Text(context.state.tag)
                        }
                        if context.state.appLockDisplay != .hide,
                           let estimateText {
                            Text(estimateText)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .opacity(0.88)
                    .lineLimit(1)
                    if (context.state.showsTaskNames ?? true),
                       !context.state.memo.isEmpty {
                        Text(context.state.memo)
                            .font(.subheadline)
                            .opacity(0.88)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if context.state.appLockDisplay != .hide {
                VStack(alignment: .trailing, spacing: 2) {
                    StartedEntryLiveActivityTimer(context: context)
                        .font(.system(size: 38, weight: .bold, design: .rounded).monospacedDigit())
                    Text(context.state.estimateEndsAt != nil && !context.isStale
                         ? "目安まで" : "経過")
                        .font(.caption.weight(.semibold))
                        .opacity(0.88)
                }
                }
            }
            StartedEntryLiveActivityButtons(context: context)
        }
        .padding(14)
        .foregroundStyle(liveActivityForeground(backgroundHex: context.state.backgroundHex,
                                                photo: context.state.photo))
        .background { LiveActivitySeasonalDecorations(backgroundHex: context.state.backgroundHex) }
        .liveActivityPhotoBackground(context.state.photo)
        .activityBackgroundTint(Color(hex: context.state.backgroundHex.last ?? "FFFFFF"))
        .activitySystemActionForegroundColor(liveActivityForeground(backgroundHex: context.state.backgroundHex,
                                                                     photo: context.state.photo))
    }
}

// MARK: - Remaining count Live Activity

struct RemainingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RemainingLiveActivityAttributes.self) { context in
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    if context.state.showsCharacter {
                        WidgetCharacterFace(
                            characterID: context.state.characterID,
                            sleeping: context.state.remainingCount == 0,
                            size: 42,
                            accent: Color(hex: context.state.accentHex)
                        )
                    } else {
                        Image(systemName: "pawprint.fill")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Color(hex: context.state.accentHex))
                    }
                    Text(remainingHeaderText(context.state))
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if context.state.appLockDisplay != .hide {
                    Text("\(context.state.remainingCount)")
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    }
                }
                RemainingLiveActivityTaskRows(
                    context: context,
                    skipForeground: liveActivityForeground(
                        backgroundHex: context.state.backgroundHex,
                        photo: context.state.photo
                    )
                )
                RemainingLiveActivityPomodoroButton(context: context)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .foregroundStyle(liveActivityForeground(backgroundHex: context.state.backgroundHex,
                                                    photo: context.state.photo))
            .background { LiveActivitySeasonalDecorations(backgroundHex: context.state.backgroundHex) }
            .liveActivityPhotoBackground(context.state.photo)
            .activityBackgroundTint(Color(hex: context.state.backgroundHex.last ?? "FFFFFF"))
            .activitySystemActionForegroundColor(liveActivityForeground(backgroundHex: context.state.backgroundHex,
                                                                         photo: context.state.photo))
            .widgetURL(URL(string: "mainichi-chotto://tag/%E3%81%99%E3%81%B9%E3%81%A6"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if context.state.showsCharacter {
                        WidgetCharacterFace(
                            characterID: context.state.characterID,
                            sleeping: context.state.remainingCount == 0,
                            size: 40,
                            accent: Color(hex: context.state.accentHex)
                        )
                    } else {
                        Image(systemName: "pawprint.fill")
                            .foregroundStyle(Color(hex: context.state.accentHex))
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(remainingHeaderText(context.state))
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.appLockDisplay == .hide {
                        Image(systemName: "lock.fill")
                    } else {
                        Text("\(context.state.remainingCount)")
                            .font(.title2.monospacedDigit().weight(.bold))
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        RemainingLiveActivityTaskRows(context: context, skipForeground: .white)
                        RemainingLiveActivityPomodoroButton(context: context)
                    }
                }
            } compactLeading: {
                switch context.state.dynamicIslandDisplay {
                case .nextTaskAndCount:
                    HStack(spacing: 4) {
                        Image(systemName: "pawprint.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color(hex: context.state.accentHex))
                        Text(compactLeadingTitle(context.state))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .frame(width: 96, alignment: .leading)
                    .accessibilityLabel(context.state.remainingCount == 0
                                        ? "タスクはおしまい"
                                        : "次のタスク、\(compactLeadingTitle(context.state))")
                case .countOnly:
                    EmptyView()
                case .characterAndCount:
                    if context.state.showsCharacter {
                        WidgetCharacterFace(
                            characterID: context.state.characterID,
                            sleeping: context.state.remainingCount == 0,
                            size: 24,
                            accent: Color(hex: context.state.accentHex)
                        )
                    } else {
                        Image(systemName: "pawprint.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color(hex: context.state.accentHex))
                            .frame(width: 24, height: 24)
                    }
                }
            } compactTrailing: {
                if context.state.appLockDisplay == .hide {
                    Image(systemName: "lock.fill")
                        .font(.subheadline.weight(.bold))
                } else {
                    Text("\(context.state.remainingCount)件")
                        .font(.subheadline.monospacedDigit().weight(.bold))
                }
            } minimal: {
                if context.state.appLockDisplay == .hide {
                    Image(systemName: "lock.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color(hex: context.state.accentHex))
                } else {
                    Text("\(context.state.remainingCount)")
                        .font(.subheadline.monospacedDigit().weight(.bold))
                        .foregroundStyle(Color(hex: context.state.accentHex))
                }
            }
            .keylineTint(Color(hex: context.state.accentHex))
        }
    }

    private func remainingHeaderText(
        _ state: RemainingLiveActivityAttributes.ContentState
    ) -> String {
        if state.appLockDisplay == .hide { return "ロック中" }
        return state.remainingCount == 0
            ? "タスクはおしまい"
            : "未完了タスク \(state.remainingCount)件"
    }

    private func compactLeadingTitle(
        _ state: RemainingLiveActivityAttributes.ContentState
    ) -> String {
        if state.appLockDisplay == .hide {
            return "ロック中"
        }
        if state.remainingCount == 0 {
            return "おしまい"
        }
        if state.appLockDisplay == .countOnly {
            return "タスク"
        }
        if !(state.showsTaskNames ?? true) {
            return "タスク1"
        }
        let title = state.displayTasks.first?.title ?? state.nextTitle
        return title.isEmpty ? "タスク" : title
    }
}

/// The next three incomplete tasks, each with start/pause, done
/// (paw) and skip-today (footprints) buttons. Buttons are 46x40pt
/// so they stay easy to tap on the Lock Screen; the title takes
/// the remaining width and truncates to one line. Rows from an
/// activity started by an older version have no task id and show the
/// title only, until the app syncs the activity again.
private struct RemainingLiveActivityTaskRows: View {
    var context: ActivityViewContext<RemainingLiveActivityAttributes>
    /// Foreground for the skip button, whose background is a faint
    /// ink capsule: the computed Lock Screen foreground there, and
    /// white in Dynamic Island.
    var skipForeground: Color

    var body: some View {
        if context.state.appLockDisplay == .show,
           !context.state.displayTasks.isEmpty {
            VStack(spacing: 6) {
                ForEach(
                    Array(context.state.displayTasks.enumerated()),
                    id: \.element.id
                ) { index, task in
                    HStack(spacing: 6) {
                        Text(displayTitle(task: task, index: index))
                            .font(.headline.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 4)
                        if task.id.hasPrefix("task-"),
                           !task.id.hasPrefix("task-future-") {
                            actionButton(
                                task: task,
                                displayTitle: displayTitle(task: task, index: index),
                                action: task.startedAt == nil ? "start" : "pause"
                            )
                            actionButton(
                                task: task,
                                displayTitle: displayTitle(task: task, index: index),
                                action: "done"
                            )
                            actionButton(
                                task: task,
                                displayTitle: displayTitle(task: task, index: index),
                                action: "skip"
                            )
                        }
                    }
                    .frame(height: 40)
                }
            }
        }
    }

    /// Row title honouring the hide-names setting.
    private func displayTitle(task: RemainingLiveActivityTask, index: Int) -> String {
        (context.state.showsTaskNames ?? true)
            ? task.title
            : "タスク\(index + 1)"
    }

    private func actionButton(
        task: RemainingLiveActivityTask,
        displayTitle: String,
        action: String
    ) -> some View {
        let isSkip = action == "skip"
        let icon: String
        let label: String
        switch action {
        case "start":
            icon = "play.fill"
            label = "\(displayTitle)を開始する"
        case "pause":
            icon = "pause.fill"
            label = "\(displayTitle)を一時停止する"
        case "done":
            icon = "pawprint.fill"
            label = "\(displayTitle)を済みにする"
        default:
            icon = "shoeprints.fill"
            label = "\(displayTitle)を今日はやらない"
        }
        return Button(intent: RemainingTaskLiveActivityIntent(
            entryID: task.id,
            action: action
        )) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .bold))
                .frame(width: 46, height: 40)
                .background(
                    isSkip
                        ? Color(hex: context.state.inkHex).opacity(0.16)
                        : Color(hex: context.state.accentHex),
                    in: Capsule()
                )
                .overlay {
                    Capsule().stroke(Color.white.opacity(0.35), lineWidth: 1)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSkip ? skipForeground : Color.white)
        .accessibilityLabel(label)
    }
}

private struct RemainingLiveActivityPomodoroButton: View {
    var context: ActivityViewContext<RemainingLiveActivityAttributes>

    /// Next Pomodoro action, or nil while one is already running
    /// (the button would do nothing then).
    private var nextAction: (action: String, title: String, icon: String)? {
        switch PomodoroStore.loadState().effective().phase {
        case .idle, .awaitingFocus:
            return ("startFocus", "ポモドーロ開始", "play.fill")
        case .awaitingBreak:
            return ("startBreak", "休憩する", "cup.and.saucer.fill")
        case .focus, .breakTime, .longBreak:
            return nil
        }
    }

    var body: some View {
        if context.state.appLockDisplay == .show, let nextAction {
        Button(intent: PomodoroLiveActivityIntent(action: nextAction.action)) {
            Label(nextAction.title, systemImage: nextAction.icon)
                .font(.headline.weight(.bold))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.white)
        .background(Color(hex: context.state.inkHex), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.45), lineWidth: 1))
        .accessibilityLabel(nextAction.title)
        }
    }
}
