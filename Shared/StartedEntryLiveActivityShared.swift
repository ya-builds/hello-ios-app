#if os(iOS)
import ActivityKit
import AppIntents
import Foundation
import WidgetKit

/// Started sites/tasks shown as one Live Activity. Several
/// entries can be started at once; the activity shows one of
/// them large and a "1/3 ›" button cycles through them in list
/// order. The chosen entry stays chosen while it is started.
/// Dynamic Island prominence follows
/// `LiveActivityDynamicIslandPriority`.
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
        /// Every started entry, in list order, for the cycle
        /// button. Optional so activities started by an older
        /// version decode; absent means the single entry above.
        var items: [StartedEntryLiveActivityItem]? = nil
        var selectedEntryID: String? = nil
        /// Shared count denominator (incomplete tasks, started
        /// entries and start-timed waiting sites). Optional;
        /// absent means the started count.
        var totalCount: Int? = nil
        var countDisplayRaw: String? = nil
        var displayContentRaw: [String]? = nil
        /// Fixed text for the compact left side. Optional so
        /// activities started by an older version decode; absent
        /// means 開始 with the character on.
        var fixedText: String? = nil
        var fixedTextShowsCharacter: Bool? = nil
        /// Fixed text for the compact right side, shown when
        /// `rightDisplayRaw` is 固定テキスト. Optional so
        /// activities started by an older version decode; absent
        /// means empty (nothing on the right).
        var rightFixedText: String? = nil
        /// Today's finished / target counts for the fixed-text
        /// %6 / %7 values. Optional for older activities.
        var formatDoneCount: Int? = nil
        var formatTargetCount: Int? = nil

        var effectiveFixedText: String {
            let text = fixedText ?? ""
            return text.trimmingCharacters(
                in: .whitespacesAndNewlines).isEmpty ? "開始" : text
        }

        var showsFixedTextCharacter: Bool {
            fixedTextShowsCharacter ?? true
        }

        var displayContent: LiveActivityDisplayContent {
            displayContentRaw.map(
                LiveActivityDisplayContent.init(rawNames:))
                ?? .startedDefault(lockRowCount: lockRows)
        }

        var countDisplay: RemainingCountDisplay {
            RemainingCountDisplay(rawValue: countDisplayRaw ?? "")
                ?? .nearAndTotal
        }

        var allItems: [StartedEntryLiveActivityItem] {
            if let items, !items.isEmpty { return items }
            return [StartedEntryLiveActivityItem(
                entryID: selectedEntryID ?? "",
                kind: "task", title: title, memo: memo, tag: tag,
                startedAt: startedAt, estimateMinutes: estimateMinutes)]
        }

        var selectedIndex: Int {
            guard let selectedEntryID,
                  let index = allItems.firstIndex(
                    where: { $0.entryID == selectedEntryID })
            else { return 0 }
            return index
        }

        var selectedItem: StartedEntryLiveActivityItem {
            allItems[min(selectedIndex, allItems.count - 1)]
        }

        var switchText: String? {
            guard allItems.count > 1 else { return nil }
            return "\(selectedIndex + 1)/\(allItems.count) ›"
        }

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

struct StartedEntryLiveActivityItem: Codable, Hashable, Equatable, Identifiable {
    var entryID: String
    var kind: String
    var title: String
    var memo: String = ""
    var tag: String = ""
    var startedAt: Date
    var estimateMinutes: Int?
    /// Deadline / scheduled start, for the fixed-text %4 / %9
    /// values. Optional so activities started by an older
    /// version decode.
    var deadlineAt: Date? = nil
    var scheduledStartAt: Date? = nil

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
        PhoneWidgetStore.enqueueAction(
            PhoneWidgetAction(
                id: UUID(),
                entryID: entryID,
                action: action == "complete" ? "done" : action,
                createdAt: Date()
            )
        )
        await StartedEntryLiveActivityManager.shared.end(entryID: entryID)
        #endif
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// The started entry chosen with the cycle button, kept in the
/// App Group so the app, widget extension and Live Activity
/// intent all agree. It is not a user setting: it is not reset
/// or backed up, and it clears when nothing is started.
enum StartedEntrySelectionStore {
    private static let key = "startedLiveActivity.selectedEntryID.v1"

    private static var defaults: UserDefaults {
        PhoneWidgetAppGroup.defaults ?? .standard
    }

    static var selectedEntryID: String? {
        get { defaults.string(forKey: key) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
    }
}

/// The "1/3 ›" button on the started-entry Live Activity:
/// moves to the next started entry in list order, wrapping
/// around. Runs in the app process like the other buttons.
struct StartedEntryCycleLiveActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "開始中の表示を切り替える"
    static var isDiscoverable = false

    init() {}

    func perform() async throws -> some IntentResult {
        guard AppLockStore.surfaceConfig().allowsWidgetActions else {
            return .result()
        }
        await StartedEntryLiveActivityManager.shared.cycle()
        return .result()
    }
}

/// Reconciles started-entry Live Activities with the entries that are
/// actually started. Elapsed/remaining time is rendered by iOS from
/// `startedAt`/`estimateEndsAt`; updates only happen when an entry
/// starts, finishes, or its displayed content changes.
actor StartedEntryLiveActivityManager {
    static let shared = StartedEntryLiveActivityManager()

    private var lastAppliedRelevanceScore: Double?

    private init() {}

    static func sync(
        items: [StartedEntryLiveActivityItem],
        totalCount: Int? = nil,
        formatDoneCount: Int? = nil,
        formatTargetCount: Int? = nil,
        enabled: Bool,
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) {
        Task {
            await shared.syncNow(
                items: items, totalCount: totalCount,
                formatDoneCount: formatDoneCount,
                formatTargetCount: formatTargetCount,
                enabled: enabled, displayContext: displayContext)
        }
    }

    /// Starts or updates the one activity with this entry merged
    /// into its list, without ending the others. Used when a
    /// widget starts an entry before the app has reconciled the
    /// full started list.
    static func upsert(
        item: StartedEntryLiveActivityItem,
        totalCount: Int? = nil,
        formatDoneCount: Int? = nil,
        formatTargetCount: Int? = nil,
        enabled: Bool,
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) {
        Task {
            await shared.upsertNow(
                item: item, totalCount: totalCount,
                formatDoneCount: formatDoneCount,
                formatTargetCount: formatTargetCount,
                enabled: enabled, displayContext: displayContext)
        }
    }

    static func syncAndWait(
        items: [StartedEntryLiveActivityItem],
        totalCount: Int? = nil,
        formatDoneCount: Int? = nil,
        formatTargetCount: Int? = nil,
        enabled: Bool,
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) async {
        await shared.syncNow(
            items: items, totalCount: totalCount,
            formatDoneCount: formatDoneCount,
            formatTargetCount: formatTargetCount,
            enabled: enabled, displayContext: displayContext)
    }

    static func upsertAndWait(
        item: StartedEntryLiveActivityItem,
        totalCount: Int? = nil,
        formatDoneCount: Int? = nil,
        formatTargetCount: Int? = nil,
        enabled: Bool,
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) async {
        await shared.upsertNow(
            item: item, totalCount: totalCount,
            formatDoneCount: formatDoneCount,
            formatTargetCount: formatTargetCount,
            enabled: enabled, displayContext: displayContext)
    }

    /// Removes one entry from the activity (complete / pause /
    /// skip from a widget before the app reconciles). The next
    /// remaining entry is shown; with none left the activity ends.
    func end(entryID: String) async {
        await LiveActivitySyncGate.shared.acquire()
        let existing = Self.currentItems()
        let remaining = existing.filter { $0.entryID != entryID }
        let total = Self.snapshotDenominator()
            ?? Activity<StartedEntryLiveActivityAttributes>.activities
                .first?.content.state.totalCount
        let existingState = Activity<StartedEntryLiveActivityAttributes>
            .activities.first?.content.state
        _ = await applyWhileLocked(
            items: remaining, totalCount: total,
            formatDoneCount: PhoneWidgetStore.todayFormatCounts()?.done
                ?? existingState?.formatDoneCount,
            formatTargetCount: PhoneWidgetStore.todayFormatCounts()?.target
                ?? existingState?.formatTargetCount,
            enabled: true,
            displayContext: nil, explicitSelectedID: nil)
        await LiveActivitySyncGate.shared.release()
    }

    /// Cycle button: next started entry in list order.
    func cycle() async {
        await LiveActivitySyncGate.shared.acquire()
        if let activity = Activity<StartedEntryLiveActivityAttributes>
            .activities.first {
            let items = activity.content.state.allItems
            if items.count > 1 {
                let next = items[
                    (activity.content.state.selectedIndex + 1)
                        % items.count]
                _ = await applyWhileLocked(
                    items: items,
                    totalCount: activity.content.state.totalCount,
                    formatDoneCount:
                        activity.content.state.formatDoneCount,
                    formatTargetCount:
                        activity.content.state.formatTargetCount,
                    enabled: true, displayContext: nil,
                    explicitSelectedID: next.entryID)
            }
        }
        await LiveActivitySyncGate.shared.release()
    }

    private func syncNow(
        items: [StartedEntryLiveActivityItem],
        totalCount: Int?,
        formatDoneCount: Int?,
        formatTargetCount: Int?,
        enabled: Bool,
        displayContext: PomodoroLiveActivityDisplayContext?
    ) async {
        await LiveActivitySyncGate.shared.acquire()
        _ = await applyWhileLocked(
            items: items, totalCount: totalCount,
            formatDoneCount: formatDoneCount,
            formatTargetCount: formatTargetCount,
            enabled: enabled,
            displayContext: displayContext, explicitSelectedID: nil)
        await LiveActivitySyncGate.shared.release()
    }

    private func upsertNow(
        item: StartedEntryLiveActivityItem,
        totalCount: Int?,
        formatDoneCount: Int?,
        formatTargetCount: Int?,
        enabled: Bool,
        displayContext: PomodoroLiveActivityDisplayContext?
    ) async {
        await LiveActivitySyncGate.shared.acquire()
        var items = Self.currentItems()
        if let index = items.firstIndex(
            where: { $0.entryID == item.entryID }) {
            items[index] = item
        } else {
            items.append(item)
        }
        // With nothing chosen yet the newly started entry shows;
        // an existing choice is kept while it is still started.
        let explicit = StartedEntrySelectionStore.selectedEntryID == nil
            ? item.entryID : nil
        _ = await applyWhileLocked(
            items: items,
            totalCount: totalCount ?? Self.snapshotDenominator(),
            formatDoneCount: formatDoneCount,
            formatTargetCount: formatTargetCount,
            enabled: enabled, displayContext: displayContext,
            explicitSelectedID: explicit)
        await LiveActivitySyncGate.shared.release()
    }

    private static func currentItems() -> [StartedEntryLiveActivityItem] {
        Activity<StartedEntryLiveActivityAttributes>.activities
            .first?.content.state.allItems
            .filter { !$0.entryID.isEmpty } ?? []
    }

    /// Shared denominator from the widget snapshot, for the
    /// extension-side fallbacks that have no store access.
    private static func snapshotDenominator() -> Int? {
        let now = Date()
        guard let snapshot = PhoneWidgetStore.loadSnapshot(),
              let day = snapshot.day(for: now) else { return nil }
        let pending = PhoneWidgetStore.loadPendingActions()
        let pendingStartIDs = Set(pending
            .filter { $0.action == "start" }.map(\.entryID))
        let pausedIDs = Set(pending
            .filter { $0.action == "pause" }.map(\.entryID))
        var count = 0
        for entry in day.entries {
            let acted = PhoneWidgetStore.isActed(
                entryID: entry.id, logicalDay: day.logicalDay)
                && !pausedIDs.contains(entry.id)
            if acted { continue }
            let started = !pausedIDs.contains(entry.id)
                && (pendingStartIDs.contains(entry.id)
                    || entry.startedAt != nil
                    || PhoneWidgetStore.startedAt(
                        entryID: entry.id,
                        logicalDay: day.logicalDay) != nil)
            if entry.kind == "task" || started
                || entry.scheduledStartAt != nil {
                count += 1
            }
        }
        return count
    }

    /// Returns whether an activity was created, updated or ended.
    /// Callers must hold `LiveActivitySyncGate`.
    private func applyWhileLocked(
        items: [StartedEntryLiveActivityItem],
        totalCount: Int?,
        formatDoneCount: Int?,
        formatTargetCount: Int?,
        enabled: Bool,
        displayContext: PomodoroLiveActivityDisplayContext?,
        explicitSelectedID: String?
    ) async -> Bool {
        let activities = Activity<StartedEntryLiveActivityAttributes>.activities
        guard enabled, !items.isEmpty else {
            var changed = false
            for activity in activities {
                await activity.end(
                    ActivityContent(state: activity.content.state,
                                    staleDate: nil),
                    dismissalPolicy: .immediate)
                changed = true
            }
            if items.isEmpty {
                StartedEntrySelectionStore.selectedEntryID = nil
            }
            lastAppliedRelevanceScore = nil
            LiveActivityLastAppliedContent.startedByEntryID = [:]
            if changed {
                await LiveActivityDynamicIslandPriority
                    .refreshAllWhileLocked()
            }
            return changed
        }

        // Keep the chosen entry while it is started. When it
        // disappears, show the next remaining one in list order.
        let previousItems = activities.first?.content.state.allItems ?? []
        let previousSelectedID = explicitSelectedID
            ?? StartedEntrySelectionStore.selectedEntryID
            ?? activities.first?.content.state.selectedEntryID
        let selected: StartedEntryLiveActivityItem
        if let previousSelectedID,
           let found = items.first(
            where: { $0.entryID == previousSelectedID }) {
            selected = found
        } else if let previousSelectedID,
                  let oldIndex = previousItems.firstIndex(
                    where: { $0.entryID == previousSelectedID }) {
            // The chosen entry (and possibly the ones after it)
            // disappeared together: show the first entry after it
            // in the old order that is still started, wrapping to
            // the first. Taking the old index in the new list
            // would skip one.
            let remainingIDs = Set(items.map(\.entryID))
            selected = previousItems.dropFirst(oldIndex + 1)
                .first { remainingIDs.contains($0.entryID) }
                .flatMap { next in
                    items.first { $0.entryID == next.entryID }
                } ?? items[0]
        } else {
            selected = items[0]
        }
        StartedEntrySelectionStore.selectedEntryID = selected.entryID

        let context = displayContext ?? .fromSnapshot()
        let settings = PomodoroStore.loadSettings()
        let normalizedItems = items.map { item in
            StartedEntryLiveActivityItem(
                entryID: item.entryID, kind: item.kind,
                title: String(item.title.prefix(160)),
                memo: String(item.memo.prefix(160)),
                tag: String(item.tag.prefix(60)),
                startedAt: item.startedAt,
                estimateMinutes: item.estimateMinutes,
                deadlineAt: item.deadlineAt,
                scheduledStartAt: item.scheduledStartAt)
        }
        let selectedNormalized = normalizedItems.first(
            where: { $0.entryID == selected.entryID }) ?? normalizedItems[0]
        let content = StartedEntryLiveActivityAttributes.ContentState(
            title: selectedNormalized.title,
            memo: selectedNormalized.memo,
            tag: selectedNormalized.tag,
            startedAt: selectedNormalized.startedAt,
            estimateMinutes: selectedNormalized.estimateMinutes,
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
                && AppLockStore.surfaceConfig()
                    .effectiveWidgetDisplay == .show,
            dynamicIslandNameCharacterLimit:
                settings.startedEntryNameCharacterLimit,
            appLockDisplayRaw: AppLockStore.surfaceConfig()
                .effectiveWidgetDisplay.rawValue,
            leadingItemsRaw: settings.startedLeadingItems.rawNames,
            rightDisplayRaw: settings.startedRightDisplay.rawValue,
            overdueColorRaw: settings.startedOverdueColor.rawValue,
            lockRowCount: 1,
            lockTextSizeRaw: settings.startedLockTextSize.rawValue,
            lockButtonSizeRaw: settings.startedLockButtonSize.rawValue,
            lockCharacterSizeRaw:
                settings.startedLockCharacterSize.rawValue,
            startedCount: normalizedItems.count,
            items: normalizedItems,
            selectedEntryID: selectedNormalized.entryID,
            totalCount: max(totalCount ?? normalizedItems.count,
                            normalizedItems.count),
            countDisplayRaw: settings.startedIslandCountDisplay.rawValue,
            displayContentRaw: settings.startedDisplayContent.rawNames,
            fixedText: settings.startedFixedText,
            fixedTextShowsCharacter:
                settings.startedFixedTextShowsCharacter,
            rightFixedText: settings.startedRightFixedText,
            formatDoneCount: formatDoneCount
                ?? PhoneWidgetStore.todayFormatCounts()?.done,
            formatTargetCount: formatTargetCount
                ?? PhoneWidgetStore.todayFormatCounts()?.target
        )
        let relevanceScore = LiveActivityDynamicIslandPriority
            .startedScore(
                mode: settings.dynamicIslandPriorityMode, rank: 0)
        let activityContent = ActivityContent(
            state: content,
            staleDate: content.estimateEndsAt,
            relevanceScore: relevanceScore)

        // Ended activities (eight-hour limit) ignore updates
        // and are gone from the Dynamic Island while possibly
        // remaining on the Lock Screen; clear them and request
        // a fresh one below instead of updating them forever.
        let liveActivities = activities.filter {
            LiveActivityDynamicIslandPriority.isLive($0)
        }
        var endedChanged = false
        for ended in activities where !liveActivities.contains(
            where: { $0.id == ended.id }) {
            await ended.end(
                ActivityContent(state: ended.content.state,
                                staleDate: nil),
                dismissalPolicy: .immediate)
            endedChanged = true
        }
        if liveActivities.isEmpty, endedChanged {
            lastAppliedRelevanceScore = nil
            LiveActivityLastAppliedContent.startedByEntryID = [:]
        }
        if let activity = liveActivities.first {
            var changed = endedChanged
            for duplicate in liveActivities.dropFirst() {
                await duplicate.end(
                    ActivityContent(state: duplicate.content.state,
                                    staleDate: nil),
                    dismissalPolicy: .immediate)
                changed = true
            }
            guard activity.content.state != content
                    || lastAppliedRelevanceScore != relevanceScore
                    || activity.activityState == .stale
                    || activity.content.staleDate != content.estimateEndsAt
            else {
                if changed {
                    await LiveActivityDynamicIslandPriority
                        .refreshAllWhileLocked()
                }
                return changed
            }
            await activity.update(activityContent)
            LiveActivityLastAppliedContent
                .startedByEntryID[activity.attributes.entryID] = content
            lastAppliedRelevanceScore = relevanceScore
            await LiveActivityDynamicIslandPriority
                .refreshAllWhileLocked()
            return true
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            lastAppliedRelevanceScore = nil
            await LiveActivityDynamicIslandPriority
                .refreshAllWhileLocked()
            return endedChanged
        }
        do {
            let activity = try Activity.request(
                attributes: StartedEntryLiveActivityAttributes(
                    entryID: "started-entries",
                    kind: selectedNormalized.kind),
                content: activityContent,
                pushType: nil)
            LiveActivityLastAppliedContent
                .startedByEntryID[activity.attributes.entryID] = content
            lastAppliedRelevanceScore = relevanceScore
        } catch {
            // Starting from a widget extension may be rejected.
            // The app reconciles on launch/foreground.
            lastAppliedRelevanceScore = nil
            await LiveActivityDynamicIslandPriority
                .refreshAllWhileLocked()
            return false
        }
        await LiveActivityDynamicIslandPriority.refreshAllWhileLocked()
        return true
    }
}
#endif
