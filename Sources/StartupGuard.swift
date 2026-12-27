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
        case migrationRequired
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

    /// Startup decision. For a ready database this first runs
    /// the in-place schema additions an older build's database
    /// may still lack, so the snapshot below can read it; the
    /// marker and the protected-units list are not touched here.
    static func evaluate() -> Decision {
        evaluateDetailed().decision
    }

    static func evaluateDetailed() -> Evaluation {
        let marker = markerExists
        switch CoreDatabase.preparation() {
        case .migrationRequired:
            return Evaluation(
                decision: .migrationRequired,
                unitStates: [:],
                protectedUnits: Set(Unit.allCases.map(\.rawValue)),
                markerExists: marker)
        case .anomaly(let messages, let protectAll):
            // Only an untrustworthy database protects every
            // unit. A missing marker / missing database is
            // repaired by the user's choice on this screen,
            // after which the readable data is used normally.
            return Evaluation(
                decision: .contradiction(messages),
                unitStates: [:],
                protectedUnits: protectAll
                    ? Set(Unit.allCases.map(\.rawValue)) : [],
                markerExists: marker)
        case .newInstall:
            if hasEvidenceOfEarlierUse(defaults: .standard) {
                return Evaluation(
                    decision: .contradiction([
                        "主要データ：以前使っていた形跡があるのに、サイト・タスク・記録などのデータが見つかりません。"
                    ]),
                    unitStates: [:],
                    protectedUnits: [],
                    markerExists: marker)
            }
            return Evaluation(
                decision: .firstLaunch,
                unitStates: [:],
                protectedUnits: [],
                markerExists: marker)
        case .ready:
            break
        }

        // A database from an older build may not have the
        // newest in-place columns yet. Migrate through a
        // writable connection before the read-only snapshot,
        // or reading the tags fails and a healthy database
        // looks unreadable. Each migration step is a no-op
        // once applied.
        guard CoreDatabase.migrateExistingDatabaseForStartupCheck(),
              let snapshot = CoreDatabase.snapshotReadOnly() else {
            return Evaluation(
                decision: .contradiction([
                    "データベース：保存されているデータを読めませんでした。"
                ]),
                unitStates: [:],
                protectedUnits: Set(Unit.allCases.map(\.rawValue)),
                markerExists: marker)
        }
        var messages: [String] = []
        let definitionIDs = Set(
            (snapshot.definitions + snapshot.deletedDefinitions)
                .map(\.id))
        let versionIDs = Set(snapshot.versions.map(\.id))
        let orphanOccurrences = snapshot.occurrences.filter {
            !definitionIDs.contains($0.definitionID)
                || ($0.frozenVersionID != nil
                    && !versionIDs.contains($0.frozenVersionID!))
        }.count
        if orphanOccurrences > 0 {
            messages.append(
                "タスク：元のタスク定義または固定した版がない回が\(orphanOccurrences)件あります。")
        }
        let taskPhotoNames = snapshot.definitions.compactMap(\.photoFileName)
            + snapshot.deletedDefinitions.compactMap(\.photoFileName)
            + snapshot.templates.compactMap(\.photoFileName)
            + snapshot.versions.compactMap { $0.definition.photoFileName }
            // Same reference rule as cleanup: a
            // per-occurrence override counts only while set.
            + snapshot.occurrences
                .filter { $0.overridePhotoSet == true }
                .compactMap(\.overridePhotoFileName)
        let missingTaskPhotos = missingPhotoCount(
            names: Array(Set(taskPhotoNames)),
            directoryName: "TaskPhotos")
        if missingTaskPhotos > 0 {
            messages.append(
                "タスク：写真の参照先ファイルが\(missingTaskPhotos)件見つかりません。")
        }
        let missingDailyPhotos = missingPhotoCount(
            names: snapshot.dayRecords.values.compactMap(\.dailyPhotoFileName),
            directoryName: "DailyNotePhotos")
        if missingDailyPhotos > 0 {
            messages.append(
                "記録：写真の参照先ファイルが\(missingDailyPhotos)件見つかりません。")
        }
        let states: [String: UnitState] = [
            Unit.sites.rawValue: snapshot.items.isEmpty
                && snapshot.deletionPendingItems.isEmpty
                ? .empty : .read(count: snapshot.items.count
                    + snapshot.deletionPendingItems.count),
            Unit.tasks.rawValue: snapshot.definitions.isEmpty
                && snapshot.deletedDefinitions.isEmpty
                && snapshot.occurrences.isEmpty
                && snapshot.templates.isEmpty
                ? .empty : .read(count: snapshot.definitions.count
                    + snapshot.deletedDefinitions.count
                    + snapshot.occurrences.count
                    + snapshot.templates.count),
            Unit.records.rawValue: snapshot.dayRecords.isEmpty
                ? .empty : .read(count: snapshot.dayRecords.count),
            Unit.novel.rawValue: snapshot.novel.progressByItem.isEmpty
                ? .empty : .read(count: snapshot.novel.progressByItem.count),
            Unit.points.rawValue: snapshot.points == nil
                ? .missing : .read(count: 1)
        ]
        guard messages.isEmpty else {
            // The database read fine, so nothing is protected:
            // choosing 「このまま使う」 keeps using the readable
            // data normally instead of freezing every store.
            return Evaluation(
                decision: .contradiction(messages),
                unitStates: states,
                protectedUnits: [],
                markerExists: marker)
        }
        return Evaluation(
            decision: .normal,
            unitStates: states,
            protectedUnits: [],
            markerExists: marker)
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
    var errorMessage: String? = nil
    var onInitialData: () -> Void
    var onUseAsIs: () -> Void
    var onRestore: () -> Void

    init(
        decision: StartupGuard.Decision,
        errorMessage: String? = nil,
        onInitialData: @escaping () -> Void,
        onUseAsIs: @escaping () -> Void,
        onRestore: @escaping () -> Void
    ) {
        self.decision = decision
        self.errorMessage = errorMessage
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
                case .migrationRequired:
                    migrationContent
                case .contradiction(let messages):
                    contradictionContent(messages: messages)
                case .normal:
                    normalContent
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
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

    private var migrationContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            title("データを移行しています")
            Text("終わるまでこの画面でお待ちください。")
                .foregroundStyle(.secondary)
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
