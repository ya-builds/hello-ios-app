import Foundation

// MARK: - Done history

/// One past completion, kept so the record calendar can search
/// 「いつ何を済みにしたか」 by site/task name. Sites only keep
/// their latest `doneAt`, so without this list yesterday's site
/// completion would be overwritten by today's. The name is a
/// snapshot, so the history stays readable after a rename or
/// deletion. `logicalDay` is the calendar date of the logical
/// day (day-boundary aware), matching the record calendar.
struct DoneHistoryEntry: Identifiable, Codable, Equatable {
    enum Kind: String, Codable {
        case site
        case task
    }

    var id: UUID
    var kind: Kind
    /// Site ID, or task occurrence ID.
    var sourceID: UUID
    var name: String
    var logicalDay: Date
    var completedAt: Date
    /// False when only the day is known (seeded from an old task
    /// occurrence with no completion time). Optional so older
    /// history and backups still decode; missing is treated as
    /// known unless `completedAt` is exactly midnight, which is
    /// how unknown times were seeded before this flag existed.
    var completedAtKnown: Bool? = nil

    init(id: UUID = UUID(), kind: Kind, sourceID: UUID, name: String,
         logicalDay: Date, completedAt: Date, completedAtKnown: Bool? = nil) {
        self.id = id
        self.kind = kind
        self.sourceID = sourceID
        self.name = name
        self.logicalDay = Calendar.current.startOfDay(for: logicalDay)
        self.completedAt = completedAt
        self.completedAtKnown = completedAtKnown
    }

    var hasKnownCompletedTime: Bool {
        if let completedAtKnown { return completedAtKnown }
        return completedAt != Calendar.current.startOfDay(for: completedAt)
    }

    /// Same completion recorded twice (e.g. a queued widget action
    /// applied again, or a backup merged twice).
    func isSameCompletion(as other: DoneHistoryEntry) -> Bool {
        kind == other.kind && sourceID == other.sourceID
            && Calendar.current.isDate(logicalDay, inSameDayAs: other.logicalDay)
    }
}

/// Storage for done history. Plain UserDefaults like the day
/// records; functions are nonisolated (with a lock around each
/// read-modify-write) because notification actions record
/// completions without a live store.
enum DoneHistoryStore {
    private static let key = "pocketLink.doneHistory.v1"
    private static let seededKey = "pocketLink.doneHistorySeeded.v1"
    private static let lock = NSLock()

    static func load() -> [DoneHistoryEntry] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    private static func loadLocked() -> [DoneHistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([DoneHistoryEntry].self, from: data)
        else { return [] }
        return decoded
    }

    private static func saveLocked(_ entries: [DoneHistoryEntry]) {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// Records a completion. Recording the same site/task for the
    /// same logical day again replaces the entry instead of
    /// duplicating it.
    static func record(kind: DoneHistoryEntry.Kind, sourceID: UUID,
                       name: String, at date: Date) {
        let entry = DoneHistoryEntry(
            kind: kind, sourceID: sourceID, name: name,
            logicalDay: DayBoundary.logicalDate(for: date),
            completedAt: date,
            completedAtKnown: true)
        lock.lock()
        defer { lock.unlock() }
        var entries = loadLocked()
        entries.removeAll { $0.isSameCompletion(as: entry) }
        entries.append(entry)
        saveLocked(entries)
    }

    /// Removes the entry for one logical day, when a completion
    /// is undone (reopened, skipped, or started again).
    static func remove(kind: DoneHistoryEntry.Kind, sourceID: UUID,
                       logicalDay: Date) {
        lock.lock()
        defer { lock.unlock() }
        var entries = loadLocked()
        let before = entries.count
        entries.removeAll {
            $0.kind == kind && $0.sourceID == sourceID
                && Calendar.current.isDate($0.logicalDay, inSameDayAs: logicalDay)
        }
        if entries.count != before { saveLocked(entries) }
    }

    /// Removes every entry for a source (a deleted task
    /// occurrence).
    static func removeAll(kind: DoneHistoryEntry.Kind, sourceID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        var entries = loadLocked()
        let before = entries.count
        entries.removeAll { $0.kind == kind && $0.sourceID == sourceID }
        if entries.count != before { saveLocked(entries) }
    }

    /// One-time seed from what was already recorded before this
    /// history existed: each site's latest done date and every
    /// completed task occurrence. Older site completions than the
    /// latest one were never kept, so they cannot be recovered.
    static func seedIfNeeded(sites: [(id: UUID, name: String, doneAt: Date?)],
                             tasks: [(occurrenceID: UUID, name: String,
                                      scheduledDay: Date, completedAt: Date?)]) {
        lock.lock()
        defer { lock.unlock() }
        guard !UserDefaults.standard.bool(forKey: seededKey) else { return }
        var entries = loadLocked()
        func add(_ entry: DoneHistoryEntry) {
            if !entries.contains(where: { $0.isSameCompletion(as: entry) }) {
                entries.append(entry)
            }
        }
        for site in sites {
            guard let doneAt = site.doneAt else { continue }
            add(DoneHistoryEntry(kind: .site, sourceID: site.id, name: site.name,
                                 logicalDay: DayBoundary.logicalDate(for: doneAt),
                                 completedAt: doneAt))
        }
        for task in tasks {
            let completedAt = task.completedAt ?? task.scheduledDay
            add(DoneHistoryEntry(kind: .task, sourceID: task.occurrenceID,
                                 name: task.name,
                                 logicalDay: task.scheduledDay,
                                 completedAt: completedAt,
                                 completedAtKnown: task.completedAt != nil))
        }
        saveLocked(entries)
        UserDefaults.standard.set(true, forKey: seededKey)
    }

    /// Replaces the whole history (backup import with 置換).
    static func replaceAll(_ entries: [DoneHistoryEntry]) {
        lock.lock()
        defer { lock.unlock() }
        saveLocked(entries)
        UserDefaults.standard.set(true, forKey: seededKey)
    }

    /// Merges imported entries in, keeping current ones on a
    /// same-completion conflict unless `overwriteConflicts`.
    static func merge(_ imported: [DoneHistoryEntry], overwriteConflicts: Bool) {
        lock.lock()
        defer { lock.unlock() }
        var entries = loadLocked()
        for entry in imported {
            if let index = entries.firstIndex(where: { $0.isSameCompletion(as: entry) }) {
                if overwriteConflicts { entries[index] = entry }
            } else {
                entries.append(entry)
            }
        }
        saveLocked(entries)
        UserDefaults.standard.set(true, forKey: seededKey)
    }
}
