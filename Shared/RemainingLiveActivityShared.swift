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
}

/// Always-on (while enabled) Live Activity for all incomplete
/// tasks. Sites are not included. In Dynamic Island it normally
/// sits behind Pomodoro and started entries, unless remaining
/// tasks are prioritised in settings; on the Lock Screen it lists
/// the next three tasks with their action buttons under them.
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
        /// Face ID lock display ("show" / "countOnly" / "hide"),
        /// following the widget setting. Optional so activities
        /// started by an older version decode; absent means show.
        var appLockDisplayRaw: String? = nil

        var appLockDisplay: AppLockWidgetDisplay {
            AppLockWidgetDisplay(rawValue: appLockDisplayRaw ?? "") ?? .show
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
                return Array(tasks.prefix(3))
            }
            let titles = (nextTitles ?? []).filter { !$0.isEmpty }
            if !titles.isEmpty {
                return titles.prefix(3).enumerated().map { index, title in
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
            if !activities.isEmpty {
                await LiveActivityDynamicIslandPriority.refreshAllWhileLocked()
            }
            return
        }
        let context = displayContext ?? .fromSnapshot()
        let normalizedTasks = Array(
            nextTasks
                .filter { !$0.id.isEmpty && !$0.title.isEmpty }
                .prefix(3)
        ).map {
            RemainingLiveActivityTask(
                id: $0.id,
                title: String($0.title.prefix(160)),
                tag: String($0.tag.prefix(60)),
                startedAt: $0.startedAt
            )
        }
        let normalizedTitles = normalizedTasks.isEmpty
            ? Array(
                (nextTitles.isEmpty ? [nextTitle] : nextTitles)
                    .filter { !$0.isEmpty }
                    .prefix(3)
            ).map { String($0.prefix(160)) }
            : normalizedTasks.map(\.title)
        let settings = PomodoroStore.loadSettings()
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
            dynamicIslandDisplayRaw: settings.remainingDynamicIslandDisplay.rawValue,
            showsTaskNames: settings.liveActivityShowsTaskNames
                && AppLockStore.surfaceConfig().effectiveWidgetDisplay == .show,
            appLockDisplayRaw: AppLockStore.surfaceConfig()
                .effectiveWidgetDisplay.rawValue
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
                    enabled: PomodoroStore.loadSettings().startedEntryLiveActivityEnabled
                )
            }
        } else if action == "done" || action == "skip" || action == "pause" {
            await StartedEntryLiveActivityManager.shared.end(entryID: entryID)
        }
        if let snapshot, let day {
            let pausedTaskIDs = Set(PhoneWidgetStore.loadPendingActions()
                .filter { $0.action == "pause" && $0.entryID.hasPrefix("task-") }
                .map(\.entryID))
            let orderedRemaining = day.entries.filter {
                $0.kind == "task"
                    && (!PhoneWidgetStore.isActed(entryID: $0.id, logicalDay: day.logicalDay)
                        || pausedTaskIDs.contains($0.id))
            }
            await RemainingLiveActivityManager.syncAndWait(
                remainingCount: orderedRemaining.count,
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
                    .showsRemainingLiveActivity(remainingCount: orderedRemaining.count),
                staleDate: snapshot.days.first { $0.validFrom > now }?.validFrom
            )
        }
        #endif
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
#endif
