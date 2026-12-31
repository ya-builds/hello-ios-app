import Foundation
import WidgetKit

/// App-side handling for started site/task Live Activities.
///
/// The activity buttons run in the app process and apply the same
/// store operations as the list, notifications and widget: actual
/// duration recording, remaining-task creation on pause, points, and
/// a notification refresh request. ContentView also reconciles the
/// activities whenever it refreshes notifications, so entries started
/// in the app, widget, Watch or a notification all end up shown.
@MainActor
enum StartedEntryLiveActivityActionHandler {
    /// Whether an entry is in the Live Activities'
    /// target tag (共通 setting, each kind its own,
    /// default すべて for both):
    /// すべて is the tags shown in すべて, なし is
    /// tagless, anything else is that one tag.
    static func isLiveActivityTarget(
        tags: [String], target: String,
        linkStore: LinkStore
    ) -> Bool {
        switch target {
        case "すべて":
            return linkStore.isShownInAll(tags: tags)
        case "なし":
            return tags.allSatisfy { $0.isEmpty }
        default:
            return tags.contains(target)
        }
    }

    static func handle(entryID: String, action: String, at date: Date = Date()) async {
        // Sites cannot be paused: a pause arriving for a site
        // (for example from an older activity) leaves the
        // started entry as it is, so the 開始中 display stays.
        // Task pause is unchanged below.
        if entryID.hasPrefix("site-"), action == "pause" {
            await syncCurrentStoredAndWait()
            return
        }
        // 明日にする has no notification-action counterpart;
        // it goes through the same queue, feedback, undo,
        // badge and notification adjustment as the widget
        // button. Sites and dateless tasks never offer it;
        // a stale button for one does nothing.
        if action == "tomorrow" {
            let snapshotEntry = PhoneWidgetStore.loadSnapshot()?
                .day(for: date)?.entries
                .first { $0.id == entryID }
            guard entryID.hasPrefix("task-"),
                  snapshotEntry?.canPostponeToTomorrow == true
            else {
                await syncCurrentStoredAndWait()
                return
            }
            PhoneWidgetStore.enqueueActionWithFeedback(
                entryID: entryID, action: action, at: date)
            NotificationCenter.default.post(
                name: Notification.Name(
                    "pocketLink.notificationsChanged"),
                object: nil)
            WidgetCenter.shared.reloadAllTimelines()
            // Applies the queued action and rebuilds badge,
            // notifications, snapshot and Live Activities,
            // the same after-effects as a widget tap.
            await BackgroundHomeUpdater.run()
            await syncCurrentStoredAndWait()
            return
        }
        var applied = false
        if entryID.hasPrefix("task-"),
           let occurrenceID = UUID(uuidString: String(entryID.dropFirst(5))) {
            applied = TaskStore.applyNotificationAction(
                occurrenceID: occurrenceID,
                action: action,
                at: date
            )
            if applied, action == "complete" {
                award(key: "task-\(occurrenceID.uuidString)|done", at: date)
            }
        } else if entryID.hasPrefix("site-"),
                  let itemID = UUID(uuidString: String(entryID.dropFirst(5))) {
            applied = LinkStore.applyTimingNotificationAction(
                itemID: itemID,
                action: action,
                at: date
            )
            if applied, action == "complete" {
                award(key: "\(dayKey(for: date))|site-\(itemID.uuidString)|done", at: date)
            }
        }
        guard applied else {
            await syncCurrentStoredAndWait()
            return
        }
        let logicalDay = PhoneWidgetStore.loadSnapshot()?.day(for: date)?.logicalDay
            ?? Calendar.current.startOfDay(for: date)
        if action == "start" {
            PhoneWidgetStore.markStarted(entryID: entryID, logicalDay: logicalDay, at: date)
        } else {
            PhoneWidgetStore.markActed(entryID: entryID, logicalDay: logicalDay, at: date)
        }
        // Same feedback row and undo as the widget button,
        // without queueing the already-applied action again.
        if action == "complete" || action == "skip" {
            PhoneWidgetStore.saveActionFeedback(
                entryID: entryID,
                action: action == "complete" ? "done" : "skip",
                at: date, logicalDay: logicalDay)
        }
        NotificationCenter.default.post(
            name: Notification.Name("pocketLink.notificationsChanged"),
            object: nil
        )
        WidgetCenter.shared.reloadAllTimelines()
        await syncCurrentStoredAndWait()
        // Badge and notifications follow in the background too,
        // without depending on ContentView being alive.
        await BackgroundHomeUpdater.runIfAppNotActive()
    }

    /// Reconciles activities with the persisted started entries. Used
    /// after notification/Live Activity actions and on app foreground.
    /// Nonisolated so synchronous callers (for example settings
    /// binding setters) can request a sync; the work itself still
    /// runs on the main actor.
    nonisolated static func syncCurrentStored(
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) {
        Task { @MainActor in
            await syncCurrentStoredAndWait(displayContext: displayContext)
        }
    }

    static func syncCurrentStoredAndWait(
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) async {
        let linkStore = LinkStore()
        let taskStore = TaskStore()
        let settings = PomodoroStore.loadSettings()
        let remaining = remainingSummary(
            linkStore: linkStore, taskStore: taskStore)
        await StartedEntryLiveActivityManager.syncAndWait(
            items: startedItems(linkStore: linkStore, taskStore: taskStore),
            totalCount: remaining.count,
            formatDoneCount: remaining.formatDoneCount,
            formatTargetCount: remaining.formatTargetCount,
            enabled: settings.effectiveStartedEntryLiveActivityEnabled,
            displayContext: displayContext
        )
        let boundary = DayBoundary.current
        let nextLogicalDay = Calendar.current.date(
            byAdding: .day, value: 1,
            to: boundary.logicalDate(for: Date())
        ) ?? Date()
        await RemainingLiveActivityManager.syncAndWait(
            remainingCount: remaining.count,
            nextTitle: remaining.nextTitle,
            nextTitles: remaining.nextTitles,
            nextTasks: remaining.nextTasks,
            nextTag: remaining.nextTag,
            nearCount: remaining.nearCount,
            selectionMode: remaining.mode,
            nextTask: remaining.nextTask,
            formatDoneCount: remaining.formatDoneCount,
            formatTargetCount: remaining.formatTargetCount,
            enabled: remaining.showsLiveActivity,
            // Stale at the next logical day, or sooner when a
            // task enters the near range / passes its start or
            // deadline. Nothing polls; the next existing sync
            // (foreground, action, background refresh) recomputes.
            staleDate: [boundary.actualStart(ofLogicalDay: nextLogicalDay),
                        remaining.nextChangeAt]
                .compactMap { $0 }.min(),
            displayContext: displayContext
        )
    }

    /// Waiting pool and shared denominator for the remaining
    /// and started Live Activities. The pool is incomplete
    /// not-yet-started tasks plus waiting sites with a start
    /// time, in list order (tasks, then sites). The denominator
    /// (`count`) also includes started entries, so starting one
    /// does not change it and completing one reduces it.
    /// Whether the remaining activity shows is the selection's
    /// single judgement (`showsLiveActivity`), not the pool size.
    static func remainingSummary(
        linkStore: LinkStore,
        taskStore: TaskStore,
        now: Date = Date(),
        visibleCards: [TaskCardData]? = nil
    ) -> (count: Int, poolCount: Int, showsLiveActivity: Bool,
          nextTitle: String,
          nextTitles: [String],
          nextTasks: [RemainingLiveActivityTask], nextTag: String,
          nearCount: Int?, mode: RemainingTaskSelectionMode,
          nextChangeAt: Date?,
          nextTask: RemainingLiveActivityTask?,
          formatDoneCount: Int, formatTargetCount: Int) {
        let boundary = DayBoundary(minutes: taskStore.dayBoundaryMinutes)
        let liveActivityTag = PomodoroStore.loadSettings()
            .remainingLiveActivityTag
        let logicalToday = boundary.logicalDate(for: now)
        let cards = (visibleCards ?? taskStore.visibleCards())
            .filter {
                $0.isRemainingToday
                    && isLiveActivityTarget(
                        tags: [$0.effective.tag],
                        target: liveActivityTag,
                        linkStore: linkStore)
            }
        var pool = cards
            .filter { $0.occurrence.startedAt == nil }
            .map { card in
                RemainingLiveActivityTask(
                    id: "task-\(card.id.uuidString)",
                    title: card.effective.text,
                    tag: card.effective.tag,
                    memo: card.effective.memo,
                    estimateMinutes: card.effective.estimateMinutes,
                    startedAt: nil,
                    scheduledStartAt: card.effective.scheduledStartDate(
                        effectiveDay: card.occurrence.effectiveDay,
                        boundary: boundary),
                    deadlineAt: card.effective.deadlineDate(
                        effectiveDay: card.occurrence.effectiveDay,
                        boundary: boundary),
                    canPostponeToTomorrow:
                        card.effective.hasScheduledDate
                )
            }
        let waitingSites = linkStore.items.filter { item in
            item.isArchived != true
                && !item.isDoneToday && !item.isSkippedToday
                && !item.isStartedToday
                && item.hasStartTime
                && isLiveActivityTarget(
                    tags: item.tagNames,
                    target: liveActivityTag,
                    linkStore: linkStore)
        }
        pool += waitingSites.map { item in
            RemainingLiveActivityTask(
                id: "site-\(item.id.uuidString)",
                title: item.title,
                tag: item.tagNames.first ?? "",
                memo: item.memo ?? "",
                estimateMinutes: item.estimateMinutes,
                startedAt: nil,
                scheduledStartAt: item.scheduledStart(
                    on: logicalToday, boundary: boundary),
                deadlineAt: nil)
        }
        let startedSites = linkStore.items.filter { item in
            item.isArchived != true && item.isStartedToday
                && !item.isDoneToday && !item.isSkippedToday
                && isLiveActivityTarget(
                    tags: item.tagNames,
                    target: liveActivityTag,
                    linkStore: linkStore)
        }
        // Shared denominator rule (see `RemainingPoolRule`):
        // every incomplete task (started ones included) plus
        // start-timed waiting sites plus started sites. The
        // waiting/started site lists above are already filtered
        // to the entries the rule counts; classify each group
        // through the rule so the three callers cannot drift.
        let denominator =
            cards.filter {
                RemainingPoolRule.countsInDenominator(
                    isTask: true,
                    isStarted: $0.occurrence.startedAt != nil,
                    hasScheduledStart: true)
            }.count
            + waitingSites.filter {
                RemainingPoolRule.countsInDenominator(
                    isTask: false, isStarted: false,
                    hasScheduledStart: $0.hasStartTime)
            }.count
            + startedSites.filter {
                RemainingPoolRule.countsInDenominator(
                    isTask: false, isStarted: true,
                    hasScheduledStart: $0.hasStartTime)
            }.count
        let selection = RemainingLiveActivitySelection.select(
            pool: pool,
            settings: PomodoroStore.loadSettings(),
            now: now,
            totalCount: denominator)
        // Today's finished / target counts for the fixed-text
        // %6 / %7 values, from the same day-record calculation
        // as the screen and the widget snapshot.
        let storedDayRecords = CoreDatabase.loadDayRecords()
        let todayRecord = DayRecordRefresher.refreshed(
            existing: storedDayRecords,
            items: linkStore.items,
            // targetCards is the same set as visibleCards.
            taskCards: visibleCards ?? taskStore.targetCards(),
            occurrences: taskStore.occurrences,
            badgeTags: BackgroundBadgeTargets.tags(on: logicalToday),
            now: now
        )[DayRecordRefresher.dayKey(forLogicalDay: logicalToday)]
        return (
            selection.totalCount,
            selection.poolCount,
            selection.showsLiveActivity,
            selection.nextTitle,
            selection.nextTitles,
            selection.displayTasks,
            selection.nextTag,
            selection.nearCount,
            selection.mode,
            selection.nextChangeAt,
            selection.nextTask,
            todayRecord?.doneCount ?? 0,
            todayRecord?.targetCount ?? 0
        )
    }

    static func startedItems(
        linkStore: LinkStore,
        taskStore: TaskStore,
        visibleCards: [TaskCardData]? = nil
    ) -> [StartedEntryLiveActivityItem] {
        let boundary = DayBoundary(minutes: taskStore.dayBoundaryMinutes)
        let liveActivityTag = PomodoroStore.loadSettings()
            .startedLiveActivityTag
        let logicalToday = boundary.logicalDate(for: Date())
        let taskItems = (visibleCards ?? taskStore.visibleCards())
            .filter {
                $0.isRemainingToday && $0.occurrence.startedAt != nil
                    && isLiveActivityTarget(
                        tags: [$0.effective.tag],
                        target: liveActivityTag,
                        linkStore: linkStore)
            }
            .map { card in
                StartedEntryLiveActivityItem(
                    entryID: "task-\(card.id.uuidString)",
                    kind: "task",
                    title: card.effective.text,
                    memo: card.effective.memo,
                    tag: card.effective.tag,
                    startedAt: card.occurrence.startedAt ?? Date(),
                    estimateMinutes: card.effective.estimateMinutes,
                    deadlineAt: card.effective.deadlineDate(
                        effectiveDay: card.occurrence.effectiveDay,
                        boundary: boundary),
                    scheduledStartAt: card.effective.scheduledStartDate(
                        effectiveDay: card.occurrence.effectiveDay,
                        boundary: boundary),
                    canPostponeToTomorrow:
                        card.effective.hasScheduledDate
                )
            }
        let siteItems = linkStore.items
            .filter {
                $0.isArchived != true
                    && $0.isStartedToday
                    && !$0.isDoneToday
                    && !$0.isSkippedToday
                    && isLiveActivityTarget(
                        tags: $0.tagNames,
                        target: liveActivityTag,
                        linkStore: linkStore)
            }
            .map { item in
                StartedEntryLiveActivityItem(
                    entryID: "site-\(item.id.uuidString)",
                    kind: "site",
                    title: item.title,
                    memo: item.memo ?? "",
                    tag: item.tagNames.first ?? "",
                    startedAt: item.startedAt ?? Date(),
                    estimateMinutes: item.estimateMinutes,
                    scheduledStartAt: item.scheduledStart(
                        on: logicalToday, boundary: boundary)
                )
            }
        // List order (tasks, then sites), the order the cycle
        // button moves through.
        return taskItems + siteItems
    }

    private static func award(key: String, at date: Date) {
        let points = RewardPointsStore()
        guard date >= points.activatedAt else { return }
        points.award(key: key, points: 1)
    }

    private static func dayKey(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: DayBoundary.logicalDate(for: date))
    }
}
