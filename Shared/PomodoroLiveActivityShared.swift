#if os(iOS)
import ActivityKit
import AppIntents
import Foundation
import WidgetKit

/// Live Activity for the independent Pomodoro timer. The activity is
/// rendered by the existing HelloWidget extension; this shared type is
/// also compiled into the app so it can start, update and end it.
struct PomodoroLiveActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var phaseRaw: String
        var startedAt: Date?
        var endsAt: Date?
        var pausedRemainingSeconds: Int?
        var phaseDurationSeconds: Int
        var completedFocusCount: Int
        var characterID: String
        var showsCharacter: Bool
        var themeSymbol: String
        var accentHex: String
        var inkHex: String
        var backgroundHex: [String]
        /// Optional so activities started by an older version decode.
        var photo: SurfacePhotoSettings? = nil

        var phase: PomodoroPhase {
            PomodoroPhase(rawValue: phaseRaw) ?? .idle
        }

        var isPaused: Bool { pausedRemainingSeconds != nil }
    }
}

/// Buttons shown in the Live Activity. `LiveActivityIntent` runs in
/// the app process, and the action goes through the same Pomodoro
/// store as the in-app screen and widget, including notification
/// rescheduling and Live Activity synchronisation.
struct PomodoroLiveActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "ポモドーロを操作"
    static var isDiscoverable = false

    @Parameter(title: "操作")
    var action: String

    init() {
        action = "togglePause"
    }

    init(action: String) {
        self.action = action
    }

    func perform() async throws -> some IntentResult {
        _ = PomodoroStore.perform(action: action)
        await PomodoroLiveActivityManager.syncCurrentAndWait()
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// Appearance values copied into the activity. The app can pass its
/// current appearance explicitly; widget-started sessions resolve the
/// same values from the latest widget snapshot.
struct PomodoroLiveActivityDisplayContext: Equatable {
    var characterID: String = "bear"
    var showsCharacter: Bool = true
    var themeSymbol: String = SeasonalThemeCatalog.spring.symbol
    var accentHex: String = SeasonalThemeCatalog.spring.accentHex
    var inkHex: String = SeasonalThemeCatalog.spring.inkHex
    var backgroundHex: [String] = SeasonalThemeCatalog.spring.backgroundHex
    var photo: SurfacePhotoSettings = SurfacePhotoSettings()

    static func fromSnapshot(at date: Date = Date()) -> PomodoroLiveActivityDisplayContext {
        guard let snapshot = PhoneWidgetStore.loadSnapshot() else {
            return PomodoroLiveActivityDisplayContext()
        }
        let theme: SeasonalThemeDefinition
        if snapshot.themeMode == "manual" {
            theme = SeasonalThemeCatalog.definition(id: snapshot.selectedThemeID)
        } else if let event = SeasonalThemeCatalog.eventInPeriod(on: date) {
            theme = event
        } else {
            let season = SeasonalThemeCatalog.seasonID(for: date)
            let available = season == snapshot.initialFreeThemeID
                || snapshot.unlockedThemeIDs.contains("theme:\(season)")
            theme = SeasonalThemeCatalog.definition(
                id: available ? season : snapshot.initialFreeThemeID
            )
        }
        return PomodoroLiveActivityDisplayContext(
            characterID: snapshot.characterID,
            showsCharacter: snapshot.defaults.showCharacter
                && snapshot.characterDisplayModeRaw != "hidden",
            themeSymbol: theme.symbol,
            accentHex: themeColorHex(for: snapshot.themeColorRaw) ?? theme.accentHex,
            inkHex: theme.inkHex,
            backgroundHex: theme.backgroundHex,
            photo: snapshot.defaults.liveActivityPhoto ?? SurfacePhotoSettings()
        )
    }

    static func themeColorHex(for raw: String) -> String? {
        switch raw {
        case "pink": return "FF2D55"
        case "orange": return "FF9500"
        case "purple": return "AF52DE"
        case "blue": return "007AFF"
        case "green": return "34C759"
        case "pastelPink": return "F59EBF"
        case "mint": return "73D9B3"
        case "lavender": return "B39EF2"
        case "pastelYellow": return "F2CC59"
        case "strawberry": return "F06185"
        case "skySoda": return "4DB8EB"
        case "cocoa": return "8C5C3D"
        case "grapeSoda": return "946BE0"
        case "teal": return "30B0C7"
        default: return nil
        }
    }
}

/// Starts, updates and ends the single Pomodoro Live Activity.
///
/// The countdown itself is rendered by iOS from `endsAt`, so this
/// coordinator only runs when the Pomodoro state or appearance
/// actually changes. Repeated calls with the same content are ignored,
/// which keeps the in-app one-second refresh from becoming a stream
/// of Live Activity updates.
actor PomodoroLiveActivityManager {
    static let shared = PomodoroLiveActivityManager()

    private var lastAppliedContent: PomodoroLiveActivityAttributes.ContentState?
    private var lastAppliedEnabled: Bool?
    private var lastAppliedStateUpdatedAt: Date?

    private init() {}

    /// Fire-and-forget entry point used by the shared Pomodoro store,
    /// including widget intents. Starting an activity from a widget
    /// extension is not guaranteed by iOS; if that request is rejected,
    /// the next app launch/foreground sync starts it instead.
    static func sync(
        state: PomodoroState,
        settings: PomodoroSettings,
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) {
        Task {
            await shared.syncNow(
                state: state,
                settings: settings,
                displayContext: displayContext
            )
        }
    }

    /// Reconciles the activity with the stored Pomodoro state. Call
    /// this when the app launches or returns to the foreground so a
    /// widget-started session is picked up.
    static func syncCurrent(
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) {
        sync(
            state: PomodoroStore.loadEffectiveState(),
            settings: PomodoroStore.loadSettings(),
            displayContext: displayContext
        )
    }

    /// Awaited variant for Live Activity intents, so the update or
    /// dismissal finishes before the intent returns.
    static func syncCurrentAndWait(
        displayContext: PomodoroLiveActivityDisplayContext? = nil
    ) async {
        await shared.syncNow(
            state: PomodoroStore.loadEffectiveState(),
            settings: PomodoroStore.loadSettings(),
            displayContext: displayContext
        )
    }

    private func syncNow(
        state: PomodoroState,
        settings: PomodoroSettings,
        displayContext: PomodoroLiveActivityDisplayContext?
    ) async {
        // Fire-and-forget sync tasks can be scheduled out of order.
        // Never let an older idle/ended state end a newer session.
        if let lastAppliedStateUpdatedAt,
           state.updatedAt < lastAppliedStateUpdatedAt {
            return
        }
        lastAppliedStateUpdatedAt = state.updatedAt
        let activities = Activity<PomodoroLiveActivityAttributes>.activities

        guard settings.pomodoroLiveActivityEnabled, state.phase != .idle else {
            lastAppliedContent = nil
            lastAppliedEnabled = settings.pomodoroLiveActivityEnabled
            for activity in activities {
                await activity.end(
                    ActivityContent(state: activity.content.state, staleDate: nil),
                    dismissalPolicy: .immediate
                )
            }
            return
        }

        let context = displayContext ?? .fromSnapshot()
        let content = PomodoroLiveActivityAttributes.ContentState(
            phaseRaw: state.phase.rawValue,
            startedAt: state.startedAt,
            endsAt: state.endsAt,
            pausedRemainingSeconds: state.pausedRemainingSeconds,
            phaseDurationSeconds: state.phaseDurationSeconds,
            completedFocusCount: state.completedFocusCount,
            characterID: context.characterID,
            showsCharacter: context.showsCharacter,
            themeSymbol: context.themeSymbol,
            accentHex: context.accentHex,
            inkHex: context.inkHex,
            backgroundHex: context.backgroundHex,
            photo: context.photo
        )
        let staleDate = state.phase.isRunningPhase && !state.isPaused
            ? state.endsAt
            : nil
        let activityContent = ActivityContent(
            state: content,
            staleDate: staleDate,
            relevanceScore: state.phase.isRunningPhase && !state.isPaused ? 100 : 50
        )

        if let activity = activities.first {
            // End duplicates defensively; Pomodoro has one session.
            for duplicate in activities.dropFirst() {
                await duplicate.end(
                    ActivityContent(state: duplicate.content.state, staleDate: nil),
                    dismissalPolicy: .immediate
                )
            }
            guard lastAppliedEnabled != true
                    || lastAppliedContent != content
                    || activity.content.state != content else {
                return
            }
            await activity.update(activityContent)
            lastAppliedContent = content
            lastAppliedEnabled = true
            return
        }

        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            lastAppliedContent = nil
            lastAppliedEnabled = true
            return
        }

        do {
            _ = try Activity.request(
                attributes: PomodoroLiveActivityAttributes(),
                content: activityContent,
                pushType: nil
            )
            lastAppliedContent = content
            lastAppliedEnabled = true
        } catch {
            // A widget extension may not be allowed to start the
            // activity. Leave lastAppliedContent unset so opening the
            // app retries with the same Pomodoro state.
            lastAppliedContent = nil
            lastAppliedEnabled = true
        }
    }
}
#endif
