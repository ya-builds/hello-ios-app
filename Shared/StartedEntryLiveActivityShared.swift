#if os(iOS)
import ActivityKit
import AppIntents
import Foundation
import WidgetKit

/// One started site/task shown as its own Live Activity. Several
/// entries can be started at once; each gets a separate activity so
/// its title, elapsed time and buttons stay attached to that entry.
/// iOS decides which one is prominent in Dynamic Island.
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
        for activity in Activity<StartedEntryLiveActivityAttributes>.activities
        where activity.attributes.entryID == entryID {
            await activity.end(
                ActivityContent(state: activity.content.state, staleDate: nil),
                dismissalPolicy: .immediate
            )
        }
    }

    private func syncNow(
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
            return
        }

        let wantedIDs = Set(items.map(\.entryID))
        for activity in activities where !wantedIDs.contains(activity.attributes.entryID) {
            await activity.end(
                ActivityContent(state: activity.content.state, staleDate: nil),
                dismissalPolicy: .immediate
            )
        }
        for item in items {
            await upsertNow(item: item, enabled: true, displayContext: displayContext)
        }
    }

    private func upsertNow(
        item: StartedEntryLiveActivityItem,
        enabled: Bool,
        displayContext: PomodoroLiveActivityDisplayContext?
    ) async {
        guard enabled else {
            await end(entryID: item.entryID)
            return
        }
        let context = displayContext ?? .fromSnapshot()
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
            photo: context.photo
        )
        let activityContent = ActivityContent(
            state: content,
            staleDate: content.estimateEndsAt,
            relevanceScore: 80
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
            if activity.content.state != content {
                await activity.update(activityContent)
            }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do {
            _ = try Activity.request(
                attributes: StartedEntryLiveActivityAttributes(
                    entryID: item.entryID,
                    kind: item.kind
                ),
                content: activityContent,
                pushType: nil
            )
        } catch {
            // Starting from a widget extension may be rejected. The
            // app reconciles on launch/foreground and starts it then.
        }
    }
}
#endif
