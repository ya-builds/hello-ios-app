import Foundation

/// Snapshot of the remaining sites/tasks that the iPhone sends to the
/// Apple Watch app. The iPhone is the source of truth; the Watch only
/// displays this copy and sends done/skip actions back.
struct WatchEntry: Codable, Identifiable, Equatable {
    /// "site-<uuid>" or "task-<uuid>".
    var id: String
    /// "site" or "task".
    var kind: String
    var title: String
    var memo: String
    var tag: String
    /// Start/estimate state. Optional so older snapshots still decode.
    var startedAt: Date? = nil
    var estimateMinutes: Int? = nil
    var startTimeText: String? = nil
}

/// One Watch entry plus the times the iPhone used to order it.
/// The times themselves are not sent to the Watch; only the
/// resulting order travels in the snapshot.
struct WatchEntryOrderingCandidate {
    var entry: WatchEntry
    var scheduledStartAt: Date?
    var deadlineAt: Date?
    var isCandidate: Bool
}

enum WatchEntryOrdering {
    /// 直近順 for the Watch list, using the same shared rule as
    /// the iPhone list: started entries first in their incoming
    /// order, then near entries in priority-time order, and
    /// everything else in its incoming order behind them.
    static func nearOrdered(
        _ candidates: [WatchEntryOrderingCandidate],
        rangeMinutes: Int,
        priority: RemainingNearPriority,
        now: Date = Date()
    ) -> [WatchEntry] {
        let started = candidates.filter {
            $0.entry.startedAt != nil
        }
        let waiting = candidates.filter {
            $0.entry.startedAt == nil
        }
        return (started + NearOrdering.ordered(
            waiting,
            rangeMinutes: rangeMinutes,
            priority: priority,
            now: now,
            isCandidate: { $0.isCandidate },
            scheduledStartAt: { $0.scheduledStartAt },
            deadlineAt: { $0.deadlineAt }))
            .map(\.entry)
    }
}

/// Pomodoro state/settings as last published by the iPhone. The
/// iPhone remains the source of truth; the Watch applies its own tap
/// optimistically and the next iPhone snapshot replaces this copy.
struct WatchPomodoroSnapshot: Codable, Equatable {
    var state: PomodoroState
    var settings: PomodoroSettings
}

struct WatchSnapshot: Codable, Equatable {
    var generatedAt: Date
    /// "all" (残り全部) or "today" (今日の対象だけ).
    var scope: String
    var includeOptional: Bool
    var entries: [WatchEntry]
    /// Optional so snapshots from older iPhone versions still decode.
    var pomodoro: WatchPomodoroSnapshot? = nil
    /// Last step result checked by the iPhone. Optional so snapshots
    /// from older iPhone versions still decode.
    var healthSteps: HealthStepsDisplaySnapshot? = nil
    /// Logical-day boundary, so the steps complication can tell when
    /// its copy belongs to yesterday. Optional for older snapshots.
    var dayBoundaryMinutes: Int? = nil
    /// Today's daily note (「今日の一言＋写真」) with a small photo
    /// copy. Optional so snapshots from older versions still decode.
    var dailyNote: DailyNoteDisplaySnapshot? = nil
    /// Hide entry titles (Face ID lock setting). Optional so
    /// snapshots from older iPhone versions still decode; absent
    /// means titles show.
    var hideTitles: Bool? = nil
}

struct WatchAction: Codable, Identifiable, Equatable {
    var id: UUID
    var entryID: String
    /// Entry actions are "start", "pause", "done" or "skip".
    /// Pomodoro actions use entryID "pomodoro" and the PomodoroStore
    /// action names ("startFocus", "startBreak", "pause", "resume",
    /// "end").
    var action: String
    var createdAt: Date
    /// For Pomodoro actions, the iPhone state version the Watch saw
    /// when tapped. If the iPhone state moved on after that, the
    /// queued Watch action is stale and must not override it.
    var basePomodoroUpdatedAt: Date? = nil
}

/// Storage shared between the Watch app and its complication through an
/// App Group, so the complication count matches the Watch list even
/// before an action has synced back to the iPhone.
enum WatchSharedStore {
    static let appGroupID = "group.com.ya-builds.mainichi-chotto.watch"

    private static let snapshotKey = "watch.snapshot.v1"
    private static let actedKey = "watch.actedEntries.v1"
    private static let startedKey = "watch.startedEntries.v1"
    private static let pausedKey = "watch.pausedEntries.v1"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    static func loadSnapshot() -> WatchSnapshot? {
        guard let data = defaults.data(forKey: snapshotKey) else { return nil }
        return try? JSONDecoder().decode(WatchSnapshot.self, from: data)
    }

    static func saveSnapshot(_ snapshot: WatchSnapshot) {
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: snapshotKey)
        }
        pruneActedEntries(for: snapshot)
        pruneStartedEntries(for: snapshot)
        prunePausedEntries(for: snapshot)
    }

    /// Entry IDs the user already acted on from the Watch, with the time
    /// of the action. They stay hidden until the iPhone snapshot no
    /// longer contains them.
    static func loadActedEntries() -> [String: Date] {
        guard let data = defaults.data(forKey: actedKey),
              let decoded = try? JSONDecoder().decode([String: Date].self, from: data) else {
            return [:]
        }
        return decoded
    }

    static func saveActedEntries(_ acted: [String: Date]) {
        if let data = try? JSONEncoder().encode(acted) {
            defaults.set(data, forKey: actedKey)
        }
    }

    static func markActed(entryID: String, at date: Date = Date()) {
        var acted = loadActedEntries()
        acted[entryID] = date
        saveActedEntries(acted)
    }

    static func loadStartedEntries() -> [String: Date] {
        guard let data = defaults.data(forKey: startedKey),
              let decoded = try? JSONDecoder().decode([String: Date].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func saveStartedEntries(_ started: [String: Date]) {
        if let data = try? JSONEncoder().encode(started) {
            defaults.set(data, forKey: startedKey)
        }
    }

    static func markStarted(entryID: String, at date: Date = Date()) {
        var paused = loadPausedEntries()
        if paused.removeValue(forKey: entryID) != nil {
            savePausedEntries(paused)
        }
        var started = loadStartedEntries()
        if let existing = started[entryID], existing <= date { return }
        started[entryID] = date
        saveStartedEntries(started)
    }

    /// Entries paused from the Watch. The iPhone completes the paused
    /// occurrence and creates a separate remaining task, so until the
    /// next snapshot arrives this only stops the stale copy in the
    /// current snapshot from still looking started.
    static func loadPausedEntries() -> [String: Date] {
        guard let data = defaults.data(forKey: pausedKey),
              let decoded = try? JSONDecoder().decode([String: Date].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func savePausedEntries(_ paused: [String: Date]) {
        if let data = try? JSONEncoder().encode(paused) {
            defaults.set(data, forKey: pausedKey)
        }
    }

    static func markPaused(entryID: String, at date: Date = Date()) {
        var started = loadStartedEntries()
        if started.removeValue(forKey: entryID) != nil {
            saveStartedEntries(started)
        }
        var paused = loadPausedEntries()
        paused[entryID] = date
        savePausedEntries(paused)
    }

    private static func prunePausedEntries(for snapshot: WatchSnapshot) {
        var paused = loadPausedEntries()
        guard !paused.isEmpty else { return }
        let entriesByID = Dictionary(snapshot.entries.map { ($0.id, $0) },
                                     uniquingKeysWith: { first, _ in first })
        paused = paused.filter { entryID, pausedAt in
            guard let entry = entriesByID[entryID] else { return false }
            if let startedAt = entry.startedAt {
                // Keep hiding the start the user paused; a start
                // recorded after the pause is a new start and wins.
                return startedAt <= pausedAt
            }
            return snapshot.generatedAt.timeIntervalSince(pausedAt) <= 120
        }
        savePausedEntries(paused)
    }

    private static func pruneStartedEntries(for snapshot: WatchSnapshot) {
        var started = loadStartedEntries()
        guard !started.isEmpty else { return }
        let entriesByID = Dictionary(snapshot.entries.map { ($0.id, $0) },
                                     uniquingKeysWith: { first, _ in first })
        started = started.filter { entryID, startedAt in
            guard let entry = entriesByID[entryID] else { return false }
            if entry.startedAt != nil { return true }
            return snapshot.generatedAt.timeIntervalSince(startedAt) <= 120
        }
        saveStartedEntries(started)
    }

    private static func pruneActedEntries(for snapshot: WatchSnapshot) {
        var acted = loadActedEntries()
        guard !acted.isEmpty else { return }
        let presentIDs = Set(snapshot.entries.map(\.id))
        acted = acted.filter { entryID, actedAt in
            guard presentIDs.contains(entryID) else { return false }
            // A snapshot generated well after the action that still
            // contains the entry means the iPhone state wins (for
            // example the entry was reopened on the iPhone).
            return snapshot.generatedAt.timeIntervalSince(actedAt) <= 120
        }
        saveActedEntries(acted)
    }

    static func visibleEntries(snapshot: WatchSnapshot?) -> [WatchEntry] {
        guard let snapshot else { return [] }
        let acted = loadActedEntries()
        return snapshot.entries.filter { acted[$0.id] == nil }
    }

    static func remainingCount(snapshot: WatchSnapshot?) -> Int {
        visibleEntries(snapshot: snapshot).count
    }

    /// Task-only entries. The snapshot is already limited to the
    /// Watch display scope (残り全部／今日の対象だけ) by the iPhone,
    /// so filtering by kind keeps that scope while excluding sites,
    /// including optional sites.
    static func visibleTaskEntries(snapshot: WatchSnapshot?) -> [WatchEntry] {
        visibleEntries(snapshot: snapshot).filter { $0.kind == "task" }
    }

    static func taskRemainingCount(snapshot: WatchSnapshot?) -> Int {
        visibleTaskEntries(snapshot: snapshot).count
    }
}

/// WatchConnectivity payload helpers shared by the iPhone and Watch apps.
enum WatchPayload {
    static let snapshotKey = "snapshot"
    static let actionKey = "action"
    static let requestSnapshotKey = "requestSnapshot"

    static func encodeSnapshot(_ snapshot: WatchSnapshot) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(snapshot) else { return nil }
        return [snapshotKey: data]
    }

    static func decodeSnapshot(_ payload: [String: Any]) -> WatchSnapshot? {
        guard let data = payload[snapshotKey] as? Data else { return nil }
        return try? JSONDecoder().decode(WatchSnapshot.self, from: data)
    }

    static func encodeAction(_ action: WatchAction) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(action) else { return nil }
        return [actionKey: data]
    }

    static func decodeAction(_ payload: [String: Any]) -> WatchAction? {
        guard let data = payload[actionKey] as? Data else { return nil }
        return try? JSONDecoder().decode(WatchAction.self, from: data)
    }
}
