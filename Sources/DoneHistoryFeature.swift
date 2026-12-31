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
        self.completedAt = dateWithSecondsZeroed(completedAt)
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

// In an extension so the explicit initializer stays as it is;
// `encode(to:)` remains synthesized.
extension DoneHistoryEntry {
    /// Tolerant decoding: a missing or mistyped field falls back
    /// to that field's initial value only, so one broken entry
    /// does not lose the whole history. `completedAtKnown` is
    /// legitimately absent in older history/backups, so its
    /// absence is not recorded. `logicalDay` is normalised to
    /// the start of the day, the same way as the explicit
    /// initializer.
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        enum CodingKeys: String, CodingKey {
            case id, kind, sourceID, name
            case logicalDay, completedAt, completedAtKnown
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.tolerant(
            UUID.self, forKey: .id,
            default: UUID(), label: "完了履歴のID")
        kind = container.tolerant(
            Kind.self, forKey: .kind,
            default: .site, label: "完了履歴の種類")
        sourceID = container.tolerant(
            UUID.self, forKey: .sourceID,
            default: UUID(), label: "完了履歴の元のID")
        name = container.tolerant(
            String.self, forKey: .name,
            default: "", label: "完了履歴の名前")
        logicalDay = Calendar.current.startOfDay(for: container.tolerant(
            Date.self, forKey: .logicalDay,
            default: Date(), label: "完了履歴の日"))
        completedAt = container.tolerant(
            Date.self, forKey: .completedAt,
            default: Date(), label: "完了履歴の完了日時")
        completedAtKnown = container.tolerantOptional(
            Bool.self, forKey: .completedAtKnown,
            label: "完了履歴の完了時刻が分かるかどうか")
    }
}

/// Storage for done history, in the SQLite centre database like
/// the day records; functions are nonisolated (with a lock around
/// each read-modify-write) because notification actions record
/// completions without a live store. The lock also keeps the
/// same-day de-duplication in `record` atomic against another
/// entrance recording the same completion at the same moment.
enum DoneHistoryStore {
    private static let lock = NSLock()

    static func load() -> [DoneHistoryEntry] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    private static func loadLocked() -> [DoneHistoryEntry] {
        CoreDatabase.loadDoneHistory()
    }

    private static func saveLocked(
        _ entries: [DoneHistoryEntry], seeded: Bool? = nil
    ) {
        // Never create the database from here: before the first
        // database exists (new install still on the startup
        // screen, or a marker-only anomaly) there is no history
        // to write into yet. Legacy data, when present, is
        // migrated by the save itself first.
        guard CoreDatabase.databaseExists
                || CoreDatabase.legacyDataExists else { return }
        CoreDatabase.saveDoneHistory(entries, seeded: seeded)
    }

    /// Records a completion. Recording the same site/task for the
    /// same logical day again replaces the entry instead of
    /// duplicating it. `logicalDay` is the operation's logical
    /// day when the caller already judged it under its own day
    /// boundary (a queued operation from a previous day is
    /// settled on that day, whatever today looks like); without
    /// it the day is judged here under the stored boundary, as
    /// before.
    static func record(kind: DoneHistoryEntry.Kind, sourceID: UUID,
                       name: String, at date: Date,
                       logicalDay: Date? = nil) {
        let entry = DoneHistoryEntry(
            kind: kind, sourceID: sourceID, name: name,
            logicalDay: logicalDay
                ?? DayBoundary.operationLogicalDay(at: date),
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

    /// Removes the entry for one logical day only when the
    /// recorded completion is not after `date`: settling an old
    /// start / skip / undo on its operation day must not erase
    /// a completion that happened after that operation on the
    /// same day, nor any other day's entry.
    static func remove(kind: DoneHistoryEntry.Kind, sourceID: UUID,
                       logicalDay: Date,
                       completedAtOrBefore date: Date) {
        lock.lock()
        defer { lock.unlock() }
        var entries = loadLocked()
        let before = entries.count
        entries.removeAll {
            $0.kind == kind && $0.sourceID == sourceID
                && Calendar.current.isDate($0.logicalDay,
                                           inSameDayAs: logicalDay)
                && $0.completedAt <= date
        }
        if entries.count != before { saveLocked(entries) }
    }

    /// Renames the entries for one source, when a finished
    /// task's name is corrected from the past list. Dates
    /// and counts never change here.
    static func rename(kind: DoneHistoryEntry.Kind,
                       sourceID: UUID, name: String) {
        lock.lock()
        defer { lock.unlock() }
        var entries = loadLocked()
        var changed = false
        for index in entries.indices
        where entries[index].kind == kind
            && entries[index].sourceID == sourceID
            && entries[index].name != name {
            entries[index].name = name
            changed = true
        }
        if changed { saveLocked(entries) }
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
        guard !CoreDatabase.doneHistorySeeded else { return }
        var entries = loadLocked()
        func add(_ entry: DoneHistoryEntry) {
            if !entries.contains(where: { $0.isSameCompletion(as: entry) }) {
                entries.append(entry)
            }
        }
        for site in sites {
            guard let doneAt = site.doneAt else { continue }
            add(DoneHistoryEntry(kind: .site, sourceID: site.id, name: site.name,
                                 logicalDay: DayBoundary.operationLogicalDay(at: doneAt),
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
        saveLocked(entries, seeded: true)
    }

    /// Replaces the whole history (backup import with 置換).
    static func replaceAll(_ entries: [DoneHistoryEntry]) {
        lock.lock()
        defer { lock.unlock() }
        saveLocked(entries, seeded: true)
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
        saveLocked(entries, seeded: true)
    }
}
