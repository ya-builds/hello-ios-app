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
           var last = StoredJSON.load(
               WatchSnapshot.self, key: lastSnapshotKey,
               defaults: .standard) {
            // Same content apart from the generation time:
            // the Watch already has this. Explicit requests
            // and session activation pass force, so a Watch
            // that lost its copy still gets it then.
            last.generatedAt = snapshot.generatedAt
            if last == snapshot { return }
        }
        StoredJSON.save(
            snapshot, key: lastSnapshotKey, defaults: .standard)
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
        guard let snapshot = StoredJSON.load(
                WatchSnapshot.self, key: lastSnapshotKey,
                defaults: .standard) else {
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
        StoredJSON.load(
            [WatchAction].self, key: pendingActionsKey,
            defaults: .standard) ?? []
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
        StoredJSON.save(
            pending, key: pendingActionsKey, defaults: .standard)
        NotificationCenter.default.post(name: Self.actionReceivedNotification, object: nil)
        // Apply right away in the background and rebuild badge and
        // notifications, instead of waiting for the next launch.
        // When the app is active ContentView applies it instead.
        Task { @MainActor in
            await BackgroundHomeUpdater.runIfAppNotActive()
        }
    }
}


/// The one Watch candidate assembly, shared by the foreground
/// snapshot (ContentView) and the background publisher
/// (BackgroundActions): remaining sites in the current sort
/// mode, then tasks, then sites; 直近順 mixes tasks and sites
/// through the shared near rule. Callers still choose the
/// pools (today's targets versus everything, optional sites),
/// because the foreground and background reach those pools
/// differently; everything from the pools onward is this one
/// path, so the Watch order cannot drift between them.
@MainActor
enum WatchEntryBuilder {
    static func entries(
        sitePool: [LinkItem],
        taskPool: [TaskCardData],
        sortMode: String,
        linkStore: LinkStore,
        dayBoundaryMinutes: Int
    ) -> [WatchEntry] {
        let remainingSites = sitePool.filter {
            !$0.isDoneToday && !$0.isSkippedToday
                && linkStore.isShownInAll(tags: $0.tagNames)
        }
        let sortedSites: [LinkItem]
        switch sortMode {
        case "recent":
            sortedSites = remainingSites.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast)
            }
        case "oldestChecked":
            sortedSites = remainingSites.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return ($0.lastCheckedAt ?? .distantPast) < ($1.lastCheckedAt ?? .distantPast)
            }
        case "name":
            sortedSites = remainingSites.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        case "added":
            sortedSites = remainingSites.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast)
            }
        default:
            let order = Dictionary(uniqueKeysWithValues: linkStore.sortedItems.enumerated().map { ($1.id, $0) })
            sortedSites = remainingSites.sorted { (order[$0.id] ?? 0) < (order[$1.id] ?? 0) }
        }
        let boundary = DayBoundary(minutes: dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: Date())
        let taskCandidates = taskPool.filter(\.isRemainingToday).map { card in
            WatchEntryOrderingCandidate(
                entry: WatchEntry(
                    id: "task-\(card.id.uuidString)",
                    kind: "task",
                    title: card.effective.text,
                    memo: card.effective.memo,
                    tag: card.effective.tag,
                    startedAt: card.occurrence.startedAt,
                    estimateMinutes: card.effective.estimateMinutes,
                    startTimeText: card.effective.hasStartTime
                        ? card.effective.timeText : nil),
                scheduledStartAt: card.effective.scheduledStartDate(
                    effectiveDay: card.occurrence.effectiveDay,
                    boundary: boundary),
                deadlineAt: card.effective.deadlineDate(
                    effectiveDay: card.occurrence.effectiveDay,
                    boundary: boundary),
                isCandidate: card.occurrence.startedAt == nil)
        }
        let siteCandidates = sortedSites.map { item in
            WatchEntryOrderingCandidate(
                entry: WatchEntry(
                    id: "site-\(item.id.uuidString)",
                    kind: "site",
                    title: item.title,
                    memo: item.memo ?? "",
                    tag: item.tagNames.first ?? "",
                    startedAt: item.isStartedToday ? item.startedAt : nil,
                    estimateMinutes: item.estimateMinutes,
                    startTimeText: item.startTimeText),
                scheduledStartAt: item.scheduledStart(
                    on: logicalToday, boundary: boundary),
                deadlineAt: nil,
                isCandidate: !item.isStartedToday && item.hasStartTime)
        }
        let candidates = taskCandidates + siteCandidates
        if sortMode == "near" {
            let settings = PomodoroStore.loadSettings()
            return WatchEntryOrdering.nearOrdered(
                candidates,
                rangeMinutes: settings.remainingNearMinutes,
                priority: settings.remainingNearPriority)
        }
        return candidates.map(\.entry)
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
