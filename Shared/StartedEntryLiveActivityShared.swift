#if os(iOS)
import ActivityKit
import AppIntents
import Foundation
import WidgetKit

/// One started site/task shown as its own Live Activity. Several
/// entries can be started at once; each gets a separate activity so
/// its title, elapsed time and buttons stay attached to that entry.
/// Dynamic Island prominence follows
/// `LiveActivityDynamicIslandPriority`: the newest started entry
/// leads its kind, behind an active Pomodoro unless started
/// entries are prioritised in settings.
struct StartedEntryLiveActivityAttributes: ActivityAttributes {
    /// "site-<uuid>" or "task-<uuid>".
    var entryID: String
    /// "site" or "task".
    var kind: String

    struct ContentState: Codable, Hashable {
        var title: String
        var memo: String
        var tag: String
        var startedAt: Date
        var estimateMinutes: Int?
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
        /// Common display settings shared with remaining tasks.
        /// Optional so activities started by an older version
        /// decode; absent means the old combined choice decides
        /// the left/right sides and sizes stay standard.
        var leadingItemsRaw: [String]? = nil
        var rightDisplayRaw: String? = nil
        var overdueColorRaw: String? = nil
        var lockRowCount: Int? = nil
        var lockTextSizeRaw: String? = nil
        var lockButtonSizeRaw: String? = nil
        var lockCharacterSizeRaw: String? = nil
        /// How many entries are started in total, for the count
        /// right side. Optional; absent means one.
        var startedCount: Int? = nil

        var leadingItems: RemainingDynamicIslandLeadingItems {
            if let leadingItemsRaw {
                return RemainingDynamicIslandLeadingItems(
                    rawNames: leadingItemsRaw)
            }
            switch dynamicIslandDisplay {
            case .titleAndTime: return [.name]
            case .timeOnly: return []
            case .characterAndTime: return [.character]
            case .iconOnly: return [.icon]
            }
        }

        var rightDisplay: LiveActivityRightDisplay {
            if let right = LiveActivityRightDisplay(
                rawValue: rightDisplayRaw ?? "") {
                return right
            }
            return dynamicIslandDisplay == .iconOnly ? .none : .time
        }

        var overdueColor: RemainingOverdueColor {
            RemainingOverdueColor(rawValue: overdueColorRaw ?? "")
                ?? .none
        }

        /// Past the estimate end, when an estimate is set.
        var isOverdue: Bool {
            estimateEndsAt.map { $0 <= Date() } ?? false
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

        var appLockDisplay: AppLockWidgetDisplay {
            AppLockWidgetDisplay(rawValue: appLockDisplayRaw ?? "") ?? .show
        }

        var nameCharacterLimit: Int {
            min(max(dynamicIslandNameCharacterLimit ?? 6, 1), 10)
        }

        var dynamicIslandDisplay: StartedEntryDynamicIslandDisplay {
            StartedEntryDynamicIslandDisplay(
                rawValue: dynamicIslandDisplayRaw ?? ""
            ) ?? .characterAndTime
        }

        var estimateEndsAt: Date? {
            guard let estimateMinutes, estimateMinutes > 0 else { return nil }
            return startedAt.addingTimeInterval(TimeInterval(estimateMinutes * 60))
        }
    }
}

struct StartedEntryLiveActivityItem: Equatable, Identifiable {
    var entryID: String
    var kind: String
    var title: String
    var memo: String = ""
    var tag: String = ""
    var startedAt: Date
    var estimateMinutes: Int?

    var id: String { entryID }
}

/// Buttons in a started entry's Live Activity. The intent is compiled
/// into both the app and widget extension (as Live Activity intents
/// require), but iOS runs it in the app process. `MAIN_APP` is only
/// defined for the app target, where the handler applies the existing
/// site/task processing; the extension copy is a fallback that queues
/// the same widget action the app already knows how to apply.
struct StartedEntryLiveActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "開始中の項目を操作"
    static var isDiscoverable = false

    @Parameter(title: "項目")
    var entryID: String

    @Parameter(title: "操作")
    var action: String

    init() {
        entryID = ""
        action = "complete"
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
            action: action
        )
        #else
        let logicalDay = PhoneWidgetStore.loadSnapshot()?.day(for: Date())?.logicalDay
            ?? Calendar.current.startOfDay(for: Date())
        PhoneWidgetStore.enqueueAction(
            PhoneWidgetAction(
                id: UUID(),
                entryID: entryID,
                action: action == "complete" ? "done" : action,
                logicalDay: logicalDay,
                createdAt: Date()
            )
        )
        await StartedEntryLiveActivityManager.shared.end(entryID: entryID)
        #endif
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// Reconciles started-entry Live Activities with the entries that are
/// actually started. Elapsed/remaining time is rendered by iOS from
/// `startedAt`/`estimateEndsAt`; updates only happen when an entry
/// starts, finishes, or its displayed content changes.
actor StartedEntryLiveActivityManager {
    static let shared = StartedEntryLiveActivityManager()

    /// Last relevance applied per entry, so a priority-mode change
    /// re-asserts existing activities even when their content is
    /// unchanged, while repeated unchanged syncs stay quiet.
    private var lastAppliedRelevanceByEntryID: [String: Double] = [:]

    private init() {}

    static func sync(
        items: [StartedEntryLiveActivityItem],
        enabled: Bool,
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) {
        Task {
            await shared.syncNow(
                items: items,
                enabled: enabled,
                displayContext: displayContext
            )
        }
    }

    /// Starts or updates one activity without ending the others. Used
    /// when a widget starts an entry before the app has reconciled the
    /// full started list.
    static func upsert(
        item: StartedEntryLiveActivityItem,
        enabled: Bool,
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) {
        Task {
            await shared.upsertNow(
                item: item,
                enabled: enabled,
                displayContext: displayContext
            )
        }
    }

    static func syncAndWait(
        items: [StartedEntryLiveActivityItem],
        enabled: Bool,
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) async {
        await shared.syncNow(items: items, enabled: enabled, displayContext: displayContext)
    }

    static func upsertAndWait(
        item: StartedEntryLiveActivityItem,
        enabled: Bool,
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) async {
        await shared.upsertNow(item: item, enabled: enabled, displayContext: displayContext)
    }

    func end(entryID: String) async {
        await LiveActivitySyncGate.shared.acquire()
        await endWhileLocked(entryID: entryID)
        await LiveActivitySyncGate.shared.release()
    }

    private func endWhileLocked(entryID: String) async {
        let matching = Activity<StartedEntryLiveActivityAttributes>.activities
            .filter { $0.attributes.entryID == entryID }
        for activity in matching {
            await activity.end(
                ActivityContent(state: activity.content.state, staleDate: nil),
                dismissalPolicy: .immediate
            )
        }
        lastAppliedRelevanceByEntryID[entryID] = nil
        LiveActivityLastAppliedContent.startedByEntryID[entryID] = nil
        if !matching.isEmpty {
            await LiveActivityDynamicIslandPriority.refreshAllWhileLocked()
        }
    }

    private func syncNow(
        items: [StartedEntryLiveActivityItem],
        enabled: Bool,
        displayContext: PomodoroLiveActivityDisplayContext?
    ) async {
        await LiveActivitySyncGate.shared.acquire()
        await syncNowWhileLocked(
            items: items,
            enabled: enabled,
            displayContext: displayContext
        )
        await LiveActivitySyncGate.shared.release()
    }

    private func syncNowWhileLocked(
        items: [StartedEntryLiveActivityItem],
        enabled: Bool,
        displayContext: PomodoroLiveActivityDisplayContext?
    ) async {
        let activities = Activity<StartedEntryLiveActivityAttributes>.activities
        guard enabled else {
            for activity in activities {
                await activity.end(
                    ActivityContent(state: activity.content.state, staleDate: nil),
                    dismissalPolicy: .immediate
                )
            }
            lastAppliedRelevanceByEntryID = [:]
            LiveActivityLastAppliedContent.startedByEntryID = [:]
            if !activities.isEmpty {
                await LiveActivityDynamicIslandPriority.refreshAllWhileLocked()
            }
            return
        }

        var changed = false
        let wantedIDs = Set(items.map(\.entryID))
        for activity in activities where !wantedIDs.contains(activity.attributes.entryID) {
            await activity.end(
                ActivityContent(state: activity.content.state, staleDate: nil),
                dismissalPolicy: .immediate
            )
            lastAppliedRelevanceByEntryID[activity.attributes.entryID] = nil
            changed = true
        }
        // Newest first, so the most recently started entry leads
        // this kind in Dynamic Island.
        let ordered = items.sorted {
            if $0.startedAt != $1.startedAt {
                return $0.startedAt > $1.startedAt
            }
            return $0.entryID < $1.entryID
        }
        let mode = PomodoroStore.loadSettings().dynamicIslandPriorityMode
        for (rank, item) in ordered.enumerated() {
            let itemChanged = await upsertWhileLocked(
                item: item,
                enabled: true,
                displayContext: displayContext,
                relevanceScore: LiveActivityDynamicIslandPriority
                    .startedScore(mode: mode, rank: rank),
                startedCount: ordered.count
            )
            changed = changed || itemChanged
        }
        if changed {
            await LiveActivityDynamicIslandPriority.refreshAllWhileLocked()
        }
    }

    private func upsertNow(
        item: StartedEntryLiveActivityItem,
        enabled: Bool,
        displayContext: PomodoroLiveActivityDisplayContext?
    ) async {
        await LiveActivitySyncGate.shared.acquire()
        // Rank against the entries already shown, so a widget
        // start lands in the right place before the app reconciles
        // the full started list.
        let mode = PomodoroStore.loadSettings().dynamicIslandPriorityMode
        let others = Activity<StartedEntryLiveActivityAttributes>.activities
            .filter { $0.attributes.entryID != item.entryID }
        let rank = others.filter {
            $0.content.state.startedAt > item.startedAt
                || ($0.content.state.startedAt == item.startedAt
                    && $0.attributes.entryID < item.entryID)
        }.count
        let changed = await upsertWhileLocked(
            item: item,
            enabled: enabled,
            displayContext: displayContext,
            relevanceScore: LiveActivityDynamicIslandPriority
                .startedScore(mode: mode, rank: rank),
            startedCount: others.count + 1
        )
        if changed {
            await LiveActivityDynamicIslandPriority.refreshAllWhileLocked()
        }
        await LiveActivitySyncGate.shared.release()
    }

    /// Returns whether an activity was created, updated or ended.
    private func upsertWhileLocked(
        item: StartedEntryLiveActivityItem,
        enabled: Bool,
        displayContext: PomodoroLiveActivityDisplayContext?,
        relevanceScore: Double,
        startedCount: Int = 1
    ) async -> Bool {
        guard enabled else {
            let existed = Activity<StartedEntryLiveActivityAttributes>.activities
                .contains { $0.attributes.entryID == item.entryID }
            await endWhileLocked(entryID: item.entryID)
            return existed
        }
        let context = displayContext ?? .fromSnapshot()
        let settings = PomodoroStore.loadSettings()
        let content = StartedEntryLiveActivityAttributes.ContentState(
            title: String(item.title.prefix(160)),
            memo: String(item.memo.prefix(160)),
            tag: String(item.tag.prefix(60)),
            startedAt: item.startedAt,
            estimateMinutes: item.estimateMinutes,
            characterID: context.characterID,
            showsCharacter: context.showsCharacter,
            themeSymbol: context.themeSymbol,
            accentHex: context.accentHex,
            inkHex: context.inkHex,
            backgroundHex: context.backgroundHex,
            photo: context.photo,
            dynamicIslandDisplayRaw: settings
                .legacyStartedEntryDynamicIslandDisplay.rawValue,
            showsTaskNames: settings.liveActivityShowsTaskNames
                && AppLockStore.surfaceConfig().effectiveWidgetDisplay == .show,
            dynamicIslandNameCharacterLimit:
                settings.startedEntryNameCharacterLimit,
            appLockDisplayRaw: AppLockStore.surfaceConfig()
                .effectiveWidgetDisplay.rawValue,
            leadingItemsRaw: settings.startedLeadingItems.rawNames,
            rightDisplayRaw: settings.startedRightDisplay.rawValue,
            overdueColorRaw: settings.startedOverdueColor.rawValue,
            lockRowCount: settings.startedLockRowCount,
            lockTextSizeRaw: settings.startedLockTextSize.rawValue,
            lockButtonSizeRaw: settings.startedLockButtonSize.rawValue,
            lockCharacterSizeRaw:
                settings.startedLockCharacterSize.rawValue,
            startedCount: max(1, startedCount)
        )
        let activityContent = ActivityContent(
            state: content,
            staleDate: content.estimateEndsAt,
            relevanceScore: relevanceScore
        )
        let existing = Activity<StartedEntryLiveActivityAttributes>.activities
            .filter { $0.attributes.entryID == item.entryID }
        if let activity = existing.first {
            for duplicate in existing.dropFirst() {
                await duplicate.end(
                    ActivityContent(state: duplicate.content.state, staleDate: nil),
                    dismissalPolicy: .immediate
                )
            }
            guard activity.content.state != content
                    || lastAppliedRelevanceByEntryID[item.entryID]
                        != relevanceScore else {
                return false
            }
            await activity.update(activityContent)
            LiveActivityLastAppliedContent
                .startedByEntryID[item.entryID] = content
            lastAppliedRelevanceByEntryID[item.entryID] = relevanceScore
            return true
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            return false
        }
        do {
            _ = try Activity.request(
                attributes: StartedEntryLiveActivityAttributes(
                    entryID: item.entryID,
                    kind: item.kind
                ),
                content: activityContent,
                pushType: nil
            )
            LiveActivityLastAppliedContent
                .startedByEntryID[item.entryID] = content
            lastAppliedRelevanceByEntryID[item.entryID] = relevanceScore
            return true
        } catch {
            // Starting from a widget extension may be rejected. The
            // app reconciles on launch/foreground and starts it then.
            lastAppliedRelevanceByEntryID[item.entryID] = nil
            return false
        }
    }
}
#endif
