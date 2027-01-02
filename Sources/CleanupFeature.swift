import Foundation
import SwiftUI
import UIKit
import WebKit

/// One saved page inside an orphaned saved-page group, kept so the
/// cleanup screen can show the page before it is deleted.
struct CleanupSavedPage: Identifiable, Equatable, Sendable {
    var url: URL
    var archiveURL: URL?
    var savedAt: Date?

    var id: String {
        url.absoluteString + "|" + (archiveURL?.path ?? "")
    }
}

/// One bundle that the cleanup screen can delete: all
/// saved pages of a site that no longer exists, a single photo
/// file no record references any more, or one registered
/// site's extracted pages' HTML (page data) whose body text
/// stays.
struct CleanupItem: Identifiable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Equatable, Sendable {
        case savedPages
        case extractedHTML
        case taskPhoto
        case dailyPhoto

        var label: String {
            switch self {
            case .savedPages: return "保存ページ"
            case .extractedHTML: return "抽出済みHTML"
            case .taskPhoto: return "タスクの写真"
            case .dailyPhoto: return "日別記録の写真"
            }
        }
    }

    var id: String
    var kind: Kind
    var title: String
    var detail: String
    var bytes: Int64
    var date: Date?
    /// Saved-page URLs (empty for photos).
    var urls: [URL]
    /// The photo file, or a representative archive for saved pages.
    var fileURL: URL?
    /// The saved-page group directory, when the group has one.
    var dirURL: URL?
    /// File to draw a thumbnail from (photos only).
    var thumbnailFileURL: URL?
    /// Saved pages with their archive files, for previewing.
    var savedPages: [CleanupSavedPage]
    /// Number of saved pages in the group (0 for photos).
    var pageCount: Int
    /// Everything removing this item deletes.
    var deletionURLs: [URL]
    /// Saved pages only: the site whose catalogue rows are
    /// removed together with the files.
    var siteID: UUID? = nil
    /// Saved pages only: every site whose catalogue rows
    /// go with the files. A shared group can carry rows
    /// for several registrations that no longer exist;
    /// empty means just `siteID`.
    var catalogSiteIDs: [UUID] = []
    /// Listed for the user's own confirmed deletion only,
    /// never taken by the automatic after-backup cleanup.
    /// Newly listed kinds start manual-only so the
    /// automatic path never grows without the user
    /// deciding it.
    var manualOnly: Bool = false
    /// Extracted HTML only: the registration's base
    /// page URL, which `removeSavedDataOnly` needs to
    /// resolve the shared saved pages. `siteID` is
    /// that registration; `urls` are the pages whose
    /// page data goes. The catalogue and the body
    /// text stay, unlike an orphaned saved-page group.
    var registeredURLString: String? = nil
}

/// Finds stored files whose referencing record is gone, so
/// the user can review and delete them, plus the page data
/// of extracted novel pages on domains set to discard it
/// after extraction (the body text stays). References are
/// judged from the SQLite centre database. Nothing here
/// runs on its own: the only automatic path is
/// `runAutomaticAfterBackupIfAllowed()`, which requires its
/// setting and a clean startup check. A frozen task version
/// nothing references is not listed here at all: the common
/// save repair drops it automatically.
enum OrphanCleanup {
    struct Summary: Equatable, Sendable {
        var count: Int
        var totalBytes: Int64

        var bytes: Int64 { totalBytes }
    }

    private static let cleanupAfterBackupKey =
        "pocketLink.autoBackup.cleanupAfterBackup"

    /// Lists orphaned saved pages and photos.
    ///
    /// A kind is listed only when its referencing data could be
    /// read from the database. While the startup check protects
    /// a unit (sites / tasks / records), its files might still
    /// be referenced by data a restore would bring back, so that
    /// kind is skipped rather than risk deleting live files. A
    /// unit that was read and is simply empty references
    /// nothing, so its files are orphans. Before the first
    /// database exists there is nothing to judge against, so
    /// nothing is listed.
    static func scan() -> [CleanupItem] {
        guard CoreDatabase.databaseExists
                || CoreDatabase.legacyDataExists else { return [] }
        var items: [CleanupItem] = []
        if !StartupGuard.isProtected("sites"),
           let referenced = CoreDatabase
               .cleanupSiteReferences() {
            items += orphanedSavedPages(
                referencedSiteIDs: referenced.ids,
                referencedRegisteredURLKeys: referenced.keys,
                hasUnknownRegisteredURLKey:
                    referenced.hasUnknownRegisteredURLKey)
            items += extractedHTMLItems(
                unreadableSiteKeys: referenced.unreadableKeys,
                hasUnknownRegisteredURLKey:
                    referenced.hasUnknownRegisteredURLKey)
        }
        // A nil reference set means that kind's
        // references cannot be judged completely
        // (a stored row that might name a photo
        // cannot be read): list no photo of that
        // kind instead of treating a possibly
        // referenced file as unreferenced.
        let photoNames = CoreDatabase.cleanupPhotoReferences()
        if !StartupGuard.isProtected("tasks"),
           let taskPhotoNames = photoNames.task {
            items += orphanedPhotos(
                kind: .taskPhoto,
                directoryName: "TaskPhotos",
                referencedNames: taskPhotoNames)
        }
        if !StartupGuard.isProtected("records"),
           let dailyPhotoNames = photoNames.daily {
            items += orphanedPhotos(
                kind: .dailyPhoto,
                directoryName: "DailyNotePhotos",
                referencedNames: dailyPhotoNames)
        }
        return items.sorted {
            let kindOrder = CleanupItem.Kind.allCases
            let lhsKind = kindOrder.firstIndex(of: $0.kind) ?? 0
            let rhsKind = kindOrder.firstIndex(of: $1.kind) ?? 0
            if lhsKind != rhsKind { return lhsKind < rhsKind }
            let lhsDate = $0.date ?? .distantPast
            let rhsDate = $1.date ?? .distantPast
            if lhsDate != rhsDate { return lhsDate > rhsDate }
            return $0.title < $1.title
        }
    }

    /// Count and size for the settings row. Saved-page
    /// pending entries that failed three or more times,
    /// and entries whose site no longer exists, count as
    /// cleanup targets too; they are not deletion targets
    /// (the cleanup screen lists them separately and only
    /// the user cancels them), so they add to the count
    /// but not to the size.
    static func summary() -> Summary {
        let items = scan()
        return Summary(
            count: items.count
                + SavedPagePendingStore.cleanupTargetCount(),
            totalBytes: items.reduce(0) { $0 + $1.bytes })
    }

    /// The one background path for the scan above, for
    /// the entrances that show its result on screen
    /// (the settings row and the cleanup screen). The
    /// scan opens every registered site's saved-page
    /// folder and reads each page's metadata, so
    /// running it where the screen is drawn froze
    /// scrolling in 設定→データ at the 「お掃除確認」
    /// row. The judgement itself is unchanged: the
    /// same `scan()` / `summary()` runs, only off the
    /// screen's thread, the way the saved-page size
    /// in the same settings screen is already counted
    /// (`updateWebsiteDataSize`). Nothing the scan
    /// calls needs the main thread: the database, the
    /// saved-page store and the pending store each
    /// guard their own state with a lock, and the
    /// novel settings are read through the nonisolated
    /// `NovelStore.storedSettings()`.
    private static func inBackground<T: Sendable>(
        _ work: @escaping @Sendable () -> T
    ) async -> T {
        await Task.detached(priority: .utility,
                            operation: work).value
    }

    static func scanInBackground() async -> [CleanupItem] {
        await inBackground { scan() }
    }

    static func summaryInBackground() async -> Summary {
        await inBackground { summary() }
    }

    /// Whether anything counts as a cleanup target: an
    /// orphaned file, or a saved-page pending entry that
    /// failed three or more times or whose site no longer
    /// exists. The reminder condition judges through here
    /// so every entrance counts the same targets.
    static func hasCleanupTarget() -> Bool {
        SavedPagePendingStore.cleanupTargetCount() > 0
            || !scan().isEmpty
    }

    /// Deletes the given items, returning how many were
    /// removed and their total size. An item counts only
    /// when everything it owns is gone: a file that could
    /// not be removed, or catalogue rows that could not
    /// be removed, keep the item uncounted so it is
    /// listed again instead of being reported deleted.
    @discardableResult
    static func delete(items: [CleanupItem]) -> Summary {
        // Judge again at the deletion entrance: an
        // item listed earlier is deleted only if a
        // fresh scan still lists it, with the fresh
        // item's own targets. A saved page or photo
        // that has become referenced again -- or
        // whose reference can no longer be judged
        // completely because a stored row cannot be
        // read -- is not deleted on the strength of
        // the earlier listing.
        let freshByID = Dictionary(
            scan().map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        var seenIDs: Set<String> = []
        let targets = items.compactMap { item in
            seenIDs.insert(item.id).inserted
                ? freshByID[item.id] : nil
        }
        var deletedCount = 0
        var deletedBytes: Int64 = 0
        for item in targets {
            // Extracted HTML goes through the same
            // deletion as the novel screen's HTML削除:
            // page data only, catalogue and body text
            // kept. The orphan path below removes the
            // catalogue too and must never take these.
            if item.kind == .extractedHTML {
                guard let siteID = item.siteID else {
                    continue
                }
                let result = PageArchiveStore
                    .removeSavedDataOnly(
                        itemID: siteID,
                        registeredURL:
                            item.registeredURLString
                            .flatMap { URL(string: $0) },
                        pageURLs: item.urls,
                        caller: "お掃除確認")
                deletedBytes += result.removedBytes
                if result.removedFileCount
                    == item.urls.count {
                    deletedCount += 1
                }
                continue
            }
            let targets = item.deletionURLs.isEmpty
                ? [item.dirURL, item.fileURL].compactMap { $0 }
                : item.deletionURLs
            let catalogSiteIDs = item.catalogSiteIDs.isEmpty
                ? [item.siteID].compactMap { $0 }
                : item.catalogSiteIDs
            // A catalogue-only group has no files left; removing
            // its catalogue rows below is the whole deletion.
            var removedAll = !targets.isEmpty
                || !catalogSiteIDs.isEmpty
            for target in targets {
                guard FileManager.default.fileExists(
                    atPath: target.path) else { continue }
                do {
                    try FileManager.default.removeItem(at: target)
                    if FileManager.default.fileExists(
                        atPath: target.path) {
                        removedAll = false
                    }
                } catch {
                    removedAll = false
                }
            }
            if removedAll, item.kind == .savedPages,
               !catalogSiteIDs.isEmpty,
               CoreDatabase.databaseExists
                || CoreDatabase.legacyDataExists {
                var catalogSucceeded = true
                for siteID in catalogSiteIDs {
                    catalogSucceeded = CoreDatabase
                        .removeSavedPageCatalog(siteID: siteID)
                        && catalogSucceeded
                }
                PageArchiveStore
                    .invalidateSavedPageCatalogCache(
                        siteIDs: Set(catalogSiteIDs))
                PageDiagnostic.record(
                    "削除 呼び出し元=お掃除確認 対象=参照先なし"
                        + " ファイル削除=\(removedAll)"
                        + " 目録削除=true/\(catalogSucceeded)"
                        + " 目録対象=\(catalogSiteIDs.count)")
                if !catalogSucceeded {
                    removedAll = false
                }
            }
            if removedAll {
                deletedCount += 1
                deletedBytes += item.bytes
            }
        }
        return Summary(
            count: deletedCount,
            totalBytes: deletedBytes)
    }

    /// Automatic cleanup after a successful backup. Runs only
    /// when the setting is on and the startup check found no
    /// contradiction, and reports what it removed.
    @discardableResult
    static func runAutomaticAfterBackupIfAllowed() -> Summary {
        guard UserDefaults.standard.bool(forKey: cleanupAfterBackupKey),
              !StartupGuard.evaluate().isContradiction
        else { return Summary(count: 0, totalBytes: 0) }
        // Manual-only items (shared saved-page groups no
        // registration references) wait for the user's own
        // confirmed deletion on the cleanup screen.
        let deleted = delete(
            items: scan().filter { !$0.manualOnly })
        if deleted.count > 0 {
            // The targets changed in a big way: set the
            // recalculation flag for the settings row.
            // A backup alone, or one whose automatic
            // cleanup deleted nothing, does not set it.
            Task { @MainActor in
                CleanupSummaryCenter.shared
                    .markNeedsRecalculation()
            }
        }
        return deleted
    }

    // MARK: - Extracted HTML

    /// One item per registration (shared registrations
    /// once) holding extracted pages whose page data
    /// is still there, on a domain set to discard page
    /// data after extraction. The judgement is per
    /// page, by the page's own host, exactly like the
    /// extraction that would have discarded it; the
    /// contents and base pages are included like any
    /// other page holding a body text file. A group
    /// whose registrations are all deletion-pending
    /// is not listed: undoing the deletion must bring
    /// the site back whole. Listed only while the
    /// sites unit is readable (the caller checks),
    /// like the orphaned saved pages.
    private static func extractedHTMLItems(
        unreadableSiteKeys: Set<String>,
        hasUnknownRegisteredURLKey: Bool
    ) -> [CleanupItem] {
        // A registration whose row cannot be read
        // might share these saved pages, and whether
        // its group is deletion-pending or on a
        // discard domain cannot be judged from the
        // readable registrations alone. Groups it
        // could belong to are not listed; when its
        // key cannot be judged at all, none are.
        guard !hasUnknownRegisteredURLKey else { return [] }
        let settings = NovelStore.storedSettings()
        guard settings.domains.contains(where: {
            settings.domainSettings[$0]?
                .discardsPageDataAfterExtraction == true
        }) else { return [] }
        let data = CoreDatabase.loadLinkData()
        // Group registrations sharing saved pages (the
        // same registered URL) so their pages are
        // judged and counted once, under the first
        // registration that is not deletion-pending.
        var groups: [[LinkItem]] = []
        var groupIndexByKey: [String: Int] = [:]
        for site in data.items
            + data.deletionPendingItems {
            let key = site.url.map {
                PageArchiveStore
                    .normalizedRegisteredURLKey($0)
            } ?? site.id.uuidString
            if let index = groupIndexByKey[key] {
                groups[index].append(site)
            } else {
                groupIndexByKey[key] = groups.count
                groups.append([site])
            }
        }
        var items: [CleanupItem] = []
        for group in groups {
            let groupKey = group.first.flatMap { site in
                site.url.map {
                    PageArchiveStore
                        .normalizedRegisteredURLKey($0)
                }
            }
            guard groupKey.map(
                    unreadableSiteKeys.contains) != true,
                  let representative = group.first(
                where: { $0.deletionPendingAt == nil }),
                // Only novel-domain registrations can
                // hold extracted pages; other sites'
                // folders are never scanned for this.
                settings.registeredDomain(
                    forHost: representative.url?.host)
                    != nil
            else { continue }
            let pages = PageArchiveStore
                .extractedHTMLPages(
                    itemID: representative.id,
                    registeredURL: representative.url)
                .filter { page in
                    settings.domainSettings(
                        forHost: page.url.host)
                        .discardsPageDataAfterExtraction
                }
            guard !pages.isEmpty else { continue }
            let key = representative.url.map {
                PageArchiveStore
                    .normalizedRegisteredURLKey($0)
            } ?? representative.id.uuidString
            items.append(CleanupItem(
                id: "extractedHTML-" + key,
                kind: .extractedHTML,
                title: representative.title,
                detail: "\(pages.count)話分",
                bytes: pages.reduce(Int64(0)) {
                    $0 + $1.bytes
                },
                date: pages.map(\.savedAt).max(),
                urls: pages.map(\.url),
                fileURL: pages.first?.archiveURL,
                dirURL: nil,
                thumbnailFileURL: nil,
                savedPages: pages.map { page in
                    CleanupSavedPage(
                        url: page.url,
                        archiveURL: page.archiveURL,
                        savedAt: page.savedAt)
                },
                pageCount: pages.count,
                deletionURLs: [],
                siteID: representative.id,
                registeredURLString:
                    representative.urlString))
        }
        return items
    }

    // MARK: - Saved pages

    private static func orphanedSavedPages(
        referencedSiteIDs: Set<UUID>,
        referencedRegisteredURLKeys: Set<String>,
        hasUnknownRegisteredURLKey: Bool
    ) -> [CleanupItem] {
        // Older-layout and development-form saved data
        // is left exactly as it is, never deleted on
        // its own; it is listed here only when its
        // site no longer exists, like any other
        // orphaned group, for the user's own deletion.
        // Catalogue rows for sites that no longer exist, grouped
        // by site. Normally finalising a deletion removes them
        // with the files; a group left behind here is offered
        // for deletion like the files are.
        var catalogBySite: [UUID: [SavedPageCatalogEntry]] = [:]
        for entry in CoreDatabase.savedPageCatalog()
        where !referencedSiteIDs.contains(entry.siteID) {
            catalogBySite[entry.siteID, default: []].append(entry)
        }
        guard let directory = applicationSupportDirectory?
            .appendingPathComponent("PageArchives", isDirectory: true),
              let entries = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey])
        else {
            return catalogBySite.map { siteID, catalog in
                catalogOnlySavedPageItem(siteID: siteID, catalog: catalog)
            }
        }

        var items: [CleanupItem] = []
        var fileSiteIDs: Set<UUID> = []
        // Legacy one-archive-per-site files, grouped by site ID so
        // an archive and its metadata are one cleanup item.
        var legacyFiles: [UUID: [URL]] = [:]

        for entry in entries {
            let isDirectory = (try? entry.resourceValues(
                forKeys: [.isDirectoryKey]))?.isDirectory == true
            if isDirectory {
                guard let siteID = UUID(uuidString: entry.lastPathComponent),
                      !referencedSiteIDs.contains(siteID)
                else { continue }
                fileSiteIDs.insert(siteID)
                items.append(savedPageGroupItem(
                    siteID: siteID, dirURL: entry,
                    catalog: catalogBySite[siteID] ?? []))
            } else {
                let baseName = entry.deletingPathExtension().lastPathComponent
                guard let siteID = UUID(uuidString: baseName),
                      !referencedSiteIDs.contains(siteID),
                      ["webarchive", "json"].contains(
                        entry.pathExtension.lowercased())
                else { continue }
                legacyFiles[siteID, default: []].append(entry)
            }
        }
        for (siteID, files) in legacyFiles {
            fileSiteIDs.insert(siteID)
            items.append(legacySavedPageItem(siteID: siteID, files: files))
        }
        // Shared saved-page groups no registration
        // references any more (a deletion that could not
        // finish, or the older removal that kept the
        // shared body). Listed for the user's own
        // confirmed deletion only, never for the automatic
        // after-backup cleanup. Catalogue rows for the
        // recorded owners go with the group; rows whose
        // pages are in the group join it too, so deleting
        // the group does not leave catalogue orphans
        // behind to be listed again.
        // Shared groups are judged by registered-URL
        // key: when a stored site's key cannot be
        // judged, a shared group might be its, so no
        // shared group is listed. Per-site groups
        // above are judged by raw site ID and stay.
        let sharedGroups = hasUnknownRegisteredURLKey
            ? []
            : PageArchiveStore.orphanedSharedDirectories(
                referencedSiteIDs: referencedSiteIDs,
                referencedRegisteredURLKeys:
                    referencedRegisteredURLKeys)
        for group in sharedGroups {
            var catalogSiteIDs = group.ownerSiteIDs.filter {
                catalogBySite[$0] != nil
            }
            var catalog = catalogSiteIDs.flatMap {
                catalogBySite[$0] ?? []
            }
            let item = savedPageGroupItem(
                siteID: group.ownerSiteIDs.first,
                dirURL: group.directory,
                catalog: catalog,
                id: "savedPages-shared-"
                    + group.directory.lastPathComponent,
                catalogSiteIDs: catalogSiteIDs,
                manualOnly: true,
                titleURL: group.registeredURL)
            let pageKeys = Set(item.savedPages.map {
                PageArchiveStore.normalizedPageKey($0.url)
            })
            for (siteID, rows) in catalogBySite
            where !fileSiteIDs.contains(siteID)
                && !catalogSiteIDs.contains(siteID)
                && rows.contains(where: {
                    pageKeys.contains($0.normalizedURL)
                }) {
                catalogSiteIDs.append(siteID)
                catalog += rows
            }
            for siteID in catalogSiteIDs {
                fileSiteIDs.insert(siteID)
            }
            if catalogSiteIDs == item.catalogSiteIDs {
                items.append(item)
            } else {
                items.append(savedPageGroupItem(
                    siteID: group.ownerSiteIDs.first,
                    dirURL: group.directory,
                    catalog: catalog,
                    id: item.id,
                    catalogSiteIDs: catalogSiteIDs,
                    manualOnly: true,
                    titleURL: group.registeredURL))
            }
        }
        for (siteID, catalog) in catalogBySite
        where !fileSiteIDs.contains(siteID) {
            items.append(catalogOnlySavedPageItem(
                siteID: siteID, catalog: catalog))
        }
        return items
    }

    /// A saved-page group whose files are already gone and only
    /// catalogue rows remain.
    private static func catalogOnlySavedPageItem(
        siteID: UUID, catalog: [SavedPageCatalogEntry]
    ) -> CleanupItem {
        let savedPages = catalog.compactMap { entry -> CleanupSavedPage? in
            guard let url = URL(string: entry.urlString) else { return nil }
            return CleanupSavedPage(
                url: url, archiveURL: nil, savedAt: entry.savedAt)
        }.sorted { $0.url.absoluteString < $1.url.absoluteString }
        return CleanupItem(
            id: "savedPages-catalog-\(siteID.uuidString)",
            kind: .savedPages,
            title: savedPages.first?.url.host ?? "保存ページ",
            detail: savedPageDetail(
                pageCount: catalog.count,
                firstURL: savedPages.first?.url),
            bytes: catalog.reduce(Int64(0)) {
                $0 + $1.byteCount + $1.extractedByteCount
            },
            date: catalog.map(\.savedAt).max(),
            urls: savedPages.map(\.url),
            fileURL: nil,
            dirURL: nil,
            thumbnailFileURL: nil,
            savedPages: savedPages,
            pageCount: catalog.count,
            deletionURLs: [],
            siteID: siteID)
    }

    private static func savedPageGroupItem(
        siteID: UUID?, dirURL: URL,
        catalog: [SavedPageCatalogEntry] = [],
        id: String? = nil,
        catalogSiteIDs: [UUID] = [],
        manualOnly: Bool = false,
        titleURL: URL? = nil
    ) -> CleanupItem {
        let summary = PageArchiveStore
            .savedPageGroupSummary(in: dirURL)
        let files = PageArchiveStore.regularFiles(under: dirURL)
        var savedPages = summary.pages.map { page in
            CleanupSavedPage(
                url: page.url,
                archiveURL: page.archiveURL,
                savedAt: page.savedAt)
        }
        let archiveCount = summary.archiveCount
        var latestDate = summary.latestSavedAt
        // Pages the catalogue knows but whose metadata file is
        // gone still show in the preview list.
        let knownKeys = Set(savedPages.map {
            PageArchiveStore.normalizedPageKey($0.url)
        })
        for entry in catalog
        where !knownKeys.contains(entry.normalizedURL) {
            guard let url = URL(string: entry.urlString) else { continue }
            let archiveURL = files.first {
                $0.lastPathComponent == entry.fileName
            } ?? dirURL.appendingPathComponent(entry.fileName)
            savedPages.append(CleanupSavedPage(
                url: url,
                archiveURL: FileManager.default.fileExists(
                    atPath: archiveURL.path) ? archiveURL : nil,
                savedAt: entry.savedAt))
            latestDate = maxDate(latestDate, entry.savedAt)
        }
        savedPages.sort { $0.url.absoluteString < $1.url.absoluteString }
        let pageCount = max(archiveCount, savedPages.count)
        let bytes = files.reduce(Int64(0)) {
            $0 + PageArchiveStore.fileByteCount($1)
        }
        let date = latestDate ?? files.compactMap(modificationDate).max()
        return CleanupItem(
            id: id ?? "savedPages-dir-"
                + (siteID?.uuidString ?? dirURL.lastPathComponent),
            kind: .savedPages,
            title: titleURL?.host
                ?? savedPages.first?.url.host ?? "保存ページ",
            detail: savedPageDetail(
                pageCount: pageCount,
                firstURL: titleURL ?? savedPages.first?.url),
            bytes: bytes,
            date: date,
            urls: savedPages.map(\.url),
            fileURL: savedPages.compactMap(\.archiveURL).first,
            dirURL: dirURL,
            thumbnailFileURL: nil,
            savedPages: savedPages,
            pageCount: pageCount,
            deletionURLs: [dirURL],
            siteID: siteID,
            catalogSiteIDs: catalogSiteIDs,
            manualOnly: manualOnly)
    }

    private static func legacySavedPageItem(
        siteID: UUID, files: [URL]
    ) -> CleanupItem {
        var savedPages: [CleanupSavedPage] = []
        var latestDate: Date?
        let archiveURL = files.first {
            $0.pathExtension.lowercased() == "webarchive"
        }
        for file in files where file.pathExtension.lowercased() == "json" {
            guard let metadata = PageArchiveStore
                    .legacySavedPageMetadata(at: file)
            else { continue }
            savedPages.append(CleanupSavedPage(
                url: metadata.url,
                archiveURL: archiveURL,
                savedAt: metadata.savedAt))
            latestDate = maxDate(latestDate, metadata.savedAt)
        }
        let pageCount = archiveURL == nil ? savedPages.count : 1
        return CleanupItem(
            id: "savedPages-legacy-\(siteID.uuidString)",
            kind: .savedPages,
            title: savedPages.first?.url.host ?? "保存ページ",
            detail: savedPageDetail(
                pageCount: pageCount, firstURL: savedPages.first?.url),
            bytes: files.reduce(Int64(0)) {
                $0 + PageArchiveStore.fileByteCount($1)
            },
            date: latestDate ?? files.compactMap(modificationDate).max(),
            urls: savedPages.map(\.url),
            fileURL: archiveURL,
            dirURL: nil,
            thumbnailFileURL: nil,
            savedPages: savedPages,
            pageCount: pageCount,
            deletionURLs: files,
            siteID: siteID)
    }

    private static func savedPageDetail(
        pageCount: Int, firstURL: URL?
    ) -> String {
        var parts = ["\(pageCount)ページ"]
        if let firstURL {
            parts.append(firstURL.absoluteString)
        }
        return parts.joined(separator: "・")
    }

    // MARK: - Photos

    private static func orphanedPhotos(
        kind: CleanupItem.Kind,
        directoryName: String,
        referencedNames: Set<String>
    ) -> [CleanupItem] {
        guard let directory = applicationSupportDirectory?
            .appendingPathComponent(directoryName, isDirectory: true),
              let entries = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey])
        else { return [] }

        return entries.compactMap { entry in
            guard (try? entry.resourceValues(
                    forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  !referencedNames.contains(entry.lastPathComponent)
            else { return nil }
            return CleanupItem(
                id: "\(kind.rawValue)-\(entry.path)",
                kind: kind,
                title: entry.lastPathComponent,
                detail: kind.label,
                bytes: PageArchiveStore.fileByteCount(entry),
                date: modificationDate(entry),
                urls: [],
                fileURL: entry,
                dirURL: nil,
                thumbnailFileURL: entry,
                savedPages: [],
                pageCount: 0,
                deletionURLs: [entry])
        }
    }

    // MARK: - File helpers

    private static var applicationSupportDirectory: URL? {
        StartupGuard.applicationSupportDirectory
    }

    private static func modificationDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate
    }

    private static func maxDate(_ lhs: Date?, _ rhs: Date) -> Date {
        guard let lhs else { return rhs }
        return max(lhs, rhs)
    }
}

/// The one holder of the お掃除確認 count / size shown
/// in 設定→データ, outside the screen so the result
/// and the recalculation flag survive closing the
/// settings. The flag starts at 1. Opening the data
/// tab starts a background calculation only while the
/// flag is 1 (clearing it first); scrolling the row
/// in and out only checks the flag. Entrances that
/// change the targets in a big way (automatic cleanup
/// after a backup actually deleting, deletion or
/// pending-cancel on the cleanup screen, clearing all
/// saved pages, a restore) set the flag back to 1 and
/// do nothing else: while the data tab is open the
/// calculation starts at once, otherwise it waits
/// until the data tab is opened again. A flag set
/// while a calculation is running makes it calculate
/// once more after finishing, so a result from before
/// the change never stands. The scan itself runs off
/// the main thread; only the result is written here,
/// on the main actor, and the row redraws from it.
@MainActor
final class CleanupSummaryCenter: ObservableObject {
    static let shared = CleanupSummaryCenter()

    @Published private(set) var summary: OrphanCleanup.Summary?
    @Published private(set) var isCalculating = false

    private var needsRecalculation = true
    private var isDataTabOpen = false

    private init() {}

    /// The data tab (or its お掃除確認 row) appeared:
    /// watch the flag while it is open, and calculate
    /// now if the flag is set.
    func dataTabAppeared() {
        isDataTabOpen = true
        startIfNeeded()
    }

    /// The data tab closed, or the cleanup screen
    /// opened over it: a flag set from here waits
    /// until the data tab appears again, so the
    /// cleanup screen's own scan is not doubled.
    func dataTabDisappeared() {
        isDataTabOpen = false
    }

    func markNeedsRecalculation() {
        needsRecalculation = true
        if isDataTabOpen {
            startIfNeeded()
        }
    }

    func startIfNeeded() {
        guard needsRecalculation, !isCalculating
        else { return }
        needsRecalculation = false
        isCalculating = true
        Task { @MainActor in
            let result = await OrphanCleanup
                .summaryInBackground()
            summary = result
            isCalculating = false
            // The flag may have been set again while
            // this calculation ran.
            startIfNeeded()
        }
    }
}

// MARK: - Cleanup screen

/// お掃除確認: review orphaned saved pages and photos one by one
/// before deleting them. Deleting always asks first, and the
/// restore warning is shown whatever kinds are listed.
struct CleanupView: View {
    @State private var items: [CleanupItem] = []
    /// True while the orphan scan runs in the
    /// background. The list area shows 「確認中」
    /// instead of the previous list (which a deletion
    /// may just have made stale) and never the
    /// 0-item wording, and the delete / re-check
    /// entrances stay disabled until it finishes.
    @State private var isScanning = false
    /// Saved-page pending entries, listed apart from the
    /// deletion targets: cancelling one is its own
    /// confirmed action, never part of まとめて削除/全削除.
    @State private var pendingEntries: [SavedPagePendingEntry] = []
    @State private var pendingSiteTitles: [UUID: String] = [:]
    @State private var pendingCancelEntry: SavedPagePendingEntry?
    @State private var selectedIDs: Set<String> = []
    @State private var expandedIDs: Set<String> = []
    @State private var pendingDelete: DeleteScope?
    @State private var pointRecordCount = 0
    @State private var prunablePointCount = 0
    @State private var showingPointDeleteConfirm = false
    @State private var preview: Preview?

    private enum DeleteScope: Identifiable {
        case selected
        case all

        var id: String {
            switch self {
            case .selected: return "selected"
            case .all: return "all"
            }
        }
    }

    private enum Preview: Identifiable {
        case savedPage(CleanupSavedPage)
        case photo(CleanupItem)

        var id: String {
            switch self {
            case .savedPage(let page):
                return "page-\(page.url.absoluteString)"
            case .photo(let item):
                return "photo-\(item.id)"
            }
        }
    }

    private var selectedItems: [CleanupItem] {
        items.filter { selectedIDs.contains($0.id) }
    }

    @ViewBuilder
    private var pendingSection: some View {
        if !pendingEntries.isEmpty {
            Section {
                ForEach(pendingEntries) { entry in
                    pendingRow(for: entry)
                }
            } header: {
                Text("保存待ち")
            } footer: {
                Text("保存できていないページです。取得できる機会に自動で取り直します。3回以上失敗した分と、対応するサイトが無い分はお掃除対象の件数に入ります。対応するサイトが無い分は自動では消えません。")
            }
        }
    }

    var body: some View {
        List {
            Section {
                Label(
                    "別のバックアップをリストアすれば必要になる可能性があります。削除すると、その保存ページや写真は戻せません。",
                    systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }

            Section("ポイント記録") {
                Text("精算済みの付与記録 \(pointRecordCount)件のうち、残す日数を過ぎた分は\(prunablePointCount)件です。未精算のウィジェット／Watch操作はここには入らず、消えません。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("古いポイント記録をまとめて消す") {
                    showingPointDeleteConfirm = true
                }
                .disabled(prunablePointCount == 0 || isScanning)
            }

            pendingSection

            if isScanning {
                Section {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("確認中")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if items.isEmpty {
                Section {
                    Text("消せる保存ページや写真はありません。")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    HStack {
                        Button("まとめて削除（\(selectedItems.count)件）") {
                            pendingDelete = .selected
                        }
                        .buttonStyle(.borderless)
                        .disabled(selectedItems.isEmpty || isScanning)
                        Spacer()
                        Button("全削除", role: .destructive) {
                            pendingDelete = .all
                        }
                        .buttonStyle(.borderless)
                        .disabled(isScanning)
                    }
                } footer: {
                    Text("全部で\(items.count)件・\(byteText(items.reduce(Int64(0)) { $0 + $1.bytes }))あります。")
                }

                ForEach(CleanupItem.Kind.allCases, id: \.rawValue) { kind in
                    let kindItems = items.filter { $0.kind == kind }
                    if !kindItems.isEmpty {
                        Section(kind.label) {
                            ForEach(kindItems) { item in
                                row(for: item)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("お掃除確認")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("再確認") { reload() }
                    .disabled(isScanning)
            }
        }
        .onAppear {
            // While this screen is open, a recalculation
            // flag set by a deletion here waits until
            // the data tab appears again, so this
            // screen's own scan is not doubled.
            CleanupSummaryCenter.shared.dataTabDisappeared()
            reload()
        }
        .confirmationDialog(
            deleteConfirmationTitle,
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("削除する", role: .destructive) {
                performPendingDelete()
            }
            Button("キャンセル", role: .cancel) {
                pendingDelete = nil
            }
        } message: {
            Text(deleteConfirmationMessage)
        }
        .confirmationDialog(
            "保存待ちをやめますか？",
            isPresented: Binding(
                get: { pendingCancelEntry != nil },
                set: { if !$0 { pendingCancelEntry = nil } }),
            titleVisibility: .visible
        ) {
            Button("保存待ちをやめる", role: .destructive) {
                if let entry = pendingCancelEntry {
                    SavedPagePendingStore.remove(id: entry.id)
                    CleanupSummaryCenter.shared
                        .markNeedsRecalculation()
                }
                pendingCancelEntry = nil
                reload()
                NotificationCenter.default.post(
                    name: Notification.Name(
                        "pocketLink.notificationsChanged"),
                    object: nil)
            }
            Button("キャンセル", role: .cancel) {
                pendingCancelEntry = nil
            }
        } message: {
            if let entry = pendingCancelEntry {
                Text("「\(pendingSiteTitle(for: entry))」のこのページは保存されなくなります。\n\(entry.urlString)")
            }
        }
        .confirmationDialog(
            "古いポイント記録\(prunablePointCount)件を消しますか？",
            isPresented: $showingPointDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("消す", role: .destructive) {
                _ = RewardPointsStore().pruneSettledAwards()
                reload()
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("ポイント残高と解放済みのものは変わりません。")
        }
        .sheet(item: $preview) { preview in
            previewView(for: preview)
        }
    }

    // MARK: Rows

    private func pendingSiteTitle(
        for entry: SavedPagePendingEntry
    ) -> String {
        pendingSiteTitles[entry.siteID] ?? entry.siteTitle
    }

    private func pendingRow(
        for entry: SavedPagePendingEntry
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.title3)
                .foregroundStyle(
                    entry.failureCount >= 3
                        ? Color.orange : Color.secondary)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(pendingSiteTitle(for: entry))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(entry.urlString)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(pendingSiteTitles[entry.siteID] == nil
                     ? "対応するサイトがありません"
                     : entry.failureCount > 0
                     ? "失敗\(entry.failureCount)回"
                     : "まだ取得できていません")
                    .font(.footnote)
                    .foregroundStyle(
                        entry.failureCount >= 3
                            || pendingSiteTitles[entry.siteID] == nil
                            ? Color.orange : Color.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("やめる", role: .destructive) {
                pendingCancelEntry = entry
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isScanning)
        }
        .padding(.vertical, 2)
    }

    private func row(for item: CleanupItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Button {
                    toggleSelection(of: item)
                } label: {
                    Image(systemName: selectedIDs.contains(item.id)
                          ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selectedIDs.contains(item.id)
                                         ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    selectedIDs.contains(item.id) ? "選択を外す" : "選択する")

                if item.kind == .taskPhoto || item.kind == .dailyPhoto {
                    thumbnail(for: item)
                }

                Button {
                    activate(item)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(detailText(for: item))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                if item.kind == .savedPages
                    || item.kind == .extractedHTML {
                    Image(systemName: expandedIDs.contains(item.id)
                          ? "chevron.up" : "chevron.down")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if item.kind == .savedPages
                || item.kind == .extractedHTML,
               expandedIDs.contains(item.id) {
                savedPageList(for: item)
            }
        }
        .padding(.vertical, 2)
    }

    private func savedPageList(for item: CleanupItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if item.savedPages.isEmpty {
                Text("URLの記録がありません。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(item.savedPages) { page in
                    Button {
                        preview = .savedPage(page)
                    } label: {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "doc.text")
                                .font(.footnote)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(page.url.absoluteString)
                                    .font(.footnote)
                                    .multilineTextAlignment(.leading)
                                if let savedAt = page.savedAt {
                                    Text("保存：\(dateText(savedAt))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.leading, 36)
    }

    private func thumbnail(for item: CleanupItem) -> some View {
        Group {
            if let fileURL = item.thumbnailFileURL,
               let image = UIImage(contentsOfFile: fileURL.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 48, height: 48)
        .background(Color.secondary.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func detailText(for item: CleanupItem) -> String {
        var parts: [String] = []
        if item.kind == .savedPages {
            parts.append("\(item.pageCount)ページ")
            if let firstURL = item.urls.first {
                parts.append(firstURL.absoluteString)
            }
        }
        if item.kind == .extractedHTML {
            parts.append("\(item.pageCount)話分")
        }
        parts.append(byteText(item.bytes))
        if let date = item.date {
            parts.append(dateText(date))
        }
        return parts.joined(separator: "・")
    }

    // MARK: Actions

    private func activate(_ item: CleanupItem) {
        switch item.kind {
        case .savedPages, .extractedHTML:
            if expandedIDs.contains(item.id) {
                expandedIDs.remove(item.id)
            } else {
                expandedIDs.insert(item.id)
            }
        case .taskPhoto, .dailyPhoto:
            preview = .photo(item)
        }
    }

    private func toggleSelection(of item: CleanupItem) {
        if selectedIDs.contains(item.id) {
            selectedIDs.remove(item.id)
        } else {
            selectedIDs.insert(item.id)
        }
    }

    /// The confirmation wording: the restore warning
    /// always, plus what deleting extracted HTML
    /// means when it is among the targets.
    private var deleteConfirmationMessage: String {
        let targets: [CleanupItem]
        switch pendingDelete {
        case .selected: targets = selectedItems
        case .all: targets = items
        case nil: targets = []
        }
        var message =
            "別のバックアップをリストアすれば必要になる可能性があります。削除した保存ページや写真は戻せません。"
        if targets.contains(where: {
            $0.kind == .extractedHTML
        }) {
            message +=
                "抽出済みHTMLを消すと、本文テキストは残りますがページ表示に戻れなくなります。サイトから取り直せない場合があります。"
        }
        return message
    }

    private var deleteConfirmationTitle: String {
        switch pendingDelete {
        case .selected:
            return "選択した\(selectedItems.count)件を削除しますか？"
        case .all:
            return "全部（\(items.count)件）を削除しますか？"
        case nil:
            return "削除しますか？"
        }
    }

    private func performPendingDelete() {
        let targets: [CleanupItem]
        switch pendingDelete {
        case .selected: targets = selectedItems
        case .all: targets = items
        case nil: targets = []
        }
        pendingDelete = nil
        guard !targets.isEmpty else { return }
        let deleted = OrphanCleanup.delete(items: targets)
        if deleted.count > 0 {
            CleanupSummaryCenter.shared
                .markNeedsRecalculation()
        }
        reload()
        // Cleanup targets changed, so reminder conditions are
        // judged again by the foreground refresh.
        NotificationCenter.default.post(
            name: Notification.Name("pocketLink.notificationsChanged"),
            object: nil)
    }

    private func reload() {
        // The points counts stay on this thread:
        // RewardPointsStore is main-actor state, and
        // reading it is a database row, not a folder
        // scan. The pending list and the site titles
        // are likewise one stored value and one query.
        // Only the orphan scan, which opens every
        // site's saved-page folder, runs in the
        // background.
        let points = RewardPointsStore()
        pointRecordCount = points.settledAwardCount
        prunablePointCount = points.prunableAwardKeys.count
        // Entries whose site no longer exists stay listed
        // here; only the user cancels them.
        pendingEntries = SavedPagePendingStore.sortedForCleanup(
            SavedPagePendingStore.all())
        // Raw titles, so a pending entry for a site
        // whose payload cannot be read is not shown
        // as having no site.
        pendingSiteTitles = CoreDatabase
            .cleanupSiteReferences()?.titles ?? [:]
        // A scan already running is the newest one
        // this screen asked for: the delete entrances
        // are disabled while it runs, so nothing on
        // this screen can make its result stale, and
        // a second scan would only queue behind the
        // same locks. Its result is the one applied.
        guard !isScanning else { return }
        isScanning = true
        // The previous list goes away while scanning
        // (the area shows 「確認中」), so a list a
        // deletion just made stale is never shown as
        // current. Selection and expansion survive
        // and are intersected with the new list, as
        // before.
        items = []
        Task { @MainActor in
            let scanned = await OrphanCleanup
                .scanInBackground()
            items = scanned
            let currentIDs = Set(items.map(\.id))
            selectedIDs.formIntersection(currentIDs)
            expandedIDs.formIntersection(currentIDs)
            isScanning = false
        }
    }

    // MARK: Preview

    @ViewBuilder
    private func previewView(for target: Preview) -> some View {
        NavigationStack {
            Group {
                switch target {
                case .savedPage(let page):
                    if let archiveURL = page.archiveURL,
                       let data = try? Data(contentsOf: archiveURL),
                       !data.isEmpty {
                        CleanupSavedPageWebView(
                            data: data, baseURL: page.url)
                    } else {
                        VStack(spacing: 12) {
                            Text("保存ページを開けませんでした。")
                            Text(page.url.absoluteString)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        .padding()
                    }
                case .photo(let item):
                    if let fileURL = item.thumbnailFileURL ?? item.fileURL,
                       let image = UIImage(contentsOfFile: fileURL.path) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .padding()
                    } else {
                        Text("写真を開けませんでした。")
                            .padding()
                    }
                }
            }
            .navigationTitle(previewTitle(for: target))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { preview = nil }
                }
            }
        }
    }

    private func previewTitle(for target: Preview) -> String {
        switch target {
        case .savedPage(let page):
            return page.url.host ?? "保存ページ"
        case .photo(let item):
            return item.kind.label
        }
    }

    private func byteText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func dateText(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}

/// Minimal read-only viewer for one saved web archive.
private struct CleanupSavedPageWebView: UIViewRepresentable {
    var data: Data
    var baseURL: URL

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.load(
            data,
            mimeType: "application/x-webarchive",
            characterEncodingName: "utf-8",
            baseURL: baseURL)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}
