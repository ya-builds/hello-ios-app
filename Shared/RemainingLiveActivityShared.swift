#if os(iOS)
import ActivityKit
import AppIntents
import Foundation
import WidgetKit

/// One upcoming site/task shown in the remaining Live Activity.
/// The id is the same "task-<occurrenceUUID>" / "site-<uuid>"
/// used by the widget snapshot, so row buttons can apply to the
/// exact entry. Sites join only when they have a start time.
struct RemainingLiveActivityTask: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var tag: String
    var memo: String? = nil
    var estimateMinutes: Int? = nil
    var startedAt: Date? = nil
    /// Scheduled start moment for this occurrence, when a start
    /// time is set. Optional so activities started by an older
    /// version decode; absent means no start time is shown.
    var scheduledStartAt: Date? = nil
    /// Deadline moment for this occurrence, when a deadline is
    /// set. Optional for the same reason.
    var deadlineAt: Date? = nil
    /// Whether 明日にする may be offered (dated tasks only).
    /// Optional so activities started by an older version
    /// decode; absent means do not offer it.
    var canPostponeToTomorrow: Bool? = nil

    var kind: String {
        id.hasPrefix("site-") ? "site" : "task"
    }

    /// Past its start time or its deadline (either one). The
    /// list's play/pause icon colour uses this same judgement,
    /// so 超過 means the same thing on both surfaces.
    func isOverdue(now: Date = Date()) -> Bool {
        Self.isOverdue(
            scheduledStartAt: scheduledStartAt,
            deadlineAt: deadlineAt,
            now: now)
    }

    static func isOverdue(
        scheduledStartAt: Date?,
        deadlineAt: Date?,
        now: Date = Date()
    ) -> Bool {
        (scheduledStartAt.map { $0 <= now } ?? false)
            || (deadlineAt.map { $0 <= now } ?? false)
    }
}

/// The one pool/denominator counting rule, shared by the app
/// side (`remainingSummary`), the extension-side snapshot
/// selection (`fromSnapshot`) and the started-entry denominator
/// (`snapshotDenominator`): every incomplete task counts in the
/// denominator, a site counts only when it is started or has a
/// start time, and the waiting pool the rows are chosen from is
/// the not-yet-started part of that (tasks always, sites only
/// with a start time). Callers still apply their own eligibility
/// filters first (done/skipped/archived, tag inclusion, pending
/// actions); this rule only classifies an eligible entry.
enum RemainingPoolRule {
    static func countsInDenominator(
        isTask: Bool, isStarted: Bool, hasScheduledStart: Bool
    ) -> Bool {
        isTask || isStarted || hasScheduledStart
    }

    static func joinsPool(
        isTask: Bool, isStarted: Bool, hasScheduledStart: Bool
    ) -> Bool {
        !isStarted && (isTask || hasScheduledStart)
    }
}

/// The result of choosing which incomplete sites/tasks the
/// remaining Live Activity shows. `totalCount` is the shared
/// denominator (see `RemainingPoolRule`). `poolCount` is the
/// waiting pool the rows are chosen from. `nearCount` is only
/// set in near mode. `showsLiveActivity` is the single
/// show/hide judgement every sync caller uses.
struct RemainingLiveActivitySelection {
    var displayTasks: [RemainingLiveActivityTask]
    var totalCount: Int
    var poolCount: Int
    var nearCount: Int?
    /// The task after the first shown one, for the fixed-text %8 / %9
    /// values. Nil when nothing follows the shown rows, and in
    /// near mode with no shown task.
    var nextTask: RemainingLiveActivityTask? = nil
    var mode: RemainingTaskSelectionMode
    /// Earliest future moment at which the selection or an
    /// overdue badge could change (a task entering the near
    /// range, or a start/deadline passing). Used as the
    /// activity stale date; nothing polls for it.
    var nextChangeAt: Date?
    /// Whether the activity should be shown at all: the master
    /// and per-kind switches, plus whether the list has
    /// anything to show. 「直近がないとき：出さない」 only
    /// empties the list; whether the activity itself then ends
    /// is 「0件でも表示し続ける」: off ends it (even when the
    /// pool is non-empty), on keeps 「未完 0」.
    var showsLiveActivity: Bool

    var nextTitle: String { displayTasks.first?.title ?? "" }
    var nextTitles: [String] { displayTasks.map(\.title) }
    var nextTag: String { displayTasks.first?.tag ?? "" }

    /// Chooses from the pool of incomplete, not-yet-started
    /// tasks and start-timed sites in list order. Started
    /// entries are filtered out here as well so no caller can
    /// accidentally include them. `totalCount` overrides the
    /// denominator when started entries also count towards it.
    static func select(
        pool: [RemainingLiveActivityTask],
        settings: PomodoroSettings,
        now: Date = Date(),
        totalCount: Int? = nil
    ) -> RemainingLiveActivitySelection {
        let pool = pool.filter { $0.startedAt == nil }
        let range = TimeInterval(
            min(max(settings.remainingNearMinutes, 1), 1440) * 60)
        var changeCandidates: [Date] = []
        for task in pool {
            for time in [task.scheduledStartAt, task.deadlineAt]
                .compactMap({ $0 }) {
                if time > now {
                    changeCandidates.append(time)
                }
                let entersNear = time.addingTimeInterval(-range)
                if entersNear > now {
                    changeCandidates.append(entersNear)
                }
            }
        }
        let nextChangeAt = changeCandidates.min()
        let rowCount = min(max(settings.remainingLockRowCount, 1), 5)
        guard settings.remainingTaskSelectionMode == .near else {
            return RemainingLiveActivitySelection(
                displayTasks: Array(pool.prefix(rowCount)),
                totalCount: totalCount ?? pool.count,
                poolCount: pool.count,
                nearCount: nil,
                nextTask: pool.dropFirst().first,
                mode: .first,
                nextChangeAt: nextChangeAt,
                showsLiveActivity:
                    settings.effectiveRemainingLiveActivityEnabled
                    && (!pool.isEmpty
                        || settings
                            .remainingLiveActivityKeepWhenZeroEnabled))
        }
        // The shared 直近 rule; every pool entry is a candidate
        // here (started entries were filtered out above, and
        // sites only enter the pool with a start time).
        let parts = NearOrdering.partition(
            pool,
            rangeMinutes: settings.remainingNearMinutes,
            priority: settings.remainingNearPriority,
            now: now,
            isCandidate: { _ in true },
            scheduledStartAt: { $0.scheduledStartAt },
            deadlineAt: { $0.deadlineAt })
        let orderedNear = parts.near
        let displayTasks: [RemainingLiveActivityTask]
        let nextTask: RemainingLiveActivityTask?
        if !orderedNear.isEmpty {
            // Near tasks come first, then the remaining rows are
            // filled from the rest of the pool so the chosen row
            // count (for example 3) actually shows that many
            // tasks when enough incomplete tasks exist.
            let ordered = orderedNear + parts.rest
            displayTasks = Array(ordered.prefix(rowCount))
            nextTask = ordered.dropFirst().first
        } else if settings.remainingNearFallbackToFirst {
            displayTasks = Array(pool.prefix(rowCount))
            nextTask = pool.dropFirst().first
        } else {
            displayTasks = []
            nextTask = nil
        }
        // 「出さない」 emptied the list above; the activity
        // itself stays only when 「0件でも表示し続ける」 is on.
        let shows = !displayTasks.isEmpty
            || settings.remainingLiveActivityKeepWhenZeroEnabled
        return RemainingLiveActivitySelection(
            displayTasks: displayTasks,
            totalCount: totalCount ?? pool.count,
            poolCount: pool.count,
            nearCount: orderedNear.count,
            nextTask: nextTask,
            mode: .near,
            nextChangeAt: nextChangeAt,
            showsLiveActivity:
                settings.effectiveRemainingLiveActivityEnabled
                && shows)
    }

    /// The one snapshot evaluation shared by the extension-side
    /// remaining selection (`fromSnapshot`) and the started-entry
    /// denominator (`snapshotDenominator`): pending actions are
    /// read once and judged by their latest action per entry
    /// (site pauses invalid), entries carrying a tag switched
    /// off for 「すべて」 stay out of both the pool and the
    /// denominator, and acted-on entries drop out except a
    /// pending pause, which becomes incomplete again.
    static func evaluateSnapshot(
        day: PhoneWidgetDay, now: Date = Date()
    ) -> (denominator: Int, pool: [RemainingLiveActivityTask]) {
        let latestPending =
            PhoneWidgetStore.latestPendingActionByEntryID()
        func effectiveStartedAt(_ entry: PhoneWidgetEntry) -> Date? {
            switch latestPending[entry.id]?.action {
            case "pause":
                return nil
            case "start":
                return entry.startedAt ?? now
            default:
                return entry.startedAt
                    ?? PhoneWidgetStore.startedAt(
                        entryID: entry.id,
                        logicalDay: day.logicalDay)
            }
        }
        var denominator = 0
        let pool = day.entries.compactMap { entry
            -> RemainingLiveActivityTask? in
            let isPaused =
                latestPending[entry.id]?.action == "pause"
            let acted = PhoneWidgetStore.isActed(
                entryID: entry.id, logicalDay: day.logicalDay)
                && !isPaused
            if acted { return nil }
            // Entries judged out of 「すべて」 (every tag
            // switched off for it) stay out of the Live
            // Activity too, denominator included.
            if entry.isIncludedInAll == false { return nil }
            let startedAt = effectiveStartedAt(entry)
            if RemainingPoolRule.countsInDenominator(
                isTask: entry.kind == "task",
                isStarted: startedAt != nil,
                hasScheduledStart: entry.scheduledStartAt != nil) {
                denominator += 1
            }
            guard RemainingPoolRule.joinsPool(
                isTask: entry.kind == "task",
                isStarted: startedAt != nil,
                hasScheduledStart: entry.scheduledStartAt != nil)
            else { return nil }
            return RemainingLiveActivityTask(
                id: entry.id,
                title: entry.title,
                tag: entry.tags.first ?? "",
                memo: entry.memo,
                estimateMinutes: entry.estimateMinutes,
                startedAt: nil,
                scheduledStartAt: entry.scheduledStartAt,
                deadlineAt: entry.deadlineAt,
                canPostponeToTomorrow:
                    entry.canPostponeToTomorrow)
        }
        return (denominator, pool)
    }

    /// Selection from the widget snapshot, for the extension-side
    /// fallbacks (widget buttons and the Live Activity intent).
    /// Returns nil when there is no snapshot day.
    static func fromSnapshot(
        now: Date = Date()
    ) -> (selection: RemainingLiveActivitySelection, staleDate: Date?)? {
        guard let snapshot = PhoneWidgetStore.loadSnapshot(),
              let day = snapshot.day(for: now) else { return nil }
        let evaluated = evaluateSnapshot(day: day, now: now)
        let selection = select(
            pool: evaluated.pool,
            settings: PomodoroStore.loadSettings(),
            now: now,
            totalCount: evaluated.denominator)
        let dayStale = snapshot.days.first { $0.validFrom > now }?.validFrom
        let staleDate = [dayStale, selection.nextChangeAt]
            .compactMap { $0 }.min()
        return (selection, staleDate)
    }
}

/// Always-on (while enabled) Live Activity for all incomplete
/// tasks. Sites are not included. In Dynamic Island it normally
/// sits behind Pomodoro and started entries, unless remaining
/// tasks are prioritised in settings; on the Lock Screen it lists
/// the next tasks with their action buttons under them.
struct RemainingLiveActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var remainingCount: Int
        var nextTitle: String
        /// Optional so activities started by an older version decode.
        /// When absent, `displayTitles` falls back to `nextTitle`.
        var nextTitles: [String]? = nil
        /// Optional so activities started by an older version decode.
        /// Older activities have titles only and show no row buttons
        /// until the app syncs this activity again.
        var nextTasks: [RemainingLiveActivityTask]? = nil
        var nextTag: String
        var characterID: String
        var showsCharacter: Bool
        var themeSymbol: String
        var accentHex: String
        var inkHex: String
        var backgroundHex: [String]
        /// Optional so activities started by an older version decode.
        var photo: SurfacePhotoSettings? = nil
        /// Optional so activities started by an older version decode;
        /// absent means the default compact Dynamic Island display.
        var dynamicIslandDisplayRaw: String? = nil
        /// Optional so activities started by an older version decode;
        /// absent means names are shown.
        var showsTaskNames: Bool? = nil
        /// Optional so activities started by an older version decode;
        /// absent means six characters.
        var dynamicIslandNameCharacterLimit: Int? = nil
        /// Face ID lock display ("show" / "countOnly" / "hide"),
        /// following the widget setting. Optional so activities
        /// started by an older version decode; absent means show.
        var appLockDisplayRaw: String? = nil
        /// Near-task count in near mode. Optional so activities
        /// started by an older version decode; absent (with the
        /// mode below) means the top-of-list display.
        var nearCount: Int? = nil
        var selectionModeRaw: String? = nil
        /// Count pattern for the compact Dynamic Island. Optional
        /// so activities started by an older version decode;
        /// absent means the near/total form.
        var countDisplayRaw: String? = nil
        /// Left side of the compact Dynamic Island, split from
        /// the old combined choice. Optional so activities
        /// started by an older version decode; absent means the
        /// left side is derived from `dynamicIslandDisplayRaw`.
        /// This is the short-lived single-choice form, still
        /// written as an approximation; `leadingItemsRaw` below
        /// is the current combinable form.
        var leadingDisplayRaw: String? = nil
        /// Combinable left-side items ("icon" / "character" /
        /// "name"). Optional so activities started by an older
        /// version decode; absent means the left side is derived
        /// from `leadingDisplayRaw` or the combined choice.
        var leadingItemsRaw: [String]? = nil
        /// Lock Screen row count and sizes. Optional so activities
        /// started by an older version decode; absent means
        /// 3 rows and standard sizes.
        var lockRowCount: Int? = nil
        var lockTextSizeRaw: String? = nil
        var lockButtonSizeRaw: String? = nil
        var lockCharacterSizeRaw: String? = nil
        /// Compact Dynamic Island overdue color. Optional so
        /// activities started by an older version decode; absent
        /// means the light-red default.
        var overdueColorRaw: String? = nil
        /// Display content items ("name" / "time" / "tag" /
        /// "estimate" / "memo"). Optional so activities started
        /// by an older version decode; absent means name + time.
        var displayContentRaw: [String]? = nil
        /// Fixed text for the compact left side. Optional so
        /// activities started by an older version decode; absent
        /// means 未完.
        var fixedText: String? = nil
        /// Right side of the compact Dynamic Island, split from
        /// the count pattern so 固定テキスト can sit there.
        /// Optional so activities started by an older version
        /// decode; absent means the right side is derived from
        /// `countDisplayRaw` as before.
        var rightDisplayRaw: String? = nil
        var rightFixedText: String? = nil
        /// The task after the first shown one and today's finished /
        /// target counts, for the fixed-text %8 / %9 / %6 / %7
        /// values. Optional for older activities.
        var nextTaskTitle: String? = nil
        var nextTaskStartAt: Date? = nil
        var formatDoneCount: Int? = nil
        var formatTargetCount: Int? = nil
        /// 0件のとき Dynamic Island settings, as one value.
        /// Optional so activities started by an older version
        /// decode; absent means the normal settings apply at
        /// zero as well.
        var zeroDynamicIslandSettings:
            RemainingZeroDynamicIslandSettings? = nil
        /// Row buttons. Optional so activities started by an
        /// older version decode; absent means pause hidden
        /// and no extra action.
        var showsPauseButton: Bool? = nil
        var additionalActionRaw: String? = nil
        /// Tomato button on the Lock Screen. Optional so
        /// activities started by an older version decode;
        /// absent means shown, as before the setting. The
        /// expanded Dynamic Island ignores this and keeps
        /// its tomato button.
        var lockShowsTomatoButton: Bool? = nil

        var showsPause: Bool { showsPauseButton ?? false }

        var showsLockTomatoButton: Bool {
            lockShowsTomatoButton ?? true
        }

        var additionalAction: PhoneWidgetAdditionalAction {
            PhoneWidgetAdditionalAction(
                rawValue: additionalActionRaw ?? "") ?? .none
        }

        /// The list has nothing to show (including near mode
        /// with nothing near and 「出さない」). This, not the
        /// remaining total, is the 0件 state for the Dynamic
        /// Island settings below.
        var hasNoDisplayContent: Bool { displayTasks.isEmpty }

        /// The custom zero settings are in effect for the
        /// compact/minimal Dynamic Island. The Lock Screen and
        /// expanded island never use them.
        var usesZeroDynamicIslandSettings: Bool {
            hasNoDisplayContent
                && zeroDynamicIslandSettings?.mode == .custom
        }

        var effectiveLeadingItems: RemainingDynamicIslandLeadingItems {
            usesZeroDynamicIslandSettings
                ? (zeroDynamicIslandSettings?.leadingItems ?? leadingItems)
                : leadingItems
        }

        var effectiveRightDisplay: LiveActivityRightDisplay {
            usesZeroDynamicIslandSettings
                ? (zeroDynamicIslandSettings?.rightDisplay ?? rightDisplay)
                : rightDisplay
        }

        var effectiveCountPattern: RemainingCountDisplay {
            guard usesZeroDynamicIslandSettings,
                  let pattern = zeroDynamicIslandSettings?.countDisplay,
                  pattern != .none, pattern != .time
            else { return countPattern }
            return pattern
        }

        var effectiveNameCharacterLimit: Int {
            usesZeroDynamicIslandSettings
                ? min(max(zeroDynamicIslandSettings?
                    .nameCharacterLimit ?? nameCharacterLimit, 1), 10)
                : nameCharacterLimit
        }

        var effectiveFixedTextForIsland: String {
            guard usesZeroDynamicIslandSettings else {
                return effectiveFixedText
            }
            let text = zeroDynamicIslandSettings?.fixedText ?? ""
            return text.trimmingCharacters(
                in: .whitespacesAndNewlines).isEmpty ? "未完" : text
        }

        var effectiveRightFixedText: String? {
            usesZeroDynamicIslandSettings
                ? zeroDynamicIslandSettings?.rightFixedText
                : rightFixedText
        }

        var rightDisplay: LiveActivityRightDisplay {
            if let rightDisplay = LiveActivityRightDisplay(
                rawValue: rightDisplayRaw ?? "") {
                return rightDisplay
            }
            switch countDisplay {
            case .none: return .none
            case .time: return .time
            default: return .count
            }
        }

        /// Count pattern for the count display and %2. Older
        /// activities encoded 時間 / なし in the pattern itself;
        /// those fall back to the near/total form here.
        var countPattern: RemainingCountDisplay {
            countDisplay == .none || countDisplay == .time
                ? .nearAndTotal : countDisplay
        }

        var effectiveFixedText: String {
            let text = fixedText ?? ""
            return text.trimmingCharacters(
                in: .whitespacesAndNewlines).isEmpty ? "未完" : text
        }

        var displayContent: LiveActivityDisplayContent {
            displayContentRaw.map(
                LiveActivityDisplayContent.init(rawNames:))
                ?? .remainingDefault
        }

        var lockRows: Int { min(max(lockRowCount ?? 3, 1), 5) }

        var lockTextSize: RemainingLockTextSize {
            RemainingLockTextSize(rawValue: lockTextSizeRaw ?? "")
                ?? .standard
        }

        var lockButtonSize: RemainingLockButtonSize {
            RemainingLockButtonSize(rawValue: lockButtonSizeRaw ?? "")
                ?? .standard
        }

        var lockCharacterSize: RemainingLockCharacterSize {
            RemainingLockCharacterSize(
                rawValue: lockCharacterSizeRaw ?? "") ?? .standard
        }

        var overdueColor: RemainingOverdueColor {
            RemainingOverdueColor(rawValue: overdueColorRaw ?? "")
                ?? .lightRed
        }

        var selectionMode: RemainingTaskSelectionMode {
            RemainingTaskSelectionMode(rawValue: selectionModeRaw ?? "")
                ?? .first
        }

        var isNearMode: Bool { selectionMode == .near && nearCount != nil }

        var countDisplay: RemainingCountDisplay {
            if let countDisplay = RemainingCountDisplay(
                rawValue: countDisplayRaw ?? "") {
                return countDisplay
            }
            // Activities started before the count pattern existed:
            // アイコンだけ showed no count.
            return dynamicIslandDisplay == .iconOnly
                ? .none : .nearAndTotal
        }

        var leadingItems: RemainingDynamicIslandLeadingItems {
            if let leadingItemsRaw {
                return RemainingDynamicIslandLeadingItems(
                    rawNames: leadingItemsRaw)
            }
            if let leadingDisplayRaw,
               ["name", "character", "icon", "none"]
                .contains(leadingDisplayRaw) {
                return RemainingDynamicIslandLeadingItems(
                    singleChoiceRawValue: leadingDisplayRaw)
            }
            return RemainingDynamicIslandLeadingItems(
                legacy: dynamicIslandDisplay)
        }

        var appLockDisplay: AppLockWidgetDisplay {
            AppLockWidgetDisplay(rawValue: appLockDisplayRaw ?? "") ?? .show
        }

        var nameCharacterLimit: Int {
            min(max(dynamicIslandNameCharacterLimit ?? 6, 1), 10)
        }

        var dynamicIslandDisplay: RemainingDynamicIslandDisplay {
            RemainingDynamicIslandDisplay(
                rawValue: dynamicIslandDisplayRaw ?? ""
            ) ?? .nextTaskAndCount
        }

        /// Up to three upcoming tasks. Activities started by an older
        /// version only carry names; those become title-only rows
        /// with a synthetic id and therefore no buttons.
        var displayTasks: [RemainingLiveActivityTask] {
            let tasks = (nextTasks ?? []).filter { !$0.title.isEmpty }
            if !tasks.isEmpty {
                return Array(tasks.prefix(lockRows))
            }
            let titles = (nextTitles ?? []).filter { !$0.isEmpty }
            if !titles.isEmpty {
                return titles.prefix(lockRows).enumerated().map { index, title in
                    RemainingLiveActivityTask(id: "title-\(index)", title: title, tag: "")
                }
            }
            return nextTitle.isEmpty
                ? []
                : [RemainingLiveActivityTask(id: "title-0", title: nextTitle, tag: nextTag)]
        }

        var displayTitles: [String] {
            displayTasks.map(\.title)
        }
    }
}

actor RemainingLiveActivityManager {
    static let shared = RemainingLiveActivityManager()

    /// Last relevance applied, so a priority-mode change
    /// re-asserts the existing activity even when its content is
    /// unchanged, while repeated unchanged syncs stay quiet.
    private var lastAppliedRelevanceScore: Double?

    private init() {}

    static func sync(
        remainingCount: Int,
        nextTitle: String,
        nextTitles: [String] = [],
        nextTasks: [RemainingLiveActivityTask] = [],
        nextTag: String = "",
        nearCount: Int? = nil,
        selectionMode: RemainingTaskSelectionMode = .first,
        nextTask: RemainingLiveActivityTask? = nil,
        formatDoneCount: Int? = nil,
        formatTargetCount: Int? = nil,
        enabled: Bool,
        staleDate: Date? = nil,
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) {
        Task {
            await shared.syncNow(
                remainingCount: remainingCount,
                nextTitle: nextTitle,
                nextTitles: nextTitles,
                nextTasks: nextTasks,
                nextTag: nextTag,
                nearCount: nearCount,
                selectionMode: selectionMode,
                nextTask: nextTask,
                formatDoneCount: formatDoneCount,
                formatTargetCount: formatTargetCount,
                enabled: enabled,
                staleDate: staleDate,
                displayContext: displayContext
            )
        }
    }

    static func syncAndWait(
        remainingCount: Int,
        nextTitle: String,
        nextTitles: [String] = [],
        nextTasks: [RemainingLiveActivityTask] = [],
        nextTag: String = "",
        nearCount: Int? = nil,
        selectionMode: RemainingTaskSelectionMode = .first,
        nextTask: RemainingLiveActivityTask? = nil,
        formatDoneCount: Int? = nil,
        formatTargetCount: Int? = nil,
        enabled: Bool,
        staleDate: Date? = nil,
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) async {
        await shared.syncNow(
            remainingCount: remainingCount,
            nextTitle: nextTitle,
            nextTitles: nextTitles,
            nextTasks: nextTasks,
            nextTag: nextTag,
            nearCount: nearCount,
            selectionMode: selectionMode,
            nextTask: nextTask,
            formatDoneCount: formatDoneCount,
            formatTargetCount: formatTargetCount,
            enabled: enabled,
            staleDate: staleDate,
            displayContext: displayContext
        )
    }

    /// Foreground-return variant: the caller already holds
    /// `LiveActivitySyncGate` across all three Live Activity
    /// syncs, so this must not acquire it again. Priority
    /// re-assertion is deferred to the caller's single refresh
    /// after all three syncs, whether this content changed or
    /// not.
    static func syncAndWaitWhileLocked(
        remainingCount: Int,
        nextTitle: String,
        nextTitles: [String] = [],
        nextTasks: [RemainingLiveActivityTask] = [],
        nextTag: String = "",
        nearCount: Int? = nil,
        selectionMode: RemainingTaskSelectionMode = .first,
        nextTask: RemainingLiveActivityTask? = nil,
        formatDoneCount: Int? = nil,
        formatTargetCount: Int? = nil,
        enabled: Bool,
        staleDate: Date? = nil,
        displayContext: PomodoroLiveActivityDisplayContext? = nil,
        deferPriorityRefresh: Bool = false
    ) async {
        await shared.syncNowWhileLocked(
            remainingCount: remainingCount,
            nextTitle: nextTitle,
            nextTitles: nextTitles,
            nextTasks: nextTasks,
            nextTag: nextTag,
            nearCount: nearCount,
            selectionMode: selectionMode,
            nextTask: nextTask,
            formatDoneCount: formatDoneCount,
            formatTargetCount: formatTargetCount,
            enabled: enabled,
            staleDate: staleDate,
            displayContext: displayContext,
            deferPriorityRefresh: deferPriorityRefresh
        )
    }

    private func syncNow(
        remainingCount: Int,
        nextTitle: String,
        nextTitles: [String],
        nextTasks: [RemainingLiveActivityTask],
        nextTag: String,
        nearCount: Int?,
        selectionMode: RemainingTaskSelectionMode,
        nextTask: RemainingLiveActivityTask?,
        formatDoneCount: Int?,
        formatTargetCount: Int?,
        enabled: Bool,
        staleDate: Date?,
        displayContext: PomodoroLiveActivityDisplayContext?
    ) async {
        await LiveActivitySyncGate.shared.acquire()
        await syncNowWhileLocked(
            remainingCount: remainingCount,
            nextTitle: nextTitle,
            nextTitles: nextTitles,
            nextTasks: nextTasks,
            nextTag: nextTag,
            nearCount: nearCount,
            selectionMode: selectionMode,
            nextTask: nextTask,
            formatDoneCount: formatDoneCount,
            formatTargetCount: formatTargetCount,
            enabled: enabled,
            staleDate: staleDate,
            displayContext: displayContext
        )
        await LiveActivitySyncGate.shared.release()
    }

    private func syncNowWhileLocked(
        remainingCount: Int,
        nextTitle: String,
        nextTitles: [String],
        nextTasks: [RemainingLiveActivityTask],
        nextTag: String,
        nearCount: Int?,
        selectionMode: RemainingTaskSelectionMode,
        nextTask: RemainingLiveActivityTask?,
        formatDoneCount: Int?,
        formatTargetCount: Int?,
        enabled: Bool,
        staleDate: Date?,
        displayContext: PomodoroLiveActivityDisplayContext?,
        deferPriorityRefresh: Bool = false
    ) async {
        guard enabled else {
            LiveActivityDynamicIslandPriority.recordRebuildAware(
                key: "laDisabled-remaining",
                "LA無効 未完了"
                + " Activity\(Activity<RemainingLiveActivityAttributes>.activities.count)件")
            lastAppliedRelevanceScore = nil
            await LiveActivityReconciler.endAll(
                RemainingLiveActivityAttributes.self,
                diagnosticLabel: "未完了",
                deferPriorityRefresh: deferPriorityRefresh,
                onCleared: {
                    LiveActivityLastAppliedContent.remaining = nil
                })
            return
        }
        let context = displayContext ?? .fromSnapshot()
        let settings = PomodoroStore.loadSettings()
        let normalizedTasks = Array(
            nextTasks
                .filter { !$0.id.isEmpty && !$0.title.isEmpty }
                .prefix(min(max(settings.remainingLockRowCount, 1), 5))
        ).map {
            RemainingLiveActivityTask(
                id: $0.id,
                title: String($0.title.prefix(160)),
                tag: String($0.tag.prefix(60)),
                memo: $0.memo.map { String($0.prefix(160)) },
                estimateMinutes: $0.estimateMinutes,
                startedAt: $0.startedAt,
                scheduledStartAt: $0.scheduledStartAt,
                deadlineAt: $0.deadlineAt,
                canPostponeToTomorrow: $0.canPostponeToTomorrow
            )
        }
        // The shown rows are the single source for the title
        // fields. When nothing is shown, do not resurrect a
        // caller-supplied title/tag/next task: `displayTasks`
        // falls back to `nextTitle` for older activities, so
        // a stale title here would make the list look
        // non-empty and the 0件のとき Dynamic Island settings
        // would never apply.
        let normalizedTitles = normalizedTasks.map(\.title)
        let content = RemainingLiveActivityAttributes.ContentState(
            remainingCount: max(0, remainingCount),
            nextTitle: normalizedTitles.first ?? "",
            nextTitles: normalizedTitles,
            nextTasks: normalizedTasks,
            nextTag: normalizedTasks.isEmpty
                ? "" : String(nextTag.prefix(60)),
            characterID: context.characterID,
            showsCharacter: context.showsCharacter,
            themeSymbol: context.themeSymbol,
            accentHex: context.accentHex,
            inkHex: context.inkHex,
            backgroundHex: context.backgroundHex,
            photo: context.photo,
            dynamicIslandDisplayRaw: settings.legacyRemainingDynamicIslandDisplay.rawValue,
            showsTaskNames: settings.liveActivityShowsTaskNames
                && AppLockStore.surfaceConfig().effectiveWidgetDisplay == .show,
            dynamicIslandNameCharacterLimit:
                settings.remainingNameCharacterLimit,
            appLockDisplayRaw: AppLockStore.surfaceConfig()
                .effectiveWidgetDisplay.rawValue,
            nearCount: selectionMode == .near
                ? max(0, nearCount ?? 0) : nil,
            selectionModeRaw: selectionMode.rawValue,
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
            nextTaskTitle: normalizedTasks.isEmpty
                ? nil : nextTask.map { String($0.title.prefix(160)) },
            nextTaskStartAt: normalizedTasks.isEmpty
                ? nil : nextTask?.scheduledStartAt,
            formatDoneCount: formatDoneCount
                ?? PhoneWidgetStore.todayFormatCounts()?.done,
            formatTargetCount: formatTargetCount
                ?? PhoneWidgetStore.todayFormatCounts()?.target,
            zeroDynamicIslandSettings:
                settings.remainingZeroDynamicIsland,
            showsPauseButton:
                settings.remainingLiveActivityShowsPause,
            additionalActionRaw: settings
                .remainingLiveActivityAdditionalAction.rawValue,
            lockShowsTomatoButton:
                settings.remainingLockShowsTomatoButton
        )
        let relevanceScore = LiveActivityDynamicIslandPriority
            .remainingScore(mode: settings.dynamicIslandPriorityMode)
        let outcome = await LiveActivityReconciler.reconcile(
            diagnosticLabel: "未完了",
            attributes: RemainingLiveActivityAttributes(),
            content: content,
            staleDate: staleDate,
            relevanceScore: relevanceScore,
            lastAppliedRelevanceScore: lastAppliedRelevanceScore,
            diagnosticDetail: LiveActivityDynamicIslandPriority
                .remainingCompactSummary(content),
            deferPriorityRefresh: deferPriorityRefresh,
            recordApplied: { _ in
                LiveActivityLastAppliedContent.remaining =
                    .init(state: content, staleDate: staleDate,
                          relevanceScore: relevanceScore)
            },
            onCleared: {
                LiveActivityLastAppliedContent.remaining = nil
            })
        switch outcome {
        case .updated, .started:
            lastAppliedRelevanceScore = relevanceScore
        case .notAuthorized, .startFailed:
            // Reattached on the next app launch/foreground/
            // notification tap sync if starting is rejected here.
            lastAppliedRelevanceScore = nil
        case .unchanged:
            lastAppliedRelevanceScore = relevanceScore
        }
    }

}

/// Buttons on each task row of the remaining-task Live Activity:
/// start (or pause when already started), done (paw) and
/// skip today (footprints). Like the started-entry intent, iOS runs
/// this in the app process, where the existing handler applies the
/// task operation, awards points and re-syncs both the started-entry
/// and remaining-task activities, so the rows and count update in
/// place. The extension copy queues the same widget action and
/// optimistically re-syncs from the snapshot as a fallback.
struct RemainingTaskLiveActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "未完了のサイト／タスクを操作"
    static var isDiscoverable = false

    @Parameter(title: "項目")
    var entryID: String

    @Parameter(title: "操作")
    var action: String

    init() {
        entryID = ""
        action = "done"
    }

    init(entryID: String, action: String) {
        self.entryID = entryID
        self.action = action
    }

    func perform() async throws -> some IntentResult {
        // Face ID lock: actions are allowed only while titles show.
        guard AppLockStore.surfaceConfig().allowsWidgetActions else {
            return .result()
        }
        // Sites cannot be paused (no button is shown for them;
        // this guards a stale activity still offering one).
        guard !((action == "pause" || action == "tomorrow")
                && PhoneWidgetStore.isSiteEntry(entryID: entryID)) else {
            return .result()
        }
        #if MAIN_APP
        await StartedEntryLiveActivityActionHandler.handle(
            entryID: entryID,
            action: action == "done" ? "complete" : action
        )
        #else
        let now = Date()
        let snapshot = PhoneWidgetStore.loadSnapshot()
        let day = snapshot?.day(for: now)
        PhoneWidgetStore.enqueueActionWithFeedback(
            entryID: entryID, action: action, at: now)
        if action == "start" {
            if let entry = day?.entries.first(where: { $0.id == entryID }) {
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
        #endif
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
#endif
