import Foundation
import SwiftUI

/// Read-only consistency check for the app's primary data.
///
/// The check deliberately looks only at the primary records and the
/// files those records reference. Derived copies (the shared
/// container, notifications, Live Activities and widgets) can lag
/// behind after an update, so their contents are never used to
/// decide that the primary data is broken. Likewise, an orphaned
/// saved page or photo is cleanup material, not a contradiction:
/// only a record that points at a missing photo is reported.
enum StartupGuard {
    /// One primary data unit. The raw values are the names stored
    /// in `protectedUnits` and understood by the stores that must
    /// not overwrite a protected unit.
    enum Unit: String, CaseIterable, Hashable {
        case sites
        case tasks
        case records
        case novel
        case points

        var label: String {
            switch self {
            case .sites: return "サイト"
            case .tasks: return "タスク"
            case .records: return "記録"
            case .novel: return "小説の続き位置"
            case .points: return "ポイント"
            }
        }

        var defaultsKey: String {
            switch self {
            case .sites: return "pocketLink.items.v1"
            case .tasks: return "pocketLink.taskFeature.v1"
            case .records: return "pocketLink.dayRecords.v1"
            case .novel: return "pocketLink.novelProgress.v1"
            case .points: return "pocketLink.points.v1"
            }
        }
    }

    /// How one unit was found in storage.
    enum UnitState: Equatable {
        /// Decoded successfully; the associated value is the number
        /// of records it holds.
        case read(count: Int)
        /// Saved, but holding no records.
        case empty
        /// Nothing is stored under the unit's key.
        case missing
        /// Something is stored, but it does not decode as a whole.
        /// (A single missing or mistyped field is absorbed by the
        /// models' tolerant decoding and still counts as `read`.)
        case unreadable

        var count: Int {
            if case .read(let count) = self { return count }
            return 0
        }

        var hasRecords: Bool { count > 0 }
    }

    enum Decision: Equatable {
        case normal
        case firstLaunch
        /// Human-readable problems, grouped by data unit.
        case contradiction([String])

        var isContradiction: Bool {
            if case .contradiction = self { return true }
            return false
        }

        var messages: [String] {
            if case .contradiction(let messages) = self {
                return messages
            }
            return []
        }
    }

    /// The full result of `evaluateDetailed()`: the decision plus
    /// the per-unit states and the units that must be protected
    /// from being overwritten while a contradiction is unresolved.
    struct Evaluation: Equatable {
        var decision: Decision
        var unitStates: [String: UnitState]
        /// Units that could not be read or were not found while a
        /// contradiction exists. Empty for `normal`/`firstLaunch`.
        var protectedUnits: Set<String>
        var markerExists: Bool
    }

    /// Same shape as the task store's private state, decoded
    /// tolerantly: a missing collection means an empty one, while
    /// a collection of the wrong type fails the whole decode.
    struct TaskSnapshot: Decodable {
        var definitions: [TaskDefinition] = []
        var occurrences: [TaskOccurrence] = []
        var templates: [TaskTemplate] = []
        var tagKinds: [String: TagKind] = [:]

        private enum CodingKeys: String, CodingKey {
            case definitions, occurrences, templates, tagKinds
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            definitions = try container.decodeIfPresent(
                [TaskDefinition].self, forKey: .definitions) ?? []
            occurrences = try container.decodeIfPresent(
                [TaskOccurrence].self, forKey: .occurrences) ?? []
            templates = try container.decodeIfPresent(
                [TaskTemplate].self, forKey: .templates) ?? []
            tagKinds = try container.decodeIfPresent(
                [String: TagKind].self, forKey: .tagKinds) ?? [:]
        }

        var recordCount: Int {
            definitions.count + occurrences.count
                + templates.count + tagKinds.count
        }
    }

    private static let categoriesKey = "pocketLink.categories.v1"
    private static let seededKey = "pocketLink.seeded.v1"
    private static let protectedUnitsKey =
        "pocketLink.startupProtectedUnits"
    /// Tag list used when no tag list has been saved yet. Includes
    /// the task tag, which the site list's own defaults omit.
    private static let initialTags = ["勉強", "ゲーム", "ナレッジ", "タスク"]

    // MARK: - Marker file

    static var markerURL: URL? {
        applicationSupportDirectory?
            .appendingPathComponent("mainichi-chotto-started.marker")
    }

    static var markerExists: Bool {
        guard let markerURL else { return false }
        return FileManager.default.fileExists(atPath: markerURL.path)
    }

    /// Records that the app has run with readable data. Callers do
    /// this after a `normal` decision (or after the user resolves
    /// a confirmation); `evaluate()` itself never writes anything.
    @discardableResult
    static func createMarker() -> Bool {
        guard let directory = applicationSupportDirectory,
              let markerURL else { return false }
        if FileManager.default.fileExists(atPath: markerURL.path) {
            return true
        }
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            try Data("started\n".utf8).write(
                to: markerURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Protected units

    /// Units the stores must not overwrite, persisted so the
    /// protection survives until the user resolves the problem.
    static var protectedUnits: Set<String> {
        get {
            let stored = UserDefaults.standard.stringArray(
                forKey: protectedUnitsKey) ?? []
            return Set(stored).intersection(
                Set(Unit.allCases.map(\.rawValue)))
        }
        set { setProtectedUnits(newValue) }
    }

    static func setProtectedUnits(_ units: Set<String>) {
        let valid = units.intersection(Set(Unit.allCases.map(\.rawValue)))
        if valid.isEmpty {
            UserDefaults.standard.removeObject(forKey: protectedUnitsKey)
        } else {
            UserDefaults.standard.set(
                valid.sorted(), forKey: protectedUnitsKey)
        }
    }

    static func isProtected(_ unit: String) -> Bool {
        protectedUnits.contains(unit)
    }

    static func isProtected(unit: String) -> Bool {
        isProtected(unit)
    }

    static func isProtected(_ unit: Unit) -> Bool {
        isProtected(unit.rawValue)
    }

    static func clearProtectedUnits() {
        setProtectedUnits([])
    }

    // MARK: - Evaluation

    /// Read-only decision for startup. Writes nothing: neither the
    /// marker nor the protected-units list is touched here.
    static func evaluate() -> Decision {
        evaluateDetailed().decision
    }

    static func evaluateDetailed() -> Evaluation {
        let defaults = UserDefaults.standard

        let sitesLoad = load([LinkItem].self, key: Unit.sites.defaultsKey)
        let tasksLoad = load(TaskSnapshot.self, key: Unit.tasks.defaultsKey)
        let recordsLoad = load(
            [String: DayRecord].self, key: Unit.records.defaultsKey)
        let novelLoad = load(
            [String: NovelProgress].self, key: Unit.novel.defaultsKey)
        let pointsLoad = load(
            PointsBackupState.self, key: Unit.points.defaultsKey)

        var states: [Unit: UnitState] = [:]
        states[.sites] = state(of: sitesLoad) { $0.count }
        states[.tasks] = state(of: tasksLoad) { $0.recordCount }
        states[.records] = state(of: recordsLoad) { $0.count }
        states[.novel] = state(of: novelLoad) { $0.count }
        // Points are a single record (balance, unlocks, theme);
        // a decoded state is one record even at balance zero.
        states[.points] = state(of: pointsLoad) { _ in 1 }

        let unitStates = Dictionary(
            uniqueKeysWithValues: states.map { ($0.key.rawValue, $0.value) })
        let marker = markerExists
        let missingUnits = Unit.allCases.filter { states[$0] == .missing }
        let unreadableUnits = Unit.allCases.filter {
            states[$0] == .unreadable
        }
        let hasAnyRecords = states.values.contains(where: \.hasRecords)
        let hasUnreadable = !unreadableUnits.isEmpty

        // A genuine first launch: no marker, no primary records,
        // and no trace of earlier use. Empty-but-saved units hold
        // no records, so they do not rule this out on their own.
        if !marker, !hasAnyRecords, !hasUnreadable,
           !hasEvidenceOfEarlierUse(defaults: defaults) {
            return Evaluation(
                decision: .firstLaunch,
                unitStates: unitStates,
                protectedUnits: [],
                markerExists: marker)
        }

        var messages: [String] = []

        for unit in unreadableUnits {
            messages.append("\(unit.label)：保存されているデータを読めませんでした。")
        }

        // Tag linkage: a tag used by a site or a task must exist
        // in the tag list. Settings alone returning to the initial
        // tags while records keep custom tags is exactly the
        // "settings changed, data stayed" shape this check is for.
        let storedCategories = defaults.stringArray(forKey: categoriesKey)
        if defaults.object(forKey: categoriesKey) != nil,
           storedCategories == nil {
            messages.append("タグ一覧：保存されているタグ一覧を読めませんでした。")
        }
        let knownTags = Set(
            (storedCategories?.isEmpty == false)
                ? storedCategories! : initialTags)
        if case .value(let items) = sitesLoad {
            let unknown = unknownTags(
                in: items.flatMap(\.tagNames), knownTags: knownTags)
            if !unknown.isEmpty {
                messages.append(
                    "サイト：タグ一覧にないタグ（\(unknown.joined(separator: "、"))）が付いています。")
            }
        }
        if case .value(let tasks) = tasksLoad {
            let usedTags = tasks.definitions.map(\.tag)
                + tasks.templates.map(\.tag)
                + Array(tasks.tagKinds.keys)
            let unknown = unknownTags(in: usedTags, knownTags: knownTags)
            if !unknown.isEmpty {
                messages.append(
                    "タスク：タグ一覧にないタグ（\(unknown.joined(separator: "、"))）が付いています。")
            }

            let definitionIDs = Set(tasks.definitions.map(\.id))
            let orphanOccurrences = tasks.occurrences.filter {
                !definitionIDs.contains($0.definitionID)
            }.count
            if orphanOccurrences > 0 {
                messages.append(
                    "タスク：元のタスク定義がない回が\(orphanOccurrences)件あります。")
            }

            let photoNames = tasks.definitions.compactMap(\.photoFileName)
                + tasks.templates.compactMap(\.photoFileName)
            let missingPhotos = missingPhotoCount(
                names: photoNames, directoryName: "TaskPhotos")
            if missingPhotos > 0 {
                messages.append(
                    "タスク：写真の参照先ファイルが\(missingPhotos)件見つかりません。")
            }
        }
        if case .value(let records) = recordsLoad {
            let photoNames = records.values.compactMap(\.dailyPhotoFileName)
            let missingPhotos = missingPhotoCount(
                names: photoNames, directoryName: "DailyNotePhotos")
            if missingPhotos > 0 {
                messages.append(
                    "記録：写真の参照先ファイルが\(missingPhotos)件見つかりません。")
            }
        }

        // The marker proves the app ran before; most primary keys
        // vanishing together after that is not a fresh start.
        // One or two missing units are ordinary (a unit that was
        // never saved), so they are not reported on their own.
        if marker, missingUnits.count >= 3 {
            let labels = missingUnits.map(\.label)
                .joined(separator: "、")
            messages.append(
                "主要データ：以前使っていた形跡があるのに、\(labels)のデータがまとめて見つかりません。")
        }

        // No marker and no records, yet something shows the app
        // was used before: that is a contradiction, not a first
        // launch, so the initial data must not be seeded silently.
        if !marker, !hasAnyRecords, !hasUnreadable,
           hasEvidenceOfEarlierUse(defaults: defaults) {
            messages.append(
                "主要データ：以前使っていた形跡があるのに、サイト・タスク・記録などのデータが見つかりません。")
        }

        guard !messages.isEmpty else {
            return Evaluation(
                decision: .normal,
                unitStates: unitStates,
                protectedUnits: [],
                markerExists: marker)
        }

        let protected = Set(
            (missingUnits + unreadableUnits).map(\.rawValue))
        return Evaluation(
            decision: .contradiction(messages),
            unitStates: unitStates,
            protectedUnits: protected,
            markerExists: marker)
    }

    // MARK: - Loading helpers

    private enum LoadResult<Value> {
        case missing
        case unreadable
        case value(Value)
    }

    private static func load<Value: Decodable>(
        _ type: Value.Type, key: String
    ) -> LoadResult<Value> {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: key) != nil else { return .missing }
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(type, from: data)
        else { return .unreadable }
        return .value(decoded)
    }

    private static func state<Value>(
        of load: LoadResult<Value>, count: (Value) -> Int
    ) -> UnitState {
        switch load {
        case .missing: return .missing
        case .unreadable: return .unreadable
        case .value(let value):
            let records = count(value)
            return records > 0 ? .read(count: records) : .empty
        }
    }

    private static func unknownTags(
        in usedTags: [String], knownTags: Set<String>
    ) -> [String] {
        var unknown: [String] = []
        for rawTag in usedTags {
            let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
            // 「すべて」「なし」 are list filters, not stored tags.
            guard !tag.isEmpty, tag != "すべて", tag != "なし",
                  !knownTags.contains(tag),
                  !unknown.contains(tag) else { continue }
            unknown.append(tag)
        }
        return unknown
    }

    private static func missingPhotoCount(
        names: [String], directoryName: String
    ) -> Int {
        guard let directory = applicationSupportDirectory?
            .appendingPathComponent(directoryName, isDirectory: true)
        else { return 0 }
        var missing = 0
        for rawName in names {
            let name = rawName.trimmingCharacters(
                in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let fileURL = directory.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                missing += 1
            }
        }
        return missing
    }

    /// Traces that the app held data before, even when the primary
    /// records themselves are gone: the seeded flag, a saved tag
    /// list, saved pages, or stored photos.
    private static func hasEvidenceOfEarlierUse(
        defaults: UserDefaults
    ) -> Bool {
        if defaults.bool(forKey: seededKey) { return true }
        if let categories = defaults.stringArray(forKey: categoriesKey),
           !categories.isEmpty {
            return true
        }
        for directoryName in ["PageArchives", "TaskPhotos", "DailyNotePhotos"] {
            if directoryContainsFile(named: directoryName) { return true }
        }
        return false
    }

    private static func directoryContainsFile(named name: String) -> Bool {
        guard let directory = applicationSupportDirectory?
            .appendingPathComponent(name, isDirectory: true),
              let enumerator = FileManager.default.enumerator(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey])
        else { return false }
        for case let url as URL in enumerator {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?
                .isRegularFile == true {
                return true
            }
        }
        return false
    }

    static var applicationSupportDirectory: URL? {
        FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
    }
}

// MARK: - Confirmation screen

/// Shown before the stores load when `StartupGuard.evaluate()`
/// asks for a decision. The view only reports the user's choice;
/// seeding, keeping, and restoring are the caller's work, and
/// choosing the initial data must not delete whatever other data
/// was found.
struct StartupGuardView: View {
    let decision: StartupGuard.Decision
    var onInitialData: () -> Void
    var onUseAsIs: () -> Void
    var onRestore: () -> Void

    init(
        decision: StartupGuard.Decision,
        onInitialData: @escaping () -> Void,
        onUseAsIs: @escaping () -> Void,
        onRestore: @escaping () -> Void
    ) {
        self.decision = decision
        self.onInitialData = onInitialData
        self.onUseAsIs = onUseAsIs
        self.onRestore = onRestore
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                switch decision {
                case .firstLaunch:
                    firstLaunchContent
                case .contradiction(let messages):
                    contradictionContent(messages: messages)
                case .normal:
                    normalContent
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
    }

    private var firstLaunchContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            title("はじめに")
            Text("初期データ（よく使うサイトなど）を入れて始めますか？")
            Text("入れずに、空の状態から始めることもできます。バックアップがある場合は、あとから「設定」→「データ」からリストアできます。")
                .foregroundStyle(.secondary)
            VStack(spacing: 12) {
                Button("初期データを入れる") { onInitialData() }
                    .buttonStyle(.borderedProminent)
                Button("入れない") { onUseAsIs() }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func contradictionContent(messages: [String]) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            title("データの確認")
            Text("保存されているデータ同士のつながりが一部壊れているようです。勝手に消したり上書きしたりはしていません。どうするか選んでください。")
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(messages.enumerated()), id: \.offset) { _, message in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                        Text(message)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.orange.opacity(0.12)))
            VStack(spacing: 12) {
                Button("リストアする") { onRestore() }
                    .buttonStyle(.borderedProminent)
                Button("このまま使う") { onUseAsIs() }
                    .buttonStyle(.bordered)
                Button("初期データを入れる") { onInitialData() }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            Text("「初期データを入れる」を選んでも、見つかった他のデータは消しません。「このまま使う」を選んだあとも、この画面が次回以降も表示される場合は、バックアップがあるか確認してリストアしてください。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var normalContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            title("データの確認")
            Text("データに問題は見つかりませんでした。")
            Button("このまま使う") { onUseAsIs() }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.title2.bold())
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
