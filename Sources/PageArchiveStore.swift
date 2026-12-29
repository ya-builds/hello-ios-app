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

    /// Entrance that asked for a save, for the existing
    /// page diagnostic. No URL or title is recorded.
    enum SaveOrigin: String {
        case manual = "手動"
        case autoUpdate = "自動更新"
        case prefetch = "先取り"
        case pending = "保存待ち"
        case leave = "離脱時"
        case restore = "リストア"
        case unknown = "不明"
    }

    struct RemovalResult: Equatable {
        var fileRemovalSucceeded = true
        var catalogRemovalAttempted = false
        var catalogRemovalSucceeded = false
        var removedFileCount = 0
        var removedBytes: Int64 = 0
    }

    /// How far a removal reaches when several
    /// registrations share the saved pages. The two are
    /// judged per operation, never merged:
    ///
    /// - `detachRegistration`: only this registration is
    ///   cut loose (its catalogue rows and per-site files
    ///   go). Pages another registration still needs stay,
    ///   body included.
    /// - `deleteForAllRegistrations`: the user asked to
    ///   delete the saved pages themselves, so the shared
    ///   body and every sharing registration's catalogue
    ///   rows go, however many registrations share them.
    ///   Their saved-page pending entries are cancelled
    ///   too, so a deleted page is not fetched back.
    enum RemovalScope: Equatable {
        case detachRegistration
        case deleteForAllRegistrations
    }

    struct SavedPageState: Equatable {
        var isComplete = false
        var savedAt: Date?
        var byteCount: Int64?
        var fileName: String?
    }

    private struct DiagnosticState {
        var archiveExists = false
        var archiveBytes: Int64 = 0
        var metadataExists = false
        var metadataBytes: Int64 = 0
        var completeCount = 0
        var catalogCount = 0
        var catalogBytes: Int64 = 0
        var ownersExists = false

        var text: String {
            "本文=\(archiveExists ? String(archiveBytes) : "なし")"
                + " 記録=\(metadataExists ? String(metadataBytes) : "なし")"
                + " 完全=\(completeCount) 目録=\(catalogCount)/\(catalogBytes)"
                + " owners=\(ownersExists)"
        }
    }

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

    private static func diagnostic(_ line: String) {
        PageDiagnostic.record(line)
    }

    private static func shortHash(forKey key: String) -> String {
        fileName(forKey: key)
    }

    private static func fileBytes(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(
            forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }

    private static func standardizedPath(_ url: URL) -> String {
        url.standardizedFileURL.path
    }

    private static func isSameFile(
        _ candidate: URL, protected: URL, base: String
    ) -> Bool {
        candidate.lastPathComponent == protected.lastPathComponent
            || candidate.deletingPathExtension().lastPathComponent == base
            || standardizedPath(candidate) == standardizedPath(protected)
            || candidate.resolvingSymlinksInPath().path
                == protected.resolvingSymlinksInPath().path
    }

    private static func diagnosticStateLocked(
        context: Context, key: String, base: String
    ) -> DiagnosticState {
        var state = DiagnosticState()
        var directories: [URL] = []
        if let storageDir = context.storageDirectory {
            directories.append(storageDir)
            state.ownersExists = FileManager.default.fileExists(
                atPath: ownersURL(in: storageDir).path)
            let archive = storageDir.appendingPathComponent(
                "\(base).webarchive")
            let metadata = storageDir.appendingPathComponent(
                "\(base).json")
            state.archiveExists = FileManager.default.fileExists(
                atPath: archive.path)
            state.archiveBytes = fileBytes(archive)
            state.metadataExists = FileManager.default.fileExists(
                atPath: metadata.path)
            state.metadataBytes = fileBytes(metadata)
        }
        if context.isShared {
            directories += context.siblingIDs.compactMap {
                siteDirectory(for: $0)
            }
        }
        var completeKeys: Set<String> = []
        for directory in directories {
            for page in pagesInDirectoryLocked(directory)
            where normalizedURLKey(page.pageURL) == key {
                completeKeys.insert(
                    standardizedPath(page.archiveURL))
            }
        }
        state.completeCount = completeKeys.count
        let entries = CoreDatabase.savedPageCatalog().filter {
            context.siblingIDs.contains($0.siteID)
                && ($0.normalizedURL == key
                    || URL(string: $0.urlString).map(
                        normalizedURLKey) == key)
        }
        state.catalogCount = entries.count
        state.catalogBytes = entries.map(\.byteCount).max() ?? 0
        return state
    }

    /// Installs a staged archive/metadata pair without first
    /// deleting the destination. Existing destination files
    /// are moved aside and put back if either half cannot be
    /// installed or verified. Caller must hold the lock.
    private static func installPairLocked(
        stagedArchive: URL, stagedMetadata: URL,
        destinationArchive: URL, destinationMetadata: URL,
        expectedKey: String, expectedArchiveBytes: Int64
    ) throws {
        let fileManager = FileManager.default
        let directory = destinationArchive.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: directory, withIntermediateDirectories: true)
        guard fileBytes(stagedArchive) == expectedArchiveBytes,
              expectedArchiveBytes > 0,
              let metadataData = try? Data(contentsOf: stagedMetadata),
              let metadata = try? JSONDecoder().decode(
                Metadata.self, from: metadataData),
              let metadataURL = URL(string: metadata.url),
              normalizedURLKey(metadataURL) == expectedKey
        else {
            throw CocoaError(.fileWriteUnknown)
        }
        let archiveBackup = directory.appendingPathComponent(
            ".saved-page-backup-\(UUID().uuidString).webarchive")
        let metadataBackup = directory.appendingPathComponent(
            ".saved-page-backup-\(UUID().uuidString).json")
        var backedUpArchive = false
        var backedUpMetadata = false
        var installedArchive = false
        var installedMetadata = false
        do {
            if fileManager.fileExists(atPath: destinationArchive.path) {
                try fileManager.moveItem(
                    at: destinationArchive, to: archiveBackup)
                backedUpArchive = true
            }
            if fileManager.fileExists(atPath: destinationMetadata.path) {
                try fileManager.moveItem(
                    at: destinationMetadata, to: metadataBackup)
                backedUpMetadata = true
            }
            try fileManager.moveItem(
                at: stagedArchive, to: destinationArchive)
            installedArchive = true
            try fileManager.moveItem(
                at: stagedMetadata, to: destinationMetadata)
            installedMetadata = true
            guard fileBytes(destinationArchive) == expectedArchiveBytes,
                  let installedData = try? Data(
                    contentsOf: destinationMetadata),
                  let installed = try? JSONDecoder().decode(
                    Metadata.self, from: installedData),
                  let installedURL = URL(string: installed.url),
                  normalizedURLKey(installedURL) == expectedKey
            else { throw CocoaError(.fileWriteUnknown) }
            if backedUpArchive {
                try? fileManager.removeItem(at: archiveBackup)
            }
            if backedUpMetadata {
                try? fileManager.removeItem(at: metadataBackup)
            }
        } catch {
            if installedArchive {
                try? fileManager.removeItem(at: destinationArchive)
            }
            if installedMetadata {
                try? fileManager.removeItem(at: destinationMetadata)
            }
            if backedUpArchive {
                try? fileManager.moveItem(
                    at: archiveBackup, to: destinationArchive)
            }
            if backedUpMetadata {
                try? fileManager.moveItem(
                    at: metadataBackup, to: destinationMetadata)
            }
            throw error
        }
    }

    private static func removeFileLocked(
        _ url: URL
    ) -> (succeeded: Bool, bytes: Int64) {
        let bytes = fileBytes(url)
        guard FileManager.default.fileExists(atPath: url.path)
        else { return (true, 0) }
        do {
            try FileManager.default.removeItem(at: url)
            return (!FileManager.default.fileExists(atPath: url.path), bytes)
        } catch {
            return (false, bytes)
        }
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
    /// The implementation is `SharedURLNormalization` in
    /// the shared code, so the share extension judges a
    /// URL exactly like the app: scheme and host case, a
    /// default port and the fragment are folded (a
    /// fragment difference is the same page), while the
    /// query and a trailing slash stay different.
    static func normalizedURLKey(_ url: URL) -> String {
        SharedURLNormalization.key(for: url)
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
    @discardableResult
    private static func recordOwnersLocked(
        in directory: URL, registeredURL: URL,
        adding siteIDs: [UUID]
    ) -> Bool {
        var ids = Set(readOwners(in: directory)?.siteIDs ?? [])
        ids.formUnion(siteIDs.map(\.uuidString))
        let owners = SharedOwners(
            registeredURL: registeredURL.absoluteString,
            siteIDs: ids.sorted())
        guard let encoded = try? JSONEncoder().encode(owners)
        else { return false }
        do {
            try encoded.write(
                to: ownersURL(in: directory), options: .atomic)
            return true
        } catch {
            return false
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
        let key = normalizedURLKey(pageURL)
        let base = pageFileName(for: pageURL)
        let archiveURL = itemDir.appendingPathComponent("\(base).webarchive")
        let metadataURL = itemDir.appendingPathComponent("\(base).json")
        let host = pageURL.host ?? "-"
        var moved = 0
        var deleted = 0
        var failed = 0
        do {
            try FileManager.default.createDirectory(at: itemDir, withIntermediateDirectories: true)
            let destinationComplete = pagesInDirectoryLocked(itemDir).contains {
                normalizedURLKey($0.pageURL) == key
                    && standardizedPath($0.archiveURL) == standardizedPath(archiveURL)
            }
            if destinationComplete {
                let archiveRemoval = removeFileLocked(legacyArchive)
                let metadataRemoval = removeFileLocked(legacyMetadata)
                if archiveRemoval.succeeded && metadataRemoval.succeeded {
                    deleted += 1
                } else {
                    failed += 1
                }
            } else {
                var migrated = metadata
                if migrated.firstSavedAt == nil {
                    migrated.firstSavedAt = metadata.savedAt
                }
                let stagedArchive = itemDir.appendingPathComponent(
                    ".saved-page-staged-\(UUID().uuidString).webarchive")
                let stagedMetadata = itemDir.appendingPathComponent(
                    ".saved-page-staged-\(UUID().uuidString).json")
                defer {
                    try? FileManager.default.removeItem(at: stagedArchive)
                    try? FileManager.default.removeItem(at: stagedMetadata)
                }
                try FileManager.default.copyItem(
                    at: legacyArchive, to: stagedArchive)
                try JSONEncoder().encode(migrated).write(
                    to: stagedMetadata, options: .atomic)
                try installPairLocked(
                    stagedArchive: stagedArchive,
                    stagedMetadata: stagedMetadata,
                    destinationArchive: archiveURL,
                    destinationMetadata: metadataURL,
                    expectedKey: key,
                    expectedArchiveBytes: fileBytes(legacyArchive))
                let archiveRemoval = removeFileLocked(legacyArchive)
                let metadataRemoval = removeFileLocked(legacyMetadata)
                if archiveRemoval.succeeded && metadataRemoval.succeeded {
                    moved += 1
                } else {
                    failed += 1
                }
            }
        } catch {
            failed += 1
        }
        if moved > 0 || deleted > 0 || failed > 0 {
            diagnostic(
                "移行 host=\(host) hash=\(shortHash(forKey: key))"
                    + " 種別=旧形式 移動=\(moved) 削除=\(deleted) 失敗=\(failed)")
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
        var moved = 0
        var deleted = 0
        var failed = 0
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
                    let archiveRemoval = removeFileLocked(page.archiveURL)
                    let metadataRemoval = removeFileLocked(page.metadataURL)
                    if archiveRemoval.succeeded
                        && metadataRemoval.succeeded {
                        deleted += 1
                        changed = true
                    } else {
                        failed += 1
                    }
                    continue
                }
                do {
                    try fileManager.createDirectory(
                        at: sharedDir,
                        withIntermediateDirectories: true)
                    let metadata = Metadata(
                        url: page.pageURL.absoluteString,
                        savedAt: page.savedAt,
                        firstSavedAt: min(
                            page.firstSavedAt,
                            sharedPage?.firstSavedAt
                                ?? page.firstSavedAt),
                        etag: page.etag ?? sharedPage?.etag,
                        lastModified: page.lastModified
                            ?? sharedPage?.lastModified)
                    let base = pageFileName(for: page.pageURL)
                    let archiveDestination = sharedDir
                        .appendingPathComponent("\(base).webarchive")
                    let metadataDestination = sharedDir
                        .appendingPathComponent("\(base).json")
                    let stagedArchive = sharedDir.appendingPathComponent(
                        ".saved-page-staged-\(UUID().uuidString).webarchive")
                    let stagedMetadata = sharedDir.appendingPathComponent(
                        ".saved-page-staged-\(UUID().uuidString).json")
                    defer {
                        try? fileManager.removeItem(at: stagedArchive)
                        try? fileManager.removeItem(at: stagedMetadata)
                    }
                    try fileManager.copyItem(
                        at: page.archiveURL, to: stagedArchive)
                    try JSONEncoder().encode(metadata).write(
                        to: stagedMetadata, options: .atomic)
                    try installPairLocked(
                        stagedArchive: stagedArchive,
                        stagedMetadata: stagedMetadata,
                        destinationArchive: archiveDestination,
                        destinationMetadata: metadataDestination,
                        expectedKey: key,
                        expectedArchiveBytes: fileBytes(page.archiveURL))
                    let archiveRemoval = removeFileLocked(page.archiveURL)
                    let metadataRemoval = removeFileLocked(page.metadataURL)
                    if archiveRemoval.succeeded
                        && metadataRemoval.succeeded {
                        moved += 1
                        changed = true
                    } else {
                        failed += 1
                    }
                    sharedByKey[key] = SavedPage(
                        archiveURL: archiveDestination,
                        metadataURL: metadataDestination,
                        pageURL: page.pageURL,
                        firstSavedAt: metadata.firstSavedAt
                            ?? page.firstSavedAt,
                        savedAt: page.savedAt,
                        etag: metadata.etag,
                        lastModified: metadata.lastModified)
                } catch {
                    failed += 1
                    continue
                }
            }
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
        if moved > 0 || deleted > 0 || failed > 0 {
            diagnostic(
                "移行 host=\(registeredURL.host ?? "-")"
                    + " hash=\(context.normalizedRegisteredKey.map(shortHash(forKey:)) ?? "-")"
                    + " 種別=共有 移動=\(moved) 削除=\(deleted) 失敗=\(failed)")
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
                     token: SaveToken? = nil,
                     origin: SaveOrigin = .unknown) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let key = normalizedURLKey(pageURL)
        let base = fileName(forKey: key)
        let host = pageURL.host ?? "-"
        let hash = shortHash(forKey: key)
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        let before = diagnosticStateLocked(
            context: context, key: key, base: base)
        func fail(_ reason: String) -> Bool {
            let after = diagnosticStateLocked(
                context: context, key: key, base: base)
            diagnostic(
                "保存失敗 入口=\(origin.rawValue) host=\(host) hash=\(hash)"
                    + " 理由=\(reason) 前[\(before.text)] 後[\(after.text)]")
            return false
        }
        guard let directory = context.storageDirectory else {
            return fail("保存先なし")
        }
        if let token,
           token.generation != clearGeneration {
            return fail("世代不一致")
        }
        guard !data.isEmpty, data.count <= maxBytes else {
            return fail("本文容量")
        }
        migrateLegacyLocked(itemID: itemID)
        migrateToSharedLocked(context)
        let existing = pagesInDirectoryLocked(directory)
            .first { normalizedURLKey($0.pageURL) == key }
        let now = Date()
        let metadata = Metadata(
            url: pageURL.absoluteString,
            savedAt: now,
            firstSavedAt: existing?.firstSavedAt
                ?? existing?.savedAt ?? now,
            etag: etag, lastModified: lastModified)
        let archiveURL = directory.appendingPathComponent(
            "\(base).webarchive")
        let metadataURL = directory.appendingPathComponent(
            "\(base).json")
        let stagedArchive = directory.appendingPathComponent(
            ".saved-page-staged-\(UUID().uuidString).webarchive")
        let stagedMetadata = directory.appendingPathComponent(
            ".saved-page-staged-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: stagedArchive)
            try? FileManager.default.removeItem(at: stagedMetadata)
        }
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            try data.write(to: stagedArchive, options: .atomic)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(metadata).write(
                to: stagedMetadata, options: .atomic)
            try installPairLocked(
                stagedArchive: stagedArchive,
                stagedMetadata: stagedMetadata,
                destinationArchive: archiveURL,
                destinationMetadata: metadataURL,
                expectedKey: key,
                expectedArchiveBytes: Int64(data.count))
        } catch {
            return fail("書込み")
        }

        // Remove older duplicates of the same page (for
        // example a file written under an older naming
        // scheme). The pair just installed is protected by
        // file name, base name and standardised path, so a
        // duplicate judgement can never delete the new save.
        var candidateDirectories: [(URL, Bool)] = [(directory, false)]
        if context.isShared {
            candidateDirectories += context.siblingIDs.compactMap {
                siteDirectory(for: $0).map { ($0, true) }
            }
        }
        var candidates: [(page: SavedPage, perSite: Bool)] = []
        for (candidateDirectory, perSite) in candidateDirectories {
            for page in pagesInDirectoryLocked(candidateDirectory)
            where normalizedURLKey(page.pageURL) == key {
                candidates.append((page, perSite))
            }
        }
        var duplicateDeleted = 0
        var duplicateBytes: Int64 = 0
        var duplicateFailed = 0
        for candidate in candidates {
            let page = candidate.page
            let sameArchiveName = page.archiveURL.lastPathComponent
                == archiveURL.lastPathComponent
            let sameMetadataName = page.metadataURL.lastPathComponent
                == metadataURL.lastPathComponent
            let sameBase = page.archiveURL
                .deletingPathExtension().lastPathComponent == base
            let urlEqual = page.archiveURL == archiveURL
                || page.metadataURL == metadataURL
            let pathEqual = standardizedPath(page.archiveURL)
                    == standardizedPath(archiveURL)
                || standardizedPath(page.metadataURL)
                    == standardizedPath(metadataURL)
            let protected = isSameFile(
                    page.archiveURL, protected: archiveURL, base: base)
                || isSameFile(
                    page.metadataURL, protected: metadataURL, base: base)
            if protected {
                // The installed pair itself is an expected
                // candidate; record it separately only when
                // one of the identity comparisons disagrees,
                // which is the case that needs explaining.
                if !(sameArchiveName && sameMetadataName
                    && sameBase && urlEqual && pathEqual) {
                diagnostic(
                    "重複除外 入口=\(origin.rawValue) host=\(host) hash=\(hash)"
                        + " 候補=\(candidates.count) 同名=\(sameArchiveName || sameMetadataName)"
                        + " 同base=\(sameBase) URL等価=\(urlEqual)"
                        + " 標準パス等価=\(pathEqual) 削除=なし")
                }
                continue
            }
            let archiveRemoval = removeFileLocked(page.archiveURL)
            let metadataRemoval = removeFileLocked(page.metadataURL)
            let removedBytes = (archiveRemoval.succeeded
                    ? archiveRemoval.bytes : 0)
                + (metadataRemoval.succeeded
                    ? metadataRemoval.bytes : 0)
            if archiveRemoval.succeeded
                && metadataRemoval.succeeded {
                duplicateDeleted += 1
                duplicateBytes += removedBytes
            } else {
                duplicateFailed += 1
            }
            diagnostic(
                "重複削除 入口=\(origin.rawValue) host=\(host) hash=\(hash)"
                    + " 候補=\(candidates.count) 同名=\(sameArchiveName || sameMetadataName)"
                    + " 同base=\(sameBase) URL等価=\(urlEqual)"
                    + " 標準パス等価=\(pathEqual)"
                    + " 本文削除=\(archiveRemoval.succeeded)/\(archiveRemoval.bytes)"
                    + " 記録削除=\(metadataRemoval.succeeded)/\(metadataRemoval.bytes)"
                    + " perSite=\(candidate.perSite)")
        }

        // Success means the complete pair is still there
        // after every deletion above. The catalogue is only
        // written after that check, never as a substitute.
        let installed = pagesInDirectoryLocked(directory)
            .first { normalizedURLKey($0.pageURL) == key }
        guard let installed,
              standardizedPath(installed.archiveURL)
                == standardizedPath(archiveURL),
              fileBytes(archiveURL) == Int64(data.count),
              fileManagerFileExists(metadataURL)
        else {
            return fail("保存後確認")
        }
        var ownersSucceeded = true
        if context.isShared,
           let registeredURL = context.registeredURL {
            ownersSucceeded = recordOwnersLocked(
                in: directory, registeredURL: registeredURL,
                adding: context.siblingIDs)
        }
        var catalogAttempted = false
        var catalogSucceeded = false
        if canSyncCatalog {
            catalogAttempted = true
            catalogSucceeded = true
            for sibling in context.siblingIDs {
                let ok = CoreDatabase.upsertSavedPageCatalog(
                    SavedPageCatalogEntry(
                        siteID: sibling,
                        urlString: pageURL.absoluteString,
                        normalizedURL: key,
                        fileName: archiveURL.lastPathComponent,
                        savedAt: now,
                        firstSavedAt: metadata.firstSavedAt ?? now,
                        etag: etag,
                        lastModified: lastModified,
                        byteCount: Int64(data.count)))
                catalogSucceeded = catalogSucceeded && ok
            }
        }
        let after = diagnosticStateLocked(
            context: context, key: key, base: base)
        diagnostic(
            "保存成功 入口=\(origin.rawValue) host=\(host) hash=\(hash)"
                + " 前[\(before.text)] 後[\(after.text)]"
                + " 重複候補=\(candidates.count) 重複削除=\(duplicateDeleted)/\(duplicateBytes)"
                + " 重複失敗=\(duplicateFailed) owners=\(ownersSucceeded)"
                + " 目録更新=\(catalogAttempted)/\(catalogSucceeded)")
        return true
    }

    private static func fileManagerFileExists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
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
            let metadataDestination = storageDir
                .appendingPathComponent("\(base).json")
            let stagedArchive = storageDir.appendingPathComponent(
                ".saved-page-staged-\(UUID().uuidString).webarchive")
            let stagedMetadata = storageDir.appendingPathComponent(
                ".saved-page-staged-\(UUID().uuidString).json")
            let metadata = Metadata(
                url: page.pageURL.absoluteString,
                savedAt: page.savedAt,
                firstSavedAt: page.firstSavedAt,
                etag: page.etag,
                lastModified: page.lastModified)
            do {
                try fileManager.copyItem(
                    at: page.stagedArchiveURL, to: stagedArchive)
                try JSONEncoder().encode(metadata).write(
                    to: stagedMetadata, options: .atomic)
                try installPairLocked(
                    stagedArchive: stagedArchive,
                    stagedMetadata: stagedMetadata,
                    destinationArchive: archiveDestination,
                    destinationMetadata: metadataDestination,
                    expectedKey: key,
                    expectedArchiveBytes: page.byteCount)
            } catch {
                try? fileManager.removeItem(at: stagedArchive)
                try? fileManager.removeItem(at: stagedMetadata)
                diagnostic(
                    "移行 host=\(page.pageURL.host ?? "-") hash=\(shortHash(forKey: key))"
                        + " 種別=追加リストア 移動=0 削除=0 失敗=1")
                throw error
            }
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
        if added > 0 {
            diagnostic(
                "移行 種別=追加リストア 移動=\(added) 削除=0 失敗=0")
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

    /// Complete-file state for one page. A catalogue row
    /// without the archive/metadata pair is not complete
    /// and must be fetched again on the next update.
    static func savedPageState(
        itemID: UUID, registeredURL: URL?, pageURL: URL
    ) -> SavedPageState {
        lock.lock()
        defer { lock.unlock() }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        let key = normalizedURLKey(pageURL)
        guard let page = savedPagesLocked(context).first(where: {
            normalizedURLKey($0.pageURL) == key
        }) else { return SavedPageState() }
        return SavedPageState(
            isComplete: true,
            savedAt: page.savedAt,
            byteCount: fileBytes(page.archiveURL),
            fileName: page.archiveURL.lastPathComponent)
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
        // Catalogue-only rows carry no validators: without
        // a complete saved pair the next update must fetch
        // the page again instead of trusting an unchanged
        // answer for a body that is not there.
        guard let page else { return (nil, nil) }
        var etag = page.etag
        var lastModified = page.lastModified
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
        var failed = 0
        for page in pages
        where !destinationKeys.contains(
            normalizedURLKey(page.pageURL)) {
            let key = normalizedURLKey(page.pageURL)
            do {
                try FileManager.default.createDirectory(
                    at: destinationDir,
                    withIntermediateDirectories: true)
                let base = pageFileName(for: page.pageURL)
                let archiveDestination = destinationDir
                    .appendingPathComponent("\(base).webarchive")
                let metadataDestination = destinationDir
                    .appendingPathComponent("\(base).json")
                let stagedArchive = destinationDir
                    .appendingPathComponent(
                        ".saved-page-staged-\(UUID().uuidString).webarchive")
                let stagedMetadata = destinationDir
                    .appendingPathComponent(
                        ".saved-page-staged-\(UUID().uuidString).json")
                defer {
                    try? FileManager.default.removeItem(at: stagedArchive)
                    try? FileManager.default.removeItem(at: stagedMetadata)
                }
                try FileManager.default.copyItem(
                    at: page.archiveURL, to: stagedArchive)
                try FileManager.default.copyItem(
                    at: page.metadataURL, to: stagedMetadata)
                try installPairLocked(
                    stagedArchive: stagedArchive,
                    stagedMetadata: stagedMetadata,
                    destinationArchive: archiveDestination,
                    destinationMetadata: metadataDestination,
                    expectedKey: key,
                    expectedArchiveBytes: fileBytes(page.archiveURL))
                if source.isShared {
                    copied.append(page)
                } else {
                    let archiveRemoval = removeFileLocked(page.archiveURL)
                    let metadataRemoval = removeFileLocked(page.metadataURL)
                    if archiveRemoval.succeeded
                        && metadataRemoval.succeeded {
                        moved.append(page)
                    } else {
                        failed += 1
                        copied.append(page)
                    }
                }
            } catch {
                failed += 1
                continue
            }
        }
        if !moved.isEmpty || !copied.isEmpty || failed > 0 {
            diagnostic(
                "移行 種別=引き継ぎ 移動=\(moved.count)"
                    + " コピー=\(copied.count) 削除=\(moved.count) 失敗=\(failed)")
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

    /// Rewrites a shared directory's owners record to
    /// exactly these registrations. Caller must hold
    /// the lock.
    private static func writeOwnersLocked(
        in directory: URL, registeredURL: URL,
        siteIDs: [UUID]
    ) {
        let owners = SharedOwners(
            registeredURL: registeredURL.absoluteString,
            siteIDs: siteIDs.map(\.uuidString).sorted())
        if let encoded = try? JSONEncoder().encode(owners) {
            try? encoded.write(
                to: ownersURL(in: directory),
                options: .atomic)
        }
    }

    /// Carries one registration's saved pages across a
    /// base-page URL change (manual move, read-page
    /// deletion, moving before the base page, edit).
    /// Saved pages live in the shared directory keyed by
    /// the registered URL, so without this the pages,
    /// and with them the chain's saved side, would be
    /// left behind under the old URL and the new base
    /// page would see none of them.
    ///
    /// Pages are copied into the new URL's shared
    /// directory (the newest copy of a page wins, as in
    /// sharing migration). When other registrations
    /// still use the old URL, the old directory and its
    /// pages stay for them and only this registration
    /// leaves its owners record; when this registration
    /// was the old directory's only owner, the old
    /// copies are removed after a complete copy so no
    /// orphan is left for the cleanup confirmation.
    /// Catalogue rows follow the pages; the reading
    /// position, episode list and chains are per
    /// registration and do not move. Returns whether
    /// every page was carried over.
    @discardableResult
    static func transferSavedPages(
        itemID: UUID, fromRegisteredURL oldURL: URL,
        toRegisteredURL newURL: URL
    ) -> Bool {
        let oldKey = normalizedRegisteredURLKey(oldURL)
        let newKey = normalizedRegisteredURLKey(newURL)
        guard oldKey != newKey else { return true }
        lock.lock()
        defer { lock.unlock() }
        let source = makeContext(
            itemID: itemID, registeredURL: oldURL)
        let destination = makeContext(
            itemID: itemID, registeredURL: newURL)
        guard let destinationDir =
                destination.storageDirectory else {
            return false
        }
        let sourcePages = savedPagesLocked(source)
        var destinationByKey: [String: SavedPage] = [:]
        for page in savedPagesLocked(destination) {
            destinationByKey[
                normalizedURLKey(page.pageURL)] = page
        }
        var carried: [SavedPage] = []
        var failed = 0
        for page in sourcePages {
            let key = normalizedURLKey(page.pageURL)
            if let existing = destinationByKey[key],
               existing.savedAt >= page.savedAt {
                carried.append(existing)
                continue
            }
            do {
                try FileManager.default.createDirectory(
                    at: destinationDir,
                    withIntermediateDirectories: true)
                let base = pageFileName(for: page.pageURL)
                let archiveDestination = destinationDir
                    .appendingPathComponent(
                        "\(base).webarchive")
                let metadataDestination = destinationDir
                    .appendingPathComponent("\(base).json")
                let stagedArchive = destinationDir
                    .appendingPathComponent(
                        ".saved-page-staged-\(UUID().uuidString).webarchive")
                let stagedMetadata = destinationDir
                    .appendingPathComponent(
                        ".saved-page-staged-\(UUID().uuidString).json")
                defer {
                    try? FileManager.default.removeItem(
                        at: stagedArchive)
                    try? FileManager.default.removeItem(
                        at: stagedMetadata)
                }
                try FileManager.default.copyItem(
                    at: page.archiveURL, to: stagedArchive)
                let metadata = Metadata(
                    url: page.pageURL.absoluteString,
                    savedAt: page.savedAt,
                    firstSavedAt: min(
                        page.firstSavedAt,
                        destinationByKey[key]?.firstSavedAt
                            ?? page.firstSavedAt),
                    etag: page.etag
                        ?? destinationByKey[key]?.etag,
                    lastModified: page.lastModified
                        ?? destinationByKey[key]?.lastModified)
                try JSONEncoder().encode(metadata).write(
                    to: stagedMetadata, options: .atomic)
                try installPairLocked(
                    stagedArchive: stagedArchive,
                    stagedMetadata: stagedMetadata,
                    destinationArchive: archiveDestination,
                    destinationMetadata: metadataDestination,
                    expectedKey: key,
                    expectedArchiveBytes:
                        fileBytes(page.archiveURL))
                let placed = SavedPage(
                    archiveURL: archiveDestination,
                    metadataURL: metadataDestination,
                    pageURL: page.pageURL,
                    firstSavedAt: metadata.firstSavedAt
                        ?? page.firstSavedAt,
                    savedAt: page.savedAt,
                    etag: metadata.etag,
                    lastModified: metadata.lastModified)
                destinationByKey[key] = placed
                carried.append(placed)
            } catch {
                failed += 1
            }
        }
        if !carried.isEmpty,
           FileManager.default.fileExists(
               atPath: destinationDir.path) {
            recordOwnersLocked(
                in: destinationDir, registeredURL: newURL,
                adding: destination.siblingIDs)
        }
        if canSyncCatalog, !carried.isEmpty {
            syncCatalogLocked(
                context: destination, pages: carried)
        }
        if failed == 0, let sourceDir = source.storageDirectory,
           standardizedPath(sourceDir)
               != standardizedPath(destinationDir) {
            let otherOwners = source.siblingIDs.filter {
                $0 != itemID
            }
            if otherOwners.isEmpty {
                // Sole owner: the old copies go, so the
                // pages exist only under the new base
                // page and nothing is left as an orphan.
                for page in pagesInDirectoryLocked(sourceDir) {
                    _ = removeFileLocked(page.archiveURL)
                    _ = removeFileLocked(page.metadataURL)
                }
                // Incomplete pairs stay, owners record
                // included, for the cleanup confirmation:
                // only the complete pages carried over go.
                if let remaining = try? FileManager.default
                    .contentsOfDirectory(
                        atPath: sourceDir.path),
                   remaining.allSatisfy({
                       $0 == "shared-owners.json"
                   }) {
                    _ = removeFileLocked(
                        ownersURL(in: sourceDir))
                    try? FileManager.default.removeItem(
                        at: sourceDir)
                }
            } else if FileManager.default.fileExists(
                atPath: sourceDir.path) {
                writeOwnersLocked(
                    in: sourceDir, registeredURL: oldURL,
                    siteIDs: otherOwners)
            }
        }
        diagnostic(
            "移行 種別=基準付け替え 移動=\(carried.count)"
                + " 失敗=\(failed)"
                + " sibling=\(source.siblingIDs.count)"
                + "→\(destination.siblingIDs.count)")
        return failed == 0
    }

    // MARK: - Removal

    /// Removes only the named saved pages of a site (the
    /// read pages of a novel, for example), catalogue
    /// included.
    ///
    /// `scope` decides the shared judgement (see
    /// `RemovalScope`): the default deletes the pages
    /// themselves for every registration sharing them,
    /// which is right once the caller has decided no
    /// registration needs them any more (read-page
    /// deletion judged across the group, removing a
    /// just-saved login screen). `.detachRegistration`
    /// only cuts this registration loose from the named
    /// pages and keeps the body while another
    /// registration remains.
    @discardableResult
    static func removePages(
        itemID: UUID, registeredURL: URL?, pageURLs: [URL],
        scope: RemovalScope = .deleteForAllRegistrations,
        caller: String = "不明",
        expectedState: SavedPageState? = nil
    ) -> RemovalResult {
        lock.lock()
        defer { lock.unlock() }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        let otherSiblings = context.siblingIDs.filter {
            $0 != itemID
        }
        // Detaching the last registration leaves nobody
        // who needs the body, so it goes with the pages.
        let deletesBody = scope == .deleteForAllRegistrations
            || otherSiblings.isEmpty
        let catalogSiteIDs = deletesBody
            ? context.siblingIDs : [itemID]
        var result = RemovalResult()
        var allCatalogSucceeded = true
        for pageURL in pageURLs {
            let key = normalizedURLKey(pageURL)
            let base = fileName(forKey: key)
            let before = diagnosticStateLocked(
                context: context, key: key, base: base)
            if let expectedState {
                let current = savedPagesLocked(context).first {
                    normalizedURLKey($0.pageURL) == key
                }
                let unchanged = current.map {
                    $0.savedAt == expectedState.savedAt
                        && fileBytes($0.archiveURL)
                            == expectedState.byteCount
                        && $0.archiveURL.lastPathComponent
                            == expectedState.fileName
                } ?? false
                if !unchanged {
                    result.fileRemovalSucceeded = false
                    diagnostic(
                        "削除見送り 呼び出し元=\(caller)"
                            + " host=\(pageURL.host ?? "-") hash=\(shortHash(forKey: key))"
                            + " 理由=保存版が変わった 前[\(before.text)]"
                            + " sibling=\(context.siblingIDs.count)")
                    continue
                }
            }
            var directories: [URL] = []
            if deletesBody {
                if let storageDir = context.storageDirectory {
                    directories.append(storageDir)
                }
                if context.isShared {
                    directories += context.siblingIDs.compactMap {
                        siteDirectory(for: $0)
                    }
                }
            } else if let ownDir = siteDirectory(for: itemID) {
                // Only this registration's unmigrated copy;
                // the shared body stays for the others.
                directories.append(ownDir)
            }
            var seen: Set<String> = []
            for directory in directories {
                for page in pagesInDirectoryLocked(directory)
                where normalizedURLKey(page.pageURL) == key {
                    let identity = standardizedPath(page.archiveURL)
                    guard seen.insert(identity).inserted else { continue }
                    let archiveRemoval = removeFileLocked(page.archiveURL)
                    let metadataRemoval = removeFileLocked(page.metadataURL)
                    result.fileRemovalSucceeded =
                        result.fileRemovalSucceeded
                        && archiveRemoval.succeeded
                        && metadataRemoval.succeeded
                    if archiveRemoval.succeeded {
                        result.removedFileCount += 1
                        result.removedBytes += archiveRemoval.bytes
                    }
                    if metadataRemoval.succeeded {
                        result.removedFileCount += 1
                        result.removedBytes += metadataRemoval.bytes
                    }
                }
            }
            var catalogAttempted = false
            var catalogSucceeded = false
            if canSyncCatalog {
                catalogAttempted = true
                catalogSucceeded = true
                for siteID in catalogSiteIDs {
                    catalogSucceeded = CoreDatabase
                        .removeSavedPageCatalog(
                            siteID: siteID,
                            normalizedURLs: [key])
                        && catalogSucceeded
                }
            }
            result.catalogRemovalAttempted =
                result.catalogRemovalAttempted || catalogAttempted
            if catalogAttempted {
                allCatalogSucceeded = allCatalogSucceeded
                    && catalogSucceeded
            }
            result.catalogRemovalSucceeded =
                result.catalogRemovalAttempted
                && allCatalogSucceeded
            let after = diagnosticStateLocked(
                context: context, key: key, base: base)
            diagnostic(
                "削除 呼び出し元=\(caller) host=\(pageURL.host ?? "-")"
                    + " hash=\(shortHash(forKey: key)) 前[\(before.text)] 後[\(after.text)]"
                    + " ファイル削除=\(result.fileRemovalSucceeded)"
                    + " 目録削除=\(catalogAttempted)/\(catalogSucceeded)"
                    + " sibling=\(context.siblingIDs.count)"
                    + " 範囲=\(deletesBody ? "全登録" : "切り離し")")
        }
        return result
    }

    @discardableResult
    static func removePages(
        itemID: UUID, pageURLs: [URL], caller: String = "不明"
    ) -> RemovalResult {
        removePages(
            itemID: itemID, registeredURL: nil,
            pageURLs: pageURLs, caller: caller)
    }

    /// Removes a site's saved pages and their catalogue
    /// rows, judged by `scope` (see `RemovalScope`).
    ///
    /// The default detaches only this registration: when
    /// another registration of the same URL remains, the
    /// shared pages stay for it and only this
    /// registration's rows and per-site files go. That is
    /// the judgement for changing one registration's base
    /// page URL and for finalising one site's deletion.
    ///
    /// `.deleteForAllRegistrations` is the 「保存ページを
    /// 全部消す」 judgement: the shared body, every
    /// sharing registration's catalogue rows and
    /// per-site copies, and their saved-page pending
    /// entries all go in this one call. Callers must use
    /// this form once, not loop the detach form over the
    /// group: each detach call sees the other
    /// registrations still registered and keeps the body,
    /// so the loop left the shared body behind.
    @discardableResult
    static func remove(
        itemID: UUID, registeredURL: URL?,
        scope: RemovalScope = .detachRegistration,
        caller: String = "不明"
    ) -> RemovalResult {
        lock.lock()
        defer { lock.unlock() }
        bumpClearGenerationLocked()
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        let beforePages = savedPagesLocked(context).count
        let beforeCatalog = CoreDatabase
            .savedPageCatalog(siteID: itemID).count
        // Owners recorded beside the shared pages count
        // for a delete-for-all too: a registration that
        // is already gone from the database may still
        // hold catalogue rows and pending entries for
        // these pages, and deleting the body must not
        // leave them behind as orphans.
        var allOwnerIDs = context.siblingIDs
        if scope == .deleteForAllRegistrations,
           context.isShared,
           let sharedDir = context.storageDirectory {
            for rawID in readOwners(in: sharedDir)?.siteIDs ?? [] {
                if let ownerID = UUID(uuidString: rawID),
                   !allOwnerIDs.contains(ownerID) {
                    allOwnerIDs.append(ownerID)
                }
            }
        }
        var result = removeFilesOnlyLocked(
            context: context, scope: scope)
        if canSyncCatalog {
            result.catalogRemovalAttempted = true
            if scope == .deleteForAllRegistrations {
                var succeeded = true
                for siteID in allOwnerIDs {
                    succeeded = CoreDatabase
                        .removeSavedPageCatalog(siteID: siteID)
                        && succeeded
                }
                result.catalogRemovalSucceeded = succeeded
            } else {
                result.catalogRemovalSucceeded = CoreDatabase
                    .removeSavedPageCatalog(siteID: itemID)
            }
        }
        if scope == .deleteForAllRegistrations {
            SavedPagePendingStore.removeForSites(
                Set(allOwnerIDs))
        }
        let afterPages = savedPagesLocked(context).count
        let afterCatalog = CoreDatabase
            .savedPageCatalog(siteID: itemID).count
        diagnostic(
            "削除 呼び出し元=\(caller)"
                + " host=\(registeredURL?.host ?? "-")"
                + " hash=\(context.normalizedRegisteredKey.map(shortHash(forKey:)) ?? "-")"
                + " 前[完全=\(beforePages) 目録=\(beforeCatalog)]"
                + " 後[完全=\(afterPages) 目録=\(afterCatalog)]"
                + " ファイル削除=\(result.fileRemovalSucceeded)/\(result.removedFileCount)/\(result.removedBytes)"
                + " 目録削除=\(result.catalogRemovalAttempted)/\(result.catalogRemovalSucceeded)"
                + " sibling=\(context.siblingIDs.count)"
                + " 範囲=\(scope == .deleteForAllRegistrations ? "全登録" : "切り離し")")
        return result
    }

    @discardableResult
    static func remove(
        itemID: UUID, caller: String = "不明"
    ) -> RemovalResult {
        remove(itemID: itemID, registeredURL: nil, caller: caller)
    }

    /// Removes only the files of one site whose deletion
    /// has been finalised. Used when the database layer
    /// has already removed the site and its catalogue
    /// rows together, so the catalogue must not be
    /// touched again here. This is a detach judgement:
    /// shared pages stay while another owner registration
    /// still exists, and only go when none remains. The
    /// site's saved-page pending entries are cancelled,
    /// as at every deletion finalisation. Archiving a
    /// site never comes through here and deletes nothing.
    @discardableResult
    static func removeFilesOnly(itemID: UUID) -> RemovalResult {
        lock.lock()
        defer { lock.unlock() }
        bumpClearGenerationLocked()
        var result = RemovalResult()
        func removeTree(_ url: URL?) {
            guard let url,
                  FileManager.default.fileExists(atPath: url.path)
            else { return }
            let bytes = fileBytes(url)
            do {
                try FileManager.default.removeItem(at: url)
                if FileManager.default.fileExists(
                    atPath: url.path) {
                    result.fileRemovalSucceeded = false
                } else {
                    result.removedFileCount += 1
                    result.removedBytes += bytes
                }
            } catch {
                result.fileRemovalSucceeded = false
            }
        }
        removeTree(siteDirectory(for: itemID))
        removeTree(legacyArchiveURL(for: itemID))
        removeTree(legacyMetadataURL(for: itemID))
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
                removeTree(sharedDir)
            }
        }
        SavedPagePendingStore.removeForSites([itemID])
        return result
    }

    /// Caller must hold the lock.
    @discardableResult
    private static func removeFilesOnlyLocked(
        context: Context, scope: RemovalScope
    ) -> RemovalResult {
        var result = RemovalResult()
        func removeTree(_ url: URL?) {
            guard let url,
                  FileManager.default.fileExists(atPath: url.path)
            else { return }
            var bytes: Int64 = 0
            var count = 0
            if let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: [
                    .isRegularFileKey, .fileSizeKey]) {
                for case let file as URL in enumerator {
                    let values = try? file.resourceValues(
                        forKeys: [.isRegularFileKey, .fileSizeKey])
                    if values?.isRegularFile == true {
                        count += 1
                        bytes += Int64(values?.fileSize ?? 0)
                    }
                }
            }
            if count == 0 {
                count = 1
                bytes = fileBytes(url)
            }
            do {
                try FileManager.default.removeItem(at: url)
                if FileManager.default.fileExists(
                    atPath: url.path) {
                    result.fileRemovalSucceeded = false
                } else {
                    result.removedFileCount += count
                    result.removedBytes += bytes
                }
            } catch {
                result.fileRemovalSucceeded = false
            }
        }
        if scope == .deleteForAllRegistrations {
            // Every sharing registration's unmigrated copy
            // goes too; leaving one would migrate the
            // pages back into the shared directory.
            for siteID in context.siblingIDs {
                removeTree(siteDirectory(for: siteID))
                removeTree(legacyArchiveURL(for: siteID))
                removeTree(legacyMetadataURL(for: siteID))
            }
            if context.isShared {
                removeTree(context.storageDirectory)
            }
            return result
        }
        removeTree(siteDirectory(for: context.itemID))
        removeTree(legacyArchiveURL(for: context.itemID))
        removeTree(legacyMetadataURL(for: context.itemID))
        guard context.isShared,
              let sharedDir = context.storageDirectory
        else { return result }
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
            removeTree(sharedDir)
        }
        return result
    }

    /// A shared saved-page directory that no current
    /// registration references any more: every recorded
    /// owner is gone and no current registration's base
    /// page URL points at it. Left behind by a deletion
    /// that could not finish, or by the older removal
    /// that kept the shared body; the cleanup screen
    /// lists these so the user can delete them. A
    /// directory a current registration still references
    /// is never listed here, however disconnected or
    /// before-the-base its pages are.
    struct OrphanedSharedDirectory: Equatable {
        var directory: URL
        /// Registered URL from the owners record, when
        /// the record could be read.
        var registeredURL: URL?
        /// Owner registrations recorded beside the pages;
        /// none of them exists any more.
        var ownerSiteIDs: [UUID]
    }

    /// Shared directories with no referencing
    /// registration. `referencedRegisteredURLKeys` are
    /// the normalised base page URL keys of every current
    /// registration (archived and deletion-pending
    /// included); a directory whose name is the hash of
    /// one of those keys belongs to that registration
    /// even when its owners record is missing or stale,
    /// so it is kept out.
    static func orphanedSharedDirectories(
        referencedSiteIDs: Set<UUID>,
        referencedRegisteredURLKeys: Set<String>
    ) -> [OrphanedSharedDirectory] {
        lock.lock()
        defer { lock.unlock() }
        let referencedDirNames = Set(
            referencedRegisteredURLKeys.map {
                fileName(forKey: $0)
            })
        return sharedDirectoriesLocked().compactMap {
            sharedDir, owners in
            if referencedDirNames.contains(
                sharedDir.lastPathComponent) {
                return nil
            }
            let ownerIDs = (owners?.siteIDs ?? [])
                .compactMap { UUID(uuidString: $0) }
            if ownerIDs.contains(where: {
                referencedSiteIDs.contains($0)
            }) {
                return nil
            }
            let registeredURL = owners.flatMap {
                URL(string: $0.registeredURL)
            }
            if let registeredURL,
               referencedRegisteredURLKeys.contains(
                   normalizedRegisteredURLKey(registeredURL)) {
                return nil
            }
            return OrphanedSharedDirectory(
                directory: sharedDir,
                registeredURL: registeredURL,
                ownerSiteIDs: ownerIDs)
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
        var ownersOnly = false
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
            let names = (try? FileManager.default
                .contentsOfDirectory(atPath: sharedDir.path)) ?? []
            groups.append(InventoryGroup(
                registeredURL: owners.flatMap {
                    URL(string: $0.registeredURL)
                },
                siteIDs: (owners?.siteIDs ?? [])
                    .compactMap { UUID(uuidString: $0) },
                pages: inventoryPages(sharedDir),
                bytes: bytes, fileCount: count,
                ownersOnly: names == ["shared-owners.json"]))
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

    @discardableResult
    static func removeAll(
        caller: String = "不明"
    ) -> RemovalResult {
        removeAll(except: [], caller: caller)
    }

    /// Removes every saved page except the named sites' pages
    /// (the settings clear keeps 「消さない」 sites).
    /// Saved-page pending entries are cancelled for every
    /// site whose pages go (all of them when nothing is
    /// kept), so a cleared page is not fetched back; kept
    /// sites and registrations sharing their pages keep
    /// their pending entries.
    /// Orphaned pages of sites that no longer exist are
    /// removed too. A shared directory is kept when any
    /// registration of its URL is kept; when the kept
    /// sites' URLs cannot all be resolved, shared pages are
    /// kept rather than risk deleting a 「消さない」
    /// site's pages. Saves that began before the clear are
    /// discarded by generation, kept sites included: the
    /// page is saved again on its next open.
    @discardableResult
    static func removeAll(
        except keptItemIDs: Set<UUID>,
        caller: String = "不明"
    ) -> RemovalResult {
        lock.lock()
        defer { lock.unlock() }
        bumpClearGenerationLocked()
        var result = RemovalResult()
        let beforeBytes = totalBytes()
        let beforeCatalog = CoreDatabase.savedPageCatalog().count
        guard let directory = Self.directory else {
            result.fileRemovalSucceeded = false
            return result
        }
        let fileManager = FileManager.default
        if keptItemIDs.isEmpty {
            do {
                if fileManager.fileExists(atPath: directory.path) {
                    try fileManager.removeItem(at: directory)
                }
                result.removedBytes = beforeBytes
            } catch {
                result.fileRemovalSucceeded = false
            }
            if canSyncCatalog {
                result.catalogRemovalAttempted = true
                result.catalogRemovalSucceeded = CoreDatabase
                    .removeSavedPageCatalog(except: [])
            }
            SavedPagePendingStore.cancelAll()
            diagnostic(
                "削除 呼び出し元=\(caller) 対象=全部"
                    + " 前[容量=\(beforeBytes) 目録=\(beforeCatalog)]"
                    + " 後[容量=\(totalBytes()) 目録=\(CoreDatabase.savedPageCatalog().count)]"
                    + " ファイル削除=\(result.fileRemovalSucceeded)"
                    + " 目録削除=\(result.catalogRemovalAttempted)/\(result.catalogRemovalSucceeded)")
            return result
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
        var removalFailed = false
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
                do {
                    try fileManager.removeItem(at: file)
                    if fileManager.fileExists(atPath: file.path) {
                        removalFailed = true
                    }
                } catch {
                    removalFailed = true
                }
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
                do {
                    try fileManager.removeItem(at: sharedDir)
                    if fileManager.fileExists(
                        atPath: sharedDir.path) {
                        removalFailed = true
                    }
                } catch {
                    removalFailed = true
                }
            }
        }
        // Only sync the catalogue when the files were actually
        // dealt with; a listing failure must not drop catalogue
        // rows for files that are still there.
        result.fileRemovalSucceeded = removedFiles
            && !removalFailed
        result.removedBytes = max(0, beforeBytes - totalBytes())
        if removedFiles, canSyncCatalog {
            result.catalogRemovalAttempted = true
            result.catalogRemovalSucceeded = CoreDatabase
                .removeSavedPageCatalog(except: keptCatalogIDs)
        }
        if removedFiles {
            SavedPagePendingStore.cancelExcept(
                siteIDs: keptCatalogIDs)
        }
        diagnostic(
            "削除 呼び出し元=\(caller) 対象=全部"
                + " 前[容量=\(beforeBytes) 目録=\(beforeCatalog)]"
                + " 後[容量=\(totalBytes()) 目録=\(CoreDatabase.savedPageCatalog().count)]"
                + " ファイル削除=\(result.fileRemovalSucceeded)"
                + " 目録削除=\(result.catalogRemovalAttempted)/\(result.catalogRemovalSucceeded)"
                + " 残す=\(keptItemIDs.count)")
        return result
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
        // Counted once here, so site checks, novel checks,
        // prefetch validation and the background check all
        // light the indicator through this one entrance.
        try await NetworkActivityCenter.shared.withActivity {
            try await performData(for: request)
        }
    }

    private static func performData(
        for request: URLRequest
    ) async throws -> (Data, URLResponse) {
        guard let url = request.url,
              url.scheme == "http" || url.scheme == "https" else {
            return try await URLSession.shared.data(for: request)
        }

        let diagnostic = BackgroundDiagnosticRun.current
        let cookieStore = WKWebsiteDataStore.default().httpCookieStore
        diagnostic?.stageStart("Cookie取得")
        let browserCookies: [HTTPCookie] =
            await withCheckedContinuation { continuation in
                cookieStore.getAllCookies {
                    continuation.resume(returning: $0)
                }
            }
        diagnostic?.stageEnd(
            "Cookie取得",
            counts: "件数=\(browserCookies.count)")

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
        diagnostic?.stageStart("通信")
        do {
            let result = try await session.data(for: request)
            diagnostic?.stageEnd("通信")
            session.finishTasksAndInvalidate()
            diagnostic?.stageStart("Cookie書き戻し")
            await applyResponseCookies(
                capture.cookies
                    + cookies(from: result.1),
                to: cookieStore)
            diagnostic?.stageEnd("Cookie書き戻し")
            return result
        } catch {
            diagnostic?.fail(
                stage: "通信",
                reason: BackgroundDiagnostic
                    .reasonCode(for: error))
            session.finishTasksAndInvalidate()
            diagnostic?.stageStart("Cookie書き戻し")
            await applyResponseCookies(
                capture.cookies, to: cookieStore)
            diagnostic?.stageEnd("Cookie書き戻し")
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
                     origin: PageArchiveStore.SaveOrigin = .manual,
                     acceptResult: () -> Bool = { true }) async -> Bool {
        guard shouldSave(finalURL: pageURL, html: nil) else { return false }
        if let statusCode, statusCode >= 400 { return false }
        let token = token ?? PageArchiveStore.saveToken()
        let diagnostic = BackgroundDiagnosticRun.current
        diagnostic?.stageStart("Webアーカイブ作成")
        let data: Data? = await withCheckedContinuation { continuation in
            webView.createWebArchiveData { result in
                continuation.resume(returning: try? result.get())
            }
        }
        if let data {
            diagnostic?.stageEnd(
                "Webアーカイブ作成",
                counts: "バイト=\(data.count)")
        } else {
            diagnostic?.fail(
                stage: "Webアーカイブ作成",
                reason: "作成失敗")
        }
        guard let data, webView.url == pageURL, acceptResult() else {
            PageDiagnostic.record(
                "保存失敗 入口=\(origin.rawValue)"
                    + " host=\(pageURL.host ?? "-") 理由=アーカイブ作成")
            return false
        }
        return PageArchiveStore.save(
            itemID: itemID, registeredURL: registeredURL,
            pageURL: pageURL, data: data,
            etag: etag, lastModified: lastModified,
            token: token, origin: origin)
    }

    @discardableResult
    static func save(webView: WKWebView, itemID: UUID,
                     pageURL: URL, statusCode: Int?,
                     origin: PageArchiveStore.SaveOrigin = .manual,
                     acceptResult: () -> Bool = { true }) async -> Bool {
        await save(
            webView: webView, itemID: itemID,
            registeredURL: nil, pageURL: pageURL,
            statusCode: statusCode, origin: origin,
            acceptResult: acceptResult)
    }

    struct LoadedPage {
        var saveSucceeded = true
        var savedState: PageArchiveStore.SavedPageState?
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
                     origin: PageArchiveStore.SaveOrigin = .autoUpdate,
                     acceptResult: @escaping () -> Bool = { true })
        async -> LoadedPage? {
        let loader = PageLoader(
            itemID: itemID, registeredURL: registeredURL,
            origin: origin)
        return await loader.load(url: url, timeout: timeout,
                                 save: save, acceptResult: acceptResult)
    }

    static func load(itemID: UUID, url: URL, timeout: TimeInterval,
                     save: Bool,
                     origin: PageArchiveStore.SaveOrigin = .autoUpdate,
                     acceptResult: @escaping () -> Bool = { true })
        async -> LoadedPage? {
        await load(
            itemID: itemID, registeredURL: nil, url: url,
            timeout: timeout, save: save, origin: origin,
            acceptResult: acceptResult)
    }
}

/// One off-screen load. Kept alive by the awaiting call; the
/// web view is discarded with it.
@MainActor
private final class PageLoader: NSObject, WKNavigationDelegate {
    private let itemID: UUID
    private let registeredURL: URL?
    private let origin: PageArchiveStore.SaveOrigin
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
    /// Counts this off-screen load as communicating until
    /// the page itself has loaded; the local save after
    /// that is not communication.
    private var networkToken: NetworkActivityToken?
    private var save = true
    private var acceptResult: () -> Bool = { true }
    /// Captured at creation: a background run in flight
    /// records this load's inner waits; a screen load
    /// captures nil and records nothing.
    private let diagnostic = BackgroundDiagnosticRun.current

    init(itemID: UUID, registeredURL: URL?,
         origin: PageArchiveStore.SaveOrigin) {
        self.itemID = itemID
        self.registeredURL = registeredURL
        self.origin = origin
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
        networkToken = NetworkActivityToken()
        diagnostic?.stageStart("画面外ページ読み込み")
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
        if page != nil {
            diagnostic?.stageEnd("画面外ページ読み込み")
        } else {
            diagnostic?.fail(
                stage: "画面外ページ読み込み",
                reason: "失敗または時間切れ")
        }
        networkToken?.invalidate()
        networkToken = nil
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
        // The page has loaded; extracting and saving it
        // from here is local work, not communication.
        networkToken?.invalidate()
        networkToken = nil
        guard let finalURL = webView.url else {
            finish(nil)
            return
        }
        if let statusCode, statusCode >= 400 {
            finish(nil)
            return
        }
        let status = statusCode
        diagnostic?.stageStart("JavaScript評価")
        webView.evaluateJavaScript(
            "document.documentElement ? document.documentElement.outerHTML : ''"
        ) { [weak self] result, _ in
            Task { @MainActor [weak self] in
                guard let self, !self.finished else { return }
                self.diagnostic?.stageEnd("JavaScript評価")
                let html = result as? String ?? ""
                guard PageSaver.shouldSave(finalURL: finalURL, html: html),
                      self.acceptResult() else {
                    self.finish(nil)
                    return
                }
                var saveSucceeded = true
                var savedState: PageArchiveStore.SavedPageState?
                if self.save {
                    saveSucceeded = await BackgroundDiagnosticRun
                        .$current.withValue(self.diagnostic) {
                            await PageSaver.save(
                        webView: webView, itemID: self.itemID,
                        registeredURL: self.registeredURL,
                        pageURL: finalURL, statusCode: status,
                        etag: self.etag,
                        lastModified: self.lastModified,
                        token: self.saveToken, origin: self.origin,
                                acceptResult: { [weak self] in
                                    guard let self,
                                          !self.finished else {
                                        return false
                                    }
                                    return self.acceptResult()
                                })
                        }
                }
                if self.save, saveSucceeded {
                    savedState = PageArchiveStore.savedPageState(
                        itemID: self.itemID,
                        registeredURL: self.registeredURL,
                        pageURL: finalURL)
                    saveSucceeded = savedState?.isComplete == true
                }
                self.finish(PageSaver.LoadedPage(
                    saveSucceeded: saveSucceeded,
                    savedState: savedState,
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
