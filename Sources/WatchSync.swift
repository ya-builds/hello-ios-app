import Foundation
import WatchConnectivity

/// iPhone side of the Apple Watch sync.
///
/// The iPhone publishes the latest remaining-items snapshot as the
/// WatchConnectivity application context (latest value wins, delivered
/// when the Watch wakes) and also sends it as a message when both apps
/// are reachable. Done/skip actions from the Watch arrive as messages
/// (immediate) and/or transferred user info (queued by the system until
/// delivery); duplicates are dropped by action ID. Received actions are
/// queued in UserDefaults and applied by ContentView, so an action that
/// arrives while the app is in the background is applied on next launch
/// or foreground instead of being lost.
@MainActor
final class WatchSyncManager: NSObject, ObservableObject {
    static let shared = WatchSyncManager()

    static let actionReceivedNotification = Notification.Name("pocketLink.watchActionReceived")
    static let snapshotRequestedNotification = Notification.Name("pocketLink.watchSnapshotRequested")

    private let pendingActionsKey = "pocketLink.watchPendingActions.v1"
    private let processedActionIDsKey = "pocketLink.watchProcessedActionIDs.v1"
    private let lastSnapshotKey = "pocketLink.watchLastSnapshot.v1"
    private let lastRemainingCountKey = "pocketLink.watchLastRemainingCount.v1"

    private override init() {
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        if session.activationState != .activated {
            session.activate()
        }
    }

    func publish(_ snapshot: WatchSnapshot, force: Bool = false) {
        // Always attach the current Pomodoro state, so republishing
        // the last snapshot (for example when the Watch asks while
        // the iPhone UI is not alive) cannot send a stale timer.
        var snapshot = snapshot
        snapshot.pomodoro = WatchPomodoroSnapshot(
            state: PomodoroStore.loadEffectiveState(),
            settings: PomodoroStore.loadSettings())
        if !force,
           let data = UserDefaults.standard.data(
               forKey: lastSnapshotKey),
           var last = try? JSONDecoder().decode(
               WatchSnapshot.self, from: data) {
            // Same content apart from the generation time:
            // the Watch already has this. Explicit requests
            // and session activation pass force, so a Watch
            // that lost its copy still gets it then.
            last.generatedAt = snapshot.generatedAt
            if last == snapshot { return }
        }
        if let data = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(data, forKey: lastSnapshotKey)
        }
        // Spend the limited complication-priority transfer only on the
        // transition into zero remaining items. Remembering the previous
        // count prevents repeated zero snapshots (for example on every
        // foreground refresh) from consuming the daily budget.
        let previousRemainingCount = UserDefaults.standard.object(forKey: lastRemainingCountKey) as? Int
        UserDefaults.standard.set(snapshot.entries.count, forKey: lastRemainingCountKey)
        let becameZero = (previousRemainingCount ?? 0) > 0 && snapshot.entries.isEmpty

        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired else { return }
        guard let payload = WatchPayload.encodeSnapshot(snapshot) else { return }
        if session.isWatchAppInstalled {
            try? session.updateApplicationContext(payload)
            if becameZero,
               session.isComplicationEnabled,
               session.remainingComplicationUserInfoTransfers > 0 {
                _ = session.transferCurrentComplicationUserInfo(payload)
            }
        }
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    /// Sends the current Pomodoro state to the Watch right away by
    /// republishing the last snapshot (publish always attaches the
    /// fresh Pomodoro state). Used after Pomodoro operations that
    /// happen outside ContentView (Live Activity, background
    /// shortcuts), where the changed-notification observer in the
    /// view may not be alive.
    func publishPomodoroUpdate() {
        activate()
        republishLastSnapshot()
    }

    private func republishLastSnapshot() {
        guard let data = UserDefaults.standard.data(forKey: lastSnapshotKey),
              let snapshot = try? JSONDecoder().decode(WatchSnapshot.self, from: data) else {
            NotificationCenter.default.post(name: Self.snapshotRequestedNotification, object: nil)
            return
        }
        publish(snapshot, force: true)
    }

    /// Actions received from the Watch that ContentView has not applied yet.
    func drainPendingActions() -> [WatchAction] {
        let actions = loadPendingActions()
        if !actions.isEmpty {
            UserDefaults.standard.removeObject(forKey: pendingActionsKey)
        }
        return actions
    }

    private func loadPendingActions() -> [WatchAction] {
        guard let data = UserDefaults.standard.data(forKey: pendingActionsKey),
              let decoded = try? JSONDecoder().decode([WatchAction].self, from: data) else {
            return []
        }
        return decoded
    }

    private func receive(payload: [String: Any]) {
        if payload[WatchPayload.requestSnapshotKey] != nil {
            NotificationCenter.default.post(name: Self.snapshotRequestedNotification, object: nil)
            republishLastSnapshot()
            return
        }
        guard let action = WatchPayload.decodeAction(payload) else { return }
        var processed = UserDefaults.standard.stringArray(forKey: processedActionIDsKey) ?? []
        guard !processed.contains(action.id.uuidString) else { return }
        processed.append(action.id.uuidString)
        if processed.count > 100 {
            processed.removeFirst(processed.count - 100)
        }
        UserDefaults.standard.set(processed, forKey: processedActionIDsKey)

        var pending = loadPendingActions()
        pending.append(action)
        if let data = try? JSONEncoder().encode(pending) {
            UserDefaults.standard.set(data, forKey: pendingActionsKey)
        }
        NotificationCenter.default.post(name: Self.actionReceivedNotification, object: nil)
        // Apply right away in the background and rebuild badge and
        // notifications, instead of waiting for the next launch.
        // When the app is active ContentView applies it instead.
        Task { @MainActor in
            await BackgroundHomeUpdater.runIfAppNotActive()
        }
    }
}

extension WatchSyncManager: WCSessionDelegate {
    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        guard activationState == .activated else { return }
        Task { @MainActor in
            self.republishLastSnapshot()
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.republishLastSnapshot()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            self.receive(payload: message)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        Task { @MainActor in
            self.receive(payload: userInfo)
        }
    }

    nonisolated func session(_ session: WCSession,
                             didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in
            self.receive(payload: applicationContext)
        }
    }
}
