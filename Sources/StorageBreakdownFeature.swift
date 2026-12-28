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
/// キャッシュ is the same Library/WebKit + Library/Caches
/// file scan as the 「サイトの記録とログイン」 button,
/// orphan judgement is the same referenced-name / site-ID
/// judgement お掃除確認 uses, and byte formatting is the
/// same ByteCountFormatter (.file) as the settings rows.

struct StorageCategory: Identifiable, Equatable {
    enum Kind: String {
        case savedPages
        case photos
        case coreData
        case backgroundPhotos
        case siteRecordsCache
        case shared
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

    private static func scanFiles(
        under root: URL?
    ) -> (bytes: Int64, count: Int) {
        guard let root,
              let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [
                    .isRegularFileKey, .fileSizeKey])
        else { return (0, 0) }
        var bytes: Int64 = 0
        var count = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(
                forKeys: [.isRegularFileKey, .fileSizeKey])
            if values?.isRegularFile == true {
                bytes += Int64(values?.fileSize ?? 0)
                count += 1
            }
        }
        return (bytes, count)
    }

    private static func fileBytes(_ url: URL?) -> Int64 {
        guard let url else { return 0 }
        return Int64((try? url.resourceValues(
            forKeys: [.fileSizeKey]))?.fileSize ?? 0)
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
        let catalog = CoreDatabase.savedPageCatalog()
        let inventory = PageArchiveStore.inventory()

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
                        bytes: entry.byteCount,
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
        let savedPageBytes = PageArchiveStore.totalBytes()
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
                let size = fileBytes(entry)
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
            let size = fileBytes(url)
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
                let size = fileBytes(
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
            "day_periods": "通常の日／休みの日期間",
            "meta": "管理情報"
        ]
        let tableCounts = CoreDatabase.tableRowCounts().map {
            StorageTableCount(
                table: $0.table,
                label: tableLabels[$0.table] ?? $0.table,
                count: $0.count)
        }

        // MARK: Site records and cache (the same roots and
        // scan as the settings button, so the numbers match)

        var siteRecordBytes: Int64 = 0
        var siteRecordCount = 0
        for name in ["WebKit", "Caches"] {
            let scanned = scanFiles(
                under: library?.appendingPathComponent(
                    name, isDirectory: true))
            siteRecordBytes += scanned.bytes
            siteRecordCount += scanned.count
        }

        // MARK: Shared side (App Group)

        let sharedContainer = AppGroupResolver.containerURL(
            fallbackID: AppGroupResolver.phoneFallbackID)
        let shared = scanFiles(under: sharedContainer)

        // MARK: Other (everything else in the app container
        // that the categories above do not already count)

        let accountedPrefixes: [String] = [
            appSupport?.appendingPathComponent("PageArchives").path,
            appSupport?.appendingPathComponent("TaskPhotos").path,
            appSupport?.appendingPathComponent(
                "DailyNotePhotos").path,
            library?.appendingPathComponent("WebKit").path,
            library?.appendingPathComponent("Caches").path
        ].compactMap { $0 }
        let accountedFiles: Set<String> = Set(
            backgroundFiles.compactMap { $0.1?.path }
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
                ].map {
                    directory.appendingPathComponent($0).path
                }
            } ?? []))
        var otherBytes: Int64 = 0
        var otherCount = 0
        for root in [appSupport, documents, library] {
            guard let root,
                  let enumerator = fileManager.enumerator(
                    at: root,
                    includingPropertiesForKeys: [
                        .isRegularFileKey, .fileSizeKey])
            else { continue }
            for case let url as URL in enumerator {
                let values = try? url.resourceValues(
                    forKeys: [.isRegularFileKey, .fileSizeKey])
                guard values?.isRegularFile == true else {
                    continue
                }
                if accountedFiles.contains(url.path) {
                    continue
                }
                if accountedPrefixes.contains(where: {
                    url.path.hasPrefix($0 + "/")
                }) {
                    continue
                }
                otherBytes += Int64(values?.fileSize ?? 0)
                otherCount += 1
            }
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
                bytes: siteRecordBytes, count: siteRecordCount,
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
                kind: .other, title: "その他",
                systemImage: "folder",
                bytes: otherBytes, count: otherCount,
                countUnit: "ファイル",
                note: "サイト記録の橋渡し等を含みます")
        ]

        return StorageSnapshot(
            categories: categories,
            siteGroups: siteGroups,
            photoGroups: photoGroups,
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
            Text("合計は概算で、iPhoneの設定画面のアプリ容量とは一致しません。削除はこの画面では行わず、設定→データの各ボタンやお掃除確認から行ってください。")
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
                Text("最初に保存した順です。URLをタップするとコピーできます。「目録のみ」は、目録には残っているが保存ファイルがないページです。")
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
