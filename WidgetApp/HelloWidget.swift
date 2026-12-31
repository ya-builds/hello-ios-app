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
    case automatic, immediate, displayOnly
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "操作")
    static var caseDisplayRepresentations: [WidgetActionOption: DisplayRepresentation] = [
        .automatic: "アプリの設定に従う",
        .immediate: "即時",
        .displayOnly: "変更なし（表示だけ）"
    ]
}

enum WidgetFontSizeOption: String, AppEnum {
    case app, small, standard, large, extraLarge
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "ウィジェットの文字サイズ")
    static var caseDisplayRepresentations: [WidgetFontSizeOption: DisplayRepresentation] = [
        .app: "アプリの設定に従う",
        .small: "小",
        .standard: "標準",
        .large: "大",
        .extraLarge: "特大"
    ]

    var scale: CGFloat {
        switch self {
        case .app, .standard: return 1
        case .small: return 0.85
        case .large: return 1.15
        case .extraLarge: return 1.3
        }
    }

    /// The concrete size: an explicit choice on this widget
    /// wins; "アプリの設定に従う" follows the app-side default
    /// carried in the snapshot.
    func resolved(appDefaultRaw: String) -> WidgetFontSizeOption {
        guard self == .app else { return self }
        let appDefault = WidgetFontSizeOption(rawValue: appDefaultRaw)
        return appDefault == .app ? .standard : (appDefault ?? .standard)
    }
}

enum WidgetTextColorOption: String, AppEnum {
    case app, automatic, white, black
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "文字の色")
    static var caseDisplayRepresentations: [WidgetTextColorOption: DisplayRepresentation] = [
        .app: "アプリの設定に従う",
        .automatic: "自動（背景に合わせる）",
        .white: "白",
        .black: "黒"
    ]

    /// The concrete colour choice: an explicit choice on this
    /// widget wins; "アプリの設定に従う" follows the app-side
    /// default carried in the snapshot.
    func resolved(appDefaultRaw: String) -> WidgetTextColorOption {
        guard self == .app else { return self }
        let appDefault = WidgetTextColorOption(rawValue: appDefaultRaw)
        return appDefault == .app ? .automatic : (appDefault ?? .automatic)
    }

    /// The chosen colour, or the automatic (theme) colour.
    func resolve(_ automatic: Color) -> Color {
        switch self {
        case .app, .automatic: return automatic
        case .white: return .white
        case .black: return .black
        }
    }

    /// Secondary text: same choice, slightly faded.
    func resolveSecondary(_ automatic: Color) -> Color {
        switch self {
        case .app, .automatic: return automatic
        case .white: return Color.white.opacity(0.78)
        case .black: return Color.black.opacity(0.68)
        }
    }
}

/// Icon size for the list / Pomodoro / steps / daily-note
/// widgets, chosen per widget in its long-press
/// configuration. 自動 (the default) follows the widget's
/// font size; an explicit choice is an absolute size that
/// does not move with the font size. Only the target icons
/// scale — the character and photos never do. Like every
/// long-press setting, this is outside settings reset and
/// backup.
enum WidgetIconSizeOption: String, AppEnum {
    case automatic, small, standard, large, extraLarge
    static var typeDisplayRepresentation =
        TypeDisplayRepresentation(name: "アイコンサイズ")
    static var caseDisplayRepresentations:
        [WidgetIconSizeOption: DisplayRepresentation] = [
        .automatic: "自動（文字サイズに合わせる）",
        .small: "小",
        .standard: "標準",
        .large: "大",
        .extraLarge: "特大"
    ]

    /// The absolute icon scale, or nil for 自動.
    var scale: CGFloat? {
        switch self {
        case .automatic: return nil
        case .small: return 0.85
        case .standard: return 1
        case .large: return 1.15
        case .extraLarge: return 1.3
        }
    }

    /// The extra multiplier to apply to an icon inside the
    /// widget's whole-content font scaling. 自動 adds
    /// nothing (the icon grows with the text). An explicit
    /// choice divides out the font scale, so the icon's
    /// final size is the chosen scale whatever the font
    /// size is, instead of the two multiplying. Pass the
    /// effective whole-content scale: the font scale on the
    /// home screen, 1 on the lock screen, where the text is
    /// not scaled.
    func appliedScale(fontScale: CGFloat) -> CGFloat {
        guard let scale else { return 1 }
        return scale / max(fontScale, 0.01)
    }
}

/// Start-time display for one list widget, chosen in its
/// long-press configuration. アプリの設定に従う is the
/// default, so widgets already placed keep their current
/// look; 表示する / 表示しない override the app-side
/// remaining/started 時刻を表示 settings for this widget
/// only. Like every long-press setting, this is outside
/// settings reset and backup.
enum WidgetTimeDisplayOption: String, AppEnum {
    case automatic, show, hide
    static var typeDisplayRepresentation =
        TypeDisplayRepresentation(name: "時刻表示")
    static var caseDisplayRepresentations:
        [WidgetTimeDisplayOption: DisplayRepresentation] = [
        .automatic: "アプリの設定に従う",
        .show: "表示する",
        .hide: "表示しない"
    ]
}

/// The one extra action beside 再生・済み・一時停止, chosen
/// per widget in its long-press configuration. なし is the
/// default; a site turns 明日にする into 今日はやらない,
/// and a dateless task shows no extra button. Outside
/// settings reset and backup, like the other long-press
/// settings.
enum WidgetAdditionalActionOption: String, AppEnum {
    case none, skip, tomorrow
    static var typeDisplayRepresentation =
        TypeDisplayRepresentation(name: "追加操作")
    static var caseDisplayRepresentations:
        [WidgetAdditionalActionOption: DisplayRepresentation] = [
        .none: "なし",
        .skip: "今日はやらない",
        .tomorrow: "明日にする"
    ]

    var shared: PhoneWidgetAdditionalAction {
        PhoneWidgetAdditionalAction(rawValue: rawValue) ?? .none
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
    static var description = IntentDescription("表示するタグ、背景、操作の仕方、時刻表示を選べます。再生と済みは常に表示され、一時停止と追加操作（今日はやらない／明日にする）はここで選べます。")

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

    @Parameter(title: "ウィジェットの文字サイズ", default: .app)
    var fontSize: WidgetFontSizeOption

    @Parameter(title: "文字の色", default: .app)
    var textColor: WidgetTextColorOption

    @Parameter(title: "アイコンサイズ", default: .automatic)
    var iconSize: WidgetIconSizeOption

    // 再生 and 済み are always shown (except 表示のみ);
    // only 一時停止 can be hidden, and it starts hidden.
    @Parameter(title: "一時停止を表示", default: false)
    var showsPause: Bool

    @Parameter(title: "追加操作", default: WidgetAdditionalActionOption.none)
    var additionalAction: WidgetAdditionalActionOption

    @Parameter(title: "時刻表示", default: .automatic)
    var timeDisplay: WidgetTimeDisplayOption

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
            \.$textColor
            \.$iconSize
            \.$showsPause
            \.$additionalAction
            \.$timeDisplay
        }
    }
}

// MARK: - Row action (start / done / pause / skip / tomorrow)

struct HelloWidgetActionIntent: AppIntent {
    static var title: LocalizedStringResource =
        "開始・済み・一時停止・今日はやらない・明日にする"
    static var isDiscoverable = false

    @Parameter(title: "項目")
    var entryID: String

    @Parameter(title: "操作")
    var action: String

    @Parameter(title: "論理日")
    var logicalDayEpoch: Double

    init() {
        entryID = ""
        action = "done"
        logicalDayEpoch = 0
    }

    init(entryID: String, action: String, logicalDay: Date) {
        self.entryID = entryID
        self.action = action
        self.logicalDayEpoch = logicalDay.timeIntervalSince1970
    }

    func perform() async throws -> some IntentResult {
        WidgetExtensionRunDiagnostic.recordExtensionRun(source: "intent:HelloWidgetAction")
        // Face ID lock: actions are allowed only while titles show.
        guard AppLockStore.loadSharedConfig().allowsWidgetActions else {
            return .result()
        }
        // Sites cannot be paused or postponed (no such button
        // is shown for them — 明日にする becomes
        // 今日はやらない; this guards a stale widget still
        // offering one).
        guard !((action == "pause" || action == "tomorrow")
                && PhoneWidgetStore.isSiteEntry(entryID: entryID)) else {
            return .result()
        }
        let logicalDay = Date(timeIntervalSince1970: logicalDayEpoch)
        let now = Date()
        // Queue + done/skip/tomorrow feedback (message and
        // undo in the row's place), shared with the Live
        // Activity buttons.
        PhoneWidgetStore.enqueueActionWithFeedback(
            entryID: entryID, action: action, at: now,
            logicalDay: logicalDay)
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
                        estimateMinutes: entry.estimateMinutes,
                        deadlineAt: entry.deadlineAt,
                        scheduledStartAt: entry.scheduledStartAt,
                        canPostponeToTomorrow:
                            entry.canPostponeToTomorrow
                    ),
                    enabled: PomodoroStore.loadSettings().effectiveStartedEntryLiveActivityEnabled
                )
            }
        } else if action == "done" || action == "skip"
                    || action == "pause" || action == "tomorrow" {
            await StartedEntryLiveActivityManager.shared.end(entryID: entryID)
        }
        await SurfaceActionReconciler.reconcile(entryID: entryID, action: action)
        await syncRemainingLiveActivity(now: now)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// Keeps the remaining-task Live Activity in step with widget
/// actions, using the shared snapshot selection (waiting tasks
/// and start-timed sites minus the ones already acted on).
private func syncRemainingLiveActivity(now: Date) async {
    if let (selection, staleDate) =
        RemainingLiveActivitySelection.fromSnapshot(now: now) {
        await RemainingLiveActivityManager.syncAndWait(
            remainingCount: selection.totalCount,
            nextTitle: selection.nextTitle,
            nextTitles: selection.nextTitles,
            nextTasks: selection.displayTasks,
            nextTag: selection.nextTag,
            nearCount: selection.nearCount,
            selectionMode: selection.mode,
            nextTask: selection.nextTask,
            enabled: selection.showsLiveActivity,
            staleDate: staleDate
        )
    }
}

/// Undo button on a done/skip/tomorrow feedback row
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
        WidgetExtensionRunDiagnostic.recordExtensionRun(source: "intent:HelloWidgetUndo")
        guard AppLockStore.loadSharedConfig().allowsWidgetActions,
              let id = UUID(uuidString: feedbackID),
              let feedback = PhoneWidgetStore.undoFeedback(id: id) else {
            return .result()
        }
        let now = Date()
        // The entry had been started before the action ended
        // its Live Activity; bring that activity back.
        if let startedAt = feedback.entry.startedAt {
            await StartedEntryLiveActivityManager.upsertAndWait(
                item: StartedEntryLiveActivityItem(
                    entryID: feedback.entry.id,
                    kind: feedback.entry.kind,
                    title: feedback.entry.title,
                    memo: feedback.entry.memo,
                    tag: feedback.entry.tags.first ?? "",
                    startedAt: startedAt,
                    estimateMinutes: feedback.entry.estimateMinutes,
                    deadlineAt: feedback.entry.deadlineAt,
                    scheduledStartAt: feedback.entry.scheduledStartAt,
                    canPostponeToTomorrow:
                        feedback.entry.canPostponeToTomorrow
                ),
                enabled: PomodoroStore.loadSettings().effectiveStartedEntryLiveActivityEnabled
            )
        }
        await SurfaceActionReconciler.reconcile(
            entryID: feedback.entry.id,
            action: PhoneWidgetRowAction(
                rawValue: feedback.action)?.undoActionRaw
                ?? "undoDone")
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

/// Picks at most `limit` timeline dates from prioritised
/// groups: earlier groups are kept whole, later groups fill
/// the remaining slots. A group that does not fit whole is
/// thinned evenly across its span (first and last kept)
/// instead of prefix-cut, so the tail of the day is not the
/// part that silently disappears. Duplicates keep the
/// highest-priority occurrence. The result is sorted.
private func prioritizedTimelineDates(
    groups: [[Date]], limit: Int
) -> [Date] {
    var chosen: [Date] = []
    var seen: Set<Date> = []
    for group in groups {
        let candidates = Array(Set(group).subtracting(seen)).sorted()
        let slots = limit - chosen.count
        guard slots > 0 else { break }
        let picked: [Date]
        if candidates.count <= slots {
            picked = candidates
        } else if slots == 1 {
            picked = Array(candidates.prefix(1))
        } else {
            // Evenly spaced indices, first and last included.
            var indices: [Int] = []
            for step in 0..<slots {
                let index = Int((Double(step)
                    * Double(candidates.count - 1)
                    / Double(slots - 1)).rounded())
                if indices.last != index {
                    indices.append(index)
                }
            }
            picked = indices.map { candidates[$0] }
        }
        chosen += picked
        seen.formUnion(picked)
    }
    return chosen.sorted()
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
        WidgetExtensionRunDiagnostic.recordExtensionRun(source: "timeline:HelloWidget")
        let now = Date()
        let snapshot = PhoneWidgetStore.loadSnapshot()
        // Highest priority, always kept: now, each logical-day
        // rollover the snapshot covers (so the widget switches
        // at the rollover time without the app being opened),
        // and each midnight (so the inline date rolls over even
        // when the logical day starts later).
        var boundaryDates = [now]
        if let snapshot {
            boundaryDates += snapshot.days.map(\.validFrom)
                .filter { $0 > now }
        }
        let refresh = snapshot?.days.last.map {
            Calendar.current.date(byAdding: .day, value: 1, to: $0.validFrom) ?? now.addingTimeInterval(3600)
        } ?? now.addingTimeInterval(3600)
        boundaryDates += midnights(after: now, upTo: refresh)
        // Time-of-day changes: feedback rows disappear (and the
        // next row slides up) when their ten seconds run out;
        // rows take the 超過の色 once their start time or
        // deadline passes, started rows once their estimate
        // passes, and 直近 order changes when an entry enters
        // the near range, even if the app is not opened. Those
        // falling inside the current logical day come next;
        // moments after the next rollover only fill what is
        // left of the 64-entry budget.
        var todayMoments = PhoneWidgetStore.loadFeedbacks()
            .map(\.expiresAt).filter { $0 > now }
        var laterMoments: [Date] = []
        if let snapshot, let day = snapshot.day(for: now) {
            let dayEnd = snapshot.days
                .first { $0.validFrom > day.validFrom }?.validFrom
                ?? Calendar.current.date(
                    byAdding: .day, value: 1, to: day.validFrom)
                ?? refresh
            let settings = PomodoroStore.loadSettings()
            let range = TimeInterval(
                min(max(settings.remainingNearMinutes, 1), 1440) * 60)
            let moments = day.entries.flatMap { entry -> [Date] in
                var moments = [entry.scheduledStartAt, entry.deadlineAt]
                    .compactMap { $0 }
                if settings.remainingTaskSelectionMode == .near {
                    moments += moments.map { $0.addingTimeInterval(-range) }
                }
                if let estimateEnd = entry.estimateEndsAt(
                    startedAt: entry.startedAt
                        ?? PhoneWidgetStore.startedAt(
                            entryID: entry.id,
                            logicalDay: day.logicalDay)) {
                    moments.append(estimateEnd)
                }
                return moments
            }.filter { $0 > now }
            todayMoments += moments.filter { $0 < dayEnd }
            laterMoments += moments.filter { $0 >= dayEnd }
        }
        let dates = prioritizedTimelineDates(
            groups: [boundaryDates, todayMoments, laterMoments],
            limit: 64)
        let entries = dates.map {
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
    var fontSize: WidgetFontSizeOption
    var textColor: WidgetTextColorOption
    var iconSize: WidgetIconSizeOption
    var showsPause: Bool
    var additionalAction: PhoneWidgetAdditionalAction
    var timeDisplay: WidgetTimeDisplayOption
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
        // An action mode this version does not know (left in
        // the app defaults by another version) shows only,
        // rather than acting on an unknown meaning. The app
        // defaults start at 即時 on the home screen and
        // 表示のみ on the lock screen; the circular and
        // inline lock families never show buttons at all,
        // whatever this resolves to.
        actionMode: {
            guard (entry.snapshot?.appLockDisplay ?? .show) == .show
            else { return "displayOnly" }
            let mode = config.actionMode == .automatic
                ? (isLock ? defaults.lockActionMode : defaults.homeActionMode)
                : config.actionMode.rawValue
            return ["immediate", "displayOnly"].contains(mode)
                ? mode : "displayOnly"
        }(),
        fontSize: config.fontSize.resolved(
            appDefaultRaw: defaults.fontSize),
        textColor: config.textColor.resolved(
            appDefaultRaw: defaults.textColor),
        iconSize: config.iconSize,
        showsPause: config.showsPause,
        additionalAction: config.additionalAction.shared,
        timeDisplay: config.timeDisplay
    )
}

private func matchesConfig(_ item: PhoneWidgetEntry, config: ResolvedWidgetConfig) -> Bool {
    let tagMatches: Bool
    switch config.tag {
    case "すべて": tagMatches = item.isIncludedInAll ?? true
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
    return (day, nearOrdered(filtered, day: day, at: entry.date))
}

/// One home-screen row: a normal entry, or the feedback message
/// standing in a done/skipped/postponed row's place.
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
    let orderedIDs = nearOrdered(
        rows.map(\.entry), day: day, at: entry.date).map(\.id)
    let order = Dictionary(
        uniqueKeysWithValues: orderedIDs.enumerated().map { ($1, $0) })
    rows.sort {
        (order[$0.entry.id] ?? 0) < (order[$1.entry.id] ?? 0)
    }
    return (day, rows)
}

/// 直近 order inside the widget's own tag/scope filter, using
/// the same rule as the remaining Live Activity. In 上から1件
/// mode, and when nothing is near, the list order is kept.
private func nearOrdered(
    _ entries: [PhoneWidgetEntry], day: PhoneWidgetDay, at date: Date
) -> [PhoneWidgetEntry] {
    let settings = PomodoroStore.loadSettings()
    guard settings.remainingTaskSelectionMode == .near else {
        return entries
    }
    return entries.nearOrdered(
        isStarted: { item in
            item.startedAt != nil
                || PhoneWidgetStore.startedAt(
                    entryID: item.id, logicalDay: day.logicalDay) != nil
        },
        rangeMinutes: settings.remainingNearMinutes,
        priority: settings.remainingNearPriority,
        now: date)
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

    private var isAccessoryFamily: Bool {
        family == .accessoryCircular || family == .accessoryRectangular || family == .accessoryInline
    }
    /// Home-screen text colour choice; lock screen stays automatic.
    private func textColor(_ automatic: Color) -> Color {
        isAccessoryFamily ? automatic : config.textColor.resolve(automatic)
    }
    private func secondaryTextColor(_ automatic: Color) -> Color {
        isAccessoryFamily ? automatic : config.textColor.resolveSecondary(automatic)
    }
    /// Extra icon multiplier inside the whole-content font
    /// scaling (see WidgetIconSizeOption.appliedScale). The
    /// lock families are not font-scaled, so their icons
    /// take the chosen scale as-is. The character is never
    /// scaled by this.
    private var iconAppliedScale: CGFloat {
        config.iconSize.appliedScale(
            fontScale: isAccessoryFamily ? 1 : config.fontSize.scale)
    }

    var body: some View {
        let result = visibleEntries(entry: entry, config: config)
        Group {
            if isAccessoryFamily && !PhoneWidgetStore.isAppGroupAvailable {
                sharedUnavailableView
            } else if (entry.snapshot?.appLockDisplay ?? .show) == .hide {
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
                         ? config.fontSize.scale : 1)
        .containerBackground(for: .widget) { backgroundView }
        .widgetURL(tagURL)
    }

    private var tagURL: URL? {
        let encoded = config.tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        return URL(string: "mainichi-chotto://tag/\(encoded)")
    }

    /// App Group sharing unavailable on the lock screen: say
    /// so instead of showing a remaining count of zero.
    private var sharedUnavailableView: some View {
        Group {
            switch family {
            case .accessoryInline:
                Label("共有不可", systemImage: "pawprint.fill")
            case .accessoryCircular:
                VStack(spacing: 1) {
                    Image(systemName: "pawprint.fill")
                        .font(.system(size: 17 * iconAppliedScale,
                                      weight: .bold))
                    Text("共有不可")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            default:
                HStack(spacing: 4) {
                    Image(systemName: "pawprint.fill")
                        .font(.system(size: 15 * iconAppliedScale,
                                      weight: .bold))
                    Text("共有不可")
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: .topLeading)
            }
        }
        .accessibilityLabel("共有不可")
    }

    /// Face ID lock, 内容を隠す: character and a lock note only.
    private var lockedView: some View {
        VStack(spacing: 4) {
            if family == .accessoryInline {
                Label("ロック中", systemImage: "lock.fill")
            } else {
                Image(systemName: "lock.fill")
                    .font(.system(size: 20 * iconAppliedScale,
                                  weight: .bold))
                if family != .accessoryCircular {
                    Text("ロック中")
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                }
            }
        }
        .foregroundStyle(isAccessoryFamily
                         ? Color.primary
                         : textColor(theme.onBackgroundColor))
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
                        .font(.system(size: 15 * iconAppliedScale,
                                      weight: .bold))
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
                            accent: Color(hex: theme.accentHex),
                            accessoryID: entry.snapshot?.accessoryID ?? "none",
                            scarfColorID: entry.snapshot?.scarfColor ?? "theme",
                            themeColorRaw: entry.snapshot?.themeColorRaw ?? "teal")
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(count == 0 ? "今日はおしまい" : "残り\(count)件")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(textColor(theme.onBackgroundColor))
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
        return ZStack(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: family == .systemLarge ? 6 : 4) {
                if config.tagDeleted {
                    Spacer()
                } else if entry.snapshot == nil {
                    Text(PhoneWidgetStore.isAppGroupAvailable
                         ? "アプリを開いてください"
                         : "共有不可")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(textColor(theme.onBackgroundColor))
                    Spacer()
                } else if rows.isEmpty {
                    HStack(spacing: 10) {
                        if config.showCharacter {
                            WidgetCharacterFace(characterID: entry.snapshot?.characterID ?? "bear",
                                                sleeping: true, size: family == .systemLarge ? 76 : 58,
                                                accent: Color(hex: theme.accentHex),
                                                accessoryID: entry.snapshot?.accessoryID ?? "none",
                                                scarfColorID: entry.snapshot?.scarfColor ?? "theme",
                                                themeColorRaw: entry.snapshot?.themeColorRaw ?? "teal")
                        }
                        Text("今日はおしまい")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(textColor(theme.onBackgroundColor))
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

            if config.showCharacter, !rows.isEmpty, !config.tagDeleted {
                // Like the Pomodoro widget: large in the
                // bottom-left, away from the right-aligned
                // time and buttons. Faded so it reads as a
                // background and the titles stay readable;
                // drawn over the row cards because their
                // near-opaque background would otherwise hide
                // it almost entirely. It never intercepts
                // taps.
                WidgetCharacterFace(characterID: entry.snapshot?.characterID ?? "bear",
                                    sleeping: false,
                                    size: family == .systemLarge ? 168 : 118,
                                    accent: Color(hex: theme.accentHex),
                                    accessoryID: entry.snapshot?.accessoryID ?? "none",
                                    scarfColorID: entry.snapshot?.scarfColor ?? "theme",
                                    themeColorRaw: entry.snapshot?.themeColorRaw ?? "teal")
                    .opacity(0.22)
                    .allowsHitTesting(false)
                    .offset(x: -18, y: 18)
            }
        }
    }

    /// 「済みにしました　取り消し」 standing in the row's place
    /// for about ten seconds after a done/skip/tomorrow tap.
    private func feedbackRow(feedback: PhoneWidgetFeedback) -> some View {
        let action = PhoneWidgetRowAction(
            rawValue: feedback.action) ?? .done
        return HStack(spacing: family == .systemLarge ? 7 : 5) {
            Image(systemName: action.symbolName)
                .font(.system(
                    size: (action == .tomorrow ? 18 : 16)
                        * iconAppliedScale,
                    weight: .bold))
                .foregroundStyle(Color(hex: theme.accentHex))
            Text(action.feedbackText ?? "済みにしました")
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
            .accessibilityLabel("\(feedback.entry.title)の\(action.accessibilityVerb)を取り消す")
        }
        .padding(.horizontal, family == .systemLarge ? 8 : 6)
        .padding(.vertical, family == .systemLarge ? 7 : 3)
        .frame(height: family == .systemMedium || family == .systemLarge ? nil : 42)
        .frame(maxHeight: family == .systemMedium ? .infinity : nil)
        .background(config.showRowBackground ? theme.cardColor(darkAppearance: colorScheme == .dark).opacity(0.96) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 14))
    }

    private func homeRow(item: PhoneWidgetEntry, day: PhoneWidgetDay?) -> some View {
        // The title runs to the row's trailing edge behind
        // the right-aligned time and action buttons; the
        // shared priority row masks the covered part.
        SurfaceTitlePriorityRow(
            spacing: family == .systemLarge ? 7 : 5
        ) {
            // A task row opens that task's screen; a site row
            // keeps the widget-wide tag destination. The action
            // buttons stay outside the link.
            destinationLink(url: taskDestinationURL(entryID: item.id)) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .surfaceTitleClipped()
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(
                            overdueTextColor(
                                item: item,
                                started: isStarted(item: item, day: day))
                                ?? rowTextColor)
                        .lineLimit(1)
                    if !item.memo.isEmpty {
                        Text(item.memo)
                            .font(.caption)
                            .foregroundStyle(secondaryTextColor(config.showRowBackground ? theme.cardSecondaryColor(darkAppearance: colorScheme == .dark) : rowTextColor.opacity(0.85)))
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
        } trailing: {
            HStack(spacing: family == .systemLarge ? 7 : 5) {
                if let timeText = startTimeText(
                    item: item,
                    started: isStarted(item: item, day: day)) {
                    Text(timeText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(
                            overdueTextColor(
                                item: item,
                                started: isStarted(item: item, day: day))
                                ?? secondaryTextColor(rowTextColor.opacity(0.85)))
                        .lineLimit(1)
                        .fixedSize()
                }
                // Right-aligned action icons in the order
                // 再生、済み、一時停止、追加, judged by the one
                // shared rule (phoneWidgetRowButtons) the lock
                // screen and the settings preview also use.
                if let day {
                    let buttons = phoneWidgetRowButtons(
                        entry: item,
                        started: isStarted(item: item, day: day),
                        displayOnly: config.actionMode == "displayOnly",
                        showsPause: config.showsPause,
                        additional: config.additionalAction)
                    ForEach(Array(buttons.slots.enumerated()),
                            id: \.offset) { _, slot in
                        switch slot {
                        case .action(let action):
                            actionButton(item: item, day: day,
                                         action: action)
                        case .startedLabel:
                            Text("開始中")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(textColor(.teal))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                } else if isStarted(item: item, day: day) {
                    Text("開始中")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(textColor(.teal))
                        .lineLimit(1)
                        .fixedSize()
                }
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
        let automatic: Color
        if config.showRowBackground {
            automatic = theme.cardTextColor(darkAppearance: colorScheme == .dark)
        } else if config.background == "simple" {
            automatic = .primary
        } else {
            automatic = theme.onBackgroundColor
        }
        return textColor(automatic)
    }

    private func isStarted(item: PhoneWidgetEntry, day: PhoneWidgetDay?) -> Bool {
        if item.startedAt != nil { return true }
        guard let day else { return false }
        return PhoneWidgetStore.startedAt(entryID: item.id, logicalDay: day.logicalDay) != nil
    }

    /// Per-kind widget settings from the common settings sets:
    /// 時刻を表示 and 超過の色, read from the shared settings
    /// so a change in the app reaches the widget on reload.
    private var kindSettings: PomodoroSettings {
        PomodoroStore.loadSettings()
    }

    private func widgetShowsTime(started: Bool) -> Bool {
        // This widget's long-press 時刻表示 wins over the
        // app-side remaining/started settings; the default
        // follows those settings, so already-placed widgets
        // do not change. Home and lock rectangular share
        // this judgement through startTimeText.
        switch config.timeDisplay {
        case .automatic:
            return started
                ? kindSettings.startedWidgetShowsTime
                : kindSettings.remainingWidgetShowsTime
        case .show:
            return true
        case .hide:
            return false
        }
    }

    /// The chosen 超過の色 for an overdue row's name/time text,
    /// or nil to keep the usual colour.
    private func overdueTextColor(
        item: PhoneWidgetEntry, started: Bool
    ) -> Color? {
        let startedAt = started
            ? item.startedAt ?? PhoneWidgetStore.loadSnapshot()
                .flatMap { $0.day(for: entry.date) }
                .flatMap {
                    PhoneWidgetStore.startedAt(
                        entryID: item.id, logicalDay: $0.logicalDay)
                }
            : nil
        guard item.isOverdue(startedAt: startedAt, now: entry.date)
        else { return nil }
        let color = started ? kindSettings.startedOverdueColor
            : kindSettings.remainingOverdueColor
        guard let hex = color.hex else { return nil }
        return Color(hex: hex)
    }

    private func startTimeText(
        item: PhoneWidgetEntry, started: Bool
    ) -> String? {
        guard widgetShowsTime(started: started) else { return nil }
        return item.startTimeDisplayText(on: entry.date)
    }

    private func actionButton(
        item: PhoneWidgetEntry, day: PhoneWidgetDay,
        action: PhoneWidgetRowAction
    ) -> some View {
        // The disc colour matches the app list (play teal,
        // pause orange, done paw green), with only play /
        // pause taking the widget's 超過の色 while overdue.
        // The additional action (skip / tomorrow) stays on
        // a pale disc. play.circle / pause.circle carry
        // their own ring, so they are drawn larger than the
        // paw to read at the same weight inside the disc.
        let isAdditional = action == .skip || action == .tomorrow
        let started = isStarted(item: item, day: day)
        let discColor = action.widgetColor(
            overdueColor: overdueTextColor(
                item: item, started: started))
        let glyphSize: CGFloat
        switch action {
        case .start, .pause: glyphSize = 20
        case .done, .tomorrow: glyphSize = 18
        case .skip: glyphSize = 16
        }
        return Button(intent: HelloWidgetActionIntent(
            entryID: item.id, action: action.rawValue,
            logicalDay: day.logicalDay)) {
            ZStack {
                Circle()
                    .fill(discColor
                          ?? Color.white.opacity(0.9))
                Image(systemName: action.symbolName)
                    .font(.system(
                        size: glyphSize * iconAppliedScale,
                        weight: .bold))
                    .foregroundStyle(isAdditional
                                     ? Color(hex: theme.inkHex).opacity(0.65)
                                     : Color.white)
            }
            .frame(
                width: (family == .systemLarge ? 40 : 34)
                    * iconAppliedScale,
                height: (family == .systemLarge ? 40 : 34)
                    * iconAppliedScale)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(item.title)を\(action.accessibilityVerb)")
    }

    // Lock screen

    /// Circular lock family: display only, never buttons.
    private func circularView(count: Int) -> some View {
        VStack(spacing: 1) {
            Image(systemName: "pawprint.fill")
                .font(.system(size: 17 * iconAppliedScale,
                              weight: .bold))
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
                        .font(.system(size: 15 * iconAppliedScale,
                                      weight: .bold))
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
                SurfaceTitlePriorityRow(spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: "pawprint.fill")
                            .font(.system(size: 15 * iconAppliedScale,
                                          weight: .bold))
                        destinationLink(
                            url: taskDestinationURL(entryID: entries[0].id)) {
                            Text(entries[0].title)
                                .surfaceTitleClipped()
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(
                                    overdueTextColor(
                                        item: entries[0],
                                        started: isStarted(item: entries[0], day: day))
                                        ?? Color.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .contentShape(Rectangle())
                        }
                    }
                } trailing: {
                    HStack(spacing: 4) {
                        if let timeText = startTimeText(
                            item: entries[0],
                            started: isStarted(item: entries[0], day: day)) {
                            Text(timeText)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(
                                    overdueTextColor(
                                        item: entries[0],
                                        started: isStarted(item: entries[0], day: day))
                                        ?? Color.secondary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        Text("\(config.tag) 残り\(entries.count)件")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                if let day, let first = entries.first {
                    // Same judgement and order as the home
                    // screen: 再生、済み、一時停止、追加.
                    // 表示のみ (the lock-screen default)
                    // leaves only the 開始中 label, if any.
                    let buttons = phoneWidgetRowButtons(
                        entry: first,
                        started: isStarted(item: first, day: day),
                        displayOnly:
                            config.actionMode == "displayOnly",
                        showsPause: config.showsPause,
                        additional: config.additionalAction)
                    if buttons.slots.isEmpty {
                        Spacer(minLength: 0)
                    } else {
                        HStack(spacing: 6) {
                            ForEach(
                                Array(buttons.slots.enumerated()),
                                id: \.offset) { _, slot in
                                switch slot {
                                case .action(let action):
                                    lockActionButton(
                                        item: first, day: day,
                                        action: action)
                                case .startedLabel:
                                    Text("開始中")
                                        .font(.subheadline
                                            .weight(.bold))
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 36)
                                        .background(
                                            Color.white
                                                .opacity(0.18),
                                            in: Capsule())
                                        .overlay {
                                            Capsule()
                                                .stroke(
                                                    Color.white
                                                        .opacity(0.35),
                                                    lineWidth: 1)
                                        }
                                }
                            }
                        }
                    }
                } else {
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
    }

    private func lockActionButton(
        item: PhoneWidgetEntry, day: PhoneWidgetDay,
        action: PhoneWidgetRowAction
    ) -> some View {
        // The capsule height stays fixed so the row does not
        // jump with the icon size; only the glyph scales.
        // calendar.badge.plus is detailed, so it is drawn a
        // little larger than the others. Glyph colours match
        // the home screen and app list; additional actions
        // stay pale.
        let started = isStarted(item: item, day: day)
        let glyphColor = action.widgetColor(
            overdueColor: overdueTextColor(
                item: item, started: started))
            ?? Color.white.opacity(0.65)
        return Button(intent: HelloWidgetActionIntent(
            entryID: item.id, action: action.rawValue,
            logicalDay: day.logicalDay)) {
            Image(systemName: action.symbolName)
                .font(.system(
                    size: (action == .tomorrow ? 22 : 20)
                        * iconAppliedScale,
                    weight: .bold))
                .foregroundStyle(glyphColor)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(Color.white.opacity(0.18),
                            in: Capsule())
                .overlay {
                    Capsule()
                        .stroke(Color.white.opacity(0.35),
                                lineWidth: 1)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(item.title)を\(action.accessibilityVerb)")
    }

    /// Inline lock family: display only, never buttons. The
    /// system renders this single line, so the icon size
    /// setting does not apply here.
    private func inlineView(count: Int) -> some View {
        let dateText = inlineDateText(for: entry.date)
        return Label(config.tagDeleted ? dateText : "\(dateText) \(config.tag) あと\(count)件",
                     systemImage: "pawprint.fill")
            .accessibilityLabel(config.tagDeleted
                                ? dateText
                                : "\(dateText)、\(config.tag)の残り\(count)件")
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
                ForEach(0..<(theme.isPlain ? 0 : (specialBackgroundID == "standard" ? 14 : 20)), id: \.self) { index in
                    let symbols = specialBackgroundID == "starry"
                        ? ["star.fill", "sparkles", "moon.fill"]
                        : (specialBackgroundID == "petalSnow"
                            ? ["camera.macro", "snowflake", "heart.fill", "sparkles"]
                            : theme.decorationSymbols)
                    Image(systemName: symbols[index % symbols.count])
                        .font(.system(size: 9 + CGFloat(index % 4) * 2.5, weight: .bold))
                        .foregroundStyle(Color(hex: theme.decorationHexes[index % theme.decorationHexes.count]).opacity(0.45))
                        .shadow(color: Color.white.opacity(0.35), radius: 1, x: 0, y: 1)
                        .rotationEffect(.degrees(Double(index % 7) * 18 - 40))
                        .position(x: geo.size.width * (0.05 + 0.9 * Double((index * 73 + 19) % 97) / 97),
                                  y: geo.size.height * (0.05 + 0.9 * Double((index * 41 + 7) % 89) / 89))
                }
            }
        }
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
        .description("指定したタグの残りを表示します。再生と肉球（済み）は常に表示され、一時停止と追加操作（月で今日はやらない、カレンダーで明日にする）は長押しで選べます。")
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
        WidgetExtensionRunDiagnostic.recordExtensionRun(source: "intent:PomodoroWidget")
        // Face ID lock: widget actions are allowed only while the
        // widget display is そのまま表示 (same rule as done/skip).
        guard AppLockStore.loadSharedConfig().allowsWidgetActions else {
            return .result()
        }
        PomodoroDiagnostic.record("ウィジェットボタン \(action) 受付")
        await PomodoroSyncCoordinator.performAndWait(
            action: action, source: "ウィジェット経由")
        return .result()
    }
}

struct PomodoroWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "ポモドーロ"
    static var description = IntentDescription("ウィジェットの文字サイズ、文字の色、アイコンサイズを選べます。")

    @Parameter(title: "ウィジェットの文字サイズ", default: .app)
    var fontSize: WidgetFontSizeOption

    @Parameter(title: "文字の色", default: .app)
    var textColor: WidgetTextColorOption

    @Parameter(title: "アイコンサイズ", default: .automatic)
    var iconSize: WidgetIconSizeOption

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary {
            \.$fontSize
            \.$textColor
            \.$iconSize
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
        WidgetExtensionRunDiagnostic.recordExtensionRun(source: "timeline:PomodoroWidget")
        let now = Date()
        var entries = [makeEntry(at: now, configuration: configuration)]
        // An entry at each phase end, following auto-start
        // into the next phases, so the label switches on time
        // even if the app is never opened.
        var cursor = entries[0]
        for _ in 0..<8 {
            guard let endsAt = cursor.state.endsAt,
                  cursor.state.pausedRemainingSeconds == nil,
                  endsAt > cursor.date else { break }
            cursor = makeEntry(at: endsAt, configuration: configuration)
            entries.append(cursor)
        }
        // Roll the inline date over at midnight.
        let midnight = Calendar.current.date(
            byAdding: .day, value: 1,
            to: Calendar.current.startOfDay(for: now)) ?? now.addingTimeInterval(3600)
        if entries.last.map({ $0.date < midnight }) ?? true {
            entries.append(makeEntry(at: midnight, configuration: configuration))
        }
        // When the pre-built phase entries run out before
        // midnight (auto-start chaining through many phases),
        // reload at the last pre-built phase end so the next
        // phases are generated instead of showing a stale
        // phase until midnight.
        let reloadAt = cursor.state.phase.isRunningPhase
            && cursor.state.pausedRemainingSeconds == nil
            && entries.count > 8
            ? min(midnight, cursor.date) : midnight
        return Timeline(entries: entries, policy: .after(reloadAt))
    }

    private func makeEntry(at date: Date,
                           configuration: PomodoroWidgetConfigurationIntent) -> PomodoroWidgetEntry {
        let settings = PomodoroStore.loadSettings()
        // Do not persist here: entries are also built for future dates
        // (phase end, midnight), and persisting their effective state
        // would finish the timer early in the app.
        let state = PomodoroStore.loadState().effective(at: date, settings: settings)
        return PomodoroWidgetEntry(date: date, settings: settings, state: state,
                                   snapshot: PhoneWidgetStore.loadSnapshot(),
                                   isAppGroupAvailable: PomodoroStore.isAppGroupAvailable,
                                   configuration: configuration)
    }
}

/// Font size / text colour resolution shared by the widgets
/// whose long-press configuration carries only those two
/// parameters: an explicit choice wins, "アプリの設定に従う"
/// follows the app-side defaults in the snapshot.
private func resolvedFontSize(
    _ option: WidgetFontSizeOption, snapshot: PhoneWidgetSnapshot?
) -> WidgetFontSizeOption {
    option.resolved(
        appDefaultRaw: (snapshot?.defaults ?? PhoneWidgetDefaults()).fontSize)
}

private func resolvedTextColor(
    _ option: WidgetTextColorOption, snapshot: PhoneWidgetSnapshot?
) -> WidgetTextColorOption {
    option.resolved(
        appDefaultRaw: (snapshot?.defaults ?? PhoneWidgetDefaults()).textColor)
}

/// Extra icon multiplier for the Pomodoro / steps /
/// daily-note widgets, the same rule as the list widget:
/// 自動 follows the font size (no extra multiplier), an
/// explicit size divides the font scale out. Lock families
/// are not font-scaled, so they pass an effective scale
/// of 1. The character and photos are never scaled.
private func resolvedIconAppliedScale(
    _ iconSize: WidgetIconSizeOption,
    fontSize: WidgetFontSizeOption,
    snapshot: PhoneWidgetSnapshot?,
    isAccessory: Bool
) -> CGFloat {
    iconSize.appliedScale(
        fontScale: isAccessory
            ? 1
            : resolvedFontSize(fontSize, snapshot: snapshot).scale)
}

/// Header shared by the small and medium Pomodoro widgets
/// and StandBy: tomato, phase label, then the completed
/// count at the right edge. This deliberately stays a
/// plain row. The title-priority row could report a
/// height below the tomato and label when the surface
/// proposed too little height, leaving both overflowing
/// the row; a plain row keeps its own height. The phase
/// labels are short fixed words, so they do not need the
/// priority row's run-behind-the-trailing-side behaviour.
/// Each surface still supplies its existing tomato size,
/// label and count styling.
private struct PomodoroHeaderRow<Label: View, Count: View>: View {
    var tomatoSize: CGFloat
    @ViewBuilder var label: () -> Label
    @ViewBuilder var completedCount: () -> Count

    var body: some View {
        HStack(spacing: 5) {
            TomatoIcon(size: tomatoSize)
            label()
            Spacer()
            completedCount()
        }
    }
}

struct PomodoroWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    var entry: PomodoroWidgetEntry

    private var state: PomodoroState { entry.state.effective(at: entry.date, settings: entry.settings) }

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

    private var textColorOption: WidgetTextColorOption {
        resolvedTextColor(entry.configuration.textColor,
                          snapshot: entry.snapshot)
    }
    private var inkColor: Color {
        textColorOption.resolve(theme.cardTextColor(darkAppearance: colorScheme == .dark))
    }
    private var secondaryInkColor: Color {
        textColorOption.resolveSecondary(theme.cardSecondaryColor(darkAppearance: colorScheme == .dark))
    }
    private var isAccessory: Bool {
        family == .accessoryCircular || family == .accessoryRectangular || family == .accessoryInline
    }
    private var iconAppliedScale: CGFloat {
        resolvedIconAppliedScale(
            entry.configuration.iconSize,
            fontSize: entry.configuration.fontSize,
            snapshot: entry.snapshot,
            isAccessory: isAccessory)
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
                Text("共有不可")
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
                        .surfaceTitleClipped()
                }
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        TomatoIcon(size: 15 * iconAppliedScale)
                        accessoryRemainingText
                            .font(.caption.monospacedDigit().weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
            case .accessoryRectangular:
                SurfaceTitlePriorityRow(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        PomodoroTomatoLabel(
                            text: state.phase.label,
                            iconSize: 16 * iconAppliedScale)
                            .font(.subheadline.weight(.bold))
                            .surfaceTitleClipped()
                        accessoryRemainingText
                            .font(.title2.monospacedDigit().weight(.bold))
                    }
                } trailing: {
                    actionButtons(compact: true)
                        .frame(width: 104)
                }
            default:
                ZStack(alignment: .bottomLeading) {
                    // Character sits behind the text like a background,
                    // faded so the time and labels stay readable and
                    // never truncate beside it.
                    if showsCharacter {
                        WidgetCharacterFace(
                            characterID: entry.snapshot?.characterID ?? "bear",
                            sleeping: state.phase.isBreak,
                            size: family == .systemSmall ? 96 : 118,
                            accent: appColor,
                            accessoryID: entry.snapshot?.accessoryID ?? "none",
                            scarfColorID: entry.snapshot?.scarfColor ?? "theme",
                            themeColorRaw: entry.snapshot?.themeColorRaw ?? "teal"
                        )
                        .opacity(0.22)
                        .allowsHitTesting(false)
                        .offset(x: -14, y: 14)
                    }
                    VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 8) {
                        headerRow
                        remainingView
                        actionButtons(compact: family == .systemSmall)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .padding(family == .systemSmall ? 10 : 12)
                .background(theme.cardColor(darkAppearance: colorScheme == .dark).opacity(0.96), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(appColor.opacity(0.45), lineWidth: 1.5))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            }
        }
        .foregroundStyle(isAccessory ? Color.primary : (lockDisplay == .hide || !entry.isAppGroupAvailable ? textColorOption.resolve(theme.onBackgroundColor) : inkColor))
        .widgetFontScale(isAccessory ? 1 : resolvedFontSize(entry.configuration.fontSize, snapshot: entry.snapshot).scale)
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

    /// The phase label sits beside the tomato at the same
    /// height in one plain row on both home-screen sizes.
    /// Small hides the label while idle, as before; medium
    /// keeps its larger tomato and label. The count stays
    /// at the right edge, and the remaining time and
    /// buttons below keep their places.
    private var headerRow: some View {
        PomodoroHeaderRow(
            tomatoSize: (family == .systemSmall ? 22 : 24)
                * iconAppliedScale
        ) {
            if family != .systemSmall || state.phase != .idle {
                phaseLabel
            }
        } completedCount: {
            completedCountLabel
        }
    }

    private var phaseLabel: some View {
        Text(state.phase.label)
            .surfaceTitleClipped()
            .font(family == .systemSmall ? .headline.weight(.bold) : .title3.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    @ViewBuilder
    private var completedCountLabel: some View {
        if state.completedFocusCount > 0 {
            Text("\(state.completedFocusCount)回")
                .font(family == .systemSmall ? .caption.weight(.bold) : .subheadline.weight(.bold))
                .foregroundStyle(secondaryInkColor)
                .lineLimit(1)
                .fixedSize()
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
                .minimumScaleFactor(0.5)
                .allowsTightening(true)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(remainingText)
                .font(.system(size: family == .systemSmall ? 34 : 44,
                              weight: .bold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .allowsTightening(true)
                .frame(maxWidth: .infinity, alignment: .leading)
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
                             title: state.pausedRemainingSeconds == nil ? "停止" : "再開",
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
                    .font(.system(
                        size: (compact ? 15 : 17)
                            * iconAppliedScale,
                        weight: .bold))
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
    static var description = IntentDescription("ウィジェットの文字サイズ、文字の色、アイコンサイズを選べます。")

    @Parameter(title: "ウィジェットの文字サイズ", default: .app)
    var fontSize: WidgetFontSizeOption

    @Parameter(title: "文字の色", default: .app)
    var textColor: WidgetTextColorOption

    @Parameter(title: "アイコンサイズ", default: .automatic)
    var iconSize: WidgetIconSizeOption

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary {
            \.$fontSize
            \.$textColor
            \.$iconSize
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
        WidgetExtensionRunDiagnostic.recordExtensionRun(source: "timeline:HealthStepsWidget")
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
    private var iconAppliedScale: CGFloat {
        resolvedIconAppliedScale(
            entry.configuration.iconSize,
            fontSize: entry.configuration.fontSize,
            snapshot: entry.snapshot,
            isAccessory: isAccessory)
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

    private var textColorOption: WidgetTextColorOption {
        resolvedTextColor(entry.configuration.textColor,
                          snapshot: entry.snapshot)
    }
    private var inkColor: Color {
        textColorOption.resolve(theme.cardTextColor(darkAppearance: colorScheme == .dark))
    }
    private var secondaryInkColor: Color {
        textColorOption.resolveSecondary(theme.cardSecondaryColor(darkAppearance: colorScheme == .dark))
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
        guard entry.isAppGroupAvailable else {
            return "共有不可のため表示できません"
        }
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
                    .surfaceTitleClipped()
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Image(systemName: health?.achieved == true && entry.isCurrent
                              ? "checkmark.circle.fill" : "figure.walk")
                            .font(.system(
                                size: 12 * iconAppliedScale))
                        Text(shortText)
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                    }
                }
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Image(systemName: "figure.walk")
                            .font(.system(
                                size: 11 * iconAppliedScale))
                        Text(title)
                            .surfaceTitleClipped()
                            .font(.caption2)
                            .lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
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
                    HStack(spacing: 4) {
                        Image(systemName: "figure.walk")
                            .font(.system(
                                size: 15 * iconAppliedScale,
                                weight: .bold))
                        Text(title)
                            .surfaceTitleClipped()
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(inkColor)
                    Text(mainText)
                        .font(.system(size: family == .systemSmall ? 27 : 34,
                                      weight: .bold, design: .rounded))
                        .foregroundStyle(inkColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    ProgressView(value: progress)
                        .tint(Color(hex: theme.accentHex))
                    Text(detailText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(secondaryInkColor)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    if let health, health.enabled, entry.isCurrent {
                        Text("\(health.updatedAt.formatted(date: .omitted, time: .shortened))更新")
                            .font(.caption2)
                            .foregroundStyle(secondaryInkColor)
                    }
                }
                .padding(family == .systemSmall ? 11 : 13)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(theme.cardColor(darkAppearance: colorScheme == .dark).opacity(0.96), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18)
                    .stroke(Color(hex: theme.accentHex).opacity(0.45), lineWidth: 1.5))
            }
        }
        .widgetFontScale(isAccessory ? 1 : resolvedFontSize(entry.configuration.fontSize, snapshot: entry.snapshot).scale)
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
    static var description = IntentDescription("ウィジェットの文字サイズ、文字の色、アイコンサイズを選べます。")

    @Parameter(title: "ウィジェットの文字サイズ", default: .app)
    var fontSize: WidgetFontSizeOption

    @Parameter(title: "文字の色", default: .app)
    var textColor: WidgetTextColorOption

    @Parameter(title: "アイコンサイズ", default: .automatic)
    var iconSize: WidgetIconSizeOption

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary {
            \.$fontSize
            \.$textColor
            \.$iconSize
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
        WidgetExtensionRunDiagnostic.recordExtensionRun(source: "timeline:DailyNoteWidget")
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
    private var iconAppliedScale: CGFloat {
        resolvedIconAppliedScale(
            entry.configuration.iconSize,
            fontSize: entry.configuration.fontSize,
            snapshot: entry.snapshot,
            isAccessory: isAccessory)
    }

    /// 「今日の一言」 heading with its icon at the chosen
    /// icon size. The photo is never scaled by that setting.
    private func titleLabel(
        iconBaseSize: CGFloat, font: Font, color: Color
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "text.bubble")
                .font(.system(
                    size: iconBaseSize * iconAppliedScale,
                    weight: .bold))
            Text("今日の一言")
                .surfaceTitleClipped()
                .font(font)
                .lineLimit(1)
        }
        .foregroundStyle(color)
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
        guard entry.isAppGroupAvailable else { return "共有不可" }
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

    private var inkColor: Color {
        resolvedTextColor(entry.configuration.textColor,
                          snapshot: entry.snapshot)
            .resolve(theme.cardTextColor(darkAppearance: colorScheme == .dark))
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                Label("今日の一言 \(memoText)", systemImage: "text.bubble")
                    .surfaceTitleClipped()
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
                            .font(.system(
                                size: 20 * iconAppliedScale))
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
                        titleLabel(iconBaseSize: 11,
                                   font: .caption2,
                                   color: .secondary)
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
                        titleLabel(
                            iconBaseSize: 15,
                            font: .subheadline.weight(.bold),
                            color: inkColor)
                        Text(memoText)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(inkColor)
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
                    titleLabel(
                        iconBaseSize: 15,
                        font: .subheadline.weight(.bold),
                        color: inkColor)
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
                        .foregroundStyle(inkColor)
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
        .widgetFontScale(isAccessory ? 1 : resolvedFontSize(entry.configuration.fontSize, snapshot: entry.snapshot).scale)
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
        WidgetExtensionRunDiagnostic.recordExtensionRun(source: "timeline:StandByWidget")
        let now = Date()
        let first = makeEntry(at: now, configuration: configuration)
        var boundaryDates = [now]
        var moments: [Date] = []
        // Switch display at each phase end, following
        // auto-start into the next phases.
        var cursorState = first.state
        var cursorDate = now
        for _ in 0..<8 {
            guard let endsAt = cursorState.endsAt,
                  cursorState.pausedRemainingSeconds == nil,
                  endsAt > cursorDate else { break }
            moments.append(endsAt)
            cursorState = first.state.effective(
                at: endsAt, settings: first.settings)
            cursorDate = endsAt
        }
        // Remaining count and today's note roll over with the
        // logical day, even if the app is not opened in between.
        if let snapshot = first.snapshot {
            boundaryDates += snapshot.days.map(\.validFrom)
                .filter { $0 > now }
        }
        let midnight = Calendar.current.date(
            byAdding: .day, value: 1,
            to: Calendar.current.startOfDay(for: now)) ?? now.addingTimeInterval(3600)
        boundaryDates.append(midnight)
        let entries = prioritizedTimelineDates(
            groups: [boundaryDates, moments], limit: 64).map {
            makeEntry(at: $0, configuration: configuration)
        }
        // Same rule as the Pomodoro widget: when the
        // pre-built phase-end moments run out, reload at the
        // last one instead of waiting for midnight.
        var reloadAt = max(midnight, now.addingTimeInterval(900))
        if moments.count == 8, let lastMoment = moments.last,
           cursorState.phase.isRunningPhase,
           cursorState.pausedRemainingSeconds == nil {
            reloadAt = min(reloadAt, lastMoment)
        }
        return Timeline(entries: entries,
                        policy: .after(reloadAt))
    }

    private func makeEntry(at date: Date,
                           configuration: StandByConfigurationIntent) -> StandByEntry {
        let settings = PomodoroStore.loadSettings()
        return StandByEntry(
            date: date,
            configuration: configuration,
            snapshot: PhoneWidgetStore.loadSnapshot(),
            settings: settings,
            // Do not persist: future entries must not finish the
            // timer early in the app.
            state: PomodoroStore.loadState().effective(
                at: date, settings: settings),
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

    private var state: PomodoroState { entry.state.effective(at: entry.date, settings: entry.settings) }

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
                Text("共有不可")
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
            PomodoroHeaderRow(tomatoSize: 22) {
                Text(state.phase.label)
                    .surfaceTitleClipped()
                    .font(.headline.weight(.bold))
                    .lineLimit(1)
            } completedCount: {
                if state.completedFocusCount > 0 {
                    Text("\(state.completedFocusCount)回")
                        .font(.caption.weight(.bold))
                        .opacity(0.72)
                        .lineLimit(1)
                        .fixedSize()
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
                    title: state.pausedRemainingSeconds == nil ? "停止" : "再開",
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
                    accent: accent,
                    accessoryID: entry.snapshot?.accessoryID ?? "none",
                    scarfColorID: entry.snapshot?.scarfColor ?? "theme",
                    themeColorRaw: entry.snapshot?.themeColorRaw ?? "teal")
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
                .surfaceTitleClipped()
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

/// Wraps content in a deep link when a destination exists, and
/// leaves it plain otherwise (sites, counts with no task).
///
/// In the compact regions only the leading side is linked, and
/// only when it actually shows something: wrapping an empty
/// side in a `Link` makes the system keep a blank region for
/// it instead of hiding that side, so the island stayed wide
/// with a black gap (right side なし, or a short name). The
/// trailing side needs no link of its own — tapping anywhere
/// on the island follows the activity's `widgetURL`, which is
/// the same destination (Pomodoro screen, the started task, or
/// the first shown task), shown or hidden.
@ViewBuilder
func destinationLink<Content: View>(
    url: URL?,
    @ViewBuilder content: () -> Content
) -> some View {
    // Width is left to the system, including in the compact
    // and minimal Dynamic Island regions.
    if let url {
        Link(destination: url) { content() }
    } else {
        content()
    }
}

// MARK: - Live Activities
//
// Drawing lives in Shared/LiveActivityViews.swift so the settings
// previews in the app show exactly the same content.

struct PomodoroLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PomodoroLiveActivityAttributes.self) { context in
            PomodoroLiveActivityLockContent(state: context.state,
                                            isStale: context.isStale)
                .activityBackgroundTint(Color(hex: context.state.backgroundHex.last ?? "FFFFFF"))
                .activitySystemActionForegroundColor(liveActivityForeground(backgroundHex: context.state.backgroundHex,
                                                                             photo: context.state.photo))
                .widgetURL(URL(string: "mainichi-chotto://pomodoro"))
        } dynamicIsland: { context in
            let pieces = PomodoroDynamicIslandPieces(state: context.state,
                                                     isStale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    pieces.expandedLeading
                }
                // No Link wrappers in the island: taps
                // follow widgetURL, and a Link region can
                // keep a blank island instead of showing
                // its content.
                DynamicIslandExpandedRegion(.center) {
                    pieces.expandedCenter
                }
                DynamicIslandExpandedRegion(.trailing) {
                    pieces.expandedTrailing
                }
                DynamicIslandExpandedRegion(.bottom) { pieces.expandedBottom }
            } compactLeading: {
                pieces.compactLeading
            } compactTrailing: {
                pieces.compactTrailing
            } minimal: {
                pieces.minimal
            }
            .keylineTint(Color(hex: context.state.accentHex))
            // The island needs its own destination: the lock
            // screen widgetURL above does not carry over, and
            // without this a tap only brings the app forward
            // to whatever screen was last shown.
            .widgetURL(URL(string: "mainichi-chotto://pomodoro"))
        }
    }
}

struct StartedEntryLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StartedEntryLiveActivityAttributes.self) { context in
            StartedEntryLiveActivityLockContent(
                state: context.state,
                entryID: context.attributes.entryID,
                kind: context.attributes.kind,
                isStale: context.isStale)
                .activityBackgroundTint(Color(hex: context.state.backgroundHex.last ?? "FFFFFF"))
                .activitySystemActionForegroundColor(liveActivityForeground(backgroundHex: context.state.backgroundHex,
                                                                             photo: context.state.photo))
                // A started task opens its task screen; a started
                // site has no direct destination.
                .widgetURL(taskDestinationURL(
                    entryID: context.state.selectedEntryID
                        ?? context.attributes.entryID))
        } dynamicIsland: { context in
            let pieces = StartedEntryDynamicIslandPieces(
                state: context.state,
                entryID: context.attributes.entryID,
                kind: context.attributes.kind,
                isStale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    pieces.expandedLeading
                }
                // No Link wrappers in the island: taps
                // follow widgetURL, and a Link region can
                // keep a blank island instead of showing
                // its content.
                DynamicIslandExpandedRegion(.center) {
                    pieces.expandedCenter
                }
                DynamicIslandExpandedRegion(.trailing) {
                    pieces.expandedTrailing
                }
                DynamicIslandExpandedRegion(.bottom) { pieces.expandedBottom }
            } compactLeading: {
                pieces.compactLeading
            } compactTrailing: {
                pieces.compactTrailing
            } minimal: {
                pieces.minimal
            }
            .keylineTint(Color(hex: context.state.accentHex))
            // Same destination as the lock screen above; the
            // island does not inherit it.
            .widgetURL(taskDestinationURL(
                entryID: context.state.selectedEntryID
                    ?? context.attributes.entryID))
        }
    }
}

struct RemainingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RemainingLiveActivityAttributes.self) { context in
            RemainingLiveActivityLockContent(state: context.state)
                .activityBackgroundTint(Color(hex: context.state.backgroundHex.last ?? "FFFFFF"))
                .activitySystemActionForegroundColor(liveActivityForeground(backgroundHex: context.state.backgroundHex,
                                                                             photo: context.state.photo))
                // Opens the first shown task; with none shown,
                // the whole list as before.
                .widgetURL(context.state.displayTasks.first
                    .flatMap { taskDestinationURL(entryID: $0.id) }
                    ?? URL(string: "mainichi-chotto://tag/%E3%81%99%E3%81%B9%E3%81%A6"))
        } dynamicIsland: { context in
            let pieces = RemainingDynamicIslandPieces(state: context.state)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    pieces.expandedLeading
                }
                // No Link wrappers in the island: taps
                // follow widgetURL, and a Link region can
                // keep a blank island instead of showing
                // its content.
                DynamicIslandExpandedRegion(.center) {
                    pieces.expandedCenter
                }
                DynamicIslandExpandedRegion(.trailing) {
                    pieces.expandedTrailing
                }
                DynamicIslandExpandedRegion(.bottom) { pieces.expandedBottom }
            } compactLeading: {
                pieces.compactLeading
            } compactTrailing: {
                pieces.compactTrailing
            } minimal: {
                pieces.minimal
            }
            .keylineTint(Color(hex: context.state.accentHex))
            // Same destination as the lock screen above; the
            // island does not inherit it.
            .widgetURL(context.state.displayTasks.first
                .flatMap { taskDestinationURL(entryID: $0.id) }
                ?? URL(string: "mainichi-chotto://tag/%E3%81%99%E3%81%B9%E3%81%A6"))
        }
    }
}
