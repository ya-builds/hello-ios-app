#if os(iOS)
import ActivityKit
import AppIntents
import Foundation
import WidgetKit

/// One upcoming task shown in the remaining-task Live Activity.
/// The id is the same "task-<occurrenceUUID>" used by the widget
/// snapshot, so row buttons can apply to the exact occurrence.
struct RemainingLiveActivityTask: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var tag: String
    var startedAt: Date? = nil
    /// Scheduled start moment for this occurrence, when a start
    /// time is set. Optional so activities started by an older
    /// version decode; absent means no start time is shown.
    var scheduledStartAt: Date? = nil
    /// Deadline moment for this occurrence, when a deadline is
    /// set. Optional for the same reason.
    var deadlineAt: Date? = nil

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

/// The result of choosing which incomplete tasks the remaining
/// Live Activity shows. `totalCount` is every incomplete task
/// that is not started (started ones have their own activity);
/// `nearCount` is only set in near mode.
struct RemainingLiveActivitySelection {
    var displayTasks: [RemainingLiveActivityTask]
    var totalCount: Int
    var nearCount: Int?
    var mode: RemainingTaskSelectionMode
    /// Earliest future moment at which the selection or an
    /// overdue badge could change (a task entering the near
    /// range, or a start/deadline passing). Used as the
    /// activity stale date; nothing polls for it.
    var nextChangeAt: Date?

    var nextTitle: String { displayTasks.first?.title ?? "" }
    var nextTitles: [String] { displayTasks.map(\.title) }
    var nextTag: String { displayTasks.first?.tag ?? "" }

    /// Chooses from the pool of incomplete, not-yet-started tasks
    /// in list order. Started tasks are filtered out here as well
    /// so no caller can accidentally include them.
    static func select(
        pool: [RemainingLiveActivityTask],
        settings: PomodoroSettings,
        now: Date = Date()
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
        guard settings.remainingTaskSelectionMode == .near else {
            return RemainingLiveActivitySelection(
                displayTasks: Array(pool.prefix(min(max(settings.remainingLockRowCount, 1), 5))),
                totalCount: pool.count,
                nearCount: nil,
                mode: .first,
                nextChangeAt: nextChangeAt)
        }
        let horizon = now.addingTimeInterval(range)
        let near = pool.enumerated().filter { _, task in
            [task.scheduledStartAt, task.deadlineAt]
                .compactMap { $0 }
                .contains { $0 <= horizon }
        }
        let priorityIsStart =
            settings.remainingNearPriority == .startTime
        func priorityTime(_ task: RemainingLiveActivityTask) -> Date? {
            priorityIsStart ? task.scheduledStartAt : task.deadlineAt
        }
        func otherTime(_ task: RemainingLiveActivityTask) -> Date? {
            priorityIsStart ? task.deadlineAt : task.scheduledStartAt
        }
        let orderedNear = near.sorted { lhs, rhs in
            switch (priorityTime(lhs.element), priorityTime(rhs.element)) {
            case let (left?, right?):
                if left != right { return left < right }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                let left = otherTime(lhs.element) ?? .distantFuture
                let right = otherTime(rhs.element) ?? .distantFuture
                if left != right { return left < right }
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
        let displayTasks: [RemainingLiveActivityTask]
        if !orderedNear.isEmpty {
            // Near tasks come first, then the remaining rows are
            // filled from the rest of the pool so the chosen row
            // count (for example 3) actually shows that many
            // tasks when enough incomplete tasks exist.
            let rowCount = min(max(settings.remainingLockRowCount, 1), 5)
            let nearIDs = Set(orderedNear.map(\.id))
            let fillers = pool.filter { !nearIDs.contains($0.id) }
            displayTasks = Array((orderedNear + fillers).prefix(rowCount))
        } else if settings.remainingNearFallbackToFirst {
            displayTasks = Array(pool.prefix(min(max(settings.remainingLockRowCount, 1), 5)))
        } else {
            displayTasks = []
        }
        return RemainingLiveActivitySelection(
            displayTasks: displayTasks,
            totalCount: pool.count,
            nearCount: orderedNear.count,
            mode: .near,
            nextChangeAt: nextChangeAt)
    }

    /// Selection from the widget snapshot, for the extension-side
    /// fallbacks (widget buttons and the Live Activity intent).
    /// Acted-on tasks drop out, except a pending pause, which
    /// becomes an incomplete task again once the app applies it;
    /// started tasks drop out because they have their own
    /// activity. Returns nil when there is no snapshot day.
    static func fromSnapshot(
        now: Date = Date()
    ) -> (selection: RemainingLiveActivitySelection, staleDate: Date?)? {
        guard let snapshot = PhoneWidgetStore.loadSnapshot(),
              let day = snapshot.day(for: now) else { return nil }
        let pausedTaskIDs = Set(PhoneWidgetStore.loadPendingActions()
            .filter { $0.action == "pause" && $0.entryID.hasPrefix("task-") }
            .map(\.entryID))
        let pool = day.entries.compactMap { entry
            -> RemainingLiveActivityTask? in
            guard entry.kind == "task" else { return nil }
            let isPaused = pausedTaskIDs.contains(entry.id)
            guard !PhoneWidgetStore.isActed(
                entryID: entry.id, logicalDay: day.logicalDay)
                || isPaused else { return nil }
            let startedAt = isPaused ? nil
                : entry.startedAt
                    ?? PhoneWidgetStore.startedAt(
                        entryID: entry.id, logicalDay: day.logicalDay)
            guard startedAt == nil else { return nil }
            return RemainingLiveActivityTask(
                id: entry.id,
                title: entry.title,
                tag: entry.tags.first ?? "",
                startedAt: nil,
                scheduledStartAt: entry.scheduledStartAt,
                deadlineAt: entry.deadlineAt)
        }
        let selection = select(
            pool: pool,
            settings: PomodoroStore.loadSettings(),
            now: now)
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
            enabled: enabled,
            staleDate: staleDate,
            displayContext: displayContext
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
        enabled: Bool,
        staleDate: Date?,
        displayContext: PomodoroLiveActivityDisplayContext?
    ) async {
        let activities = Activity<RemainingLiveActivityAttributes>.activities
        guard enabled else {
            for activity in activities {
                await activity.end(
                    ActivityContent(state: activity.content.state, staleDate: nil),
                    dismissalPolicy: .immediate
                )
            }
            lastAppliedRelevanceScore = nil
            LiveActivityLastAppliedContent.remaining = nil
            if !activities.isEmpty {
                await LiveActivityDynamicIslandPriority.refreshAllWhileLocked()
            }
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
                startedAt: $0.startedAt,
                scheduledStartAt: $0.scheduledStartAt,
                deadlineAt: $0.deadlineAt
            )
        }
        let normalizedTitles = normalizedTasks.isEmpty
            ? Array(
                (nextTitles.isEmpty ? [nextTitle] : nextTitles)
                    .filter { !$0.isEmpty }
                    .prefix(min(max(settings.remainingLockRowCount, 1), 5))
            ).map { String($0.prefix(160)) }
            : normalizedTasks.map(\.title)
        let content = RemainingLiveActivityAttributes.ContentState(
            remainingCount: max(0, remainingCount),
            nextTitle: normalizedTitles.first ?? String(nextTitle.prefix(160)),
            nextTitles: normalizedTitles,
            nextTasks: normalizedTasks,
            nextTag: String(nextTag.prefix(60)),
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
            countDisplayRaw: settings.remainingCountDisplay.rawValue,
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
            overdueColorRaw: settings.remainingOverdueColor.rawValue
        )
        let relevanceScore = LiveActivityDynamicIslandPriority
            .remainingScore(mode: settings.dynamicIslandPriorityMode)
        let activityContent = ActivityContent(
            state: content,
            staleDate: staleDate,
            relevanceScore: relevanceScore
        )
        if let activity = activities.first {
            for duplicate in activities.dropFirst() {
                await duplicate.end(
                    ActivityContent(state: duplicate.content.state, staleDate: nil),
                    dismissalPolicy: .immediate
                )
            }
            guard activity.content.state != content
                    || lastAppliedRelevanceScore != relevanceScore else {
                return
            }
            await activity.update(activityContent)
            LiveActivityLastAppliedContent.remaining = content
            lastAppliedRelevanceScore = relevanceScore
            await LiveActivityDynamicIslandPriority.refreshAllWhileLocked()
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            lastAppliedRelevanceScore = nil
            await LiveActivityDynamicIslandPriority.refreshAllWhileLocked()
            return
        }
        do {
            _ = try Activity.request(
                attributes: RemainingLiveActivityAttributes(),
                content: activityContent,
                pushType: nil
            )
            LiveActivityLastAppliedContent.remaining = content
            lastAppliedRelevanceScore = relevanceScore
        } catch {
            // Reattached on the next app launch/foreground/notification
            // tap sync if starting is rejected here.
            lastAppliedRelevanceScore = nil
        }
        await LiveActivityDynamicIslandPriority.refreshAllWhileLocked()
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
    static var title: LocalizedStringResource = "未完了タスクを操作"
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
        #if MAIN_APP
        await StartedEntryLiveActivityActionHandler.handle(
            entryID: entryID,
            action: action == "done" ? "complete" : action
        )
        #else
        let now = Date()
        let snapshot = PhoneWidgetStore.loadSnapshot()
        let day = snapshot?.day(for: now)
        let logicalDay = day?.logicalDay ?? Calendar.current.startOfDay(for: now)
        PhoneWidgetStore.enqueueAction(
            PhoneWidgetAction(
                id: UUID(),
                entryID: entryID,
                action: action,
                logicalDay: logicalDay,
                createdAt: now
            )
        )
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
                        estimateMinutes: entry.estimateMinutes
                    ),
                    enabled: PomodoroStore.loadSettings().effectiveStartedEntryLiveActivityEnabled
                )
            }
        } else if action == "done" || action == "skip" || action == "pause" {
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
                enabled: PomodoroStore.loadSettings()
                    .showsRemainingLiveActivity(
                        remainingCount: selection.totalCount),
                staleDate: staleDate
            )
        }
        #endif
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
#endif
