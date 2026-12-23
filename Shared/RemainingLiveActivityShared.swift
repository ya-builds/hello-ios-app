#if os(iOS)
import ActivityKit
import Foundation

/// Always-on (while enabled) Live Activity for all incomplete
/// tasks. Sites are not included. It is deliberately compact and low-relevance so Pomodoro
/// and started-entry activities stay prominent in Dynamic Island;
/// on the Lock Screen it is one short row under them.
struct RemainingLiveActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var remainingCount: Int
        var nextTitle: String
        var nextTag: String
        var characterID: String
        var showsCharacter: Bool
        var themeSymbol: String
        var accentHex: String
        var inkHex: String
        var backgroundHex: [String]
        /// Optional so activities started by an older version decode.
        var photo: SurfacePhotoSettings? = nil
    }
}

actor RemainingLiveActivityManager {
    static let shared = RemainingLiveActivityManager()

    private init() {}

    static func sync(
        remainingCount: Int,
        nextTitle: String,
        nextTag: String = "",
        enabled: Bool,
        staleDate: Date? = nil,
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) {
        Task {
            await shared.syncNow(
                remainingCount: remainingCount,
                nextTitle: nextTitle,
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
        nextTag: String = "",
        enabled: Bool,
        staleDate: Date? = nil,
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) async {
        await shared.syncNow(
            remainingCount: remainingCount,
            nextTitle: nextTitle,
            nextTag: nextTag,
            enabled: enabled,
            staleDate: staleDate,
            displayContext: displayContext
        )
    }

    private func syncNow(
        remainingCount: Int,
        nextTitle: String,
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
            return
        }
        let context = displayContext ?? .fromSnapshot()
        let content = RemainingLiveActivityAttributes.ContentState(
            remainingCount: max(0, remainingCount),
            nextTitle: String(nextTitle.prefix(160)),
            nextTag: String(nextTag.prefix(60)),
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
            staleDate: staleDate,
            relevanceScore: 10
        )
        if let activity = activities.first {
            for duplicate in activities.dropFirst() {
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
                attributes: RemainingLiveActivityAttributes(),
                content: activityContent,
                pushType: nil
            )
        } catch {
            // Reattached on the next app launch/foreground/notification
            // tap sync if starting is rejected here.
        }
    }
}
#endif
