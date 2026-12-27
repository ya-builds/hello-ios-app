import Foundation

/// Saves loaded pages as web archives in the app's own storage, one
/// archive per page (episode). A novel has many pages; an ordinary
/// site simply has one. Pages therefore never overwrite each other:
/// the TOP and an episode, or two episodes, are separate saved
/// pages, and a novel's total episode count is the number of saved
/// episode pages.
///
/// The storage key is the registered URL, not the registration:
/// several registrations of the same URL share one set of saved
/// pages under `PageArchives/shared/<hash of the normalised
/// registered URL>/`, so opening or prefetching through one
/// registration makes the pages available to the others, and the
/// bodies are stored once. Registrations whose registered URL is
/// not known (no database yet, or a site that no longer exists)
/// keep the older per-site directory `PageArchives/<siteID>/`;
/// those pages move into the shared directory, duplicates keeping
/// the newest save, the first time the site's pages are read or
/// written with a known registered URL.
///
/// WKWebView's automatic HTTP cache is not guaranteed to survive
/// (especially for pages loaded only for checking), so offline
/// display must not rely on it.
///
/// The archive bodies stay as files; the catalogue (site, URL,
/// file name, saved dates, ETag / Last-Modified, byte count) is
/// centre data in the SQLite database and is kept in step with
/// the files on every save and removal below. Each registration
/// keeps its own catalogue rows for the shared pages. The small
/// metadata JSON beside each archive remains as the file-side
/// record the catalogue is rebuilt from during migration.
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

    /// Who a shared directory belongs to, kept beside the pages
    /// so backup, cleanup and deletion finalisation can attribute
    /// the pages even when the database cannot be read.
    private struct SharedOwners: Codable {
        var registeredURL: String
        var siteIDs: [String]
    }

    private static let maxBytes = 20 * 1024 * 1024
    /// Recursive: catalogue sync can trigger migration, which
    /// scans these same files through `catalogEntriesFromFiles`
    /// on the same thread.
    private static let lock = NSRecursiveLock()

    /// Bumped by every all-pages clear (and single-site clear).
    /// A save that began before the clear carries the old
    /// generation in its token and is discarded when it tries
    /// to write, so a page that was still loading while the
    /// user cleared saved pages does not reappear afterwards.
    private static var clearGeneration = 0

    /// Proof of when a save began, for the clear race above.
    /// Capture it before the asynchronous work (loading,
    /// archive creation) and pass it to `save`.
    struct SaveToken: Equatable {
        fileprivate var generation: Int
    }

    static func saveToken() -> SaveToken {
        lock.lock()
        defer { lock.unlock() }
        return SaveToken(generation: clearGeneration)
    }

    /// Caller must hold the lock.
    private static func bumpClearGenerationLocked() {
        clearGeneration += 1
    }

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

    private static var sharedRoot: URL? {
        directory?.appendingPathComponent("shared", isDirectory: true)
    }

    /// The older per-registration directory.
    private static func siteDirectory(for itemID: UUID) -> URL? {
        directory?.appendingPathComponent(itemID.uuidString, isDirectory: true)
    }

    private static func sharedDirectory(
        forNormalizedRegisteredKey key: String
    ) -> URL? {
        sharedRoot?.appendingPathComponent(
            fileName(forKey: key), isDirectory: true)
    }

    // MARK: - URL normalisation (the one place)

    /// Identity of a URL for saving, matching and sharing.
    /// Only the safe equivalences are folded: scheme and host
    /// case, a default port, and the fragment. A trailing
    /// slash is a different address and stays different, and
    /// the query is never touched, so two pages a server
    /// could answer differently never share a saved copy.
    static func normalizedURLKey(_ url: URL) -> String {
        guard var components = URLComponents(
            url: url, resolvingAgainstBaseURL: false)
        else { return url.absoluteString }
        components.fragment = nil
        if let scheme = components.scheme {
            components.scheme = scheme.lowercased()
        }
        if let host = components.host {
            components.host = host.lowercased()
        }
        if let port = components.port,
           (components.scheme == "https" && port == 443)
            || (components.scheme == "http" && port == 80) {
            components.port = nil
        }
        return components.string ?? url.absoluteString
    }

    /// Identity of a page within a site; the same
    /// normalisation as `normalizedURLKey`.
    static func normalizedPageKey(_ url: URL) -> String {
        normalizedURLKey(url)
    }

    /// Identity of a registration for sharing saved pages;
    /// the same normalisation as `normalizedURLKey`.
    static func normalizedRegisteredURLKey(_ url: URL) -> String {
        normalizedURLKey(url)
    }

    private static func fileName(forKey key: String) -> String {
        // FNV-1a over the normalised key, plus its length. The
        // metadata beside an archive records the exact URL and
        // matching is done on that, so a hash collision would
        // only ever show the page whose metadata matches.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16) + "-" + String(key.utf8.count)
    }

    private static func pageFileName(for url: URL) -> String {
        fileName(forKey: normalizedURLKey(url))
    }

    // MARK: - Storage resolution

    /// Where one registration's pages live, and which other
    /// registrations share them.
    private struct Context {
        var itemID: UUID
        var registeredURL: URL?
        var normalizedRegisteredKey: String?
        /// Registrations with the same registered URL,
        /// including this one; just this one when the
        /// registered URL or the database is unknown.
        var siblingIDs: [UUID]
        /// Registered URL by site ID, as read from the
        /// database; empty when it could not be read.
        var registeredURLsBySite: [UUID: String]

        var isShared: Bool { normalizedRegisteredKey != nil }

        var storageDirectory: URL? {
            if let key = normalizedRegisteredKey {
                return PageArchiveStore.sharedDirectory(
                    forNormalizedRegisteredKey: key)
            }
            return PageArchiveStore.siteDirectory(for: itemID)
        }
    }

    /// Resolves a registration to its storage. A caller that
    /// knows the registered URL passes it; otherwise it is
    /// read from the database, and when neither is available
    /// the per-site directory is used exactly as before.
    private static func makeContext(
        itemID: UUID, registeredURL provided: URL?
    ) -> Context {
        let bySite = CoreDatabase.databaseExists
            ? CoreDatabase.siteRegisteredURLs() : [:]
        let registered = provided
            ?? bySite[itemID].flatMap { URL(string: $0) }
        guard let registered else {
            return Context(
                itemID: itemID, registeredURL: nil,
                normalizedRegisteredKey: nil,
                siblingIDs: [itemID],
                registeredURLsBySite: bySite)
        }
        let key = normalizedRegisteredURLKey(registered)
        var siblings = bySite.compactMap { id, urlString -> UUID? in
            guard let url = URL(string: urlString),
                  normalizedRegisteredURLKey(url) == key
            else { return nil }
            return id
        }
        if !siblings.contains(itemID) { siblings.append(itemID) }
        return Context(
            itemID: itemID, registeredURL: registered,
            normalizedRegisteredKey: key,
            siblingIDs: siblings.sorted {
                $0.uuidString < $1.uuidString
            },
            registeredURLsBySite: bySite)
    }

    private static func ownersURL(in directory: URL) -> URL {
        directory.appendingPathComponent("shared-owners.json")
    }

    private static func readOwners(
        in directory: URL
    ) -> SharedOwners? {
        guard let data = try? Data(
            contentsOf: ownersURL(in: directory))
        else { return nil }
        return try? JSONDecoder().decode(
            SharedOwners.self, from: data)
    }

    /// Records the registrations a shared directory belongs
    /// to, merging with whoever was recorded before.
    /// Caller must hold the lock.
    private static func recordOwnersLocked(
        in directory: URL, registeredURL: URL,
        adding siteIDs: [UUID]
    ) {
        var ids = Set(readOwners(in: directory)?.siteIDs ?? [])
        ids.formUnion(siteIDs.map(\.uuidString))
        let owners = SharedOwners(
            registeredURL: registeredURL.absoluteString,
            siteIDs: ids.sorted())
        if let encoded = try? JSONEncoder().encode(owners) {
            try? encoded.write(
                to: ownersURL(in: directory), options: .atomic)
        }
    }

    /// Every shared directory with its owners record.
    /// Caller must hold the lock.
    private static func sharedDirectoriesLocked()
        -> [(directory: URL, owners: SharedOwners?)]
    {
        guard let sharedRoot,
              let entries = try? FileManager.default
                .contentsOfDirectory(
                    at: sharedRoot,
                    includingPropertiesForKeys: [.isDirectoryKey])
        else { return [] }
        return entries.compactMap { entry in
            let isDirectory = (try? entry.resourceValues(
                forKeys: [.isDirectoryKey]))?.isDirectory == true
            guard isDirectory else { return nil }
            return (entry, readOwners(in: entry))
        }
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
              let itemDir = siteDirectory(for: itemID) else { return }
        let base = pageFileName(for: pageURL)
        let archiveURL = itemDir.appendingPathComponent("\(base).webarchive")
        let metadataURL = itemDir.appendingPathComponent("\(base).json")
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

    // MARK: - Scanning

    private struct SavedPage {
        var archiveURL: URL
        var metadataURL: URL
        var pageURL: URL
        var firstSavedAt: Date
        var savedAt: Date
        var etag: String?
        var lastModified: String?
    }

    /// Every complete saved page in one directory, duplicates
    /// of one page included. Caller must hold the lock.
    private static func pagesInDirectoryLocked(
        _ directory: URL?
    ) -> [SavedPage] {
        guard let directory,
              let files = try? FileManager.default
                .contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: nil)
        else { return [] }
        var pages: [SavedPage] = []
        for file in files where file.pathExtension == "json" {
            guard let metadataData = try? Data(contentsOf: file),
                  let metadata = try? JSONDecoder().decode(
                    Metadata.self, from: metadataData),
                  let pageURL = URL(string: metadata.url)
            else { continue }
            let archive = file.deletingPathExtension()
                .appendingPathExtension("webarchive")
            guard FileManager.default.fileExists(
                atPath: archive.path) else { continue }
            pages.append(SavedPage(
                archiveURL: archive, metadataURL: file,
                pageURL: pageURL,
                firstSavedAt: metadata.firstSavedAt
                    ?? metadata.savedAt,
                savedAt: metadata.savedAt,
                etag: metadata.etag,
                lastModified: metadata.lastModified))
        }
        return pages
    }

    /// One entry per page, the newest save winning a
    /// duplicate, in first-saved order.
    private static func deduplicated(
        _ pages: [SavedPage]
    ) -> [SavedPage] {
        var byKey: [String: SavedPage] = [:]
        for page in pages {
            let key = normalizedURLKey(page.pageURL)
            if let existing = byKey[key] {
                var winner = page.savedAt > existing.savedAt
                    ? page : existing
                winner.firstSavedAt = min(
                    page.firstSavedAt, existing.firstSavedAt)
                if winner.etag == nil {
                    winner.etag = page.etag ?? existing.etag
                }
                if winner.lastModified == nil {
                    winner.lastModified = page.lastModified
                        ?? existing.lastModified
                }
                byKey[key] = winner
            } else {
                byKey[key] = page
            }
        }
        return byKey.values.sorted {
            if $0.firstSavedAt != $1.firstSavedAt {
                return $0.firstSavedAt < $1.firstSavedAt
            }
            return $0.pageURL.absoluteString
                < $1.pageURL.absoluteString
        }
    }

    // MARK: - Sharing migration

    /// Moves the per-site pages of every registration of
    /// this URL into the shared directory. A page the shared
    /// directory already has keeps the newest save; only
    /// the older duplicate is deleted, nothing else is.
    /// Runs on the ordinary read/write paths for the site,
    /// and not while the startup check protects the sites
    /// unit (reads then merge both layouts without moving
    /// anything). Caller must hold the lock.
    private static func migrateToSharedLocked(_ context: Context) {
        guard context.isShared,
              let registeredURL = context.registeredURL,
              let sharedDir = context.storageDirectory,
              !StartupGuard.isProtected("sites")
        else { return }
        let fileManager = FileManager.default
        var changed = false
        // The shared side, indexed once: a novel can hold
        // many pages, and rescanning per moved page would
        // make the first access quadratic.
        var sharedByKey: [String: SavedPage] = [:]
        for page in deduplicated(
            pagesInDirectoryLocked(sharedDir)) {
            sharedByKey[normalizedURLKey(page.pageURL)] = page
        }
        for siteID in context.siblingIDs {
            migrateLegacyLocked(itemID: siteID)
            guard let legacyDir = siteDirectory(for: siteID),
                  fileManager.fileExists(atPath: legacyDir.path)
            else { continue }
            for page in pagesInDirectoryLocked(legacyDir) {
                let key = normalizedURLKey(page.pageURL)
                let sharedPage = sharedByKey[key]
                if let sharedPage,
                   sharedPage.savedAt >= page.savedAt {
                    // Duplicate, and the shared copy is the
                    // newest: the per-site copy goes.
                    try? fileManager.removeItem(
                        at: page.archiveURL)
                    try? fileManager.removeItem(
                        at: page.metadataURL)
                    changed = true
                    continue
                }
                do {
                    try fileManager.createDirectory(
                        at: sharedDir,
                        withIntermediateDirectories: true)
                    if let sharedPage {
                        // The per-site copy is newer and
                        // replaces the shared one, keeping
                        // the earliest first-saved date and
                        // any validators only the old copy
                        // had.
                        try? fileManager.removeItem(
                            at: sharedPage.archiveURL)
                        try? fileManager.removeItem(
                            at: sharedPage.metadataURL)
                        let metadata = Metadata(
                            url: page.pageURL.absoluteString,
                            savedAt: page.savedAt,
                            firstSavedAt: min(
                                page.firstSavedAt,
                                sharedPage.firstSavedAt),
                            etag: page.etag ?? sharedPage.etag,
                            lastModified: page.lastModified
                                ?? sharedPage.lastModified)
                        let base = pageFileName(for: page.pageURL)
                        try fileManager.moveItem(
                            at: page.archiveURL,
                            to: sharedDir.appendingPathComponent(
                                "\(base).webarchive"))
                        try? fileManager.removeItem(
                            at: page.metadataURL)
                        if let encoded = try? JSONEncoder()
                            .encode(metadata) {
                            try? encoded.write(
                                to: sharedDir
                                    .appendingPathComponent(
                                        "\(base).json"),
                                options: .atomic)
                        }
                    } else {
                        let base = pageFileName(for: page.pageURL)
                        let archiveDestination = sharedDir
                            .appendingPathComponent(
                                "\(base).webarchive")
                        let metadataDestination = sharedDir
                            .appendingPathComponent("\(base).json")
                        // An archive file with no metadata is
                        // not a usable page; it does not block
                        // the real page moving in.
                        if fileManager.fileExists(
                            atPath: archiveDestination.path) {
                            try? fileManager.removeItem(
                                at: archiveDestination)
                        }
                        if fileManager.fileExists(
                            atPath: metadataDestination.path) {
                            try? fileManager.removeItem(
                                at: metadataDestination)
                        }
                        try fileManager.moveItem(
                            at: page.archiveURL,
                            to: archiveDestination)
                        try? fileManager.moveItem(
                            at: page.metadataURL,
                            to: metadataDestination)
                    }
                    let base = pageFileName(for: page.pageURL)
                    sharedByKey[key] = SavedPage(
                        archiveURL: sharedDir
                            .appendingPathComponent(
                                "\(base).webarchive"),
                        metadataURL: sharedDir
                            .appendingPathComponent(
                                "\(base).json"),
                        pageURL: page.pageURL,
                        firstSavedAt: min(
                            page.firstSavedAt,
                            sharedPage?.firstSavedAt
                                ?? page.firstSavedAt),
                        savedAt: page.savedAt,
                        etag: page.etag ?? sharedPage?.etag,
                        lastModified: page.lastModified
                            ?? sharedPage?.lastModified)
                    changed = true
                } catch {
                    // Leave that page where it is; the merged
                    // read below still finds it, and the next
                    // access retries the move.
                    continue
                }
            }
            // The per-site directory goes only when nothing
            // is left in it.
            if let remaining = try? fileManager
                .contentsOfDirectory(atPath: legacyDir.path),
               remaining.isEmpty {
                try? fileManager.removeItem(at: legacyDir)
            }
        }
        if fileManager.fileExists(atPath: sharedDir.path) {
            recordOwnersLocked(
                in: sharedDir, registeredURL: registeredURL,
                adding: context.siblingIDs)
        }
        if changed, canSyncCatalog {
            syncCatalogLocked(
                context: context,
                pages: deduplicated(
                    pagesInDirectoryLocked(sharedDir)))
        }
    }

    /// Catalogue rows for every registration sharing these
    /// pages. Caller must hold the lock and have checked
    /// `canSyncCatalog`.
    private static func syncCatalogLocked(
        context: Context, pages: [SavedPage]
    ) {
        for page in pages {
            let byteCount = Int64(
                (try? page.archiveURL.resourceValues(
                    forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            for siteID in context.siblingIDs {
                CoreDatabase.upsertSavedPageCatalog(
                    SavedPageCatalogEntry(
                        siteID: siteID,
                        urlString: page.pageURL.absoluteString,
                        normalizedURL: normalizedURLKey(
                            page.pageURL),
                        fileName: page.archiveURL
                            .lastPathComponent,
                        savedAt: page.savedAt,
                        firstSavedAt: page.firstSavedAt,
                        etag: page.etag,
                        lastModified: page.lastModified,
                        byteCount: byteCount))
            }
        }
    }

    /// All saved pages of a registration, in first-saved
    /// order, without reading the archive bodies. Merges
    /// the shared directory with any per-site pages not yet
    /// migrated. Caller must hold the lock.
    private static func savedPagesLocked(
        _ context: Context
    ) -> [SavedPage] {
        migrateToSharedLocked(context)
        var pages = pagesInDirectoryLocked(
            context.storageDirectory)
        if context.isShared {
            for siteID in context.siblingIDs {
                migrateLegacyLocked(itemID: siteID)
                pages += pagesInDirectoryLocked(
                    siteDirectory(for: siteID))
            }
        } else {
            migrateLegacyLocked(itemID: context.itemID)
            pages = pagesInDirectoryLocked(
                context.storageDirectory)
        }
        return deduplicated(pages)
    }

    // MARK: - Save / load

    /// Writes the archive for this page atomically, replacing
    /// only the same page's previous archive, in the shared
    /// directory for `registeredURL` when one is known.
    /// Returns false when the data was refused or the save
    /// began before a clear (`token`) and was discarded.
    /// Failures are otherwise ignored so display and records
    /// are never broken.
    @discardableResult
    static func save(itemID: UUID, registeredURL: URL?,
                     pageURL: URL, data: Data,
                     etag: String? = nil,
                     lastModified: String? = nil,
                     token: SaveToken? = nil) -> Bool {
        guard !data.isEmpty, data.count <= maxBytes else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        if let token, token.generation != clearGeneration {
            return false
        }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        guard let storageDir = context.storageDirectory
        else { return false }
        migrateToSharedLocked(context)
        do {
            try FileManager.default.createDirectory(
                at: storageDir, withIntermediateDirectories: true)
            let key = normalizedURLKey(pageURL)
            let existing = deduplicated(
                pagesInDirectoryLocked(storageDir))
                .first { normalizedURLKey($0.pageURL) == key }
            let firstSavedAt = existing?.firstSavedAt ?? Date()
            let keptETag = etag ?? existing?.etag
            let keptLastModified = lastModified
                ?? existing?.lastModified
            let base = pageFileName(for: pageURL)
            let archiveURL = storageDir.appendingPathComponent(
                "\(base).webarchive")
            let metadataURL = storageDir.appendingPathComponent(
                "\(base).json")
            try data.write(to: archiveURL, options: .atomic)
            let savedAt = Date()
            let metadata = Metadata(
                url: pageURL.absoluteString, savedAt: savedAt,
                firstSavedAt: firstSavedAt,
                etag: keptETag, lastModified: keptLastModified)
            if let encoded = try? JSONEncoder().encode(metadata) {
                try? encoded.write(
                    to: metadataURL, options: .atomic)
            }
            // An older duplicate of this page under another
            // file name (written before the normalisation
            // rules settled) goes now that the new copy is
            // in place.
            for page in pagesInDirectoryLocked(storageDir)
            where normalizedURLKey(page.pageURL) == key
                && page.archiveURL != archiveURL {
                try? FileManager.default.removeItem(
                    at: page.archiveURL)
                try? FileManager.default.removeItem(
                    at: page.metadataURL)
            }
            if context.isShared,
               let registered = context.registeredURL {
                recordOwnersLocked(
                    in: storageDir, registeredURL: registered,
                    adding: context.siblingIDs)
            }
            if canSyncCatalog {
                for siteID in context.siblingIDs {
                    CoreDatabase.upsertSavedPageCatalog(
                        SavedPageCatalogEntry(
                            siteID: siteID,
                            urlString: pageURL.absoluteString,
                            normalizedURL: key,
                            fileName: archiveURL
                                .lastPathComponent,
                            savedAt: savedAt,
                            firstSavedAt: firstSavedAt,
                            etag: keptETag,
                            lastModified: keptLastModified,
                            byteCount: Int64(data.count)))
                }
            }
            return true
        } catch {
            // Keep the previous archive if the write failed midway.
            return false
        }
    }

    static func save(itemID: UUID, pageURL: URL, data: Data,
                     etag: String? = nil,
                     lastModified: String? = nil) {
        save(itemID: itemID, registeredURL: nil,
             pageURL: pageURL, data: data,
             etag: etag, lastModified: lastModified)
    }

    /// Saved page URLs of a site, in first-saved order.
    static func savedPageURLs(
        itemID: UUID, registeredURL: URL?
    ) -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return savedPagesLocked(
            makeContext(itemID: itemID, registeredURL: registeredURL)
        ).map(\.pageURL)
    }

    static func savedPageURLs(itemID: UUID) -> [URL] {
        savedPageURLs(itemID: itemID, registeredURL: nil)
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
            let context = makeContext(
                itemID: siteID, registeredURL: nil)
            for page in savedPagesLocked(context) {
                let byteCount = Int64(
                    (try? page.archiveURL.resourceValues(
                        forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                entries.append(SavedPageCatalogEntry(
                    siteID: siteID,
                    urlString: page.pageURL.absoluteString,
                    normalizedURL: normalizedURLKey(
                        page.pageURL),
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
        /// Registered URL of the site this page is shared
        /// under, when known.
        var registeredURL: URL? = nil
    }

    /// Every saved page currently held, including pages of
    /// deletion-pending and no-longer-registered sites, in
    /// a stable order. A full backup is exactly this set.
    /// A shared page is listed once per registration that
    /// shares it, so the backup keeps each registration's
    /// pages whole; restore folds them back together.
    static func backupPageInfos() -> [BackupPageInfo] {
        lock.lock()
        defer { lock.unlock() }
        guard let directory = Self.directory,
              let files = try? FileManager.default
                .contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: [.isDirectoryKey])
        else { return [] }
        var infos: [BackupPageInfo] = []
        func append(
            siteID: UUID, pages: [SavedPage],
            registeredURL: URL?
        ) {
            for page in pages {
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
                    byteCount: byteCount,
                    registeredURL: registeredURL))
            }
        }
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
        for siteID in siteIDs {
            migrateLegacyLocked(itemID: siteID)
            append(
                siteID: siteID,
                pages: deduplicated(pagesInDirectoryLocked(
                    siteDirectory(for: siteID))),
                registeredURL: nil)
        }
        for (sharedDir, owners) in sharedDirectoriesLocked() {
            let pages = deduplicated(
                pagesInDirectoryLocked(sharedDir))
            guard !pages.isEmpty else { continue }
            let ownerIDs = (owners?.siteIDs ?? [])
                .compactMap { UUID(uuidString: $0) }
            let registered = owners.flatMap {
                URL(string: $0.registeredURL)
            }
            if ownerIDs.isEmpty {
                // No owners record: the pages are still
                // held, but there is no registration to
                // attribute them to in a backup. They stay
                // for the cleanup confirmation.
                continue
            }
            for ownerID in ownerIDs {
                append(siteID: ownerID, pages: pages,
                       registeredURL: registered)
            }
        }
        // One registration can hold the same page in both
        // layouts while migration is pending; the newest
        // copy is the backup's.
        var byKey: [String: BackupPageInfo] = [:]
        for info in infos {
            let key = info.siteID.uuidString + "|"
                + normalizedURLKey(info.pageURL)
            if let existing = byKey[key],
               existing.savedAt >= info.savedAt {
                continue
            }
            byKey[key] = info
        }
        return byKey.values.sorted {
            if $0.siteID != $1.siteID {
                return $0.siteID.uuidString
                    < $1.siteID.uuidString
            }
            if $0.firstSavedAt != $1.firstSavedAt {
                return $0.firstSavedAt < $1.firstSavedAt
            }
            return normalizedURLKey($0.pageURL)
                < normalizedURLKey($1.pageURL)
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
        /// Registered URL of the destination site, when the
        /// caller knows it; otherwise it is read from the
        /// database, which a restore has already committed.
        var registeredURL: URL? = nil
    }

    /// Replace restore: the held saved pages become exactly
    /// the backup's. The new tree is built beside the
    /// current one and swapped in by renaming directories,
    /// so a failure while building leaves the current pages
    /// untouched, and a failure during the swap puts the
    /// old tree back. The catalogue is rebuilt to match.
    /// Pages for the same registered URL and page URL are
    /// kept once (the newest), which is how several
    /// registrations of one URL meet in the shared layout.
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
        bumpClearGenerationLocked()
        // Resolve each destination once, before building.
        var contexts: [UUID: Context] = [:]
        for page in restored where contexts[page.destinationID] == nil {
            contexts[page.destinationID] = makeContext(
                itemID: page.destinationID,
                registeredURL: page.registeredURL)
        }
        var placed: [RestoredSavedPage] = []
        do {
            try fileManager.createDirectory(
                at: newTree, withIntermediateDirectories: true)
            var seen: [String: Date] = [:]
            // Newest first, so a duplicate page from another
            // registration of the same URL never replaces a
            // newer copy with an older one.
            for page in restored.sorted(
                by: { $0.savedAt > $1.savedAt }) {
                guard let context = contexts[page.destinationID]
                else { continue }
                let storageKey = context.normalizedRegisteredKey
                    ?? page.destinationID.uuidString
                let key = storageKey + "|"
                    + normalizedURLKey(page.pageURL)
                guard seen[key] == nil else { continue }
                seen[key] = page.savedAt
                let storageDir: URL
                if let registeredKey =
                    context.normalizedRegisteredKey {
                    storageDir = newTree
                        .appendingPathComponent(
                            "shared", isDirectory: true)
                        .appendingPathComponent(
                            fileName(forKey: registeredKey),
                            isDirectory: true)
                } else {
                    storageDir = newTree.appendingPathComponent(
                        page.destinationID.uuidString,
                        isDirectory: true)
                }
                try fileManager.createDirectory(
                    at: storageDir,
                    withIntermediateDirectories: true)
                let base = pageFileName(for: page.pageURL)
                try fileManager.copyItem(
                    at: page.stagedArchiveURL,
                    to: storageDir.appendingPathComponent(
                        "\(base).webarchive"))
                let metadata = Metadata(
                    url: page.pageURL.absoluteString,
                    savedAt: page.savedAt,
                    firstSavedAt: page.firstSavedAt,
                    etag: page.etag,
                    lastModified: page.lastModified)
                try JSONEncoder().encode(metadata).write(
                    to: storageDir.appendingPathComponent(
                        "\(base).json"),
                    options: .atomic)
                if context.isShared,
                   let registered = context.registeredURL {
                    recordOwnersLocked(
                        in: storageDir,
                        registeredURL: registered,
                        adding: context.siblingIDs)
                }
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
                guard let context = contexts[page.destinationID]
                else { continue }
                for siteID in context.siblingIDs {
                    CoreDatabase.upsertSavedPageCatalog(
                        SavedPageCatalogEntry(
                            siteID: siteID,
                            urlString: page.pageURL
                                .absoluteString,
                            normalizedURL: normalizedURLKey(
                                page.pageURL),
                            fileName: pageFileName(
                                for: page.pageURL)
                                + ".webarchive",
                            savedAt: page.savedAt,
                            firstSavedAt: page.firstSavedAt,
                            etag: page.etag,
                            lastModified: page.lastModified,
                            byteCount: page.byteCount))
                }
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
        var contexts: [UUID: Context] = [:]
        var existingByStorage: [String: Set<String>] = [:]
        var added = 0
        // Newest first: when the backup holds one page
        // under several registrations of the same URL, the
        // newest copy is the one added.
        for page in restored.sorted(
            by: { $0.savedAt > $1.savedAt }) {
            if contexts[page.destinationID] == nil {
                contexts[page.destinationID] = makeContext(
                    itemID: page.destinationID,
                    registeredURL: page.registeredURL)
            }
            guard let context = contexts[page.destinationID],
                  let storageDir = context.storageDirectory
            else { continue }
            let storageKey = context.normalizedRegisteredKey
                ?? page.destinationID.uuidString
            if existingByStorage[storageKey] == nil {
                existingByStorage[storageKey] = Set(
                    savedPagesLocked(context).map {
                        normalizedURLKey($0.pageURL)
                    })
            }
            let key = normalizedURLKey(page.pageURL)
            guard existingByStorage[storageKey]?
                .contains(key) == false else { continue }
            try fileManager.createDirectory(
                at: storageDir, withIntermediateDirectories: true)
            let base = pageFileName(for: page.pageURL)
            let archiveDestination = storageDir
                .appendingPathComponent("\(base).webarchive")
            // Write beside the destination first, then move
            // into place, so an interrupted copy never
            // leaves a half-written archive under the real
            // name. An orphan archive file without metadata
            // (not a usable page) is replaced.
            let temporary = storageDir.appendingPathComponent(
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
                to: storageDir.appendingPathComponent(
                    "\(base).json"),
                options: .atomic)
            if context.isShared,
               let registered = context.registeredURL {
                recordOwnersLocked(
                    in: storageDir, registeredURL: registered,
                    adding: context.siblingIDs)
            }
            existingByStorage[storageKey]?.insert(key)
            added += 1
            if canSyncCatalog {
                for siteID in context.siblingIDs {
                    CoreDatabase.upsertSavedPageCatalog(
                        SavedPageCatalogEntry(
                            siteID: siteID,
                            urlString: page.pageURL
                                .absoluteString,
                            normalizedURL: key,
                            fileName: "\(base).webarchive",
                            savedAt: page.savedAt,
                            firstSavedAt: page.firstSavedAt,
                            etag: page.etag,
                            lastModified: page.lastModified,
                            byteCount: page.byteCount))
                }
            }
        }
        return added
    }

    /// Returns the saved archive for the page being opened.
    /// Only that exact page (under the normalisation above)
    /// is returned: a different page of the same host is
    /// "not saved", never shown in its place.
    static func load(itemID: UUID, registeredURL: URL?,
                     expectedURL: URL)
        -> (data: Data, pageURL: URL)?
    {
        lock.lock()
        defer { lock.unlock() }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        let expectedKey = normalizedURLKey(expectedURL)
        guard let match = savedPagesLocked(context).first(
            where: {
                normalizedURLKey($0.pageURL) == expectedKey
            }),
            let data = try? Data(contentsOf: match.archiveURL),
            !data.isEmpty
        else { return nil }
        return (data, match.pageURL)
    }

    static func load(itemID: UUID, expectedURL: URL)
        -> (data: Data, pageURL: URL)?
    {
        load(itemID: itemID, registeredURL: nil,
             expectedURL: expectedURL)
    }

    /// Whether this exact page is saved.
    static func hasSavedPage(
        itemID: UUID, registeredURL: URL?, pageURL: URL
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        let key = normalizedURLKey(pageURL)
        return savedPagesLocked(context).contains {
            normalizedURLKey($0.pageURL) == key
        }
    }

    static func hasSavedPage(itemID: UUID, pageURL: URL) -> Bool {
        hasSavedPage(
            itemID: itemID, registeredURL: nil, pageURL: pageURL)
    }

    /// ETag / Last-Modified held for this exact page, from
    /// the catalogue with the metadata file as fallback for
    /// a page saved while catalogue sync was not possible.
    static func validators(
        itemID: UUID, registeredURL: URL?, pageURL: URL
    ) -> (etag: String?, lastModified: String?) {
        lock.lock()
        defer { lock.unlock() }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        let key = normalizedURLKey(pageURL)
        let page = savedPagesLocked(context).first {
            normalizedURLKey($0.pageURL) == key
        }
        var etag = page?.etag
        var lastModified = page?.lastModified
        if CoreDatabase.databaseExists
            || CoreDatabase.legacyDataExists {
            // The catalogue is the centre-data record. Rows
            // written under an older normalisation match by
            // their page URL re-normalised.
            let entries = CoreDatabase.savedPageCatalog(
                siteID: itemID)
            if let entry = entries.first(where: {
                $0.normalizedURL == key
                    || URL(string: $0.urlString).map(
                        normalizedURLKey) == key
            }) {
                etag = entry.etag ?? etag
                lastModified = entry.lastModified ?? lastModified
            }
        }
        return (etag, lastModified)
    }

    static func validators(itemID: UUID, pageURL: URL)
        -> (etag: String?, lastModified: String?)
    {
        validators(
            itemID: itemID, registeredURL: nil, pageURL: pageURL)
    }

    /// Records the update-check validators a response
    /// carried for an already-saved page, in the metadata
    /// file and the catalogue. A page that is not saved
    /// gains nothing: validators without a body would make
    /// an unchanged check answer from a page that is not
    /// there. Returns whether the page was found.
    @discardableResult
    static func updateValidators(
        itemID: UUID, registeredURL: URL?, pageURL: URL,
        etag: String?, lastModified: String?
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        let key = normalizedURLKey(pageURL)
        guard let page = savedPagesLocked(context).first(
            where: { normalizedURLKey($0.pageURL) == key })
        else { return false }
        let metadata = Metadata(
            url: page.pageURL.absoluteString,
            savedAt: page.savedAt,
            firstSavedAt: page.firstSavedAt,
            etag: etag ?? page.etag,
            lastModified: lastModified ?? page.lastModified)
        if let encoded = try? JSONEncoder().encode(metadata) {
            try? encoded.write(
                to: page.metadataURL, options: .atomic)
        }
        if canSyncCatalog {
            let byteCount = Int64(
                (try? page.archiveURL.resourceValues(
                    forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            for siteID in context.siblingIDs {
                CoreDatabase.upsertSavedPageCatalog(
                    SavedPageCatalogEntry(
                        siteID: siteID,
                        urlString: page.pageURL.absoluteString,
                        normalizedURL: key,
                        fileName: page.archiveURL
                            .lastPathComponent,
                        savedAt: page.savedAt,
                        firstSavedAt: page.firstSavedAt,
                        etag: metadata.etag,
                        lastModified: metadata.lastModified,
                        byteCount: byteCount))
            }
        }
        return true
    }

    /// Main-resource HTML of a saved page, for next-link lookup and
    /// unchanged comparison during prefetch.
    static func savedHTML(
        itemID: UUID, registeredURL: URL?, pageURL: URL
    ) -> String? {
        guard let saved = load(
            itemID: itemID, registeredURL: registeredURL,
            expectedURL: pageURL),
            normalizedURLKey(saved.pageURL)
                == normalizedURLKey(pageURL),
            let plist = try? PropertyListSerialization
                .propertyList(
                    from: saved.data, options: [], format: nil),
            let archive = plist as? [String: Any],
            let main = archive["WebMainResource"]
                as? [String: Any],
            let htmlData = main["WebResourceData"] as? Data
        else { return nil }
        return String(decoding: htmlData, as: UTF8.self)
    }

    static func savedHTML(itemID: UUID, pageURL: URL) -> String? {
        savedHTML(
            itemID: itemID, registeredURL: nil, pageURL: pageURL)
    }

    /// Hands a site's saved pages to the same-URL site a
    /// replace restore put in its place (a different ID):
    /// pages the destination does not have yet move over
    /// with their catalogue rows, pages it already has stay
    /// as they are, and nothing is deleted. The source
    /// site's remaining files are left for the cleanup
    /// confirmation, like any other orphan. When both
    /// registrations share one registered URL the pages are
    /// already shared and only the destination's catalogue
    /// rows are filled in.
    static func transferSavedPages(
        from sourceID: UUID, to destinationID: UUID
    ) {
        guard sourceID != destinationID else { return }
        lock.lock()
        defer { lock.unlock() }
        let source = makeContext(itemID: sourceID, registeredURL: nil)
        let destination = makeContext(
            itemID: destinationID, registeredURL: nil)
        let pages = savedPagesLocked(source)
        guard !pages.isEmpty else { return }
        if source.isShared, destination.isShared,
           source.normalizedRegisteredKey
            == destination.normalizedRegisteredKey {
            if canSyncCatalog {
                syncCatalogLocked(
                    context: destination, pages: pages)
            }
            return
        }
        guard let destinationDir = destination.storageDirectory
        else { return }
        let destinationKeys = Set(
            savedPagesLocked(destination).map {
                normalizedURLKey($0.pageURL)
            })
        var moved: [SavedPage] = []
        var copied: [SavedPage] = []
        for page in pages
        where !destinationKeys.contains(
            normalizedURLKey(page.pageURL)) {
            do {
                try FileManager.default.createDirectory(
                    at: destinationDir,
                    withIntermediateDirectories: true)
                let archiveDestination = destinationDir
                    .appendingPathComponent(
                        page.archiveURL.lastPathComponent)
                let metadataDestination = destinationDir
                    .appendingPathComponent(
                        page.metadataURL.lastPathComponent)
                guard !FileManager.default.fileExists(
                    atPath: archiveDestination.path) else {
                    continue
                }
                if source.isShared {
                    // Shared pages stay for the registrations
                    // that still share them; the destination
                    // gets its own copy.
                    try FileManager.default.copyItem(
                        at: page.archiveURL,
                        to: archiveDestination)
                    if FileManager.default.fileExists(
                        atPath: page.metadataURL.path) {
                        try? FileManager.default.copyItem(
                            at: page.metadataURL,
                            to: metadataDestination)
                    }
                    copied.append(page)
                } else {
                    try FileManager.default.moveItem(
                        at: page.archiveURL,
                        to: archiveDestination)
                    if FileManager.default.fileExists(
                        atPath: page.metadataURL.path) {
                        try? FileManager.default.moveItem(
                            at: page.metadataURL,
                            to: metadataDestination)
                    }
                    moved.append(page)
                }
            } catch {
                // Leave that page where it is; the restore
                // itself must not fail over a saved page.
                continue
            }
        }
        if destination.isShared,
           let registered = destination.registeredURL,
           !(moved.isEmpty && copied.isEmpty) {
            recordOwnersLocked(
                in: destinationDir, registeredURL: registered,
                adding: destination.siblingIDs)
        }
        guard canSyncCatalog else { return }
        if !moved.isEmpty {
            CoreDatabase.removeSavedPageCatalog(
                siteID: sourceID,
                normalizedURLs: moved.map {
                    normalizedURLKey($0.pageURL)
                })
        }
        for page in moved + copied {
            let byteCount = Int64(
                (try? destinationDir.appendingPathComponent(
                    page.archiveURL.lastPathComponent)
                    .resourceValues(forKeys: [.fileSizeKey]))?
                    .fileSize ?? 0)
            for siteID in destination.siblingIDs {
                CoreDatabase.upsertSavedPageCatalog(
                    SavedPageCatalogEntry(
                        siteID: siteID,
                        urlString: page.pageURL.absoluteString,
                        normalizedURL: normalizedURLKey(
                            page.pageURL),
                        fileName: page.archiveURL
                            .lastPathComponent,
                        savedAt: page.savedAt,
                        firstSavedAt: page.firstSavedAt,
                        etag: page.etag,
                        lastModified: page.lastModified,
                        byteCount: byteCount))
            }
        }
    }

    // MARK: - Removal

    /// Which of the ordered pages 「既読は消せる」 may
    /// delete: the pages before the current one. When the
    /// current page is not in the list at all, nothing may
    /// be deleted — its position is unknown, so every page
    /// might still be unread.
    static func readPageURLsToDelete(
        orderedPageURLs: [URL], currentPageURL: URL
    ) -> [URL] {
        let currentKey = normalizedURLKey(currentPageURL)
        guard let index = orderedPageURLs.firstIndex(where: {
            normalizedURLKey($0) == currentKey
        }) else { return [] }
        return Array(orderedPageURLs[..<index])
    }

    /// Deletes the read pages before `currentPageURL` among
    /// `orderedPageURLs` (the saved episode pages, in
    /// order). Deletes nothing and returns 0 when the
    /// current page is not among them.
    @discardableResult
    static func removeReadPages(
        itemID: UUID, registeredURL: URL?,
        orderedPageURLs: [URL], currentPageURL: URL
    ) -> Int {
        let targets = readPageURLsToDelete(
            orderedPageURLs: orderedPageURLs,
            currentPageURL: currentPageURL)
        guard !targets.isEmpty else { return 0 }
        removePages(
            itemID: itemID, registeredURL: registeredURL,
            pageURLs: targets)
        return targets.count
    }

    /// Removes only the named saved pages of a site (the read
    /// pages of a novel, for example), catalogue included.
    /// Shared pages go for every registration of the URL:
    /// they are the same pages.
    static func removePages(
        itemID: UUID, registeredURL: URL?, pageURLs: [URL]
    ) {
        lock.lock()
        defer { lock.unlock() }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        let keys = Set(pageURLs.map(normalizedURLKey))
        var directories: [URL] = []
        if let storageDir = context.storageDirectory {
            directories.append(storageDir)
        }
        if context.isShared {
            directories += context.siblingIDs.compactMap {
                siteDirectory(for: $0)
            }
        }
        for directory in directories {
            for page in pagesInDirectoryLocked(directory)
            where keys.contains(normalizedURLKey(page.pageURL)) {
                try? FileManager.default.removeItem(
                    at: page.archiveURL)
                try? FileManager.default.removeItem(
                    at: page.metadataURL)
            }
        }
        if canSyncCatalog {
            for siteID in context.siblingIDs {
                CoreDatabase.removeSavedPageCatalog(
                    siteID: siteID,
                    normalizedURLs: Array(keys))
            }
        }
    }

    static func removePages(itemID: UUID, pageURLs: [URL]) {
        removePages(
            itemID: itemID, registeredURL: nil,
            pageURLs: pageURLs)
    }

    /// Removes a site's saved pages and their catalogue
    /// rows. When another registration of the same URL
    /// remains, the shared pages stay for it and only this
    /// registration's rows and per-site files go.
    static func remove(itemID: UUID, registeredURL: URL?) {
        lock.lock()
        defer { lock.unlock() }
        bumpClearGenerationLocked()
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        removeFilesOnlyLocked(context: context)
        if canSyncCatalog {
            CoreDatabase.removeSavedPageCatalog(siteID: itemID)
        }
    }

    static func remove(itemID: UUID) {
        remove(itemID: itemID, registeredURL: nil)
    }

    /// Removes only the files. Used when the database layer has
    /// already removed the site and its catalogue rows together
    /// (finalising an expired deletion), so the catalogue must
    /// not be touched again here. Shared pages stay while
    /// another owner registration still exists.
    static func removeFilesOnly(itemID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        bumpClearGenerationLocked()
        if let itemDir = siteDirectory(for: itemID) {
            try? FileManager.default.removeItem(at: itemDir)
        }
        if let legacyArchive = legacyArchiveURL(for: itemID) {
            try? FileManager.default.removeItem(at: legacyArchive)
        }
        if let legacyMetadata = legacyMetadataURL(for: itemID) {
            try? FileManager.default.removeItem(at: legacyMetadata)
        }
        let existingSiteIDs = Set(
            CoreDatabase.siteRegisteredURLs().keys)
        for (sharedDir, owners) in sharedDirectoriesLocked() {
            let ownerIDs = (owners?.siteIDs ?? [])
                .compactMap { UUID(uuidString: $0) }
            guard ownerIDs.contains(itemID) else { continue }
            let remainingOwners = ownerIDs.filter {
                $0 != itemID && existingSiteIDs.contains($0)
            }
            if remainingOwners.isEmpty {
                try? FileManager.default.removeItem(
                    at: sharedDir)
            }
        }
    }

    /// Caller must hold the lock.
    private static func removeFilesOnlyLocked(context: Context) {
        if let itemDir = siteDirectory(for: context.itemID) {
            try? FileManager.default.removeItem(at: itemDir)
        }
        if let legacyArchive = legacyArchiveURL(
            for: context.itemID) {
            try? FileManager.default.removeItem(at: legacyArchive)
        }
        if let legacyMetadata = legacyMetadataURL(
            for: context.itemID) {
            try? FileManager.default.removeItem(at: legacyMetadata)
        }
        guard context.isShared,
              let sharedDir = context.storageDirectory
        else { return }
        // Other registrations of the same URL keep the
        // shared pages. Owners recorded in the directory
        // count too when the database could not be read:
        // keeping pages is recoverable, deleting another
        // registration's pages is not.
        let recordedOwners = (readOwners(in: sharedDir)?.siteIDs
            ?? []).compactMap { UUID(uuidString: $0) }
        let otherSiblings = context.siblingIDs.filter {
            $0 != context.itemID
        }
        let otherRecorded = recordedOwners.filter {
            $0 != context.itemID
                && (context.registeredURLsBySite.isEmpty
                    || context.registeredURLsBySite[$0] != nil)
        }
        if otherSiblings.isEmpty, otherRecorded.isEmpty {
            try? FileManager.default.removeItem(at: sharedDir)
        }
    }

    /// One saved page in the read-only inventory below.
    struct InventoryPage: Equatable {
        var pageURL: URL
        /// Archive plus its metadata file.
        var bytes: Int64
        var savedAt: Date
        var firstSavedAt: Date
    }

    /// One storage group in the read-only inventory: a
    /// shared directory (one registered URL, possibly
    /// several registrations), a per-site directory, or
    /// legacy one-archive files of one site.
    struct InventoryGroup: Equatable {
        /// Registered URL from the owners record, when the
        /// group has one.
        var registeredURL: URL?
        /// Registrations recorded as owning the group; for
        /// per-site and legacy groups, that one site.
        var siteIDs: [UUID]
        var pages: [InventoryPage]
        /// Every file in the group, incomplete pages and
        /// the owners record included, so the groups add
        /// up to `totalBytes()`.
        var bytes: Int64
        var fileCount: Int
    }

    /// Read-only inventory of every saved page, for the
    /// storage breakdown screen. Unlike `backupPageInfos`
    /// this never migrates or moves anything: legacy files
    /// are listed as they are, and a shared directory with
    /// no owners record is listed too (it is still held
    /// storage, even when no registration claims it).
    static func inventory() -> [InventoryGroup] {
        lock.lock()
        defer { lock.unlock() }
        guard let directory = Self.directory,
              let entries = try? FileManager.default
                .contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: [.isDirectoryKey])
        else { return [] }
        func fileBytes(_ url: URL) -> Int64 {
            Int64((try? url.resourceValues(
                forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        func groupBytes(_ dir: URL) -> (Int64, Int) {
            var bytes: Int64 = 0
            var count = 0
            if let enumerator = FileManager.default.enumerator(
                at: dir,
                includingPropertiesForKeys: [
                    .isRegularFileKey, .fileSizeKey]) {
                for case let url as URL in enumerator {
                    let values = try? url.resourceValues(
                        forKeys: [.isRegularFileKey, .fileSizeKey])
                    if values?.isRegularFile == true {
                        bytes += Int64(values?.fileSize ?? 0)
                        count += 1
                    }
                }
            }
            return (bytes, count)
        }
        func inventoryPages(_ dir: URL) -> [InventoryPage] {
            deduplicated(pagesInDirectoryLocked(dir)).map {
                InventoryPage(
                    pageURL: $0.pageURL,
                    bytes: fileBytes($0.archiveURL)
                        + fileBytes($0.metadataURL),
                    savedAt: $0.savedAt,
                    firstSavedAt: $0.firstSavedAt)
            }
        }
        var groups: [InventoryGroup] = []
        var legacyFiles: [UUID: [URL]] = [:]
        for entry in entries {
            let isDirectory = (try? entry.resourceValues(
                forKeys: [.isDirectoryKey]))?.isDirectory == true
            if isDirectory {
                if entry.lastPathComponent == "shared" {
                    continue
                }
                guard let siteID = UUID(
                    uuidString: entry.lastPathComponent)
                else {
                    // A directory this layout does not know:
                    // still held storage, listed unattributed
                    // so the groups add up to the total.
                    let (bytes, count) = groupBytes(entry)
                    groups.append(InventoryGroup(
                        registeredURL: nil, siteIDs: [],
                        pages: inventoryPages(entry),
                        bytes: bytes, fileCount: count))
                    continue
                }
                let (bytes, count) = groupBytes(entry)
                groups.append(InventoryGroup(
                    registeredURL: nil, siteIDs: [siteID],
                    pages: inventoryPages(entry),
                    bytes: bytes, fileCount: count))
            } else if let siteID = UUID(uuidString: entry
                .deletingPathExtension().lastPathComponent) {
                legacyFiles[siteID, default: []].append(entry)
            } else {
                groups.append(InventoryGroup(
                    registeredURL: nil, siteIDs: [], pages: [],
                    bytes: fileBytes(entry), fileCount: 1))
            }
        }
        for (siteID, files) in legacyFiles {
            var pages: [InventoryPage] = []
            for file in files
            where file.pathExtension.lowercased() == "json" {
                guard let data = try? Data(contentsOf: file),
                      let metadata = try? JSONDecoder().decode(
                        Metadata.self, from: data),
                      let pageURL = URL(string: metadata.url)
                else { continue }
                let archive = files.first {
                    $0.pathExtension.lowercased() == "webarchive"
                }
                pages.append(InventoryPage(
                    pageURL: pageURL,
                    bytes: fileBytes(file)
                        + (archive.map(fileBytes) ?? 0),
                    savedAt: metadata.savedAt,
                    firstSavedAt: metadata.firstSavedAt
                        ?? metadata.savedAt))
            }
            groups.append(InventoryGroup(
                registeredURL: nil, siteIDs: [siteID],
                pages: pages,
                bytes: files.reduce(Int64(0)) {
                    $0 + fileBytes($1)
                },
                fileCount: files.count))
        }
        for (sharedDir, owners) in sharedDirectoriesLocked() {
            let (bytes, count) = groupBytes(sharedDir)
            groups.append(InventoryGroup(
                registeredURL: owners.flatMap {
                    URL(string: $0.registeredURL)
                },
                siteIDs: (owners?.siteIDs ?? [])
                    .compactMap { UUID(uuidString: $0) },
                pages: inventoryPages(sharedDir),
                bytes: bytes, fileCount: count))
        }
        return groups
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
    /// (the settings clear keeps 「消さない」 sites).
    /// Orphaned pages of sites that no longer exist are
    /// removed too. A shared directory is kept when any
    /// registration of its URL is kept; when the kept
    /// sites' URLs cannot all be resolved, shared pages are
    /// kept rather than risk deleting a 「消さない」
    /// site's pages. Saves that began before the clear are
    /// discarded by generation, kept sites included: the
    /// page is saved again on its next open.
    static func removeAll(except keptItemIDs: Set<UUID>) {
        lock.lock()
        defer { lock.unlock() }
        bumpClearGenerationLocked()
        guard let directory = Self.directory else { return }
        let fileManager = FileManager.default
        if keptItemIDs.isEmpty {
            try? fileManager.removeItem(at: directory)
            if canSyncCatalog {
                CoreDatabase.removeSavedPageCatalog(except: [])
            }
            return
        }
        let bySite = CoreDatabase.databaseExists
            ? CoreDatabase.siteRegisteredURLs() : [:]
        var keptKeys: Set<String> = []
        var keptCatalogIDs = keptItemIDs
        for id in keptItemIDs {
            guard let urlString = bySite[id],
                  let url = URL(string: urlString)
            else { continue }
            let key = normalizedRegisteredURLKey(url)
            keptKeys.insert(key)
            for (siteID, otherString) in bySite {
                if let other = URL(string: otherString),
                   normalizedRegisteredURLKey(other) == key {
                    keptCatalogIDs.insert(siteID)
                }
            }
        }
        let resolvedAllKept = keptItemIDs.allSatisfy {
            bySite[$0] != nil
        }
        var removedFiles = false
        if let files = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil) {
            for file in files {
                if file.lastPathComponent == "shared" {
                    continue
                }
                let name = file.deletingPathExtension()
                    .lastPathComponent
                if let id = UUID(uuidString: name),
                   keptItemIDs.contains(id) {
                    continue
                }
                try? fileManager.removeItem(at: file)
            }
            removedFiles = true
        }
        if resolvedAllKept {
            for (sharedDir, owners)
                in sharedDirectoriesLocked() {
                let key = owners.flatMap {
                    URL(string: $0.registeredURL)
                }.map(normalizedRegisteredURLKey)
                if let key, keptKeys.contains(key) {
                    continue
                }
                try? fileManager.removeItem(at: sharedDir)
            }
        }
        // Only sync the catalogue when the files were actually
        // dealt with; a listing failure must not drop catalogue
        // rows for files that are still there.
        if removedFiles, canSyncCatalog {
            CoreDatabase.removeSavedPageCatalog(
                except: keptCatalogIDs)
        }
    }

    /// Drops saved pages whose site no longer exists (deleted or
    /// replaced by an import), so storage cannot grow without
    /// bound. Legacy single archives of surviving sites are
    /// migrated into the page-unit layout here, and per-site
    /// pages of surviving sites into the shared layout.
    /// Shared directories are dropped only when every valid
    /// site's registered URL could be resolved, so an
    /// unreadable database never costs a live site its pages.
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
        // Shared migration for the surviving sites, then
        // shared directories no surviving site points at.
        let bySite = CoreDatabase.databaseExists
            ? CoreDatabase.siteRegisteredURLs() : [:]
        var validKeys: Set<String> = []
        var resolvedAllValid = true
        for id in validItemIDs {
            if let urlString = bySite[id],
               let url = URL(string: urlString) {
                validKeys.insert(
                    normalizedRegisteredURLKey(url))
            } else {
                resolvedAllValid = false
            }
            migrateToSharedLocked(
                makeContext(itemID: id, registeredURL: nil))
        }
        if resolvedAllValid {
            for (sharedDir, owners)
                in sharedDirectoriesLocked() {
                let key = owners.flatMap {
                    URL(string: $0.registeredURL)
                }.map(normalizedRegisteredURLKey)
                if let key, validKeys.contains(key) {
                    continue
                }
                try? FileManager.default.removeItem(
                    at: sharedDir)
            }
        }
        if canSyncCatalog {
            CoreDatabase.removeSavedPageCatalog(
                except: validItemIDs)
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
    /// open path). Error pages are not saved. The clear
    /// generation is captured before the archive is created,
    /// so clearing saved pages while creation is in flight
    /// discards this save instead of resurrecting the page.
    /// `etag` / `lastModified` are the main response's
    /// validators when the caller saw them.
    static func save(webView: WKWebView, itemID: UUID,
                     registeredURL: URL?,
                     pageURL: URL, statusCode: Int?,
                     etag: String? = nil,
                     lastModified: String? = nil,
                     token: PageArchiveStore.SaveToken? = nil,
                     acceptResult: () -> Bool = { true }) async {
        guard shouldSave(finalURL: pageURL, html: nil) else { return }
        if let statusCode, statusCode >= 400 { return }
        let token = token ?? PageArchiveStore.saveToken()
        let data: Data? = await withCheckedContinuation { continuation in
            webView.createWebArchiveData { result in
                continuation.resume(returning: try? result.get())
            }
        }
        guard let data, webView.url == pageURL, acceptResult() else { return }
        PageArchiveStore.save(
            itemID: itemID, registeredURL: registeredURL,
            pageURL: pageURL, data: data,
            etag: etag, lastModified: lastModified,
            token: token)
    }

    static func save(webView: WKWebView, itemID: UUID,
                     pageURL: URL, statusCode: Int?,
                     acceptResult: () -> Bool = { true }) async {
        await save(
            webView: webView, itemID: itemID,
            registeredURL: nil, pageURL: pageURL,
            statusCode: statusCode, acceptResult: acceptResult)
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
    static func load(itemID: UUID, registeredURL: URL?,
                     url: URL, timeout: TimeInterval,
                     save: Bool,
                     acceptResult: @escaping () -> Bool = { true })
        async -> LoadedPage? {
        let loader = PageLoader(
            itemID: itemID, registeredURL: registeredURL)
        return await loader.load(url: url, timeout: timeout,
                                 save: save, acceptResult: acceptResult)
    }

    static func load(itemID: UUID, url: URL, timeout: TimeInterval,
                     save: Bool,
                     acceptResult: @escaping () -> Bool = { true })
        async -> LoadedPage? {
        await load(
            itemID: itemID, registeredURL: nil, url: url,
            timeout: timeout, save: save,
            acceptResult: acceptResult)
    }
}

/// One off-screen load. Kept alive by the awaiting call; the
/// web view is discarded with it.
@MainActor
private final class PageLoader: NSObject, WKNavigationDelegate {
    private let itemID: UUID
    private let registeredURL: URL?
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<PageSaver.LoadedPage?, Never>?
    private var statusCode: Int?
    /// Main response validators, held with the saved page
    /// for the next unchanged check.
    private var etag: String?
    private var lastModified: String?
    /// Captured when the load begins: a clear of saved
    /// pages during the load discards the save at the end.
    private var saveToken: PageArchiveStore.SaveToken?
    private var finished = false
    private var save = true
    private var acceptResult: () -> Bool = { true }

    init(itemID: UUID, registeredURL: URL?) {
        self.itemID = itemID
        self.registeredURL = registeredURL
    }

    func load(url: URL, timeout: TimeInterval, save: Bool,
              acceptResult: @escaping () -> Bool)
        async -> PageSaver.LoadedPage? {
        self.save = save
        self.acceptResult = acceptResult
        saveToken = PageArchiveStore.saveToken()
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
            etag = http.value(forHTTPHeaderField: "ETag")
            lastModified = http.value(
                forHTTPHeaderField: "Last-Modified")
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
                        registeredURL: self.registeredURL,
                        pageURL: finalURL, statusCode: status,
                        etag: self.etag,
                        lastModified: self.lastModified,
                        token: self.saveToken,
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
