import Foundation
import CryptoKit

enum CoreDataSnapshotNormalizer {
    /// Makes relationships explicit and rejects contradictions
    /// instead of silently dropping records. The only repairs
    /// are the ones the old format could not represent: tags
    /// referenced by name get rows, finished occurrences get a
    /// frozen version from their then-current definition, and
    /// overlapping day periods keep the later period's meaning.
    ///
    /// Tag kind precedence, highest first: an explicit entry
    /// in `tagKinds` (`.normal` included, so demoting a tag
    /// with `setKind(.normal)` survives), then the kind on an
    /// existing tag row, then inference from a reference.
    /// Inference only decides the kind of a tag row created
    /// here for a name nothing else described: a definition /
    /// template / version / override referencing a tag that
    /// already has a row never promotes that row back to a
    /// task tag, and no reference ever revives a deleted tag.
    ///
    /// A frozen version no occurrence references is dropped:
    /// it is the one piece of stored data that is removed
    /// automatically, because nothing can ever show it again.
    /// `preservingVersionIDs` keeps versions whose reference
    /// could not be checked (an occurrence row whose payload
    /// could not be read, judged by the caller from the raw
    /// `version_id` column); every version an occurrence in
    /// the snapshot references, in any status, is kept.
    static func normalized(
        _ input: CoreDataSnapshot,
        preservingVersionIDs: Set<UUID> = []
    ) throws -> CoreDataSnapshot {
        var snapshot = input

        var tagsByName: [String: CoreTagRecord] = [:]
        for tag in snapshot.tags {
            let name = tag.name.trimmingCharacters(
                in: .whitespacesAndNewlines)
            guard !name.isEmpty, name != "すべて", name != "なし"
            else { continue }
            var copy = tag
            copy.name = name
            if let existing = tagsByName[name] {
                copy.id = existing.id
                copy.displayOrder = min(
                    existing.displayOrder, copy.displayOrder)
                copy.deletedAt = existing.deletedAt ?? copy.deletedAt
                copy.color = copy.color ?? existing.color
                copy.hiddenFromTagBar = existing.hiddenFromTagBar
                    || copy.hiddenFromTagBar
                copy.includeInAll = existing.isIncludedInAll
                    && copy.isIncludedInAll
                if existing.kind == .task { copy.kind = .task }
            }
            tagsByName[name] = copy
        }
        // Names that arrived with a tag row. Their row kind is
        // a recorded decision (including a demotion to
        // `.normal`), not something a later reference may
        // overwrite.
        let rowTagNames = Set(tagsByName.keys)

        // Explicit kind decisions. Keys differing only in
        // surrounding whitespace are the same tag; if they
        // disagree, `.task` wins, matching duplicate tag rows
        // above, so the result never depends on dictionary
        // iteration order.
        var explicitKinds: [String: TagKind] = [:]
        for (rawName, kind) in snapshot.tagKinds {
            let name = rawName.trimmingCharacters(
                in: .whitespacesAndNewlines)
            guard !name.isEmpty, name != "すべて", name != "なし"
            else { continue }
            if explicitKinds[name] == .task { continue }
            explicitKinds[name] = kind
        }
        // An explicit decision applies to an existing row in
        // both directions, deleted rows included, but never
        // changes whether the tag is deleted.
        for (name, kind) in explicitKinds {
            if var existing = tagsByName[name] {
                existing.kind = kind
                tagsByName[name] = existing
            }
        }

        func ensureTag(
            _ rawName: String,
            kind: TagKind? = nil,
            active: Bool = false
        ) {
            let name = rawName.trimmingCharacters(
                in: .whitespacesAndNewlines)
            guard !name.isEmpty, name != "すべて", name != "なし"
            else { return }
            if var existing = tagsByName[name] {
                // Only a row created by an earlier reference
                // in this pass, with no explicit decision and
                // no incoming row, can still be promoted by a
                // task reference (for example a site named
                // the tag before a definition did).
                if kind == .task,
                   !rowTagNames.contains(name),
                   explicitKinds[name] == nil {
                    existing.kind = .task
                }
                // A reference never revives a deleted tag: an
                // active site / definition / template that still
                // names it keeps the name, but the tag stays
                // deleted until the user recreates it as a tag.
                // `active` only decides the initial state of a
                // tag row created here for the first time.
                tagsByName[name] = existing
                return
            }
            tagsByName[name] = CoreTagRecord(
                id: UUID(), name: name,
                kind: explicitKinds[name] ?? kind ?? .normal,
                color: nil,
                displayOrder: tagsByName.count,
                hiddenFromTagBar: false,
                deletedAt: active ? nil : Date())
        }

        for (name, kind) in explicitKinds {
            ensureTag(name, kind: kind)
        }
        for item in snapshot.items {
            // A pending-deletion site mixed into the legacy
            // list does not make its tag active either.
            for name in item.tagNames {
                ensureTag(
                    name, active: item.deletionPendingAt == nil)
            }
        }
        for item in snapshot.deletionPendingItems {
            for name in item.tagNames { ensureTag(name) }
        }
        for definition in snapshot.definitions
            + snapshot.deletedDefinitions {
            for name in definition.tags {
                ensureTag(
                    name, kind: .task,
                    active: definition.deletedAt == nil)
            }
        }
        for template in snapshot.templates {
            for name in template.tags {
                ensureTag(name, kind: .task, active: true)
            }
        }
        for version in snapshot.versions {
            for name in version.tagNames {
                ensureTag(name, kind: .task)
            }
            for name in version.definition.tags {
                ensureTag(name, kind: .task)
            }
        }
        for occurrence in snapshot.occurrences {
            for name in occurrence.overrideTags ?? [] {
                ensureTag(name, kind: .task)
            }
        }

        snapshot.tags = tagsByName.values.sorted {
            if $0.displayOrder != $1.displayOrder {
                return $0.displayOrder < $1.displayOrder
            }
            return $0.name < $1.name
        }
        for index in snapshot.tags.indices {
            snapshot.tags[index].displayOrder = index
        }
        // Only active task tags are reported as task tags; a
        // deleted task tag must not reappear through tagKinds.
        snapshot.tagKinds = Dictionary(
            uniqueKeysWithValues: snapshot.tags
                .filter { $0.kind == .task && $0.deletedAt == nil }
                .map { ($0.name, TagKind.task) })

        if snapshot.displayOrder.isEmpty {
            snapshot.displayOrder = ["すべて"]
                + snapshot.tags.filter { $0.deletedAt == nil }
                    .map(\.name)
                + ["なし"]
        } else {
            var order: [String] = []
            let valid = Set(["すべて", "なし"]
                + snapshot.tags.filter { $0.deletedAt == nil }
                    .map(\.name))
            for name in snapshot.displayOrder
            where valid.contains(name) && !order.contains(name) {
                order.append(name)
            }
            if !order.contains("すべて") { order.insert("すべて", at: 0) }
            for tag in snapshot.tags where tag.deletedAt == nil
                && !order.contains(tag.name) {
                if let noneIndex = order.firstIndex(of: "なし") {
                    order.insert(tag.name, at: noneIndex)
                } else {
                    order.append(tag.name)
                }
            }
            if !order.contains("なし") { order.append("なし") }
            snapshot.displayOrder = order
        }

        // Every task tag combination is kept in tag-list
        // order, so its first entry is the topmost tag:
        // that is the one tag an older version reads from
        // the single `tag` field of a backup or payload.
        // Names outside the current list (a deleted tag on
        // a past task) keep their order behind the listed
        // ones; the combination itself never changes here.
        for index in snapshot.definitions.indices {
            snapshot.definitions[index].tags = TaskTags.ordered(
                snapshot.definitions[index].tags,
                by: snapshot.displayOrder)
        }
        for index in snapshot.deletedDefinitions.indices {
            snapshot.deletedDefinitions[index].tags =
                TaskTags.ordered(
                    snapshot.deletedDefinitions[index].tags,
                    by: snapshot.displayOrder)
        }
        for index in snapshot.templates.indices {
            snapshot.templates[index].tags = TaskTags.ordered(
                snapshot.templates[index].tags,
                by: snapshot.displayOrder)
        }
        for index in snapshot.versions.indices {
            snapshot.versions[index].tagNames = TaskTags.ordered(
                snapshot.versions[index].tagNames,
                by: snapshot.displayOrder)
            snapshot.versions[index].definition.tags =
                TaskTags.ordered(
                    snapshot.versions[index].definition.tags,
                    by: snapshot.displayOrder)
        }
        for index in snapshot.occurrences.indices {
            if let override = snapshot.occurrences[index]
                .overrideTags {
                snapshot.occurrences[index].overrideTags =
                    TaskTags.ordered(
                        override, by: snapshot.displayOrder)
            }
        }

        // Sites are one table with a deletion-pending marker.
        // The legacy list mixed pending sites into `items`, so
        // split by the marker instead of trusting the list a
        // site arrived in.
        var sitesByID: [UUID: LinkItem] = [:]
        var siteOrder: [UUID] = []
        var pendingSiteIDs: Set<UUID> = []
        for item in snapshot.items {
            if sitesByID[item.id] == nil {
                siteOrder.append(item.id)
            }
            sitesByID[item.id] = item
            if item.deletionPendingAt != nil {
                pendingSiteIDs.insert(item.id)
            }
        }
        for item in snapshot.deletionPendingItems {
            if sitesByID[item.id] == nil {
                siteOrder.append(item.id)
            }
            var copy = item
            // A site listed as deletion-pending without a
            // moment keeps that state; the write side stamps
            // the moment. The pending list wins over `items`.
            copy.deletionPendingAt = copy.deletionPendingAt
                ?? sitesByID[item.id]?.deletionPendingAt
            sitesByID[item.id] = copy
            pendingSiteIDs.insert(item.id)
        }
        snapshot.items = siteOrder
            .filter { !pendingSiteIDs.contains($0) }
            .compactMap { sitesByID[$0] }
        snapshot.deletionPendingItems = siteOrder
            .filter { pendingSiteIDs.contains($0) }
            .compactMap { sitesByID[$0] }

        // Definitions are one table with a deleted marker. Keep
        // the two in-memory lists disjoint. The legacy list
        // mixed deleted definitions into `definitions` with
        // `deletedAt` set, so the marker decides, and a deleted
        // marker is never cleared here.
        var definitionsByID: [UUID: TaskDefinition] = [:]
        for definition in snapshot.definitions {
            if let existing = definitionsByID[definition.id] {
                var copy = definition
                copy.deletedAt = copy.deletedAt ?? existing.deletedAt
                definitionsByID[copy.id] = copy
            } else {
                definitionsByID[definition.id] = definition
            }
        }
        for definition in snapshot.deletedDefinitions {
            var copy = definition
            if copy.deletedAt == nil {
                copy.deletedAt = definitionsByID[copy.id]?.deletedAt
                    ?? Date()
            }
            definitionsByID[copy.id] = copy
        }
        snapshot.definitions = definitionsByID.values
            .filter { $0.deletedAt == nil }
            .sorted { $0.createdAt < $1.createdAt }
        snapshot.deletedDefinitions = definitionsByID.values
            .filter { $0.deletedAt != nil }
            .sorted { $0.createdAt < $1.createdAt }

        // Deduplicate versions by full definition content. The
        // definition ID is part of the content, so identical
        // settings belonging to different tasks never merge.
        // The frozen tag name is part of the content too: the
        // same definition frozen under two tag names is two
        // different pasts. The earliest version wins a merge.
        var versionsByHash: [String: TaskDefinitionVersion] = [:]
        var versionIDMap: [UUID: UUID] = [:]
        for var version in snapshot.versions
            .sorted(by: { $0.createdAt < $1.createdAt }) {
            // Deletion is state, not frozen content.
            version.definition.deletedAt = nil
            version.definitionID = version.definition.id
            let hash = try contentHash(
                version.definition, tagNames: version.tagNames)
            if let existing = versionsByHash[hash] {
                versionIDMap[version.id] = existing.id
            } else {
                versionsByHash[hash] = version
                versionIDMap[version.id] = version.id
            }
        }

        func versionID(for definition: TaskDefinition) throws -> UUID {
            let hash = try contentHash(
                definition, tagNames: definition.tags)
            if let existing = versionsByHash[hash] {
                return existing.id
            }
            var frozen = definition
            frozen.deletedAt = nil
            let version = TaskDefinitionVersion(
                definition: frozen)
            versionsByHash[hash] = version
            return version.id
        }

        for index in snapshot.occurrences.indices {
            var occurrence = snapshot.occurrences[index]
            guard let definition = definitionsByID[
                occurrence.definitionID] else {
                throw CoreDatabaseError.invalidData(
                    "タスク：元のタスク定義がない回があります。")
            }
            if let frozen = occurrence.frozenVersionID {
                guard let mapped = versionIDMap[frozen],
                      let version = versionsByHash.values.first(
                          where: { $0.id == mapped }),
                      version.definitionID
                          == occurrence.definitionID else {
                    throw CoreDatabaseError.invalidData(
                        "タスク：表示用コピーが見つかりません。")
                }
                occurrence.frozenVersionID = mapped
            } else if occurrence.status != .pending
                        || definition.deletedAt != nil {
                // Backfill only (migration / old backups). A
                // live completion must freeze the version and
                // set `frozenVersionID` in the same save that
                // finishes the occurrence; freezing here would
                // capture any edits made after completion.
                occurrence.frozenVersionID = try versionID(
                    for: definition)
            }
            snapshot.occurrences[index] = occurrence
        }
        let referencedVersionIDs = Set(
            snapshot.occurrences.compactMap(\.frozenVersionID))
        let preservedVersionIDs = Set(
            preservingVersionIDs.map {
                versionIDMap[$0] ?? $0
            })
        snapshot.versions = versionsByHash.values.filter {
            referencedVersionIDs.contains($0.id)
                || preservedVersionIDs.contains($0.id)
        }.sorted {
            $0.createdAt < $1.createdAt
        }

        // Done history is unique by kind + source + logical day.
        var doneByKey: [String: DoneHistoryEntry] = [:]
        for entry in snapshot.doneHistory {
            let day = Calendar.current.startOfDay(
                for: entry.logicalDay)
            let key = "\(entry.kind.rawValue)|"
                + "\(entry.sourceID.uuidString)|"
                + "\(day.timeIntervalSince1970)"
            doneByKey[key] = entry
        }
        snapshot.doneHistory = doneByKey.values.sorted {
            if $0.logicalDay != $1.logicalDay {
                return $0.logicalDay < $1.logicalDay
            }
            if $0.completedAt != $1.completedAt {
                return $0.completedAt < $1.completedAt
            }
            return $0.id.uuidString < $1.id.uuidString
        }

        snapshot.dayPeriods = normalizedDayPeriods(
            snapshot.dayPeriods)

        let siteIDs = Set(
            (snapshot.items + snapshot.deletionPendingItems)
                .map(\.id))
        snapshot.savedPages = snapshot.savedPages
            .filter { siteIDs.contains($0.siteID) }
        // The catalogue key is recomputed with the current
        // normalisation (one place: PageArchiveStore), so
        // rows written under older rules meet rows written
        // now. Duplicates of one page under one site keep
        // the newest save, matching the file-side sharing
        // migration. Registrations of the same URL each
        // keep their own row: the body is shared, the
        // catalogue entry belongs to the registration.
        var catalogByKey: [String: SavedPageCatalogEntry] = [:]
        for var entry in snapshot.savedPages {
            if let pageURL = URL(string: entry.urlString) {
                entry.normalizedURL = PageArchiveStore
                    .normalizedPageKey(pageURL)
            }
            if let existing = catalogByKey[entry.id] {
                let keepNew = entry.savedAt > existing.savedAt
                    || (entry.savedAt == existing.savedAt
                        && entry.byteCount > existing.byteCount)
                if keepNew { catalogByKey[entry.id] = entry }
            } else {
                catalogByKey[entry.id] = entry
            }
        }
        snapshot.savedPages = catalogByKey.values.sorted {
            if $0.siteID != $1.siteID {
                return $0.siteID.uuidString < $1.siteID.uuidString
            }
            return $0.firstSavedAt < $1.firstSavedAt
        }

        if var points = snapshot.points {
            points.balance = max(0, points.balance)
            points.unlockedIDs = Array(Set(points.unlockedIDs)).sorted()
            points.awardedKeys = Array(Set(points.awardedKeys)).sorted()
            snapshot.points = points
        }
        snapshot.healthAwardedPeriodKeys = Array(
            Set(snapshot.healthAwardedPeriodKeys)).sorted()
        return snapshot
    }

    static func contentHash(
        _ definition: TaskDefinition,
        tagNames: [String]? = nil
    ) throws -> String {
        var copy = definition
        // Deletion time is state, not definition content. The
        // frozen tag names replace the definition's current
        // tags so a rename after freezing stays visible.
        copy.deletedAt = nil
        if let tagNames { copy.tags = tagNames }
        let data = try CoreJSON.encode(copy)
        return SHA256.hash(data: data)
            .map { String(format: "%02x", $0) }.joined()
    }

    /// Old data could contain overlaps; the old lookup used the
    /// last matching period. Splitting earlier periods around
    /// later ones preserves that meaning under the DB trigger.
    static func normalizedDayPeriods(
        _ periods: [DayPeriodOverride]
    ) -> [DayPeriodOverride] {
        var result: [DayPeriodOverride] = []
        // Empty or invalid day keys are inert in the old
        // format (they match no day) and must not reach the
        // database, where two empty periods would also trip
        // the overlap trigger.
        for period in periods where isValidDayKey(period.startDayKey)
            && isValidDayKey(period.endDayKey)
            && period.startDayKey <= period.endDayKey {
            // The period being added was later in the old array,
            // so it wins over pieces already accepted. Remove
            // overlaps from the accepted side instead.
            var accepted: [DayPeriodOverride] = []
            for existing in result {
                if !existing.overlaps(period) {
                    accepted.append(existing)
                    continue
                }
                if existing.startDayKey < period.startDayKey,
                   let end = dayKey(before: period.startDayKey) {
                    var before = existing
                    before.endDayKey = end
                    accepted.append(before)
                }
                if period.endDayKey < existing.endDayKey,
                   let start = dayKey(after: period.endDayKey) {
                    var after = existing
                    after.id = UUID()
                    after.startDayKey = start
                    accepted.append(after)
                }
            }
            result = accepted + [period]
        }
        return result.sorted { $0.startDayKey < $1.startDayKey }
    }

    private static func isValidDayKey(_ key: String) -> Bool {
        guard let date = DayTypeCalendar.date(forDayKey: key)
        else { return false }
        // Calendar normalises overflow dates (e.g. month 13),
        // so only a round-trip proves the key is a real day.
        return DayTypeCalendar.dayKey(for: date) == key
    }

    private static func dayKey(before key: String) -> String? {
        guard let date = DayTypeCalendar.date(forDayKey: key),
              let previous = Calendar.current.date(
                  byAdding: .day, value: -1, to: date)
        else { return nil }
        return DayTypeCalendar.dayKey(for: previous)
    }

    private static func dayKey(after key: String) -> String? {
        guard let date = DayTypeCalendar.date(forDayKey: key),
              let next = Calendar.current.date(
                  byAdding: .day, value: 1, to: date)
        else { return nil }
        return DayTypeCalendar.dayKey(for: next)
    }
}
