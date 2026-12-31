import Foundation
import SwiftUI
import UIKit

/// 保存内容の内訳: a read-only inventory of what the app
/// holds, file-app style. Nothing here deletes or writes:
/// deletion stays on the existing entrances (設定→データ
/// 「その他」, サイトごとの削除, お掃除確認), and this
/// screen only guides to them.
///
/// The numbers reuse the existing calculations so they
/// cannot drift from the settings screen: saved pages are
/// `PageArchiveStore.totalBytes()`, サイトの記録と
/// キャッシュ covers the Library/WebKit + Library/Caches
/// files and サイト記録の橋渡し the bridge folder
/// (classified in the one Documents + Library pass that
/// also splits out ポモドーロ環境音 and the remaining
/// Library / Documents / その他 files, each file
/// counted once). The 「サイトの記録とログイン」 button
/// deletes those two together, so its size is the sum
/// of the two categories through
/// `websiteDataClearableBytes()`, which shares the
/// folder definitions below. Orphan judgement is the
/// same referenced-name / site-ID judgement お掃除確認
/// uses, and byte formatting is the one
/// ByteCountFormatter (.file) in `byteText`, which the
/// settings rows use too.

struct StorageCategory: Identifiable, Equatable {
    enum Kind: String {
        case savedPages
        case photos
        case coreData
        case backgroundPhotos
        case siteRecordsCache
        case shared
        case siteRecordBridge
        case ambientSounds
        case libraryOther
        case documentsOther
        case other
    }

    var kind: Kind
    var title: String
    var systemImage: String
    var bytes: Int64
    /// Item count where counting means something (pages,
    /// photos, files); nil hides the count.
    var count: Int?
    var countUnit: String = "件"
    /// Short note shown under the row, e.g. 概算 or
    /// 共有不可.
    var note: String?

    var id: String { kind.rawValue }
}

struct StorageSavedPageRow: Identifiable, Equatable {
    var urlString: String
    var bytes: Int64
    /// Kept img files alone, part of `bytes`.
    var imageBytes: Int64 = 0
    var savedAt: Date
    var firstSavedAt: Date
    /// Known only from the catalogue; the file itself is
    /// already gone.
    var catalogOnly: Bool

    var id: String { urlString }
}

/// Saved pages of one site (or of several registrations
/// sharing one registered URL, folded into one group).
struct StorageSiteGroup: Identifiable, Equatable {
    var id: String
    var title: String
    var registeredURLString: String?
    /// Titles of the registrations sharing these pages;
    /// more than one means the pages are shared.
    var registrationTitles: [String]
    var isOrphan: Bool
    var bytes: Int64
    /// Kept img files of the group's pages.
    var imageBytes: Int64 {
        pages.reduce(Int64(0)) { $0 + $1.imageBytes }
    }
    var fileCount = 0
    var ownersOnly = false
    var pages: [StorageSavedPageRow]

    var pageCount: Int { pages.count }
    var latestSavedAt: Date? { pages.map(\.savedAt).max() }
    var isShared: Bool { registrationTitles.count > 1 }
}

struct StoragePhotoGroup: Identifiable, Equatable {
    var id: String
    var title: String
    var bytes: Int64
    var count: Int
    /// Files nothing references any more; these are
    /// お掃除確認 targets.
    var orphanCount: Int
    var orphanBytes: Int64
}

/// Site-record bridge files of one origin (or the files
/// whose origin could not be read, folded into one row).
struct StorageBridgeRow: Identifiable, Equatable {
    var origin: String?
    var bytes: Int64
    var count: Int
    var latestUpdatedAt: Date?

    var id: String { origin ?? "" }
    var title: String {
        origin ?? "オリジンを読み取れないファイル"
    }
}

struct StorageTableCount: Identifiable, Equatable {
    var table: String
    var label: String
    var count: Int

    var id: String { table }
}

struct StorageSnapshot: Equatable {
    var categories: [StorageCategory] = []
    var siteGroups: [StorageSiteGroup] = []
    var photoGroups: [StoragePhotoGroup] = []
    var bridgeRows: [StorageBridgeRow] = []
    var tableCounts: [StorageTableCount] = []
    var sharedAvailable = true
    var savedPageCategoryBytes: Int64 = 0
    var savedPageGroupBytes: Int64 = 0
    var savedPageFileCount = 0

    var savedPageBytesDifference: Int64 {
        savedPageCategoryBytes - savedPageGroupBytes
    }

    var totalBytes: Int64 {
        categories.reduce(Int64(0)) { $0 + $1.bytes }
    }
}

enum StorageBreakdownScanner {
    static func byteText(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 KB" }
        return ByteCountFormatter.string(
            fromByteCount: bytes, countStyle: .file)
    }

    /// Library/WebKit + Library/Caches: the folders
    /// behind the サイトの記録とキャッシュ category.
    /// The one definition of those folders, shared by
    /// the breakdown pass and the settings button size.
    static func siteRecordDirectories() -> [URL] {
        guard let library = FileManager.default.urls(
            for: .libraryDirectory,
            in: .userDomainMask).first
        else { return [] }
        return ["WebKit", "Caches"].map {
            library.appendingPathComponent(
                $0, isDirectory: true)
        }
    }

    /// What 設定→データ「サイトの記録とログイン」
    /// deletes, in bytes: the WebKit-side records and
    /// cache above plus the site-record bridge folder
    /// (`SavedPageStorageStore.removeAll()`), so the
    /// size on the button matches what pressing it
    /// clears. That is the breakdown's サイトの記録と
    /// キャッシュ + サイト記録の橋渡し categories,
    /// counted with the same recursive counting,
    /// without the breakdown's full inventory pass.
    /// Still an approximation (約): WebKit may keep
    /// some of its own files after removeData.
    static func websiteDataClearableBytes() -> Int64 {
        var total: Int64 = 0
        for directory in siteRecordDirectories()
            + [SavedPageStorageStore.directory]
                .compactMap({ $0 }) {
            total += PageArchiveStore
                .recursiveFileStats(under: directory).bytes
        }
        return total
    }

    static func scan() -> StorageSnapshot {
        let fileManager = FileManager.default
        let appSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask).first
        let documents = fileManager.urls(
            for: .documentDirectory, in: .userDomainMask).first
        let library = fileManager.urls(
            for: .libraryDirectory, in: .userDomainMask).first

        // MARK: Saved pages, grouped by site

        let linkData = CoreDatabase.loadLinkData()
        let sites = linkData.items + linkData.deletionPendingItems
        let siteByID = Dictionary(
            sites.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        let referencedSiteIDs = Set(sites.map(\.id))
        // Inventory first: it discards development-form
        // saved pages and their catalogue rows, so the
        // catalogue read after it never shows a page
        // that is already gone as 目録のみ.
        let inventory = PageArchiveStore.inventory()
        let catalog = CoreDatabase.savedPageCatalog()

        // Fold storage groups into one group per registered
        // URL (shared registrations together), or per site
        // when the registered URL is unknown.
        struct Accumulator {
            var registeredURLString: String?
            var siteIDs: Set<UUID> = []
            var bytes: Int64 = 0
            var fileCount = 0
            var ownersOnly = true
            var hasInventoryGroup = false
            var pagesByKey: [String: StorageSavedPageRow] = [:]
        }
        var accumulators: [String: Accumulator] = [:]
        func accumulatorKey(
            registeredURL: URL?, siteIDs: [UUID]
        ) -> String {
            if let registeredURL {
                return "url:" + PageArchiveStore
                    .normalizedRegisteredURLKey(registeredURL)
            }
            if let siteID = siteIDs.first {
                if let site = siteByID[siteID],
                   let url = URL(string: site.urlString) {
                    return "url:" + PageArchiveStore
                        .normalizedRegisteredURLKey(url)
                }
                return "site:" + siteID.uuidString
            }
            return "unknown"
        }
        for group in inventory {
            let key = accumulatorKey(
                registeredURL: group.registeredURL,
                siteIDs: group.siteIDs)
            var accumulator = accumulators[key] ?? Accumulator()
            if accumulator.registeredURLString == nil {
                accumulator.registeredURLString =
                    group.registeredURL?.absoluteString
                    ?? group.siteIDs.first
                        .flatMap { siteByID[$0]?.urlString }
            }
            accumulator.siteIDs.formUnion(group.siteIDs)
            accumulator.bytes += group.bytes
            accumulator.fileCount += group.fileCount
            accumulator.hasInventoryGroup = true
            accumulator.ownersOnly =
                accumulator.ownersOnly && group.ownersOnly
            for page in group.pages {
                let pageKey = PageArchiveStore
                    .normalizedPageKey(page.pageURL)
                let row = StorageSavedPageRow(
                    urlString: page.pageURL.absoluteString,
                    bytes: page.bytes,
                    imageBytes: page.imageBytes,
                    savedAt: page.savedAt,
                    firstSavedAt: page.firstSavedAt,
                    catalogOnly: false)
                if let existing = accumulator.pagesByKey[pageKey] {
                    if row.savedAt > existing.savedAt {
                        accumulator.pagesByKey[pageKey] = row
                    }
                } else {
                    accumulator.pagesByKey[pageKey] = row
                }
            }
            accumulators[key] = accumulator
        }
        // Catalogue rows whose files are gone still show,
        // marked 目録のみ, so a page the app remembers but
        // no longer holds is visible instead of silently
        // missing from the count.
        for entry in catalog {
            let registered = siteByID[entry.siteID]
                .flatMap { URL(string: $0.urlString) }
            let key = accumulatorKey(
                registeredURL: registered,
                siteIDs: [entry.siteID])
            var accumulator = accumulators[key] ?? Accumulator()
            if accumulator.registeredURLString == nil {
                accumulator.registeredURLString =
                    siteByID[entry.siteID]?.urlString
            }
            accumulator.siteIDs.insert(entry.siteID)
            if accumulator.pagesByKey[entry.normalizedURL] == nil {
                accumulator.pagesByKey[entry.normalizedURL] =
                    StorageSavedPageRow(
                        urlString: entry.urlString,
                        bytes: entry.byteCount
                            + entry.extractedByteCount,
                        savedAt: entry.savedAt,
                        firstSavedAt: entry.firstSavedAt,
                        catalogOnly: true)
            }
            accumulators[key] = accumulator
        }

        var siteGroups: [StorageSiteGroup] = []
        for (key, accumulator) in accumulators {
            let pages = accumulator.pagesByKey.values.sorted {
                if $0.firstSavedAt != $1.firstSavedAt {
                    return $0.firstSavedAt < $1.firstSavedAt
                }
                return $0.urlString < $1.urlString
            }
            let titles = accumulator.siteIDs
                .compactMap { siteByID[$0]?.title }
                .sorted()
            let isOrphan = accumulator.siteIDs
                .isDisjoint(with: referencedSiteIDs)
            let host = accumulator.registeredURLString
                .flatMap { URL(string: $0)?.host }
                ?? pages.first
                    .flatMap { URL(string: $0.urlString)?.host }
            siteGroups.append(StorageSiteGroup(
                id: key,
                title: titles.first ?? host ?? "保存ページ",
                registeredURLString:
                    accumulator.registeredURLString,
                registrationTitles: titles,
                isOrphan: isOrphan,
                bytes: accumulator.bytes,
                fileCount: accumulator.fileCount,
                ownersOnly: accumulator.hasInventoryGroup
                    && accumulator.ownersOnly
                    && accumulator.fileCount > 0,
                pages: pages))
        }
        siteGroups.sort {
            if $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
            return $0.title < $1.title
        }
        let extractionQueueStats =
            PageArchiveStore.recursiveFileStats(
                under: appSupport?.appendingPathComponent(
                    "NovelExtractionQueue",
                    isDirectory: true))
        let savedPageBytes = PageArchiveStore.totalBytes()
            + extractionQueueStats.bytes
        let savedPageCount = siteGroups.reduce(0) {
            $0 + $1.pageCount
        }
        let savedPageGroupBytes = siteGroups.reduce(Int64(0)) {
            $0 + $1.bytes
        }
        let savedPageFileCount = siteGroups.reduce(0) {
            $0 + $1.fileCount
        }

        // MARK: Photos

        let referencedPhotos = CoreDatabase.referencedPhotoNames()
        func photoGroup(
            id: String, title: String, directoryName: String,
            referencedNames: Set<String>
        ) -> StoragePhotoGroup {
            let directory = appSupport?.appendingPathComponent(
                directoryName, isDirectory: true)
            var bytes: Int64 = 0
            var count = 0
            var orphanCount = 0
            var orphanBytes: Int64 = 0
            let entries = directory.flatMap {
                try? fileManager.contentsOfDirectory(
                    at: $0,
                    includingPropertiesForKeys: [.isRegularFileKey])
            } ?? []
            for entry in entries {
                guard (try? entry.resourceValues(
                    forKeys: [.isRegularFileKey]))?
                    .isRegularFile == true
                else { continue }
                let size = PageArchiveStore.fileByteCount(entry)
                bytes += size
                count += 1
                if !referencedNames.contains(
                    entry.lastPathComponent) {
                    orphanCount += 1
                    orphanBytes += size
                }
            }
            return StoragePhotoGroup(
                id: id, title: title, bytes: bytes, count: count,
                orphanCount: orphanCount, orphanBytes: orphanBytes)
        }
        let taskPhotos = photoGroup(
            id: "taskPhotos", title: "タスクの写真",
            directoryName: "TaskPhotos",
            referencedNames: referencedPhotos.task)
        let dailyPhotos = photoGroup(
            id: "dailyPhotos", title: "日別記録の写真",
            directoryName: "DailyNotePhotos",
            referencedNames: referencedPhotos.daily)
        let photoGroups = [taskPhotos, dailyPhotos]
        let photoBytes = photoGroups.reduce(Int64(0)) {
            $0 + $1.bytes
        }
        let photoCount = photoGroups.reduce(0) { $0 + $1.count }

        // MARK: Background photos (app-local copies; the
        // shared copies are counted under 共有側)

        let backgroundFiles: [(String, URL?)] = [
            ("背景画像", CustomBackgroundStore.fileURL),
            ("ウィジェットの背景写真", documents?
                .appendingPathComponent(
                    SurfacePhotoKind.widget.fileName)),
            ("Live Activityの背景写真", documents?
                .appendingPathComponent(
                    SurfacePhotoKind.liveActivity.fileName))
        ]
        var backgroundBytes: Int64 = 0
        var backgroundCount = 0
        for (_, url) in backgroundFiles {
            let size = PageArchiveStore.fileByteCount(url)
            if size > 0 {
                backgroundBytes += size
                backgroundCount += 1
            }
        }

        // MARK: Centre data

        var coreBytes: Int64 = 0
        var coreFileCount = 0
        if let directory = CoreDatabase.directory {
            for name in [
                CoreDatabase.fileName,
                CoreDatabase.fileName + "-wal",
                CoreDatabase.fileName + "-shm",
                CoreDatabase.fileName + "-journal",
                CoreDatabase.temporaryFileName,
                CoreDatabase.temporaryFileName + "-wal",
                CoreDatabase.temporaryFileName + "-shm",
                CoreDatabase.temporaryFileName + "-journal"
            ] {
                let size = PageArchiveStore.fileByteCount(
                    directory.appendingPathComponent(name))
                if size > 0 {
                    coreBytes += size
                    coreFileCount += 1
                }
            }
        }
        let tableLabels: [String: String] = [
            "sites": "サイト",
            "tags": "タグ",
            "site_tags": "サイトのタグ付け",
            "task_definitions": "タスクの定義",
            "task_definition_versions": "タスクの表示用コピー",
            "task_occurrences": "タスクの回",
            "task_templates": "タスクのテンプレート",
            "day_records": "日別記録",
            "done_history": "済み記録",
            "novel_progress": "小説の続き位置",
            "novel_episodes": "小説の話一覧",
            "novel_episode_chains": "小説の前後のつながり",
            "saved_pages": "保存ページの目録",
            "points_account": "ポイント残高",
            "point_unlocks": "ポイント解放",
            "point_awards": "ポイント付与記録",
            "health_awards": "ヘルスケア付与記録",
            "reminders": "リマインダー",
            "day_periods": "過ごし方の期間",
            "meta": "管理情報"
        ]
        let tableCounts = CoreDatabase.tableRowCounts().map {
            StorageTableCount(
                table: $0.table,
                label: tableLabels[$0.table] ?? $0.table,
                count: $0.count)
        }

        // MARK: Shared side (App Group)

        let sharedContainer = AppGroupResolver.containerURL(
            fallbackID: AppGroupResolver.phoneFallbackID)
        let shared = PageArchiveStore.recursiveFileStats(
            under: sharedContainer)

        // MARK: Everything else, classified in one pass
        //
        // The roots are Documents and Library only:
        // Application Support lives inside Library, so
        // scanning it as a third root counted every
        // unaccounted file there twice (bytes and file
        // count), inflating 「その他」 and the total.
        // Each file met here lands in exactly one of
        // サイトの記録とキャッシュ / サイト記録の橋渡し /
        // ポモドーロ環境音 / Libraryのその他 /
        // Documentsのその他 / その他, and the folders
        // and files the categories above already count
        // (保存ページ, 写真, 中心データ, 背景写真) are
        // skipped, so the category rows add up to the
        // total without overlap.

        func standardizedPath(_ url: URL?) -> String? {
            url?.standardizedFileURL.path
        }
        func isUnder(_ path: String, _ prefix: String?) -> Bool {
            guard let prefix else { return false }
            return path == prefix
                || path.hasPrefix(prefix + "/")
        }
        let appSupportPath = standardizedPath(appSupport)
        let documentsPath = standardizedPath(documents)
        let libraryPath = standardizedPath(library)
        let siteRecordPrefixes =
            siteRecordDirectories().compactMap {
                standardizedPath($0)
            }
        let bridgePrefix = standardizedPath(
            SavedPageStorageStore.directory)
        let ambientPrefix = standardizedPath(
            appSupport?.appendingPathComponent(
                "PomodoroAmbientSounds", isDirectory: true))
        let accountedDirectories: [URL] = [
            "PageArchives", "TaskPhotos", "DailyNotePhotos",
            // Fetched pages staged for the
            // extraction queue are saved-page
            // data, counted with 保存ページ below
            // and skipped here so they are not
            // counted twice as その他.
            "NovelExtractionQueue"
        ].compactMap {
            appSupport?.appendingPathComponent(
                $0, isDirectory: true)
        }
        let accountedFiles: Set<String> = Set(
            backgroundFiles.compactMap {
                standardizedPath($0.1)
            }
            + (CoreDatabase.directory.map { directory in
                [
                    CoreDatabase.fileName,
                    CoreDatabase.fileName + "-wal",
                    CoreDatabase.fileName + "-shm",
                    CoreDatabase.fileName + "-journal",
                    CoreDatabase.temporaryFileName,
                    CoreDatabase.temporaryFileName + "-wal",
                    CoreDatabase.temporaryFileName + "-shm",
                    CoreDatabase.temporaryFileName + "-journal"
                ].compactMap {
                    standardizedPath(
                        directory.appendingPathComponent($0))
                }
            } ?? []))

        struct FileStats {
            var bytes: Int64 = 0
            var count = 0
            mutating func add(_ size: Int64) {
                bytes += size
                count += 1
            }
        }
        var siteRecordStats = FileStats()
        var bridgeStats = FileStats()
        var ambientStats = FileStats()
        var libraryOtherStats = FileStats()
        var documentsOtherStats = FileStats()
        var otherStats = FileStats()
        var bridgeFiles: [(url: URL, bytes: Int64)] = []

        // Library already contains Application Support;
        // it is a root only when Library itself is
        // unavailable, never in addition to it.
        var roots: [URL] = []
        var rootPaths: Set<String> = []
        for root in [documents, library ?? appSupport] {
            guard let root,
                  let path = standardizedPath(root),
                  rootPaths.insert(path).inserted
            else { continue }
            roots.append(root)
        }
        for root in roots {
            for url in PageArchiveStore.regularFiles(
                under: root,
                skippingDirectories: accountedDirectories) {
                let path = url.standardizedFileURL.path
                if accountedFiles.contains(path) {
                    continue
                }
                let size = PageArchiveStore.fileByteCount(url)
                if siteRecordPrefixes.contains(where: {
                    isUnder(path, $0)
                }) {
                    siteRecordStats.add(size)
                } else if isUnder(path, bridgePrefix) {
                    bridgeStats.add(size)
                    bridgeFiles.append((url, size))
                } else if isUnder(path, ambientPrefix) {
                    ambientStats.add(size)
                } else if isUnder(path, appSupportPath) {
                    otherStats.add(size)
                } else if isUnder(path, documentsPath) {
                    documentsOtherStats.add(size)
                } else if isUnder(path, libraryPath) {
                    libraryOtherStats.add(size)
                } else {
                    otherStats.add(size)
                }
            }
        }

        // Bridge rows by origin, largest first. A file
        // whose origin cannot be read still counts in
        // the category total and lands in one folded
        // row, so the rows add up to the category.
        var bridgeRowsByOrigin: [String: StorageBridgeRow] = [:]
        for file in bridgeFiles {
            let summary = SavedPageStorageStore
                .heldFileSummary(at: file.url)
            let key = summary?.origin ?? ""
            var row = bridgeRowsByOrigin[key]
                ?? StorageBridgeRow(
                    origin: summary?.origin,
                    bytes: 0, count: 0,
                    latestUpdatedAt: nil)
            row.bytes += file.bytes
            row.count += 1
            let updatedAt = summary?.updatedAt
                ?? (try? file.url.resourceValues(
                    forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate
            if let updatedAt,
               row.latestUpdatedAt == nil
                || updatedAt > row.latestUpdatedAt! {
                row.latestUpdatedAt = updatedAt
            }
            bridgeRowsByOrigin[key] = row
        }
        let bridgeRows = bridgeRowsByOrigin.values.sorted {
            if $0.bytes != $1.bytes { return $0.bytes > $1.bytes }
            return $0.title < $1.title
        }

        let categories: [StorageCategory] = [
            StorageCategory(
                kind: .savedPages, title: "保存ページ",
                systemImage: "doc.richtext",
                bytes: savedPageBytes, count: savedPageCount,
                countUnit: "ページ",
                note: "実ファイル\(savedPageFileCount)件・サイト別合計との差 約\(byteText(abs(savedPageBytes - savedPageGroupBytes)))"),
            StorageCategory(
                kind: .photos, title: "写真",
                systemImage: "photo",
                bytes: photoBytes, count: photoCount,
                countUnit: "枚"),
            StorageCategory(
                kind: .coreData, title: "中心データ",
                systemImage: "cylinder.split.1x2",
                bytes: coreBytes, count: coreFileCount,
                countUnit: "ファイル"),
            StorageCategory(
                kind: .backgroundPhotos, title: "背景写真",
                systemImage: "photo.on.rectangle",
                bytes: backgroundBytes, count: backgroundCount,
                countUnit: "枚",
                note: "共有側のコピーは「共有側」に入ります"),
            StorageCategory(
                kind: .siteRecordsCache,
                title: "サイトの記録とキャッシュ",
                systemImage: "internaldrive",
                bytes: siteRecordStats.bytes,
                count: siteRecordStats.count,
                countUnit: "ファイル",
                note: "概算です。キャッシュだけの容量は出せません"),
            StorageCategory(
                kind: .shared, title: "共有側（ウィジェット等）",
                systemImage: "square.grid.2x2",
                bytes: shared.bytes, count: shared.count,
                countUnit: "ファイル",
                note: sharedContainer == nil
                    ? "共有不可" : nil),
            StorageCategory(
                kind: .siteRecordBridge,
                title: "サイト記録の橋渡し",
                systemImage: "arrow.left.arrow.right",
                bytes: bridgeStats.bytes,
                count: bridgeStats.count,
                countUnit: "ファイル",
                note: "保存ページでサイト側の記録が見えるようにするコピーです。タップでオリジン別に見られます"),
            StorageCategory(
                kind: .ambientSounds,
                title: "ポモドーロ環境音",
                systemImage: "speaker.wave.2",
                bytes: ambientStats.bytes,
                count: ambientStats.count,
                countUnit: "ファイル",
                note: "ダウンロードした環境音です"),
            StorageCategory(
                kind: .libraryOther,
                title: "Libraryのその他",
                systemImage: "folder",
                bytes: libraryOtherStats.bytes,
                count: libraryOtherStats.count,
                countUnit: "ファイル",
                note: "設定・診断記録やiOS側のファイル等です"),
            StorageCategory(
                kind: .documentsOther,
                title: "Documentsのその他",
                systemImage: "folder",
                bytes: documentsOtherStats.bytes,
                count: documentsOtherStats.count,
                countUnit: "ファイル",
                note: "背景写真以外のファイルです"),
            StorageCategory(
                kind: .other, title: "その他",
                systemImage: "folder",
                bytes: otherStats.bytes,
                count: otherStats.count,
                countUnit: "ファイル",
                note: "起動確認の目印等、上記以外です")
        ]

        return StorageSnapshot(
            categories: categories,
            siteGroups: siteGroups,
            photoGroups: photoGroups,
            bridgeRows: bridgeRows,
            tableCounts: tableCounts,
            sharedAvailable: sharedContainer != nil,
            savedPageCategoryBytes: savedPageBytes,
            savedPageGroupBytes: savedPageGroupBytes,
            savedPageFileCount: savedPageFileCount)
    }
}

// MARK: - Screen

/// 設定→データ「保存内容の内訳」. Read-only: rows lead to
/// detail lists, never to deletion.
struct StorageBreakdownView: View {
    @State private var snapshot: StorageSnapshot?
    @State private var isScanning = false

    var body: some View {
        List {
            if let snapshot {
                categorySection(snapshot)
                if !snapshot.tableCounts.isEmpty {
                    tableCountSection(snapshot)
                }
            } else {
                Section {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("計算中")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("保存内容の内訳")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await reload() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isScanning)
                .accessibilityLabel("計算し直す")
            }
        }
        .task {
            if snapshot == nil {
                await reload()
            }
        }
    }

    private func reload() async {
        isScanning = true
        let scanned = await Task.detached(priority: .utility) {
            StorageBreakdownScanner.scan()
        }.value
        snapshot = scanned
        isScanning = false
    }

    @ViewBuilder
    private func categorySection(
        _ snapshot: StorageSnapshot
    ) -> some View {
        Section {
            ForEach(snapshot.categories) { category in
                categoryRow(category, snapshot: snapshot)
            }
            HStack {
                Text("合計")
                    .fontWeight(.semibold)
                Spacer()
                Text("約\(StorageBreakdownScanner.byteText(snapshot.totalBytes))")
                    .fontWeight(.semibold)
                    .monospacedDigit()
            }
        } header: {
            Text("カテゴリ別")
        } footer: {
            SettingsExplanationView("保存内容の合計：概算で、iPhoneの容量表示とは一致しません。削除はこの画面では行わず、設定→データの各ボタンやお掃除確認から行ってください。")
        }
    }

    @ViewBuilder
    private func categoryRow(
        _ category: StorageCategory,
        snapshot: StorageSnapshot
    ) -> some View {
        let content = VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(category.title, systemImage: category.systemImage)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(sizeText(category))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
            }
            capacityBar(
                fraction: snapshot.totalBytes > 0
                    ? Double(category.bytes)
                        / Double(snapshot.totalBytes)
                    : 0)
            if let note = category.note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)

        switch category.kind {
        case .savedPages:
            NavigationLink {
                StorageSiteListView(
                    groups: snapshot.siteGroups)
            } label: {
                content
            }
        case .photos:
            NavigationLink {
                StoragePhotoListView(
                    groups: snapshot.photoGroups)
            } label: {
                content
            }
        case .siteRecordBridge:
            NavigationLink {
                StorageBridgeListView(
                    rows: snapshot.bridgeRows)
            } label: {
                content
            }
        default:
            content
        }
    }

    private func sizeText(_ category: StorageCategory) -> String {
        var text = "約\(StorageBreakdownScanner.byteText(category.bytes))"
        if let count = category.count {
            text += "・\(count)\(category.countUnit)"
        }
        return text
    }

    private func capacityBar(fraction: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.secondary.opacity(0.18))
                Capsule()
                    .fill(Color.accentColor.opacity(0.55))
                    .frame(
                        width: geometry.size.width
                            * min(1, max(0, fraction)))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func tableCountSection(
        _ snapshot: StorageSnapshot
    ) -> some View {
        Section {
            DisclosureGroup("中心データの件数") {
                ForEach(snapshot.tableCounts) { row in
                    HStack {
                        Text(row.label)
                        Spacer()
                        Text("\(row.count)件")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
        } footer: {
            Text("中心データ（サイト・タスク・記録など）のテーブルごとの件数です。")
        }
    }
}

/// 保存ページのサイト別一覧. Orphaned groups are separated
/// and guided to お掃除確認; nothing is deleted here.
struct StorageSiteListView: View {
    var groups: [StorageSiteGroup]

    private var referenced: [StorageSiteGroup] {
        groups.filter { !$0.isOrphan }
    }
    private var orphaned: [StorageSiteGroup] {
        groups.filter { $0.isOrphan }
    }

    var body: some View {
        List {
            if groups.isEmpty {
                Section {
                    Text("保存ページはありません。")
                        .foregroundStyle(.secondary)
                }
            }
            if !referenced.isEmpty {
                Section {
                    ForEach(referenced) { group in
                        row(group)
                    }
                } header: {
                    Text("サイト別")
                } footer: {
                    Text("容量の大きい順です。同じアドレスの登録で共有している分は1つにまとめています。")
                }
            }
            if !orphaned.isEmpty {
                Section {
                    ForEach(orphaned) { group in
                        row(group)
                    }
                    NavigationLink {
                        CleanupView()
                    } label: {
                        Label("お掃除確認で確認する",
                              systemImage: "trash")
                    }
                } header: {
                    Text("参照先なし")
                } footer: {
                    Text("登録がなくなったサイトの保存ページです。削除するかどうかはお掃除確認で選んでください。")
                }
            }
        }
        .navigationTitle("保存ページ")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func row(_ group: StorageSiteGroup) -> some View {
        NavigationLink {
            StoragePageListView(group: group)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(group.title)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Text("約\(StorageBreakdownScanner.byteText(group.bytes))・\(group.pageCount)ページ")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                }
                Text(detailText(group))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(.vertical, 2)
        }
    }

    private func detailText(_ group: StorageSiteGroup) -> String {
        var parts: [String] = [
            "実ファイル\(group.fileCount)件"
        ]
        if group.imageBytes > 0 {
            parts.append(
                "うち画像 約"
                    + StorageBreakdownScanner.byteText(
                        group.imageBytes))
        }
        if group.ownersOnly {
            parts.append("ownersのみ")
        }
        if group.isShared {
            parts.append(
                "共有: " + group.registrationTitles
                    .joined(separator: "、"))
        }
        if let registered = group.registeredURLString {
            parts.append(registered)
        }
        if let latest = group.latestSavedAt {
            parts.append(
                "最終保存 "
                    + latest.formatted(
                        date: .abbreviated, time: .shortened))
        }
        return parts.joined(separator: "・")
    }
}

/// 話ページ単位の一覧. URLs are copyable so a saved page
/// can be checked against the site itself.
struct StoragePageListView: View {
    var group: StorageSiteGroup
    @State private var copiedURLString: String?

    var body: some View {
        List {
            Section {
                if group.pages.isEmpty {
                    Text("保存ページはありません。")
                        .foregroundStyle(.secondary)
                }
                ForEach(group.pages) { page in
                    row(page)
                }
            } header: {
                Text("\(group.pageCount)ページ")
            } footer: {
                SettingsExplanationView("保存ページ一覧：保存した順で、URLはコピーできます。最初に保存した順に並び、URLをタップするとコピーできます。「目録のみ」は、目録には残っているが保存ファイルがないページです。")
            }
        }
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func row(_ page: StorageSavedPageRow) -> some View {
        Button {
            UIPasteboard.general.string = page.urlString
            copiedURLString = page.urlString
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(page.urlString)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    Text("約\(StorageBreakdownScanner.byteText(page.bytes))")
                    if page.imageBytes > 0 {
                        Text("うち画像 約"
                            + StorageBreakdownScanner
                                .byteText(page.imageBytes))
                    }
                    Text("保存 "
                        + page.savedAt.formatted(
                            date: .abbreviated, time: .shortened))
                    if page.catalogOnly {
                        Text("目録のみ")
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    if copiedURLString == page.urlString {
                        Text("コピーしました")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                UIPasteboard.general.string = page.urlString
                copiedURLString = page.urlString
            } label: {
                Label("URLをコピー", systemImage: "doc.on.doc")
            }
        }
    }
}

/// 写真の内訳. Orphaned photos are お掃除確認 targets;
/// deletion itself stays there.
struct StoragePhotoListView: View {
    var groups: [StoragePhotoGroup]

    private var hasOrphans: Bool {
        groups.contains { $0.orphanCount > 0 }
    }

    var body: some View {
        List {
            Section {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(
                            alignment: .firstTextBaseline,
                            spacing: 8
                        ) {
                            Text(group.title)
                            Spacer(minLength: 8)
                            Text("約\(StorageBreakdownScanner.byteText(group.bytes))・\(group.count)枚")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .multilineTextAlignment(.trailing)
                        }
                        if group.orphanCount > 0 {
                            Text("参照先のない写真 \(group.orphanCount)枚・約\(StorageBreakdownScanner.byteText(group.orphanBytes))はお掃除確認の対象です")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.vertical, 2)
                }
                if hasOrphans {
                    NavigationLink {
                        CleanupView()
                    } label: {
                        Label("お掃除確認で確認する",
                              systemImage: "trash")
                    }
                }
            } footer: {
                Text("背景写真は内訳画面の「背景写真」に入ります。写真の削除はお掃除確認から行ってください。")
            }
        }
        .navigationTitle("写真")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// サイト記録の橋渡しのオリジン別一覧. Read-only like
/// the rest of the breakdown: clearing the bridge stays
/// on 設定→データ「サイトの記録とログイン」, which
/// clears the WebKit-side records together with it.
struct StorageBridgeListView: View {
    var rows: [StorageBridgeRow]

    var body: some View {
        List {
            Section {
                if rows.isEmpty {
                    Text("サイト記録の橋渡しはありません。")
                        .foregroundStyle(.secondary)
                }
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(
                            alignment: .firstTextBaseline,
                            spacing: 8
                        ) {
                            Text(row.title)
                                .lineLimit(2)
                            Spacer(minLength: 8)
                            Text("約\(StorageBreakdownScanner.byteText(row.bytes))・\(row.count)ファイル")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .multilineTextAlignment(.trailing)
                        }
                        if let updatedAt = row.latestUpdatedAt {
                            Text("最終更新 "
                                + updatedAt.formatted(
                                    date: .abbreviated,
                                    time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("オリジン別")
            } footer: {
                SettingsExplanationView("サイト記録の橋渡し：保存ページでサイト側の記録（履歴など）が見えるように、オリジンごとに持っているコピーです。容量の大きい順です。削除はこの画面では行わず、設定→データ「サイトの記録とログイン」から行ってください。そちらではサイトの記録とログイン状態も一緒に消えます。")
            }
        }
        .navigationTitle("サイト記録の橋渡し")
        .navigationBarTitleDisplayMode(.inline)
    }
}
