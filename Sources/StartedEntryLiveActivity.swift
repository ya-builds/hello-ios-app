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
    static func handle(entryID: String, action: String, at date: Date = Date()) async {
        var applied = false
        if entryID.hasPrefix("task-"),
           let occurrenceID = UUID(uuidString: String(entryID.dropFirst(5))) {
            applied = TaskStore.applyNotificationAction(
                occurrenceID: occurrenceID,
                action: action,
                at: date
            )
            if applied, action == "complete" || action == "pause" {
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
        await StartedEntryLiveActivityManager.syncAndWait(
            items: startedItems(linkStore: linkStore, taskStore: taskStore),
            enabled: settings.effectiveStartedEntryLiveActivityEnabled,
            displayContext: displayContext
        )
        let remaining = remainingSummary(taskStore: taskStore)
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
            enabled: settings.showsRemainingLiveActivity(remainingCount: remaining.count),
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

    /// All currently incomplete tasks, regardless of tag or badge
    /// target. Sites are deliberately excluded. Future tasks that
    /// are not due yet are not in `visibleCards()` and stay
    /// excluded. Started tasks are excluded too: they have their
    /// own Live Activity. Which of the rest is shown first (top
    /// of the list, or nearest start/deadline) follows the
    /// settings, through the shared selection.
    static func remainingSummary(
        taskStore: TaskStore,
        now: Date = Date()
    ) -> (count: Int, nextTitle: String, nextTitles: [String],
          nextTasks: [RemainingLiveActivityTask], nextTag: String,
          nearCount: Int?, mode: RemainingTaskSelectionMode,
          nextChangeAt: Date?) {
        let boundary = DayBoundary(minutes: taskStore.dayBoundaryMinutes)
        let pool = taskStore.visibleCards()
            .filter { $0.isPending && $0.occurrence.startedAt == nil }
            .map { card in
                RemainingLiveActivityTask(
                    id: "task-\(card.id.uuidString)",
                    title: card.definition.text,
                    tag: card.definition.tag,
                    startedAt: nil,
                    scheduledStartAt: card.definition.scheduledStartDate(
                        effectiveDay: card.occurrence.effectiveDay,
                        boundary: boundary),
                    deadlineAt: card.definition.deadlineDate(
                        effectiveDay: card.occurrence.effectiveDay,
                        boundary: boundary)
                )
            }
        let selection = RemainingLiveActivitySelection.select(
            pool: pool,
            settings: PomodoroStore.loadSettings(),
            now: now)
        return (
            selection.totalCount,
            selection.nextTitle,
            selection.nextTitles,
            selection.displayTasks,
            selection.nextTag,
            selection.nearCount,
            selection.mode,
            selection.nextChangeAt
        )
    }

    static func startedItems(
        linkStore: LinkStore,
        taskStore: TaskStore
    ) -> [StartedEntryLiveActivityItem] {
        let taskItems = taskStore.visibleCards()
            .filter { $0.isPending && $0.occurrence.startedAt != nil }
            .map { card in
                StartedEntryLiveActivityItem(
                    entryID: "task-\(card.id.uuidString)",
                    kind: "task",
                    title: card.definition.text,
                    memo: card.displayMemo,
                    tag: card.definition.tag,
                    startedAt: card.occurrence.startedAt ?? Date(),
                    estimateMinutes: card.definition.estimateMinutes
                )
            }
        let siteItems = linkStore.items
            .filter {
                $0.isArchived != true
                    && $0.isStartedToday
                    && !$0.isDoneToday
                    && !$0.isSkippedToday
            }
            .map { item in
                StartedEntryLiveActivityItem(
                    entryID: "site-\(item.id.uuidString)",
                    kind: "site",
                    title: item.title,
                    memo: item.memo ?? "",
                    tag: item.tagNames.first ?? "",
                    startedAt: item.startedAt ?? Date(),
                    estimateMinutes: item.estimateMinutes
                )
            }
        return (taskItems + siteItems).sorted { $0.startedAt < $1.startedAt }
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
