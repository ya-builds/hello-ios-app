import Foundation
import SQLite3
import UIKit

/// A tag as stored in SQLite. The name remains the value used by
/// the existing screens and backup format, while the stable ID is
/// what relationships use inside the database. Deleted tags stay
/// as rows so past tasks keep their tag and recreating the same
/// name revives the same tag.
struct CoreTagRecord: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var kind: TagKind
    var color: String?
    var displayOrder: Int
    var hiddenFromTagBar: Bool
    /// Whether entries carrying this tag appear under
    /// 「すべて」. Optional so backups written before this
    /// setting existed decode as included (the initial value).
    var includeInAll: Bool? = nil
    var deletedAt: Date?

    var isIncludedInAll: Bool { includeInAll ?? true }
}

/// One immutable definition snapshot. A finished occurrence, and
/// every occurrence left behind by deleting its definition,
/// points at one of these instead of following later edits.
struct TaskDefinitionVersion: Codable, Equatable, Identifiable {
    var id: UUID
    var definitionID: UUID
    /// Every tag name at the moment the version was
    /// frozen. Deliberately a name snapshot, not only
    /// tag IDs: renaming or deleting a tag later must
    /// not rewrite the past.
    var tagNames: [String]
    /// The first frozen tag name, as older versions
    /// read it.
    var tagName: String {
        get { tagNames.first ?? "" }
        set { tagNames = TaskTags.normalized(newValue) }
    }
    var definition: TaskDefinition
    var createdAt: Date

    init(id: UUID = UUID(), definition: TaskDefinition,
         createdAt: Date = Date()) {
        self.id = id
        self.definitionID = definition.id
        self.tagNames = definition.tags
        self.definition = definition
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, definitionID, tagName, tagNames
        case definition, createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        definitionID = try container.decode(
            UUID.self, forKey: .definitionID)
        definition = try container.decode(
            TaskDefinition.self, forKey: .definition)
        if let decoded = try container.decodeIfPresent(
            [String].self, forKey: .tagNames) {
            tagNames = TaskTags.normalized(decoded)
        } else if let single = try container.decodeIfPresent(
            String.self, forKey: .tagName) {
            tagNames = TaskTags.normalized(single)
        } else {
            tagNames = definition.tags
        }
        createdAt = try container.decode(
            Date.self, forKey: .createdAt)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(definitionID, forKey: .definitionID)
        try container.encode(tagName, forKey: .tagName)
        try container.encode(tagNames, forKey: .tagNames)
        try container.encode(definition, forKey: .definition)
        try container.encode(createdAt, forKey: .createdAt)
    }
}

struct CoreLinkData: Equatable {
    var items: [LinkItem] = []
    var deletionPendingItems: [LinkItem] = []
    var categories: [String] = []
    var tagColors: [String: String] = [:]
    var hiddenFromTagBarTags: Set<String> = []
    /// Tags switched off for 「すべて」 (an entry stays in
    /// 「すべて」 while at least one of its tags is on, and
    /// untagged entries stay in). Missing means included.
    var excludedFromAllTags: Set<String> = []
    var displayOrder: [String] = []
    /// False only before the first database has been created.
    /// An intentionally empty category list is still data.
    var hasData: Bool = false
}

struct CoreTaskData: Equatable {
    var tagKinds: [String: TagKind] = [:]
    var definitions: [TaskDefinition] = []
    var deletedDefinitions: [TaskDefinition] = []
    var occurrences: [TaskOccurrence] = []
    var templates: [TaskTemplate] = []
    var versions: [TaskDefinitionVersion] = []
}

struct CoreNovelData: Equatable {
    var progressByItem: [String: NovelProgress] = [:]
    var episodeListsByItem: [String: [String]] = [:]
    /// Previous/next relations learned by opening or
    /// prefetching episode pages, as ordered segments
    /// (数珠つなぎ). Segments merge when a page joining
    /// them is seen. Kept beside the episode list, with
    /// the same backup / restore / shared-registration
    /// handling, so the displayed episode number follows
    /// the chain instead of first-saved order.
    var episodeChainsByItem: [String: [[String]]] = [:]
    /// Page URLs known to have no previous / no next
    /// episode when last seen.
    var episodeChainStartsByItem: [String: [String]] = [:]
    var episodeChainEndsByItem: [String: [String]] = [:]
}

/// One field of a targeted row update: leave it as
/// stored, or set it to a value (nil clears it).
/// Naming the two apart is what lets a check result
/// stamp the final-check date without touching the
/// link-broken mark, and the reverse.
enum CoreFieldUpdate<Value: Equatable>: Equatable {
    case unchanged
    case set(Value?)
}

/// The check metadata of one site registration:
/// 最終確認日時, the リンク切れ印 and the
/// ページ増加日時. These live in the site row's
/// payload; `CoreDatabase.updateSiteCheckMetadata`
/// rewrites only the named rows' payloads, in one
/// transaction, without touching tag relations or
/// display order.
struct SiteCheckMetadataUpdate: Equatable {
    var lastCheckedAt: CoreFieldUpdate<Date> = .unchanged
    var isLinkBroken: CoreFieldUpdate<Bool> = .unchanged
    var lastPageIncreasedAt: CoreFieldUpdate<Date> =
        .unchanged

    init(
        lastCheckedAt: CoreFieldUpdate<Date> = .unchanged,
        isLinkBroken: CoreFieldUpdate<Bool> = .unchanged,
        lastPageIncreasedAt: CoreFieldUpdate<Date> =
            .unchanged
    ) {
        self.lastCheckedAt = lastCheckedAt
        self.isLinkBroken = isLinkBroken
        self.lastPageIncreasedAt = lastPageIncreasedAt
    }
}

struct SavedPageCatalogEntry: Codable, Equatable, Identifiable {
    var siteID: UUID
    var urlString: String
    var normalizedURL: String
    var fileName: String
    var savedAt: Date
    var firstSavedAt: Date
    var etag: String?
    var lastModified: String?
    var byteCount: Int64
    /// Extracted novel text bytes for this page.
    /// Kept apart from `byteCount`, whose meaning
    /// (page data bytes) other comparisons rely on.
    var extractedByteCount: Int64 = 0
    /// Novel title / previous / next recorded at save
    /// time, copied from the page's metadata file into
    /// the catalogue when the page is saved, so episode
    /// numbers can be counted from the database alone
    /// without scanning the saved-page folders. Nil for
    /// a page saved before these were recorded (or a
    /// non-novel page); such a page simply carries no
    /// relation in the catalogue.
    var novelTitle: String? = nil
    /// Chapter heading recorded at save time, when
    /// the page itself carries one (the chapter's
    /// first page on some sites). Nil on the pages
    /// after it and on pages saved before headings
    /// were recorded.
    var novelChapterHeading: String? = nil
    var novelPreviousURL: String? = nil
    var novelNextURL: String? = nil
    var hasNovelText: Bool = false
    /// Whether the page-data file (本文ファイル, the
    /// saved HTML archive) is held. A text-only page
    /// whose page data was discarded after extraction
    /// records false. Nil means unrecorded: a row from
    /// before this was catalogued, or a writer that did
    /// not know; nil is never read as "no file".
    var hasArchive: Bool? = nil
    /// The address this page was fetched from
    /// (取得元アドレス), as recorded beside the page.
    /// Kept apart from `urlString`, the page's own
    /// identity. Nil when unrecorded.
    var sourceURLString: String? = nil
    /// Size and hash of the page HTML and of the
    /// extracted novel text record, as calculated when
    /// each was saved (the same records the page's
    /// metadata file and the backup manifest carry).
    /// Apart from `byteCount` / `extractedByteCount`,
    /// which are file / folder sizes other comparisons
    /// rely on. Nil when unrecorded; a size without
    /// its hash (or the reverse) is still just the
    /// record that was made.
    var htmlByteCount: Int64? = nil
    var htmlHash: String? = nil
    var novelTextByteCount: Int64? = nil
    var novelTextHash: String? = nil

    var id: String { siteID.uuidString + "|" + normalizedURL }

    init(
        siteID: UUID, urlString: String,
        normalizedURL: String, fileName: String,
        savedAt: Date, firstSavedAt: Date,
        etag: String?, lastModified: String?,
        byteCount: Int64, extractedByteCount: Int64 = 0,
        novelTitle: String? = nil,
        novelChapterHeading: String? = nil,
        novelPreviousURL: String? = nil,
        novelNextURL: String? = nil,
        hasNovelText: Bool = false,
        hasArchive: Bool? = nil,
        sourceURLString: String? = nil,
        htmlByteCount: Int64? = nil,
        htmlHash: String? = nil,
        novelTextByteCount: Int64? = nil,
        novelTextHash: String? = nil
    ) {
        self.siteID = siteID
        self.urlString = urlString
        self.normalizedURL = normalizedURL
        self.fileName = fileName
        self.savedAt = savedAt
        self.firstSavedAt = firstSavedAt
        self.etag = etag
        self.lastModified = lastModified
        self.byteCount = byteCount
        self.extractedByteCount = extractedByteCount
        self.novelTitle = novelTitle
        self.novelChapterHeading = novelChapterHeading
        self.novelPreviousURL = novelPreviousURL
        self.novelNextURL = novelNextURL
        self.hasNovelText = hasNovelText
        self.hasArchive = hasArchive
        self.sourceURLString = sourceURLString
        self.htmlByteCount = htmlByteCount
        self.htmlHash = htmlHash
        self.novelTextByteCount = novelTextByteCount
        self.novelTextHash = novelTextHash
    }

    enum CodingKeys: String, CodingKey {
        case siteID, urlString, normalizedURL, fileName
        case savedAt, firstSavedAt, etag, lastModified
        case byteCount, extractedByteCount
        case novelTitle, novelChapterHeading
        case novelPreviousURL, novelNextURL
        case hasNovelText
        case hasArchive, sourceURLString
        case htmlByteCount, htmlHash
        case novelTextByteCount, novelTextHash
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self)
        siteID = try container.decode(
            UUID.self, forKey: .siteID)
        urlString = try container.decode(
            String.self, forKey: .urlString)
        normalizedURL = try container.decode(
            String.self, forKey: .normalizedURL)
        fileName = try container.decode(
            String.self, forKey: .fileName)
        savedAt = try container.decode(
            Date.self, forKey: .savedAt)
        firstSavedAt = try container.decode(
            Date.self, forKey: .firstSavedAt)
        etag = try container.decodeIfPresent(
            String.self, forKey: .etag)
        lastModified = try container.decodeIfPresent(
            String.self, forKey: .lastModified)
        byteCount = try container.decode(
            Int64.self, forKey: .byteCount)
        extractedByteCount = try container.decodeIfPresent(
            Int64.self, forKey: .extractedByteCount) ?? 0
        novelTitle = try container.decodeIfPresent(
            String.self, forKey: .novelTitle)
        novelChapterHeading = try container.decodeIfPresent(
            String.self, forKey: .novelChapterHeading)
        novelPreviousURL = try container.decodeIfPresent(
            String.self, forKey: .novelPreviousURL)
        novelNextURL = try container.decodeIfPresent(
            String.self, forKey: .novelNextURL)
        hasNovelText = try container.decodeIfPresent(
            Bool.self, forKey: .hasNovelText) ?? false
        // Optional records added later: a backup or
        // catalogue form written before them (or one
        // that simply did not record them) decodes with
        // these unrecorded, never as absent files.
        hasArchive = try container.decodeIfPresent(
            Bool.self, forKey: .hasArchive)
        sourceURLString = try container.decodeIfPresent(
            String.self, forKey: .sourceURLString)
        htmlByteCount = try container.decodeIfPresent(
            Int64.self, forKey: .htmlByteCount)
        htmlHash = try container.decodeIfPresent(
            String.self, forKey: .htmlHash)
        novelTextByteCount = try container.decodeIfPresent(
            Int64.self, forKey: .novelTextByteCount)
        novelTextHash = try container.decodeIfPresent(
            String.self, forKey: .novelTextHash)
    }
}

/// One episode's contents record: the episode title
/// and the chapter heading it belongs to, recorded
/// in the database when a page is saved or extracted
/// (the episode page itself, or a contents page
/// naming the episode), never by re-reading a saved
/// contents page when the contents is opened. The
/// heading is the chapter the episode belongs to,
/// not only the heading printed above it: the
/// contents shows it once, where it first appears,
/// and not again while the same heading continues.
/// Kept apart from the saved-page catalogue because
/// an episode that is not saved yet can already have
/// a title and a heading from a contents page, and
/// deleting a saved page does not delete them.
/// Travels in backups with the other novel records;
/// an older backup without it keeps the current
/// records, like the episode chains.
struct NovelContentsRecord: Codable, Equatable {
    var urlString: String
    var normalizedURL: String
    var title: String? = nil
    var chapterHeading: String? = nil
    /// Which registered contents page named this
    /// episode (0-based, registration order) and its
    /// order on that page, when the record came from
    /// a contents page. Lets a later contents page
    /// carry the heading across the page boundary
    /// from the records alone. Nil for a record that
    /// only ever came from the episode page itself.
    var contentsIndex: Int? = nil
    var contentsOrder: Int? = nil
}

/// Episode numbers of one novel registration, held in
/// the database so the list only reads them: current
/// episode, known total, furthest connected saved
/// episode, the unread difference behind the list dot,
/// and the "現在/総数(保存済み一番先)" text. Written
/// when a page is saved or deleted, when the reader
/// moves, and when the base page or novel domains
/// change; never recomputed while the list is drawn
/// or scrolled. Derived from the saved pages and the
/// reading position, so it is not part of a backup:
/// a restore clears it and the next save / read (or
/// the restore's own saved-page placement) writes it
/// again.
struct NovelEpisodeNumbersRecord: Codable, Equatable {
    var currentEpisode: Int?
    var totalEpisodes: Int?
    var furthestSavedEpisode: Int?
    var difference: Int = 0
    var progressText: String?
}

/// Everything that used to be spread over the centre-data
/// UserDefaults keys, in the model shapes the rest of the app
/// already uses. Migration and restore build one of these first,
/// validate it, and only then write it in one transaction.
struct CoreDataSnapshot: Equatable {
    var tags: [CoreTagRecord] = []
    var displayOrder: [String] = []
    var items: [LinkItem] = []
    var deletionPendingItems: [LinkItem] = []
    var tagKinds: [String: TagKind] = [:]
    var definitions: [TaskDefinition] = []
    var deletedDefinitions: [TaskDefinition] = []
    var occurrences: [TaskOccurrence] = []
    var templates: [TaskTemplate] = []
    var versions: [TaskDefinitionVersion] = []
    var dayRecords: [String: DayRecord] = [:]
    var doneHistory: [DoneHistoryEntry] = []
    var doneHistorySeeded: Bool = false
    var novel = CoreNovelData()
    var savedPages: [SavedPageCatalogEntry] = []
    var points: PointsBackupState?
    var healthAwardedPeriodKeys: [String] = []
    var reminders: [ReminderItem] = []
    var dayPeriods: [DayPeriodOverride] = []
    var seeded: Bool = false
}

enum CoreDatabaseError: LocalizedError {
    case unavailable(String)
    case invalidData(String)
    case sqlite(String, code: Int32? = nil)

    var errorDescription: String? {
        switch self {
        case .unavailable(let message),
             .invalidData(let message):
            return message
        case .sqlite:
            // SQLite's own wording (for example
            // "authorization denied") is diagnostic detail,
            // not a user-facing explanation.
            return "データベース：今は保存データを読めません。端末のロック解除後に開き直してください。"
        }
    }

    /// Raw detail kept for diagnostics only.
    var diagnosticDescription: String {
        switch self {
        case .unavailable(let message),
             .invalidData(let message):
            return message
        case .sqlite(let message, let code):
            if let code {
                return "sqlite code=\(code) message=\(message)"
            }
            return "sqlite message=\(message)"
        }
    }

    /// SQLITE_AUTH / SQLITE_CANTOPEN while protected data is
    /// not yet available is a temporary state after a reboot,
    /// not evidence that the stored data is broken.
    var isTemporarilyUnavailable: Bool {
        guard case .sqlite(let message, let code) = self else {
            return false
        }
        if code == SQLITE_AUTH || code == SQLITE_CANTOPEN {
            return true
        }
        let lowered = message.lowercased()
        return lowered.contains("authorization denied")
            || lowered.contains("unable to open database file")
    }
}

enum CoreDatabaseValue: Equatable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)
}

/// Minimal SQLite wrapper. The app links the system SQLite
/// directly; there is no package dependency and no database in
/// the App Group. Widget / Watch / share surfaces keep using
/// their display copies and pending actions, and only the main
/// app opens this file.
final class SQLiteConnection {
    private var handle: OpaquePointer?
    let url: URL

    /// `createIfMissing` is only for building a new database
    /// file on purpose (the temporary migration / restore
    /// database). Opening the production database passes
    /// false, so a save that runs before the first database
    /// exists, or after it was removed, fails instead of
    /// silently creating an empty file that would then look
    /// like a broken database. A read-only open likewise
    /// creates nothing: it is how a possibly broken / empty
    /// database file is inspected before anyone touches it.
    init(url: URL, readOnly: Bool = false,
         createIfMissing: Bool = true) throws {
        self.url = url
        if !readOnly, createIfMissing {
            let directory = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
        }
        var opened: OpaquePointer?
        let flags: Int32
        if readOnly {
            flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        } else if createIfMissing {
            flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
                | SQLITE_OPEN_FULLMUTEX
        } else {
            flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        }
        let result = sqlite3_open_v2(url.path, &opened, flags, nil)
        guard result == SQLITE_OK, let opened else {
            let message = opened.map {
                String(cString: sqlite3_errmsg($0))
            } ?? "SQLiteを開けませんでした"
            if let opened { sqlite3_close(opened) }
            throw CoreDatabaseError.sqlite(message, code: result)
        }
        handle = opened
        sqlite3_busy_timeout(opened, 5_000)
        do {
            try execute("PRAGMA foreign_keys = ON")
            if !readOnly {
                try execute("PRAGMA journal_mode = WAL")
                try execute("PRAGMA synchronous = FULL")
            }
        } catch {
            sqlite3_close(opened)
            handle = nil
            throw error
        }
    }

    deinit { close() }

    /// Folds the WAL back into the main file so the database
    /// can be moved as a single file.
    func checkpoint() throws {
        _ = try query("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    func close() {
        if let handle {
            sqlite3_close(handle)
            self.handle = nil
        }
    }

    private var lastError: String {
        guard let handle else { return "SQLiteが閉じています" }
        return String(cString: sqlite3_errmsg(handle))
    }

    private var lastErrorCode: Int32? {
        guard let handle else { return nil }
        return sqlite3_errcode(handle)
    }

    func execute(_ sql: String,
                 values: [CoreDatabaseValue] = []) throws {
        _ = try query(sql, values: values)
    }

    @discardableResult
    func query(_ sql: String,
               values: [CoreDatabaseValue] = [])
        throws -> [[CoreDatabaseValue]] {
        guard let handle else {
            throw CoreDatabaseError.sqlite("SQLiteが閉じています")
        }
        var statement: OpaquePointer?
        let prepare = sqlite3_prepare_v2(
            handle, sql, -1, &statement, nil)
        guard prepare == SQLITE_OK, let statement else {
            throw CoreDatabaseError.sqlite(lastError, code: lastErrorCode)
        }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let bound: Int32
            switch value {
            case .null:
                bound = sqlite3_bind_null(statement, index)
            case .int(let number):
                bound = sqlite3_bind_int64(statement, index, number)
            case .double(let number):
                bound = sqlite3_bind_double(statement, index, number)
            case .text(let text):
                bound = text.withCString {
                    sqlite3_bind_text(
                        statement, index, $0, -1,
                        unsafeBitCast(
                            -1, to: sqlite3_destructor_type.self))
                }
            case .blob(let data):
                bound = data.withUnsafeBytes { bytes in
                    sqlite3_bind_blob(
                        statement, index, bytes.baseAddress,
                        Int32(data.count),
                        unsafeBitCast(
                            -1, to: sqlite3_destructor_type.self))
                }
            }
            guard bound == SQLITE_OK else {
                throw CoreDatabaseError.sqlite(lastError, code: lastErrorCode)
            }
        }
        var rows: [[CoreDatabaseValue]] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_ROW {
                let count = sqlite3_column_count(statement)
                var row: [CoreDatabaseValue] = []
                for column in 0..<count {
                    switch sqlite3_column_type(statement, column) {
                    case SQLITE_INTEGER:
                        row.append(.int(
                            sqlite3_column_int64(statement, column)))
                    case SQLITE_FLOAT:
                        row.append(.double(
                            sqlite3_column_double(statement, column)))
                    case SQLITE_TEXT:
                        if let text = sqlite3_column_text(
                            statement, column) {
                            row.append(.text(String(cString: text)))
                        } else {
                            row.append(.null)
                        }
                    case SQLITE_BLOB:
                        let length = Int(sqlite3_column_bytes(
                            statement, column))
                        if length > 0,
                           let bytes = sqlite3_column_blob(
                               statement, column) {
                            row.append(.blob(Data(
                                bytes: bytes, count: length)))
                        } else {
                            row.append(.blob(Data()))
                        }
                    default:
                        row.append(.null)
                    }
                }
                rows.append(row)
            } else if step == SQLITE_DONE {
                return rows
            } else {
                throw CoreDatabaseError.sqlite(lastError, code: lastErrorCode)
            }
        }
    }
}

extension CoreDatabaseValue {
    var string: String? {
        if case .text(let value) = self { return value }
        return nil
    }
    var int: Int64? {
        if case .int(let value) = self { return value }
        return nil
    }
    var double: Double? {
        switch self {
        case .double(let value): return value
        case .int(let value): return Double(value)
        default: return nil
        }
    }
    var data: Data? {
        if case .blob(let value) = self { return value }
        return nil
    }
    var date: Date? {
        double.map { Date(timeIntervalSince1970: $0) }
    }
}

enum CoreJSON {
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type,
                                     from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }

    static func payload<T: Encodable>(_ value: T) -> CoreDatabaseValue {
        .blob((try? encode(value)) ?? Data())
    }

    static func text(_ value: String?) -> CoreDatabaseValue {
        value.map(CoreDatabaseValue.text) ?? .null
    }

    static func date(_ value: Date?) -> CoreDatabaseValue {
        value.map { .double($0.timeIntervalSince1970) } ?? .null
    }

    static func bool(_ value: Bool) -> CoreDatabaseValue {
        .int(value ? 1 : 0)
    }
}

enum CoreDatabaseSchema {
    static let version = 1

    /// Identity key of a registered site URL, for the
    /// `sites.normalized_url_key` column and same-URL
    /// sibling lookup. This is not a second
    /// normalisation: it is the existing one
    /// (`PageArchiveStore.normalizedRegisteredURLKey`,
    /// which is `SharedURLNormalization`), the same
    /// judgement same-URL grouping and saved-page
    /// sharing already use, so the column can never
    /// disagree with them. Nil when the string is not
    /// a URL at all; such a registration has no
    /// siblings, exactly as the grouping judges it.
    static func normalizedRegisteredURLKey(
        for urlString: String
    ) -> String? {
        URL(string: urlString).map(
            PageArchiveStore.normalizedRegisteredURLKey)
    }

    static func create(in db: SQLiteConnection) throws {
        let statements = [
            """
            CREATE TABLE IF NOT EXISTS meta (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS tags (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL UNIQUE,
                kind TEXT NOT NULL CHECK (kind IN ('normal','task')),
                color TEXT,
                display_order INTEGER NOT NULL,
                hidden_from_tag_bar INTEGER NOT NULL DEFAULT 0,
                include_in_all INTEGER NOT NULL DEFAULT 1,
                deleted_at REAL
            )
            """,
            "CREATE INDEX IF NOT EXISTS tags_active_order ON tags(deleted_at, display_order)",
            """
            CREATE TABLE IF NOT EXISTS sites (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                url TEXT NOT NULL,
                normalized_url_key TEXT,
                sort_order INTEGER NOT NULL,
                deletion_pending_at REAL,
                payload_json BLOB NOT NULL
            )
            """,
            "CREATE INDEX IF NOT EXISTS sites_order ON sites(deletion_pending_at, sort_order)",
            "CREATE INDEX IF NOT EXISTS sites_url ON sites(url)",
            "CREATE INDEX IF NOT EXISTS sites_normalized_url_key ON sites(normalized_url_key)",
            """
            CREATE TABLE IF NOT EXISTS site_tags (
                site_id TEXT NOT NULL REFERENCES sites(id) ON DELETE CASCADE,
                tag_id TEXT NOT NULL REFERENCES tags(id) ON DELETE RESTRICT,
                sort_order INTEGER NOT NULL,
                PRIMARY KEY (site_id, tag_id),
                UNIQUE (site_id, sort_order)
            )
            """,
            "CREATE INDEX IF NOT EXISTS site_tags_tag ON site_tags(tag_id, site_id)",
            """
            CREATE TABLE IF NOT EXISTS task_definitions (
                id TEXT PRIMARY KEY,
                tag_id TEXT REFERENCES tags(id) ON DELETE RESTRICT,
                tag_name TEXT NOT NULL,
                text TEXT NOT NULL,
                repeat_kind TEXT NOT NULL,
                start_day REAL NOT NULL,
                end_day REAL,
                is_enabled INTEGER NOT NULL,
                deleted_at REAL,
                sort_order INTEGER NOT NULL,
                payload_json BLOB NOT NULL
            )
            """,
            "CREATE INDEX IF NOT EXISTS task_definitions_active ON task_definitions(deleted_at, sort_order)",
            "CREATE INDEX IF NOT EXISTS task_definitions_tag ON task_definitions(tag_id, deleted_at)",
            """
            CREATE TABLE IF NOT EXISTS task_definition_versions (
                id TEXT PRIMARY KEY,
                definition_id TEXT NOT NULL,
                tag_id TEXT REFERENCES tags(id) ON DELETE RESTRICT,
                tag_name TEXT NOT NULL,
                content_hash TEXT NOT NULL UNIQUE,
                created_at REAL NOT NULL,
                payload_json BLOB NOT NULL
            )
            """,
            "CREATE INDEX IF NOT EXISTS task_versions_definition ON task_definition_versions(definition_id)",
            """
            CREATE TABLE IF NOT EXISTS task_occurrences (
                id TEXT PRIMARY KEY,
                definition_id TEXT NOT NULL REFERENCES task_definitions(id) ON DELETE RESTRICT,
                version_id TEXT REFERENCES task_definition_versions(id) ON DELETE RESTRICT,
                status TEXT NOT NULL,
                scheduled_day REAL NOT NULL,
                effective_day REAL NOT NULL,
                finished_logical_day REAL,
                sort_order INTEGER NOT NULL,
                payload_json BLOB NOT NULL
            )
            """,
            "CREATE INDEX IF NOT EXISTS task_occurrences_status_day ON task_occurrences(status, effective_day, sort_order)",
            "CREATE INDEX IF NOT EXISTS task_occurrences_definition ON task_occurrences(definition_id, scheduled_day)",
            "CREATE INDEX IF NOT EXISTS task_occurrences_version ON task_occurrences(version_id)",
            """
            CREATE TABLE IF NOT EXISTS task_templates (
                id TEXT PRIMARY KEY,
                tag_id TEXT REFERENCES tags(id) ON DELETE RESTRICT,
                tag_name TEXT NOT NULL,
                sort_order INTEGER NOT NULL,
                payload_json BLOB NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS day_records (
                day_key TEXT PRIMARY KEY,
                photo_file_name TEXT,
                payload_json BLOB NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS done_history (
                id TEXT PRIMARY KEY,
                kind TEXT NOT NULL CHECK (kind IN ('site','task')),
                source_id TEXT NOT NULL,
                logical_day REAL NOT NULL,
                completed_at REAL NOT NULL,
                name TEXT NOT NULL,
                sort_order INTEGER NOT NULL,
                payload_json BLOB NOT NULL,
                UNIQUE (kind, source_id, logical_day)
            )
            """,
            "CREATE INDEX IF NOT EXISTS done_history_day ON done_history(logical_day, completed_at)",
            """
            CREATE TABLE IF NOT EXISTS novel_progress (
                site_id TEXT PRIMARY KEY,
                url TEXT NOT NULL,
                payload_json BLOB NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS novel_episodes (
                site_id TEXT NOT NULL,
                sort_order INTEGER NOT NULL,
                url TEXT NOT NULL,
                PRIMARY KEY (site_id, sort_order)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS novel_episode_chains (
                site_id TEXT NOT NULL,
                chain_index INTEGER NOT NULL,
                sort_order INTEGER NOT NULL,
                url TEXT NOT NULL,
                is_start INTEGER NOT NULL DEFAULT 0,
                is_end INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (site_id, chain_index, sort_order)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS novel_episode_numbers (
                site_id TEXT PRIMARY KEY,
                current_episode INTEGER,
                total_episodes INTEGER,
                furthest_saved_episode INTEGER,
                difference INTEGER NOT NULL DEFAULT 0,
                progress_text TEXT
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS novel_contents_records (
                site_id TEXT NOT NULL,
                normalized_url TEXT NOT NULL,
                url TEXT NOT NULL,
                title TEXT,
                chapter_heading TEXT,
                contents_index INTEGER,
                contents_order INTEGER,
                PRIMARY KEY (site_id, normalized_url)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS saved_pages (
                site_id TEXT NOT NULL REFERENCES sites(id) ON DELETE CASCADE,
                normalized_url TEXT NOT NULL,
                url TEXT NOT NULL,
                file_name TEXT NOT NULL,
                saved_at REAL NOT NULL,
                first_saved_at REAL NOT NULL,
                etag TEXT,
                last_modified TEXT,
                byte_count INTEGER NOT NULL DEFAULT 0,
                extracted_byte_count INTEGER NOT NULL DEFAULT 0,
                novel_title TEXT,
                novel_chapter_heading TEXT,
                novel_previous_url TEXT,
                novel_next_url TEXT,
                has_novel_text INTEGER NOT NULL DEFAULT 0,
                has_archive INTEGER,
                source_url TEXT,
                html_byte_count INTEGER,
                html_hash TEXT,
                novel_text_byte_count INTEGER,
                novel_text_hash TEXT,
                PRIMARY KEY (site_id, normalized_url)
            )
            """,
            "CREATE INDEX IF NOT EXISTS saved_pages_site_order ON saved_pages(site_id, first_saved_at)",
            """
            CREATE TABLE IF NOT EXISTS points_account (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                balance INTEGER NOT NULL,
                activated_at REAL NOT NULL,
                unlock_price_version INTEGER
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS point_unlocks (
                unlock_id TEXT PRIMARY KEY
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS point_awards (
                award_key TEXT PRIMARY KEY,
                points INTEGER,
                awarded_at REAL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS health_awards (
                period_key TEXT PRIMARY KEY
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS reminders (
                id TEXT PRIMARY KEY,
                sort_order INTEGER NOT NULL,
                is_enabled INTEGER NOT NULL,
                link_id TEXT,
                payload_json BLOB NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS day_periods (
                id TEXT PRIMARY KEY,
                start_day_key TEXT NOT NULL,
                end_day_key TEXT NOT NULL,
                kind TEXT NOT NULL,
                payload_json BLOB NOT NULL,
                CHECK (start_day_key <= end_day_key)
            )
            """,
            """
            CREATE TRIGGER IF NOT EXISTS day_periods_no_overlap_insert
            BEFORE INSERT ON day_periods
            WHEN EXISTS (
                SELECT 1 FROM day_periods
                WHERE NEW.start_day_key <= end_day_key
                  AND start_day_key <= NEW.end_day_key
            )
            BEGIN
                SELECT RAISE(ABORT, 'day period overlap');
            END
            """,
            """
            CREATE TRIGGER IF NOT EXISTS day_periods_no_overlap_update
            BEFORE UPDATE ON day_periods
            WHEN EXISTS (
                SELECT 1 FROM day_periods
                WHERE id <> NEW.id
                  AND NEW.start_day_key <= end_day_key
                  AND start_day_key <= NEW.end_day_key
            )
            BEGIN
                SELECT RAISE(ABORT, 'day period overlap');
            END
            """
        ]
        for statement in statements {
            try db.execute(statement)
        }
        try migrateInPlace(in: db)
        try db.execute(
            "INSERT INTO meta(key,value) VALUES('schema_version',?) "
                + "ON CONFLICT(key) DO UPDATE SET value=excluded.value",
            values: [.text(String(version))])
    }

    /// In-place additions for databases created by earlier
    /// builds of schema version 1: the tag 「すべて」 switch
    /// column (existing tags stay included), the saved-page
    /// catalogue table and its ETag / Last-Modified columns
    /// (a database from before the catalogue existed gains
    /// an empty one, which the file-side migration then
    /// fills), and dropping the non-negative balance check
    /// (revoking points after they were spent may take the
    /// balance below zero). Runs on every open, including
    /// the pre-startup-check migration
    /// (`migrateExistingDatabaseForStartupCheck`), so the
    /// read-only snapshot that follows always sees the
    /// newest columns; each step is a no-op once applied.
    static func migrateInPlace(in db: SQLiteConnection) throws {
        // Episode previous/next chains, added after the
        // first schema-1 builds. Existing databases gain
        // an empty table; relations are learned again by
        // opening / prefetching pages, and nothing already
        // stored is touched.
        try db.execute("""
            CREATE TABLE IF NOT EXISTS novel_episode_chains (
                site_id TEXT NOT NULL,
                chain_index INTEGER NOT NULL,
                sort_order INTEGER NOT NULL,
                url TEXT NOT NULL,
                is_start INTEGER NOT NULL DEFAULT 0,
                is_end INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (site_id, chain_index, sort_order)
            )
            """)
        // Episode numbers held for the list, added after
        // the first schema-1 builds. Existing databases
        // gain an empty table; a novel's numbers are
        // written at its next save / read, and the list
        // shows no numbers until then. Nothing already
        // stored is converted.
        try db.execute("""
            CREATE TABLE IF NOT EXISTS novel_episode_numbers (
                site_id TEXT PRIMARY KEY,
                current_episode INTEGER,
                total_episodes INTEGER,
                furthest_saved_episode INTEGER,
                difference INTEGER NOT NULL DEFAULT 0,
                progress_text TEXT
            )
            """)
        // Contents records (episode title / chapter
        // heading per episode), added with the held
        // contents. Existing databases gain an empty
        // table; records are written at the next save
        // or extraction of each page, and nothing
        // already stored is converted.
        try db.execute("""
            CREATE TABLE IF NOT EXISTS novel_contents_records (
                site_id TEXT NOT NULL,
                normalized_url TEXT NOT NULL,
                url TEXT NOT NULL,
                title TEXT,
                chapter_heading TEXT,
                contents_index INTEGER,
                contents_order INTEGER,
                PRIMARY KEY (site_id, normalized_url)
            )
            """)
        try db.execute("""
            CREATE TABLE IF NOT EXISTS saved_pages (
                site_id TEXT NOT NULL REFERENCES sites(id) ON DELETE CASCADE,
                normalized_url TEXT NOT NULL,
                url TEXT NOT NULL,
                file_name TEXT NOT NULL,
                saved_at REAL NOT NULL,
                first_saved_at REAL NOT NULL,
                etag TEXT,
                last_modified TEXT,
                byte_count INTEGER NOT NULL DEFAULT 0,
                extracted_byte_count INTEGER NOT NULL DEFAULT 0,
                novel_title TEXT,
                novel_chapter_heading TEXT,
                novel_previous_url TEXT,
                novel_next_url TEXT,
                has_novel_text INTEGER NOT NULL DEFAULT 0,
                has_archive INTEGER,
                source_url TEXT,
                html_byte_count INTEGER,
                html_hash TEXT,
                novel_text_byte_count INTEGER,
                novel_text_hash TEXT,
                PRIMARY KEY (site_id, normalized_url)
            )
            """)
        try db.execute(
            "CREATE INDEX IF NOT EXISTS saved_pages_site_order "
                + "ON saved_pages(site_id, first_saved_at)")
        let savedPageColumns = try db.query(
            "PRAGMA table_info(saved_pages)")
            .compactMap { $0.count > 1 ? $0[1].string : nil }
        // Columns a catalogue table from an earlier build
        // may not have yet. Added columns carry defaults so
        // existing rows stay readable; the validators of a
        // page saved before they existed are simply absent
        // until the page is saved again.
        let savedPageAdditions: [(String, String)] = [
            ("url", "TEXT NOT NULL DEFAULT ''"),
            ("file_name", "TEXT NOT NULL DEFAULT ''"),
            ("saved_at", "REAL NOT NULL DEFAULT 0"),
            ("first_saved_at", "REAL NOT NULL DEFAULT 0"),
            ("etag", "TEXT"),
            ("last_modified", "TEXT"),
            ("byte_count", "INTEGER NOT NULL DEFAULT 0"),
            ("extracted_byte_count",
             "INTEGER NOT NULL DEFAULT 0"),
            ("novel_title", "TEXT"),
            ("novel_chapter_heading", "TEXT"),
            ("novel_previous_url", "TEXT"),
            ("novel_next_url", "TEXT"),
            ("has_novel_text",
             "INTEGER NOT NULL DEFAULT 0"),
            // Optional records: no default, so a row
            // from before they were catalogued stays
            // unrecorded (NULL) until its page is
            // saved again by a writer that knows them.
            ("has_archive", "INTEGER"),
            ("source_url", "TEXT"),
            ("html_byte_count", "INTEGER"),
            ("html_hash", "TEXT"),
            ("novel_text_byte_count", "INTEGER"),
            ("novel_text_hash", "TEXT"),
        ]
        for (column, definition) in savedPageAdditions
        where !savedPageColumns.contains(column) {
            try db.execute(
                "ALTER TABLE saved_pages ADD COLUMN "
                    + "\(column) \(definition)")
        }
        let tagColumns = try db.query("PRAGMA table_info(tags)")
            .compactMap { $0.count > 1 ? $0[1].string : nil }
        if !tagColumns.isEmpty,
           !tagColumns.contains("include_in_all") {
            try db.execute(
                "ALTER TABLE tags ADD COLUMN include_in_all "
                    + "INTEGER NOT NULL DEFAULT 1")
        }
        // Same-URL sibling lookup by index instead of
        // normalising every registered URL on each
        // search: the normalised key of the registered
        // URL, beside the URL itself (which is never
        // rewritten). Existing rows are filled in once,
        // here; the meta mark records that the fill
        // happened, so later opens do not rescan, and
        // rows written afterwards carry their key from
        // `writeSites` (the one site writer). A
        // registered URL that is not a URL keeps a NULL
        // key and has no siblings.
        let siteColumns = try db.query(
            "PRAGMA table_info(sites)")
            .compactMap { $0.count > 1 ? $0[1].string : nil }
        if !siteColumns.isEmpty {
            if !siteColumns.contains("normalized_url_key") {
                try db.execute(
                    "ALTER TABLE sites ADD COLUMN "
                        + "normalized_url_key TEXT")
            }
            try db.execute(
                "CREATE INDEX IF NOT EXISTS "
                    + "sites_normalized_url_key "
                    + "ON sites(normalized_url_key)")
            let metaTables = try db.query(
                "SELECT name FROM sqlite_master "
                    + "WHERE type = 'table' AND name = 'meta'")
            let backfilledMark = metaTables.isEmpty
                ? nil
                : try CoreDatabase.metaValue(
                    "sites_normalized_url_key_backfilled",
                    in: db)
            let backfilled = backfilledMark == "1"
            if !backfilled {
                for row in try db.query(
                    "SELECT id,url FROM sites "
                        + "WHERE normalized_url_key IS NULL") {
                    guard row.count == 2,
                          let id = row[0].string,
                          let url = row[1].string,
                          let key =
                            normalizedRegisteredURLKey(
                                for: url)
                    else { continue }
                    try db.execute(
                        "UPDATE sites SET "
                            + "normalized_url_key = ? "
                            + "WHERE id = ?",
                        values: [.text(key), .text(id)])
                }
                if !metaTables.isEmpty {
                    try CoreDatabase.setMeta(
                        "sites_normalized_url_key_backfilled",
                        "1", in: db)
                }
            }
        }
        let accountSQL = try db.query(
            "SELECT sql FROM sqlite_master WHERE type = 'table' "
                + "AND name = 'points_account'")
            .first?.first?.string ?? ""
        if accountSQL.contains("CHECK (balance >= 0)") {
            try db.execute("BEGIN IMMEDIATE")
            do {
                try db.execute("""
                    CREATE TABLE points_account_new (
                        id INTEGER PRIMARY KEY CHECK (id = 1),
                        balance INTEGER NOT NULL,
                        activated_at REAL NOT NULL,
                        unlock_price_version INTEGER
                    )
                    """)
                try db.execute(
                    "INSERT INTO points_account_new "
                        + "SELECT id,balance,activated_at,"
                        + "unlock_price_version FROM points_account")
                try db.execute("DROP TABLE points_account")
                try db.execute(
                    "ALTER TABLE points_account_new "
                        + "RENAME TO points_account")
                try db.execute("COMMIT")
            } catch {
                try? db.execute("ROLLBACK")
                throw error
            }
        }
    }
}

enum CoreDatabasePreparation: Equatable {
    case ready
    case newInstall
    case migrationRequired
    /// The database exists but cannot be opened yet, most
    /// likely because protected data is unavailable before
    /// the first unlock after a reboot. This is not a
    /// contradiction and must be rechecked when protected
    /// data becomes available or the app returns to the
    /// foreground.
    case temporarilyUnavailable([String])
    /// `protectAll` is true when the database itself cannot
    /// be trusted (unreadable, broken relations, missing
    /// first-launch flag), so no unit may be overwritten. It
    /// is false when the data read fine and only the marker
    /// file is missing, which the user's choice can repair.
    case anomaly([String], protectAll: Bool)
}

enum CoreDatabase {
    static let fileName = "mainichi-chotto.sqlite3"
    static let temporaryFileName = "mainichi-chotto-migration.sqlite3"

    static let legacyKeys = [
        "pocketLink.items.v1",
        "pocketLink.categories.v1",
        "pocketLink.tagColors.v1",
        "pocketLink.hiddenFromTagBarTags.v1",
        "pocketLink.tagDisplayOrder",
        "pocketLink.taskFeature.v1",
        "pocketLink.dayRecords.v1",
        "pocketLink.doneHistory.v1",
        "pocketLink.doneHistorySeeded.v1",
        "pocketLink.novelProgress.v1",
        "pocketLink.novelEpisodeLists.v1",
        "pocketLink.points.v1",
        "pocketLink.reminders.v1",
        "pocketLink.dayPeriodOverrides",
        "pocketLink.seeded.v1"
    ]

    private static let lock = NSRecursiveLock()
    private nonisolated(unsafe) static var connection: SQLiteConnection?
    private nonisolated(unsafe) static var transactionDepth = 0
    private nonisolated(unsafe) static var restoreTransactionActive = false

    static var directory: URL? {
        FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask).first
    }

    static var databaseURL: URL? {
        directory?.appendingPathComponent(fileName)
    }

    static var temporaryDatabaseURL: URL? {
        directory?.appendingPathComponent(temporaryFileName)
    }

    static var databaseExists: Bool {
        guard let databaseURL else { return false }
        return FileManager.default.fileExists(atPath: databaseURL.path)
    }

    static var legacyDataExists: Bool {
        let defaults = UserDefaults.standard
        if legacyKeys.contains(where: {
            defaults.object(forKey: $0) != nil
        }) {
            return true
        }
        // Health settings stay in UserDefaults, but an awarded
        // period key inside the old combined value is centre
        // data and must be migrated before it can be separated.
        if let data = defaults.data(
            forKey: "pocketLink.healthSteps.v1"),
           let state = try? JSONDecoder().decode(
               HealthStepsState.self, from: data),
           !state.awardedPeriodKeys.isEmpty {
            return true
        }
        return false
    }

    /// Identity of a file on disk (device + inode), used to
    /// tell "the same database file as last time" apart from
    /// "a different file was put in its place". Normal SQLite
    /// writes keep the identity; replacing, moving or
    /// deleting the file changes or removes it. Size and
    /// modification time are deliberately not part of this:
    /// our own writes change those on every save, so keying
    /// the cache on them would re-run a full integrity check
    /// after every write. The remaining gap is an external
    /// in-place overwrite of the same file, which no identity
    /// check can see; SQLite itself reports that on access.
    private struct FileIdentity: Equatable {
        var device: UInt64
        var inode: UInt64
    }

    private static func fileIdentity(
        at url: URL?
    ) -> FileIdentity? {
        guard let url,
              let attributes = try? FileManager.default
                  .attributesOfItem(atPath: url.path),
              let device = attributes[.systemNumber]
                  as? NSNumber,
              let inode = attributes[.systemFileNumber]
                  as? NSNumber
        else { return nil }
        return FileIdentity(
            device: device.uint64Value,
            inode: inode.uint64Value)
    }

    /// Cached startup decision for one database file and one
    /// marker file. Routine loads and saves are frequent, and
    /// inspecting the database means a full integrity and
    /// foreign-key check, so a decision (ready or anomaly,
    /// including a newer `schema_version`) is reused while
    /// both files are still the same files. Any change to
    /// either identity discards the cache and the stale
    /// connection with it, so an externally swapped or
    /// deleted database is never trusted on an old `ready`.
    private struct PreparationCache {
        var database: FileIdentity
        var marker: FileIdentity?
        var result: CoreDatabasePreparation
        /// Known once the database has been inspected or
        /// installed by us; nil when inspection failed before
        /// the flags could be read.
        var migrationCompleted: Bool?
    }

    private nonisolated(unsafe) static var preparationCache: PreparationCache?
    /// Identity of the file the open connection points at.
    private nonisolated(unsafe) static var connectionDatabaseIdentity: FileIdentity?
    /// Database identity whose legacy values have already
    /// been checked (and reconciled away when migration had
    /// completed) in this process, so `prepareForUse` does
    /// not scan the legacy defaults keys, or re-inspect the
    /// database, on every load. A different database file, or
    /// the next process launch, checks again. Legacy values
    /// written after this point in the same process (the
    /// health awarded keys held in settings while points are
    /// protected are the known case) are therefore left for
    /// their owner to save into the database, never cleared
    /// by reconciliation behind its back.
    private nonisolated(unsafe) static var legacyReconciledDatabase: FileIdentity?

    /// Drops the cached decision and, outside a transaction,
    /// the connection that pointed at the old file. Inside a
    /// transaction the connection is left alone here;
    /// `openLocked` refuses to keep using it instead.
    private static func invalidatePreparationCacheLocked() {
        preparationCache = nil
        legacyReconciledDatabase = nil
        if transactionDepth == 0, connection != nil {
            connection?.close()
            connection = nil
            connectionDatabaseIdentity = nil
        }
    }

    /// Records a database that has just passed inspection
    /// (or was just installed and marked) as ready, keyed to
    /// the files as they are now.
    private static func markVerifiedReadyLocked(
        migrationCompleted: Bool
    ) {
        guard let database = fileIdentity(at: databaseURL),
              let marker = fileIdentity(
                  at: StartupGuard.markerURL)
        else {
            preparationCache = nil
            return
        }
        if legacyReconciledDatabase != database {
            legacyReconciledDatabase = nil
        }
        preparationCache = PreparationCache(
            database: database, marker: marker,
            result: .ready,
            migrationCompleted: migrationCompleted)
    }

    private struct DatabaseInspection {
        var firstLaunchCompleted: Bool
        var migrationCompleted: Bool
    }

    /// Inspects the database file through a read-only
    /// connection. Nothing is created or repaired here: an
    /// empty file, a file without the schema, or a corrupt
    /// file is reported exactly as found.
    private static func inspectDatabaseReadOnly(
    ) throws -> DatabaseInspection {
        guard let databaseURL else {
            throw CoreDatabaseError.unavailable(
                "データベースの保存先が見つかりません。")
        }
        let db = try SQLiteConnection(
            url: databaseURL, readOnly: true)
        defer { db.close() }
        let integrity = try db.query(
            "PRAGMA integrity_check").first?.first?.string
        guard integrity == "ok" else {
            throw CoreDatabaseError.invalidData(
                "データベース：保存されているデータの関係が壊れています。")
        }
        let foreignKeys = try db.query("PRAGMA foreign_key_check")
        guard foreignKeys.isEmpty else {
            throw CoreDatabaseError.invalidData(
                "データベース：保存されているデータの関係が壊れています。")
        }
        let hasMeta = try db.query(
            "SELECT 1 FROM sqlite_master "
                + "WHERE type = 'table' AND name = 'meta'")
        guard !hasMeta.isEmpty else {
            throw CoreDatabaseError.invalidData(
                "データベース：保存されているデータを読めませんでした。")
        }
        let schemaVersion = try metaValue(
            "schema_version", in: db)
        // A different version, newer included, is an anomaly
        // for the startup screen, never something to repair,
        // downgrade or migrate here: future schema migration
        // is out of scope for this version, and opening the
        // file for writing must not rewrite its version.
        guard schemaVersion == String(CoreDatabaseSchema.version)
        else {
            throw CoreDatabaseError.invalidData(
                "データベース：保存されているデータを読めませんでした。")
        }
        return DatabaseInspection(
            firstLaunchCompleted: try metaValue(
                "first_launch_completed", in: db) == "1",
            migrationCompleted: try metaValue(
                "migration_completed", in: db) == "1")
    }

    /// Read-only startup decision. It never creates, repairs
    /// or deletes anything: a stale temporary migration
    /// database is left for the next migration / creation to
    /// discard, and is never promoted.
    /// Forgets only the cached startup decision, never any
    /// stored data. Called when protected data becomes
    /// available and when the app returns to the foreground,
    /// so a temporary failure before the first unlock does
    /// not stick for the life of the process.
    static func invalidatePreparationCache() {
        lock.lock()
        defer { lock.unlock() }
        // A ready decision stays cached (rechecking it
        // would mean a full integrity check on every
        // foreground return). Only an unready decision is
        // forgotten and rechecked.
        if let cache = preparationCache,
           cache.result != .ready {
            invalidatePreparationCacheLocked()
        }
    }

    static var isProtectedDataAvailable: Bool {
        UIApplication.shared.isProtectedDataAvailable
    }

    static func preparation() -> CoreDatabasePreparation {
        lock.lock()
        defer { lock.unlock() }
        let databaseIdentity = fileIdentity(at: databaseURL)
        let markerIdentity = fileIdentity(
            at: StartupGuard.markerURL)
        if let databaseIdentity {
            if let cache = preparationCache,
               cache.database == databaseIdentity,
               cache.marker == markerIdentity {
                if case .temporarilyUnavailable = cache.result,
                   isProtectedDataAvailable {
                    // Protected data can be read now: forget
                    // the temporary decision and inspect again
                    // instead of keeping the empty-looking state.
                    invalidatePreparationCacheLocked()
                } else {
                    return cache.result
                }
            }
            // A different database or marker file than the
            // cached decision was made for: the old decision,
            // and any connection to the old file, are stale.
            if preparationCache != nil {
                invalidatePreparationCacheLocked()
            }
            func cacheAndReturn(
                _ result: CoreDatabasePreparation,
                migrationCompleted: Bool?
            ) -> CoreDatabasePreparation {
                preparationCache = PreparationCache(
                    database: databaseIdentity,
                    marker: markerIdentity, result: result,
                    migrationCompleted: migrationCompleted)
                return result
            }
            do {
                let inspection = try inspectDatabaseReadOnly()
                if !inspection.firstLaunchCompleted {
                    return cacheAndReturn(
                        .anomaly([
                            "データベース：初回起動の完了記録が見つかりません。"
                        ], protectAll: true),
                        migrationCompleted:
                            inspection.migrationCompleted)
                }
                if markerIdentity == nil {
                    return cacheAndReturn(
                        .anomaly([
                            "データベース：以前使っていた目印が見つかりません。"
                        ], protectAll: false),
                        migrationCompleted:
                            inspection.migrationCompleted)
                }
                return cacheAndReturn(
                    .ready,
                    migrationCompleted:
                        inspection.migrationCompleted)
            } catch let error as CoreDatabaseError {
                PageDiagnostic.record(
                    "保存データ読み込み失敗 "
                    + error.diagnosticDescription
                    + " protectedDataAvailable="
                    + String(isProtectedDataAvailable))
                if error.isTemporarilyUnavailable,
                   !isProtectedDataAvailable {
                    return cacheAndReturn(
                        .temporarilyUnavailable([
                            "データベース：今は保存データを読めません。端末のロック解除後に開き直してください。"
                        ]),
                        migrationCompleted: nil)
                }
                return cacheAndReturn(
                    .anomaly(
                        [error.localizedDescription],
                        protectAll: true),
                    migrationCompleted: nil)
            } catch {
                return cacheAndReturn(
                    .anomaly([
                        "データベース：保存されているデータを読めませんでした。"
                    ], protectAll: true),
                    migrationCompleted: nil)
            }
        }
        if databaseExists {
            // The file is there but its identity cannot be
            // read, so no cached decision may stand in for
            // inspecting it, and it is not a new install.
            if preparationCache != nil {
                invalidatePreparationCacheLocked()
            }
            return .anomaly([
                "データベース：保存されているデータを読めませんでした。"
            ], protectAll: true)
        }
        // No database file: a cached ready/anomaly decision
        // and a connection to the removed file are stale.
        if preparationCache != nil
            || connectionDatabaseIdentity != nil {
            invalidatePreparationCacheLocked()
        }
        if legacyDataExists {
            return .migrationRequired
        }
        if StartupGuard.markerExists {
            if !backupDatabaseURLs().isEmpty {
                return .anomaly([
                    "主要データ：データベースの置き換えが途中で止まった形跡があります。置き換え前のデータベースが残っています。"
                ], protectAll: false)
            }
            return .anomaly([
                "主要データ：以前使っていた形跡があるのに、データベースが見つかりません。"
            ], protectAll: false)
        }
        return .newInstall
    }

    static var isReady: Bool {
        preparation() == .ready
    }

    /// Creates the first database for a genuine new install, or
    /// after the user explicitly chose to use / initialise /
    /// restore when only the marker remained. The database flag
    /// is written before the marker file.
    @discardableResult
    static func createEmptyDatabase() throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if databaseExists {
            // Only a database that passes read-only inspection
            // may gain the marker and have legacy data
            // reconciled away. A broken / unflagged database
            // is left exactly as found.
            let inspection = try inspectDatabaseReadOnly()
            guard inspection.firstLaunchCompleted else {
                throw CoreDatabaseError.invalidData(
                    "既存のデータベースを読めませんでした。")
            }
            guard StartupGuard.createMarker() else {
                throw CoreDatabaseError.unavailable(
                    "初回起動の目印を作れませんでした。")
            }
            markVerifiedReadyLocked(
                migrationCompleted: inspection.migrationCompleted)
            removeTemporaryDatabaseLocked()
            reconcileLegacyAfterMigrationLocked()
            removeStaleBackupDatabasesLocked()
            return true
        }
        if recoverBackupDatabaseLocked() {
            // An interrupted swap set the previous database
            // aside; putting it back is not creating an empty
            // one, whatever the user chose on the screen.
            return try createEmptyDatabase()
        }
        if legacyDataExists {
            try migrateLocked()
            return true
        }
        var snapshot = CoreDataSnapshot()
        snapshot.tags = [
            CoreTagRecord(
                id: UUID(), name: "勉強", kind: .normal,
                color: nil, displayOrder: 0,
                hiddenFromTagBar: false, deletedAt: nil),
            CoreTagRecord(
                id: UUID(), name: "ゲーム", kind: .normal,
                color: nil, displayOrder: 1,
                hiddenFromTagBar: false, deletedAt: nil),
            CoreTagRecord(
                id: UUID(), name: "ナレッジ", kind: .normal,
                color: nil, displayOrder: 2,
                hiddenFromTagBar: false, deletedAt: nil),
            CoreTagRecord(
                id: UUID(), name: "タスク", kind: .task,
                color: nil, displayOrder: 3,
                hiddenFromTagBar: false, deletedAt: nil)
        ]
        snapshot.displayOrder = ["すべて", "勉強", "ゲーム", "ナレッジ", "タスク", "なし"]
        snapshot.tagKinds = ["タスク": .task]
        try installSnapshotLocked(snapshot, migrationCompleted: false)
        return true
    }

    /// Migrates legacy centre data. Legacy values are only read
    /// until the temporary database has been validated, moved
    /// into place, flagged and marked; they are deleted last.
    static func migrateIfNeeded() throws {
        lock.lock()
        defer { lock.unlock() }
        switch preparation() {
        case .ready:
            // A crash between marking and deleting legacy
            // data leaves both copies; finish that last step.
            removeTemporaryDatabaseLocked()
            reconcileLegacyAfterMigrationLocked()
            removeStaleBackupDatabasesLocked()
        case .newInstall:
            removeTemporaryDatabaseLocked()
        case .migrationRequired:
            try migrateLocked()
        case .anomaly(let messages, _),
             .temporarilyUnavailable(let messages):
            throw CoreDatabaseError.invalidData(
                messages.joined(separator: "\n"))
        }
    }

    /// Used by background entrances that can run before the
    /// startup screen. It performs the same safe migration, but
    /// never creates a database over an anomaly.
    static func prepareForUse() {
        registerDayPeriodHandlers()
        lock.lock()
        defer { lock.unlock() }
        switch preparation() {
        case .ready:
            // Once per database file in this process: finish
            // a migration interrupted after marking (legacy
            // centre values), and remove the unread old
            // `mirror.*` shared copies even when the legacy
            // centre values are already gone. Later loads
            // take the cached decision and skip both scans.
            if legacyReconciledDatabase
                != preparationCache?.database {
                reconcileLegacyAfterMigrationLocked()
            }
        case .migrationRequired:
            try? migrateLocked()
        case .newInstall, .anomaly, .temporarilyUnavailable:
            return
        }
    }

    private static func migrateLocked() throws {
        // A previous production database set aside by an
        // interrupted swap is newer than the legacy values;
        // recover it instead of migrating over it.
        if !databaseExists, recoverBackupDatabaseLocked() {
            let inspection = try inspectDatabaseReadOnly()
            guard inspection.firstLaunchCompleted else {
                throw CoreDatabaseError.invalidData(
                    "既存のデータベースを読めませんでした。")
            }
            guard StartupGuard.createMarker() else {
                throw CoreDatabaseError.unavailable(
                    "初回起動の目印を作れませんでした。")
            }
            markVerifiedReadyLocked(
                migrationCompleted: inspection.migrationCompleted)
            removeTemporaryDatabaseLocked()
            reconcileLegacyAfterMigrationLocked()
            removeStaleBackupDatabasesLocked()
            return
        }
        let snapshot = try LegacyCoreDataReader.read()
        try installSnapshotLocked(snapshot, migrationCompleted: true)
        removeLegacyDataLocked()
        removeLegacyMirrorCopiesLocked()
    }

    /// Builds the snapshot in a temporary database, validates
    /// it, and only then swaps it into place. The previous
    /// production database (with its WAL sidecars) is moved
    /// aside first and put back if the swap or the reopen
    /// fails, so a failed install never leaves the app
    /// without the database it had. The aside copy is removed
    /// only after the new database is in place and marked.
    private static func installSnapshotLocked(
        _ snapshot: CoreDataSnapshot,
        migrationCompleted: Bool
    ) throws {
        guard let directory, let databaseURL,
              let temporaryDatabaseURL else {
            throw CoreDatabaseError.unavailable(
                "データベースの保存先が見つかりません。")
        }
        // Normalise before touching anything on disk.
        let normalized = try CoreDataSnapshotNormalizer
            .normalized(snapshot)
        closeConnectionLocked()
        removeTemporaryDatabaseLocked()
        let backupURL = directory.appendingPathComponent(
            "mainichi-chotto-previous-\(UUID().uuidString).sqlite3")
        var movedProductionAside = false
        var movedTemporaryIntoPlace = false
        var markerFailed = false
        do {
            let temporary = try SQLiteConnection(
                url: temporaryDatabaseURL)
            do {
                try CoreDatabaseSchema.create(in: temporary)
                try writeSnapshot(normalized, in: temporary)
                try setMeta(
                    "first_launch_completed", "1", in: temporary)
                try setMeta(
                    "migration_completed",
                    migrationCompleted ? "1" : "0", in: temporary)
                try validateDatabase(temporary, against: normalized)
                try temporary.checkpoint()
            } catch {
                temporary.close()
                removeTemporaryDatabaseLocked()
                throw error
            }
            temporary.close()
            if FileManager.default.fileExists(
                atPath: databaseURL.path) {
                try moveDatabaseFiles(
                    from: databaseURL, to: backupURL)
                movedProductionAside = true
            }
            do {
                try moveDatabaseFiles(
                    from: temporaryDatabaseURL, to: databaseURL)
                movedTemporaryIntoPlace = true
            } catch {
                if movedProductionAside {
                    try? moveDatabaseFiles(
                        from: backupURL, to: databaseURL)
                }
                throw error
            }
            _ = try openLocked(allowUnmarked: true)
            guard StartupGuard.createMarker() else {
                // The database and its flag are complete, but
                // legacy data (and the aside copy) are
                // deliberately kept. The next launch reports
                // the marker mismatch instead of silently
                // deleting the only other copies.
                markerFailed = true
                throw CoreDatabaseError.unavailable(
                    "初回起動の目印を作れませんでした。")
            }
            markVerifiedReadyLocked(
                migrationCompleted: migrationCompleted)
            // The new database is in place and marked, so
            // the unread old shared copies can go now. On
            // the marker-failure path above they are kept
            // with the legacy data.
            removeLegacyMirrorCopiesLocked()
            removeDatabaseFiles(at: backupURL)
            removeStaleBackupDatabasesLocked()
            removeTemporaryDatabaseLocked()
        } catch {
            closeConnectionLocked()
            if movedTemporaryIntoPlace, movedProductionAside,
               !markerFailed {
                // The new database could not be reopened;
                // put the previous one back.
                removeDatabaseFiles(at: databaseURL)
                try? moveDatabaseFiles(
                    from: backupURL, to: databaseURL)
            }
            removeTemporaryDatabaseLocked()
            throw error
        }
    }

    private static let databaseFileSuffixes = [
        "", "-wal", "-shm", "-journal"
    ]

    /// Moves a database and its sidecars together. Leaving a
    /// stale `-wal` behind would let SQLite replay the old
    /// database's journal into the new file.
    private static func moveDatabaseFiles(
        from source: URL, to destination: URL
    ) throws {
        var moved: [String] = []
        do {
            for suffix in databaseFileSuffixes {
                let from = URL(
                    fileURLWithPath: source.path + suffix)
                guard FileManager.default.fileExists(
                    atPath: from.path) else { continue }
                try FileManager.default.moveItem(
                    at: from,
                    to: URL(
                        fileURLWithPath: destination.path + suffix))
                moved.append(suffix)
            }
        } catch {
            for suffix in moved {
                try? FileManager.default.moveItem(
                    at: URL(
                        fileURLWithPath: destination.path + suffix),
                    to: URL(fileURLWithPath: source.path + suffix))
            }
            throw error
        }
    }

    private static func removeDatabaseFiles(at url: URL) {
        for suffix in databaseFileSuffixes {
            try? FileManager.default.removeItem(
                at: URL(fileURLWithPath: url.path + suffix))
        }
    }

    private static func backupDatabaseURLs() -> [URL] {
        guard let directory,
              let names = try? FileManager.default
                  .contentsOfDirectory(atPath: directory.path)
        else { return [] }
        return names
            .filter {
                $0.hasPrefix("mainichi-chotto-previous-")
                    && $0.hasSuffix(".sqlite3")
            }
            .map { directory.appendingPathComponent($0) }
    }

    /// Puts back a production database that an interrupted
    /// swap set aside. Only called when no production
    /// database is in place.
    @discardableResult
    private static func recoverBackupDatabaseLocked() -> Bool {
        guard let databaseURL, !databaseExists else {
            return false
        }
        let candidates = backupDatabaseURLs().sorted {
            let left = (try? $0.resourceValues(
                forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            let right = (try? $1.resourceValues(
                forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            return left > right
        }
        guard let newest = candidates.first else { return false }
        do {
            try moveDatabaseFiles(from: newest, to: databaseURL)
            return true
        } catch {
            return false
        }
    }

    /// Aside copies are superseded once a production database
    /// is verified in place.
    private static func removeStaleBackupDatabasesLocked() {
        guard databaseExists else { return }
        for url in backupDatabaseURLs() {
            removeDatabaseFiles(at: url)
        }
    }

    /// Finishes the cleanup that follows a usable database:
    /// legacy centre values are removed only when migration
    /// completed (they are the migration source until then),
    /// while the unread old `mirror.*` shared copies are
    /// removed on any ready startup, including a migrated
    /// install whose legacy centre values are already gone
    /// and a fresh-install database. Callers only reach here
    /// with an inspected database and its marker in place
    /// (ready preparation, or the user's explicit choice in
    /// `createEmptyDatabase`), never during migration or
    /// over an anomaly, so nothing a startup decision still
    /// needs is deleted. Runs once per database file in this
    /// process; an inspection failure is not remembered, so
    /// a later launch retries.
    private static func reconcileLegacyAfterMigrationLocked() {
        guard let identity = fileIdentity(at: databaseURL),
              legacyReconciledDatabase != identity,
              StartupGuard.markerExists
        else { return }
        let migrationCompleted: Bool
        if let cache = preparationCache,
           cache.database == identity,
           cache.marker == fileIdentity(
               at: StartupGuard.markerURL),
           let known = cache.migrationCompleted {
            migrationCompleted = known
        } else if let inspection = try? inspectDatabaseReadOnly(),
                  inspection.firstLaunchCompleted {
            migrationCompleted = inspection.migrationCompleted
        } else {
            return
        }
        if migrationCompleted, legacyDataExists {
            removeLegacyDataLocked()
        }
        removeLegacyMirrorCopiesLocked()
        legacyReconciledDatabase = identity
    }

    private static func removeLegacyDataLocked() {
        let defaults = UserDefaults.standard
        // Split the two values that mixed settings with centre
        // data before deleting the old combined keys. Theme
        // choice and health settings remain settings; balances,
        // unlocks, awards and health award keys now live in DB.
        if let data = defaults.data(forKey: "pocketLink.points.v1"),
           let state = try? JSONDecoder().decode(
               PointsBackupState.self, from: data) {
            RewardPointsStore.saveThemeSettings(
                themeMode: state.themeMode,
                selectedThemeID: state.selectedThemeID,
                initialFreeThemeID: state.initialFreeThemeID,
                specialBackgroundID: state.specialBackgroundID)
        }
        if let data = defaults.data(
            forKey: "pocketLink.healthSteps.v1"),
           var state = try? JSONDecoder().decode(
               HealthStepsState.self, from: data),
           !state.awardedPeriodKeys.isEmpty,
           // Only clear the setting copy once the database
           // ledger actually holds these keys. Keys written
           // while points were protected, or left behind by
           // a restore whose snapshot did not carry them,
           // stay in the setting for the health store to
           // union in and save, instead of being dropped
           // here and paid a second time.
           healthAwardedKeysAreInDatabaseLocked(
               state.awardedPeriodKeys) {
            state.awardedPeriodKeys = []
            if let encoded = try? JSONEncoder().encode(state) {
                defaults.set(
                    encoded, forKey: "pocketLink.healthSteps.v1")
            }
        }
        for key in legacyKeys {
            defaults.removeObject(forKey: key)
        }
    }

    private static func healthAwardedKeysAreInDatabaseLocked(
        _ keys: [String]
    ) -> Bool {
        guard let databaseURL, databaseExists,
              let db = try? SQLiteConnection(
                  url: databaseURL, readOnly: true)
        else { return false }
        defer { db.close() }
        guard let rows = try? db.query(
            "SELECT period_key FROM health_awards")
        else { return false }
        let stored = Set(rows.compactMap { $0.first?.string })
        return Set(keys).isSubset(of: stored)
    }

    /// Removes only the known unread old shared copies:
    /// exactly `mirror.` plus each name in
    /// `SharedDataMirror.legacyMirroredKeys`, in the App
    /// Group defaults. Nothing writes or reads those keys
    /// any more. This is deliberately not a prefix sweep,
    /// and the shared data still in use (widget / Watch
    /// display copies, badge count and entry IDs,
    /// notification reconciliation, pending actions) lives
    /// under other keys and is never touched here.
    private static func removeLegacyMirrorCopiesLocked() {
        guard let shared = PhoneWidgetAppGroup.defaults else {
            return
        }
        for key in SharedDataMirror.legacyMirroredKeys {
            shared.removeObject(forKey: "mirror." + key)
        }
        shared.synchronize()
    }

    private static func removeTemporaryDatabaseLocked() {
        guard let temporaryDatabaseURL else { return }
        removeDatabaseSidecars(for: temporaryDatabaseURL)
        try? FileManager.default.removeItem(
            at: temporaryDatabaseURL)
    }

    private static func removeDatabaseSidecars(for url: URL) {
        for suffix in ["-wal", "-shm", "-journal"] {
            try? FileManager.default.removeItem(
                at: URL(fileURLWithPath: url.path + suffix))
        }
    }

    private static func closeConnectionLocked() {
        connection?.close()
        connection = nil
        connectionDatabaseIdentity = nil
        transactionDepth = 0
        restoreTransactionActive = false
        preparationCache = nil
        legacyReconciledDatabase = nil
    }

    /// Opens the production database for writing. It never
    /// creates the file or the schema: a missing, empty,
    /// broken, unflagged or newer-version database is an
    /// anomaly for the startup screen, not something a
    /// background entrance may silently turn into a fresh
    /// database. This is the guard every save funnels
    /// through, so callers do not need their own
    /// database-exists check to avoid creating one.
    /// `allowUnmarked` is only for reopening a just-swapped
    /// database before its marker file is created.
    private static func openLocked(
        allowUnmarked: Bool = false
    ) throws -> SQLiteConnection {
        let databaseIdentity = fileIdentity(at: databaseURL)
        let markerIdentity = fileIdentity(
            at: StartupGuard.markerURL)
        if let connection {
            guard let databaseIdentity,
                  databaseIdentity
                      == connectionDatabaseIdentity
            else {
                // The file the connection points at was
                // removed or replaced outside the app.
                // Writing through it would silently write
                // to the old file, so refuse inside a
                // transaction (rolling it back) and reopen
                // after inspection outside one.
                guard transactionDepth == 0 else {
                    throw CoreDatabaseError.invalidData(
                        "データベース：保存されているデータを読めませんでした。")
                }
                connection.close()
                CoreDatabase.connection = nil
                connectionDatabaseIdentity = nil
                preparationCache = nil
                legacyReconciledDatabase = nil
                return try openLocked(
                    allowUnmarked: allowUnmarked)
            }
            if let cache = preparationCache,
               cache.database == databaseIdentity,
               cache.marker == markerIdentity {
                if cache.result == .ready || allowUnmarked {
                    return connection
                }
                if case .anomaly(let messages, _)
                    = cache.result {
                    throw CoreDatabaseError.invalidData(
                        messages.joined(separator: "\n"))
                }
                return connection
            }
            if allowUnmarked {
                // Just swapped in, marker not created yet.
                return connection
            }
            // No current decision for these files (the marker
            // appeared or vanished, or the connection was
            // opened unmarked): inspect before trusting it.
            let inspection = try inspectDatabaseReadOnly()
            guard inspection.firstLaunchCompleted else {
                throw CoreDatabaseError.invalidData(
                    "データベース：初回起動の完了記録が見つかりません。")
            }
            guard markerIdentity != nil else {
                throw CoreDatabaseError.invalidData(
                    "データベース：以前使っていた目印が見つかりません。")
            }
            markVerifiedReadyLocked(
                migrationCompleted: inspection.migrationCompleted)
            return connection
        }
        guard let databaseURL, let databaseIdentity else {
            throw CoreDatabaseError.unavailable(
                "データベースが見つかりません。")
        }
        if let cache = preparationCache,
           cache.database == databaseIdentity,
           cache.marker == markerIdentity {
            if case .anomaly(let messages, _) = cache.result,
               !allowUnmarked {
                throw CoreDatabaseError.invalidData(
                    messages.joined(separator: "\n"))
            }
        } else {
            let inspection = try inspectDatabaseReadOnly()
            guard inspection.firstLaunchCompleted else {
                throw CoreDatabaseError.invalidData(
                    "データベース：初回起動の完了記録が見つかりません。")
            }
            guard allowUnmarked || markerIdentity != nil else {
                throw CoreDatabaseError.invalidData(
                    "データベース：以前使っていた目印が見つかりません。")
            }
            if markerIdentity != nil {
                markVerifiedReadyLocked(
                    migrationCompleted:
                        inspection.migrationCompleted)
            }
        }
        // No CREATE flag: if the file vanished after the
        // checks above, this fails instead of creating an
        // empty database.
        let opened = try SQLiteConnection(
            url: databaseURL, createIfMissing: false)
        do {
            try CoreDatabaseSchema.migrateInPlace(in: opened)
        } catch {
            opened.close()
            throw error
        }
        connection = opened
        connectionDatabaseIdentity = databaseIdentity
        return opened
    }

    /// Runs the in-place schema additions on the existing
    /// production database through the normal writable open,
    /// for the startup check: a database created by an older
    /// build must gain the newest columns before the
    /// read-only snapshot reads it. Only a database that
    /// preparation already judged ready is touched, nothing
    /// is created, and every migration step is a no-op once
    /// applied, so calling this on every launch is safe.
    static func migrateExistingDatabaseForStartupCheck() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard preparation() == .ready else { return false }
        do {
            _ = try openLocked()
            return true
        } catch {
            return false
        }
    }

    static func withDatabase<T>(
        _ body: (SQLiteConnection) throws -> T
    ) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        prepareForUseLocked()
        let db = try openLocked()
        return try body(db)
    }

    static func registerDayPeriodHandlers() {
        if DayPeriodStore.loadHandler == nil {
            DayPeriodStore.loadHandler = { loadDayPeriods() }
        }
        if DayPeriodStore.saveHandler == nil {
            DayPeriodStore.saveHandler = { saveDayPeriods($0) }
        }
    }

    /// The one place a save or load may bring a database
    /// into existence: migrating legacy centre data that is
    /// still present. With no database and no legacy data,
    /// or with a database that inspection rejects,
    /// `openLocked` throws and nothing is created; creating
    /// the first database is the startup screen's decision.
    private static func prepareForUseLocked() {
        if databaseExists || !legacyDataExists { return }
        try? migrateLocked()
    }

    /// First failure inside the current outermost transaction,
    /// including nested domain saves that swallow their own
    /// error. A restore checks this before committing.
    private nonisolated(unsafe) static var transactionFailure: Error?

    static func transaction<T>(
        _ body: () throws -> T
    ) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        prepareForUseLocked()
        let db = try openLocked()
        if transactionDepth > 0 {
            // Nested saves get a savepoint so one failing
            // domain does not leave its partial writes inside
            // an outer (restore) transaction.
            let savepoint = "core_nested_\(transactionDepth)"
            try db.execute("SAVEPOINT \(savepoint)")
            transactionDepth += 1
            do {
                let result = try body()
                try db.execute("RELEASE \(savepoint)")
                transactionDepth -= 1
                return result
            } catch {
                try? db.execute("ROLLBACK TO \(savepoint)")
                try? db.execute("RELEASE \(savepoint)")
                transactionDepth -= 1
                if transactionFailure == nil {
                    transactionFailure = error
                }
                throw error
            }
        }
        try db.execute("BEGIN IMMEDIATE")
        transactionDepth = 1
        transactionFailure = nil
        do {
            let result = try body()
            try db.execute("COMMIT")
            transactionDepth = 0
            // Diagnostic only: one outermost
            // committed transaction. Nested saves
            // share it and are not counted again.
            NovelPerformanceCounters
                .recordDatabaseTransaction()
            return result
        } catch {
            try? db.execute("ROLLBACK")
            transactionDepth = 0
            throw error
        }
    }

    /// Restore writes many domains through their normal stores.
    /// Holding one transaction across the whole confirmed
    /// restore means centre data is not left half-replaced if a
    /// database write fails. Settings in UserDefaults are not
    /// part of SQLite and keep their existing behaviour.
    /// Beginning a confirmed restore is also what lifts the
    /// startup protection: the user has chosen to replace the
    /// data. Returns false when no transaction could start
    /// (for example a broken database, which a full
    /// `replaceAllData` restore can still swap over).
    @discardableResult
    static func beginRestoreTransaction() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !restoreTransactionActive else { return true }
        do {
            prepareForUseLocked()
            if !databaseExists {
                _ = try createEmptyDatabase()
            }
            let db = try openLocked()
            if transactionDepth == 0 {
                try db.execute("BEGIN IMMEDIATE")
                transactionDepth = 1
                transactionFailure = nil
            }
            restoreTransactionActive = true
            StartupGuard.clearProtectedUnits()
            return true
        } catch {
            restoreTransactionActive = false
            return false
        }
    }

    /// Commits only when the caller reports success and no
    /// nested domain save failed along the way.
    @discardableResult
    static func endRestoreTransaction(
        success: Bool = true
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard restoreTransactionActive,
              let db = try? openLocked() else { return false }
        restoreTransactionActive = false
        let shouldCommit = success && transactionFailure == nil
        transactionFailure = nil
        if transactionDepth == 1 {
            do {
                try db.execute(
                    shouldCommit ? "COMMIT" : "ROLLBACK")
            } catch {
                try? db.execute("ROLLBACK")
                transactionDepth = 0
                return false
            }
            transactionDepth = 0
        }
        return shouldCommit
    }

    static func metaValue(
        _ key: String, in db: SQLiteConnection
    ) throws -> String? {
        try db.query(
            "SELECT value FROM meta WHERE key = ?",
            values: [.text(key)]).first?.first?.string
    }

    static func setMeta(
        _ key: String, _ value: String,
        in db: SQLiteConnection
    ) throws {
        // Domain saves set the same flags / display order on
        // every save. With synchronous=FULL an unchanged
        // upsert is still a durable write, so compare first
        // inside the caller's transaction.
        guard try metaValue(key, in: db) != value else { return }
        try db.execute(
            "INSERT INTO meta(key,value) VALUES(?,?) "
                + "ON CONFLICT(key) DO UPDATE SET value=excluded.value",
            values: [.text(key), .text(value)])
    }

    static func validateDatabase(
        _ db: SQLiteConnection,
        against snapshot: CoreDataSnapshot
    ) throws {
        let integrity = try db.query(
            "PRAGMA integrity_check").first?.first?.string
        guard integrity == "ok" else {
            throw CoreDatabaseError.invalidData(
                "データベースの整合性確認に失敗しました。")
        }
        let foreignKeys = try db.query("PRAGMA foreign_key_check")
        guard foreignKeys.isEmpty else {
            throw CoreDatabaseError.invalidData(
                "データ同士のつながりを確認できませんでした。")
        }
        func count(_ table: String) throws -> Int {
            Int(try db.query(
                "SELECT COUNT(*) FROM \(table)")
                .first?.first?.int ?? -1)
        }
        let expected: [(String, Int)] = [
            ("tags", snapshot.tags.count),
            ("sites", snapshot.items.count
                + snapshot.deletionPendingItems.count),
            ("task_definitions", snapshot.definitions.count
                + snapshot.deletedDefinitions.count),
            ("task_definition_versions", snapshot.versions.count),
            ("task_occurrences", snapshot.occurrences.count),
            ("task_templates", snapshot.templates.count),
            ("day_records", snapshot.dayRecords.count),
            ("done_history", snapshot.doneHistory.count),
            ("novel_progress", snapshot.novel.progressByItem.count),
            ("novel_episodes", snapshot.novel.episodeListsByItem
                .values.reduce(0) { $0 + $1.count }),
            ("novel_episode_chains", snapshot.novel
                .episodeChainsByItem.values
                .reduce(0) { $0 + $1.reduce(0) { $0 + $1.count } }),
            ("saved_pages", snapshot.savedPages.count),
            ("reminders", snapshot.reminders.count),
            ("day_periods", snapshot.dayPeriods.count)
        ]
        for (table, expectedCount) in expected {
            guard try count(table) == expectedCount else {
                throw CoreDatabaseError.invalidData(
                    "移行したデータの件数が一致しませんでした。")
            }
        }
    }
}

extension CoreDatabase {
    /// Whether a stored payload row can be read back as
    /// the value its row ID names. A row that fails this
    /// (payload missing / not JSON for the type, or a
    /// payload naming a different ID) is user data this
    /// build cannot read: ordinary saves must neither
    /// delete it for being absent from the caller's
    /// list nor overwrite it with a same-ID value the
    /// caller built without seeing it. Explicit
    /// deletion entrances and a confirmed replace
    /// restore (`writeSnapshot`, which clears the
    /// tables first) are the only paths that remove
    /// such a row.
    private static func payloadRowIsReadable<T: Decodable>(
        _ payload: CoreDatabaseValue?,
        type: T.Type, rowID: String,
        id: (T) -> UUID
    ) -> Bool {
        guard let data = payload?.data,
              let decoded = try? CoreJSON.decode(
                  type, from: data)
        else { return false }
        return id(decoded).uuidString == rowID
    }

    /// IDs of the rows in one payload table that
    /// `payloadRowIsReadable` rejects, plus how many
    /// such rows there are in total (a row whose ID
    /// column is not text cannot be named in the set,
    /// but still counts). Table names are fixed
    /// internal constants, never caller input.
    private static func unreadablePayloadRows<T: Decodable>(
        table: String, type: T.Type,
        id: (T) -> UUID,
        in db: SQLiteConnection
    ) throws -> (ids: Set<String>, count: Int) {
        var ids: Set<String> = []
        var count = 0
        for row in try db.query(
            "SELECT id,payload_json FROM \(table)") {
            let rowID = row.first?.string
            let readable = rowID.map {
                payloadRowIsReadable(
                    row.count > 1 ? row[1] : nil,
                    type: type, rowID: $0, id: id)
            } ?? false
            if !readable {
                count += 1
                if let rowID { ids.insert(rowID) }
            }
        }
        return (ids, count)
    }

    /// The same judgement for a table keyed by a text
    /// key instead of an ID inside the payload
    /// (`day_records`, `novel_progress`).
    private static func unreadableKeyedPayloadRows<T: Decodable>(
        table: String, keyColumn: String, type: T.Type,
        in db: SQLiteConnection
    ) throws -> (keys: Set<String>, count: Int) {
        var keys: Set<String> = []
        var count = 0
        for row in try db.query(
            "SELECT \(keyColumn),payload_json FROM \(table)") {
            let key = row.first?.string
            let readable = key != nil
                && (row.count > 1 ? row[1].data : nil)
                    .flatMap {
                        try? CoreJSON.decode(type, from: $0)
                    } != nil
            if !readable {
                count += 1
                if let key { keys.insert(key) }
            }
        }
        return (keys, count)
    }

    private static func tableExists(
        _ table: String, in db: SQLiteConnection
    ) throws -> Bool {
        try !db.query(
            "SELECT name FROM sqlite_master "
                + "WHERE type = 'table' AND name = ?",
            values: [.text(table)]).isEmpty
    }

    /// How many stored data rows this build cannot
    /// read back, across the centre-data tables a
    /// backup carries (settings values in `meta` are
    /// not data and are not counted; the derived
    /// episode-number cache is not counted either).
    /// A backup snapshot must fail on a non-zero
    /// count instead of silently exporting the
    /// readable subset as if it were everything.
    static func unreadableDataRowCount(
        in db: SQLiteConnection
    ) throws -> Int {
        var total = 0
        // Tags: the row itself is the record.
        if try tableExists("tags", in: db) {
            let includeInAll = try includeInAllExpression(in: db)
            for row in try db.query(
                "SELECT id,name,kind,color,display_order,"
                    + "hidden_from_tag_bar,\(includeInAll),"
                    + "deleted_at FROM tags")
            where tagRecord(from: row) == nil {
                total += 1
            }
        }
        if try tableExists("sites", in: db) {
            total += try unreadablePayloadRows(
                table: "sites", type: LinkItem.self,
                id: \.id, in: db).count
        }
        if try tableExists("site_tags", in: db) {
            for row in try db.query(
                "SELECT site_id,tag_id,sort_order "
                    + "FROM site_tags") {
                let readable = row.count == 3
                    && row[0].string.flatMap(
                        UUID.init(uuidString:)) != nil
                    && row[1].string.flatMap(
                        UUID.init(uuidString:)) != nil
                    && row[2].int != nil
                if !readable { total += 1 }
            }
        }
        if try tableExists("task_definitions", in: db) {
            total += try unreadablePayloadRows(
                table: "task_definitions",
                type: TaskDefinition.self,
                id: \.id, in: db).count
        }
        if try tableExists(
            "task_definition_versions", in: db) {
            total += try unreadablePayloadRows(
                table: "task_definition_versions",
                type: TaskDefinitionVersion.self,
                id: \.id, in: db).count
        }
        if try tableExists("task_occurrences", in: db) {
            total += try unreadablePayloadRows(
                table: "task_occurrences",
                type: TaskOccurrence.self,
                id: \.id, in: db).count
        }
        if try tableExists("task_templates", in: db) {
            total += try unreadablePayloadRows(
                table: "task_templates",
                type: TaskTemplate.self,
                id: \.id, in: db).count
        }
        if try tableExists("day_records", in: db) {
            total += try unreadableKeyedPayloadRows(
                table: "day_records", keyColumn: "day_key",
                type: DayRecord.self, in: db).count
        }
        if try tableExists("done_history", in: db) {
            total += try unreadablePayloadRows(
                table: "done_history",
                type: DoneHistoryEntry.self,
                id: \.id, in: db).count
        }
        if try tableExists("novel_progress", in: db) {
            for row in try db.query(
                "SELECT site_id,url,payload_json "
                    + "FROM novel_progress") {
                let progress = (row.count > 2
                    ? row[2].data : nil).flatMap {
                        try? CoreJSON.decode(
                            NovelProgress.self, from: $0)
                    }
                let readable = row.first?.string != nil
                    && progress != nil
                    && (row.count > 1 ? row[1].string : nil)
                        == progress?.urlString
                if !readable { total += 1 }
            }
        }
        if try tableExists("novel_episodes", in: db) {
            for row in try db.query(
                "SELECT site_id,sort_order,url "
                    + "FROM novel_episodes") {
                let readable = row.count == 3
                    && row[0].string != nil
                    && row[1].int != nil
                    && row[2].string != nil
                if !readable { total += 1 }
            }
        }
        if try tableExists("novel_episode_chains", in: db) {
            for row in try db.query(
                "SELECT site_id,chain_index,sort_order,url,"
                    + "is_start,is_end "
                    + "FROM novel_episode_chains") {
                let readable = row.count == 6
                    && row[0].string != nil
                    && row[1].int != nil
                    && row[2].int != nil
                    && row[3].string != nil
                    && row[4].int != nil
                    && row[5].int != nil
                if !readable { total += 1 }
            }
        }
        if try tableExists("novel_contents_records", in: db) {
            for row in try db.query(
                "SELECT site_id,normalized_url,url "
                    + "FROM novel_contents_records") {
                let readable = row.count == 3
                    && row[0].string != nil
                    && row[1].string != nil
                    && row[2].string != nil
                if !readable { total += 1 }
            }
        }
        if try tableExists("saved_pages", in: db) {
            let (expressions, _) =
                try savedPageColumnExpressions(in: db)
            for row in try db.query(
                "SELECT \(expressions) FROM saved_pages")
            where savedPageEntry(from: row) == nil {
                total += 1
            }
        }
        if try tableExists("points_account", in: db) {
            for row in try db.query(
                "SELECT id,balance,activated_at,"
                    + "unlock_price_version "
                    + "FROM points_account") {
                let readable = row.count == 4
                    && row[0].int == 1
                    && row[1].int != nil
                    && row[2].date != nil
                    && (row[3] == .null || row[3].int != nil)
                if !readable { total += 1 }
            }
        }
        for (table, column) in [
            ("point_unlocks", "unlock_id"),
            ("health_awards", "period_key")
        ] {
            guard try tableExists(table, in: db)
            else { continue }
            for row in try db.query(
                "SELECT \(column) FROM \(table)")
            where row.first?.string == nil {
                total += 1
            }
        }
        if try tableExists("point_awards", in: db) {
            for row in try db.query(
                "SELECT award_key,points,awarded_at "
                    + "FROM point_awards") {
                let readable = row.count == 3
                    && row[0].string != nil
                    && (row[1] == .null || row[1].int != nil)
                    && (row[2] == .null || row[2].date != nil)
                if !readable { total += 1 }
            }
        }
        if try tableExists("reminders", in: db) {
            total += try unreadablePayloadRows(
                table: "reminders", type: ReminderItem.self,
                id: \.id, in: db).count
        }
        if try tableExists("day_periods", in: db) {
            for row in try db.query(
                "SELECT id,start_day_key,end_day_key,kind,"
                    + "payload_json FROM day_periods") {
                let period = (row.count > 4
                    ? row[4].data : nil).flatMap {
                        try? CoreJSON.decode(
                            DayPeriodOverride.self, from: $0)
                    }
                let readable = period != nil
                    && row.first?.string
                        == period?.id.uuidString
                    && (row.count > 1 ? row[1].string : nil)
                        == period?.startDayKey
                    && (row.count > 2 ? row[2].string : nil)
                        == period?.endDayKey
                    && (row.count > 3 ? row[3].string : nil)
                        == period?.kind.rawValue
                if !readable { total += 1 }
            }
        }
        return total
    }

    static func writeSnapshot(
        _ snapshot: CoreDataSnapshot,
        in db: SQLiteConnection
    ) throws {
        try db.execute("BEGIN IMMEDIATE")
        do {
            for table in [
                "saved_pages", "site_tags", "task_occurrences",
                "task_definition_versions", "task_templates",
                "task_definitions", "sites", "tags",
                "day_records", "done_history", "novel_progress",
                "novel_episodes", "novel_episode_chains",
                "points_account", "point_unlocks",
                "point_awards", "health_awards", "reminders",
                "day_periods"
            ] {
                try db.execute("DELETE FROM \(table)")
            }
            try writeTags(snapshot.tags, displayOrder: snapshot.displayOrder, in: db)
            try writeSites(
                items: snapshot.items,
                pending: snapshot.deletionPendingItems, in: db)
            try writeTaskData(
                CoreTaskData(
                    tagKinds: snapshot.tagKinds,
                    definitions: snapshot.definitions,
                    deletedDefinitions: snapshot.deletedDefinitions,
                    occurrences: snapshot.occurrences,
                    templates: snapshot.templates,
                    versions: snapshot.versions),
                in: db, replaceTags: false)
            try writeDayRecords(snapshot.dayRecords, in: db)
            try writeDoneHistory(snapshot.doneHistory, in: db)
            try writeNovel(snapshot.novel, in: db)
            try writeSavedPages(snapshot.savedPages, in: db)
            if let points = snapshot.points {
                try writePoints(points, in: db)
            }
            try writeHealthAwards(
                snapshot.healthAwardedPeriodKeys, in: db)
            try writeReminders(snapshot.reminders, in: db)
            try writeDayPeriods(snapshot.dayPeriods, in: db)
            try setMeta(
                "done_history_seeded",
                snapshot.doneHistorySeeded ? "1" : "0", in: db)
            try setMeta(
                "seeded", snapshot.seeded ? "1" : "0", in: db)
            try db.execute("COMMIT")
        } catch {
            try? db.execute("ROLLBACK")
            throw error
        }
        // The snapshot replaced the catalogue rows
        // wholesale; held catalogue copies are
        // dropped after the commit, never inside
        // the transaction (lock order).
        PageArchiveStore.invalidateSavedPageCatalogCache()
    }

    static func readSnapshot(
        in db: SQLiteConnection
    ) throws -> CoreDataSnapshot {
        var snapshot = CoreDataSnapshot()
        snapshot.tags = try readTags(in: db)
        snapshot.displayOrder = try readDisplayOrder(
            tags: snapshot.tags, in: db)
        let links = try readLinkData(in: db)
        snapshot.items = links.items
        snapshot.deletionPendingItems = links.deletionPendingItems
        let tasks = try readTaskData(in: db)
        snapshot.tagKinds = tasks.tagKinds
        snapshot.definitions = tasks.definitions
        snapshot.deletedDefinitions = tasks.deletedDefinitions
        snapshot.occurrences = tasks.occurrences
        snapshot.templates = tasks.templates
        snapshot.versions = tasks.versions
        snapshot.dayRecords = try readDayRecords(in: db)
        snapshot.doneHistory = try readDoneHistory(in: db)
        snapshot.doneHistorySeeded = try metaValue(
            "done_history_seeded", in: db) == "1"
        snapshot.novel = try readNovel(in: db)
        snapshot.savedPages = try readSavedPages(in: db)
        snapshot.points = try readPoints(in: db)
        snapshot.healthAwardedPeriodKeys = try readHealthAwards(in: db)
        snapshot.reminders = try readReminders(in: db)
        snapshot.dayPeriods = try readDayPeriods(in: db)
        snapshot.seeded = try metaValue("seeded", in: db) == "1"
        return snapshot
    }

    // MARK: Tags

    private static func tagRecord(
        from row: [CoreDatabaseValue]
    ) -> CoreTagRecord? {
        guard row.count == 8,
              let idText = row[0].string,
              let id = UUID(uuidString: idText),
              let name = row[1].string,
              let kindText = row[2].string,
              let kind = TagKind(rawValue: kindText)
        else { return nil }
        return CoreTagRecord(
            id: id, name: name, kind: kind,
            color: row[3].string,
            displayOrder: Int(row[4].int ?? 0),
            hiddenFromTagBar: row[5].int == 1,
            includeInAll: row[6].int.map { $0 == 1 },
            deletedAt: row[7].date)
    }

    /// Databases from builds before the 「すべて」 switch have
    /// no `include_in_all` column. Reading them (the startup
    /// snapshot, a restore validation copy) treats every tag
    /// as included, which is how those builds behaved,
    /// instead of failing the whole read.
    private static func includeInAllExpression(
        in db: SQLiteConnection
    ) throws -> String {
        let columns = try db.query("PRAGMA table_info(tags)")
            .compactMap { $0.count > 1 ? $0[1].string : nil }
        return columns.contains("include_in_all")
            ? "include_in_all" : "1 AS include_in_all"
    }

    static func readTags(
        in db: SQLiteConnection
    ) throws -> [CoreTagRecord] {
        let includeInAll = try includeInAllExpression(in: db)
        return try db.query(
            "SELECT id,name,kind,color,display_order,"
                + "hidden_from_tag_bar,\(includeInAll),deleted_at FROM tags "
                + "ORDER BY display_order,name"
        ).compactMap { tagRecord(from: $0) }
    }

    static func readDeletedTags(
        in db: SQLiteConnection
    ) throws -> [CoreTagRecord] {
        let includeInAll = try includeInAllExpression(in: db)
        return try db.query(
            "SELECT id,name,kind,color,display_order,"
                + "hidden_from_tag_bar,\(includeInAll),deleted_at FROM tags "
                + "WHERE deleted_at IS NOT NULL "
                + "ORDER BY display_order,name"
        ).compactMap { tagRecord(from: $0) }
    }

    /// Writes tag rows exactly as given, kind included: a
    /// `.normal` row demotes the tag, and no reference from
    /// a site or task is consulted here to promote it back.
    /// Rows the caller did not mention are marked deleted
    /// with their kind kept, so recreating the name revives
    /// the same kind.
    static func writeTags(
        _ tags: [CoreTagRecord],
        displayOrder: [String],
        in db: SQLiteConnection
    ) throws {
        let existing = try readTags(in: db)
        // A tag row that cannot be read back (its ID
        // is not a UUID, its kind is unknown, ...) is
        // a user-made tag this save cannot see: it is
        // neither marked deleted below nor overwritten
        // by an incoming tag of the same name or ID,
        // which the caller built without seeing it.
        var unreadableTagNames: Set<String> = []
        var unreadableTagIDs: Set<String> = []
        let includeInAll = try includeInAllExpression(in: db)
        for row in try db.query(
            "SELECT id,name,kind,color,display_order,"
                + "hidden_from_tag_bar,\(includeInAll),"
                + "deleted_at FROM tags")
        where tagRecord(from: row) == nil {
            if let name = row.count > 1 ? row[1].string : nil {
                unreadableTagNames.insert(name)
            }
            if let id = row.first?.string {
                unreadableTagIDs.insert(id)
            }
        }
        let existingByName = Dictionary(
            uniqueKeysWithValues: existing.map { ($0.name, $0) })
        let incomingNames = Set(tags.map(\.name))
        // A tag row is never physically deleted by a domain
        // save. Removing it from the active list marks it
        // deleted, preserving past references.
        for old in existing where !incomingNames.contains(old.name)
            && old.deletedAt == nil {
            try db.execute(
                "UPDATE tags SET deleted_at = ? WHERE id = ?",
                values: [
                    .double(Date().timeIntervalSince1970),
                    .text(old.id.uuidString)
                ])
        }
        for tag in tags
        where !unreadableTagNames.contains(tag.name)
            && !unreadableTagIDs.contains(tag.id.uuidString) {
            let old = existingByName[tag.name]
            // The stored ID wins on a name conflict, so it is
            // not part of the change comparison.
            if let old,
               old.kind == tag.kind,
               old.color == tag.color,
               old.displayOrder == tag.displayOrder,
               old.hiddenFromTagBar == tag.hiddenFromTagBar,
               old.isIncludedInAll == tag.isIncludedInAll,
               old.deletedAt == tag.deletedAt {
                continue
            }
            let id = old?.id ?? tag.id
            try db.execute(
                """
                INSERT INTO tags(
                    id,name,kind,color,display_order,
                    hidden_from_tag_bar,include_in_all,deleted_at)
                VALUES(?,?,?,?,?,?,?,?)
                ON CONFLICT(name) DO UPDATE SET
                    kind=excluded.kind,
                    color=excluded.color,
                    display_order=excluded.display_order,
                    hidden_from_tag_bar=excluded.hidden_from_tag_bar,
                    include_in_all=excluded.include_in_all,
                    deleted_at=excluded.deleted_at
                """,
                values: [
                    .text(id.uuidString), .text(tag.name),
                    .text(tag.kind.rawValue), CoreJSON.text(tag.color),
                    // The caller's order is stored as given: a
                    // deleted tag keeps its old position so
                    // recreating the name revives it in place,
                    // instead of being renumbered after the
                    // active tags on every save.
                    .int(Int64(tag.displayOrder)),
                    CoreJSON.bool(tag.hiddenFromTagBar),
                    CoreJSON.bool(tag.isIncludedInAll),
                    CoreJSON.date(tag.deletedAt)
                ])
        }
        if let data = try? CoreJSON.encode(displayOrder),
           let text = String(data: data, encoding: .utf8) {
            try setMeta("tag_display_order", text, in: db)
        }
    }

    static func readDisplayOrder(
        tags: [CoreTagRecord],
        in db: SQLiteConnection
    ) throws -> [String] {
        let active = tags.filter { $0.deletedAt == nil }.map(\.name)
        var order: [String] = []
        if let raw = try metaValue("tag_display_order", in: db),
           let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(
               [String].self, from: data) {
            let valid = Set(["すべて", "なし"] + active)
            for name in decoded
            where valid.contains(name) && !order.contains(name) {
                order.append(name)
            }
        }
        if !order.contains("すべて") { order.insert("すべて", at: 0) }
        for name in active where !order.contains(name) {
            if let noneIndex = order.firstIndex(of: "なし") {
                order.insert(name, at: noneIndex)
            } else {
                order.append(name)
            }
        }
        if !order.contains("なし") { order.append("なし") }
        return order
    }

    /// Finds a tag row by name, creating a deleted row for a
    /// name only a reference mentions. `kind` is the kind
    /// that reference implies (`.task` for task references,
    /// as before); callers that already decided the kind
    /// explicitly pass it so a demoted tag is not recreated
    /// as a task tag. An existing row, deleted included, is
    /// returned as it is: creating or finding a reference
    /// never revives it and never changes its kind.
    static func tagID(
        named name: String, kind: TagKind = .task,
        in db: SQLiteConnection
    ) throws -> UUID? {
        let trimmed = name.trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let row = try db.query(
            "SELECT id FROM tags WHERE name = ?",
            values: [.text(trimmed)]).first {
            // A row of this name exists. If it cannot
            // be read as a tag ID, it is still the
            // user's tag row: report no linkable tag
            // instead of inserting over it (which the
            // unique name would reject anyway).
            return row.first?.string.flatMap(
                UUID.init(uuidString:))
        }
        let id = UUID()
        let order = Int(try db.query(
            "SELECT COALESCE(MAX(display_order),-1)+1 FROM tags")
            .first?.first?.int ?? 0)
        try db.execute(
            "INSERT INTO tags(id,name,kind,color,display_order,"
                + "hidden_from_tag_bar,include_in_all,deleted_at) "
                + "VALUES(?,?,?, NULL, ?, 0, 1, ?)",
            values: [
                .text(id.uuidString), .text(trimmed),
                .text(kind.rawValue),
                .int(Int64(order)),
                .double(Date().timeIntervalSince1970)
            ])
        return id
    }

    // MARK: Sites

    /// One site row's payload as a `LinkItem`, with
    /// the deletion-pending moment taken from its
    /// column (the payload itself stores it as nil).
    /// The one decode every site-row reader uses.
    private static func decodeSiteItem(
        payload: Data, deletionPendingAt: Date?
    ) -> LinkItem? {
        guard var item = try? CoreJSON.decode(
            LinkItem.self, from: payload)
        else { return nil }
        item.deletionPendingAt = deletionPendingAt
        return item
    }

    static func readLinkData(
        in db: SQLiteConnection
    ) throws -> CoreLinkData {
        let tags = try readTags(in: db)
        let active = tags.filter { $0.deletedAt == nil }
        var data = CoreLinkData()
        data.hasData = true
        data.categories = active.map(\.name)
        data.tagColors = Dictionary(
            uniqueKeysWithValues: active.compactMap { tag in
                tag.color.map { (tag.name, $0) }
            })
        data.hiddenFromTagBarTags = Set(
            active.filter(\.hiddenFromTagBar).map(\.name))
        data.excludedFromAllTags = Set(
            active.filter { !$0.isIncludedInAll }.map(\.name))
        data.displayOrder = try readDisplayOrder(tags: tags, in: db)
        // Site-tag relationships are authoritative for the
        // tag list and its order. Read them in one query:
        // foreground reloads do this for every site, and a
        // query per site made the reload cost grow with the
        // number of registered sites.
        var tagNamesBySiteID: [String: [String]] = [:]
        for row in try db.query(
            """
            SELECT site_tags.site_id,tags.name FROM site_tags
            JOIN tags ON tags.id = site_tags.tag_id
            WHERE tags.deleted_at IS NULL
            ORDER BY site_tags.site_id,site_tags.sort_order
            """) {
            guard row.count == 2,
                  let siteID = row[0].string,
                  let name = row[1].string else { continue }
            tagNamesBySiteID[siteID, default: []].append(name)
        }
        let rows = try db.query(
            "SELECT payload_json,deletion_pending_at FROM sites "
                + "ORDER BY sort_order")
        for row in rows {
            guard let payload = row.first?.data,
                  var item = decodeSiteItem(
                      payload: payload,
                      deletionPendingAt:
                          row.count > 1 ? row[1].date : nil)
            else { continue }
            let names = tagNamesBySiteID[item.id.uuidString] ?? []
            item.tags = names
            item.category = names.first
            if item.deletionPendingAt == nil {
                data.items.append(item)
            } else {
                data.deletionPendingItems.append(item)
            }
        }
        return data
    }

    /// Writes the caller's sites. A deletion-pending site
    /// that the caller did not mention is kept: omitting it
    /// (for example saving only the visible list) must not
    /// finalise its deletion early. Finalising is explicit
    /// (`deleteSites` / `finalizeExpiredSiteDeletions`), as
    /// is a full snapshot replace, which clears the table
    /// before calling this.
    static func writeSites(
        items: [LinkItem],
        pending: [LinkItem],
        in db: SQLiteConnection
    ) throws {
        var byID: [UUID: LinkItem] = [:]
        var order: [UUID] = []
        for item in items {
            if byID[item.id] == nil { order.append(item.id) }
            byID[item.id] = item
        }
        for item in pending {
            if byID[item.id] == nil { order.append(item.id) }
            var copy = item
            copy.deletionPendingAt = copy.deletionPendingAt
                ?? byID[item.id]?.deletionPendingAt
                ?? Date()
            byID[item.id] = copy
        }
        let all = order.compactMap { byID[$0] }
        let incomingIDs = Set(all.map { $0.id.uuidString })
        // Compare against the rows already stored, in this
        // transaction, and write only what changed. Reading
        // the current rows first is what keeps this from
        // trusting a stale in-memory copy: an external change
        // is seen here and only the caller's actual
        // difference is written.
        var existingByID: [String: [CoreDatabaseValue]] = [:]
        var unreadableSiteIDs: Set<String> = []
        for row in try db.query(
            "SELECT id,title,url,sort_order,"
                + "deletion_pending_at,payload_json,"
                + "normalized_url_key FROM sites") {
            guard let id = row.first?.string else { continue }
            existingByID[id] = row
            if !payloadRowIsReadable(
                row.count > 5 ? row[5] : nil,
                type: LinkItem.self, rowID: id, id: \.id) {
                unreadableSiteIDs.insert(id)
            }
            guard !incomingIDs.contains(id) else { continue }
            // A site this save could not read is not a
            // site the caller deleted: keep its row.
            if unreadableSiteIDs.contains(id) { continue }
            let isPending = row.count > 4 && row[4] != .null
            if isPending { continue }
            try db.execute(
                "DELETE FROM sites WHERE id = ?",
                values: [.text(id)])
        }
        var existingLinksBySiteID: [String: [String]] = [:]
        // Sites whose stored links include one this
        // save cannot judge (a malformed link row, or
        // a link to a tag row that cannot be read):
        // rewriting their links would delete that
        // link, so their links are left as stored.
        var protectedLinkSiteIDs: Set<String> = []
        let unreadableTagIDSet = Set(try db.query(
            "SELECT id,name,kind,color,display_order,"
                + "hidden_from_tag_bar,"
                + "\(try includeInAllExpression(in: db)),"
                + "deleted_at FROM tags")
            .filter { tagRecord(from: $0) == nil }
            .compactMap { $0.first?.string })
        for row in try db.query(
            "SELECT site_id,tag_id,sort_order FROM site_tags "
                + "ORDER BY site_id,sort_order") {
            guard row.count == 3,
                  let siteID = row[0].string else { continue }
            guard let tagID = row[1].string,
                  let sortOrder = row[2].int else {
                protectedLinkSiteIDs.insert(siteID)
                continue
            }
            if unreadableTagIDSet.contains(tagID) {
                protectedLinkSiteIDs.insert(siteID)
            }
            existingLinksBySiteID[siteID, default: []]
                .append("\(tagID)|\(sortOrder)")
        }
        var tagsByName = Dictionary(
            uniqueKeysWithValues: try readTags(in: db).map {
                ($0.name, $0)
            })
        for (index, item) in all.enumerated()
        where !unreadableSiteIDs.contains(item.id.uuidString) {
            var stored = item
            let pendingAt = stored.deletionPendingAt
            stored.deletionPendingAt = nil
            let payload = CoreJSON.payload(stored)
            // The sibling-lookup key travels with the
            // row: every whole save (edit, delete,
            // import, restore) keeps it in step with
            // the registered URL, judged by the one
            // existing normalisation.
            let normalizedKey = CoreDatabaseSchema
                .normalizedRegisteredURLKey(
                    for: item.urlString)
            let existing = existingByID[item.id.uuidString]
            let siteChanged = existing == nil
                || existing?[1].string != item.title
                || existing?[2].string != item.urlString
                || existing?[3].int != Int64(index)
                || existing?[4] != CoreJSON.date(pendingAt)
                || existing?[5] != payload
                || (existing?.count ?? 0) <= 6
                || existing?[6] != CoreJSON.text(normalizedKey)
            if siteChanged {
                try db.execute(
                    """
                    INSERT INTO sites(
                        id,title,url,sort_order,
                        deletion_pending_at,payload_json,
                        normalized_url_key)
                    VALUES(?,?,?,?,?,?,?)
                    ON CONFLICT(id) DO UPDATE SET
                        title=excluded.title,
                        url=excluded.url,
                        sort_order=excluded.sort_order,
                        deletion_pending_at=excluded.deletion_pending_at,
                        payload_json=excluded.payload_json,
                        normalized_url_key=excluded.normalized_url_key
                    """,
                    values: [
                        .text(item.id.uuidString), .text(item.title),
                        .text(item.urlString), .int(Int64(index)),
                        CoreJSON.date(pendingAt),
                        payload,
                        CoreJSON.text(normalizedKey)
                    ])
            }
            var desiredLinks: [(tagID: UUID, sortOrder: Int)] = []
            for (tagIndex, name) in item.tagNames.enumerated() {
                let trimmed = name.trimmingCharacters(
                    in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                if tagsByName[trimmed] == nil {
                    // Preserve the existing side effect: a
                    // referenced name with no row becomes a
                    // deleted tag row, never an active link.
                    if let createdID = try tagID(
                        named: trimmed, in: db) {
                        tagsByName[trimmed] = CoreTagRecord(
                            id: createdID, name: trimmed,
                            kind: .task, color: nil,
                            displayOrder: 0,
                            hiddenFromTagBar: false,
                            deletedAt: Date())
                    }
                }
                // A site can only link to an active tag. If the
                // tag was deleted, the link is removed while
                // the site itself remains.
                guard let tag = tagsByName[trimmed],
                      tag.deletedAt == nil else { continue }
                desiredLinks.append((tag.id, tagIndex))
            }
            let desiredLinkKeys = desiredLinks.map {
                "\($0.tagID.uuidString)|\($0.sortOrder)"
            }
            guard !protectedLinkSiteIDs.contains(
                    item.id.uuidString),
                  existingLinksBySiteID[item.id.uuidString] ?? []
                    != desiredLinkKeys else { continue }
            try db.execute(
                "DELETE FROM site_tags WHERE site_id = ?",
                values: [.text(item.id.uuidString)])
            for link in desiredLinks {
                try db.execute(
                    "INSERT OR IGNORE INTO site_tags"
                        + "(site_id,tag_id,sort_order) VALUES(?,?,?)",
                    values: [
                        .text(item.id.uuidString),
                        .text(link.tagID.uuidString),
                        .int(Int64(link.sortOrder))
                    ])
            }
        }
    }

    // MARK: Tasks

    static func readTaskData(
        in db: SQLiteConnection
    ) throws -> CoreTaskData {
        var data = CoreTaskData()
        let tags = try readTags(in: db)
        // Deleted task tags stay as rows for past tasks, but
        // are not reported as current task tags.
        data.tagKinds = Dictionary(
            uniqueKeysWithValues: tags
                .filter { $0.kind == .task && $0.deletedAt == nil }
                .map { ($0.name, TagKind.task) })
        let definitionRows = try db.query(
            "SELECT payload_json,deleted_at FROM task_definitions "
                + "ORDER BY sort_order")
        for row in definitionRows {
            guard let payload = row.first?.data,
                  var definition = try? CoreJSON.decode(
                      TaskDefinition.self, from: payload)
            else { continue }
            definition.deletedAt = row.count > 1 ? row[1].date : nil
            if definition.deletedAt == nil {
                data.definitions.append(definition)
            } else {
                data.deletedDefinitions.append(definition)
            }
        }
        data.versions = try db.query(
            "SELECT payload_json FROM task_definition_versions "
                + "ORDER BY created_at"
        ).compactMap { row in
            row.first?.data.flatMap {
                try? CoreJSON.decode(
                    TaskDefinitionVersion.self, from: $0)
            }
        }
        data.occurrences = try db.query(
            "SELECT payload_json FROM task_occurrences "
                + "ORDER BY sort_order"
        ).compactMap { row in
            row.first?.data.flatMap {
                try? CoreJSON.decode(TaskOccurrence.self, from: $0)
            }
        }
        data.templates = try db.query(
            "SELECT payload_json FROM task_templates "
                + "ORDER BY sort_order"
        ).compactMap { row in
            row.first?.data.flatMap {
                try? CoreJSON.decode(TaskTemplate.self, from: $0)
            }
        }
        return data
    }

    /// Writes the caller's task data. Deleted definitions
    /// (with their occurrences) and frozen versions that the
    /// caller did not mention are kept: saving only the
    /// visible definitions must not erase the past. Removing
    /// deleted definitions is explicit
    /// (`deleteDeletedTaskDefinitions`), as is a full
    /// snapshot replace, which clears the tables before
    /// calling this. The one automatic removal is a frozen
    /// version no occurrence references any more: the
    /// normalizer drops it, except when an occurrence row
    /// could not be read and its raw `version_id` is the
    /// only evidence of the reference.
    ///
    /// With `replaceTags` (the domain save), `tagKinds` is
    /// the complete set of current task tags, which is how
    /// `setKind(.normal)` arrives: the entry is removed.
    /// An active tag absent from it is therefore an explicit
    /// demotion and is handed to the normalizer as
    /// `.normal`, so definitions still referencing it do
    /// not promote it back on the next load. A deleted tag
    /// absent from it keeps its stored kind, so recreating
    /// the name revives the same kind; an explicit entry
    /// for a deleted tag changes its kind without reviving
    /// it. A full snapshot replace (`replaceTags` false)
    /// keeps the snapshot's own tag rows and explicit
    /// entries as they are.
    static func writeTaskData(
        _ input: CoreTaskData,
        in db: SQLiteConnection,
        replaceTags: Bool = true
    ) throws {
        let existing = try readTaskData(in: db)
        let incomingDefinitionIDs = Set(
            (input.definitions + input.deletedDefinitions)
                .map(\.id))
        let preservedDeleted = existing.deletedDefinitions
            .filter { !incomingDefinitionIDs.contains($0.id) }
        let preservedDeletedIDs = Set(preservedDeleted.map(\.id))
        let incomingOccurrenceIDs = Set(input.occurrences.map(\.id))
        let preservedOccurrences = existing.occurrences.filter {
            preservedDeletedIDs.contains($0.definitionID)
                && !incomingOccurrenceIDs.contains($0.id)
        }
        let incomingVersionIDs = Set(input.versions.map(\.id))
        let preservedVersions = existing.versions.filter {
            !incomingVersionIDs.contains($0.id)
        }
        var snapshot = CoreDataSnapshot()
        snapshot.tags = try readTags(in: db)
        snapshot.tagKinds = input.tagKinds
        if replaceTags {
            let mentioned = Set(input.tagKinds.keys.map {
                $0.trimmingCharacters(
                    in: .whitespacesAndNewlines)
            })
            for tag in snapshot.tags
            where tag.deletedAt == nil
                && !mentioned.contains(tag.name) {
                snapshot.tagKinds[tag.name] = .normal
            }
        }
        snapshot.definitions = input.definitions
        snapshot.deletedDefinitions = input.deletedDefinitions
            + preservedDeleted
        snapshot.occurrences = input.occurrences
            + preservedOccurrences
        snapshot.templates = input.templates
        snapshot.versions = input.versions + preservedVersions
        snapshot.displayOrder = try readDisplayOrder(
            tags: snapshot.tags, in: db)
        // Occurrence rows whose payload could not be read
        // are absent from `existing.occurrences`, so their
        // reference cannot be judged from the decoded data.
        // Keep the versions their raw `version_id` names.
        let readableOccurrenceIDs = Set(
            existing.occurrences.map(\.id.uuidString))
        var uncertainVersionIDs: Set<UUID> = []
        for row in try db.query(
            "SELECT id,version_id FROM task_occurrences") {
            guard row.count >= 2,
                  let occurrenceID = row[0].string,
                  !readableOccurrenceIDs.contains(occurrenceID),
                  let versionID = row[1].string
                      .flatMap(UUID.init(uuidString:))
            else { continue }
            uncertainVersionIDs.insert(versionID)
        }
        let normalized = try CoreDataSnapshotNormalizer
            .normalized(
                snapshot,
                preservingVersionIDs: uncertainVersionIDs)
        let normalizedKindByTagName = Dictionary(
            uniqueKeysWithValues: normalized.tags.map {
                ($0.name, $0.kind)
            })
        func normalizedKind(for rawName: String) -> TagKind {
            normalizedKindByTagName[
                rawName.trimmingCharacters(
                    in: .whitespacesAndNewlines)] ?? .task
        }
        if replaceTags {
            // Preserve active/deleted state and presentation
            // fields owned by the link store; task saving only
            // owns kind. New referenced tags start deleted
            // unless the link store has made them active.
            var merged = normalized.tags
            let oldByName = Dictionary(
                uniqueKeysWithValues: snapshot.tags.map {
                    ($0.name, $0)
                })
            for index in merged.indices {
                if let old = oldByName[merged[index].name] {
                    merged[index].id = old.id
                    merged[index].color = old.color
                    merged[index].hiddenFromTagBar =
                        old.hiddenFromTagBar
                    merged[index].includeInAll = old.includeInAll
                    merged[index].deletedAt = old.deletedAt
                    merged[index].displayOrder = old.displayOrder
                }
            }
            try writeTags(
                merged,
                displayOrder: normalized.displayOrder, in: db)
        }

        // Write only rows that differ from what is already
        // stored, comparing inside this transaction. The
        // previous form deleted and reinserted every
        // occurrence on every task save; with
        // synchronous=FULL that made one small change pay
        // for the whole history. Unchanged rows are left
        // exactly as they are, and removed / changed
        // occurrences are deleted before removed versions
        // or definitions so foreign keys still hold.
        var tagsByName = Dictionary(
            uniqueKeysWithValues: try readTags(in: db).map {
                ($0.name, $0)
            })
        func resolveTagID(
            named rawName: String
        ) throws -> UUID? {
            let name = rawName.trimmingCharacters(
                in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            if let tag = tagsByName[name] { return tag.id }
            guard let createdID = try tagID(
                named: name,
                kind: normalizedKind(for: rawName),
                in: db) else { return nil }
            tagsByName[name] = CoreTagRecord(
                id: createdID, name: name,
                kind: normalizedKind(for: rawName),
                color: nil, displayOrder: 0,
                hiddenFromTagBar: false, deletedAt: Date())
            return createdID
        }
        func existingRows(
            _ sql: String
        ) throws -> [String: [CoreDatabaseValue]] {
            var rows: [String: [CoreDatabaseValue]] = [:]
            for row in try db.query(sql) {
                guard let id = row.first?.string else { continue }
                rows[id] = row
            }
            return rows
        }

        let definitions = normalized.definitions
            + normalized.deletedDefinitions
        var desiredDefinitions:
            [(id: String, values: [CoreDatabaseValue])] = []
        for (index, definition) in definitions.enumerated() {
            var stored = definition
            let deletedAt = stored.deletedAt
            stored.deletedAt = nil
            // The tag_id / tag_name columns carry the
            // first (topmost) tag, as older versions
            // read them; the payload carries the whole
            // combination. Every named tag still gets
            // its row resolved, so no tag in the
            // combination is missing from the tag table.
            for name in definition.tags {
                _ = try resolveTagID(named: name)
            }
            let resolvedTagID = try resolveTagID(
                named: definition.tag)
            desiredDefinitions.append((
                definition.id.uuidString,
                [
                    .text(definition.id.uuidString),
                    resolvedTagID.map {
                        .text($0.uuidString)
                    } ?? .null,
                    .text(definition.tag), .text(definition.text),
                    .text(definition.repeatKind.rawValue),
                    .double(definition.startDay.timeIntervalSince1970),
                    CoreJSON.date(definition.endDay),
                    CoreJSON.bool(definition.isEnabled),
                    CoreJSON.date(deletedAt),
                    .int(Int64(index)),
                    CoreJSON.payload(stored)
                ]))
        }
        let existingDefinitions = try existingRows(
            "SELECT id,tag_id,tag_name,text,repeat_kind,"
                + "start_day,end_day,is_enabled,deleted_at,"
                + "sort_order,payload_json FROM task_definitions")
        let desiredDefinitionIDs = Set(
            desiredDefinitions.map(\.id))
        // Rows whose payload cannot be read back as
        // the definition / version / occurrence /
        // template their ID names are absent from
        // every decoded list above, so absence from
        // the desired set is not a deletion the
        // caller made, and a same-ID desired row was
        // built without seeing the stored one.
        // Neither deletes nor overwrites them; the
        // same holds for a readable row whose only
        // parent is such a row (an occurrence of an
        // unreadable definition, a version frozen
        // from one), which the caller could not
        // judge either. Explicit deletion entrances
        // and a confirmed replace restore (which
        // clears the tables first) still remove them.
        func unreadableIDs<T: Decodable>(
            _ rows: [String: [CoreDatabaseValue]],
            payloadIndex: Int, type: T.Type,
            id: (T) -> UUID
        ) -> Set<String> {
            Set(rows.filter { entry in
                !payloadRowIsReadable(
                    entry.value.count > payloadIndex
                        ? entry.value[payloadIndex] : nil,
                    type: type, rowID: entry.key, id: id)
            }.keys)
        }
        let unreadableDefinitionIDs = unreadableIDs(
            existingDefinitions, payloadIndex: 10,
            type: TaskDefinition.self, id: \.id)
        let changedDefinitions = desiredDefinitions.filter {
            !unreadableDefinitionIDs.contains($0.id)
                && existingDefinitions[$0.id] != $0.values
        }

        var desiredVersions:
            [(version: TaskDefinitionVersion,
              values: [CoreDatabaseValue])] = []
        for version in normalized.versions {
            for name in version.tagNames {
                _ = try resolveTagID(named: name)
            }
            let resolvedTagID = try resolveTagID(
                named: version.tagName)
            desiredVersions.append((version, [
                .text(version.id.uuidString),
                .text(version.definitionID.uuidString),
                resolvedTagID.map {
                    .text($0.uuidString)
                } ?? .null,
                .text(version.tagName),
                // Filled in only for a changed row below:
                // the hash is a function of the payload, so
                // an unchanged payload needs no rehash.
                .null,
                .double(version.createdAt.timeIntervalSince1970),
                CoreJSON.payload(version)
            ]))
        }
        let existingVersions = try existingRows(
            "SELECT id,definition_id,tag_id,tag_name,"
                + "content_hash,created_at,payload_json "
                + "FROM task_definition_versions")
        let desiredVersionIDs = Set(
            desiredVersions.map { $0.version.id.uuidString })
        let unreadableVersionIDs = unreadableIDs(
            existingVersions, payloadIndex: 6,
            type: TaskDefinitionVersion.self, id: \.id)
        // Content hashes an unreadable version row
        // already holds: inserting a different-ID
        // version with the same hash would be
        // rejected by the unique hash, and replacing
        // the stored row is not this save's to do.
        let unreadableVersionHashes = Set(
            existingVersions
                .filter { unreadableVersionIDs.contains($0.key) }
                .compactMap {
                    $0.value.count > 4 ? $0.value[4].string : nil
                })
        var changedVersions:
            [(id: String, values: [CoreDatabaseValue])] = []
        var blockedVersionIDs: Set<String> = []
        for desired in desiredVersions
        where !unreadableVersionIDs.contains(
            desired.version.id.uuidString) {
            let id = desired.version.id.uuidString
            if let existing = existingVersions[id],
               existing.count == desired.values.count,
               existing[0] == desired.values[0],
               existing[1] == desired.values[1],
               existing[2] == desired.values[2],
               existing[3] == desired.values[3],
               existing[5] == desired.values[5],
               existing[6] == desired.values[6] {
                continue
            }
            var values = desired.values
            let hash = try CoreDataSnapshotNormalizer
                .contentHash(
                    desired.version.definition,
                    tagNames: desired.version.tagNames)
            if existingVersions[id] == nil,
               unreadableVersionHashes.contains(hash) {
                blockedVersionIDs.insert(id)
                continue
            }
            values[4] = .text(hash)
            changedVersions.append((id, values))
        }

        var desiredOccurrences:
            [(id: String, values: [CoreDatabaseValue])] = []
        for (index, occurrence)
            in normalized.occurrences.enumerated() {
            desiredOccurrences.append((
                occurrence.id.uuidString,
                [
                    .text(occurrence.id.uuidString),
                    .text(occurrence.definitionID.uuidString),
                    occurrence.frozenVersionID.map {
                        .text($0.uuidString)
                    } ?? .null,
                    .text(occurrence.status.rawValue),
                    .double(occurrence.scheduledDay
                        .timeIntervalSince1970),
                    .double(occurrence.effectiveDay
                        .timeIntervalSince1970),
                    CoreJSON.date(occurrence.finishedLogicalDay),
                    .int(Int64(index)),
                    CoreJSON.payload(occurrence)
                ]))
        }
        let existingOccurrences = try existingRows(
            "SELECT id,definition_id,version_id,status,"
                + "scheduled_day,effective_day,"
                + "finished_logical_day,sort_order,payload_json "
                + "FROM task_occurrences")
        let desiredOccurrenceIDs = Set(
            desiredOccurrences.map(\.id))
        let unreadableOccurrenceIDs = unreadableIDs(
            existingOccurrences, payloadIndex: 8,
            type: TaskOccurrence.self, id: \.id)
        // Raw references of the unreadable occurrence
        // rows: the definition / version they name
        // must stay, or the foreign key would reject
        // this save (and the reference would be lost
        // with the row it points at).
        var unreadableOccurrenceDefinitionIDs: Set<String> = []
        var unreadableOccurrenceVersionIDs: Set<String> = []
        for (occurrenceID, row) in existingOccurrences
        where unreadableOccurrenceIDs.contains(occurrenceID) {
            if row.count > 1, let definitionID = row[1].string {
                unreadableOccurrenceDefinitionIDs
                    .insert(definitionID)
            }
            if row.count > 2, let versionID = row[2].string {
                unreadableOccurrenceVersionIDs.insert(versionID)
            }
        }
        let changedOccurrences = desiredOccurrences.filter {
            // An occurrence naming a version blocked
            // above cannot be written either: its
            // version row does not exist to point at.
            !unreadableOccurrenceIDs.contains($0.id)
                && !($0.values.count > 2
                    && $0.values[2].string.map(
                        blockedVersionIDs.contains) == true)
                && existingOccurrences[$0.id] != $0.values
        }
        let changedOccurrenceIDs = Set(
            changedOccurrences.map(\.id))

        var desiredTemplates:
            [(id: String, values: [CoreDatabaseValue])] = []
        for (index, template)
            in normalized.templates.enumerated() {
            for name in template.tags {
                _ = try resolveTagID(named: name)
            }
            let resolvedTagID = try resolveTagID(
                named: template.tag)
            desiredTemplates.append((
                template.id.uuidString,
                [
                    .text(template.id.uuidString),
                    resolvedTagID.map {
                        .text($0.uuidString)
                    } ?? .null,
                    .text(template.tag), .int(Int64(index)),
                    CoreJSON.payload(template)
                ]))
        }
        let existingTemplates = try existingRows(
            "SELECT id,tag_id,tag_name,sort_order,payload_json "
                + "FROM task_templates")
        let desiredTemplateIDs = Set(desiredTemplates.map(\.id))
        let unreadableTemplateIDs = unreadableIDs(
            existingTemplates, payloadIndex: 4,
            type: TaskTemplate.self, id: \.id)
        let changedTemplates = desiredTemplates.filter {
            !unreadableTemplateIDs.contains($0.id)
                && existingTemplates[$0.id] != $0.values
        }

        for id in existingOccurrences.keys
        where !unreadableOccurrenceIDs.contains(id)
            && !((existingOccurrences[id]?.count ?? 0) > 1
                && existingOccurrences[id]?[1].string.map(
                    unreadableDefinitionIDs.contains) == true)
            && (!desiredOccurrenceIDs.contains(id)
                || changedOccurrenceIDs.contains(id)) {
            try db.execute(
                "DELETE FROM task_occurrences WHERE id = ?",
                values: [.text(id)])
        }
        for id in existingVersions.keys
        where !desiredVersionIDs.contains(id)
            && !unreadableVersionIDs.contains(id)
            && !unreadableOccurrenceVersionIDs.contains(id)
            && !((existingVersions[id]?.count ?? 0) > 1
                && existingVersions[id]?[1].string.map(
                    unreadableDefinitionIDs.contains) == true) {
            try db.execute(
                "DELETE FROM task_definition_versions "
                    + "WHERE id = ?",
                values: [.text(id)])
        }
        for id in existingDefinitions.keys
        where !desiredDefinitionIDs.contains(id)
            && !unreadableDefinitionIDs.contains(id)
            && !unreadableOccurrenceDefinitionIDs
                .contains(id) {
            try db.execute(
                "DELETE FROM task_definitions WHERE id = ?",
                values: [.text(id)])
        }
        for desired in changedDefinitions {
            try db.execute(
                """
                INSERT INTO task_definitions(
                    id,tag_id,tag_name,text,repeat_kind,
                    start_day,end_day,is_enabled,deleted_at,
                    sort_order,payload_json)
                VALUES(?,?,?,?,?,?,?,?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET
                    tag_id=excluded.tag_id,
                    tag_name=excluded.tag_name,
                    text=excluded.text,
                    repeat_kind=excluded.repeat_kind,
                    start_day=excluded.start_day,
                    end_day=excluded.end_day,
                    is_enabled=excluded.is_enabled,
                    deleted_at=excluded.deleted_at,
                    sort_order=excluded.sort_order,
                    payload_json=excluded.payload_json
                """,
                values: desired.values)
        }
        for desired in changedVersions {
            try db.execute(
                """
                INSERT INTO task_definition_versions(
                    id,definition_id,tag_id,tag_name,
                    content_hash,created_at,payload_json)
                VALUES(?,?,?,?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET
                    definition_id=excluded.definition_id,
                    tag_id=excluded.tag_id,
                    tag_name=excluded.tag_name,
                    content_hash=excluded.content_hash,
                    created_at=excluded.created_at,
                    payload_json=excluded.payload_json
                """,
                values: desired.values)
        }
        for desired in changedOccurrences {
            try db.execute(
                """
                INSERT INTO task_occurrences(
                    id,definition_id,version_id,status,
                    scheduled_day,effective_day,
                    finished_logical_day,sort_order,payload_json)
                VALUES(?,?,?,?,?,?,?,?,?)
                """,
                values: desired.values)
        }
        for id in existingTemplates.keys
        where !desiredTemplateIDs.contains(id)
            && !unreadableTemplateIDs.contains(id) {
            try db.execute(
                "DELETE FROM task_templates WHERE id = ?",
                values: [.text(id)])
        }
        for desired in changedTemplates {
            try db.execute(
                """
                INSERT INTO task_templates(
                    id,tag_id,tag_name,sort_order,payload_json)
                VALUES(?,?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET
                    tag_id=excluded.tag_id,
                    tag_name=excluded.tag_name,
                    sort_order=excluded.sort_order,
                    payload_json=excluded.payload_json
                """,
                values: desired.values)
        }
    }

    // MARK: Records and history

    static func readDayRecords(
        in db: SQLiteConnection
    ) throws -> [String: DayRecord] {
        var records: [String: DayRecord] = [:]
        for row in try db.query(
            "SELECT day_key,payload_json FROM day_records") {
            guard let key = row.first?.string,
                  let payload = row.dropFirst().first?.data,
                  let record = try? CoreJSON.decode(
                      DayRecord.self, from: payload)
            else { continue }
            records[key] = record
        }
        return records
    }

    static func writeDayRecords(
        _ records: [String: DayRecord],
        in db: SQLiteConnection
    ) throws {
        var existingByKey: [String: [CoreDatabaseValue]] = [:]
        var unreadableKeys: Set<String> = []
        for row in try db.query(
            "SELECT day_key,photo_file_name,payload_json "
                + "FROM day_records") {
            guard let key = row.first?.string else { continue }
            existingByKey[key] = row
            if (row.count > 2 ? row[2].data : nil).flatMap({
                try? CoreJSON.decode(DayRecord.self, from: $0)
            }) == nil {
                unreadableKeys.insert(key)
            }
            // A record this save could not read is
            // not a record the caller deleted.
            guard records[key] == nil,
                  !unreadableKeys.contains(key) else { continue }
            try db.execute(
                "DELETE FROM day_records WHERE day_key = ?",
                values: [.text(key)])
        }
        for (key, record) in records
        where !unreadableKeys.contains(key) {
            let values: [CoreDatabaseValue] = [
                .text(key),
                CoreJSON.text(record.dailyPhotoFileName),
                CoreJSON.payload(record)
            ]
            guard existingByKey[key] != values else { continue }
            try db.execute(
                """
                INSERT INTO day_records(day_key,photo_file_name,payload_json)
                VALUES(?,?,?)
                ON CONFLICT(day_key) DO UPDATE SET
                    photo_file_name=excluded.photo_file_name,
                    payload_json=excluded.payload_json
                """,
                values: values)
        }
    }

    static func readDoneHistory(
        in db: SQLiteConnection
    ) throws -> [DoneHistoryEntry] {
        try db.query(
            "SELECT payload_json FROM done_history "
                + "ORDER BY sort_order"
        ).compactMap { row in
            row.first?.data.flatMap {
                try? CoreJSON.decode(DoneHistoryEntry.self, from: $0)
            }
        }
    }

    static func writeDoneHistory(
        _ input: [DoneHistoryEntry],
        in db: SQLiteConnection
    ) throws {
        var snapshot = CoreDataSnapshot()
        snapshot.doneHistory = input
        let entries = try CoreDataSnapshotNormalizer
            .normalized(snapshot).doneHistory
        var existingByID: [String: [CoreDatabaseValue]] = [:]
        for row in try db.query(
            "SELECT id,kind,source_id,logical_day,completed_at,"
                + "name,sort_order,payload_json FROM done_history") {
            guard let id = row.first?.string else { continue }
            existingByID[id] = row
        }
        var desired: [(id: String,
                       values: [CoreDatabaseValue])] = []
        for (index, entry) in entries.enumerated() {
            desired.append((entry.id.uuidString, [
                .text(entry.id.uuidString),
                .text(entry.kind.rawValue),
                .text(entry.sourceID.uuidString),
                .double(Calendar.current.startOfDay(
                    for: entry.logicalDay)
                    .timeIntervalSince1970),
                .double(entry.completedAt.timeIntervalSince1970),
                .text(entry.name), .int(Int64(index)),
                CoreJSON.payload(entry)
            ]))
        }
        let desiredIDs = Set(desired.map(\.id))
        let unreadableIDs = Set(existingByID.filter { entry in
            !payloadRowIsReadable(
                entry.value.count > 7 ? entry.value[7] : nil,
                type: DoneHistoryEntry.self,
                rowID: entry.key, id: \.id)
        }.keys)
        // (kind, source, day) keys an unreadable row
        // already holds: a desired row taking that
        // key would be rejected by the unique index,
        // and the stored row is not this save's to
        // replace, so the desired row is left out.
        func uniqueKey(
            of values: [CoreDatabaseValue]
        ) -> String? {
            guard values.count > 3,
                  let kind = values[1].string,
                  let source = values[2].string,
                  let day = values[3].double else { return nil }
            return "\(kind)|\(source)|\(day)"
        }
        let unreadableUniqueKeys = Set(
            existingByID
                .filter { unreadableIDs.contains($0.key) }
                .compactMap { uniqueKey(of: $0.value) })
        let changed = desired.filter {
            !unreadableIDs.contains($0.id)
                && !(existingByID[$0.id] == nil
                    && uniqueKey(of: $0.values).map(
                        unreadableUniqueKeys.contains) == true)
                && existingByID[$0.id] != $0.values
        }
        let changedIDs = Set(changed.map(\.id))
        // Delete removed and changed rows first: a changed
        // row may take over another row's
        // (kind, source, day) unique key. An unreadable
        // row is neither: absence from the caller's
        // list is not a deletion the caller made.
        for id in existingByID.keys
        where !unreadableIDs.contains(id)
            && (!desiredIDs.contains(id)
                || changedIDs.contains(id)) {
            try db.execute(
                "DELETE FROM done_history WHERE id = ?",
                values: [.text(id)])
        }
        for entry in changed {
            try db.execute(
                """
                INSERT INTO done_history(
                    id,kind,source_id,logical_day,completed_at,
                    name,sort_order,payload_json)
                VALUES(?,?,?,?,?,?,?,?)
                """,
                values: entry.values)
        }
    }

    // MARK: Novel and saved pages

    static func readNovel(
        in db: SQLiteConnection
    ) throws -> CoreNovelData {
        var data = CoreNovelData()
        for row in try db.query(
            "SELECT site_id,payload_json FROM novel_progress") {
            guard let key = row.first?.string,
                  let payload = row.dropFirst().first?.data,
                  let progress = try? CoreJSON.decode(
                      NovelProgress.self, from: payload)
            else { continue }
            data.progressByItem[key] = progress
        }
        for row in try db.query(
            "SELECT site_id,url FROM novel_episodes "
                + "ORDER BY site_id,sort_order") {
            guard let key = row.first?.string,
                  let url = row.dropFirst().first?.string
            else { continue }
            data.episodeListsByItem[key, default: []].append(url)
        }
        // A database that has not been through the
        // in-place migration yet has no chains table;
        // that reads as no relations learned, never as
        // broken data (same rule as the saved-page
        // catalogue).
        let chainTables = try db.query(
            "SELECT name FROM sqlite_master "
                + "WHERE type = 'table' "
                + "AND name = 'novel_episode_chains'")
        if !chainTables.isEmpty {
            var chains: [String: [Int: [String]]] = [:]
            for row in try db.query(
                "SELECT site_id,chain_index,url,is_start,is_end "
                    + "FROM novel_episode_chains "
                    + "ORDER BY site_id,chain_index,sort_order") {
                guard row.count == 5,
                      let key = row[0].string,
                      let chainIndex = row[1].int,
                      let url = row[2].string
                else { continue }
                chains[key, default: [:]][
                    Int(chainIndex), default: []].append(url)
                if row[3].int == 1 {
                    data.episodeChainStartsByItem[
                        key, default: []].append(url)
                }
                if row[4].int == 1 {
                    data.episodeChainEndsByItem[
                        key, default: []].append(url)
                }
            }
            for (key, byIndex) in chains {
                data.episodeChainsByItem[key] = byIndex.keys
                    .sorted().compactMap { byIndex[$0] }
                    .filter { !$0.isEmpty }
            }
        }
        return data
    }

    /// Writes one registration's novel data: its
    /// reading position, episode list and
    /// previous/next chains. Only that site's rows are
    /// read or written. The episode list and the
    /// chains are reconciled row by row -- a changed
    /// row is updated in place, an added row inserted,
    /// a vanished row deleted -- so appending one
    /// episode (the prefetch case) writes one row,
    /// not the whole list again. An empty list /
    /// chains value means the site holds none, which
    /// is how an absent dictionary entry is stored;
    /// a nil progress removes the position row.
    static func writeNovelSite(
        key: String,
        progress: NovelProgress?,
        episodeList: [String],
        episodeChains: [[String]],
        episodeChainStarts: [String],
        episodeChainEnds: [String],
        in db: SQLiteConnection
    ) throws {
        // A stored reading position that cannot be
        // read back (or whose URL column disagrees
        // with its payload) is not removed by a nil
        // progress the caller derived from not
        // seeing it, and not overwritten by a
        // same-site position built without it.
        let existingProgressRow = try db.query(
            "SELECT site_id,url,payload_json "
                + "FROM novel_progress "
                + "WHERE site_id = ?",
            values: [.text(key)]).first
        let storedProgress = existingProgressRow.flatMap { row in
            (row.count > 2 ? row[2].data : nil).flatMap {
                try? CoreJSON.decode(
                    NovelProgress.self, from: $0)
            }
        }
        let progressIsUnreadable = existingProgressRow != nil
            && (storedProgress == nil
                || (existingProgressRow?.count ?? 0) <= 1
                || existingProgressRow?[1].string
                    != storedProgress?.urlString)
        if let progress {
            let values: [CoreDatabaseValue] = [
                .text(key), .text(progress.urlString),
                CoreJSON.payload(progress)
            ]
            let existing = existingProgressRow
            if !progressIsUnreadable, existing != values {
                try db.execute(
                    """
                    INSERT INTO novel_progress(site_id,url,payload_json)
                    VALUES(?,?,?)
                    ON CONFLICT(site_id) DO UPDATE SET
                        url=excluded.url,
                        payload_json=excluded.payload_json
                    """,
                    values: values)
            }
        } else if !progressIsUnreadable {
            try db.execute(
                "DELETE FROM novel_progress "
                    + "WHERE site_id = ?",
                values: [.text(key)])
        }
        // Episode list, row by row on
        // (site_id, sort_order).
        var existingEpisodes: [Int64: String] = [:]
        // Stored rows at an order whose URL cannot
        // be read: that order keeps its stored row
        // instead of being overwritten or deleted
        // for falling outside the caller's list.
        var protectedEpisodeOrders: Set<Int64> = []
        for row in try db.query(
            "SELECT sort_order,url FROM novel_episodes "
                + "WHERE site_id = ? ORDER BY sort_order",
            values: [.text(key)]) {
            guard row.count == 2,
                  let order = row[0].int else { continue }
            guard let url = row[1].string else {
                protectedEpisodeOrders.insert(order)
                continue
            }
            existingEpisodes[order] = url
        }
        for (index, url) in episodeList.enumerated()
        where !protectedEpisodeOrders.contains(Int64(index)) {
            let order = Int64(index)
            if let existing = existingEpisodes[order] {
                guard existing != url else { continue }
                try db.execute(
                    "UPDATE novel_episodes SET url = ? "
                        + "WHERE site_id = ? "
                        + "AND sort_order = ?",
                    values: [
                        .text(url), .text(key), .int(order)
                    ])
            } else {
                try db.execute(
                    "INSERT INTO novel_episodes"
                        + "(site_id,sort_order,url) "
                        + "VALUES(?,?,?)",
                    values: [
                        .text(key), .int(order), .text(url)
                    ])
            }
        }
        for order in existingEpisodes.keys
        where !protectedEpisodeOrders.contains(order)
            && (order < 0
                || order >= Int64(episodeList.count)) {
            try db.execute(
                "DELETE FROM novel_episodes "
                    + "WHERE site_id = ? "
                    + "AND sort_order = ?",
                values: [.text(key), .int(order)])
        }
        // Previous/next chains, row by row on
        // (site_id, chain_index, sort_order), with the
        // start / end flags part of the row. A
        // database that has not been through the
        // in-place migration yet has no chains table;
        // that writes no relations, exactly as the
        // whole save behaved.
        let chainTables = try db.query(
            "SELECT name FROM sqlite_master "
                + "WHERE type = 'table' "
                + "AND name = 'novel_episode_chains'")
        guard !chainTables.isEmpty else { return }
        typealias ChainRow = (
            url: String, isStart: Bool, isEnd: Bool)
        var existingChains: [String: ChainRow] = [:]
        var protectedChainRows: Set<String> = []
        for row in try db.query(
            "SELECT chain_index,sort_order,url,"
                + "is_start,is_end "
                + "FROM novel_episode_chains "
                + "WHERE site_id = ? "
                + "ORDER BY chain_index,sort_order",
            values: [.text(key)]) {
            guard row.count == 5,
                  let chainIndex = row[0].int,
                  let order = row[1].int else { continue }
            guard let url = row[2].string,
                  row[3].int != nil, row[4].int != nil else {
                protectedChainRows.insert(
                    "\(chainIndex)|\(order)")
                continue
            }
            existingChains["\(chainIndex)|\(order)"] = (
                url: url,
                isStart: row[3].int == 1,
                isEnd: row[4].int == 1)
        }
        let startSet = Set(episodeChainStarts)
        let endSet = Set(episodeChainEnds)
        var desiredChains: [String: ChainRow] = [:]
        var desiredOrder: [(chainIndex: Int64,
                             order: Int64, key: String)] = []
        for (chainIndex, chain) in episodeChains
            .filter({ !$0.isEmpty }).enumerated() {
            for (index, url) in chain.enumerated() {
                let rowKey = "\(chainIndex)|\(index)"
                desiredChains[rowKey] = (
                    url: url,
                    isStart: startSet.contains(url),
                    isEnd: endSet.contains(url))
                desiredOrder.append((
                    chainIndex: Int64(chainIndex),
                    order: Int64(index), key: rowKey))
            }
        }
        for rowKey in existingChains.keys
        where desiredChains[rowKey] == nil
            && !protectedChainRows.contains(rowKey) {
            let parts = rowKey.split(separator: "|")
            guard parts.count == 2,
                  let chainIndex = Int64(parts[0]),
                  let order = Int64(parts[1])
            else { continue }
            try db.execute(
                "DELETE FROM novel_episode_chains "
                    + "WHERE site_id = ? "
                    + "AND chain_index = ? "
                    + "AND sort_order = ?",
                values: [
                    .text(key), .int(chainIndex),
                    .int(order)
                ])
        }
        for desired in desiredOrder
        where !protectedChainRows.contains(desired.key) {
            guard let row = desiredChains[desired.key]
            else { continue }
            if let existing = existingChains[desired.key] {
                guard existing.url != row.url
                    || existing.isStart != row.isStart
                    || existing.isEnd != row.isEnd
                else { continue }
                try db.execute(
                    "UPDATE novel_episode_chains "
                        + "SET url = ?, is_start = ?, "
                        + "is_end = ? WHERE site_id = ? "
                        + "AND chain_index = ? "
                        + "AND sort_order = ?",
                    values: [
                        .text(row.url),
                        .int(row.isStart ? 1 : 0),
                        .int(row.isEnd ? 1 : 0),
                        .text(key),
                        .int(desired.chainIndex),
                        .int(desired.order)
                    ])
            } else {
                try db.execute(
                    "INSERT INTO novel_episode_chains"
                        + "(site_id,chain_index,sort_order,"
                        + "url,is_start,is_end) "
                        + "VALUES(?,?,?,?,?,?)",
                    values: [
                        .text(key),
                        .int(desired.chainIndex),
                        .int(desired.order),
                        .text(row.url),
                        .int(row.isStart ? 1 : 0),
                        .int(row.isEnd ? 1 : 0)
                    ])
            }
        }
    }

    /// Whole novel save, for restore / snapshot
    /// replacement: every site the data names, plus
    /// every site still stored that it no longer
    /// names (whose rows are removed), through the
    /// same per-site row reconciliation above. No
    /// second copy of the episode / chain writing.
    static func writeNovel(
        _ data: CoreNovelData,
        in db: SQLiteConnection
    ) throws {
        var keys = Set(data.progressByItem.keys)
            .union(data.episodeListsByItem.keys)
            .union(data.episodeChainsByItem.keys)
            .union(data.episodeChainStartsByItem.keys)
            .union(data.episodeChainEndsByItem.keys)
        for table in [
            "novel_progress", "novel_episodes",
            "novel_episode_chains"
        ] {
            let tables = try db.query(
                "SELECT name FROM sqlite_master "
                    + "WHERE type = 'table' AND name = ?",
                values: [.text(table)])
            guard !tables.isEmpty else { continue }
            for row in try db.query(
                "SELECT DISTINCT site_id FROM \(table)") {
                if let key = row.first?.string {
                    keys.insert(key)
                }
            }
        }
        for key in keys.sorted() {
            try writeNovelSite(
                key: key,
                progress: data.progressByItem[key],
                episodeList:
                    data.episodeListsByItem[key] ?? [],
                episodeChains:
                    data.episodeChainsByItem[key] ?? [],
                episodeChainStarts:
                    data.episodeChainStartsByItem[key]
                    ?? [],
                episodeChainEnds:
                    data.episodeChainEndsByItem[key]
                    ?? [],
                in: db)
        }
    }

    /// The catalogue columns, in the one order the
    /// read, the single-row read and the upsert all
    /// use, so the three can never drift apart when a
    /// column is added.
    private static let savedPageColumns = [
        "site_id", "url", "normalized_url", "file_name",
        "saved_at", "first_saved_at", "etag",
        "last_modified", "byte_count",
        "extracted_byte_count", "novel_title",
        "novel_chapter_heading", "novel_previous_url",
        "novel_next_url", "has_novel_text",
        "has_archive", "source_url", "html_byte_count",
        "html_hash", "novel_text_byte_count",
        "novel_text_hash"
    ]

    private static func savedPageEntry(
        from row: [CoreDatabaseValue]
    ) -> SavedPageCatalogEntry? {
        guard row.count == savedPageColumns.count,
              let siteText = row[0].string,
              let siteID = UUID(uuidString: siteText),
              let url = row[1].string,
              let normalized = row[2].string,
              let fileName = row[3].string,
              let savedAt = row[4].date,
              let firstSavedAt = row[5].date
        else { return nil }
        return SavedPageCatalogEntry(
            siteID: siteID, urlString: url,
            normalizedURL: normalized, fileName: fileName,
            savedAt: savedAt, firstSavedAt: firstSavedAt,
            etag: row[6].string,
            lastModified: row[7].string,
            byteCount: row[8].int ?? 0,
            extractedByteCount: row[9].int ?? 0,
            novelTitle: row[10].string,
            novelChapterHeading: row[11].string,
            novelPreviousURL: row[12].string,
            novelNextURL: row[13].string,
            hasNovelText: row[14].int == 1,
            // NULL (or a column an older database does
            // not have yet) is unrecorded, never a
            // recorded absence.
            hasArchive: row[15].int.map { $0 == 1 },
            sourceURLString: row[16].string,
            htmlByteCount: row[17].int,
            htmlHash: row[18].string,
            novelTextByteCount: row[19].int,
            novelTextHash: row[20].string)
    }

    /// Column expressions for a catalogue read: a
    /// column an older database does not have yet
    /// reads as NULL (unrecorded) instead of failing
    /// the whole read.
    private static func savedPageColumnExpressions(
        in db: SQLiteConnection
    ) throws -> (expressions: String, hasFirstSavedAt: Bool) {
        let columns = Set(try db.query(
            "PRAGMA table_info(saved_pages)")
            .compactMap { $0.count > 1 ? $0[1].string : nil })
        let expressions = savedPageColumns.map {
            columns.contains($0) ? $0 : "NULL"
        }.joined(separator: ",")
        return (expressions,
                columns.contains("first_saved_at"))
    }

    static func readSavedPages(
        in db: SQLiteConnection, siteID: UUID? = nil
    ) throws -> [SavedPageCatalogEntry] {
        // A database that has not been through the in-place
        // migration yet (a read-only inspection before the
        // startup migration, or no catalogue table at all)
        // still reads: missing columns come back as NULL
        // and a missing table as an empty catalogue, never
        // as a failure that would look like broken data.
        let tables = try db.query(
            "SELECT name FROM sqlite_master "
                + "WHERE type = 'table' AND name = 'saved_pages'")
        guard !tables.isEmpty else { return [] }
        let (expressions, hasFirstSavedAt) =
            try savedPageColumnExpressions(in: db)
        let order = hasFirstSavedAt
            ? "site_id,first_saved_at" : "site_id"
        let siteFilter = siteID == nil
            ? "" : "WHERE site_id = ? "
        let siteValues: [CoreDatabaseValue] = siteID.map {
            [.text($0.uuidString)]
        } ?? []
        return try db.query(
            "SELECT \(expressions) "
                + "FROM saved_pages \(siteFilter)"
                + "ORDER BY \(order)",
            values: siteValues
        ).compactMap { savedPageEntry(from: $0) }
    }

    static func writeSavedPages(
        _ entries: [SavedPageCatalogEntry],
        in db: SQLiteConnection
    ) throws {
        let desiredIDs = Set(entries.map(\.id))
        for existing in try readSavedPages(in: db)
        where !desiredIDs.contains(existing.id) {
            try db.execute(
                "DELETE FROM saved_pages "
                    + "WHERE site_id = ? AND normalized_url = ?",
                values: [
                    .text(existing.siteID.uuidString),
                    .text(existing.normalizedURL)
                ])
        }
        for entry in entries {
            try upsertSavedPage(entry, in: db)
        }
    }

    static func upsertSavedPage(
        _ entry: SavedPageCatalogEntry,
        in db: SQLiteConnection
    ) throws {
        // An optional record the writer did not carry
        // (nil = unrecorded) never erases one already
        // catalogued, the same rule the contents
        // records merge by: only a writer that knows
        // the value replaces it. A recorded false /
        // empty value is a value and does replace.
        var entry = entry
        let (expressions, _) =
            try savedPageColumnExpressions(in: db)
        let existingRow = try db.query(
            "SELECT \(expressions) FROM saved_pages "
                + "WHERE site_id = ? AND normalized_url = ?",
            values: [
                .text(entry.siteID.uuidString),
                .text(entry.normalizedURL)
            ]).first
        // A catalogue row that cannot be read back
        // is not overwritten by a same-page entry
        // built without seeing it.
        if let existingRow,
           savedPageEntry(from: existingRow) == nil {
            return
        }
        if let existing = existingRow.flatMap(
            savedPageEntry(from:)) {
            entry.hasArchive =
                entry.hasArchive ?? existing.hasArchive
            entry.sourceURLString = entry.sourceURLString
                ?? existing.sourceURLString
            entry.htmlByteCount = entry.htmlByteCount
                ?? existing.htmlByteCount
            entry.htmlHash =
                entry.htmlHash ?? existing.htmlHash
            entry.novelTextByteCount =
                entry.novelTextByteCount
                ?? existing.novelTextByteCount
            entry.novelTextHash = entry.novelTextHash
                ?? existing.novelTextHash
        }
        let values: [CoreDatabaseValue] = [
            .text(entry.siteID.uuidString),
            .text(entry.urlString),
            .text(entry.normalizedURL),
            .text(entry.fileName),
            .double(entry.savedAt.timeIntervalSince1970),
            .double(entry.firstSavedAt.timeIntervalSince1970),
            CoreJSON.text(entry.etag),
            CoreJSON.text(entry.lastModified),
            .int(entry.byteCount),
            .int(entry.extractedByteCount),
            CoreJSON.text(entry.novelTitle),
            CoreJSON.text(entry.novelChapterHeading),
            CoreJSON.text(entry.novelPreviousURL),
            CoreJSON.text(entry.novelNextURL),
            .int(entry.hasNovelText ? 1 : 0),
            entry.hasArchive.map {
                .int($0 ? 1 : 0)
            } ?? .null,
            CoreJSON.text(entry.sourceURLString),
            entry.htmlByteCount.map(CoreDatabaseValue.int)
                ?? .null,
            CoreJSON.text(entry.htmlHash),
            entry.novelTextByteCount.map(
                CoreDatabaseValue.int) ?? .null,
            CoreJSON.text(entry.novelTextHash)
        ]
        guard existingRow != values else { return }
        let columnList = savedPageColumns
            .joined(separator: ",")
        let placeholders = savedPageColumns
            .map { _ in "?" }.joined(separator: ",")
        let updates = savedPageColumns.dropFirst(3)
            .map { "\($0)=excluded.\($0)" }
            .joined(separator: ",")
        // The conflict key columns (site_id, url,
        // normalized_url) are the row's identity; url
        // is updated with the rest, so it is named
        // here rather than dropped with the key.
        try db.execute(
            "INSERT INTO saved_pages(\(columnList)) "
                + "VALUES(\(placeholders)) "
                + "ON CONFLICT(site_id,normalized_url) "
                + "DO UPDATE SET url=excluded.url,"
                + updates,
            values: values)
    }

    // MARK: Points, health, reminders, periods

    static func readPoints(
        in db: SQLiteConnection
    ) throws -> PointsBackupState? {
        guard let row = try db.query(
            "SELECT balance,activated_at,unlock_price_version "
                + "FROM points_account WHERE id = 1").first,
              let balance = row.first?.int,
              let activatedAt = row.dropFirst().first?.date
        else { return nil }
        let unlocked = try db.query(
            "SELECT unlock_id FROM point_unlocks ORDER BY unlock_id")
            .compactMap { $0.first?.string }
        let awardRows = try db.query(
            "SELECT award_key,points,awarded_at FROM point_awards "
                + "ORDER BY award_key")
        let awarded = awardRows.compactMap { $0.first?.string }
        var awardedAtByKey: [String: Date] = [:]
        var awardedPointsByKey: [String: Int] = [:]
        for row in awardRows where row.count == 3 {
            guard let key = row[0].string else { continue }
            if let points = row[1].int {
                awardedPointsByKey[key] = Int(points)
            }
            if let date = row[2].date {
                awardedAtByKey[key] = date
            }
        }
        let theme = RewardPointsStore.loadThemeSettings()
        return PointsBackupState(
            balance: Int(balance),
            unlockedIDs: unlocked,
            awardedKeys: awarded,
            activatedAt: activatedAt,
            themeMode: theme.themeMode,
            selectedThemeID: theme.selectedThemeID,
            initialFreeThemeID: theme.initialFreeThemeID,
            specialBackgroundID: theme.specialBackgroundID,
            unlockPriceVersion: row.count > 2
                ? row[2].int.map(Int.init) : nil,
            awardedAtByKey: awardedAtByKey,
            awardedPointsByKey: awardedPointsByKey)
    }

    /// Reconciles a one-column key table (point unlocks,
    /// point awards, health awards) by inserting only new
    /// keys and deleting only removed ones. Table and
    /// column names are fixed internal constants, never
    /// caller input.
    private static func writeKeySet(
        table: String, column: String,
        desired: Set<String>,
        in db: SQLiteConnection
    ) throws {
        let existing = Set(try db.query(
            "SELECT \(column) FROM \(table)")
            .compactMap { $0.first?.string })
        for key in existing.subtracting(desired) {
            try db.execute(
                "DELETE FROM \(table) WHERE \(column) = ?",
                values: [.text(key)])
        }
        for key in desired.subtracting(existing) {
            try db.execute(
                "INSERT INTO \(table)(\(column)) VALUES(?)",
                values: [.text(key)])
        }
    }

    static func writePoints(
        _ state: PointsBackupState,
        in db: SQLiteConnection
    ) throws {
        let accountValues: [CoreDatabaseValue] = [
            .int(1),
            .int(Int64(state.balance)),
            .double(state.activatedAt.timeIntervalSince1970),
            state.unlockPriceVersion.map {
                .int(Int64($0))
            } ?? .null
        ]
        let existingAccount = try db.query(
            "SELECT id,balance,activated_at,"
                + "unlock_price_version FROM points_account "
                + "WHERE id = 1").first
        // A stored account row that cannot be read
        // back is not overwritten by a state built
        // without seeing it (its balance included),
        // and neither are the unlocks / awards that
        // state also could not see: the whole points
        // save is left out. The same holds when
        // unlock / award rows exist with no account
        // row to read them through.
        let accountIsUnreadable = existingAccount.map { row in
            !(row.count == 4 && row[1].int != nil
                && row[2].date != nil
                && (row[3] == .null || row[3].int != nil))
        } ?? false
        if accountIsUnreadable { return }
        if existingAccount == nil {
            let orphanCount = try db.query(
                "SELECT (SELECT COUNT(*) FROM point_unlocks) "
                    + "+ (SELECT COUNT(*) FROM point_awards)")
                .first?.first?.int ?? 0
            if orphanCount > 0 { return }
        }
        if existingAccount != accountValues {
            try db.execute(
                """
                INSERT INTO points_account(
                    id,balance,activated_at,unlock_price_version)
                VALUES(1,?,?,?)
                ON CONFLICT(id) DO UPDATE SET
                    balance=excluded.balance,
                    activated_at=excluded.activated_at,
                    unlock_price_version=excluded.unlock_price_version
                """,
                values: Array(accountValues.dropFirst()))
        }
        try writeKeySet(
            table: "point_unlocks", column: "unlock_id",
            desired: Set(state.unlockedIDs), in: db)
        // Award ledger with its settled date / points, so
        // pruning and revoking use exactly what was given.
        let existingAwards = try db.query(
            "SELECT award_key,points,awarded_at FROM point_awards")
        var existingByKey: [String: [CoreDatabaseValue]] = [:]
        for row in existingAwards where row.count == 3 {
            if let key = row[0].string {
                existingByKey[key] = row
            }
        }
        let desiredAwards = Set(state.awardedKeys)
        // Award rows whose settled points / date
        // cannot be read back keep their stored
        // values: absence from the caller's keys is
        // not a revocation it made, and a same-key
        // save must not null the unreadable part.
        let unreadableAwardKeys = Set(
            existingByKey.filter { entry in
                let row = entry.value
                return !(row.count == 3
                    && (row[1] == .null || row[1].int != nil)
                    && (row[2] == .null || row[2].date != nil))
            }.keys)
        for key in existingByKey.keys
        where !desiredAwards.contains(key)
            && !unreadableAwardKeys.contains(key) {
            try db.execute(
                "DELETE FROM point_awards WHERE award_key = ?",
                values: [.text(key)])
        }
        for key in desiredAwards
        where !unreadableAwardKeys.contains(key) {
            let values: [CoreDatabaseValue] = [
                .text(key),
                state.awardedPointsByKey?[key].map {
                    .int(Int64($0))
                } ?? .null,
                state.awardedAtByKey?[key].map {
                    .double($0.timeIntervalSince1970)
                } ?? .null
            ]
            guard existingByKey[key] != values else { continue }
            try db.execute(
                """
                INSERT INTO point_awards(
                    award_key,points,awarded_at)
                VALUES(?,?,?)
                ON CONFLICT(award_key) DO UPDATE SET
                    points=excluded.points,
                    awarded_at=excluded.awarded_at
                """,
                values: values)
        }
    }

    static func readHealthAwards(
        in db: SQLiteConnection
    ) throws -> [String] {
        try db.query(
            "SELECT period_key FROM health_awards ORDER BY period_key")
            .compactMap { $0.first?.string }
    }

    static func writeHealthAwards(
        _ keys: [String],
        in db: SQLiteConnection
    ) throws {
        try writeKeySet(
            table: "health_awards", column: "period_key",
            desired: Set(keys), in: db)
    }

    static func readReminders(
        in db: SQLiteConnection
    ) throws -> [ReminderItem] {
        try db.query(
            "SELECT payload_json FROM reminders ORDER BY sort_order"
        ).compactMap { row in
            row.first?.data.flatMap {
                try? CoreJSON.decode(ReminderItem.self, from: $0)
            }
        }
    }

    static func writeReminders(
        _ reminders: [ReminderItem],
        in db: SQLiteConnection
    ) throws {
        let incoming = Set(reminders.map { $0.id.uuidString })
        var existingByID: [String: [CoreDatabaseValue]] = [:]
        var unreadableIDs: Set<String> = []
        for row in try db.query(
            "SELECT id,sort_order,is_enabled,link_id,payload_json "
                + "FROM reminders") {
            guard let id = row.first?.string else { continue }
            existingByID[id] = row
            if !payloadRowIsReadable(
                row.count > 4 ? row[4] : nil,
                type: ReminderItem.self, rowID: id, id: \.id) {
                unreadableIDs.insert(id)
            }
            // A reminder this save could not read is
            // not a reminder the caller deleted.
            guard !incoming.contains(id),
                  !unreadableIDs.contains(id) else { continue }
            try db.execute(
                "DELETE FROM reminders WHERE id = ?",
                values: [.text(id)])
        }
        for (index, reminder) in reminders.enumerated()
        where !unreadableIDs.contains(
            reminder.id.uuidString) {
            let values: [CoreDatabaseValue] = [
                .text(reminder.id.uuidString),
                .int(Int64(index)),
                CoreJSON.bool(reminder.isEnabled),
                reminder.linkID.map {
                    .text($0.uuidString)
                } ?? .null,
                CoreJSON.payload(reminder)
            ]
            guard existingByID[reminder.id.uuidString] != values
            else { continue }
            try db.execute(
                """
                INSERT INTO reminders(
                    id,sort_order,is_enabled,link_id,payload_json)
                VALUES(?,?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET
                    sort_order=excluded.sort_order,
                    is_enabled=excluded.is_enabled,
                    link_id=excluded.link_id,
                    payload_json=excluded.payload_json
                """,
                values: values)
        }
    }

    static func readDayPeriods(
        in db: SQLiteConnection
    ) throws -> [DayPeriodOverride] {
        try db.query(
            "SELECT payload_json FROM day_periods "
                + "ORDER BY start_day_key"
        ).compactMap { row in
            row.first?.data.flatMap {
                try? CoreJSON.decode(
                    DayPeriodOverride.self, from: $0)
            }
        }
    }

    static func writeDayPeriods(
        _ input: [DayPeriodOverride],
        in db: SQLiteConnection
    ) throws {
        let periods = CoreDataSnapshotNormalizer
            .normalizedDayPeriods(input)
        // Row by row, not delete-all-and-reinsert: a
        // stored period that cannot be read back (or
        // whose columns disagree with its payload) is
        // a user-registered span this save cannot
        // see, so absence from the caller's list is
        // not a deletion it made and a same-ID period
        // does not overwrite it. Readable rows the
        // caller removed or changed are deleted
        // before the inserts, which is also what the
        // no-overlap triggers need for an edit that
        // moves a span onto its own old place. A
        // desired span overlapping a preserved
        // unreadable one is rejected by those
        // triggers and the whole save rolls back,
        // rather than the stored span being removed
        // to make room.
        var readableByID: [String: DayPeriodOverride] = [:]
        var unreadableIDs: Set<String> = []
        for row in try db.query(
            "SELECT id,start_day_key,end_day_key,kind,"
                + "payload_json FROM day_periods") {
            guard let id = row.first?.string else { continue }
            let period = (row.count > 4
                ? row[4].data : nil).flatMap {
                    try? CoreJSON.decode(
                        DayPeriodOverride.self, from: $0)
                }
            if let period,
               period.id.uuidString == id,
               (row.count > 1 ? row[1].string : nil)
                   == period.startDayKey,
               (row.count > 2 ? row[2].string : nil)
                   == period.endDayKey,
               (row.count > 3 ? row[3].string : nil)
                   == period.kind.rawValue {
                readableByID[id] = period
            } else {
                unreadableIDs.insert(id)
            }
        }
        let desiredByID = Dictionary(
            periods.map { ($0.id.uuidString, $0) },
            uniquingKeysWith: { first, _ in first })
        for (id, existing) in readableByID
        where desiredByID[id] != existing {
            try db.execute(
                "DELETE FROM day_periods WHERE id = ?",
                values: [.text(id)])
        }
        for period in periods
        where !unreadableIDs.contains(period.id.uuidString)
            && readableByID[period.id.uuidString] != period {
            try db.execute(
                """
                INSERT INTO day_periods(
                    id,start_day_key,end_day_key,kind,payload_json)
                VALUES(?,?,?,?,?)
                """,
                values: [
                    .text(period.id.uuidString),
                    .text(period.startDayKey),
                    .text(period.endDayKey),
                    .text(period.kind.rawValue),
                    CoreJSON.payload(period)
                ])
        }
    }
}

extension CoreDatabase {
    // Every save below funnels through `transaction` and
    // `openLocked`: with no database and no migratable
    // legacy data, or over an anomaly, they write nothing
    // and create no database file, whether or not the
    // caller checked first. Migrating present legacy data
    // is the one existing exception.
    private static func protected(_ unit: String) -> Bool {
        StartupGuard.isProtected(unit)
    }

    static func loadLinkData() -> CoreLinkData {
        prepareForUse()
        guard databaseExists,
              let data = try? withDatabase({ try readLinkData(in: $0) })
        else { return CoreLinkData() }
        return data
    }

    /// Deleted tag rows only, in display order, for backup
    /// export and for reviving a tag's presentation when
    /// its name is recreated. Reads just those rows instead
    /// of a whole snapshot. Nil when there is no readable
    /// database (not created yet, or an anomaly), so a
    /// caller never records "there were none" for a
    /// database it could not see; an empty array is a read
    /// database with no deleted tags.
    static func loadDeletedTags() -> [CoreTagRecord]? {
        prepareForUse()
        guard databaseExists else { return nil }
        return try? withDatabase {
            try readDeletedTags(in: $0)
        }
    }

    static func saveLinkData(_ data: CoreLinkData) {
        NovelPerformanceCounters
            .recordDatabaseLinkDataSave()
        guard !protected("sites") else { return }
        try? transaction {
            try withDatabase { db in
                let existingTags = try readTags(in: db)
                let existingByName = Dictionary(
                    uniqueKeysWithValues: existingTags.map {
                        ($0.name, $0)
                    })
                // Recreating a deleted tag's name revives the
                // same tag: its colour, hidden state and
                // position come back unless the caller set a
                // colour explicitly. (The caller only ever
                // sees active tags, so it cannot know the
                // deleted tag's presentation values.)
                var categories: [String] = []
                for name in data.categories
                where !categories.contains(name) {
                    categories.append(name)
                }
                var displayOrder = data.displayOrder
                let revived = categories
                    .compactMap { existingByName[$0] }
                    .filter { $0.deletedAt != nil }
                    .sorted { $0.displayOrder < $1.displayOrder }
                for tag in revived {
                    categories.removeAll { $0 == tag.name }
                    let insertAt = categories.filter {
                        (existingByName[$0]?.displayOrder
                            ?? Int.max) < tag.displayOrder
                    }.count
                    categories.insert(
                        tag.name,
                        at: min(insertAt, categories.count))
                    displayOrder.removeAll { $0 == tag.name }
                    if let before = displayOrder.firstIndex(where: {
                        $0 != "すべて" && $0 != "なし"
                            && (existingByName[$0]?.displayOrder
                                ?? Int.max) > tag.displayOrder
                    }) {
                        displayOrder.insert(tag.name, at: before)
                    } else if let none = displayOrder
                        .firstIndex(of: "なし") {
                        displayOrder.insert(tag.name, at: none)
                    } else {
                        displayOrder.append(tag.name)
                    }
                }
                var tags: [CoreTagRecord] = []
                for (index, name) in categories.enumerated() {
                    let old = existingByName[name]
                    let isRevival = old?.deletedAt != nil
                    tags.append(CoreTagRecord(
                        id: old?.id ?? UUID(), name: name,
                        kind: old?.kind ?? .normal,
                        color: data.tagColors[name]
                            ?? (isRevival ? old?.color : nil),
                        displayOrder: index,
                        hiddenFromTagBar:
                            data.hiddenFromTagBarTags.contains(name)
                            || (isRevival
                                && (old?.hiddenFromTagBar ?? false)),
                        includeInAll:
                            !data.excludedFromAllTags.contains(name)
                            && !(isRevival
                                 && !(old?.isIncludedInAll ?? true)),
                        deletedAt: nil))
                }
                // Referenced deleted tags remain rows. Their
                // presentation values are retained for revival,
                // except a category explicitly removed above is
                // marked deleted by writeTags.
                for old in existingTags
                where !categories.contains(old.name) {
                    var copy = old
                    if copy.deletedAt == nil {
                        copy.deletedAt = Date()
                    }
                    tags.append(copy)
                }
                try writeTags(
                    tags, displayOrder: displayOrder, in: db)
                try writeSites(
                    items: data.items,
                    pending: data.deletionPendingItems, in: db)
                try setMeta("seeded", "1", in: db)
            }
        }
    }

    /// Applies check-metadata updates to the named
    /// site rows only, in one transaction: each named
    /// row's payload is read, the named fields are
    /// set, and that row alone is written back. Tag
    /// relations, display order, title / URL columns
    /// and every other site are not read or touched,
    /// so a check result can never clobber a
    /// concurrent edit, and parallel checks finishing
    /// together each keep their own result. A row
    /// that does not exist, or whose payload cannot
    /// be read, is left alone. Returns the IDs whose
    /// stored values actually changed, so the caller
    /// knows whether anything needs redrawing.
    /// `saveLinkData` remains the whole save for
    /// editing, deletion, import and restore.
    @discardableResult
    static func updateSiteCheckMetadata(
        _ updates: [UUID: SiteCheckMetadataUpdate]
    ) -> Set<UUID> {
        guard !updates.isEmpty, !protected("sites")
        else {
            NovelPerformanceCounters
                .recordDatabaseCheckMetadataWrite(
                    changedRows: 0)
            return []
        }
        do {
            let changed = try transaction {
                try withDatabase { db in
                    try applySiteCheckMetadata(
                        updates,
                        pageIncreaseOnlyIfNewer: false,
                        in: db)
                }
            }
            NovelPerformanceCounters
                .recordDatabaseCheckMetadataWrite(
                    changedRows: changed.count)
            return changed
        } catch {
            NovelPerformanceCounters
                .recordDatabaseCheckMetadataWrite(
                    changedRows: 0)
            return []
        }
    }

    /// The same update applied to every named site:
    /// one check result shared by same-URL siblings,
    /// or one broken / not-broken judgement for a
    /// whole sweep with per-site values passed
    /// through the dictionary form above.
    @discardableResult
    static func updateSiteCheckMetadata(
        ids: Set<UUID>,
        _ update: SiteCheckMetadataUpdate
    ) -> Set<UUID> {
        updateSiteCheckMetadata(
            Dictionary(uniqueKeysWithValues:
                ids.map { ($0, update) }))
    }

    /// Stamps the ページ増加日時 on the named
    /// registrations through the same targeted
    /// entrance. A stamp never moves backwards: a
    /// site already stamped at or after `date` keeps
    /// its stored date. Returns the IDs that moved.
    @discardableResult
    static func stampPageIncrease(
        ids: Set<UUID>, at date: Date
    ) -> Set<UUID> {
        guard !ids.isEmpty, !protected("sites")
        else {
            NovelPerformanceCounters
                .recordDatabaseCheckMetadataWrite(
                    changedRows: 0)
            return []
        }
        let updates = Dictionary(
            uniqueKeysWithValues: ids.map {
                ($0, SiteCheckMetadataUpdate(
                    lastPageIncreasedAt: .set(date)))
            })
        do {
            let changed = try transaction {
                try withDatabase { db in
                    try applySiteCheckMetadata(
                        updates,
                        pageIncreaseOnlyIfNewer: true,
                        in: db)
                }
            }
            NovelPerformanceCounters
                .recordDatabaseCheckMetadataWrite(
                    changedRows: changed.count)
            return changed
        } catch {
            NovelPerformanceCounters
                .recordDatabaseCheckMetadataWrite(
                    changedRows: 0)
            return []
        }
    }

    private static func applySiteCheckMetadata(
        _ updates: [UUID: SiteCheckMetadataUpdate],
        pageIncreaseOnlyIfNewer: Bool,
        in db: SQLiteConnection
    ) throws -> Set<UUID> {
        var changed: Set<UUID> = []
        for (id, update) in updates {
            guard let row = try db.query(
                "SELECT payload_json,"
                    + "deletion_pending_at FROM sites "
                    + "WHERE id = ?",
                values: [.text(id.uuidString)]).first,
                  let payload = row.first?.data,
                  var item = decodeSiteItem(
                      payload: payload,
                      deletionPendingAt:
                          row.count > 1 ? row[1].date : nil)
            else { continue }
            let before = item
            if case .set(let value) = update.lastCheckedAt {
                item.lastCheckedAt = value
            }
            if case .set(let value) = update.isLinkBroken {
                item.isLinkBroken = value
            }
            if case .set(let value) =
                update.lastPageIncreasedAt {
                if pageIncreaseOnlyIfNewer {
                    if let value,
                       value > (item.lastPageIncreasedAt
                           ?? .distantPast) {
                        item.lastPageIncreasedAt = value
                    }
                } else {
                    item.lastPageIncreasedAt = value
                }
            }
            guard item != before else { continue }
            // The payload stores deletion-pending as
            // nil; its column is not touched here.
            item.deletionPendingAt = nil
            try db.execute(
                "UPDATE sites SET payload_json = ? "
                    + "WHERE id = ?",
                values: [
                    CoreJSON.payload(item),
                    .text(id.uuidString)
                ])
            changed.insert(id)
        }
        return changed
    }

    static func loadTaskData() -> CoreTaskData {
        prepareForUse()
        guard databaseExists,
              let data = try? withDatabase({ try readTaskData(in: $0) })
        else { return CoreTaskData() }
        return data
    }

    static func saveTaskData(_ data: CoreTaskData) {
        guard !protected("tasks") else { return }
        try? transaction {
            try withDatabase { db in
                try writeTaskData(data, in: db)
            }
        }
    }

    static func loadDayRecords() -> [String: DayRecord] {
        prepareForUse()
        guard databaseExists,
              let records = try? withDatabase({
                  try readDayRecords(in: $0)
              })
        else { return [:] }
        return records
    }

    static func saveDayRecords(_ records: [String: DayRecord]) {
        guard !protected("records") else { return }
        try? transaction {
            try withDatabase { db in
                try writeDayRecords(records, in: db)
            }
        }
    }

    static func loadDoneHistory() -> [DoneHistoryEntry] {
        prepareForUse()
        guard databaseExists,
              let entries = try? withDatabase({
                  try readDoneHistory(in: $0)
              })
        else { return [] }
        return entries
    }

    static func saveDoneHistory(
        _ entries: [DoneHistoryEntry],
        seeded: Bool? = nil
    ) {
        guard !protected("records") else { return }
        try? transaction {
            try withDatabase { db in
                try writeDoneHistory(entries, in: db)
                if let seeded {
                    try setMeta(
                        "done_history_seeded",
                        seeded ? "1" : "0", in: db)
                }
            }
        }
    }

    static var doneHistorySeeded: Bool {
        prepareForUse()
        guard databaseExists,
              let value = try? withDatabase({
                  try metaValue("done_history_seeded", in: $0)
              })
        else { return false }
        return value == "1"
    }

    static func loadNovelData() -> CoreNovelData {
        loadNovelDataIfReadable() ?? CoreNovelData()
    }

    /// Novel data only when the database could actually be
    /// read. Nil (no database yet, or an anomaly) is not
    /// the same as an empty novel store, and callers that
    /// resync memory from the database must not treat it
    /// as empty. This reads only the novel tables; the
    /// previous resync read a whole centre-data snapshot
    /// just to check readability.
    static func loadNovelDataIfReadable() -> CoreNovelData? {
        prepareForUse()
        guard databaseExists else { return nil }
        return try? withDatabase { try readNovel(in: $0) }
    }

    static func saveNovelData(_ data: CoreNovelData) {
        NovelPerformanceCounters
            .recordDatabaseNovelWholeSave()
        guard !protected("novel") else { return }
        try? transaction {
            try withDatabase { db in
                try writeNovel(data, in: db)
            }
        }
    }

    /// Saves one registration's novel data only:
    /// its reading position, episode list and
    /// previous/next chains, reconciled row by row
    /// (`writeNovelSite`). Every other site's rows
    /// are neither read nor written, so a scroll
    /// save or one prefetched episode costs that
    /// site's changed rows, not the whole novel
    /// store. An empty list / chains value means
    /// the site holds none; a nil progress removes
    /// its position. `saveNovelData(_:)` remains the
    /// whole save for restore and snapshot
    /// replacement.
    static func saveNovelData(
        siteID: UUID,
        progress: NovelProgress?,
        episodeList: [String],
        episodeChains: [[String]],
        episodeChainStarts: [String],
        episodeChainEnds: [String]
    ) {
        NovelPerformanceCounters
            .recordDatabaseNovelSiteSave(targets: 1)
        guard !protected("novel") else { return }
        try? transaction {
            try withDatabase { db in
                try writeNovelSite(
                    key: siteID.uuidString,
                    progress: progress,
                    episodeList: episodeList,
                    episodeChains: episodeChains,
                    episodeChainStarts: episodeChainStarts,
                    episodeChainEnds: episodeChainEnds,
                    in: db)
            }
        }
    }

    /// Saves only the named registrations out of a
    /// whole in-memory novel store, in one
    /// transaction: the caller names the sites that
    /// changed and each is reconciled row by row,
    /// while unnamed sites are not read or written.
    /// A named site absent from a dictionary is
    /// stored as holding none of that part, exactly
    /// as the whole save stores it.
    static func saveNovelData(
        _ data: CoreNovelData, siteIDs: Set<UUID>
    ) {
        NovelPerformanceCounters
            .recordDatabaseNovelSiteSave(
                targets: siteIDs.count)
        guard !siteIDs.isEmpty, !protected("novel")
        else { return }
        try? transaction {
            try withDatabase { db in
                for siteID in siteIDs {
                    let key = siteID.uuidString
                    try writeNovelSite(
                        key: key,
                        progress: data.progressByItem[key],
                        episodeList:
                            data.episodeListsByItem[key]
                            ?? [],
                        episodeChains:
                            data.episodeChainsByItem[key]
                            ?? [],
                        episodeChainStarts:
                            data
                            .episodeChainStartsByItem[key]
                            ?? [],
                        episodeChainEnds:
                            data
                            .episodeChainEndsByItem[key]
                            ?? [],
                        in: db)
                }
            }
        }
    }

    static func loadPoints() -> PointsBackupState? {
        prepareForUse()
        guard databaseExists else { return nil }
        return try? withDatabase { try readPoints(in: $0) } ?? nil
    }

    static func savePoints(_ state: PointsBackupState) {
        guard !protected("points") else { return }
        try? transaction {
            try withDatabase { db in
                try writePoints(state, in: db)
            }
        }
    }

    static func loadHealthAwards() -> [String] {
        prepareForUse()
        guard databaseExists,
              let keys = try? withDatabase({
                  try readHealthAwards(in: $0)
              })
        else { return [] }
        return keys
    }

    static func saveHealthAwards(_ keys: [String]) {
        // The awarded-period ledger is points data: while
        // points are protected it stays in the health
        // setting, exactly as the caller already arranges.
        guard !protected("points") else { return }
        try? transaction {
            try withDatabase { db in
                try writeHealthAwards(keys, in: db)
            }
        }
    }

    static func loadReminders() -> [ReminderItem] {
        prepareForUse()
        guard databaseExists,
              let reminders = try? withDatabase({
                  try readReminders(in: $0)
              })
        else { return [] }
        return reminders
    }

    static func saveReminders(_ reminders: [ReminderItem]) {
        try? transaction {
            try withDatabase { db in
                try writeReminders(reminders, in: db)
            }
        }
    }

    static func loadDayPeriods() -> [DayPeriodOverride] {
        prepareForUse()
        guard databaseExists,
              let periods = try? withDatabase({
                  try readDayPeriods(in: $0)
              })
        else { return [] }
        return periods
    }

    static func saveDayPeriods(_ periods: [DayPeriodOverride]) {
        try? transaction {
            try withDatabase { db in
                try writeDayPeriods(periods, in: db)
            }
        }
    }

    static func loadTagDisplayOrder(
        categories: [String]
    ) -> [String] {
        let data = loadLinkData()
        if data.hasData { return data.displayOrder }
        return ["すべて"] + categories + ["なし"]
    }

    static func saveTagDisplayOrder(_ order: [String]) {
        var data = loadLinkData()
        guard data.hasData else { return }
        data.displayOrder = order
        let real = order.filter {
            $0 != "すべて" && $0 != "なし"
        }
        if real != data.categories {
            data.categories = real
        }
        saveLinkData(data)
    }

    static func renameTag(from old: String, to new: String) {
        guard !protected("sites") else { return }
        let trimmed = new.trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard !old.isEmpty, !trimmed.isEmpty, old != trimmed
        else { return }
        try? transaction {
            try withDatabase { db in
                let tags = try readTags(in: db)
                guard let oldTag = tags.first(where: {
                    $0.name == old
                }) else { return }
                // Renaming onto a name whose stored
                // row cannot be read back would merge
                // into (or collide with) a tag the
                // caller cannot see: leave both rows
                // as they are.
                let nameTaken = try db.query(
                    "SELECT id FROM tags WHERE name = ?",
                    values: [.text(trimmed)])
                if !nameTaken.isEmpty,
                   !tags.contains(where: {
                       $0.name == trimmed
                   }) {
                    return
                }
                if tags.contains(where: { $0.name == trimmed }) {
                    // Merge: the old row becomes deleted. Its
                    // site links are not moved here; the link
                    // store rewrites the sites it holds to the
                    // surviving name and saves them, which is
                    // what relinks them. Frozen versions keep
                    // the old name snapshot.
                    try db.execute(
                        "UPDATE tags SET deleted_at = ? WHERE id = ?",
                        values: [
                            .double(Date().timeIntervalSince1970),
                            .text(oldTag.id.uuidString)
                        ])
                } else {
                    try db.execute(
                        "UPDATE tags SET name = ?, deleted_at = NULL "
                            + "WHERE id = ?",
                        values: [
                            .text(trimmed),
                            .text(oldTag.id.uuidString)
                        ])
                }
                let order = try readDisplayOrder(tags: tags, in: db)
                    .map { $0 == old ? trimmed : $0 }
                var uniqueOrder: [String] = []
                for name in order where !uniqueOrder.contains(name) {
                    uniqueOrder.append(name)
                }
                if let data = try? CoreJSON.encode(uniqueOrder),
                   let text = String(data: data, encoding: .utf8) {
                    try setMeta("tag_display_order", text, in: db)
                }
            }
        }
    }

    /// Marks a tag deleted and removes its site links, as
    /// specified: recreating the same name revives the tag
    /// row (kind, colour, hidden state, position) and tasks
    /// under it, but the site links removed here do not
    /// come back.
    static func deleteTag(named name: String) {
        guard !protected("sites") else { return }
        try? transaction {
            try withDatabase { db in
                try db.execute(
                    "UPDATE tags SET deleted_at = ? WHERE name = ?",
                    values: [
                        .double(Date().timeIntervalSince1970),
                        .text(name)
                    ])
                try db.execute(
                    """
                    DELETE FROM site_tags
                    WHERE tag_id IN (
                        SELECT id FROM tags WHERE name = ?
                    )
                    """,
                    values: [.text(name)])
            }
        }
    }

    // MARK: Saved-page catalog

    /// Registered URL of every site (deletion-pending
    /// included), by site ID. Saved pages are shared by
    /// registrations whose registered URL normalises to
    /// the same key, so the archive store resolves a site
    /// ID to its registered URL through here when a caller
    /// did not pass one. Empty when there is no readable
    /// database; callers then fall back to the per-site
    /// layout instead of guessing.
    static func siteRegisteredURLs() -> [UUID: String] {
        prepareForUse()
        guard databaseExists,
              let rows = try? withDatabase({ db in
                  try db.query("SELECT id,url FROM sites")
              })
        else { return [:] }
        var result: [UUID: String] = [:]
        for row in rows where row.count == 2 {
            guard let idText = row[0].string,
                  let id = UUID(uuidString: idText),
                  let url = row[1].string else { continue }
            result[id] = url
        }
        return result
    }

    /// Only the named registrations, decoded from
    /// their payloads. The episode-numbers refresh
    /// reads the changed site (and its same-URL
    /// registrations) this way instead of loading
    /// every site; tags are not filled in, because
    /// counting never looks at them.
    static func loadSites(ids: Set<UUID>) -> [LinkItem] {
        guard !ids.isEmpty else { return [] }
        prepareForUse()
        let placeholders = ids.map { _ in "?" }
            .joined(separator: ",")
        guard databaseExists,
              let rows = try? withDatabase({ db in
                  try db.query(
                      "SELECT payload_json,"
                          + "deletion_pending_at FROM sites "
                          + "WHERE id IN (\(placeholders))",
                      values: ids.map {
                          .text($0.uuidString)
                      })
              })
        else { return [] }
        var result: [LinkItem] = []
        for row in rows {
            guard let payload = row.first?.data,
                  let item = decodeSiteItem(
                      payload: payload,
                      deletionPendingAt:
                          row.count > 1 ? row[1].date : nil)
            else { continue }
            result.append(item)
        }
        return result
    }

    /// Every registration sharing one normalised
    /// registered-URL key, deletion-pending included,
    /// in list order (visible registrations first, in
    /// their stored order, then deletion-pending
    /// ones), read through the
    /// `sites_normalized_url_key` index instead of
    /// normalising every registered URL.
    private static func sameURLSiteIDs(
        key: String, in db: SQLiteConnection
    ) throws -> [UUID] {
        try db.query(
            "SELECT id FROM sites "
                + "WHERE normalized_url_key = ? "
                + "ORDER BY deletion_pending_at IS NOT NULL,"
                + "sort_order",
            values: [.text(key)]
        ).compactMap {
            $0.first?.string.flatMap(UUID.init(uuidString:))
        }
    }

    /// Same-URL siblings of one registration,
    /// itself included: the registrations whose
    /// registered URL normalises to the same key
    /// (the existing normalisation, the same
    /// judgement saved-page sharing uses), found by
    /// index. A registration whose URL is not a URL
    /// has no siblings and returns just itself, as
    /// the in-memory grouping judges it; an unknown
    /// ID, or no readable database, returns empty.
    static func sameURLSiteIDs(
        forSiteID id: UUID
    ) -> [UUID] {
        prepareForUse()
        guard databaseExists,
              let result = try? withDatabase({ db
                  -> [UUID] in
                  guard let row = try db.query(
                      "SELECT url,normalized_url_key "
                          + "FROM sites WHERE id = ?",
                      values: [.text(id.uuidString)]
                  ).first else { return [] }
                  // The stored key; computed from the
                  // URL only for a row that somehow has
                  // none yet, so the judgement is the
                  // same either way.
                  let key = (row.count > 1
                      ? row[1].string : nil)
                      ?? row.first?.string.flatMap {
                          CoreDatabaseSchema
                              .normalizedRegisteredURLKey(
                                  for: $0)
                      }
                  guard let key else { return [id] }
                  let siblings = try sameURLSiteIDs(
                      key: key, in: db)
                  return siblings.isEmpty ? [id] : siblings
              })
        else { return [] }
        return result
    }

    /// Same-URL siblings of a registered URL that
    /// may not be registered yet, by index. Empty
    /// when the string is not a URL, nothing shares
    /// its key, or there is no readable database.
    static func sameURLSiteIDs(
        forRegisteredURL urlString: String
    ) -> [UUID] {
        guard let key = CoreDatabaseSchema
            .normalizedRegisteredURLKey(for: urlString)
        else { return [] }
        prepareForUse()
        guard databaseExists,
              let result = try? withDatabase({ db in
                  try sameURLSiteIDs(key: key, in: db)
              })
        else { return [] }
        return result
    }

    /// Same-URL siblings for already-normalised
    /// registered-URL keys, by index.
    static func sameURLSiteIDs(
        forNormalizedKeys keys: Set<String>
    ) -> Set<UUID> {
        guard !keys.isEmpty else { return [] }
        prepareForUse()
        guard databaseExists,
              let result = try? withDatabase({ db in
                  var ids: Set<UUID> = []
                  for key in keys {
                      ids.formUnion(try sameURLSiteIDs(
                          key: key, in: db))
                  }
                  return ids
              })
        else { return [] }
        return result
    }

    /// Row counts of the centre-data tables, for the
    /// storage breakdown screen. Read-only: tables that do
    /// not exist yet (before migration) are simply absent,
    /// and nothing is created or written here.
    static func tableRowCounts() -> [(table: String, count: Int)] {
        let tables = [
            "sites", "tags", "site_tags",
            "task_definitions", "task_definition_versions",
            "task_occurrences", "task_templates",
            "day_records", "done_history",
            "novel_progress", "novel_episodes",
            "novel_episode_chains", "novel_episode_numbers",
            "novel_contents_records",
            "saved_pages",
            "points_account", "point_unlocks",
            "point_awards", "health_awards",
            "reminders", "day_periods", "meta"
        ]
        prepareForUse()
        guard databaseExists,
              let counts = try? withDatabase({ db in
                  let existing = Set(try db.query(
                      "SELECT name FROM sqlite_master "
                          + "WHERE type = 'table'")
                      .compactMap { $0.first?.string })
                  return try tables.compactMap {
                      table -> (String, Int)? in
                      guard existing.contains(table) else {
                          return nil
                      }
                      let rows = try db.query(
                          "SELECT COUNT(*) FROM \(table)")
                      return (table, Int(rows.first?.first?.int ?? 0))
                  }
              })
        else { return [] }
        return counts.map { (table: $0.0, count: $0.1) }
    }

    static func savedPageCatalog(
        siteID: UUID? = nil
    ) -> [SavedPageCatalogEntry] {
        prepareForUse()
        guard databaseExists,
              let entries = try? withDatabase({
                  try readSavedPages(in: $0, siteID: siteID)
              })
        else { return [] }
        return entries
    }

    // MARK: Novel episode numbers

    /// Every registration's held episode numbers, by
    /// site ID string. Empty when there is no readable
    /// database or the table does not exist yet (a
    /// database from before the numbers were held);
    /// the list then shows no numbers until a save or
    /// a read writes them.
    static func loadNovelEpisodeNumbers()
        -> [String: NovelEpisodeNumbersRecord]
    {
        prepareForUse()
        guard databaseExists,
              let rows = try? withDatabase({ db in
                  let tables = try db.query(
                      "SELECT name FROM sqlite_master "
                          + "WHERE type = 'table' AND name = "
                          + "'novel_episode_numbers'")
                  guard !tables.isEmpty else {
                      return [[CoreDatabaseValue]]()
                  }
                  return try db.query(
                      "SELECT site_id,current_episode,"
                          + "total_episodes,"
                          + "furthest_saved_episode,"
                          + "difference,progress_text "
                          + "FROM novel_episode_numbers")
              })
        else { return [:] }
        var result: [String: NovelEpisodeNumbersRecord] = [:]
        for row in rows where row.count == 6 {
            guard let key = row[0].string else { continue }
            result[key] = NovelEpisodeNumbersRecord(
                currentEpisode: row[1].int.map(Int.init),
                totalEpisodes: row[2].int.map(Int.init),
                furthestSavedEpisode:
                    row[3].int.map(Int.init),
                difference: Int(row[4].int ?? 0),
                progressText: row[5].string)
        }
        return result
    }

    /// Writes one registration's episode numbers, or
    /// removes its row when `record` is nil (nothing
    /// to show). One row per registration: same-URL
    /// registrations share saved pages but their
    /// current episode differs.
    static func saveNovelEpisodeNumbers(
        siteID: UUID,
        record: NovelEpisodeNumbersRecord?
    ) {
        NovelPerformanceCounters
            .recordDatabaseEpisodeNumberSave()
        guard !protected("novel"),
              databaseExists || legacyDataExists
        else { return }
        try? transaction {
            try withDatabase { db in
                let tables = try db.query(
                    "SELECT name FROM sqlite_master "
                        + "WHERE type = 'table' AND name = "
                        + "'novel_episode_numbers'")
                guard !tables.isEmpty else { return }
                guard let record else {
                    try db.execute(
                        "DELETE FROM novel_episode_numbers "
                            + "WHERE site_id = ?",
                        values: [.text(siteID.uuidString)])
                    return
                }
                try db.execute(
                    """
                    INSERT INTO novel_episode_numbers(
                        site_id,current_episode,total_episodes,
                        furthest_saved_episode,difference,
                        progress_text)
                    VALUES(?,?,?,?,?,?)
                    ON CONFLICT(site_id) DO UPDATE SET
                        current_episode=
                            excluded.current_episode,
                        total_episodes=
                            excluded.total_episodes,
                        furthest_saved_episode=
                            excluded.furthest_saved_episode,
                        difference=excluded.difference,
                        progress_text=excluded.progress_text
                    """,
                    values: [
                        .text(siteID.uuidString),
                        record.currentEpisode.map {
                            .int(Int64($0))
                        } ?? .null,
                        record.totalEpisodes.map {
                            .int(Int64($0))
                        } ?? .null,
                        record.furthestSavedEpisode.map {
                            .int(Int64($0))
                        } ?? .null,
                        .int(Int64(record.difference)),
                        CoreJSON.text(record.progressText)
                    ])
            }
        }
    }

    /// Drops every held episode number. A restore does
    /// this before its saved pages are placed, so no
    /// number from before the restore can stand for
    /// the restored state; placing the pages (or the
    /// next save / read) writes fresh numbers.
    static func clearNovelEpisodeNumbers() {
        guard !protected("novel"),
              databaseExists || legacyDataExists
        else { return }
        try? transaction {
            try withDatabase { db in
                let tables = try db.query(
                    "SELECT name FROM sqlite_master "
                        + "WHERE type = 'table' AND name = "
                        + "'novel_episode_numbers'")
                guard !tables.isEmpty else { return }
                try db.execute(
                    "DELETE FROM novel_episode_numbers")
            }
        }
    }


    // MARK: Novel contents records

    private static func novelContentsRecordsTableExists(
        in db: SQLiteConnection
    ) throws -> Bool {
        let tables = try db.query(
            "SELECT name FROM sqlite_master "
                + "WHERE type = 'table' AND name = "
                + "'novel_contents_records'")
        return !tables.isEmpty
    }

    /// Merges records into one registration's rows.
    /// A field the new record does not carry keeps
    /// the recorded one: an episode page after a
    /// chapter's first page carries no heading, and
    /// that must not erase the heading a contents
    /// page (or the chapter's first page) recorded.
    /// A field it does carry replaces the old one,
    /// so a renamed chapter or episode title follows
    /// at the next save of a page naming it.
    private static func mergeNovelContentsRecords(
        siteID: UUID,
        records: [NovelContentsRecord],
        in db: SQLiteConnection
    ) throws {
        guard try novelContentsRecordsTableExists(in: db)
        else { return }
        let exists = try db.query(
            "SELECT 1 FROM sites WHERE id = ?",
            values: [.text(siteID.uuidString)])
        guard !exists.isEmpty else { return }
        // Stored records for this site whose URL
        // cannot be read back keep their row: a
        // merge built without seeing them does not
        // overwrite them.
        let unreadableKeys = Set(try db.query(
            "SELECT normalized_url FROM "
                + "novel_contents_records "
                + "WHERE site_id = ? "
                + "AND typeof(url) <> 'text'",
            values: [.text(siteID.uuidString)])
            .compactMap { $0.first?.string })
        for record in records
        where !unreadableKeys.contains(record.normalizedURL) {
            guard !record.normalizedURL.isEmpty,
                  record.title != nil
                    || record.chapterHeading != nil
            else { continue }
            try db.execute(
                """
                INSERT INTO novel_contents_records(
                    site_id,normalized_url,url,title,
                    chapter_heading,contents_index,
                    contents_order)
                VALUES(?,?,?,?,?,?,?)
                ON CONFLICT(site_id,normalized_url)
                DO UPDATE SET
                    url=excluded.url,
                    title=COALESCE(
                        excluded.title, title),
                    chapter_heading=COALESCE(
                        excluded.chapter_heading,
                        chapter_heading),
                    contents_index=COALESCE(
                        excluded.contents_index,
                        contents_index),
                    contents_order=CASE
                        WHEN excluded.contents_index
                            IS NOT NULL
                        THEN excluded.contents_order
                        ELSE contents_order END
                """,
                values: [
                    .text(siteID.uuidString),
                    .text(record.normalizedURL),
                    .text(record.urlString),
                    CoreJSON.text(record.title),
                    CoreJSON.text(record.chapterHeading),
                    record.contentsIndex.map {
                        .int(Int64($0))
                    } ?? .null,
                    record.contentsOrder.map {
                        .int(Int64($0))
                    } ?? .null
                ])
        }
    }

    /// Records written at save / extraction time,
    /// merged into the database in one transaction.
    /// A contents page naming a thousand episodes
    /// writes its thousand rows here, once, instead
    /// of the contents reading the page again.
    static func mergeNovelContentsRecords(
        siteID: UUID,
        records: [NovelContentsRecord]
    ) {
        NovelPerformanceCounters
            .recordDatabaseContentsRecordWrite(
                records: records.count)
        guard !records.isEmpty, !protected("novel"),
              databaseExists || legacyDataExists
        else { return }
        try? transaction {
            try withDatabase { db in
                try mergeNovelContentsRecords(
                    siteID: siteID, records: records,
                    in: db)
            }
        }
    }

    /// One registration's contents records. Empty
    /// when there is no readable database or the
    /// table does not exist yet; the contents then
    /// shows episode numbers alone until a save or
    /// extraction records titles and headings.
    static func loadNovelContentsRecords(
        siteID: UUID
    ) -> [NovelContentsRecord] {
        loadNovelContentsRecords(siteIDs: [siteID])
    }

    static func loadNovelContentsRecords(
        siteIDs: [UUID]
    ) -> [NovelContentsRecord] {
        guard !siteIDs.isEmpty else { return [] }
        prepareForUse()
        guard databaseExists,
              let rows = try? withDatabase({ db in
                  guard try novelContentsRecordsTableExists(
                      in: db)
                  else { return [[CoreDatabaseValue]]() }
                  let placeholders = siteIDs
                      .map { _ in "?" }
                      .joined(separator: ",")
                  return try db.query(
                      "SELECT normalized_url,url,title,"
                          + "chapter_heading,contents_index,"
                          + "contents_order "
                          + "FROM novel_contents_records "
                          + "WHERE site_id IN (\(placeholders))",
                      values: siteIDs.map {
                          .text($0.uuidString)
                      })
              })
        else { return [] }
        return rows.compactMap { row in
            guard row.count == 6,
                  let normalized = row[0].string,
                  let url = row[1].string
            else { return nil }
            return NovelContentsRecord(
                urlString: url,
                normalizedURL: normalized,
                title: row[2].string,
                chapterHeading: row[3].string,
                contentsIndex: row[4].int.map(Int.init),
                contentsOrder: row[5].int.map(Int.init))
        }
    }

    /// Every registration's contents records, by
    /// site ID string, for a backup.
    static func loadAllNovelContentsRecords()
        -> [String: [NovelContentsRecord]]
    {
        prepareForUse()
        guard databaseExists,
              let rows = try? withDatabase({ db in
                  guard try novelContentsRecordsTableExists(
                      in: db)
                  else { return [[CoreDatabaseValue]]() }
                  return try db.query(
                      "SELECT site_id,normalized_url,url,"
                          + "title,chapter_heading,"
                          + "contents_index,contents_order "
                          + "FROM novel_contents_records "
                          + "ORDER BY site_id,contents_index,"
                          + "contents_order,normalized_url")
              })
        else { return [:] }
        var result: [String: [NovelContentsRecord]] = [:]
        for row in rows where row.count == 7 {
            guard let key = row[0].string,
                  let normalized = row[1].string,
                  let url = row[2].string
            else { continue }
            result[key, default: []].append(
                NovelContentsRecord(
                    urlString: url,
                    normalizedURL: normalized,
                    title: row[3].string,
                    chapterHeading: row[4].string,
                    contentsIndex: row[5].int.map(Int.init),
                    contentsOrder: row[6].int.map(Int.init)))
        }
        return result
    }

    /// Drops contents records: every registration's
    /// when `siteID` is nil (a replace restore
    /// carrying its own records), else one
    /// registration's (an add restore overwriting
    /// that site's records with the file's).
    static func clearNovelContentsRecords(
        siteID: UUID? = nil
    ) {
        guard !protected("novel"),
              databaseExists || legacyDataExists
        else { return }
        try? transaction {
            try withDatabase { db in
                guard try novelContentsRecordsTableExists(
                    in: db)
                else { return }
                if let siteID {
                    try db.execute(
                        "DELETE FROM novel_contents_records "
                            + "WHERE site_id = ?",
                        values: [.text(siteID.uuidString)])
                } else {
                    try db.execute(
                        "DELETE FROM novel_contents_records")
                }
            }
        }
    }

    /// Copies one registration's contents records to
    /// another (duplication, like the position and
    /// the chains).
    static func copyNovelContentsRecords(
        from sourceID: UUID, to targetID: UUID
    ) {
        let records = loadNovelContentsRecords(
            siteID: sourceID)
        guard !records.isEmpty else { return }
        mergeNovelContentsRecords(
            siteID: targetID, records: records)
    }

    @discardableResult
    static func upsertSavedPageCatalog(
        _ entry: SavedPageCatalogEntry
    ) -> Bool {
        guard !protected("sites") else {
            NovelPerformanceCounters
                .recordDatabaseCatalogWrite(
                    succeeded: false)
            return false
        }
        // One normalisation, in one place: the stored key
        // is always recomputed from the page URL, so a row
        // written before the normalisation rules settled
        // (trailing slash kept, default port dropped, ...)
        // is replaced by the current form on its next save
        // instead of living beside it as a second row.
        var entry = entry
        if let pageURL = URL(string: entry.urlString) {
            entry.normalizedURL = PageArchiveStore
                .normalizedPageKey(pageURL)
        }
        do {
            try transaction {
            try withDatabase { db in
                // A page can be saved for a site that is still
                // deletion-pending; the row exists either way.
                // Unknown sites are left as orphan files for
                // cleanup rather than creating a site.
                let exists = try db.query(
                    "SELECT 1 FROM sites WHERE id = ?",
                    values: [.text(entry.siteID.uuidString)])
                guard !exists.isEmpty else { return }
                // Drop a same-page row stored under an older
                // normalisation, so the catalogue never holds
                // the page twice.
                let (expressions, _) =
                    try savedPageColumnExpressions(in: db)
                let sameSite = try db.query(
                    "SELECT \(expressions) FROM saved_pages "
                        + "WHERE site_id = ?",
                    values: [.text(entry.siteID.uuidString)])
                for row in sameSite where row.count > 2 {
                    // Only a catalogue row that can be
                    // read back is dropped as the same
                    // page under an older normalisation;
                    // an unreadable row stays.
                    guard savedPageEntry(from: row) != nil,
                          let storedKey = row[2].string,
                          storedKey != entry.normalizedURL,
                          let storedURL = row[1].string,
                          URL(string: storedURL).map(
                            PageArchiveStore.normalizedPageKey)
                            == entry.normalizedURL
                    else { continue }
                    try db.execute(
                        "DELETE FROM saved_pages "
                            + "WHERE site_id = ? "
                            + "AND normalized_url = ?",
                        values: [
                            .text(entry.siteID.uuidString),
                            .text(storedKey)
                        ])
                }
                try upsertSavedPage(entry, in: db)
                // The same save records the episode
                // title / chapter heading the page
                // carried, so the contents reads the
                // database alone. A page carrying
                // neither leaves any record standing.
                if entry.novelTitle != nil
                    || entry.novelChapterHeading != nil {
                    try mergeNovelContentsRecords(
                        siteID: entry.siteID,
                        records: [NovelContentsRecord(
                            urlString: entry.urlString,
                            normalizedURL:
                                entry.normalizedURL,
                            title: entry.novelTitle,
                            chapterHeading:
                                entry.novelChapterHeading)],
                        in: db)
                }
            }
            }
            NovelPerformanceCounters
                .recordDatabaseCatalogWrite(
                    succeeded: true)
            return true
        } catch {
            NovelPerformanceCounters
                .recordDatabaseCatalogWrite(
                    succeeded: false)
            return false
        }
    }

    static func replaceSavedPageCatalog(
        siteID: UUID,
        entries: [SavedPageCatalogEntry]
    ) {
        guard !protected("sites") else { return }
        try? transaction {
            try withDatabase { db in
                try db.execute(
                    "DELETE FROM saved_pages WHERE site_id = ?",
                    values: [.text(siteID.uuidString)])
                let exists = try db.query(
                    "SELECT 1 FROM sites WHERE id = ?",
                    values: [.text(siteID.uuidString)])
                guard !exists.isEmpty else { return }
                for entry in entries where entry.siteID == siteID {
                    try upsertSavedPage(entry, in: db)
                }
            }
        }
    }

    @discardableResult
    static func removeSavedPageCatalog(siteID: UUID) -> Bool {
        guard !protected("sites") else { return false }
        do {
            try transaction {
            try withDatabase { db in
                try db.execute(
                    "DELETE FROM saved_pages WHERE site_id = ?",
                    values: [.text(siteID.uuidString)])
            }
            }
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    static func removeSavedPageCatalog(
        siteID: UUID, normalizedURLs: [String]
    ) -> Bool {
        guard !protected("sites") else { return false }
        let keys = Set(normalizedURLs)
        do {
            try transaction {
            try withDatabase { db in
                // Match on the stored key, and also on the
                // page URL re-normalised with the current
                // rules, so a row written under an older
                // normalisation is removed with its page
                // instead of surviving as a catalogue-only
                // orphan.
                let rows = try db.query(
                    "SELECT normalized_url,url FROM saved_pages "
                        + "WHERE site_id = ?",
                    values: [.text(siteID.uuidString)])
                for row in rows where row.count == 2 {
                    guard let storedKey = row[0].string else {
                        continue
                    }
                    let currentKey = row[1].string
                        .flatMap { URL(string: $0) }
                        .map(PageArchiveStore.normalizedPageKey)
                    guard keys.contains(storedKey)
                        || currentKey.map(keys.contains) == true
                    else { continue }
                    try db.execute(
                        "DELETE FROM saved_pages "
                            + "WHERE site_id = ? "
                            + "AND normalized_url = ?",
                        values: [
                            .text(siteID.uuidString),
                            .text(storedKey)
                        ])
                }
            }
            }
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    static func removeSavedPageCatalog(
        except keptSiteIDs: Set<UUID>
    ) -> Bool {
        guard !protected("sites") else { return false }
        do {
            try transaction {
            try withDatabase { db in
                let entries = try readSavedPages(in: db)
                for entry in entries
                where !keptSiteIDs.contains(entry.siteID) {
                    try db.execute(
                        "DELETE FROM saved_pages "
                            + "WHERE site_id = ? AND normalized_url = ?",
                        values: [
                            .text(entry.siteID.uuidString),
                            .text(entry.normalizedURL)
                        ])
                }
            }
            }
            return true
        } catch {
            return false
        }
    }

    // MARK: Cleanup and deletion-pending sites

    /// Explicit removal of named versions, for a replace
    /// import dropping versions the backup does not carry.
    /// Ordinary task saves already drop versions nothing
    /// references; this still refuses any version an
    /// occurrence references, judged by the raw
    /// `version_id` column so an unreadable occurrence row
    /// keeps its version.
    static func deleteUnusedTaskVersions(ids: Set<UUID>) {
        guard !ids.isEmpty, !protected("tasks") else { return }
        try? transaction {
            try withDatabase { db in
                for id in ids {
                    try db.execute(
                        """
                        DELETE FROM task_definition_versions
                        WHERE id = ? AND NOT EXISTS (
                            SELECT 1 FROM task_occurrences
                            WHERE version_id = ?
                        )
                        """,
                        values: [
                            .text(id.uuidString),
                            .text(id.uuidString)
                        ])
                }
            }
        }
    }

    /// Explicitly removes site rows (with their tag links,
    /// saved-page catalog rows and novel position / episode
    /// list). Ordinary site saves preserve deletion-pending
    /// sites they do not mention; this is how a pending
    /// deletion is finalised.
    static func deleteSites(ids: Set<UUID>) {
        guard !ids.isEmpty, !protected("sites"),
              !protected("novel") else { return }
        try? transaction {
            try withDatabase { db in
                for id in ids {
                    try db.execute(
                        "DELETE FROM novel_progress "
                            + "WHERE site_id = ?",
                        values: [.text(id.uuidString)])
                    try db.execute(
                        "DELETE FROM novel_episodes "
                            + "WHERE site_id = ?",
                        values: [.text(id.uuidString)])
                    try db.execute(
                        "DELETE FROM novel_episode_chains "
                            + "WHERE site_id = ?",
                        values: [.text(id.uuidString)])
                    try db.execute(
                        "DELETE FROM novel_episode_numbers "
                            + "WHERE site_id = ?",
                        values: [.text(id.uuidString)])
                    try db.execute(
                        "DELETE FROM novel_contents_records "
                            + "WHERE site_id = ?",
                        values: [.text(id.uuidString)])
                    try db.execute(
                        "DELETE FROM sites WHERE id = ?",
                        values: [.text(id.uuidString)])
                }
            }
        }
    }

    /// Explicitly removes deleted definitions and their
    /// occurrences, for a replace import. Frozen versions
    /// those occurrences were the last to reference go with
    /// them, in the same transaction; the raw `version_id`
    /// column decides, so an unreadable occurrence row
    /// keeps its version. Active definitions are never
    /// removed here.
    static func deleteDeletedTaskDefinitions(ids: Set<UUID>) {
        guard !ids.isEmpty, !protected("tasks") else { return }
        try? transaction {
            try withDatabase { db in
                for id in ids {
                    try db.execute(
                        """
                        DELETE FROM task_occurrences
                        WHERE definition_id = ? AND EXISTS (
                            SELECT 1 FROM task_definitions
                            WHERE id = ? AND deleted_at IS NOT NULL
                        )
                        """,
                        values: [
                            .text(id.uuidString),
                            .text(id.uuidString)
                        ])
                    try db.execute(
                        "DELETE FROM task_definitions "
                            + "WHERE id = ? "
                            + "AND deleted_at IS NOT NULL",
                        values: [.text(id.uuidString)])
                }
                try db.execute(
                    """
                    DELETE FROM task_definition_versions
                    WHERE NOT EXISTS (
                        SELECT 1 FROM task_occurrences
                        WHERE version_id
                            = task_definition_versions.id
                    )
                    """)
            }
        }
    }

    /// Finalises deletion-pending sites whose undo moment has
    /// passed. This is the one place that removes the site row,
    /// novel position / episode list, catalog rows and saved
    /// page files together. It also runs after an app restart,
    /// so a pending deletion is never forgotten.
    ///
    /// While any unit is protected by the startup check,
    /// nothing runs at all: no site or novel rows, no
    /// catalog rows, no saved-page files, and no in-memory
    /// novel state are discarded, however long ago the undo
    /// moment passed. The pending sites stay pending and
    /// are finalised after the user resolves the problem.
    /// The database deletions commit first; files and
    /// in-memory state are removed only after that commit
    /// has succeeded, so a failed transaction leaves every
    /// copy in place for the next attempt.
    @discardableResult
    static func finalizeExpiredSiteDeletions(
        now: Date = Date()
    ) -> [UUID] {
        // Inside an outer transaction the commit has not
        // happened yet, so finalising here could delete
        // files for a deletion that later rolls back. Leave
        // the sites pending for a call outside it.
        guard StartupGuard.protectedUnits.isEmpty,
              transactionDepth == 0 else {
            return []
        }
        let data = loadLinkData()
        let expired = data.deletionPendingItems.filter {
            ($0.deletionPendingAt ?? .distantFuture) <= now
        }
        guard !expired.isEmpty else { return [] }
        let expiredIDs = expired.map(\.id)
        do {
            try transaction {
                try withDatabase { db in
                    for id in expiredIDs {
                        try db.execute(
                            "DELETE FROM novel_progress "
                                + "WHERE site_id = ?",
                            values: [.text(id.uuidString)])
                        try db.execute(
                            "DELETE FROM novel_episodes "
                                + "WHERE site_id = ?",
                            values: [.text(id.uuidString)])
                        try db.execute(
                            "DELETE FROM novel_episode_chains "
                                + "WHERE site_id = ?",
                            values: [.text(id.uuidString)])
                        try db.execute(
                            "DELETE FROM novel_episode_numbers "
                                + "WHERE site_id = ?",
                            values: [.text(id.uuidString)])
                        try db.execute(
                            "DELETE FROM novel_contents_records "
                                + "WHERE site_id = ?",
                            values: [.text(id.uuidString)])
                        try db.execute(
                            "DELETE FROM saved_pages "
                                + "WHERE site_id = ?",
                            values: [.text(id.uuidString)])
                        // Site-tag links cascade with the
                        // site row.
                        try db.execute(
                            "DELETE FROM sites WHERE id = ?",
                            values: [.text(id.uuidString)])
                    }
                }
                if let transactionFailure {
                    throw transactionFailure
                }
            }
        } catch {
            return []
        }
        // Committed. Only now remove the files and the
        // in-memory novel state.
        for id in expiredIDs {
            PageArchiveStore.removeFilesOnly(itemID: id)
        }
        NovelStore.forgetDeletedSites(Set(expiredIDs))
        SavedPagePendingStore.removeForSites(Set(expiredIDs))
        NovelExtractionQueueStore.removeForSites(
            Set(expiredIDs))
        return expiredIDs
    }

    /// Site references for cleanup, judged from the
    /// raw columns so a site row whose payload cannot
    /// be decoded still references its saved pages:
    /// its ID, its stored normalised registered-URL
    /// key, and the key of its URL column (or of the
    /// payload's URL when the column cannot be read).
    /// Nil when the database cannot be read at all,
    /// or a site ID cannot be read as an ID: cleanup
    /// then lists no saved pages rather than treating
    /// every group as unreferenced.
    /// `hasUnknownRegisteredURLKey` is a site whose
    /// key cannot be judged from any of those: a
    /// shared saved-page group might be its, so
    /// shared groups are not listed, while per-site
    /// groups are still judged by ID.
    struct CleanupSiteReferences {
        var ids: Set<UUID> = []
        var keys: Set<String> = []
        var unreadableIDs: Set<UUID> = []
        var unreadableKeys: Set<String> = []
        var hasUnknownRegisteredURLKey = false
        /// Raw title column, so a site whose payload
        /// cannot be read still shows its name where
        /// only the name is needed.
        var titles: [UUID: String] = [:]
    }

    static func cleanupSiteReferences()
        -> CleanupSiteReferences?
    {
        prepareForUse()
        guard databaseExists,
              let rows = try? withDatabase({ db in
                  try db.query(
                      "SELECT id,url,normalized_url_key,"
                          + "payload_json,"
                          + "deletion_pending_at,title "
                          + "FROM sites")
              })
        else { return nil }
        var references = CleanupSiteReferences()
        for row in rows {
            guard row.count == 6,
                  let idText = row[0].string,
                  let id = UUID(uuidString: idText)
            else { return nil }
            references.ids.insert(id)
            if let title = row[5].string {
                references.titles[id] = title
            }
            let item = row[3].data.flatMap {
                decodeSiteItem(
                    payload: $0,
                    deletionPendingAt: row[4].date)
            }
            let readable = item?.id == id
            if !readable {
                references.unreadableIDs.insert(id)
            }
            var keys: Set<String> = []
            if let storedKey = row[2].string,
               !storedKey.isEmpty {
                keys.insert(storedKey)
            }
            for urlString in [row[1].string, item?.urlString]
                .compactMap({ $0 }) {
                if let key = CoreDatabaseSchema
                    .normalizedRegisteredURLKey(for: urlString) {
                    keys.insert(key)
                }
            }
            if keys.isEmpty {
                references.hasUnknownRegisteredURLKey = true
            }
            references.keys.formUnion(keys)
            if !readable {
                references.unreadableKeys.formUnion(keys)
            }
        }
        return references
    }

    /// Photo references for cleanup. A nil set means
    /// the references cannot be judged completely --
    /// the database cannot be read, or a stored row
    /// that might name a photo cannot be read even
    /// for that field -- so cleanup lists no photo
    /// of that kind rather than treating a possibly
    /// referenced file as unreferenced. Task photos
    /// are named inside the payload JSON, so they
    /// are read from the raw JSON field alone: a
    /// definition whose other fields cannot be
    /// decoded still references the photo it names.
    /// Daily photos use the `photo_file_name`
    /// column, which needs no decoding at all.
    struct CleanupPhotoReferences {
        var task: Set<String>?
        var daily: Set<String>?
    }

    static func cleanupPhotoReferences()
        -> CleanupPhotoReferences
    {
        prepareForUse()
        guard databaseExists,
              let result = try? withDatabase({ db
                  -> CleanupPhotoReferences in
                  var references = CleanupPhotoReferences(
                      task: [], daily: [])
                  func photoName(
                      in object: [String: Any],
                      key: String
                  ) -> String?? {
                      // Outer nil: the field is present
                      // but cannot be read as a name or
                      // as no photo. Inner nil: no photo.
                      guard let value = object[key] else {
                          return .some(nil)
                      }
                      if value is NSNull { return .some(nil) }
                      guard let name = value as? String
                      else { return nil }
                      let trimmed = name.trimmingCharacters(
                          in: .whitespacesAndNewlines)
                      return .some(
                          trimmed.isEmpty ? nil : trimmed)
                  }
                  func payloadObject(
                      _ row: [CoreDatabaseValue]
                  ) -> [String: Any]? {
                      guard let data = row.first?.data,
                            let object = try? JSONSerialization
                                .jsonObject(with: data),
                            let dictionary =
                                object as? [String: Any]
                      else { return nil }
                      return dictionary
                  }
                  for table in [
                      "task_definitions", "task_templates"
                  ] {
                      for row in try db.query(
                          "SELECT payload_json FROM \(table)") {
                          guard let object = payloadObject(row),
                                let name = photoName(
                                    in: object,
                                    key: "photoFileName")
                          else {
                              references.task = nil
                              continue
                          }
                          if let name {
                              references.task?.insert(name)
                          }
                      }
                  }
                  for row in try db.query(
                      "SELECT payload_json FROM "
                          + "task_definition_versions") {
                      guard let object = payloadObject(row),
                            let definition =
                                object["definition"]
                                    as? [String: Any],
                            let name = photoName(
                                in: definition,
                                key: "photoFileName")
                      else {
                          references.task = nil
                          continue
                      }
                      if let name {
                          references.task?.insert(name)
                      }
                  }
                  for row in try db.query(
                      "SELECT payload_json FROM "
                          + "task_occurrences") {
                      guard let object = payloadObject(row)
                      else {
                          references.task = nil
                          continue
                      }
                      // A per-occurrence photo override
                      // is a reference only while it is
                      // set; a leftover file name with
                      // the override unset is not.
                      switch object["overridePhotoSet"] {
                      case nil:
                          continue
                      case let value as Bool where !value:
                          continue
                      case let value as Bool where value:
                          guard let name = photoName(
                              in: object,
                              key: "overridePhotoFileName")
                          else {
                              references.task = nil
                              continue
                          }
                          if let name {
                              references.task?.insert(name)
                          }
                      default:
                          if object["overridePhotoSet"]
                              is NSNull {
                              continue
                          }
                          references.task = nil
                      }
                  }
                  for row in try db.query(
                      "SELECT photo_file_name "
                          + "FROM day_records") {
                      guard let value = row.first else {
                          references.daily = nil
                          continue
                      }
                      switch value {
                      case .null:
                          continue
                      case .text(let name):
                          let trimmed = name
                              .trimmingCharacters(
                                  in: .whitespacesAndNewlines)
                          if !trimmed.isEmpty {
                              references.daily?.insert(trimmed)
                          }
                      default:
                          references.daily = nil
                      }
                  }
                  return references
              })
        else {
            return CleanupPhotoReferences(
                task: nil, daily: nil)
        }
        return result
    }

    static func referencedPhotoNames() -> (
        task: Set<String>, daily: Set<String>
    ) {
        let references = cleanupPhotoReferences()
        // When a kind's references cannot be judged
        // completely, every photo file of that kind
        // counts as referenced here, so a storage
        // breakdown never reports one as unreferenced
        // on incomplete evidence. Cleanup itself
        // uses `cleanupPhotoReferences` and lists
        // nothing of that kind.
        func allPhotoNames(_ directoryName: String)
            -> Set<String>
        {
            guard let directory = StartupGuard
                .applicationSupportDirectory?
                .appendingPathComponent(
                    directoryName, isDirectory: true),
                  let entries = try? FileManager.default
                      .contentsOfDirectory(
                          at: directory,
                          includingPropertiesForKeys: nil)
            else { return [] }
            return Set(entries.map(\.lastPathComponent))
        }
        return (
            references.task ?? allPhotoNames("TaskPhotos"),
            references.daily
                ?? allPhotoNames("DailyNotePhotos"))
    }

    /// How many stored data rows cannot be read
    /// back, for a backup entrance that must report
    /// the count instead of exporting the readable
    /// subset. Nil when there is no readable
    /// database to judge.
    static func unreadableDataRowCount() -> Int? {
        prepareForUse()
        guard databaseExists else { return nil }
        return try? withDatabase {
            try unreadableDataRowCount(in: $0)
        }
    }

    static func currentSnapshot() -> CoreDataSnapshot? {
        prepareForUse()
        guard databaseExists else { return nil }
        return try? withDatabase { try readSnapshot(in: $0) }
    }

    /// Throwing snapshot read for backup export, so a failed
    /// read is never exported as empty data. A stored
    /// data row that cannot be read back fails the
    /// export with its count, instead of the snapshot
    /// silently carrying only the readable subset:
    /// restoring such a backup in replace mode would
    /// otherwise drop the unreadable row for good.
    /// The non-throwing snapshot reads keep returning
    /// the readable subset for ordinary processing,
    /// whose saves preserve the unreadable rows.
    static func loadSnapshot() throws -> CoreDataSnapshot {
        prepareForUse()
        guard databaseExists else {
            throw CoreDatabaseError.unavailable(
                "データベースが見つかりません。")
        }
        return try withDatabase { db in
            let unreadable = try unreadableDataRowCount(in: db)
            guard unreadable == 0 else {
                throw CoreDatabaseError.invalidData(
                    "読めない保存データが\(unreadable)件あるため、"
                        + "バックアップを作れませんでした。")
            }
            return try readSnapshot(in: db)
        }
    }

    /// Snapshot through a read-only connection, for the
    /// startup check: it neither reconciles legacy data nor
    /// touches a broken file. The startup check runs the
    /// in-place migration first (see
    /// `migrateExistingDatabaseForStartupCheck`), and the tag
    /// read also tolerates a missing `include_in_all`.
    static func snapshotReadOnly() -> CoreDataSnapshot? {
        guard let databaseURL, databaseExists,
              let db = try? SQLiteConnection(
                  url: databaseURL, readOnly: true)
        else { return nil }
        defer { db.close() }
        return try? readSnapshot(in: db)
    }

    /// Full centre-data replace for a confirmed restore: the
    /// snapshot is built and validated in a temporary
    /// database and swapped in with the previous database
    /// kept aside until the swap succeeds, so it also works
    /// over a broken database. Settings in UserDefaults are
    /// not part of the snapshot. Legacy centre values and
    /// stale `mirror.*` copies are removed last, as the
    /// restored data supersedes them.
    static func replaceAllData(
        with snapshot: CoreDataSnapshot
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        try installSnapshotLocked(
            snapshot, migrationCompleted: true)
        StartupGuard.clearProtectedUnits()
        removeLegacyDataLocked()
        removeLegacyMirrorCopiesLocked()
    }
}
