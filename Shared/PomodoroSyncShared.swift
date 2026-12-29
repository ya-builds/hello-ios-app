#if os(iOS)
import Foundation
import WidgetKit

/// The one Pomodoro reconciliation path.
///
/// Auto-start is calculated from the stored phase end and the
/// current settings; no app code runs at the phase-end moment
/// while the app is stopped. Every entrance that can run code
/// therefore funnels through here: calculate the current phase,
/// persist it when it changed, and then bring the phase-end
/// notification, ambient sound, Live Activity, widget timelines
/// and Watch copy to that same state. Display-only surfaces
/// (widget timelines, the Live Activity content snapshot and
/// the Watch complication) carry the settings they need to
/// advance by the clock until one of these entrances runs.
enum PomodoroSyncCoordinator {
    struct Result {
        var state: PomodoroState
        var settings: PomodoroSettings
        /// The stored phase had already rolled into another
        /// phase (auto-started, or finished into an awaiting
        /// state) when this reconciliation ran.
        var changed: Bool
    }

    /// Fire-and-forget reconciliation for entrances that cannot
    /// await (screens, settings saves, foreground return).
    /// The Live Activity update is queued on its manager actor;
    /// everything else happens before returning.
    @discardableResult
    static func reconcile(
        source: String = "その他",
        forceSync: Bool = false,
        settingsChanged: Bool = false,
        displayContext: PomodoroLiveActivityDisplayContext? = nil,
        publishWatch: Bool = true
    ) -> Result {
        reconcileNow(
            source: source,
            forceSync: forceSync,
            settingsChanged: settingsChanged,
            displayContext: displayContext,
            publishWatch: publishWatch,
            syncLiveActivity: true)
    }

    /// Awaited reconciliation for intents and background work,
    /// so the Live Activity update finishes before the process
    /// may be stopped again.
    @discardableResult
    static func reconcileAndWait(
        source: String = "その他",
        forceSync: Bool = false,
        settingsChanged: Bool = false,
        displayContext: PomodoroLiveActivityDisplayContext? = nil,
        publishWatch: Bool = true
    ) async -> Result {
        let result = reconcileNow(
            source: source,
            forceSync: forceSync,
            settingsChanged: settingsChanged,
            displayContext: displayContext,
            publishWatch: publishWatch,
            syncLiveActivity: false)
        await PomodoroLiveActivityManager.syncAndWait(
            state: result.state,
            settings: result.settings,
            displayContext: displayContext,
            source: source)
        return result
    }

    /// Foreground-return variant: the caller already holds
    /// `LiveActivitySyncGate` across all three Live Activity
    /// syncs, so the Pomodoro sync must not acquire it again.
    /// Everything else follows the same reconciliation path.
    @discardableResult
    static func reconcileAndWaitWhileLocked(
        source: String = "その他",
        forceSync: Bool = false,
        settingsChanged: Bool = false,
        displayContext: PomodoroLiveActivityDisplayContext? = nil,
        publishWatch: Bool = true,
        deferPriorityRefresh: Bool = false
    ) async -> Result {
        let result = reconcileNow(
            source: source,
            forceSync: forceSync,
            settingsChanged: settingsChanged,
            displayContext: displayContext,
            publishWatch: publishWatch,
            syncLiveActivity: false)
        await PomodoroLiveActivityManager.syncAndWaitWhileLocked(
            state: result.state,
            settings: result.settings,
            displayContext: displayContext,
            source: source,
            deferPriorityRefresh: deferPriorityRefresh)
        return result
    }

    /// Manual action plus awaited reconciliation, for widget,
    /// Live Activity and shortcut intents.
    @discardableResult
    static func performAndWait(
        action: String,
        source: String
    ) async -> PomodoroState {
        let state = PomodoroStore.perform(
            action: action, synchronize: false)
        await reconcileAndWait(source: source, forceSync: true)
        return state
    }

    private static func reconcileNow(
        source: String,
        forceSync: Bool,
        settingsChanged: Bool,
        displayContext: PomodoroLiveActivityDisplayContext?,
        publishWatch: Bool,
        syncLiveActivity: Bool
    ) -> Result {
        let stored = PomodoroStore.loadState()
        let settings = PomodoroStore.loadSettings()
        // Persists the rolled-over phase (auto-started next
        // phase, long break, or awaiting state) when the
        // stored phase end has passed, chaining through as
        // many phases as elapsed.
        let state = PomodoroStore.loadEffectiveState(
            stored: stored, settings: settings)
        let changed = state != stored
        let shouldSync = changed || forceSync || settingsChanged
        if changed {
            PomodoroDiagnostic.record(
                "自動開始同期 \(source) "
                + "\(PomodoroDiagnostic.summary(stored)) → "
                + PomodoroDiagnostic.summary(state))
        }
        // Exactly one phase-end announcement: the current
        // phase's, in the kind chosen for that phase end.
        // Future phases are not pre-scheduled. This runs
        // on every reconciliation, not only on changes, so
        // a settings or notification-master change made
        // through an entrance that does not itself
        // reconcile still replaces the reservation; the
        // reservation path itself skips an unchanged
        // signature, so the per-second screen refresh does
        // not delete and re-add it.
        PomodoroStore.schedulePhaseEndAlert(for: state)
        if shouldSync {
            // Force the reload even when the widget snapshot
            // content is unchanged: the Pomodoro state and
            // auto-start settings live outside that snapshot,
            // so its change check cannot see this transition.
            WidgetCenter.shared.reloadAllTimelines()
        }
        if syncLiveActivity,
           shouldSync || displayContext != nil {
            PomodoroLiveActivityManager.sync(
                state: state,
                settings: settings,
                displayContext: displayContext,
                source: source)
        }
        #if MAIN_APP
        // Ambient sound lives in the app process. The
        // player sync is idempotent and also (re)arms its
        // phase-end work item, so it runs on every
        // reconciliation, not only on changes.
        // The Watch copy is published only as the full
        // snapshot (ContentView's changed-notification
        // path, coalesced there), not also by republishing
        // the last snapshot here: two routes sent the same
        // timer twice after every operation. `publishWatch`
        // stays in the signature for callers that already
        // published the full snapshot themselves.
        _ = publishWatch
        let syncAppSurfaces: @MainActor () -> Void = {
            PomodoroAmbientSoundPlayer.shared.sync(
                state: state, settings: settings)
        }
        // Always defer: ambient-sound start (audio session
        // activation) must not block the tap that started
        // the phase or the screen update that shows it.
        // It still runs immediately after, on the main
        // actor, in order.
        Task { @MainActor in syncAppSurfaces() }
        #endif
        return Result(state: state, settings: settings,
                      changed: changed)
    }
}
#endif
