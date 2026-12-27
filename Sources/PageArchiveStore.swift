import Foundation

/// Saves loaded pages as web archives in the app's own storage, one
/// archive per page (episode), grouped by site. A novel has many
/// pages; an ordinary site simply has one. Pages therefore never
/// overwrite each other: the TOP and an episode, or two episodes,
/// are separate saved pages, and a novel's total episode count is
/// the number of saved episode pages.
///
/// WKWebView's automatic HTTP cache is not guaranteed to survive
/// (especially for pages loaded only for checking), so offline
/// display must not rely on it.
///
/// The archive bodies stay as files; the catalogue (site, URL,
/// file name, saved dates, ETag / Last-Modified, byte count) is
/// centre data in the SQLite database and is kept in step with
/// the files on every save and removal below. The small metadata
/// JSON beside each archive remains as the file-side record the
/// catalogue is rebuilt from during migration.
enum PageArchiveStore {
    private struct Metadata: Codable {
        var url: String
        var savedAt: Date
        /// When this page was first saved. Saved-page order (and so
        /// episode numbers) follows this, not the latest refresh.
        var firstSavedAt: Date?
        var etag: String?
        var lastModified: String?
    }

    private static let maxBytes = 20 * 1024 * 1024
    /// Recursive: catalogue sync can trigger migration, which
    /// scans these same files through `catalogEntriesFromFiles`
    /// on the same thread.
    private static let lock = NSRecursiveLock()

    /// Catalogue writes never create the database before the
    /// first-launch flow, and never write into a database the
    /// startup check is protecting. The files themselves keep
    /// their existing behaviour either way; a later migration
    /// rebuilds the catalogue from them.
    private static var canSyncCatalog: Bool {
        !StartupGuard.isProtected("sites")
            && (CoreDatabase.databaseExists
                || CoreDatabase.legacyDataExists)
    }

    static var directory: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("PageArchives", isDirectory: true)
    }

    private static func itemDirectory(for itemID: UUID) -> URL? {
        directory?.appendingPathComponent(itemID.uuidString, isDirectory: true)
    }

    /// Identity of a page within a site: scheme/host/path/query,
    /// without the fragment, and without a trailing slash, so the
    /// registered URL and the final URL after a redirect still
    /// match for ordinary sites.
    static func normalizedPageKey(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString
        }
        components.fragment = nil
        if let scheme = components.scheme { components.scheme = scheme.lowercased() }
        if let host = components.host { components.host = host.lowercased() }
        var path = components.path
        if path.count > 1, path.hasSuffix("/") {
            path.removeLast()
            components.path = path
        }
        return components.string ?? url.absoluteString
    }

    private static func pageFileName(for url: URL) -> String {
        // FNV-1a over the normalized URL, plus its length. The
        // metadata next to the archive records the exact URL, and
        // load() matches on that, so a hash collision would only
        // ever show the page whose metadata matches.
        let key = normalizedPageKey(url)
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16) + "-" + String(key.utf8.count)
    }

    private static func archiveURL(for itemID: UUID, pageURL: URL) -> URL? {
        itemDirectory(for: itemID)?.appendingPathComponent("\(pageFileName(for: pageURL)).webarchive")
    }

    private static func metadataURL(for itemID: UUID, pageURL: URL) -> URL? {
        itemDirectory(for: itemID)?.appendingPathComponent("\(pageFileName(for: pageURL)).json")
    }

    // MARK: - Legacy (one archive per site) migration

    private static func legacyArchiveURL(for itemID: UUID) -> URL? {
        directory?.appendingPathComponent("\(itemID.uuidString).webarchive")
    }

    private static func legacyMetadataURL(for itemID: UUID) -> URL? {
        directory?.appendingPathComponent("\(itemID.uuidString).json")
    }

    /// Moves a pre-6.22 single archive into the page-unit layout as
    /// that page, keeping its saved date. Caller must hold the lock.
    private static func migrateLegacyLocked(itemID: UUID) {
        guard let legacyArchive = legacyArchiveURL(for: itemID),
              let legacyMetadata = legacyMetadataURL(for: itemID),
              FileManager.default.fileExists(atPath: legacyArchive.path),
              let metadataData = try? Data(contentsOf: legacyMetadata),
              let metadata = try? JSONDecoder().decode(Metadata.self, from: metadataData),
              let pageURL = URL(string: metadata.url),
              let itemDir = itemDirectory(for: itemID),
              let archiveURL = archiveURL(for: itemID, pageURL: pageURL),
              let metadataURL = metadataURL(for: itemID, pageURL: pageURL) else { return }
        do {
            try FileManager.default.createDirectory(at: itemDir, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: archiveURL.path) {
                try FileManager.default.moveItem(at: legacyArchive, to: archiveURL)
                var migrated = metadata
                if migrated.firstSavedAt == nil { migrated.firstSavedAt = metadata.savedAt }
                if let encoded = try? JSONEncoder().encode(migrated) {
                    try? encoded.write(to: metadataURL, options: .atomic)
                }
            } else {
                try? FileManager.default.removeItem(at: legacyArchive)
            }
            try? FileManager.default.removeItem(at: legacyMetadata)
        } catch {
            // Leave the legacy files in place; load() still finds them
            // through this migration on the next attempt.
        }
    }

    // MARK: - Save / load

    /// Writes the archive for this page atomically, replacing only
    /// the same page's previous archive. Failures are ignored so
    /// display and records are never broken.
    static func save(itemID: UUID, pageURL: URL, data: Data,
                     etag: String? = nil, lastModified: String? = nil) {
        guard !data.isEmpty, data.count <= maxBytes,
              let itemDir = itemDirectory(for: itemID),
              let archiveURL = archiveURL(for: itemID, pageURL: pageURL),
              let metadataURL = metadataURL(for: itemID, pageURL: pageURL) else { return }
        lock.lock()
        defer { lock.unlock() }
        migrateLegacyLocked(itemID: itemID)
        do {
            try FileManager.default.createDirectory(at: itemDir, withIntermediateDirectories: true)
            var firstSavedAt = Date()
            var keptETag = etag
            var keptLastModified = lastModified
            if let existingData = try? Data(contentsOf: metadataURL),
               let existing = try? JSONDecoder().decode(Metadata.self, from: existingData) {
                firstSavedAt = existing.firstSavedAt ?? existing.savedAt
                if keptETag == nil { keptETag = existing.etag }
                if keptLastModified == nil { keptLastModified = existing.lastModified }
            }
            try data.write(to: archiveURL, options: .atomic)
            let savedAt = Date()
            let metadata = Metadata(url: pageURL.absoluteString, savedAt: savedAt,
                                    firstSavedAt: firstSavedAt,
                                    etag: keptETag, lastModified: keptLastModified)
            if let encoded = try? JSONEncoder().encode(metadata) {
                try? encoded.write(to: metadataURL, options: .atomic)
            }
            if Self.canSyncCatalog {
                CoreDatabase.upsertSavedPageCatalog(
                    SavedPageCatalogEntry(
                        siteID: itemID,
                        urlString: pageURL.absoluteString,
                        normalizedURL: normalizedPageKey(pageURL),
                        fileName: archiveURL.lastPathComponent,
                        savedAt: savedAt,
                        firstSavedAt: firstSavedAt,
                        etag: keptETag,
                        lastModified: keptLastModified,
                        byteCount: Int64(data.count)))
            }
        } catch {
            // Keep the previous archive if the write failed midway.
        }
    }

    /// All saved pages of a site, in first-saved order, without
    /// reading the archive bodies. Caller must hold the lock.
    private struct SavedPage {
        var archiveURL: URL
        var pageURL: URL
        var firstSavedAt: Date
        var savedAt: Date
        var etag: String?
        var lastModified: String?
    }

    private static func savedPagesLocked(itemID: UUID) -> [SavedPage] {
        migrateLegacyLocked(itemID: itemID)
        guard let itemDir = itemDirectory(for: itemID),
              let files = try? FileManager.default.contentsOfDirectory(at: itemDir, includingPropertiesForKeys: nil) else { return [] }
        var pages: [SavedPage] = []
        for file in files where file.pathExtension == "json" {
            guard let metadataData = try? Data(contentsOf: file),
                  let metadata = try? JSONDecoder().decode(Metadata.self, from: metadataData),
                  let pageURL = URL(string: metadata.url) else { continue }
            let archive = file.deletingPathExtension().appendingPathExtension("webarchive")
            guard FileManager.default.fileExists(atPath: archive.path) else { continue }
            pages.append(SavedPage(
                archiveURL: archive, pageURL: pageURL,
                firstSavedAt: metadata.firstSavedAt ?? metadata.savedAt,
                savedAt: metadata.savedAt,
                etag: metadata.etag,
                lastModified: metadata.lastModified))
        }
        return pages.sorted {
            if $0.firstSavedAt != $1.firstSavedAt { return $0.firstSavedAt < $1.firstSavedAt }
            return $0.pageURL.absoluteString < $1.pageURL.absoluteString
        }
    }

    /// Saved page URLs of a site, in first-saved order.
    static func savedPageURLs(itemID: UUID) -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return savedPagesLocked(itemID: itemID).map(\.pageURL)
    }

    /// Catalogue entries rebuilt from the files on disk, for the
    /// named sites only. Migration uses this to fill the
    /// database catalogue; pages of sites that no longer exist
    /// stay orphan files for the cleanup screen, exactly as
    /// before. Legacy one-archive-per-site files of a named site
    /// are moved into the page-unit layout first, as on load.
    static func catalogEntriesFromFiles(
        validSiteIDs: Set<UUID>
    ) -> [SavedPageCatalogEntry] {
        lock.lock()
        defer { lock.unlock() }
        var entries: [SavedPageCatalogEntry] = []
        for siteID in validSiteIDs {
            for page in savedPagesLocked(itemID: siteID) {
                let byteCount = Int64(
                    (try? page.archiveURL.resourceValues(
                        forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                entries.append(SavedPageCatalogEntry(
                    siteID: siteID,
                    urlString: page.pageURL.absoluteString,
                    normalizedURL: normalizedPageKey(page.pageURL),
                    fileName: page.archiveURL.lastPathComponent,
                    savedAt: page.savedAt,
                    firstSavedAt: page.firstSavedAt,
                    etag: page.etag,
                    lastModified: page.lastModified,
                    byteCount: byteCount))
            }
        }
        return entries.sorted {
            if $0.siteID != $1.siteID {
                return $0.siteID.uuidString < $1.siteID.uuidString
            }
            if $0.firstSavedAt != $1.firstSavedAt {
                return $0.firstSavedAt < $1.firstSavedAt
            }
            return $0.normalizedURL < $1.normalizedURL
        }
    }

    // MARK: - Backup / restore

    /// One saved page as a full backup carries it: the
    /// archive file itself plus everything needed to put it
    /// back (site, page URL, saved dates, update-check
    /// validators). Only complete pages (archive and
    /// metadata together, the same definition `load` uses)
    /// are listed; an incomplete file is not a usable saved
    /// page and stays for the cleanup confirmation.
    struct BackupPageInfo {
        var siteID: UUID
        var pageURL: URL
        var archiveURL: URL
        var fileName: String
        var savedAt: Date
        var firstSavedAt: Date
        var etag: String?
        var lastModified: String?
        var byteCount: Int64
    }

    /// Every saved page currently held, including pages of
    /// deletion-pending and no-longer-registered sites, in
    /// a stable order. A full backup is exactly this set.
    static func backupPageInfos() -> [BackupPageInfo] {
        lock.lock()
        defer { lock.unlock() }
        guard let directory = Self.directory,
              let files = try? FileManager.default
                .contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: [.isDirectoryKey])
        else { return [] }
        var siteIDs: Set<UUID> = []
        for file in files {
            // Site directories, and legacy one-archive files
            // (<siteID>.webarchive) not yet migrated.
            if let id = UUID(
                uuidString: file.deletingPathExtension()
                    .lastPathComponent) {
                siteIDs.insert(id)
            }
        }
        var infos: [BackupPageInfo] = []
        for siteID in siteIDs {
            for page in savedPagesLocked(itemID: siteID) {
                let byteCount = Int64(
                    (try? page.archiveURL.resourceValues(
                        forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                infos.append(BackupPageInfo(
                    siteID: siteID, pageURL: page.pageURL,
                    archiveURL: page.archiveURL,
                    fileName: page.archiveURL.lastPathComponent,
                    savedAt: page.savedAt,
                    firstSavedAt: page.firstSavedAt,
                    etag: page.etag,
                    lastModified: page.lastModified,
                    byteCount: byteCount))
            }
        }
        return infos.sorted {
            if $0.siteID != $1.siteID {
                return $0.siteID.uuidString
                    < $1.siteID.uuidString
            }
            if $0.firstSavedAt != $1.firstSavedAt {
                return $0.firstSavedAt < $1.firstSavedAt
            }
            return normalizedPageKey($0.pageURL)
                < normalizedPageKey($1.pageURL)
        }
    }

    /// A saved page extracted from a backup ZIP and verified
    /// (size and CRC), ready to be put back under
    /// `destinationID` (the restored site, already mapped
    /// by ID or registered URL by the caller).
    struct RestoredSavedPage {
        var destinationID: UUID
        var pageURL: URL
        var stagedArchiveURL: URL
        var savedAt: Date
        var firstSavedAt: Date
        var etag: String?
        var lastModified: String?
        var byteCount: Int64
    }

    /// Replace restore: the held saved pages become exactly
    /// the backup's. The new tree is built beside the
    /// current one and swapped in by renaming directories,
    /// so a failure while building leaves the current pages
    /// untouched, and a failure during the swap puts the
    /// old tree back. The catalogue is rebuilt to match.
    /// Pages for the same destination site and page URL are
    /// kept once (the first), which is how several
    /// registrations of one URL meet the single restored
    /// registration a replace produces.
    static func replaceAllSavedPages(
        with restored: [RestoredSavedPage]
    ) throws {
        guard let directory = Self.directory else {
            throw BackupZipError.writeFailed
        }
        let parent = directory.deletingLastPathComponent()
        let fileManager = FileManager.default
        let newTree = parent.appendingPathComponent(
            ".PageArchives-restore-\(UUID().uuidString)",
            isDirectory: true)
        let oldTree = parent.appendingPathComponent(
            ".PageArchives-old-\(UUID().uuidString)",
            isDirectory: true)
        lock.lock()
        defer { lock.unlock() }
        var placed: [RestoredSavedPage] = []
        do {
            try fileManager.createDirectory(
                at: newTree, withIntermediateDirectories: true)
            var seen: Set<String> = []
            for page in restored {
                let key = page.destinationID.uuidString + "|"
                    + normalizedPageKey(page.pageURL)
                guard seen.insert(key).inserted else { continue }
                let siteDir = newTree.appendingPathComponent(
                    page.destinationID.uuidString,
                    isDirectory: true)
                try fileManager.createDirectory(
                    at: siteDir, withIntermediateDirectories: true)
                let base = pageFileName(for: page.pageURL)
                try fileManager.copyItem(
                    at: page.stagedArchiveURL,
                    to: siteDir.appendingPathComponent(
                        "\(base).webarchive"))
                let metadata = Metadata(
                    url: page.pageURL.absoluteString,
                    savedAt: page.savedAt,
                    firstSavedAt: page.firstSavedAt,
                    etag: page.etag,
                    lastModified: page.lastModified)
                try JSONEncoder().encode(metadata).write(
                    to: siteDir.appendingPathComponent(
                        "\(base).json"),
                    options: .atomic)
                placed.append(page)
            }
        } catch {
            try? fileManager.removeItem(at: newTree)
            throw error
        }
        // Swap the trees. Until the new tree is in place,
        // the old one can always be put back.
        let hadCurrent = fileManager.fileExists(
            atPath: directory.path)
        do {
            if hadCurrent {
                try fileManager.moveItem(
                    at: directory, to: oldTree)
            }
            do {
                try fileManager.moveItem(
                    at: newTree, to: directory)
            } catch {
                if hadCurrent {
                    try? fileManager.moveItem(
                        at: oldTree, to: directory)
                }
                throw error
            }
        } catch {
            try? fileManager.removeItem(at: newTree)
            throw error
        }
        try? fileManager.removeItem(at: oldTree)
        if canSyncCatalog {
            CoreDatabase.removeSavedPageCatalog(except: [])
            for page in placed {
                CoreDatabase.upsertSavedPageCatalog(
                    SavedPageCatalogEntry(
                        siteID: page.destinationID,
                        urlString: page.pageURL.absoluteString,
                        normalizedURL: normalizedPageKey(
                            page.pageURL),
                        fileName: pageFileName(for: page.pageURL)
                            + ".webarchive",
                        savedAt: page.savedAt,
                        firstSavedAt: page.firstSavedAt,
                        etag: page.etag,
                        lastModified: page.lastModified,
                        byteCount: page.byteCount))
            }
        }
    }

    /// Add restore: only pages the destination site does
    /// not already have (by page URL) are added; a page
    /// already held stays exactly as it is. Nothing is
    /// deleted, so a failure part-way leaves current pages
    /// untouched and only some additions missing.
    /// Returns how many pages were added.
    @discardableResult
    static func addMissingSavedPages(
        _ restored: [RestoredSavedPage]
    ) throws -> Int {
        lock.lock()
        defer { lock.unlock() }
        let fileManager = FileManager.default
        var existingBySite: [UUID: Set<String>] = [:]
        var added = 0
        for page in restored {
            if existingBySite[page.destinationID] == nil {
                existingBySite[page.destinationID] = Set(
                    savedPagesLocked(
                        itemID: page.destinationID).map {
                        normalizedPageKey($0.pageURL)
                    })
            }
            let key = normalizedPageKey(page.pageURL)
            guard existingBySite[page.destinationID]?
                .contains(key) == false,
                  let siteDir = itemDirectory(
                    for: page.destinationID) else { continue }
            try fileManager.createDirectory(
                at: siteDir, withIntermediateDirectories: true)
            let base = pageFileName(for: page.pageURL)
            let archiveDestination = siteDir
                .appendingPathComponent("\(base).webarchive")
            // Write beside the destination first, then move
            // into place, so an interrupted copy never
            // leaves a half-written archive under the real
            // name. An orphan archive file without metadata
            // (not a usable page) is replaced.
            let temporary = siteDir.appendingPathComponent(
                ".restore-\(UUID().uuidString).tmp")
            do {
                try fileManager.copyItem(
                    at: page.stagedArchiveURL, to: temporary)
                if fileManager.fileExists(
                    atPath: archiveDestination.path) {
                    try fileManager.removeItem(
                        at: archiveDestination)
                }
                try fileManager.moveItem(
                    at: temporary, to: archiveDestination)
            } catch {
                try? fileManager.removeItem(at: temporary)
                throw error
            }
            let metadata = Metadata(
                url: page.pageURL.absoluteString,
                savedAt: page.savedAt,
                firstSavedAt: page.firstSavedAt,
                etag: page.etag,
                lastModified: page.lastModified)
            try JSONEncoder().encode(metadata).write(
                to: siteDir.appendingPathComponent(
                    "\(base).json"),
                options: .atomic)
            existingBySite[page.destinationID]?.insert(key)
            added += 1
            if canSyncCatalog {
                CoreDatabase.upsertSavedPageCatalog(
                    SavedPageCatalogEntry(
                        siteID: page.destinationID,
                        urlString: page.pageURL.absoluteString,
                        normalizedURL: key,
                        fileName: "\(base).webarchive",
                        savedAt: page.savedAt,
                        firstSavedAt: page.firstSavedAt,
                        etag: page.etag,
                        lastModified: page.lastModified,
                        byteCount: page.byteCount))
            }
        }
        return added
    }

    /// Returns the saved archive for the page being opened. When the
    /// exact page is not saved but the site has exactly one saved
    /// page on the same host (an ordinary one-page site whose final
    /// URL differs from the registered one), that page is used.
    /// With several saved pages, a different page is never shown in
    /// place of the requested one.
    static func load(itemID: UUID, expectedURL: URL) -> (data: Data, pageURL: URL)? {
        lock.lock()
        defer { lock.unlock() }
        let pages = savedPagesLocked(itemID: itemID)
        let expectedKey = normalizedPageKey(expectedURL)
        var match = pages.first(where: { normalizedPageKey($0.pageURL) == expectedKey })
        if match == nil, pages.count == 1, let only = pages.first,
           only.pageURL.host?.lowercased() == expectedURL.host?.lowercased() {
            match = only
        }
        guard let match, let data = try? Data(contentsOf: match.archiveURL), !data.isEmpty else { return nil }
        return (data, match.pageURL)
    }

    /// Whether this exact page is saved (no one-page fallback).
    static func hasSavedPage(itemID: UUID, pageURL: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let key = normalizedPageKey(pageURL)
        return savedPagesLocked(itemID: itemID).contains { normalizedPageKey($0.pageURL) == key }
    }

    static func validators(itemID: UUID, pageURL: URL) -> (etag: String?, lastModified: String?) {
        lock.lock()
        defer { lock.unlock() }
        let key = normalizedPageKey(pageURL)
        var fileETag: String?
        var fileLastModified: String?
        if let metadataURL = metadataURL(for: itemID, pageURL: pageURL),
           let data = try? Data(contentsOf: metadataURL),
           let metadata = try? JSONDecoder().decode(Metadata.self, from: data),
           normalizedPageKey(URL(string: metadata.url) ?? pageURL) == key {
            fileETag = metadata.etag
            fileLastModified = metadata.lastModified
        }
        // The catalogue is the centre-data record; the metadata
        // file is the fallback for a page saved while catalogue
        // sync was not possible.
        if CoreDatabase.databaseExists
            || CoreDatabase.legacyDataExists,
           let entry = CoreDatabase.savedPageCatalog(siteID: itemID)
               .first(where: { $0.normalizedURL == key }) {
            return (entry.etag ?? fileETag,
                    entry.lastModified ?? fileLastModified)
        }
        return (fileETag, fileLastModified)
    }

    /// Main-resource HTML of a saved page, for next-link lookup and
    /// unchanged comparison during prefetch.
    static func savedHTML(itemID: UUID, pageURL: URL) -> String? {
        guard let saved = load(itemID: itemID, expectedURL: pageURL),
              normalizedPageKey(saved.pageURL) == normalizedPageKey(pageURL),
              let plist = try? PropertyListSerialization.propertyList(
                  from: saved.data, options: [], format: nil),
              let archive = plist as? [String: Any],
              let main = archive["WebMainResource"] as? [String: Any],
              let htmlData = main["WebResourceData"] as? Data else { return nil }
        return String(decoding: htmlData, as: UTF8.self)
    }

    /// Hands a site's saved pages to the same-URL site a
    /// replace restore put in its place (a different ID):
    /// pages the destination does not have yet move over
    /// with their catalogue rows, pages it already has stay
    /// as they are, and nothing is deleted. The source
    /// site's remaining files are left for the cleanup
    /// confirmation, like any other orphan.
    static func transferSavedPages(
        from sourceID: UUID, to destinationID: UUID
    ) {
        guard sourceID != destinationID else { return }
        lock.lock()
        defer { lock.unlock() }
        let pages = savedPagesLocked(itemID: sourceID)
        guard !pages.isEmpty,
              let destinationDir = itemDirectory(
                for: destinationID) else { return }
        let destinationKeys = Set(
            savedPagesLocked(itemID: destinationID).map {
                normalizedPageKey($0.pageURL)
            })
        var moved: [SavedPage] = []
        for page in pages
        where !destinationKeys.contains(
            normalizedPageKey(page.pageURL)) {
            do {
                try FileManager.default.createDirectory(
                    at: destinationDir,
                    withIntermediateDirectories: true)
                let archiveDestination = destinationDir
                    .appendingPathComponent(
                        page.archiveURL.lastPathComponent)
                let metadataSource = page.archiveURL
                    .deletingPathExtension()
                    .appendingPathExtension("json")
                let metadataDestination = destinationDir
                    .appendingPathComponent(
                        metadataSource.lastPathComponent)
                guard !FileManager.default.fileExists(
                    atPath: archiveDestination.path) else {
                    continue
                }
                try FileManager.default.moveItem(
                    at: page.archiveURL, to: archiveDestination)
                if FileManager.default.fileExists(
                    atPath: metadataSource.path) {
                    try? FileManager.default.moveItem(
                        at: metadataSource,
                        to: metadataDestination)
                }
                moved.append(page)
            } catch {
                // Leave that page where it is; the restore
                // itself must not fail over a saved page.
                continue
            }
        }
        guard !moved.isEmpty, canSyncCatalog else { return }
        CoreDatabase.removeSavedPageCatalog(
            siteID: sourceID,
            normalizedURLs: moved.map {
                normalizedPageKey($0.pageURL)
            })
        for page in moved {
            let byteCount = Int64(
                (try? destinationDir.appendingPathComponent(
                    page.archiveURL.lastPathComponent)
                    .resourceValues(forKeys: [.fileSizeKey]))?
                    .fileSize ?? 0)
            CoreDatabase.upsertSavedPageCatalog(
                SavedPageCatalogEntry(
                    siteID: destinationID,
                    urlString: page.pageURL.absoluteString,
                    normalizedURL: normalizedPageKey(
                        page.pageURL),
                    fileName: page.archiveURL.lastPathComponent,
                    savedAt: page.savedAt,
                    firstSavedAt: page.firstSavedAt,
                    etag: page.etag,
                    lastModified: page.lastModified,
                    byteCount: byteCount))
        }
    }

    /// Removes only the named saved pages of a site (the read
    /// pages of a novel, for example), catalogue included.
    static func removePages(itemID: UUID, pageURLs: [URL]) {
        lock.lock()
        defer { lock.unlock() }
        for pageURL in pageURLs {
            if let archiveURL = archiveURL(for: itemID, pageURL: pageURL) {
                try? FileManager.default.removeItem(at: archiveURL)
            }
            if let metadataURL = metadataURL(for: itemID, pageURL: pageURL) {
                try? FileManager.default.removeItem(at: metadataURL)
            }
        }
        if canSyncCatalog {
            CoreDatabase.removeSavedPageCatalog(
                siteID: itemID,
                normalizedURLs: pageURLs.map(normalizedPageKey))
        }
    }

    /// Removes a site's saved pages and their catalogue rows.
    static func remove(itemID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        removeFilesOnlyLocked(itemID: itemID)
        if canSyncCatalog {
            CoreDatabase.removeSavedPageCatalog(siteID: itemID)
        }
    }

    /// Removes only the files. Used when the database layer has
    /// already removed the site and its catalogue rows together
    /// (finalising an expired deletion), so the catalogue must
    /// not be touched again here.
    static func removeFilesOnly(itemID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        removeFilesOnlyLocked(itemID: itemID)
    }

    private static func removeFilesOnlyLocked(itemID: UUID) {
        if let itemDir = itemDirectory(for: itemID) {
            try? FileManager.default.removeItem(at: itemDir)
        }
        if let legacyArchive = legacyArchiveURL(for: itemID) {
            try? FileManager.default.removeItem(at: legacyArchive)
        }
        if let legacyMetadata = legacyMetadataURL(for: itemID) {
            try? FileManager.default.removeItem(at: legacyMetadata)
        }
    }

    /// Total bytes of all saved pages, shown separately from
    /// website data.
    static func totalBytes() -> Int64 {
        guard let directory = Self.directory,
              let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            if let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true {
                total += Int64(values.fileSize ?? 0)
            }
        }
        return total
    }

    static func removeAll() {
        removeAll(except: [])
    }

    /// Removes every saved page except the named sites' pages
    /// (the settings clear keeps 「消さない」 sites). Orphaned
    /// pages of sites that no longer exist are removed too.
    static func removeAll(except keptItemIDs: Set<UUID>) {
        lock.lock()
        defer { lock.unlock() }
        guard let directory = Self.directory else { return }
        var removedFiles = false
        if keptItemIDs.isEmpty {
            try? FileManager.default.removeItem(at: directory)
            removedFiles = true
        } else if let files = try? FileManager.default
            .contentsOfDirectory(at: directory,
                                 includingPropertiesForKeys: nil) {
            for file in files {
                let name = file.deletingPathExtension()
                    .lastPathComponent
                if let id = UUID(uuidString: name),
                   keptItemIDs.contains(id) {
                    continue
                }
                try? FileManager.default.removeItem(at: file)
            }
            removedFiles = true
        }
        // Only sync the catalogue when the files were actually
        // dealt with; a listing failure must not drop catalogue
        // rows for files that are still there.
        if removedFiles, canSyncCatalog {
            CoreDatabase.removeSavedPageCatalog(except: keptItemIDs)
        }
    }

    /// Drops saved pages whose site no longer exists (deleted or
    /// replaced by an import), so storage cannot grow without
    /// bound. Legacy single archives of surviving sites are
    /// migrated into the page-unit layout here.
    static func prune(validItemIDs: Set<UUID>) {
        guard let directory = Self.directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
        lock.lock()
        defer { lock.unlock() }
        for file in files {
            let name = file.deletingPathExtension().lastPathComponent
            guard let id = UUID(uuidString: name) else { continue }
            if validItemIDs.contains(id) {
                migrateLegacyLocked(itemID: id)
            } else {
                try? FileManager.default.removeItem(at: file)
            }
        }
        if canSyncCatalog {
            CoreDatabase.removeSavedPageCatalog(except: validItemIDs)
            // A legacy archive just moved into the page-unit
            // layout joins the catalogue as well.
            for entry in catalogEntriesFromFiles(
                validSiteIDs: validItemIDs) {
                CoreDatabase.upsertSavedPageCatalog(entry)
            }
        }
    }
}

// MARK: - Shared page saving

import WebKit

/// URLSession requests that must see the same login state as
/// the in-app browser. Cookies are copied into an ephemeral
/// session storage, so URLSession itself applies the domain,
/// path, Secure and expiry rules (including across redirects)
/// instead of a hand-built Cookie header leaking to a redirect
/// target. Cookies the server sets or deletes during the
/// request are written back to the browser's store.
@MainActor
enum BrowserCookieSession {
    static func data(for request: URLRequest) async throws
        -> (Data, URLResponse) {
        guard let url = request.url,
              url.scheme == "http" || url.scheme == "https" else {
            return try await URLSession.shared.data(for: request)
        }

        let cookieStore = WKWebsiteDataStore.default().httpCookieStore
        let browserCookies: [HTTPCookie] =
            await withCheckedContinuation { continuation in
                cookieStore.getAllCookies {
                    continuation.resume(returning: $0)
                }
            }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = true
        configuration.httpCookieAcceptPolicy = .always
        if let storage = configuration.httpCookieStorage {
            for cookie in browserCookies {
                storage.setCookie(cookie)
            }
        }

        var request = request
        // The ephemeral storage supplies the current value;
        // a stale header from the caller must not duplicate it.
        request.setValue(nil, forHTTPHeaderField: "Cookie")

        let capture = BrowserCookieRedirectCapture()
        let session = URLSession(
            configuration: configuration,
            delegate: capture,
            delegateQueue: nil)
        do {
            let result = try await session.data(for: request)
            session.finishTasksAndInvalidate()
            await applyResponseCookies(
                capture.cookies
                    + cookies(from: result.1),
                to: cookieStore)
            return result
        } catch {
            session.finishTasksAndInvalidate()
            await applyResponseCookies(
                capture.cookies, to: cookieStore)
            throw error
        }
    }

    private static func cookies(from response: URLResponse)
        -> [HTTPCookie] {
        guard let http = response as? HTTPURLResponse,
              let url = http.url else { return [] }
        return BrowserCookieRedirectCapture.cookies(
            from: http, fallbackURL: url)
    }

    private static func applyResponseCookies(
        _ cookies: [HTTPCookie],
        to store: WKHTTPCookieStore
    ) async {
        guard !cookies.isEmpty else { return }
        let current: [HTTPCookie] =
            await withCheckedContinuation { continuation in
                store.getAllCookies {
                    continuation.resume(returning: $0)
                }
            }
        for cookie in cookies {
            if let expires = cookie.expiresDate,
               expires <= Date() {
                // An expired Set-Cookie deletes the matching
                // browser cookie instead of being stored.
                for existing in current where
                    existing.name == cookie.name
                    && normalizedDomain(existing.domain)
                        == normalizedDomain(cookie.domain)
                    && existing.path == cookie.path {
                    await withCheckedContinuation { continuation in
                        store.delete(existing) {
                            continuation.resume()
                        }
                    }
                }
            } else {
                await withCheckedContinuation { continuation in
                    store.setCookie(cookie) {
                        continuation.resume()
                    }
                }
            }
        }
    }

    private static func normalizedDomain(_ domain: String)
        -> String {
        var value = domain.lowercased()
        if value.hasPrefix(".") { value.removeFirst() }
        return value
    }
}

/// Captures Set-Cookie headers from redirect responses, which
/// the final response alone would not show.
private final class BrowserCookieRedirectCapture:
    NSObject, URLSessionTaskDelegate {
    private let lock = NSLock()
    private var captured: [HTTPCookie] = []

    var cookies: [HTTPCookie] {
        lock.lock()
        defer { lock.unlock() }
        return captured
    }

    static func cookies(from response: HTTPURLResponse,
                        fallbackURL: URL) -> [HTTPCookie] {
        var fields: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            if let key = key as? String,
               let value = value as? String {
                fields[key] = value
            }
        }
        return HTTPCookie.cookies(
            withResponseHeaderFields: fields,
            for: response.url ?? fallbackURL)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if let url = response.url ?? request.url {
            let cookies = Self.cookies(
                from: response, fallbackURL: url)
            if !cookies.isEmpty {
                lock.lock()
                captured.append(contentsOf: cookies)
                lock.unlock()
            }
        }
        completionHandler(request)
    }
}

/// The one place that turns a loaded page into a saved page.
/// A page the user opens and a page prefetch loads in the
/// background both go through here, so the saved copy (images
/// and other subresources included, via the web archive) is the
/// same either way. If login-page handling is ever added, it
/// belongs in `shouldSave` below and nowhere else.
@MainActor
enum PageSaver {
    /// Whether this loaded page may be saved. Login pages are
    /// not treated specially today: an opened page is always
    /// saved, and prefetch does the same.
    static func shouldSave(finalURL: URL, html: String?) -> Bool {
        finalURL.scheme == "http" || finalURL.scheme == "https"
    }

    /// Saves the page currently shown in `webView` (the manual
    /// open path). Error pages are not saved.
    static func save(webView: WKWebView, itemID: UUID,
                     pageURL: URL, statusCode: Int?,
                     acceptResult: () -> Bool = { true }) async {
        guard shouldSave(finalURL: pageURL, html: nil) else { return }
        if let statusCode, statusCode >= 400 { return }
        let data: Data? = await withCheckedContinuation { continuation in
            webView.createWebArchiveData { result in
                continuation.resume(returning: try? result.get())
            }
        }
        guard let data, webView.url == pageURL, acceptResult() else { return }
        PageArchiveStore.save(itemID: itemID, pageURL: pageURL, data: data)
    }

    struct LoadedPage {
        var html: String
        var finalURL: URL
        var statusCode: Int?
    }

    /// Loads `url` in an off-screen browser exactly like opening
    /// it, then saves it through the same path when `save` is
    /// true. Returns nil on failure or when `timeout` passes;
    /// a timed-out load is stopped and its result discarded, so
    /// the next update retries it. `acceptResult` is checked
    /// after the load and before saving, so a caller whose
    /// domain lease expired mid-load can discard the result.
    static func load(itemID: UUID, url: URL, timeout: TimeInterval,
                     save: Bool,
                     acceptResult: @escaping () -> Bool = { true })
        async -> LoadedPage? {
        let loader = PageLoader(itemID: itemID)
        return await loader.load(url: url, timeout: timeout,
                                 save: save, acceptResult: acceptResult)
    }
}

/// One off-screen load. Kept alive by the awaiting call; the
/// web view is discarded with it.
@MainActor
private final class PageLoader: NSObject, WKNavigationDelegate {
    private let itemID: UUID
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<PageSaver.LoadedPage?, Never>?
    private var statusCode: Int?
    private var finished = false
    private var save = true
    private var acceptResult: () -> Bool = { true }

    init(itemID: UUID) {
        self.itemID = itemID
    }

    func load(url: URL, timeout: TimeInterval, save: Bool,
              acceptResult: @escaping () -> Bool)
        async -> PageSaver.LoadedPage? {
        self.save = save
        self.acceptResult = acceptResult
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        configuration.userContentController.add(
            SavedPageStorageMessageHandler(),
            name: SavedPageStorageBridge.messageHandlerName)
        if let origin = SavedPageStorageStore.origin(of: url) {
            configuration.userContentController.addUserScript(
                SavedPageStorageBridge.userScript(forOrigin: origin))
        }
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 844),
            configuration: configuration)
        webView.navigationDelegate = self
        self.webView = webView
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            webView.load(request)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(timeout))
                self?.finish(nil)
            }
        }
    }

    private func finish(_ page: PageSaver.LoadedPage?) {
        guard !finished else { return }
        finished = true
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        continuation?.resume(returning: page)
        continuation = nil
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.isForMainFrame,
           let http = navigationResponse.response as? HTTPURLResponse {
            statusCode = http.statusCode
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let finalURL = webView.url else {
            finish(nil)
            return
        }
        if let statusCode, statusCode >= 400 {
            finish(nil)
            return
        }
        let status = statusCode
        webView.evaluateJavaScript(
            "document.documentElement ? document.documentElement.outerHTML : ''"
        ) { [weak self] result, _ in
            Task { @MainActor [weak self] in
                guard let self, !self.finished else { return }
                let html = result as? String ?? ""
                guard PageSaver.shouldSave(finalURL: finalURL, html: html),
                      self.acceptResult() else {
                    self.finish(nil)
                    return
                }
                if self.save {
                    await PageSaver.save(
                        webView: webView, itemID: self.itemID,
                        pageURL: finalURL, statusCode: status,
                        acceptResult: { [weak self] in
                            guard let self, !self.finished else { return false }
                            return self.acceptResult()
                        })
                }
                self.finish(PageSaver.LoadedPage(
                    html: html, finalURL: finalURL, statusCode: status))
            }
        }
    }

    func webView(_ webView: WKWebView,
                 didFail navigation: WKNavigation!, withError error: Error) {
        finish(nil)
    }

    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        finish(nil)
    }
}
