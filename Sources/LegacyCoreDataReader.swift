import Foundation

/// Reads the pre-SQLite centre data exactly once, without
/// modifying it. A present-but-unreadable value fails migration
/// and leaves every legacy key in place for the next attempt /
/// restore, rather than treating it as empty.
enum LegacyCoreDataReader {
    private struct LegacyTaskState: Decodable {
        var tagKinds: [String: TagKind] = [:]
        var definitions: [TaskDefinition] = []
        var occurrences: [TaskOccurrence] = []
        var templates: [TaskTemplate]? = nil

        enum CodingKeys: String, CodingKey {
            case tagKinds, definitions, occurrences, templates
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(
                keyedBy: CodingKeys.self)
            tagKinds = try container.decodeIfPresent(
                [String: TagKind].self, forKey: .tagKinds) ?? [:]
            definitions = try container.decodeIfPresent(
                [TaskDefinition].self, forKey: .definitions) ?? []
            occurrences = try container.decodeIfPresent(
                [TaskOccurrence].self, forKey: .occurrences) ?? []
            templates = try container.decodeIfPresent(
                [TaskTemplate].self, forKey: .templates)
        }
    }

    static func read(
        defaults: UserDefaults = .standard
    ) throws -> CoreDataSnapshot {
        var snapshot = CoreDataSnapshot()

        let categories = try stringArray(
            "pocketLink.categories.v1", defaults: defaults) ?? []
        let colors = try stringDictionary(
            "pocketLink.tagColors.v1", defaults: defaults) ?? [:]
        let hidden = Set(try stringArray(
            "pocketLink.hiddenFromTagBarTags.v1",
            defaults: defaults) ?? [])
        let displayOrder = try jsonStringArray(
            "pocketLink.tagDisplayOrder", defaults: defaults) ?? []

        snapshot.items = try decode(
            [LinkItem].self, key: "pocketLink.items.v1",
            defaults: defaults) ?? []
        snapshot.seeded = defaults.bool(
            forKey: "pocketLink.seeded.v1")

        let tasks = try decode(
            LegacyTaskState.self,
            key: "pocketLink.taskFeature.v1",
            defaults: defaults)
        snapshot.tagKinds = Dictionary(
            (tasks?.tagKinds ?? [:]).map {
                ($0.key.trimmingCharacters(
                    in: .whitespacesAndNewlines), $0.value)
            },
            uniquingKeysWith: { _, last in last })
        snapshot.definitions = tasks?.definitions ?? []
        snapshot.occurrences = tasks?.occurrences ?? []
        snapshot.templates = tasks?.templates ?? []

        var tagNames: [String] = []
        func addTagName(_ name: String) {
            let trimmed = name.trimmingCharacters(
                in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed != "すべて",
               trimmed != "なし", !tagNames.contains(trimmed) {
                tagNames.append(trimmed)
            }
        }
        categories.forEach(addTagName)
        displayOrder.forEach(addTagName)
        colors.keys.forEach(addTagName)
        hidden.forEach(addTagName)
        snapshot.tagKinds.keys.forEach(addTagName)
        snapshot.items.flatMap(\.tagNames).forEach(addTagName)
        snapshot.definitions.flatMap(\.tags).forEach(addTagName)
        snapshot.templates.flatMap(\.tags).forEach(addTagName)
        snapshot.occurrences
            .flatMap { $0.overrideTags ?? [] }
            .forEach(addTagName)

        // Compare trimmed names throughout: a category saved
        // with stray whitespace is still that active tag, not
        // a deleted one. Colour / hidden values of a deleted
        // tag are kept on its row so recreating the name can
        // revive them.
        func trimmed(_ name: String) -> String {
            name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let activeNames = Set(categories.map(trimmed))
        let trimmedColors = Dictionary(
            colors.map { (trimmed($0.key), $0.value) },
            uniquingKeysWith: { _, last in last })
        let trimmedHidden = Set(hidden.map(trimmed))
        // The row kind records the old decision: a tag the
        // user demoted to normal is absent from `tagKinds`
        // and gets a `.normal` row, which normalisation must
        // not promote back just because a definition still
        // references it. Only a name with no row at all is
        // inferred from its references.
        snapshot.tags = tagNames.enumerated().map { index, name in
            CoreTagRecord(
                id: UUID(), name: name,
                kind: snapshot.tagKinds[name] ?? .normal,
                color: trimmedColors[name],
                displayOrder: index,
                hiddenFromTagBar: trimmedHidden.contains(name),
                deletedAt: activeNames.contains(name) ? nil : Date())
        }
        snapshot.displayOrder = displayOrder

        snapshot.dayRecords = try decode(
            [String: DayRecord].self,
            key: "pocketLink.dayRecords.v1",
            defaults: defaults) ?? [:]
        snapshot.doneHistory = try decode(
            [DoneHistoryEntry].self,
            key: "pocketLink.doneHistory.v1",
            defaults: defaults) ?? []
        snapshot.doneHistorySeeded = defaults.bool(
            forKey: "pocketLink.doneHistorySeeded.v1")

        snapshot.novel.progressByItem = try decode(
            [String: NovelProgress].self,
            key: "pocketLink.novelProgress.v1",
            defaults: defaults) ?? [:]
        snapshot.novel.episodeListsByItem = try decode(
            [String: [String]].self,
            key: "pocketLink.novelEpisodeLists.v1",
            defaults: defaults) ?? [:]

        snapshot.points = try decode(
            PointsBackupState.self,
            key: "pocketLink.points.v1",
            defaults: defaults)

        if let health = try decode(
            HealthStepsState.self,
            key: "pocketLink.healthSteps.v1",
            defaults: defaults) {
            snapshot.healthAwardedPeriodKeys =
                health.awardedPeriodKeys
        }

        snapshot.reminders = try decode(
            [ReminderItem].self,
            key: "pocketLink.reminders.v1",
            defaults: defaults) ?? []
        snapshot.dayPeriods = try decode(
            [DayPeriodOverride].self,
            key: "pocketLink.dayPeriodOverrides",
            defaults: defaults) ?? []

        snapshot.savedPages = PageArchiveStore
            .catalogEntriesFromFiles(
                validSiteIDs: Set(snapshot.items.map(\.id)))
        return snapshot
    }

    private static func decode<T: Decodable>(
        _ type: T.Type, key: String,
        defaults: UserDefaults
    ) throws -> T? {
        guard defaults.object(forKey: key) != nil else {
            return nil
        }
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(
                  type, from: data)
        else {
            throw CoreDatabaseError.invalidData(
                "移行元のデータを読めませんでした（\(key)）。")
        }
        return decoded
    }

    private static func stringArray(
        _ key: String, defaults: UserDefaults
    ) throws -> [String]? {
        guard defaults.object(forKey: key) != nil else {
            return nil
        }
        guard let value = defaults.stringArray(forKey: key) else {
            throw CoreDatabaseError.invalidData(
                "移行元のデータを読めませんでした（\(key)）。")
        }
        return value
    }

    private static func stringDictionary(
        _ key: String, defaults: UserDefaults
    ) throws -> [String: String]? {
        guard defaults.object(forKey: key) != nil else {
            return nil
        }
        guard let value = defaults.dictionary(forKey: key)
            as? [String: String]
        else {
            throw CoreDatabaseError.invalidData(
                "移行元のデータを読めませんでした（\(key)）。")
        }
        return value
    }

    private static func jsonStringArray(
        _ key: String, defaults: UserDefaults
    ) throws -> [String]? {
        guard let raw = defaults.string(forKey: key) else {
            if defaults.object(forKey: key) == nil { return nil }
            throw CoreDatabaseError.invalidData(
                "移行元のデータを読めませんでした（\(key)）。")
        }
        if raw.isEmpty { return [] }
        guard let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(
                  [String].self, from: data)
        else {
            throw CoreDatabaseError.invalidData(
                "移行元のデータを読めませんでした（\(key)）。")
        }
        return decoded
    }
}
