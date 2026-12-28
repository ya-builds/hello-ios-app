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
        /// Optional so activities started by an older version decode;
        /// absent means the default compact Dynamic Island display.
        var dynamicIslandDisplayRaw: String? = nil
        /// Face ID lock display, same setting as the widgets.
        /// Optional so activities started by an older version decode.
        var appLockDisplayRaw: String? = nil
        /// Lock Screen character size (なし / 小 / 標準 / 大), the
        /// same choices as the other kinds. Optional so activities
        /// started by an older version decode; absent is standard.
        var lockCharacterSizeRaw: String? = nil
        /// Auto-start snapshot, so the activity can show the
        /// phase an auto-start rolled into after the stale
        /// date passes while the app is closed. Optional so
        /// activities started by an older version decode;
        /// absent means no auto-start.
        var autoStartBreakAfterFocus: Bool? = nil
        var autoStartFocusAfterBreak: Bool? = nil
        var focusMinutes: Int? = nil
        var breakMinutes: Int? = nil
        var longBreakEvery: Int? = nil
        var longBreakMinutes: Int? = nil

        var lockCharacterSize: RemainingLockCharacterSize {
            RemainingLockCharacterSize(
                rawValue: lockCharacterSizeRaw ?? "") ?? .standard
        }

        var appLockDisplay: AppLockWidgetDisplay {
            AppLockWidgetDisplay(rawValue: appLockDisplayRaw ?? "") ?? .show
        }

        var dynamicIslandDisplay: PomodoroDynamicIslandDisplay {
            PomodoroDynamicIslandDisplay(
                rawValue: dynamicIslandDisplayRaw ?? ""
            ) ?? .characterAndTime
        }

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
        // Face ID lock: no blind operation while content is hidden
        // or count-only, same rule as the other Live Activities.
        guard AppLockStore.surfaceConfig().allowsWidgetActions else {
            PomodoroDiagnostic.record("LAボタン \(action) ロック中のため無視")
            return .result()
        }
        PomodoroDiagnostic.record("LAボタン \(action) 受付")
        await PomodoroSyncCoordinator.performAndWait(
            action: action, source: "LAボタン経由")
        PomodoroDiagnostic.record("LAボタン \(action) 完了")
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
    var appLockDisplayRaw: String? = nil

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
            photo: snapshot.defaults.liveActivityPhoto ?? SurfacePhotoSettings(),
            // Current lock setting, not the snapshot's copy:
            // a stale snapshot value kept the buttons hidden
            // after the setting was changed back.
            appLockDisplayRaw: AppLockStore.surfaceConfig()
                .effectiveWidgetDisplay.rawValue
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


/// Dynamic Island prominence. By default the kind in front
/// follows the situation automatically: an active Pomodoro
/// session, then the most recently started site/task, then the
/// remaining-task list. The user can instead prioritise one kind;
/// while that kind is not active, the automatic order decides
/// among the kinds that are. All activities stay on the Lock
/// Screen; relevance only decides the compact Dynamic Island
/// presentation. The content choices (task name, character, time
/// only, ...) are separate settings and are not changed here.
enum LiveActivityDynamicIslandPriority {
    /// Whether an activity can still be updated and shown in
    /// the Dynamic Island. The system ends a Live Activity
    /// after eight hours and immediately removes it from the
    /// Dynamic Island, while it can remain on the Lock Screen
    /// for up to four more hours. An ended or dismissed
    /// activity ignores updates, so managers must not treat
    /// its mere presence in `activities` as a live display:
    /// they end it for good and request a fresh one instead.
    /// A stale activity is still live; updating it with a new
    /// stale date brings it back.
    static func isLive<Attributes: ActivityAttributes>(
        _ activity: Activity<Attributes>
    ) -> Bool {
        activity.activityState == .active
            || activity.activityState == .stale
    }

    private enum Kind {
        case pomodoro
        case startedEntry
        case remainingTasks
    }

    /// Front-to-back kind order for a mode. A prioritised kind
    /// moves to the front and the rest keep the automatic order,
    /// so an inactive prioritised kind simply never appears and
    /// the next kind in this list is shown.
    private static func order(
        for mode: DynamicIslandPriorityMode
    ) -> [Kind] {
        switch mode {
        case .automatic, .pomodoro:
            return [.pomodoro, .startedEntry, .remainingTasks]
        case .startedEntry:
            return [.startedEntry, .pomodoro, .remainingTasks]
        case .remainingTasks:
            return [.remainingTasks, .pomodoro, .startedEntry]
        }
    }

    /// Score band for a kind: front, middle or back. Bands are far
    /// enough apart that the within-kind adjustments below (paused
    /// Pomodoro, older started entries) never cross into the next
    /// kind's band.
    private static func band(
        for kind: Kind,
        mode: DynamicIslandPriorityMode
    ) -> Double {
        switch order(for: mode).firstIndex(of: kind) {
        case 0: return 100
        case 1: return 70
        default: return 30
        }
    }

    static func pomodoroScore(
        mode: DynamicIslandPriorityMode,
        phase: PomodoroPhase,
        isPaused: Bool
    ) -> Double {
        // Paused / awaiting the next phase is still an active
        // session, only slightly less prominent than running.
        band(for: .pomodoro, mode: mode)
            - (phase.isRunningPhase && !isPaused ? 0 : 5)
    }

    /// Newest started entry first; older ones step down within
    /// their band.
    static func startedScore(
        mode: DynamicIslandPriorityMode,
        rank: Int
    ) -> Double {
        band(for: .startedEntry, mode: mode) - Double(min(rank, 19))
    }

    static func remainingScore(
        mode: DynamicIslandPriorityMode
    ) -> Double {
        band(for: .remainingTasks, mode: mode)
    }

    private struct RefreshJob {
        var kind: Kind
        var label: String
        var score: Double
        var staleDate: Date?
        var isIdentical: Bool
        var send: () async -> Void
    }

    private static func kindLabel(_ kind: Kind) -> String {
        switch kind {
        case .pomodoro: return "ポモドーロ"
        case .startedEntry: return "開始中"
        case .remainingTasks: return "未完了"
        }
    }

    private static func stateSummary<Attributes: ActivityAttributes>(
        _ activities: [Activity<Attributes>]
    ) -> String {
        // Counts only: no titles, URLs or other personal data.
        var active = 0, stale = 0, ended = 0, dismissed = 0, other = 0
        for activity in activities {
            switch activity.activityState {
            case .active: active += 1
            case .stale: stale += 1
            case .ended: ended += 1
            case .dismissed: dismissed += 1
            case .pending: other += 1
            @unknown default: other += 1
            }
        }
        return "件数\(activities.count)"
            + "/active\(active)/stale\(stale)"
            + "/ended\(ended)/dismissed\(dismissed)/他\(other)"
    }

    private static func staleSummary(_ date: Date?) -> String {
        guard let date else { return "なし" }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
            + (date <= Date() ? "(過去)" : "")
    }

    /// Re-asserts existing activities' relevance so iOS re-picks
    /// the compact presentation instead of keeping whichever
    /// activity happened to be updated last. Callers must hold
    /// `LiveActivitySyncGate`.
    ///
    /// Foreground return (`foregroundReassert`) is the one place
    /// that may re-send identical content, and only for the
    /// front kind, sent last: iOS may have dropped that kind
    /// from the Dynamic Island while it stayed on the Lock
    /// Screen, so it needs one re-assertion even when nothing
    /// changed. The other kinds are sent back-to-front before
    /// it, and skipped when content, stale date and relevance
    /// are all identical to what was last applied, because
    /// stacking identical updates for every kind is what
    /// previously left the island blank. Other entrances keep
    /// the previous all-kinds re-send unchanged.
    static func refreshAllWhileLocked(
        foregroundReassert: Bool = false
    ) async {
        let mode = PomodoroStore.loadSettings().dynamicIslandPriorityMode
        let kindOrder = order(for: mode)
        var jobs: [RefreshJob] = []
        var diagnostics: [String] = []

        let pomodoroActivities =
            Activity<PomodoroLiveActivityAttributes>.activities
        var pomodoroDiagnostic =
            "ポモドーロ[\(stateSummary(pomodoroActivities))]"
        for activity in pomodoroActivities where isLive(activity) {
            // Only re-send content this process applied.
            // `activity.content.state` can lag an update
            // made by another process, and re-sending it
            // here put the old phase back on the Lock
            // Screen while the widget (timeline-driven)
            // already showed the new one. Skipping keeps
            // the relevance its own manager last set.
            guard let entry =
                LiveActivityLastAppliedContent.pomodoro
            else {
                pomodoroDiagnostic += " 見送り=lastAppliedなし"
                continue
            }
            let state = entry.state
            let score = pomodoroScore(
                mode: mode,
                phase: state.phase,
                isPaused: state.isPaused)
            pomodoroDiagnostic +=
                " score\(Int(score))"
                + "/stale\(staleSummary(entry.staleDate))"
            jobs.append(RefreshJob(
                kind: .pomodoro,
                label: "ポモドーロ",
                score: score,
                staleDate: entry.staleDate,
                isIdentical: entry.relevanceScore == score
                    && activity.content.state == state
                    && activity.content.staleDate == entry.staleDate
                    && activity.activityState != .stale,
                send: {
                    await activity.update(ActivityContent(
                        state: state,
                        staleDate: entry.staleDate,
                        relevanceScore: score))
                }))
        }
        diagnostics.append(pomodoroDiagnostic)

        let startedActivities =
            Activity<StartedEntryLiveActivityAttributes>.activities
        var startedDiagnostic =
            "開始中[\(stateSummary(startedActivities))]"
        let started = startedActivities
            .filter { isLive($0) }
            .sorted {
                if $0.content.state.startedAt != $1.content.state.startedAt {
                    return $0.content.state.startedAt > $1.content.state.startedAt
                }
                return $0.attributes.entryID < $1.attributes.entryID
            }
        for (rank, activity) in started.enumerated() {
            guard let entry = LiveActivityLastAppliedContent
                .startedByEntryID[activity.attributes.entryID]
            else {
                startedDiagnostic += " 見送り=lastAppliedなし"
                continue
            }
            let score = startedScore(mode: mode, rank: rank)
            startedDiagnostic +=
                " score\(Int(score))"
                + "/stale\(staleSummary(entry.staleDate))"
            jobs.append(RefreshJob(
                kind: .startedEntry,
                label: "開始中",
                score: score,
                staleDate: entry.staleDate,
                isIdentical: entry.relevanceScore == score
                    && activity.content.state == entry.state
                    && activity.content.staleDate == entry.staleDate
                    && activity.activityState != .stale,
                send: {
                    await activity.update(ActivityContent(
                        state: entry.state,
                        staleDate: entry.staleDate,
                        relevanceScore: score))
                }))
        }
        diagnostics.append(startedDiagnostic)

        let remainingActivities =
            Activity<RemainingLiveActivityAttributes>.activities
        var remainingDiagnostic =
            "未完了[\(stateSummary(remainingActivities))]"
        for activity in remainingActivities where isLive(activity) {
            guard let entry =
                LiveActivityLastAppliedContent.remaining
            else {
                remainingDiagnostic += " 見送り=lastAppliedなし"
                continue
            }
            let score = remainingScore(mode: mode)
            remainingDiagnostic +=
                " score\(Int(score))"
                + "/stale\(staleSummary(entry.staleDate))"
            jobs.append(RefreshJob(
                kind: .remainingTasks,
                label: "未完了",
                score: score,
                staleDate: entry.staleDate,
                isIdentical: entry.relevanceScore == score
                    && activity.content.state == entry.state
                    && activity.content.staleDate == entry.staleDate
                    && activity.activityState != .stale,
                send: {
                    await activity.update(ActivityContent(
                        state: entry.state,
                        staleDate: entry.staleDate,
                        relevanceScore: score))
                }))
        }
        diagnostics.append(remainingDiagnostic)

        // The front kind is the first kind in priority order
        // that can actually be re-sent. A live kind without a
        // last-applied record cannot be re-sent (see above);
        // the diagnostic line shows that skip.
        let frontKind = kindOrder.first { kind in
            jobs.contains { $0.kind == kind }
        }
        let orderedJobs: [RefreshJob]
        if foregroundReassert {
            // Back-to-front, so the front kind is sent last.
            orderedJobs = jobs.sorted {
                let left = kindOrder.firstIndex(of: $0.kind) ?? 0
                let right = kindOrder.firstIndex(of: $1.kind) ?? 0
                if left != right { return left > right }
                return $0.score > $1.score
            }
        } else {
            orderedJobs = jobs
        }

        var sent: [String] = []
        var skipped: [String] = []
        for job in orderedJobs {
            if foregroundReassert,
               job.kind != frontKind,
               job.isIdentical {
                skipped.append("\(job.label)=同一内容")
                continue
            }
            await job.send()
            sent.append(job.label)
        }

        PomodoroDiagnostic.recordIfChanged(
            key: "liveActivityRefresh",
            "LA再送 \(foregroundReassert ? "前面復帰" : "通常")"
            + " 優先=\(mode.rawValue)"
            + " 前面=\(frontKind.map(kindLabel) ?? "なし")"
            + " 許可=\(ActivityAuthorizationInfo().areActivitiesEnabled ? "あり" : "なし")"
            + " 送信=[\(sent.joined(separator: ","))]"
            + " 見送り=[\(skipped.joined(separator: ","))]"
            + " " + diagnostics.joined(separator: " "))
    }
}

/// The content each manager last applied to its activity.
/// `activity.content` can still hold the previous state and
/// stale date right after an update, so re-sending it (the
/// relevance refresh below) would put the old display or the
/// old stale date back — a changed name character limit or a
/// paused Pomodoro looked unchanged. The refresh therefore
/// re-sends the last applied content and stale date together.
/// All access happens under `LiveActivitySyncGate`, except the
/// managers recording what they just applied inside the gate.
enum LiveActivityLastAppliedContent {
    struct Entry<State> {
        var state: State
        var staleDate: Date?
        /// Relevance last applied with this content, so the
        /// foreground re-assertion can tell an identical
        /// re-send from a relevance change.
        var relevanceScore: Double?
    }

    static var pomodoro:
        Entry<PomodoroLiveActivityAttributes.ContentState>?
    static var startedByEntryID:
        [String: Entry<StartedEntryLiveActivityAttributes.ContentState>] = [:]
    static var remaining:
        Entry<RemainingLiveActivityAttributes.ContentState>?
}

/// Serialises Live Activity reconciliation across the three
/// managers in this process, so a start/end transition and the
/// relevance refresh that follows it cannot interleave with
/// another manager's update and resurrect stale content.
actor LiveActivitySyncGate {
    static let shared = LiveActivitySyncGate()

    private var isLocked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private init() {}

    func acquire() async {
        if !isLocked {
            isLocked = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty {
            isLocked = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}

/// The display-reconciliation steps all three Live Activity
/// kinds share: ending everything when disabled / empty,
/// clearing activities the system already ended (eight-hour
/// limit; they ignore updates and are gone from the Dynamic
/// Island while possibly remaining on the Lock Screen),
/// ending duplicates, updating only when content, relevance,
/// stale state or stale date changed, requesting a fresh
/// activity when none is live and activities are authorised,
/// and re-asserting Dynamic Island priority afterwards.
/// What each kind shows (content, relevance, stale date,
/// selection) stays with its manager, as do its own
/// last-applied records: `recordApplied` / `onCleared` only
/// maintain `LiveActivityLastAppliedContent`, which the
/// priority refresh re-sends, so they run before it.
/// Callers must hold `LiveActivitySyncGate`.
enum LiveActivityReconciler {
    enum Outcome {
        /// A live activity already showed this content.
        /// `cleaned` is true when ended / duplicate activities
        /// were ended along the way.
        case unchanged(cleaned: Bool)
        case updated
        case started
        /// No live activity and activities are not authorised.
        case notAuthorized(cleaned: Bool)
        /// Requesting a fresh activity was rejected (for
        /// example from a widget extension); the next app
        /// sync retries.
        case startFailed(cleaned: Bool)

        /// Whether anything was created, updated or ended,
        /// as the started-entry manager reports it. A failed
        /// start reports false even when cleanup happened,
        /// matching that manager's previous behaviour.
        var changed: Bool {
            switch self {
            case .unchanged(let cleaned),
                 .notAuthorized(let cleaned):
                return cleaned
            case .updated, .started:
                return true
            case .startFailed:
                return false
            }
        }
    }

    /// Ends every activity of the kind. Returns whether any
    /// existed; priority is re-asserted only then, so the
    /// next kind moves to the front.
    @discardableResult
    static func endAll<Attributes: ActivityAttributes>(
        _ attributes: Attributes.Type,
        diagnosticLabel: String = "LA",
        deferPriorityRefresh: Bool = false,
        onCleared: () -> Void = {}
    ) async -> Bool {
        let activities = Activity<Attributes>.activities
        for activity in activities {
            await activity.end(
                ActivityContent(
                    state: activity.content.state, staleDate: nil),
                dismissalPolicy: .immediate)
        }
        onCleared()
        if !activities.isEmpty {
            PomodoroDiagnostic.recordIfChanged(
                key: "laEndAll-\(diagnosticLabel)",
                "LA終了 \(diagnosticLabel) 件数\(activities.count)")
        }
        if !activities.isEmpty, !deferPriorityRefresh {
            await LiveActivityDynamicIslandPriority
                .refreshAllWhileLocked()
        }
        return !activities.isEmpty
    }

    static func reconcile<Attributes: ActivityAttributes>(
        diagnosticLabel: String = "LA",
        attributes: Attributes,
        content: Attributes.ContentState,
        staleDate: Date?,
        relevanceScore: Double,
        lastAppliedRelevanceScore: Double?,
        needsUpdate: (Activity<Attributes>) -> Bool = { _ in false },
        refreshWhenUnchangedButCleaned: Bool = false,
        deferPriorityRefresh: Bool = false,
        recordApplied: (Activity<Attributes>) -> Void = { _ in },
        onCleared: () -> Void = {},
        onUnchanged: (Activity<Attributes>) -> Void = { _ in },
        onWillUpdate: (Activity<Attributes>) -> Void = { _ in },
        onStarted: () -> Void = {},
        onStartFailed: (Error) -> Void = { _ in }
    ) async -> Outcome {
        let activities = Activity<Attributes>.activities
        let liveActivities = activities.filter {
            LiveActivityDynamicIslandPriority.isLive($0)
        }
        var cleaned = false
        for ended in activities where !liveActivities.contains(
            where: { $0.id == ended.id }) {
            await ended.end(
                ActivityContent(
                    state: ended.content.state, staleDate: nil),
                dismissalPolicy: .immediate)
            cleaned = true
        }
        if liveActivities.isEmpty, !activities.isEmpty {
            onCleared()
        }
        if cleaned {
            PomodoroDiagnostic.recordIfChanged(
                key: "laCleaned-\(diagnosticLabel)",
                "LA掃除 \(diagnosticLabel)"
                + " 全\(activities.count)件"
                + "/live\(liveActivities.count)件")
        }
        let activityContent = ActivityContent(
            state: content,
            staleDate: staleDate,
            relevanceScore: relevanceScore)
        if let activity = liveActivities.first {
            // Each kind has one activity; end duplicates.
            for duplicate in liveActivities.dropFirst() {
                await duplicate.end(
                    ActivityContent(
                        state: duplicate.content.state,
                        staleDate: nil),
                    dismissalPolicy: .immediate)
                cleaned = true
            }
            if cleaned {
                PomodoroDiagnostic.recordIfChanged(
                    key: "laCleaned-\(diagnosticLabel)",
                    "LA掃除 \(diagnosticLabel)"
                    + " 全\(activities.count)件"
                    + "/live\(liveActivities.count)件")
            }
            // A stale activity, or one whose stale date has
            // moved, is updated even when the content itself
            // is unchanged; otherwise it stays stale and can
            // drop out of the Dynamic Island while remaining
            // on the Lock Screen.
            guard activity.content.state != content
                    || lastAppliedRelevanceScore != relevanceScore
                    || activity.activityState == .stale
                    || activity.content.staleDate != staleDate
                    || needsUpdate(activity) else {
                // The activity already shows this content
                // (possibly applied by another process, for
                // example the widget extension). Record it as
                // the last applied content anyway: otherwise
                // this process keeps an older value and the
                // priority refresh re-sends that stale content
                // over the current display, which could bring
                // back a non-empty list or old 0件のとき
                // Dynamic Island settings.
                recordApplied(activity)
                onUnchanged(activity)
                if !deferPriorityRefresh, cleaned,
                   refreshWhenUnchangedButCleaned {
                    await LiveActivityDynamicIslandPriority
                        .refreshAllWhileLocked()
                }
                return .unchanged(cleaned: cleaned)
            }
            onWillUpdate(activity)
            await activity.update(activityContent)
            recordApplied(activity)
            // A content-only update does not change which
            // kind is in front. Re-sending every activity
            // after each one flooded ActivityKit (the
            // Pomodoro screen syncs often) and could leave
            // the Dynamic Island blank while the Lock Screen
            // still showed the activity. Priority is only
            // re-asserted when relevance changed or an
            // ended/duplicate activity was cleaned up.
            if !deferPriorityRefresh,
               cleaned
                || lastAppliedRelevanceScore != relevanceScore {
                await LiveActivityDynamicIslandPriority
                    .refreshAllWhileLocked()
            }
            return .updated
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            PomodoroDiagnostic.recordIfChanged(
                key: "laNotAuthorized-\(diagnosticLabel)",
                "LA開始見送り \(diagnosticLabel) 許可なし"
                + " 全\(activities.count)件")
            if cleaned, !deferPriorityRefresh {
                await LiveActivityDynamicIslandPriority
                    .refreshAllWhileLocked()
            }
            return .notAuthorized(cleaned: cleaned)
        }
        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: activityContent,
                pushType: nil)
            recordApplied(activity)
            onStarted()
            if !deferPriorityRefresh {
                await LiveActivityDynamicIslandPriority
                    .refreshAllWhileLocked()
            }
            return .started
        } catch {
            // Domain/code only: no titles or URLs in diagnostics.
            let nsError = error as NSError
            PomodoroDiagnostic.recordIfChanged(
                key: "laStartFailed-\(diagnosticLabel)",
                "LA開始失敗 \(diagnosticLabel)"
                + " \(nsError.domain)/\(nsError.code)"
                + " 許可=\(ActivityAuthorizationInfo().areActivitiesEnabled ? "あり" : "なし")")
            onStartFailed(error)
            if cleaned, !deferPriorityRefresh {
                await LiveActivityDynamicIslandPriority
                    .refreshAllWhileLocked()
            }
            return .startFailed(cleaned: cleaned)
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
    private var lastAppliedRelevanceScore: Double?
    private var lastAppliedStateUpdatedAt: Date?

    private init() {}

    /// Fire-and-forget entry point used by the shared Pomodoro store,
    /// including widget intents. Starting an activity from a widget
    /// extension is not guaranteed by iOS; if that request is rejected,
    /// the next app launch/foreground sync starts it instead.
    static func sync(
        state: PomodoroState,
        settings: PomodoroSettings,
        displayContext: PomodoroLiveActivityDisplayContext? = nil,
        source: String = "その他"
    ) {
        Task {
            await shared.syncNow(
                state: state,
                settings: settings,
                displayContext: displayContext,
                source: source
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
        displayContext: PomodoroLiveActivityDisplayContext? = nil,
        source: String = "その他"
    ) async {
        await shared.syncNow(
            state: PomodoroStore.loadEffectiveState(),
            settings: PomodoroStore.loadSettings(),
            displayContext: displayContext,
            source: source
        )
    }

    /// Awaited variant with an explicit state/settings pair,
    /// for the sync coordinator, which has already calculated
    /// the current phase.
    static func syncAndWait(
        state: PomodoroState,
        settings: PomodoroSettings,
        displayContext: PomodoroLiveActivityDisplayContext? = nil,
        source: String = "その他"
    ) async {
        await shared.syncNow(
            state: state,
            settings: settings,
            displayContext: displayContext,
            source: source
        )
    }

    private func syncNow(
        state: PomodoroState,
        settings: PomodoroSettings,
        displayContext: PomodoroLiveActivityDisplayContext?,
        source: String
    ) async {
        await LiveActivitySyncGate.shared.acquire()
        await syncNowWhileLocked(
            state: state,
            settings: settings,
            displayContext: displayContext,
            source: source
        )
        await LiveActivitySyncGate.shared.release()
    }

    /// Foreground-return variant: the caller already holds
    /// `LiveActivitySyncGate` across the Pomodoro, started-entry
    /// and remaining syncs, so this must not acquire it again.
    /// Priority re-assertion is deferred to the caller's single
    /// refresh after all three syncs.
    static func syncAndWaitWhileLocked(
        state: PomodoroState,
        settings: PomodoroSettings,
        displayContext: PomodoroLiveActivityDisplayContext? = nil,
        source: String = "その他",
        deferPriorityRefresh: Bool = false
    ) async {
        await shared.syncNowWhileLocked(
            state: state,
            settings: settings,
            displayContext: displayContext,
            source: source,
            deferPriorityRefresh: deferPriorityRefresh
        )
    }

    private func syncNowWhileLocked(
        state: PomodoroState,
        settings: PomodoroSettings,
        displayContext: PomodoroLiveActivityDisplayContext?,
        source: String,
        deferPriorityRefresh: Bool = false
    ) async {
        // The in-app screen syncs every second; log only operation
        // sources and actual changes so the log stays readable.
        let isOperationSource = source != "その他"
            && source != "ポモドーロ画面"
        if isOperationSource || state.updatedAt != lastAppliedStateUpdatedAt {
            PomodoroDiagnostic.record(
                "同期 \(source) 状態=\(PomodoroDiagnostic.summary(state))")
        }
        // Fire-and-forget sync tasks can be scheduled out of order.
        // Never let an older idle/ended state end a newer session.
        if let lastAppliedStateUpdatedAt,
           state.updatedAt < lastAppliedStateUpdatedAt {
            PomodoroDiagnostic.record(
                "同期見送り \(source) 古い状態のため")
            return
        }
        lastAppliedStateUpdatedAt = state.updatedAt

        guard settings.effectivePomodoroLiveActivityEnabled, state.phase != .idle else {
            lastAppliedContent = nil
            lastAppliedEnabled = settings.effectivePomodoroLiveActivityEnabled
            lastAppliedRelevanceScore = nil
            let activities = Activity<PomodoroLiveActivityAttributes>.activities
            PomodoroDiagnostic.recordIfChanged(
                key: "laDisabled-pomodoro",
                "LA無効/待機 ポモドーロ"
                + " 有効=\(settings.effectivePomodoroLiveActivityEnabled ? "あり" : "なし")"
                + " 段階=\(state.phase.rawValue)"
                + " Activity\(activities.count)件")
            if !activities.isEmpty {
                PomodoroDiagnostic.record(
                    "同期 \(source) Live Activity終了 \(activities.count)件")
            }
            // Pomodoro ended: the next kind in the current
            // priority order moves to the front automatically.
            await LiveActivityReconciler.endAll(
                PomodoroLiveActivityAttributes.self,
                diagnosticLabel: "ポモドーロ",
                deferPriorityRefresh: deferPriorityRefresh,
                onCleared: {
                    LiveActivityLastAppliedContent.pomodoro = nil
                })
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
            photo: context.photo,
            dynamicIslandDisplayRaw:
                settings.pomodoroDynamicIslandDisplay.rawValue,
            // Always the current setting (see fromSnapshot).
            appLockDisplayRaw: AppLockStore.surfaceConfig()
                .effectiveWidgetDisplay.rawValue,
            lockCharacterSizeRaw:
                settings.pomodoroLockCharacterSize.rawValue,
            autoStartBreakAfterFocus:
                settings.autoStartBreakAfterFocus,
            autoStartFocusAfterBreak:
                settings.autoStartFocusAfterBreak,
            focusMinutes: settings.focusMinutes,
            breakMinutes: settings.breakMinutes,
            longBreakEvery: settings.longBreakEvery,
            longBreakMinutes: settings.longBreakMinutes
        )
        let staleDate = state.phase.isRunningPhase && !state.isPaused
            ? state.endsAt
            : nil
        let relevanceScore = LiveActivityDynamicIslandPriority.pomodoroScore(
            mode: settings.dynamicIslandPriorityMode,
            phase: state.phase,
            isPaused: state.isPaused
        )
        let extraNeedsUpdate = lastAppliedEnabled != true
            || lastAppliedContent != content
        let outcome = await LiveActivityReconciler.reconcile(
            diagnosticLabel: "ポモドーロ",
            attributes: PomodoroLiveActivityAttributes(),
            content: content,
            staleDate: staleDate,
            relevanceScore: relevanceScore,
            lastAppliedRelevanceScore: lastAppliedRelevanceScore,
            needsUpdate: { _ in extraNeedsUpdate },
            deferPriorityRefresh: deferPriorityRefresh,
            recordApplied: { _ in
                LiveActivityLastAppliedContent.pomodoro =
                    .init(state: content, staleDate: staleDate,
                          relevanceScore: relevanceScore)
            },
            onCleared: {
                LiveActivityLastAppliedContent.pomodoro = nil
            },
            onUnchanged: { activity in
                if isOperationSource {
                    PomodoroDiagnostic.record(
                        "同期見送り \(source) 内容が同じため"
                        + " 表示中=\(activity.content.state.phaseRaw)"
                        + "/\(activity.content.state.isPaused ? "停止中" : "実行中")")
                }
            },
            onWillUpdate: { activity in
                PomodoroDiagnostic.record(
                    "同期 \(source) Live Activity更新"
                    + " 表示中=\(activity.content.state.phaseRaw)"
                    + "/\(activity.content.state.isPaused ? "停止中" : "実行中")"
                    + " → \(content.phaseRaw)"
                    + "/\(content.isPaused ? "停止中" : "実行中")")
            },
            onStarted: {
                PomodoroDiagnostic.record(
                    "同期 \(source) Live Activity開始 \(content.phaseRaw)")
            },
            onStartFailed: { error in
                PomodoroDiagnostic.record(
                    "同期 \(source) Live Activity開始失敗 \(error)")
            })
        switch outcome {
        case .updated, .started:
            lastAppliedContent = content
            lastAppliedEnabled = true
            lastAppliedRelevanceScore = relevanceScore
        case .notAuthorized, .startFailed:
            // A widget extension may not be allowed to start
            // the activity. Leave lastAppliedContent unset so
            // opening the app retries with the same state.
            lastAppliedContent = nil
            lastAppliedEnabled = true
            lastAppliedRelevanceScore = nil
        case .unchanged:
            // The live activity already shows this content;
            // remember it so the next periodic sync does not
            // send the same update again.
            lastAppliedContent = content
            lastAppliedEnabled = true
            lastAppliedRelevanceScore = relevanceScore
        }
    }

}
#endif
