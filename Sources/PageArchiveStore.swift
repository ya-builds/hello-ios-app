import CryptoKit
import Foundation

/// Saves loaded pages as web archives in the app's own storage, one
/// archive per page (episode). A novel has many pages; an ordinary
/// site simply has one. Pages therefore never overwrite each other:
/// the TOP and an episode, or two episodes, are separate saved
/// pages, and a novel's total episode count is the number of saved
/// episode pages.
///
/// Layout, page unit throughout: a site folder holds
/// one folder per page, named by the order it was
/// first saved in that site folder (`1`, `2`, `3`, ...;
/// not an episode number), the contents page being a
/// page folder of exactly the same shape, and each page
/// folder holds a saved-data folder (the page data
/// as saved), a text-data folder (the extracted text,
/// its `img1`, `img2`, ... image files and the
/// conversion table), and the metadata file directly
/// under the page folder (saved dates, ETag /
/// Last-Modified, recorded title, previous/next URLs
/// and the previous/next page folder names, so the
/// chain is held page by page and no site-wide list
/// file exists; inserting or deleting a page
/// rewrites its neighbours' metadata with it).
/// Deleting a page, deleting only its saved data, and
/// re-extracting from its saved data are therefore
/// each one folder's work. Nothing is shared across
/// pages. A page folder number is never reused: the
/// last number used in a site folder is recorded in
/// a small file directly under that folder, which
/// stays when every page is deleted, so numbering
/// only ever moves forward. Data saved in the older
/// flat layout, and page folders saved in a
/// development form (a hash name instead of a
/// save-order number) while this layout was being
/// built, are not converted and are not read as
/// pages; they are left exactly as they are for
/// the user to discard by hand. Nothing here
/// deletes them on its own.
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
        /// The page's own URL: its identity, the value
        /// matching and the catalogue key are made from.
        var url: String
        /// The address this page was fetched from on
        /// the http site, kept page by page so the
        /// page can be fetched again (HTML再取得) even
        /// after its page data was deleted and only
        /// the extracted text remains. Every current
        /// save path fetches the page at its own URL,
        /// so today this always holds the same address
        /// as `url`; the two are kept apart because
        /// `url` is the page's identity while this is
        /// where it came from, and a fetch that lands
        /// on a different address than the page's
        /// identity would record that address here
        /// without moving the identity. Absent in
        /// metadata written before this field existed;
        /// `url` is then the fetched-from address too.
        var sourceURL: String? = nil
        var savedAt: Date
        /// When this page was first saved. Saved-page order (and so
        /// episode numbers) follows this, not the latest refresh.
        var firstSavedAt: Date?
        var etag: String?
        var lastModified: String?
        /// Novel body-text record summary, recorded at
        /// save time beside the extracted text file
        /// (`<base>.noveltext`): the episode title and
        /// previous/next page URLs, so the chain can be
        /// followed without parsing the page again.
        /// Absent in pages saved before extraction, and
        /// in ordinary sites' pages.
        var novelTitle: String? = nil
        /// Chapter heading shown on this page, beside
        /// the episode title above. Absent in pages
        /// saved before chapter headings existed.
        var novelChapterHeading: String? = nil
        var novelPreviousURL: String? = nil
        var novelNextURL: String? = nil
        /// Folder names of the previous / next page in
        /// the same site folder, beside the URLs above:
        /// the chain as folder names, held in each
        /// page's own metadata. Nil when that neighbour
        /// is not held (or not known yet); saving the
        /// neighbour fills both sides in.
        var previousPageFolder: String? = nil
        var nextPageFolder: String? = nil
        /// Size and hash of the saved page's HTML
        /// (the archive's main resource) and of the
        /// extracted novel text record, calculated
        /// when each was saved. The unified novel
        /// update compares a freshly fetched page
        /// against these records instead of reading
        /// and hashing the previous files again.
        /// Absent in metadata written before the
        /// records existed; the first unified check
        /// then calculates and stores them once.
        var htmlByteCount: Int64? = nil
        var htmlHash: String? = nil
        var novelTextByteCount: Int64? = nil
        var novelTextHash: String? = nil
        /// The registered domain whose shared
        /// parts this page's script and CSS were
        /// saved into, when the page was lightened
        /// at save time. Nil for a page saved
        /// whole: an ordinary site, a page saved
        /// before lightening existed, or a save
        /// whose lightening failed and fell back
        /// to saving whole. Reading puts the
        /// domain's shared parts back.
        var sharedPartsDomain: String? = nil
    }

    /// Size and hash of one compared content: the
    /// page HTML, or the whole extracted novel text
    /// record (body, episode title, chapter heading
    /// and image links). The size is compared first;
    /// the hash is only needed when sizes match.
    struct ContentFingerprint: Codable, Equatable {
        var byteCount: Int64
        var hash: String
    }

    static func contentFingerprint(
        of data: Data
    ) -> ContentFingerprint {
        let digest = SHA256.hash(data: data)
        return ContentFingerprint(
            byteCount: Int64(data.count),
            hash: digest.map {
                String(format: "%02x", $0)
            }.joined())
    }

    /// The HTML fingerprint of a web archive: its
    /// main-resource HTML, the same bytes a saved
    /// page's HTML is read back as. The archive
    /// container itself is never compared, because
    /// saving the same page again can change it.
    /// Counted here, in the one composite, so the
    /// save side's HTML extraction and fingerprint
    /// calculation stand in the diagnostic counters
    /// beside the fetch side's: a caller of this
    /// entrance must not count either again. (The
    /// plain `mainResourceHTML` and
    /// `contentFingerprint` entrances stay
    /// uncounted; their callers count, as the
    /// fetch side already does.)
    static func htmlFingerprint(
        archiveData: Data
    ) -> ContentFingerprint? {
        NovelPerformanceCounters
            .recordHTMLExtraction()
        guard let html = mainResourceHTML(
            from: archiveData)
        else { return nil }
        NovelPerformanceCounters
            .recordFingerprintCalculation()
        return contentFingerprint(
            of: Data(html.utf8))
    }

    /// The fingerprint of an extracted novel text
    /// record as a whole. Only the parts that change
    /// without the novel changing are normalised
    /// away: the extraction date, the kept-image
    /// file names and image bytes/MIME type (the
    /// image links themselves stay), and the exact
    /// spelling of the page/previous/next URLs.
    static func novelTextFingerprint(
        _ record: NovelExtractedPage
    ) -> ContentFingerprint? {
        var canonical = record
        canonical.extractedAt =
            Date(timeIntervalSince1970: 0)
        func normalised(_ string: String?) -> String? {
            guard let string,
                  let url = URL(string: string)
            else { return string }
            return normalizedURLKey(url)
        }
        canonical.pageURLString =
            normalised(canonical.pageURLString)
            ?? canonical.pageURLString
        canonical.previousURLString =
            normalised(canonical.previousURLString)
        canonical.nextURLString =
            normalised(canonical.nextURLString)
        for index in canonical.blocks.indices {
            canonical.blocks[index].imageDataBase64 = nil
            canonical.blocks[index].imageMIMEType = nil
            canonical.blocks[index].imageFileName = nil
            canonical.blocks[index].imageURLString =
                normalised(
                    canonical.blocks[index]
                        .imageURLString)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(canonical)
        else { return nil }
        return contentFingerprint(of: data)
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

        /// Whether a page this entrance actually
        /// saved (a first save, or an overwrite
        /// whose content changed) stamps the
        /// site's last-checked date. The update
        /// entrances do, so stopping, timing out
        /// or failing part-way still reflects the
        /// pages already saved. A page opened by
        /// hand, a leaving re-save, a restore
        /// and an unknown entrance do not: they
        /// are not the update the date records,
        /// and the manual open already stamps
        /// through its own check result.
        var stampsLastCheckedOnSave: Bool {
            switch self {
            case .autoUpdate, .prefetch, .pending:
                return true
            case .manual, .leave, .restore,
                 .unknown:
                return false
            }
        }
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
        /// The page data itself is held. False for a
        /// novel page whose data was discarded after
        /// body-text extraction; the extracted text
        /// still makes it a complete saved page.
        var hasArchive = false
        var hasNovelText = false
    }

    /// Previous/next/title recorded for one saved
    /// novel page at save time.
    struct RecordedNovelLinks: Equatable {
        var pageURL: URL
        var title: String?
        var chapterHeading: String? = nil
        var previousURL: URL?
        var nextURL: URL?
        var hasNovelText: Bool
    }

    private struct DiagnosticState {
        var archiveExists = false
        var archiveBytes: Int64 = 0
        var metadataExists = false
        var metadataBytes: Int64 = 0
        var novelTextExists = false
        var novelTextBytes: Int64 = 0
        var completeCount = 0
        var catalogCount = 0
        var catalogBytes: Int64 = 0
        var ownersExists = false

        var text: String {
            "本文=\(archiveExists ? String(archiveBytes) : "なし")"
                + " 記録=\(metadataExists ? String(metadataBytes) : "なし")"
                + " 本文テキスト=\(novelTextExists ? String(novelTextBytes) : "なし")"
                + " 完全=\(completeCount) 目録=\(catalogCount)/\(catalogBytes)"
                + " owners=\(ownersExists)"
        }
    }

    /// Bumped by every saved-page removal entrance (all-pages
    /// clear, single-site clear, page-by-page removal and
    /// saved-data-only removal). A save that began before the
    /// removal carries the old generation in its token and is
    /// discarded when it tries to write, so a page that was
    /// still loading while the user cleared saved pages does
    /// not reappear afterwards. The generation is kept in the
    /// App Group defaults, like the extraction queue and the
    /// domain gate, so a clear in the foreground also
    /// discards a save still in flight in a background
    /// process (and the other way round); without the App
    /// Group it falls back to the standard defaults, exactly
    /// as those two do.
    private static let clearGenerationKey =
        "pocketLink.savedPageClearGeneration.v1"

    private static var clearGenerationDefaults: UserDefaults {
        PhoneWidgetAppGroup.defaults ?? .standard
    }

    private static var clearGeneration: Int {
        clearGenerationDefaults.integer(
            forKey: clearGenerationKey)
    }

    /// One saved-pages change, as announced to
    /// `savedPagesChangedHandler`.
    struct SavedPagesChange {
        /// Sites whose pages changed, or nil
        /// when every site may have changed
        /// (all-pages clear, replace restore).
        var siteIDs: Set<UUID>?
        /// Sites for which this change first
        /// saved a page that was not held
        /// before (a fetched page increasing
        /// the saved pages, as opposed to an
        /// overwrite, deletion, transfer or
        /// restore).
        var increasedSiteIDs: Set<UUID> = []
        /// Sites whose last-checked date this
        /// change stamps: an update entrance
        /// saved a page whose content is new
        /// or changed, so the save itself is
        /// reflected even when the update then
        /// stops, times out or fails. Empty
        /// for every other change.
        var checkedSiteIDs: Set<UUID> = []
        /// When that page was saved; the date
        /// the last-checked stamp moves to.
        var checkedAt: Date? = nil
    }

    /// Called after saved pages change through any
    /// entrance here (save, deletion, extraction,
    /// transfer, restore placement). This is the
    /// one signal the novel episode numbers are
    /// refreshed from, so an entrance that forgets
    /// to announce itself cannot leave the list
    /// numbers stale: every mutation below goes
    /// through here. The handler is called with
    /// the lock still held on some paths, so it
    /// must not read saved pages synchronously;
    /// NovelStore hops to the main actor and
    /// counts from the database catalogue there.
    static var savedPagesChangedHandler:
        ((SavedPagesChange) -> Void)?

    private static func notifySavedPagesChanged(
        _ siteIDs: Set<UUID>?,
        increasedSiteIDs: Set<UUID> = [],
        checkedSiteIDs: Set<UUID> = [],
        checkedAt: Date? = nil
    ) {
        savedPagesChangedHandler?(
            SavedPagesChange(
                siteIDs: siteIDs,
                increasedSiteIDs: increasedSiteIDs,
                checkedSiteIDs: checkedSiteIDs,
                checkedAt: checkedAt))
    }

    /// Proof of when a save began, for the clear race above.
    /// Capture it when the operation begins, before any
    /// asynchronous work (waiting for a slot, loading,
    /// archive creation, queueing extraction), and carry
    /// that same token through every step that may write;
    /// a step that captures a fresh token instead would
    /// resurrect a page cleared while the operation ran.
    struct SaveToken: Equatable {
        fileprivate var generation: Int
    }

    static func saveToken() -> SaveToken {
        lock.lock()
        defer { lock.unlock() }
        return SaveToken(generation: clearGeneration)
    }

    /// The token for a generation captured earlier and
    /// carried as a plain value (the extraction queue's
    /// persisted job), so the queued half of an operation
    /// judges against the generation the operation began
    /// in, never a fresh one.
    static func saveToken(
        capturedGeneration: Int
    ) -> SaveToken {
        SaveToken(generation: capturedGeneration)
    }

    /// The generation a token carries, for carrying it as
    /// a plain value in a persisted job.
    static func capturedGeneration(
        of token: SaveToken
    ) -> Int {
        token.generation
    }

    /// Whether no saved-page removal has happened since
    /// the token was captured.
    static func isCurrent(_ token: SaveToken) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return token.generation == clearGeneration
    }

    /// Caller must hold the lock.
    private static func bumpClearGenerationLocked() {
        clearGenerationDefaults.set(
            clearGeneration + 1,
            forKey: clearGenerationKey)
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

    /// Whether page diagnostics are recorded at
    /// all. Every diagnostic state below is
    /// calculated only while this is on: with
    /// recording off, a save or deletion pays
    /// nothing for a log line nobody will see.
    private static var diagnosticEnabled: Bool {
        DiagnosticRecordingStore.isEnabled
    }

    private static func diagnostic(
        _ line: @autoclosure () -> String
    ) {
        guard diagnosticEnabled else { return }
        PageDiagnostic.record(line())
    }

    // MARK: Page-data breakdown measurement
    //
    // Temporary diagnostic for the page-data size
    // investigation: while its switch (診断画面の
    // 「ページデータの内訳を測る」, off at first) is
    // on, the first successfully saved page of each
    // host is measured at save time and the
    // breakdown is left as one diagnostic line, so
    // the line stays even after the page data
    // itself is discarded after text extraction.
    // While the overall 「診断を記録する」 switch
    // is off nothing is measured and the
    // first-per-host place is not used up.
    // Switching the measurement switch off or on
    // clears the measured hosts, so switching it
    // on again measures the first saved page of
    // each host afresh. The memory is not saved:
    // relaunching the app with the switch left on
    // also measures the first saved page of each
    // host again. Nothing about fetching or
    // saving changes; only this line is added.
    private static var pageDataBreakdownMeasuredHosts:
        Set<String> = []

    static func resetPageDataBreakdownMeasurement() {
        lock.lock()
        defer { lock.unlock() }
        pageDataBreakdownMeasuredHosts = []
    }

    /// Caller must hold the lock (the save entrance
    /// does). `data` is the page data as saved,
    /// measured before any discarding of the file
    /// can matter: the bytes are already here.
    private static func recordPageDataBreakdownIfNeededLocked(
        origin: SaveOrigin, host: String, data: Data
    ) {
        guard diagnosticEnabled,
              AppSettings.bool(
                  .pageDataBreakdownDiagnosticEnabled),
              !pageDataBreakdownMeasuredHosts
                  .contains(host)
        else { return }
        // The place is used up even when the data
        // cannot be read as an archive: retrying
        // the parse on every save of this host is
        // the load this measurement must not add.
        pageDataBreakdownMeasuredHosts.insert(host)
        diagnostic(pageDataBreakdownLine(
            origin: origin, host: host, data: data))
    }

    private enum PageDataPartKind: CaseIterable {
        case html, script, css, image, font, other

        var label: String {
            switch self {
            case .html: return "HTML"
            case .script: return "スクリプト"
            case .css: return "CSS"
            case .image: return "画像"
            case .font: return "フォント"
            case .other: return "その他"
            }
        }
    }

    /// Part kind from its MIME type, with the file
    /// extension as the fallback for a part whose
    /// MIME type is missing or says nothing
    /// (application/octet-stream and the like).
    private static func pageDataPartKind(
        mimeType: String?, urlString: String?
    ) -> PageDataPartKind {
        let mime = (mimeType ?? "")
            .split(separator: ";").first
            .map(String.init)?
            .trimmingCharacters(in: .whitespaces)
            .lowercased() ?? ""
        switch mime {
        case "text/html", "application/xhtml+xml":
            return .html
        case "text/css":
            return .css
        default:
            break
        }
        if mime.contains("javascript")
            || mime.contains("ecmascript") {
            return .script
        }
        if mime.hasPrefix("image/") {
            return .image
        }
        if mime.hasPrefix("font/")
            || mime.contains("font")
            || mime == "application/vnd.ms-fontobject" {
            return .font
        }
        let pathExtension = urlString
            .flatMap { URL(string: $0)?.pathExtension }
            .map { $0.lowercased() } ?? ""
        switch pathExtension {
        case "html", "htm", "xhtml":
            return .html
        case "js", "mjs":
            return .script
        case "css":
            return .css
        case "png", "jpg", "jpeg", "gif", "webp",
             "svg", "avif", "ico", "bmp":
            return .image
        case "woff", "woff2", "ttf", "otf", "eot":
            return .font
        default:
            return .other
        }
    }

    /// Host and file name of one part for the
    /// largest-parts list: never the whole URL, so
    /// no episode address or query string is left
    /// in the diagnostic. A part that is not an
    /// http(s) address (a data: part above all,
    /// whose address is the content itself) is
    /// named by its scheme alone.
    private static func pageDataPartPlace(
        urlString: String?
    ) -> String {
        guard let urlString,
              let url = URL(string: urlString)
        else { return "-" }
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme == "http" || scheme == "https"
        else {
            return scheme.isEmpty ? "-" : scheme + ":"
        }
        let host = url.host ?? "-"
        let fileName = url.lastPathComponent
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: ",", with: "_")
            .replacingOccurrences(of: "[", with: "_")
            .replacingOccurrences(of: "]", with: "_")
        return fileName.isEmpty
            ? host : host + "/" + fileName
    }

    private static func pageDataBreakdownLine(
        origin: SaveOrigin, host: String, data: Data
    ) -> String {
        let head = "ページデータ内訳"
            + " 入口=\(origin.rawValue) host=\(host)"
            + " 合計=\(data.count)"
        guard let resources = archiveResources(
            from: data, includeMainResources: true,
            maxFrameDepth: Int.max)
        else {
            return head + " 部品=不明 理由=解析失敗"
        }
        var counts: [PageDataPartKind: Int] = [:]
        var bytes: [PageDataPartKind: Int] = [:]
        var parts: [(kind: PageDataPartKind,
                     byteCount: Int, place: String)] = []
        for resource in resources {
            let kind = pageDataPartKind(
                mimeType: resource.mimeType,
                urlString: resource.urlString)
            counts[kind, default: 0] += 1
            bytes[kind, default: 0] += resource.data.count
            parts.append((
                kind, resource.data.count,
                pageDataPartPlace(
                    urlString: resource.urlString)))
        }
        let classifiedTotal = bytes.values
            .reduce(0, +)
        // The gap between the whole and the parts
        // is the archive's own wrapping records;
        // it is written out so the two totals can
        // be told apart at a glance.
        var line = head
            + " 部品=\(resources.count)"
        for kind in PageDataPartKind.allCases {
            line += " \(kind.label)="
                + "\(counts[kind, default: 0])件"
                + "/\(bytes[kind, default: 0])"
        }
        line += " 分類合計=\(classifiedTotal)"
            + " 差=\(data.count - classifiedTotal)"
        let largest = parts
            .sorted { $0.byteCount > $1.byteCount }
            .prefix(5)
            .map {
                "\($0.kind.label):\($0.byteCount)"
                    + ":\($0.place)"
            }
        line += " 上位=["
            + largest.joined(separator: ", ") + "]"
        return line
    }

    /// One part held in page data: its address,
    /// MIME type and bytes, as the archive records
    /// them.
    private struct ArchiveResource {
        var urlString: String?
        var mimeType: String?
        var data: Data
    }

    /// Every part in page data, through the main
    /// resource, the subresources and the frame
    /// archives. The one walk of an archive's
    /// parts: the image extraction below reads
    /// only subresources one frame deep, exactly
    /// as before, and the breakdown above reads
    /// every part at any depth, so the two cannot
    /// drift into different part sets by accident.
    /// Nil when the data is not an archive at all.
    private static func archiveResources(
        from data: Data,
        includeMainResources: Bool,
        maxFrameDepth: Int
    ) -> [ArchiveResource]? {
        guard let plist = try? PropertyListSerialization
                .propertyList(
                    from: data, options: [], format: nil),
              let archive = plist as? [String: Any]
        else { return nil }
        var resources: [ArchiveResource] = []
        func append(_ resource: [String: Any]) {
            guard let bytes = resource["WebResourceData"]
                    as? Data
            else { return }
            resources.append(ArchiveResource(
                urlString: resource["WebResourceURL"]
                    as? String,
                mimeType: resource["WebResourceMIMEType"]
                    as? String,
                data: bytes))
        }
        func walk(_ archive: [String: Any], depth: Int) {
            if includeMainResources,
               let main = archive["WebMainResource"]
                   as? [String: Any] {
                append(main)
            }
            if let subresources =
                archive["WebSubresources"]
                    as? [[String: Any]] {
                for resource in subresources {
                    append(resource)
                }
            }
            if depth < maxFrameDepth,
               let frames = archive["WebSubframeArchives"]
                   as? [[String: Any]] {
                for frame in frames {
                    walk(frame, depth: depth + 1)
                }
            }
        }
        walk(archive, depth: 0)
        return resources
    }

    // MARK: - Novel shared parts
    //
    // A novel page's script and CSS parts are the
    // same on every episode of a domain, and they
    // are most of the saved bytes (measured
    // 2027-01-02: about 93% of a Kakuyomu page).
    // Saving them per episode writes the same
    // megabytes again and again, so a novel page
    // is lightened just before it is saved: the
    // HTML and the images stay in the episode's
    // own file, the same-site script and CSS
    // parts go to one shared-parts folder per
    // registered domain under PageArchives, and
    // another site's script, CSS, font and other
    // parts are not saved at all (judged by where
    // they sit, never by a name list). Images
    // stay per episode wherever they sit, and a
    // same-site font, other part or frame stays
    // per episode too. "Same site" is the
    // registered domain and its subdomains.
    //
    // The shared set is judged once a day per
    // domain, at that day's first save (the day
    // boundary is 日替わり時刻): parts are
    // compared by name and size, and by content
    // fingerprint only when the sizes match.
    // A changed set is replaced whole, never part
    // by part, and a failed replacement leaves
    // the old set standing. On later saves the
    // same day, parts the shared set lacks are
    // added (a contents page and an episode do
    // not always carry the same set). An empty
    // shared folder is written again at the next
    // save whatever the date, which is how a
    // restore (shared parts never travel in a
    // backup) rebuilds it. The judged-day record
    // sits in the same folder, so it goes with
    // the parts. Reading a lightened page puts
    // the shared parts back; with none held, the
    // page shows as it stands, without script or
    // CSS, and nothing is fetched to fill it.
    // Any failure while lightening saves the
    // page whole, exactly as before.

    /// The shared-parts folder of one registered
    /// domain, directly under PageArchives: a
    /// backup never lists it, a replace restore
    /// and a saved-page clear remove it with the
    /// rest, and the capacity total counts it.
    private static func sharedPartsDirectory(
        domain: String
    ) -> URL? {
        directory?
            .appendingPathComponent(
                "novel-shared-parts", isDirectory: true)
            .appendingPathComponent(
                domain, isDirectory: true)
    }

    private static func sharedPartsFileURL(
        domain: String
    ) -> URL? {
        sharedPartsDirectory(domain: domain)?
            .appendingPathComponent("parts.webarchive")
    }

    private static func sharedPartsJudgedDayURL(
        domain: String
    ) -> URL? {
        sharedPartsDirectory(domain: domain)?
            .appendingPathComponent("judged-day.txt")
    }

    private static func resourceURLString(
        _ resource: [String: Any]
    ) -> String? {
        resource["WebResourceURL"] as? String
    }

    private static func resourceData(
        _ resource: [String: Any]
    ) -> Data? {
        resource["WebResourceData"] as? Data
    }

    /// Whether a part sits on the registered
    /// domain or one of its subdomains. A part
    /// that is not an http(s) address (a data:
    /// part above all) sits nowhere else either,
    /// so it is judged as the page's own and
    /// stays in the episode's file.
    private static func isSameSitePart(
        urlString: String?, domain: String
    ) -> Bool {
        guard let urlString,
              let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased()
        else { return true }
        return host == domain
            || host.hasSuffix("." + domain)
    }

    /// Splits page data into the episode's own
    /// archive and the same-site script and CSS
    /// parts, dropping another site's script,
    /// CSS, font and other parts. Every part's
    /// whole record is kept as the archive held
    /// it, so putting the shared parts back
    /// restores the page as saved. Nil when the
    /// data is not an archive at all.
    private static func splitSharedParts(
        from data: Data, domain: String
    ) -> (episode: [String: Any],
          shared: [[String: Any]])? {
        guard let plist = try? PropertyListSerialization
                .propertyList(
                    from: data, options: [], format: nil),
              let archive = plist as? [String: Any]
        else { return nil }
        var shared: [[String: Any]] = []
        var sharedURLs: Set<String> = []
        func lighten(
            _ archive: [String: Any], isTop: Bool
        ) -> [String: Any]? {
            var result = archive
            if !isTop,
               let main = archive["WebMainResource"]
                   as? [String: Any],
               !isSameSitePart(
                   urlString: resourceURLString(main),
                   domain: domain) {
                // Another site's frame goes whole.
                return nil
            }
            if let subresources =
                archive["WebSubresources"]
                    as? [[String: Any]] {
                var kept: [[String: Any]] = []
                for resource in subresources {
                    let kind = pageDataPartKind(
                        mimeType: resource[
                            "WebResourceMIMEType"]
                            as? String,
                        urlString:
                            resourceURLString(resource))
                    let sameSite = isSameSitePart(
                        urlString:
                            resourceURLString(resource),
                        domain: domain)
                    switch kind {
                    case .script, .css:
                        if sameSite {
                            if let urlString =
                                resourceURLString(resource),
                               sharedURLs.insert(urlString)
                                   .inserted {
                                shared.append(resource)
                            }
                        }
                        // Another site's script and
                        // CSS are not saved.
                    case .html, .image:
                        kept.append(resource)
                    case .font, .other:
                        if sameSite {
                            kept.append(resource)
                        }
                    }
                }
                result["WebSubresources"] = kept
            }
            if let frames =
                archive["WebSubframeArchives"]
                    as? [[String: Any]] {
                result["WebSubframeArchives"] =
                    frames.compactMap {
                        lighten($0, isTop: false)
                    }
            }
            return result
        }
        guard let episode = lighten(archive, isTop: true)
        else { return nil }
        return (episode, shared)
    }

    private static func archiveData(
        from archive: [String: Any]
    ) -> Data? {
        try? PropertyListSerialization.data(
            fromPropertyList: archive,
            format: .binary, options: 0)
    }

    /// The shared parts currently held for a
    /// domain, nil when none stand (no folder,
    /// no file, or a file that cannot be read:
    /// the next save writes the set again).
    private static func heldSharedParts(
        domain: String
    ) -> [[String: Any]]? {
        guard let url = sharedPartsFileURL(
                domain: domain),
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization
                  .propertyList(
                      from: data, options: [],
                      format: nil),
              let archive = plist as? [String: Any],
              let parts = archive["WebSubresources"]
                  as? [[String: Any]],
              !parts.isEmpty
        else { return nil }
        return parts
    }

    private static func writeSharedParts(
        _ parts: [[String: Any]], domain: String
    ) -> Bool {
        guard let folder = sharedPartsDirectory(
                domain: domain),
              let url = sharedPartsFileURL(
                  domain: domain),
              let data = archiveData(from: [
                  "WebSubresources": parts])
        else { return false }
        do {
            try FileManager.default.createDirectory(
                at: folder,
                withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func sharedPartsLogicalDayText(
        _ date: Date
    ) -> String {
        let day = DayBoundary.logicalDate(for: date)
        let parts = Calendar.current.dateComponents(
            [.year, .month, .day], from: day)
        return String(
            format: "%04d-%02d-%02d",
            parts.year ?? 0, parts.month ?? 0,
            parts.day ?? 0)
    }

    /// Whether two shared sets are the same set:
    /// the same part names, the same sizes, and
    /// the same content where the sizes match
    /// (the fingerprint is only calculated then,
    /// so a part that plainly grew or shrank is
    /// never hashed).
    private static func sharedPartsAreSame(
        _ held: [[String: Any]],
        _ candidates: [[String: Any]]
    ) -> Bool {
        func byURL(
            _ parts: [[String: Any]]
        ) -> [String: Data]? {
            var result: [String: Data] = [:]
            for part in parts {
                guard let url = resourceURLString(part),
                      let data = resourceData(part)
                else { return nil }
                result[url] = data
            }
            return result
        }
        guard let heldByURL = byURL(held),
              let candidatesByURL = byURL(candidates),
              heldByURL.count == candidatesByURL.count
        else { return false }
        for (url, candidate) in candidatesByURL {
            guard let heldData = heldByURL[url]
            else { return false }
            if heldData.count != candidate.count {
                return false
            }
            if contentFingerprint(of: heldData)
                != contentFingerprint(of: candidate) {
                return false
            }
        }
        return true
    }

    /// Brings the domain's shared set up to date
    /// for this save, under the once-a-day rule
    /// above. Caller must hold the lock (the save
    /// entrance does). False leaves the old set
    /// standing and the caller saves the page
    /// whole.
    private static func updateSharedPartsLocked(
        domain: String,
        candidates: [[String: Any]]
    ) -> Bool {
        let today = sharedPartsLogicalDayText(Date())
        guard let held = heldSharedParts(
            domain: domain)
        else {
            // Nothing held (first save, or after a
            // restore or a clear): write the set
            // again whatever the date.
            guard writeSharedParts(
                candidates, domain: domain)
            else { return false }
            return writeSharedPartsJudgedDay(
                today, domain: domain)
        }
        let judgedDay = sharedPartsJudgedDayURL(
            domain: domain)
            .flatMap {
                try? String(
                    contentsOf: $0, encoding: .utf8)
            }?
            .trimmingCharacters(
                in: .whitespacesAndNewlines)
        if judgedDay != today {
            // The day's first save: judge the set
            // and replace it whole when it changed.
            if !sharedPartsAreSame(held, candidates) {
                guard writeSharedParts(
                    candidates, domain: domain)
                else { return false }
            }
            return writeSharedPartsJudgedDay(
                today, domain: domain)
        }
        // Later the same day the set stands; only
        // parts it lacks are added.
        let heldURLs = Set(
            held.compactMap(resourceURLString))
        let missing = candidates.filter {
            resourceURLString($0).map {
                !heldURLs.contains($0)
            } ?? false
        }
        if missing.isEmpty { return true }
        return writeSharedParts(
            held + missing, domain: domain)
    }

    private static func writeSharedPartsJudgedDay(
        _ day: String, domain: String
    ) -> Bool {
        guard let folder = sharedPartsDirectory(
                domain: domain),
              let url = sharedPartsJudgedDayURL(
                  domain: domain)
        else { return false }
        do {
            try FileManager.default.createDirectory(
                at: folder,
                withIntermediateDirectories: true)
            try Data(day.utf8).write(
                to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Whether the domain's shared set stands
    /// and was already judged today, read before
    /// a fetch decides between the
    /// text-material-only fetch and the fetch as
    /// before: with no set held, or before the
    /// day's first save judged it, the fetch as
    /// before runs so the set can be written.
    /// An unreadable judged-day record answers
    /// false the same way. The set file's
    /// validity is remembered by its size and
    /// modification date, so asking before every
    /// page does not read the whole set each
    /// time; a rewritten set is judged again.
    private static var sharedPartsValidity:
        [String: (size: Int, modified: Date,
                  valid: Bool)] = [:]

    static func hasCurrentSharedParts(
        domain: String
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let url = sharedPartsFileURL(
                domain: domain),
              let attributes = try? FileManager.default
                .attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? Int,
              size > 0,
              let modified = attributes[
                .modificationDate] as? Date
        else { return false }
        let valid: Bool
        if let remembered = sharedPartsValidity[domain],
           remembered.size == size,
           remembered.modified == modified {
            valid = remembered.valid
        } else {
            valid = heldSharedParts(domain: domain) != nil
            sharedPartsValidity[domain] =
                (size: size, modified: modified,
                 valid: valid)
        }
        guard valid else { return false }
        let judgedDay = sharedPartsJudgedDayURL(
            domain: domain)
            .flatMap {
                try? String(
                    contentsOf: $0, encoding: .utf8)
            }?
            .trimmingCharacters(
                in: .whitespacesAndNewlines)
        return judgedDay
            == sharedPartsLogicalDayText(Date())
    }

    /// The lightened episode data for a novel
    /// page, with the shared set brought up to
    /// date first. Nil on any failure (the data
    /// is not an archive, the shared set could
    /// not be written): the caller then saves
    /// the page whole, exactly as before.
    /// Caller must hold the lock.
    private static func lightenedPageDataLocked(
        data: Data, domain: String
    ) -> Data? {
        guard let split = splitSharedParts(
            from: data, domain: domain),
              updateSharedPartsLocked(
                  domain: domain,
                  candidates: split.shared)
        else { return nil }
        return archiveData(from: split.episode)
    }

    /// A lightened page with its domain's shared
    /// parts put back, for display and for every
    /// other reading of the saved page. With no
    /// shared parts held the page stands as it
    /// is, without script or CSS; nothing is
    /// fetched to fill it. Caller must hold the
    /// lock.
    private static func combinedPageDataLocked(
        data: Data, domain: String
    ) -> Data {
        guard let shared = heldSharedParts(
                domain: domain),
              let plist = try? PropertyListSerialization
                  .propertyList(
                      from: data, options: [],
                      format: nil),
              var archive = plist as? [String: Any]
        else { return data }
        let held = archive["WebSubresources"]
            as? [[String: Any]] ?? []
        let heldURLs = Set(
            held.compactMap(resourceURLString))
        let missing = shared.filter {
            resourceURLString($0).map {
                !heldURLs.contains($0)
            } ?? false
        }
        if missing.isEmpty { return data }
        archive["WebSubresources"] = held + missing
        return archiveData(from: archive) ?? data
    }

    private static func shortHash(forKey key: String) -> String {
        fileName(forKey: key)
    }

    /// Byte size of one file, 0 when absent. The one
    /// file-size reading for the app: the cleanup
    /// confirmation and the storage breakdown count
    /// through here too, so a size never differs by
    /// screen.
    static func fileByteCount(_ url: URL?) -> Int64 {
        guard let url else { return 0 }
        return Int64((try? url.resourceValues(
            forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }

    private static func fileBytes(_ url: URL) -> Int64 {
        fileByteCount(url)
    }

    /// Every regular file under a folder, recursively,
    /// hidden files included (the same set an
    /// enumerator with `isRegularFile` yields).
    /// Directories in `skippingDirectories` are not
    /// descended into, for callers that already count
    /// those folders through another category.
    static func regularFiles(
        under directory: URL,
        skippingDirectories: [URL] = []
    ) -> [URL] {
        guard let enumerator = FileManager.default
            .enumerator(
                at: directory,
                includingPropertiesForKeys: [
                    .isRegularFileKey, .isDirectoryKey])
        else { return [] }
        let skippedPaths = Set(
            skippingDirectories.map {
                $0.standardizedFileURL.path
            })
        var files: [URL] = []
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(
                forKeys: [.isRegularFileKey, .isDirectoryKey])
            if values?.isDirectory == true,
               skippedPaths.contains(
                   file.standardizedFileURL.path) {
                enumerator.skipDescendants()
                continue
            }
            if values?.isRegularFile == true {
                files.append(file)
            }
        }
        return files
    }

    /// Recursive byte total and regular-file count of
    /// a folder, (0, 0) when absent. The one recursive
    /// counting for the app, shared with the storage
    /// breakdown.
    static func recursiveFileStats(
        under root: URL?
    ) -> (bytes: Int64, count: Int) {
        guard let root else { return (0, 0) }
        var bytes: Int64 = 0
        var count = 0
        for file in regularFiles(under: root) {
            bytes += fileByteCount(file)
            count += 1
        }
        return (bytes, count)
    }

    private static func standardizedPath(_ url: URL) -> String {
        url.standardizedFileURL.path
    }

    private static func isSameFile(
        _ candidate: URL, protected: URL, base: String
    ) -> Bool {
        // Path identity only: every page's metadata
        // file is `metadata.json` now, so a name match
        // would protect every other page's files.
        _ = base
        return standardizedPath(candidate)
            == standardizedPath(protected)
            || candidate.resolvingSymlinksInPath().path
                == protected.resolvingSymlinksInPath().path
    }

    /// Diagnostic state of one page, calculated
    /// only while diagnostic recording is on (the
    /// callers check). The catalogue is read for
    /// this registration's group alone, never for
    /// every site, and the page's files are the
    /// specific ones its catalogue row names. A
    /// page with no catalogue row at all falls
    /// back to scanning the group's folders, as
    /// before the catalogue existed.
    private static func diagnosticStateLocked(
        context: Context, key: String,
        catalogEntries: [SavedPageCatalogEntry]? = nil,
        catalogIndex: [String: SavedPageCatalogEntry]? = nil
    ) -> DiagnosticState {
        var state = DiagnosticState()
        if let storageDir = context.storageDirectory {
            state.ownersExists = FileManager.default
                .fileExists(
                    atPath: ownersURL(in: storageDir).path)
        }
        // The group's rows are one per page, so the
        // matching row is the index's one row for
        // this key; rows handed in without their
        // index are scanned as before.
        let entries: [SavedPageCatalogEntry]
        let matching: [SavedPageCatalogEntry]
        if let catalogEntries {
            entries = catalogEntries
            if let catalogIndex {
                matching = catalogIndex[key]
                    .map { [$0] } ?? []
            } else {
                matching = entries.filter {
                    catalogKey(of: $0) == key
                }
            }
        } else {
            let catalog = cachedCatalogLocked(context)
            entries = catalog.entries
            matching = catalog.byKey[key]
                .map { [$0] } ?? []
        }
        state.catalogCount = matching.count
        state.catalogBytes =
            matching.map(\.byteCount).max() ?? 0
        if let entry = matching.first,
           let layout = catalogLayoutLocked(
               context: context, entry: entry) {
            state.archiveExists = FileManager.default
                .fileExists(atPath: layout.archiveURL.path)
            state.archiveBytes = state.archiveExists
                ? fileBytes(layout.archiveURL) : 0
            state.metadataExists = FileManager.default
                .fileExists(atPath: layout.metadataURL.path)
            state.metadataBytes = state.metadataExists
                ? fileBytes(layout.metadataURL) : 0
            state.novelTextExists = FileManager.default
                .fileExists(atPath: layout.novelTextURL.path)
            state.novelTextBytes = state.novelTextExists
                ? fileBytes(layout.novelTextURL) : 0
            state.completeCount =
                state.metadataExists
                && (state.archiveExists
                    || state.novelTextExists) ? 1 : 0
            return state
        }
        guard entries.isEmpty || !matching.isEmpty
        else { return state }
        var directories: [URL] = []
        if let storageDir = context.storageDirectory {
            directories.append(storageDir)
            // The page folder is found by its metadata,
            // never guessed from the URL: its name is a
            // save-order number.
            if let page = pagesInDirectoryLocked(storageDir)
                .first(where: {
                    normalizedURLKey($0.pageURL) == key
                }) {
                state.archiveExists = page.hasArchive
                state.archiveBytes = page.hasArchive
                    ? fileBytes(page.archiveURL) : 0
                state.metadataExists = true
                state.metadataBytes = fileBytes(
                    page.metadataURL)
                state.novelTextExists = page.hasNovelText
                state.novelTextBytes = page.hasNovelText
                    ? fileBytes(page.novelTextURL) : 0
            }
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
                    page.metadataURL
                        .resolvingSymlinksInPath().path)
            }
        }
        state.completeCount = completeKeys.count
        return state
    }

    /// A write failure carrying what was judged, for
    /// the save diagnostic: the stage, and for the
    /// post-install check the values each judgement
    /// saw (found or not, present or not, matched or
    /// not). Never a path, URL or title, so the
    /// diagnostic stays safe to paste.
    private struct SaveWriteFailure: Error {
        var diagnosticText: String
    }

    private static func writeFailureText(
        stage: String, error: Error
    ) -> String {
        if let failure = error as? SaveWriteFailure {
            return failure.diagnosticText
        }
        let nsError = error as NSError
        return "段階=\(stage)"
            + " エラー=\(nsError.domain)/\(nsError.code)"
    }

    /// Installs a staged page: metadata, the page
    /// data when there is any, and the extracted
    /// novel text-data folder when the save carries
    /// one. The previous files are kept aside until
    /// the new set is verified, and put back on any
    /// failure, so a failed save never loses the
    /// page that was there. A nil staged archive
    /// means the page data is discarded (extraction
    /// succeeded and the domain setting says so) or
    /// never existed (a text-only page being
    /// restored); `removeNovelText` drops a stale
    /// extraction when the new save has none.
    /// `stagedTextDirectory` is a whole text-data
    /// folder (extracted text, img files, conversion
    /// table) ready to become the page's own.
    /// Caller must hold the lock.
    private static func installPairLocked(
        stagedArchive: URL?, stagedMetadata: URL,
        stagedTextDirectory: URL? = nil,
        removeNovelText: Bool = false,
        preserveNovelText: Bool = false,
        destinationArchive: URL,
        destinationMetadata: URL,
        expectedKey: String,
        expectedArchiveBytes: Int64?
    ) throws {
        let fileManager = FileManager.default
        let pageDirectory = destinationMetadata
            .deletingLastPathComponent()
        let base = pageDirectory.lastPathComponent
        let layout = pageLayout(
            pageDirectory: pageDirectory, base: base)
        let destinationTextDirectory =
            layout.textDataDirectory
        func backupURL(_ suffix: String) -> URL {
            pageDirectory.appendingPathComponent(
                ".saved-page-backup-\(UUID().uuidString).\(suffix)")
        }
        var backups: [(original: URL, backup: URL)] = []
        func setAside(_ url: URL, _ suffix: String) throws {
            guard fileManager.fileExists(atPath: url.path)
            else { return }
            let backup = backupURL(suffix)
            try fileManager.moveItem(at: url, to: backup)
            backups.append((url, backup))
        }
        func restoreBackups() {
            for entry in backups.reversed() {
                try? fileManager.removeItem(
                    at: entry.original)
                try? fileManager.moveItem(
                    at: entry.backup, to: entry.original)
            }
        }
        var stage = "保存データフォルダ作成"
        do {
            try fileManager.createDirectory(
                at: layout.savedDataDirectory,
                withIntermediateDirectories: true)
            stage = "旧本文の退避"
            try setAside(destinationArchive, "webarchive")
            stage = "旧記録の退避"
            try setAside(destinationMetadata, "json")
            if !(preserveNovelText
                && stagedTextDirectory == nil) {
                stage = "旧本文テキストの退避"
                try setAside(
                    destinationTextDirectory, "text-data")
            }
            if let stagedArchive {
                stage = "本文の配置"
                try fileManager.moveItem(
                    at: stagedArchive,
                    to: destinationArchive)
            }
            if let stagedTextDirectory {
                stage = "本文テキストの配置"
                try fileManager.moveItem(
                    at: stagedTextDirectory,
                    to: destinationTextDirectory)
            }
            stage = "記録の配置"
            try fileManager.moveItem(
                at: stagedMetadata,
                to: destinationMetadata)
            stage = "保存後確認"
            // The installed page is verified by its
            // own files alone: the metadata just
            // placed must read back as this page,
            // and the page data / extracted text
            // must stand as staged. No folder scan:
            // the destination folder is already
            // known, and a scan could only find a
            // duplicate copy of the same page in
            // another folder and judge that instead.
            let installedMetadata = readMetadata(
                at: destinationMetadata)
            let installedKeyMatches = installedMetadata
                .flatMap { URL(string: $0.url) }
                .map(normalizedURLKey) == expectedKey
            let hasArchive = fileManager.fileExists(
                atPath: destinationArchive.path)
            let hasNovelText = fileManager.fileExists(
                atPath: layout.novelTextURL.path)
            guard installedMetadata != nil,
                  installedKeyMatches,
                  hasArchive || hasNovelText
            else {
                throw SaveWriteFailure(
                    diagnosticText: "段階=保存後確認"
                        + " 判定[置いたページ="
                        + "\(installedMetadata != nil)"
                        + " 記録のページ一致="
                        + "\(installedKeyMatches)"
                        + " 本文あり=\(hasArchive)"
                        + " 本文テキストあり=\(hasNovelText)]")
            }
            if stagedArchive != nil {
                let actualBytes =
                    fileBytes(destinationArchive)
                let bytesMatch =
                    expectedArchiveBytes == nil
                    || actualBytes == expectedArchiveBytes
                guard hasArchive, bytesMatch
                else {
                    throw SaveWriteFailure(
                        diagnosticText: "段階=保存後確認"
                            + " 判定[本文あり=\(hasArchive)"
                            + " 本文バイト=\(actualBytes)"
                            + " 期待バイト="
                            + "\(expectedArchiveBytes.map(String.init) ?? "なし")"
                            + " バイト一致=\(bytesMatch)]")
                }
            } else {
                guard !hasArchive, hasNovelText
                else {
                    throw SaveWriteFailure(
                        diagnosticText: "段階=保存後確認"
                            + " 判定[本文破棄のはず"
                            + " 本文あり=\(hasArchive)"
                            + " 本文テキストあり=\(hasNovelText)]")
                }
            }
            if stagedTextDirectory != nil {
                guard hasNovelText
                else {
                    throw SaveWriteFailure(
                        diagnosticText: "段階=保存後確認"
                            + " 判定[本文テキスト配置のはず"
                            + " 本文テキストあり=\(hasNovelText)]")
                }
            } else if removeNovelText {
                guard !hasNovelText
                else {
                    throw SaveWriteFailure(
                        diagnosticText: "段階=保存後確認"
                            + " 判定[本文テキスト削除のはず"
                            + " 本文テキストあり=\(hasNovelText)]")
                }
            }
            for entry in backups {
                try? fileManager.removeItem(
                    at: entry.backup)
            }
        } catch {
            try? fileManager.removeItem(
                at: destinationArchive)
            try? fileManager.removeItem(
                at: destinationMetadata)
            if !(preserveNovelText
                && stagedTextDirectory == nil) {
                try? fileManager.removeItem(
                    at: destinationTextDirectory)
            }
            restoreBackups()
            throw SaveWriteFailure(
                diagnosticText: writeFailureText(
                    stage: stage, error: error))
        }
    }

    /// Removes one saved page whole: its page
    /// folder, saved data, text data and metadata
    /// together. One place, so no deletion path
    /// leaves part of a page behind as an orphan.
    /// The site folder's last-used number record is
    /// healed past this page's number first, so
    /// deleting the highest-numbered page (or every
    /// page) never makes its number reusable, even
    /// in a site folder from before the record
    /// existed. Caller must hold the lock.
    /// `catalogEntries` are the group's catalogue
    /// rows as read before the removal, when the
    /// caller already holds them: the neighbours'
    /// chain links are then repaired from those
    /// rows and the neighbours' own metadata
    /// files alone. Without them (whole-folder
    /// work: migration, transfer, deletion) the
    /// folder is scanned, as before, so a page
    /// the catalogue does not name still has its
    /// links repaired.
    private static func removePageFilesLocked(
        _ page: SavedPage,
        catalogEntries: [SavedPageCatalogEntry]? = nil
    ) -> (succeeded: Bool, bytes: Int64) {
        let siteDirectory = page.pageDirectoryURL
            .deletingLastPathComponent()
        if let number = Int(page.folderName) {
            recordLastPageFolderNumberLocked(
                number, in: siteDirectory)
        }
        let before = catalogEntries == nil
            ? pagesInDirectoryLocked(siteDirectory) : []
        let bytes = directoryBytes(page.pageDirectoryURL)
        let removal = removeFileLocked(
            page.pageDirectoryURL)
        var succeeded = removal.succeeded
        if removal.succeeded {
            // The page is gone either way, but a
            // neighbour record that could not be
            // repaired still points at the removed
            // folder, so the removal is not reported
            // as a clean success.
            if let catalogEntries {
                succeeded = repairChainLinksLocked(
                    in: siteDirectory, removed: page,
                    catalogEntries: catalogEntries)
                    && succeeded
            } else {
                succeeded = repairChainLinksLocked(
                    in: siteDirectory, before: before,
                    removedFolderNames: [page.folderName])
                    && succeeded
            }
        }
        return (succeeded, bytes)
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

    /// Identity of a host alone, for judgements that
    /// compare hosts without comparing whole URLs
    /// (an episode link on the same host as its
    /// contents page): host case is folded, as
    /// `SharedURLNormalization` folds it inside a
    /// whole-URL key. Scheme, port, path and query
    /// play no part here, so http vs https and a
    /// trailing slash are never folded by this.
    static func normalizedHost(
        _ host: String?
    ) -> String? {
        host?.lowercased()
    }

    static func hasSameHost(
        _ lhs: URL, _ rhs: URL
    ) -> Bool {
        guard let lhsHost = normalizedHost(lhs.host),
              let rhsHost = normalizedHost(rhs.host)
        else { return false }
        return lhsHost == rhsHost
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
        // Targeted reads only: this registration's
        // row when the URL was not provided, and
        // same-URL siblings through the normalised
        // key index. The whole registration list is
        // no longer read or parsed here.
        let registered = provided
            ?? CoreDatabase.loadSites(ids: [itemID])
                .first.flatMap { URL(string: $0.urlString) }
        guard let registered else {
            return Context(
                itemID: itemID, registeredURL: nil,
                normalizedRegisteredKey: nil,
                siblingIDs: [itemID],
                registeredURLsBySite: [:])
        }
        let key = normalizedRegisteredURLKey(registered)
        var siblings = CoreDatabase.sameURLSiteIDs(
            forRegisteredURL: registered.absoluteString)
        if siblings.isEmpty {
            // No index hit (unfilled keys or no
            // readable database): fall back to the
            // previous whole-list scan so sharing is
            // judged exactly as before.
            let bySite = CoreDatabase.databaseExists
                ? CoreDatabase.siteRegisteredURLs() : [:]
            siblings = bySite.compactMap {
                id, urlString -> UUID? in
                guard let url = URL(string: urlString),
                      normalizedRegisteredURLKey(url) == key
                else { return nil }
                return id
            }
            if !siblings.contains(itemID) {
                siblings.append(itemID)
            }
            return Context(
                itemID: itemID, registeredURL: registered,
                normalizedRegisteredKey: key,
                siblingIDs: siblings.sorted {
                    $0.uuidString < $1.uuidString
                },
                registeredURLsBySite: bySite)
        }
        if !siblings.contains(itemID) {
            siblings.append(itemID)
        }
        var bySite: [UUID: String] = [:]
        for id in siblings {
            bySite[id] = registered.absoluteString
        }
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

    /// Records the owners only when the record
    /// does not already name this group under
    /// this registered URL, instead of rewriting
    /// the owners file on every read and save.
    /// Caller must hold the lock.
    @discardableResult
    private static func recordOwnersIfNeededLocked(
        in directory: URL, registeredURL: URL,
        adding siteIDs: [UUID]
    ) -> Bool {
        let owners = readOwners(in: directory)
        let recorded = Set(owners?.siteIDs ?? [])
        // The recorded registered URL is judged by
        // the same normalisation as every other URL
        // identity (scheme/host case, a default port
        // and a fragment fold; http vs https and a
        // trailing slash do not), so a spelling
        // difference alone never rewrites the record.
        let recordedKey = owners.flatMap {
            URL(string: $0.registeredURL)
        }.map(normalizedRegisteredURLKey)
        guard recordedKey
                != normalizedRegisteredURLKey(
                    registeredURL)
            || !siteIDs.allSatisfy({
                recorded.contains($0.uuidString)
            })
        else { return true }
        return recordOwnersLocked(
            in: directory, registeredURL: registeredURL,
            adding: siteIDs)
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

    // MARK: - Page folder layout

    /// The folders and files of one page inside its
    /// site folder. The one place this shape is
    /// spelled out; every save, load, deletion,
    /// backup and inventory path goes through here
    /// (or through a scanned `SavedPage`, which was
    /// built from here).
    private struct PageLayout {
        var pageDirectory: URL
        var savedDataDirectory: URL
        var textDataDirectory: URL
        var archiveURL: URL
        var metadataURL: URL
        var novelTextURL: URL
        var conversionTableURL: URL
    }

    private static func pageLayout(
        siteDirectory: URL, base: String
    ) -> PageLayout {
        let pageDirectory = siteDirectory
            .appendingPathComponent(base, isDirectory: true)
        return pageLayout(
            pageDirectory: pageDirectory, base: base)
    }

    private static func pageLayout(
        pageDirectory: URL, base: String
    ) -> PageLayout {
        let savedData = pageDirectory
            .appendingPathComponent(
                "saved-data", isDirectory: true)
        let textData = pageDirectory
            .appendingPathComponent(
                "text-data", isDirectory: true)
        return PageLayout(
            pageDirectory: pageDirectory,
            savedDataDirectory: savedData,
            textDataDirectory: textData,
            archiveURL: savedData.appendingPathComponent(
                "\(base).webarchive"),
            metadataURL: pageDirectory
                .appendingPathComponent("metadata.json"),
            novelTextURL: textData.appendingPathComponent(
                "\(base).noveltext"),
            conversionTableURL: textData
                .appendingPathComponent("images.txt"))
    }

    /// Recursive byte total of a folder, 0 when absent.
    private static func directoryBytes(_ url: URL) -> Int64 {
        recursiveFileStats(under: url).bytes
    }

    private static func directoryFileCount(
        _ url: URL
    ) -> Int {
        recursiveFileStats(under: url).count
    }

    // MARK: - Page folder names and chain links

    /// A page folder name is the order the page was
    /// first saved in its site folder: `1`, `2`, ...
    /// It says nothing about episode order.
    private static func isPageFolderName(
        _ name: String
    ) -> Bool {
        !name.isEmpty
            && name.allSatisfy { $0.isNumber && $0.isASCII }
            && Int(name) != nil
    }

    /// The record of the last page folder number used
    /// in a site folder, directly under that folder.
    /// It stays when every page is deleted (deleting
    /// pages never deletes it; only deleting the site
    /// folder itself, as at a site's deletion
    /// finalisation or a confirmed orphan cleanup,
    /// takes it with the folder), so a number is
    /// never reused however many pages go. A plain
    /// decimal number as text: nothing else is kept
    /// in it, and the storage breakdown counts it in
    /// the group's bytes like the owners record.
    private static let lastPageFolderNumberFileName =
        ".last-page-folder-number"

    private static func lastPageFolderNumberURL(
        in siteDirectory: URL
    ) -> URL {
        siteDirectory.appendingPathComponent(
            lastPageFolderNumberFileName)
    }

    /// The recorded last-used number, nil when no
    /// record is held (a site folder from before the
    /// record existed, or one whose record could not
    /// be read).
    private static func recordedLastPageFolderNumber(
        in siteDirectory: URL
    ) -> Int? {
        guard let text = try? String(
            contentsOf: lastPageFolderNumberURL(
                in: siteDirectory),
            encoding: .utf8),
              let number = Int(
                text.trimmingCharacters(
                    in: .whitespacesAndNewlines)),
              number > 0
        else { return nil }
        return number
    }

    /// The largest page folder number already in a
    /// site folder, incomplete folders included, 0
    /// when none is there.
    private static func largestPageFolderNumber(
        in siteDirectory: URL
    ) -> Int {
        let entries = (try? FileManager.default
            .contentsOfDirectory(
                at: siteDirectory,
                includingPropertiesForKeys: [.isDirectoryKey]))
            ?? []
        var largest = 0
        for entry in entries
        where (try? entry.resourceValues(
            forKeys: [.isDirectoryKey]))?.isDirectory == true {
            if isPageFolderName(entry.lastPathComponent),
               let number = Int(entry.lastPathComponent) {
                largest = max(largest, number)
            }
        }
        return largest
    }

    /// Records `number` as the last page folder
    /// number used in a site folder, never lowering
    /// a record already held. Caller must hold the
    /// lock. Returns whether the record stands at
    /// least at `number` afterwards; allocation
    /// itself stays best effort (the folders are
    /// the floor for the next allocation, exactly
    /// as before the record existed), while a
    /// restore, which places a whole tree at once,
    /// treats a failed record as a failed restore.
    @discardableResult
    private static func recordLastPageFolderNumberLocked(
        _ number: Int, in siteDirectory: URL
    ) -> Bool {
        guard number > 0 else { return true }
        guard number > (recordedLastPageFolderNumber(
                  in: siteDirectory) ?? 0)
        else { return true }
        do {
            try FileManager.default.createDirectory(
                at: siteDirectory,
                withIntermediateDirectories: true)
            try Data(String(number).utf8).write(
                to: lastPageFolderNumberURL(
                    in: siteDirectory),
                options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// The next save-order number in a site folder:
    /// one past the last number used there, whether
    /// that number's page is still held or was
    /// deleted long ago. The record is written at
    /// allocation time, before the page is installed,
    /// so a failed install burns its number instead
    /// of leaving it for the next page. Folders
    /// already there are the floor when no record is
    /// held yet (a folder from before the record, a
    /// replace restore), and allocating heals the
    /// record past them. Caller must hold the lock.
    private static func nextPageFolderNameLocked(
        in siteDirectory: URL
    ) -> String {
        let next = max(
            recordedLastPageFolderNumber(
                in: siteDirectory) ?? 0,
            largestPageFolderNumber(in: siteDirectory)) + 1
        recordLastPageFolderNumberLocked(
            next, in: siteDirectory)
        return String(next)
    }

    /// The folder a page being installed belongs in:
    /// its held folder when that already carries a
    /// save-order number in this site folder,
    /// otherwise the next number. A held page is
    /// only ever found in a numbered folder now (a
    /// development-form folder is left as it is,
    /// never moved into a numbered one), so the
    /// number
    /// branch is the ordinary re-save; recording it
    /// heals a site folder whose record is missing
    /// or behind its folders. Caller must hold the
    /// lock.
    private static func destinationFolderNameLocked(
        in siteDirectory: URL,
        existing: SavedPage?
    ) -> String {
        if let existing,
           isPageFolderName(existing.folderName),
           standardizedPath(
               existing.pageDirectoryURL
                   .deletingLastPathComponent())
               == standardizedPath(siteDirectory) {
            if let number = Int(existing.folderName) {
                recordLastPageFolderNumberLocked(
                    number, in: siteDirectory)
            }
            return existing.folderName
        }
        return nextPageFolderNameLocked(in: siteDirectory)
    }

    private static func readMetadata(
        at url: URL
    ) -> Metadata? {
        guard let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(
            Metadata.self, from: data)
    }

    @discardableResult
    private static func writeMetadataLocked(
        _ metadata: Metadata, to url: URL
    ) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(metadata)
        else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// The metadata of a held page, every field kept,
    /// for rewriting one part of it (validators, chain
    /// links) without dropping the rest.
    private static func metadata(of page: SavedPage)
        -> Metadata
    {
        Metadata(
            url: page.pageURL.absoluteString,
            sourceURL: page.sourceURL
                ?? page.pageURL.absoluteString,
            savedAt: page.savedAt,
            firstSavedAt: page.firstSavedAt,
            etag: page.etag,
            lastModified: page.lastModified,
            novelTitle: page.novelTitle,
            novelChapterHeading: page.novelChapterHeading,
            novelPreviousURL: page.novelPreviousURL,
            novelNextURL: page.novelNextURL,
            previousPageFolder: page.previousPageFolder,
            nextPageFolder: page.nextPageFolder,
            htmlByteCount: page.htmlFingerprint?.byteCount,
            htmlHash: page.htmlFingerprint?.hash,
            novelTextByteCount:
                page.novelTextFingerprint?.byteCount,
            novelTextHash: page.novelTextFingerprint?.hash,
            sharedPartsDomain: page.sharedPartsDomain)
    }

    /// The page folder name a catalogue row
    /// names: its file name is the page data file
    /// (`<folder>.webarchive`) in every row this
    /// app writes, so the folder is that name
    /// without the extension. Nil for a row whose
    /// file name is not a page folder name (a row
    /// from before the page-unit layout): such a
    /// row cannot name a folder and its page is
    /// found by scanning instead.
    private static func catalogFolderName(
        of entry: SavedPageCatalogEntry
    ) -> String? {
        let base = (entry.fileName as NSString)
            .deletingPathExtension
        return isPageFolderName(base) ? base : nil
    }

    /// Identity key of a catalogue row under the
    /// current normalisation, recomputed from its
    /// page URL so a row stored under an older
    /// normalisation still matches its page.
    private static func catalogKey(
        of entry: SavedPageCatalogEntry
    ) -> String {
        URL(string: entry.urlString)
            .map(normalizedURLKey) ?? entry.normalizedURL
    }

    /// One held page read from its own metadata
    /// file alone, in a known folder. Nil when
    /// the metadata cannot be read, names a
    /// different page than `expectedKey`, or the
    /// page holds neither page data nor extracted
    /// text (not a complete saved page, exactly
    /// as the folder scan judges).
    private static func savedPageLocked(
        siteDirectory: URL, folderName: String,
        expectedKey: String? = nil
    ) -> SavedPage? {
        let layout = pageLayout(
            siteDirectory: siteDirectory, base: folderName)
        guard let metadata = readMetadata(
                at: layout.metadataURL),
              let pageURL = URL(string: metadata.url),
              expectedKey == nil
                || normalizedURLKey(pageURL) == expectedKey
        else { return nil }
        let hasArchive = FileManager.default
            .fileExists(atPath: layout.archiveURL.path)
        let hasNovelText = FileManager.default
            .fileExists(atPath: layout.novelTextURL.path)
        guard hasArchive || hasNovelText else { return nil }
        return savedPage(
            layout: layout, metadata: metadata,
            pageURL: pageURL, hasArchive: hasArchive,
            hasNovelText: hasNovelText)
    }

    /// A held page from its layout and metadata:
    /// the one construction the folder scan, the
    /// catalogue lookup and an install all share.
    private static func savedPage(
        layout: PageLayout, metadata: Metadata,
        pageURL: URL, hasArchive: Bool,
        hasNovelText: Bool
    ) -> SavedPage {
        SavedPage(
            pageDirectoryURL: layout.pageDirectory,
            textDataDirectoryURL:
                layout.textDataDirectory,
            archiveURL: layout.archiveURL,
            metadataURL: layout.metadataURL,
            novelTextURL: layout.novelTextURL,
            hasArchive: hasArchive,
            hasNovelText: hasNovelText,
            pageURL: pageURL,
            firstSavedAt: metadata.firstSavedAt
                ?? metadata.savedAt,
            savedAt: metadata.savedAt,
            etag: metadata.etag,
            lastModified: metadata.lastModified,
            novelTitle: metadata.novelTitle,
            novelChapterHeading:
                metadata.novelChapterHeading,
            novelPreviousURL: metadata.novelPreviousURL,
            novelNextURL: metadata.novelNextURL,
            previousPageFolder:
                metadata.previousPageFolder,
            nextPageFolder: metadata.nextPageFolder,
            sourceURL: metadata.sourceURL
                ?? metadata.url,
            htmlFingerprint: metadata.htmlByteCount
                .flatMap { byteCount in
                    metadata.htmlHash.map {
                        ContentFingerprint(
                            byteCount: byteCount,
                            hash: $0)
                    }
                },
            novelTextFingerprint:
                metadata.novelTextByteCount
                .flatMap { byteCount in
                    metadata.novelTextHash.map {
                        ContentFingerprint(
                            byteCount: byteCount,
                            hash: $0)
                    }
                },
            sharedPartsDomain:
                metadata.sharedPartsDomain)
    }

    /// Fills in the chain links of one installed page
    /// and its neighbours: the page's own previous /
    /// next folder names from its recorded URLs, the
    /// previous page's `next` and the next page's
    /// `previous` pointing back at it. Inserting a
    /// page between two held pages therefore rewrites
    /// three metadata files, as decided; appending
    /// rewrites two. A neighbour that is not held yet
    /// leaves that side empty until it is saved.
    /// Caller must hold the lock.
    /// With the group's catalogue rows in hand
    /// (`catalogEntries`, read before this page
    /// was installed) the neighbours are found
    /// from those rows and their own metadata
    /// files alone; a neighbour with no row is
    /// not held yet, as far as the catalogue
    /// knows. Without rows, or with none at all
    /// (a first save, a folder from before the
    /// catalogue), the folder is scanned, as
    /// before.
    /// Returns whether every metadata file that
    /// had to move was written; a caller reporting
    /// a save must not call it a success when the
    /// chain record could not be updated.
    @discardableResult
    private static func updateChainLinksLocked(
        in siteDirectory: URL, folderName: String,
        catalogEntries: [SavedPageCatalogEntry]? = nil,
        catalogIndex: [String: SavedPageCatalogEntry]? = nil
    ) -> Bool {
        let scanned = catalogEntries?.isEmpty == false
            ? [] : pagesInDirectoryLocked(siteDirectory)
        guard let page = scanned.first(where: {
                  $0.folderName == folderName
              }) ?? savedPageLocked(
                  siteDirectory: siteDirectory,
                  folderName: folderName)
        else { return false }
        func neighbour(
            _ urlString: String?,
            heldFolder: String?
        ) -> SavedPage? {
            guard let urlString,
                  let url = URL(string: urlString)
            else { return nil }
            let key = normalizedURLKey(url)
            if let catalogEntries,
               !catalogEntries.isEmpty {
                let indexedEntry = catalogIndex != nil
                    ? catalogIndex?[key]
                    : catalogEntries.first(
                        where: { catalogKey(of: $0) == key })
                if let entry = indexedEntry,
                   let base = catalogFolderName(of: entry),
                   base != folderName,
                   let neighbour = savedPageLocked(
                       siteDirectory: siteDirectory,
                       folderName: base,
                       expectedKey: key) {
                    return neighbour
                }
                // A held link from before the
                // catalogue row existed still
                // names the neighbour folder; it
                // is used only when that folder's
                // metadata really is this page.
                if let heldFolder,
                   heldFolder != folderName {
                    return savedPageLocked(
                        siteDirectory: siteDirectory,
                        folderName: heldFolder,
                        expectedKey: key)
                }
                return nil
            }
            return scanned.first {
                $0.folderName != folderName
                    && normalizedURLKey($0.pageURL) == key
            }
        }
        let previous = neighbour(
            page.novelPreviousURL,
            heldFolder: page.previousPageFolder)
        let next = neighbour(
            page.novelNextURL,
            heldFolder: page.nextPageFolder)
        var succeeded = true
        var own = metadata(of: page)
        own.previousPageFolder = previous?.folderName
        own.nextPageFolder = next?.folderName
        if own.previousPageFolder
            != page.previousPageFolder
            || own.nextPageFolder != page.nextPageFolder {
            succeeded = writeMetadataLocked(
                own, to: page.metadataURL) && succeeded
        }
        if let previous,
           previous.nextPageFolder != folderName {
            var updated = metadata(of: previous)
            updated.nextPageFolder = folderName
            succeeded = writeMetadataLocked(
                updated, to: previous.metadataURL)
                && succeeded
        }
        if let next,
           next.previousPageFolder != folderName {
            var updated = metadata(of: next)
            updated.previousPageFolder = folderName
            succeeded = writeMetadataLocked(
                updated, to: next.metadataURL)
                && succeeded
        }
        return succeeded
    }

    /// Rebuilds every chain link in a site folder
    /// from the recorded previous / next URLs, for a
    /// whole set placed at once (replace restore).
    /// A page's own previous claim wins over its
    /// predecessor's next claim: when a page was
    /// inserted between two held pages, the older
    /// pages' recorded URLs still name each other,
    /// and the inserted page is the one that knows.
    /// Caller must hold the lock.
    @discardableResult
    private static func refreshChainLinksLocked(
        in siteDirectory: URL
    ) -> Bool {
        let pages = pagesInDirectoryLocked(siteDirectory)
        var byKey: [String: SavedPage] = [:]
        for page in pages {
            byKey[normalizedURLKey(page.pageURL)] = page
        }
        func neighbour(
            _ urlString: String?, of page: SavedPage
        ) -> String? {
            guard let urlString,
                  let url = URL(string: urlString),
                  let neighbour = byKey[
                      normalizedURLKey(url)],
                  neighbour.folderName != page.folderName
            else { return nil }
            return neighbour.folderName
        }
        var previousByFolder: [String: String?] = [:]
        var nextByFolder: [String: String?] = [:]
        for page in pages {
            previousByFolder[page.folderName] =
                neighbour(page.novelPreviousURL, of: page)
            nextByFolder[page.folderName] =
                neighbour(page.novelNextURL, of: page)
        }
        // Previous claims win on the predecessor's
        // next side; next claims fill a previous side
        // only when the page itself claims none.
        for page in pages {
            if let previous =
                previousByFolder[page.folderName] ?? nil {
                nextByFolder[previous] = page.folderName
            }
        }
        for page in pages {
            if let next = nextByFolder[page.folderName]
                ?? nil,
               (previousByFolder[next] ?? nil) == nil {
                previousByFolder[next] = page.folderName
            }
        }
        var succeeded = true
        for page in pages {
            let previous =
                previousByFolder[page.folderName] ?? nil
            let next = nextByFolder[page.folderName] ?? nil
            guard previous != page.previousPageFolder
                || next != page.nextPageFolder
            else { continue }
            var updated = metadata(of: page)
            updated.previousPageFolder = previous
            updated.nextPageFolder = next
            succeeded = writeMetadataLocked(
                updated, to: page.metadataURL)
                && succeeded
        }
        return succeeded
    }

    /// After pages were removed from a site folder,
    /// points their neighbours at each other: a
    /// surviving page whose previous / next folder
    /// was removed follows the removed pages' own
    /// links (from the snapshot taken before removal)
    /// to the nearest surviving folder, or to none.
    /// A removed duplicate whose page survives in the
    /// same folder points at that surviving copy.
    /// Caller must hold the lock.
    @discardableResult
    private static func repairChainLinksLocked(
        in siteDirectory: URL, before: [SavedPage],
        removedFolderNames: Set<String>
    ) -> Bool {
        guard !removedFolderNames.isEmpty else {
            return true
        }
        let removedByFolder = Dictionary(
            before.filter {
                removedFolderNames.contains($0.folderName)
            }.map { ($0.folderName, $0) },
            uniquingKeysWith: { first, _ in first })
        guard !removedByFolder.isEmpty else {
            return true
        }
        let survivors = pagesInDirectoryLocked(siteDirectory)
        let survivorFolders = Set(survivors.map(\.folderName))
        func resolved(
            _ folder: String?, forward: Bool,
            removedPage: SavedPage?
        ) -> String? {
            // A duplicate of a page still held here
            // resolves to the surviving copy.
            if let removedPage,
               let survivor = survivors.first(where: {
                   normalizedURLKey($0.pageURL)
                       == normalizedURLKey(
                           removedPage.pageURL)
               }) {
                return survivor.folderName
            }
            var current = folder
            var seen: Set<String> = []
            while let name = current,
                  removedFolderNames.contains(name),
                  seen.insert(name).inserted {
                guard let removed = removedByFolder[name]
                else { return nil }
                if let survivor = survivors.first(where: {
                    normalizedURLKey($0.pageURL)
                        == normalizedURLKey(removed.pageURL)
                }) {
                    return survivor.folderName
                }
                current = forward
                    ? removed.nextPageFolder
                    : removed.previousPageFolder
            }
            guard let current,
                  survivorFolders.contains(current)
            else { return nil }
            return current
        }
        var succeeded = true
        for page in survivors {
            var updated = metadata(of: page)
            if let previous = page.previousPageFolder,
               removedFolderNames.contains(previous) {
                updated.previousPageFolder = resolved(
                    previous, forward: false,
                    removedPage: removedByFolder[previous])
            }
            if let next = page.nextPageFolder,
               removedFolderNames.contains(next) {
                updated.nextPageFolder = resolved(
                    next, forward: true,
                    removedPage: removedByFolder[next])
            }
            if updated.previousPageFolder
                != page.previousPageFolder
                || updated.nextPageFolder
                    != page.nextPageFolder {
                succeeded = writeMetadataLocked(
                    updated, to: page.metadataURL)
                    && succeeded
            }
        }
        return succeeded
    }

    /// Chain repair after one page's removal,
    /// from the group's catalogue rows as read
    /// before the removal: only the removed
    /// page's neighbours can point at its
    /// folder, and they are the rows naming it
    /// as previous / next (or named by it). Each
    /// neighbour's own metadata is read and
    /// verified before it is rewritten, so a
    /// stale row rewrites nothing. A surviving
    /// duplicate of the removed page (its row
    /// naming another folder) takes the links
    /// over, as in the scanning repair.
    @discardableResult
    private static func repairChainLinksLocked(
        in siteDirectory: URL, removed: SavedPage,
        catalogEntries: [SavedPageCatalogEntry]
    ) -> Bool {
        let removedKey = normalizedURLKey(removed.pageURL)
        let survivorFolder = catalogEntries.first {
            catalogKey(of: $0) == removedKey
                && catalogFolderName(of: $0)
                    != removed.folderName
        }.flatMap(catalogFolderName(of:))
        func resolved(
            _ folder: String?, forward: Bool
        ) -> String? {
            if let survivorFolder {
                return survivorFolder
            }
            let target = forward
                ? removed.nextPageFolder
                : removed.previousPageFolder
            guard let target,
                  target != removed.folderName,
                  savedPageLocked(
                      siteDirectory: siteDirectory,
                      folderName: target) != nil
            else { return nil }
            _ = folder
            return target
        }
        var neighbourFolders: Set<String> = []
        for entry in catalogEntries {
            let key = catalogKey(of: entry)
            let namesRemoved =
                [entry.novelPreviousURL,
                 entry.novelNextURL]
                .compactMap { $0 }
                .compactMap { URL(string: $0) }
                .contains {
                    normalizedURLKey($0) == removedKey
                }
            let namedByRemoved =
                [removed.novelPreviousURL,
                 removed.novelNextURL]
                .compactMap { $0 }
                .compactMap { URL(string: $0) }
                .contains {
                    normalizedURLKey($0) == key
                }
            guard namesRemoved || namedByRemoved,
                  let base = catalogFolderName(of: entry),
                  base != removed.folderName
            else { continue }
            neighbourFolders.insert(base)
        }
        var succeeded = true
        for folder in neighbourFolders {
            guard let page = savedPageLocked(
                siteDirectory: siteDirectory,
                folderName: folder)
            else { continue }
            var updated = metadata(of: page)
            if page.previousPageFolder
                == removed.folderName {
                updated.previousPageFolder = resolved(
                    page.previousPageFolder,
                    forward: false)
            }
            if page.nextPageFolder == removed.folderName {
                updated.nextPageFolder = resolved(
                    page.nextPageFolder, forward: true)
            }
            if updated.previousPageFolder
                != page.previousPageFolder
                || updated.nextPageFolder
                    != page.nextPageFolder {
                succeeded = writeMetadataLocked(
                    updated, to: page.metadataURL)
                    && succeeded
            }
        }
        return succeeded
    }

    // MARK: - Older layouts (left as they are)

    /// Files of the older one-archive-per-site layout.
    /// They are not read as pages and are never
    /// deleted here on their own; the user discards
    /// them by hand through the deletion entrances
    /// that name them.
    private static func legacyArchiveURL(for itemID: UUID) -> URL? {
        directory?.appendingPathComponent("\(itemID.uuidString).webarchive")
    }

    private static func legacyMetadataURL(for itemID: UUID) -> URL? {
        directory?.appendingPathComponent("\(itemID.uuidString).json")
    }

    // MARK: - Scanning

    private struct SavedPage {
        var pageDirectoryURL: URL
        var textDataDirectoryURL: URL
        var archiveURL: URL
        var metadataURL: URL
        var novelTextURL: URL
        var hasArchive: Bool
        var hasNovelText: Bool
        var pageURL: URL
        var firstSavedAt: Date
        var savedAt: Date
        var etag: String?
        var lastModified: String?
        var novelTitle: String? = nil
        var novelChapterHeading: String? = nil
        var novelPreviousURL: String? = nil
        var novelNextURL: String? = nil
        var previousPageFolder: String? = nil
        var nextPageFolder: String? = nil
        /// The address this page was fetched from, as
        /// recorded in its metadata; the page URL
        /// itself when the metadata predates the
        /// record. See `Metadata.sourceURL`.
        var sourceURL: String? = nil
        var htmlFingerprint: ContentFingerprint? = nil
        var novelTextFingerprint: ContentFingerprint? = nil
        /// See `Metadata.sharedPartsDomain`. A
        /// page read through the catalogue alone
        /// carries none here; reading the page
        /// data itself goes through the page's
        /// own metadata file.
        var sharedPartsDomain: String? = nil

        /// This page's folder name in its site folder
        /// (its save-order number).
        var folderName: String {
            pageDirectoryURL.lastPathComponent
        }

        /// The whole text-data folder: extracted
        /// text, img files and conversion table.
        var novelBytes: Int64 {
            hasNovelText
                ? PageArchiveStore.directoryBytes(
                    textDataDirectoryURL)
                : 0
        }
        /// The img files alone, for the capacity
        /// breakdown's image line.
        var imageBytes: Int64 {
            guard hasNovelText,
                  let files = try? FileManager.default
                    .contentsOfDirectory(
                        at: textDataDirectoryURL,
                        includingPropertiesForKeys: nil)
            else { return 0 }
            return files.filter {
                $0.lastPathComponent.hasPrefix("img")
                    && $0.pathExtension.isEmpty
            }.reduce(Int64(0)) {
                $0 + PageArchiveStore.fileBytes($1)
            }
        }
        var totalBytes: Int64 {
            (hasArchive
                ? PageArchiveStore.fileBytes(archiveURL)
                : 0)
                + PageArchiveStore.fileBytes(metadataURL)
                + novelBytes
        }
    }

    private static func novelTextURL(
        besideArchive archiveURL: URL
    ) -> URL {
        // archiveURL is <page>/saved-data/<base>.webarchive;
        // the text sits in <page>/text-data/.
        let pageDirectory = archiveURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let base = archiveURL.deletingPathExtension()
            .lastPathComponent
        return pageLayout(
            pageDirectory: pageDirectory, base: base)
            .novelTextURL
    }

    /// Builds a staged text-data folder from an
    /// extraction record: the record itself (image
    /// bytes never embedded), one img file per kept
    /// image, and the conversion table. The caller
    /// moves it into place through
    /// `installPairLocked` and removes it on failure.
    /// A record holding no readable body text builds
    /// nothing (nil): a text file is only ever created
    /// with a body in it, so its existence alone can
    /// be judged everywhere else. Caller must hold
    /// the lock.
    private static func stagedTextDirectoryLocked(
        record: NovelExtractedPage, base: String,
        in directory: URL
    ) throws -> URL? {
        guard record.hasBodyText else { return nil }
        var record = record
        record.assignImageFileNames()
        let staged = directory.appendingPathComponent(
            ".saved-page-staged-\(UUID().uuidString).text-data",
            isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: staged, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(record).write(
                to: staged.appendingPathComponent(
                    "\(base).noveltext"),
                options: .atomic)
            var written: Set<String> = []
            for block in record.blocks
            where block.kind == "image" {
                guard let fileName = block.imageFileName,
                      written.insert(fileName).inserted,
                      let base64 = block.imageDataBase64,
                      let data = Data(
                        base64Encoded: base64),
                      !data.isEmpty
                else { continue }
                try data.write(
                    to: staged.appendingPathComponent(
                        fileName),
                    options: .atomic)
            }
            let table = record.imageConversionTableText
            if !table.isEmpty {
                try Data(table.utf8).write(
                    to: staged.appendingPathComponent(
                        "images.txt"),
                    options: .atomic)
            }
            return staged
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
    }

    /// The extraction record a novel-text file holds,
    /// when it can be read and holds a body. Nil for
    /// an unreadable or body-less file: such a file
    /// is never (re)created, at save, extraction or
    /// restore, so a held text file always holds a
    /// body. Files already held are not judged here.
    private static func readableNovelTextRecord(
        at url: URL
    ) -> NovelExtractedPage? {
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(
                NovelExtractedPage.self, from: data),
              record.hasBodyText
        else { return nil }
        return record
    }

    /// Builds a staged text-data folder from a
    /// restored novel-text file and its staged img
    /// files. An older backup's record embeds the
    /// image bytes; those are written out as img
    /// files here, so the restored page has the
    /// current shape either way. An unreadable or
    /// body-less file builds nothing (nil), exactly
    /// like a fresh extraction with no body: the
    /// restored page then holds no text file.
    /// Caller must hold the lock.
    private static func stagedTextDirectoryLocked(
        stagedNovelTextURL: URL,
        stagedImages: [(fileName: String, url: URL)],
        base: String, in directory: URL
    ) throws -> URL? {
        if var record = readableNovelTextRecord(
            at: stagedNovelTextURL) {
            // Staged img files carry the bytes when
            // the record names them; fold them in so
            // one builder writes the folder.
            for index in record.blocks.indices
            where record.blocks[index].kind == "image"
                && (record.blocks[index]
                    .imageDataBase64 ?? "").isEmpty {
                guard let fileName = record.blocks[index]
                        .imageFileName,
                      let staged = stagedImages.first(
                        where: { $0.fileName == fileName }),
                      let bytes = try? Data(
                        contentsOf: staged.url)
                else { continue }
                record.blocks[index].imageDataBase64 =
                    bytes.base64EncodedString()
            }
            return try stagedTextDirectoryLocked(
                record: record, base: base, in: directory)
        }
        return nil
    }

    /// A staged copy of a held page's whole
    /// text-data folder, for moving the page between
    /// site folders. Caller must hold the lock.
    private static func stagedCopyOfTextDirectoryLocked(
        _ page: SavedPage, in directory: URL,
        destinationBase: String
    ) throws -> URL {
        let staged = directory.appendingPathComponent(
            ".saved-page-staged-\(UUID().uuidString).text-data",
            isDirectory: true)
        try FileManager.default.copyItem(
            at: page.textDataDirectoryURL, to: staged)
        // The extracted text file is named after its
        // page folder, which differs between site
        // folders (save-order numbers): rename it to
        // the destination folder's name.
        let fileManager = FileManager.default
        for entry in (try? fileManager.contentsOfDirectory(
            at: staged, includingPropertiesForKeys: nil)) ?? []
        where entry.pathExtension.lowercased()
            == "noveltext"
            && entry.lastPathComponent
                != "\(destinationBase).noveltext" {
            try fileManager.moveItem(
                at: entry,
                to: staged.appendingPathComponent(
                    "\(destinationBase).noveltext"))
        }
        return staged
    }

    /// Where an installed page's text data comes from.
    private enum PageTextSource {
        case none
        /// A held page's whole text-data folder.
        case copyFolder(SavedPage)
        /// A restored text file and its img files.
        case stagedFile(
            URL, [(fileName: String, url: URL)])
    }

    /// One page to install into a site folder by
    /// copying what is already held (sharing
    /// migration, handing pages to another
    /// registration, carrying them across a base-page
    /// change, add restore): the four entrances build
    /// this and share the staging, folder-number
    /// allocation, install and chain-link update
    /// below, so they cannot drift apart.
    private struct PageInstallRequest {
        var pageURL: URL
        var metadata: Metadata
        /// Archive file to copy in; nil for a
        /// text-only page.
        var archiveSourceURL: URL?
        var textSource: PageTextSource
        var removeNovelText: Bool
        var expectedArchiveBytes: Int64?
    }

    /// Installs one copied page into a site folder
    /// and returns it as held there. The destination
    /// folder is the page's held folder when it
    /// already lives in this site folder under a
    /// save-order number, otherwise the next number.
    /// Chain links are filled in for the page and its
    /// neighbours. Caller must hold the lock.
    private static func installPageCopyLocked(
        _ request: PageInstallRequest,
        in siteDirectory: URL,
        existing: SavedPage?
    ) throws -> SavedPage {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: siteDirectory,
            withIntermediateDirectories: true)
        let base = destinationFolderNameLocked(
            in: siteDirectory, existing: existing)
        let layout = pageLayout(
            siteDirectory: siteDirectory, base: base)
        let stagedArchive = siteDirectory
            .appendingPathComponent(
                ".saved-page-staged-\(UUID().uuidString).webarchive")
        let stagedMetadata = siteDirectory
            .appendingPathComponent(
                ".saved-page-staged-\(UUID().uuidString).json")
        var stagedTextDirectory: URL?
        defer {
            try? fileManager.removeItem(at: stagedArchive)
            try? fileManager.removeItem(at: stagedMetadata)
            if let stagedTextDirectory {
                try? fileManager.removeItem(
                    at: stagedTextDirectory)
            }
        }
        if let archiveSourceURL = request.archiveSourceURL {
            try fileManager.copyItem(
                at: archiveSourceURL, to: stagedArchive)
        }
        switch request.textSource {
        case .none:
            break
        case .copyFolder(let sourcePage):
            stagedTextDirectory =
                try stagedCopyOfTextDirectoryLocked(
                    sourcePage, in: siteDirectory,
                    destinationBase: base)
        case .stagedFile(let textURL, let images):
            stagedTextDirectory =
                try stagedTextDirectoryLocked(
                    stagedNovelTextURL: textURL,
                    stagedImages: images,
                    base: base, in: siteDirectory)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(request.metadata).write(
            to: stagedMetadata, options: .atomic)
        try installPairLocked(
            stagedArchive: request.archiveSourceURL == nil
                ? nil : stagedArchive,
            stagedMetadata: stagedMetadata,
            stagedTextDirectory: stagedTextDirectory,
            removeNovelText: request.removeNovelText,
            destinationArchive: layout.archiveURL,
            destinationMetadata: layout.metadataURL,
            expectedKey: normalizedURLKey(request.pageURL),
            expectedArchiveBytes:
                request.expectedArchiveBytes)
        guard updateChainLinksLocked(
            in: siteDirectory, folderName: base)
        else {
            throw CocoaError(.fileWriteUnknown)
        }
        // Read back from the installed folder's
        // own metadata alone (the chain update may
        // have rewritten its folder links); no
        // scan of the whole site folder.
        guard let installed = savedPageLocked(
            siteDirectory: siteDirectory,
            folderName: base,
            expectedKey: normalizedURLKey(
                request.pageURL))
        else {
            throw CocoaError(.fileWriteUnknown)
        }
        return installed
    }

    /// Every complete saved page in one site folder:
    /// one numbered page folder each, duplicates of
    /// one page included. Flat files of the older
    /// layout and development-form folders (a hash
    /// name instead of a save-order number) are not
    /// pages: they are never picked up here, and
    /// they are left exactly as they are for the
    /// user to discard by hand. Caller must hold
    /// the lock.
    private static func pagesInDirectoryLocked(
        _ directory: URL?
    ) -> [SavedPage] {
        guard let directory,
              let entries = try? FileManager.default
                .contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: [
                        .isDirectoryKey])
        else { return [] }
        var pages: [SavedPage] = []
        for entry in entries {
            guard (try? entry.resourceValues(
                forKeys: [.isDirectoryKey]))?
                .isDirectory == true,
                isPageFolderName(entry.lastPathComponent)
            else { continue }
            let base = entry.lastPathComponent
            let layout = pageLayout(
                pageDirectory: entry, base: base)
            guard let metadata = readMetadata(
                    at: layout.metadataURL),
                  let pageURL = URL(string: metadata.url)
            else { continue }
            let hasArchive = FileManager.default
                .fileExists(atPath: layout.archiveURL.path)
            let hasNovelText = FileManager.default
                .fileExists(atPath: layout.novelTextURL.path)
            // Complete means the page data, or the
            // extracted novel text that replaced it.
            guard hasArchive || hasNovelText
            else { continue }
            pages.append(savedPage(
                layout: layout, metadata: metadata,
                pageURL: pageURL, hasArchive: hasArchive,
                hasNovelText: hasNovelText))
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
                if winner.sourceURL == nil {
                    winner.sourceURL = page.sourceURL
                        ?? existing.sourceURL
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

    /// One saved-page group's pages as the cleanup
    /// confirmation lists them: read through the same
    /// metadata and layout as everywhere else, so the
    /// cleanup screen keeps no copy of either.
    struct SavedPageGroupSummary {
        struct Page {
            var url: URL
            var archiveURL: URL?
            var savedAt: Date
        }
        var pages: [Page]
        /// `.webarchive` files anywhere in the group.
        var archiveCount: Int
        var latestSavedAt: Date?
    }

    static func savedPageGroupSummary(
        in directory: URL
    ) -> SavedPageGroupSummary {
        lock.lock()
        defer { lock.unlock() }
        let archiveCount = regularFiles(under: directory)
            .filter {
                $0.pathExtension.lowercased()
                    == "webarchive"
            }.count
        var pages: [SavedPageGroupSummary.Page] = []
        var latest: Date?
        for entry in (try? FileManager.default
            .contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey]))
            ?? []
        where (try? entry.resourceValues(
            forKeys: [.isDirectoryKey]))?.isDirectory == true
            && isPageFolderName(entry.lastPathComponent) {
            let layout = pageLayout(
                pageDirectory: entry,
                base: entry.lastPathComponent)
            guard let metadata = readMetadata(
                    at: layout.metadataURL),
                  let pageURL = URL(string: metadata.url)
            else { continue }
            pages.append(.init(
                url: pageURL,
                archiveURL: FileManager.default.fileExists(
                    atPath: layout.archiveURL.path)
                    ? layout.archiveURL : nil,
                savedAt: metadata.savedAt))
            latest = max(latest ?? metadata.savedAt,
                         metadata.savedAt)
        }
        return SavedPageGroupSummary(
            pages: pages, archiveCount: archiveCount,
            latestSavedAt: latest)
    }

    /// One older flat-layout metadata file, for the
    /// cleanup confirmation's legacy group.
    static func legacySavedPageMetadata(
        at file: URL
    ) -> (url: URL, savedAt: Date)? {
        guard let metadata = readMetadata(at: file),
              let url = URL(string: metadata.url)
        else { return nil }
        return (url, metadata.savedAt)
    }

    // MARK: - Sharing migration

    /// Moves the per-site pages of every registration of
    /// this URL into the shared directory. A page the shared
    /// directory already has keeps the newest save; only
    /// the older duplicate is deleted, nothing else is.
    /// Runs on the ordinary read/write paths for the site,
    /// and not while the startup check protects the sites
    /// unit (reads then merge both layouts without moving
    /// anything). Returns whether any page moved or
    /// was deleted, so a caller reading the catalogue
    /// knows it may lag the files when the catalogue
    /// could not be synced. Caller must hold the lock.
    @discardableResult
    private static func migrateToSharedLocked(
        _ context: Context
    ) -> Bool {
        guard context.isShared,
              let registeredURL = context.registeredURL,
              let sharedDir = context.storageDirectory,
              !StartupGuard.isProtected("sites")
        else { return false }
        let fileManager = FileManager.default
        // The ordinary case once migration has
        // happened: no per-site folder holds a
        // page folder any more. Judged from those
        // folders' own listings alone, without
        // scanning the shared pages; the owners
        // record is still healed for a registration
        // that joined the group since, and a
        // per-site folder holding only its number
        // record still goes, exactly as the full
        // migration below leaves it.
        var hasLegacyPages = false
        for siteID in context.siblingIDs {
            guard let legacyDir = siteDirectory(for: siteID),
                  fileManager.fileExists(atPath: legacyDir.path)
            else { continue }
            let names = (try? fileManager
                .contentsOfDirectory(atPath: legacyDir.path))
                ?? []
            if names.contains(where: isPageFolderName) {
                hasLegacyPages = true
            } else if names.allSatisfy({
                $0 == lastPageFolderNumberFileName
            }) {
                try? fileManager.removeItem(at: legacyDir)
            }
        }
        if !hasLegacyPages {
            if fileManager.fileExists(atPath: sharedDir.path),
               !recordOwnersIfNeededLocked(
                    in: sharedDir,
                    registeredURL: registeredURL,
                    adding: context.siblingIDs) {
                // Migration also runs on ordinary
                // reads, where there is no caller to
                // report a failure to; the failure is
                // recorded and the next entrance
                // tries the same heal again.
                diagnostic(
                    "移行 host=\(registeredURL.host ?? "-")"
                        + " hash=\(context.normalizedRegisteredKey.map(shortHash(forKey:)) ?? "-")"
                        + " 種別=owners記録 失敗=1")
            }
            return false
        }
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
            guard let legacyDir = siteDirectory(for: siteID),
                  fileManager.fileExists(atPath: legacyDir.path)
            else { continue }
            for page in pagesInDirectoryLocked(legacyDir) {
                let key = normalizedURLKey(page.pageURL)
                let sharedPage = sharedByKey[key]
                if let sharedPage,
                   sharedPage.savedAt >= page.savedAt {
                    if removePageFilesLocked(page).succeeded {
                        deleted += 1
                        changed = true
                    } else {
                        failed += 1
                    }
                    continue
                }
                do {
                    var metadata = metadata(of: page)
                    metadata.sourceURL = page.sourceURL
                        ?? sharedPage?.sourceURL
                        ?? page.pageURL.absoluteString
                    metadata.firstSavedAt = min(
                        page.firstSavedAt,
                        sharedPage?.firstSavedAt
                            ?? page.firstSavedAt)
                    metadata.etag =
                        page.etag ?? sharedPage?.etag
                    metadata.lastModified =
                        page.lastModified
                        ?? sharedPage?.lastModified
                    metadata.novelTitle =
                        page.novelTitle
                        ?? sharedPage?.novelTitle
                    metadata.novelChapterHeading =
                        page.novelChapterHeading
                        ?? sharedPage?.novelChapterHeading
                    metadata.novelPreviousURL =
                        page.novelPreviousURL
                        ?? sharedPage?.novelPreviousURL
                    metadata.novelNextURL =
                        page.novelNextURL
                        ?? sharedPage?.novelNextURL
                    // Folder links name folders of the
                    // per-site folder; the install fills
                    // them in again for the shared one.
                    metadata.previousPageFolder = nil
                    metadata.nextPageFolder = nil
                    let installed = try installPageCopyLocked(
                        PageInstallRequest(
                            pageURL: page.pageURL,
                            metadata: metadata,
                            archiveSourceURL: page.hasArchive
                                ? page.archiveURL : nil,
                            textSource: page.hasNovelText
                                ? .copyFolder(page) : .none,
                            removeNovelText: !page.hasNovelText,
                            expectedArchiveBytes:
                                page.hasArchive
                                    ? fileBytes(page.archiveURL)
                                    : nil),
                        in: sharedDir, existing: sharedPage)
                    if removePageFilesLocked(page).succeeded {
                        moved += 1
                        changed = true
                    } else {
                        failed += 1
                    }
                    sharedByKey[key] = installed
                } catch {
                    failed += 1
                    continue
                }
            }
            if let remaining = try? fileManager
                .contentsOfDirectory(atPath: legacyDir.path),
               remaining.allSatisfy({
                   $0 == lastPageFolderNumberFileName
               }) {
                // Nothing but the number record is
                // left: numbering for these pages now
                // lives in the shared folder, so the
                // per-site folder goes whole instead of
                // staying as an empty group.
                try? fileManager.removeItem(at: legacyDir)
            }
        }
        var ownersSucceeded = true
        if fileManager.fileExists(atPath: sharedDir.path) {
            ownersSucceeded = recordOwnersIfNeededLocked(
                in: sharedDir, registeredURL: registeredURL,
                adding: context.siblingIDs)
        }
        if moved > 0 || deleted > 0 || failed > 0
            || !ownersSucceeded {
            diagnostic(
                "移行 host=\(registeredURL.host ?? "-")"
                    + " hash=\(context.normalizedRegisteredKey.map(shortHash(forKey:)) ?? "-")"
                    + " 種別=共有 移動=\(moved) 削除=\(deleted) 失敗=\(failed)"
                    + " owners=\(ownersSucceeded)")
        }
        if changed, canSyncCatalog,
           !syncCatalogLocked(
                context: context,
                pages: deduplicated(
                    pagesInDirectoryLocked(sharedDir))) {
            // As with the owners heal above: the
            // files moved, the catalogue did not,
            // and a read entrance cannot report it.
            // The catalogue lookup falls back to
            // scanning while rows are missing, and
            // the next save or migration syncs again.
            diagnostic(
                "移行 host=\(registeredURL.host ?? "-")"
                    + " hash=\(context.normalizedRegisteredKey.map(shortHash(forKey:)) ?? "-")"
                    + " 種別=目録更新 失敗=1")
        }
        if changed {
            notifySavedPagesChanged(Set(context.siblingIDs))
        }
        return changed
    }

    /// The catalogue row for one held page under
    /// one registration: the one construction
    /// every catalogue write of a held page uses,
    /// so a row never differs by entrance.
    /// `byteCount` and the novel fields may be
    /// overridden by a save that knows them
    /// before the installed page is read back.
    private static func catalogEntry(
        siteID: UUID, page: SavedPage,
        byteCount: Int64? = nil,
        novelTitle: String?? = nil,
        novelChapterHeading: String?? = nil,
        novelPreviousURL: String?? = nil,
        novelNextURL: String?? = nil,
        hasNovelText: Bool? = nil,
        hasArchive: Bool? = nil,
        htmlFingerprint: ContentFingerprint?? = nil,
        novelTextFingerprint: ContentFingerprint?? = nil
    ) -> SavedPageCatalogEntry {
        SavedPageCatalogEntry(
            siteID: siteID,
            urlString: page.pageURL.absoluteString,
            normalizedURL: normalizedURLKey(page.pageURL),
            fileName: page.archiveURL.lastPathComponent,
            savedAt: page.savedAt,
            firstSavedAt: page.firstSavedAt,
            etag: page.etag,
            lastModified: page.lastModified,
            byteCount: byteCount
                ?? fileByteCount(page.archiveURL),
            extractedByteCount: page.novelBytes,
            novelTitle: novelTitle ?? page.novelTitle,
            novelChapterHeading: novelChapterHeading
                ?? page.novelChapterHeading,
            novelPreviousURL: novelPreviousURL
                ?? page.novelPreviousURL,
            novelNextURL: novelNextURL
                ?? page.novelNextURL,
            hasNovelText: hasNovelText ?? page.hasNovelText,
            hasArchive: hasArchive ?? page.hasArchive,
            sourceURLString: page.sourceURL,
            htmlByteCount: (htmlFingerprint
                ?? page.htmlFingerprint)?.byteCount,
            htmlHash: (htmlFingerprint
                ?? page.htmlFingerprint)?.hash,
            novelTextByteCount: (novelTextFingerprint
                ?? page.novelTextFingerprint)?.byteCount,
            novelTextHash: (novelTextFingerprint
                ?? page.novelTextFingerprint)?.hash)
    }

    /// Writes one held page's catalogue rows for
    /// every registration sharing it. Returns
    /// whether every row was written. Caller must
    /// hold the lock and have checked
    /// `canSyncCatalog`.
    @discardableResult
    private static func upsertCatalogLocked(
        context: Context, page: SavedPage,
        byteCount: Int64? = nil,
        novelTitle: String?? = nil,
        novelChapterHeading: String?? = nil,
        novelPreviousURL: String?? = nil,
        novelNextURL: String?? = nil,
        hasNovelText: Bool? = nil,
        hasArchive: Bool? = nil,
        htmlFingerprint: ContentFingerprint?? = nil,
        novelTextFingerprint: ContentFingerprint?? = nil
    ) -> Bool {
        var succeeded = true
        for siteID in context.siblingIDs {
            let ok = CoreDatabase.upsertSavedPageCatalog(
                catalogEntry(
                    siteID: siteID, page: page,
                    byteCount: byteCount,
                    novelTitle: novelTitle,
                    novelChapterHeading:
                        novelChapterHeading,
                    novelPreviousURL: novelPreviousURL,
                    novelNextURL: novelNextURL,
                    hasNovelText: hasNovelText,
                    hasArchive: hasArchive,
                    htmlFingerprint: htmlFingerprint,
                    novelTextFingerprint:
                        novelTextFingerprint))
            succeeded = succeeded && ok
        }
        // The rows just written (or partly written,
        // when one failed) are not the rows any
        // cached group holds: every group naming
        // one of these registrations reads its
        // catalogue again next time, so a save
        // verification after this save never judges
        // from the rows before it.
        invalidateCatalogCacheLocked(
            siteIDs: Set(context.siblingIDs))
        return succeeded
    }

    /// Catalogue rows for every registration sharing these
    /// pages. Caller must hold the lock and have checked
    /// `canSyncCatalog`. Returns whether every row was
    /// written, so no entrance reports success over a
    /// catalogue that could not be updated. (When
    /// `canSyncCatalog` is false the caller does not call
    /// this at all: the catalogue sync is deferred to a
    /// later migration by the existing rule, which is a
    /// different thing from a sync that was attempted
    /// and failed.)
    @discardableResult
    private static func syncCatalogLocked(
        context: Context, pages: [SavedPage]
    ) -> Bool {
        var succeeded = true
        for page in pages {
            succeeded = upsertCatalogLocked(
                context: context, page: page) && succeeded
        }
        return succeeded
    }

    // MARK: - Catalogue lookup (the daily entrances)

    /// How the catalogue has been read, for the
    /// full-update diagnostic: `databaseReads`
    /// counts the per-site catalogue queries that
    /// actually reached the database (the group
    /// entrance below, and the diagnostic row
    /// counts), `cacheHits` and `cacheMisses`
    /// count group entrances served from the
    /// cache and from the database. Readable
    /// from other files; the counters have their
    /// own lock and never hold it while reading.
    struct CatalogReadCounts: Equatable {
        var databaseReads = 0
        var cacheHits = 0
        var cacheMisses = 0
    }

    private static let catalogCounterLock = NSLock()
    private static var catalogReadCountsStorage =
        CatalogReadCounts()

    static var catalogReadCounts: CatalogReadCounts {
        catalogCounterLock.lock()
        defer { catalogCounterLock.unlock() }
        return catalogReadCountsStorage
    }

    static func resetCatalogReadCounts() {
        catalogCounterLock.lock()
        defer { catalogCounterLock.unlock() }
        catalogReadCountsStorage = CatalogReadCounts()
    }

    private static func recordCatalogDatabaseReads(
        _ count: Int
    ) {
        catalogCounterLock.lock()
        defer { catalogCounterLock.unlock() }
        catalogReadCountsStorage.databaseReads += count
    }

    private static func recordCatalogCacheHit(
        _ hit: Bool
    ) {
        catalogCounterLock.lock()
        defer { catalogCounterLock.unlock() }
        if hit {
            catalogReadCountsStorage.cacheHits += 1
        } else {
            catalogReadCountsStorage.cacheMisses += 1
        }
    }

    /// One group's catalogue rows as read once:
    /// one row per page in first-saved order,
    /// and the same rows by page key, so finding
    /// one page never scans the group (each scan
    /// re-parsed every row's URL for its key).
    private struct CachedCatalog {
        var siblingIDs: [UUID]
        var entries: [SavedPageCatalogEntry]
        var byKey: [String: SavedPageCatalogEntry]
        /// Every entry's files verified standing,
        /// as `savedPagesCatalogLocked` judged
        /// them, kept with the rows so a later
        /// whole-group reading on this cache does
        /// not repeat the three file-existence
        /// checks per row. Nil until that reading
        /// has run on these rows. It lives and
        /// dies with the rows: every catalogue
        /// write drops the group (see
        /// `catalogCache`), so a save, extraction
        /// or removal that writes rows is never
        /// answered from the verification before
        /// it.
        var verifiedPages: [SavedPage]? = nil
    }

    private struct CatalogGroupKey: Hashable {
        var itemID: UUID
        var siblingIDs: [UUID]
    }

    /// The catalogue rows of every group read
    /// since they last changed. A page's save
    /// alone used to read its site's whole
    /// catalogue at entrance after entrance
    /// (state, save, verification, extraction);
    /// the rows do not change between those
    /// entrances except through the writes
    /// below, so they are read once and kept.
    /// Guarded by `lock`, like every catalogue
    /// entrance here: callers of the `Locked`
    /// functions already hold it, and the public
    /// entrances take it.
    ///
    /// Invalidation is by catalogue write, the
    /// only thing that can make these rows
    /// differ from the database: every write in
    /// this file (a save's, an extraction's and
    /// a fingerprint record's upsert, a removal,
    /// a transfer, a restore, a clear) drops
    /// every cached group naming a written
    /// registration, or all groups when the
    /// write names none in particular, before
    /// anything reads the catalogue again. A
    /// change that writes no catalogue rows (a
    /// save or deletion whose catalogue sync is
    /// deferred because `canSyncCatalog` is
    /// false) leaves the database rows exactly
    /// as cached, so the cache stays the
    /// database's rows, as a fresh read would
    /// return. A catalogue write outside this
    /// file must call
    /// `invalidateSavedPageCatalogCache` for the
    /// registrations it wrote (or for all),
    /// after its database work has committed.
    private static var catalogCache:
        [CatalogGroupKey: CachedCatalog] = [:]

    /// Drops cached catalogue rows: the groups
    /// naming any of `siteIDs`, or every group
    /// when `siteIDs` is nil. For catalogue
    /// writes outside this file, and for letting
    /// the rows go when a whole update is done;
    /// the next entrance reads the database
    /// again either way.
    static func invalidateSavedPageCatalogCache(
        siteIDs: Set<UUID>? = nil
    ) {
        lock.lock()
        defer { lock.unlock() }
        invalidateCatalogCacheLocked(siteIDs: siteIDs)
    }

    /// Caller must hold the lock.
    private static func invalidateCatalogCacheLocked(
        siteIDs: Set<UUID>?
    ) {
        guard let siteIDs else {
            catalogCache.removeAll()
            return
        }
        guard !siteIDs.isEmpty else { return }
        catalogCache = catalogCache.filter { _, catalog in
            !catalog.siblingIDs.contains(
                where: { siteIDs.contains($0) })
        }
    }

    /// A catalogue row count for a diagnostic
    /// line alone, counted like every other
    /// catalogue read. Not cached: the count is
    /// of one registration's rows (or every
    /// site's), which the group cache does not
    /// hold, and it is read only while
    /// diagnostic recording is on, around a
    /// removal that must show the rows before
    /// and after as they stand.
    private static func catalogRowCountLocked(
        siteID: UUID?
    ) -> Int {
        recordCatalogDatabaseReads(1)
        return CoreDatabase.savedPageCatalog(
            siteID: siteID).count
    }

    /// The group's catalogue rows, one per page,
    /// in first-saved order: read for this
    /// registration and the registrations sharing
    /// its pages alone, never for every site.
    /// Same-URL registrations each hold a row for
    /// a shared page; this registration's row
    /// wins, then the newest save, and the
    /// first-saved date is the earliest any row
    /// holds, as the folder scan's deduplication
    /// judges duplicates. Read from the database
    /// once and kept in `catalogCache` until a
    /// catalogue write drops the group (see
    /// there). Caller must hold the lock.
    private static func catalogGroupKey(
        _ context: Context
    ) -> CatalogGroupKey {
        CatalogGroupKey(
            itemID: context.itemID,
            siblingIDs: context.siblingIDs)
    }

    private static func cachedCatalogLocked(
        _ context: Context
    ) -> CachedCatalog {
        let groupKey = catalogGroupKey(context)
        if let cached = catalogCache[groupKey] {
            recordCatalogCacheHit(true)
            return cached
        }
        recordCatalogCacheHit(false)
        recordCatalogDatabaseReads(
            context.siblingIDs.count)
        var byKey: [String: SavedPageCatalogEntry] = [:]
        for siteID in context.siblingIDs {
            for entry in CoreDatabase.savedPageCatalog(
                siteID: siteID) {
                let key = catalogKey(of: entry)
                guard let held = byKey[key] else {
                    byKey[key] = entry
                    continue
                }
                var winner: SavedPageCatalogEntry
                if entry.siteID == context.itemID,
                   held.siteID != context.itemID {
                    winner = entry
                } else if held.siteID == context.itemID,
                          entry.siteID != context.itemID {
                    winner = held
                } else {
                    winner = entry.savedAt > held.savedAt
                        ? entry : held
                }
                winner.firstSavedAt = min(
                    entry.firstSavedAt, held.firstSavedAt)
                if winner.etag == nil {
                    winner.etag = entry.etag ?? held.etag
                }
                if winner.lastModified == nil {
                    winner.lastModified =
                        entry.lastModified
                        ?? held.lastModified
                }
                byKey[key] = winner
            }
        }
        let catalog = CachedCatalog(
            siblingIDs: context.siblingIDs,
            entries: byKey.values.sorted {
                if $0.firstSavedAt != $1.firstSavedAt {
                    return $0.firstSavedAt
                        < $1.firstSavedAt
                }
                return $0.urlString < $1.urlString
            },
            byKey: byKey)
        catalogCache[groupKey] = catalog
        return catalog
    }

    /// This site's group catalogue row for one
    /// page, for save verification: the target
    /// site's row alone (its sharing
    /// registrations' rows are the same pages),
    /// through the one catalogue entrance above,
    /// so the verification before and after a
    /// save reads this site's rows and no other
    /// site's. The save between them drops the
    /// group from the cache when it writes its
    /// rows, so the after reading is the
    /// database's rows as the save left them,
    /// never the rows from before it.
    static func catalogEntryForSaveVerification(
        itemID: UUID, registeredURL: URL?,
        pageURL: URL
    ) -> SavedPageCatalogEntry? {
        lock.lock()
        defer { lock.unlock() }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        return cachedCatalogLocked(context)
            .byKey[normalizedURLKey(pageURL)]
    }

    /// The files a catalogue row names, in the
    /// group's storage folder. Nil when the row
    /// names no page folder (see
    /// `catalogFolderName`).
    private static func catalogLayoutLocked(
        context: Context, entry: SavedPageCatalogEntry
    ) -> PageLayout? {
        guard let directory = context.storageDirectory,
              let base = catalogFolderName(of: entry)
        else { return nil }
        return pageLayout(
            siteDirectory: directory, base: base)
    }

    /// One held page from its catalogue row,
    /// verifying only that row's own files: the
    /// metadata file stands, and the page data or
    /// the extracted text stands with it. With
    /// `readingMetadata` the page's own metadata
    /// file is read too (the folder links live
    /// only there, and a row from before the
    /// fetched-from address and size/hash records
    /// were catalogued carries neither) and must
    /// name this page; without it the row's
    /// fields stand as they are. Nil when the
    /// row's files do not
    /// stand as a complete page: the caller then
    /// falls back to scanning, where a duplicate
    /// copy may still hold the page.
    private static func savedPageLocked(
        context: Context, entry: SavedPageCatalogEntry,
        readingMetadata: Bool
    ) -> SavedPage? {
        guard let layout = catalogLayoutLocked(
                context: context, entry: entry),
              let pageURL = URL(string: entry.urlString)
        else { return nil }
        let hasArchive = FileManager.default
            .fileExists(atPath: layout.archiveURL.path)
        let hasNovelText = FileManager.default
            .fileExists(atPath: layout.novelTextURL.path)
        guard FileManager.default.fileExists(
                atPath: layout.metadataURL.path),
              hasArchive || hasNovelText
        else { return nil }
        if readingMetadata {
            return savedPageLocked(
                siteDirectory: layout.pageDirectory
                    .deletingLastPathComponent(),
                folderName: layout.pageDirectory
                    .lastPathComponent,
                expectedKey: catalogKey(of: entry))
        }
        return SavedPage(
            pageDirectoryURL: layout.pageDirectory,
            textDataDirectoryURL:
                layout.textDataDirectory,
            archiveURL: layout.archiveURL,
            metadataURL: layout.metadataURL,
            novelTextURL: layout.novelTextURL,
            hasArchive: hasArchive,
            hasNovelText: hasNovelText,
            pageURL: pageURL,
            firstSavedAt: entry.firstSavedAt,
            savedAt: entry.savedAt,
            etag: entry.etag,
            lastModified: entry.lastModified,
            novelTitle: entry.novelTitle,
            novelChapterHeading:
                entry.novelChapterHeading,
            novelPreviousURL: entry.novelPreviousURL,
            novelNextURL: entry.novelNextURL,
            sourceURL: entry.sourceURLString,
            htmlFingerprint: entry.htmlByteCount
                .flatMap { byteCount in
                    entry.htmlHash.map {
                        ContentFingerprint(
                            byteCount: byteCount, hash: $0)
                    }
                },
            novelTextFingerprint:
                entry.novelTextByteCount
                .flatMap { byteCount in
                    entry.novelTextHash.map {
                        ContentFingerprint(
                            byteCount: byteCount, hash: $0)
                    }
                })
    }

    /// One held page by its identity key, through
    /// the catalogue: the daily entrances (load,
    /// state, recorded links, re-extraction) read
    /// a page this way instead of scanning the
    /// group's folders. A page with no row in a
    /// group that holds rows is not held, as far
    /// as the catalogue knows; a group with no
    /// rows at all (before the catalogue, or the
    /// database unreadable), a row whose files
    /// do not stand, and pages a migration just
    /// moved without a catalogue sync all fall
    /// back to the folder scan, exactly as
    /// before. Caller must hold the lock.
    private static func savedPageLocked(
        context: Context, key: String,
        readingMetadata: Bool = false,
        catalogEntries: [SavedPageCatalogEntry]? = nil,
        catalogIndex: [String: SavedPageCatalogEntry]? = nil
    ) -> SavedPage? {
        let migrated = migrateToSharedLocked(context)
        // The row by its key from the index, never
        // by scanning the group: rows handed in
        // (read before a removal or an extraction)
        // keep their own index with them, and rows
        // handed in without one are scanned as
        // before.
        let entry: SavedPageCatalogEntry?
        let entriesEmpty: Bool
        if let catalogEntries {
            entriesEmpty = catalogEntries.isEmpty
            entry = catalogIndex != nil
                ? catalogIndex?[key]
                : catalogEntries.first(
                    where: { catalogKey(of: $0) == key })
        } else {
            let catalog = cachedCatalogLocked(context)
            entriesEmpty = catalog.entries.isEmpty
            entry = catalog.byKey[key]
        }
        if let entry {
            if let page = savedPageLocked(
                context: context, entry: entry,
                readingMetadata: readingMetadata) {
                return page
            }
        } else if !entriesEmpty,
                  !(migrated && !canSyncCatalog) {
            return nil
        }
        return savedPagesLocked(context).first {
            normalizedURLKey($0.pageURL) == key
        }
    }

    /// Every held page of the group through the
    /// catalogue, in first-saved order, each
    /// row's own files verified. The same
    /// fallback as the single-page lookup: no
    /// rows at all, a row whose files do not
    /// stand (a duplicate copy may hold that
    /// page), or an unsynced migration scans the
    /// folders instead. Caller must hold the
    /// lock.
    ///
    /// The verification is kept with the cached
    /// rows (`CachedCatalog.verifiedPages`):
    /// while the catalogue cache stands, a
    /// repeated whole-group reading (the saved
    /// page URLs asked for at entrance after
    /// entrance) answers from it instead of
    /// repeating the archive / text / metadata
    /// existence checks for every row. A
    /// catalogue write drops the group, so the
    /// next reading verifies the rows as the
    /// write left them. While catalogue sync is
    /// deferred (`canSyncCatalog` false) files
    /// can change with no row written, so the
    /// kept verification is neither used nor
    /// stored then and every reading verifies
    /// as before. A failed verification is not
    /// kept either: the folder scan answers, as
    /// before, every time.
    private static func savedPagesCatalogLocked(
        _ context: Context
    ) -> [SavedPage] {
        let migrated = migrateToSharedLocked(context)
        let catalog = cachedCatalogLocked(context)
        if !canSyncCatalog,
           catalog.verifiedPages != nil {
            // Files may change while sync is
            // deferred with no row written: a
            // verification kept from before that
            // must not answer again afterwards.
            let groupKey = catalogGroupKey(context)
            if var standing = catalogCache[groupKey] {
                standing.verifiedPages = nil
                catalogCache[groupKey] = standing
            }
        }
        let entries = catalog.entries
        guard !entries.isEmpty,
              !(migrated && !canSyncCatalog)
        else { return savedPagesLocked(context) }
        if canSyncCatalog,
           let verifiedPages = catalog.verifiedPages {
            return verifiedPages
        }
        var pages: [SavedPage] = []
        for entry in entries {
            guard let page = savedPageLocked(
                context: context, entry: entry,
                readingMetadata: false)
            else { return savedPagesLocked(context) }
            pages.append(page)
        }
        if canSyncCatalog {
            // Keep the verification with the rows
            // it verified, unless a catalogue
            // write dropped or replaced the group
            // while it ran (the lock is held
            // throughout, so the rows standing now
            // are the rows verified; the check
            // keeps that judgement explicit).
            let groupKey = catalogGroupKey(context)
            if var standing = catalogCache[groupKey],
               standing.entries == entries {
                standing.verifiedPages = pages
                catalogCache[groupKey] = standing
            }
        }
        return pages
    }

    /// All saved pages of a registration by
    /// scanning the folders, in first-saved
    /// order, without reading the archive bodies.
    /// Merges the shared directory with any
    /// per-site pages not yet migrated. This is
    /// the whole-folder reading: backup, cleanup,
    /// capacity, restore, migration, recovery and
    /// deletion judgements, and the fallback when
    /// the catalogue cannot answer. The daily
    /// entrances read through the catalogue
    /// above instead. Caller must hold the lock.
    private static func savedPagesLocked(
        _ context: Context
    ) -> [SavedPage] {
        migrateToSharedLocked(context)
        var pages = pagesInDirectoryLocked(
            context.storageDirectory)
        if context.isShared {
            for siteID in context.siblingIDs {
                pages += pagesInDirectoryLocked(
                    siteDirectory(for: siteID))
            }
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
    ///
    /// `novelExtraction` is the body text extracted from
    /// this save's data by the caller (novel sites only).
    /// It replaces the page's previous extraction; a save
    /// without one drops the previous extraction rather
    /// than leaving text that no longer matches the page,
    /// unless `preserveNovelText` says the save is putting
    /// the same page back. `discardPageData` only takes
    /// effect with an extraction: the page data is not
    /// kept, and the extracted text alone is the saved
    /// page. Without an extraction the page data is
    /// always kept.
    ///
    /// `precomputedHTMLFingerprint` is the HTML
    /// fingerprint already calculated for this
    /// same `data` by the caller (the fetch side
    /// hashes the fetched HTML before queueing,
    /// and the save entrance above hashes the
    /// HTML it already holds): carried in, the
    /// HTML is neither taken out of the archive
    /// nor hashed again here. The outer nil
    /// means not carried in and the fingerprint
    /// is calculated here as before; a carried
    /// nil means the calculation already found
    /// no HTML in this data, and the metadata
    /// records no fingerprint, as before.
    @discardableResult
    static func save(itemID: UUID, registeredURL: URL?,
                     pageURL: URL, data: Data,
                     etag: String? = nil,
                     lastModified: String? = nil,
                     novelExtraction: NovelExtractedPage? = nil,
                     novelLinkRecord: RecordedNovelLinks? = nil,
                     discardPageData: Bool = false,
                     preserveNovelText: Bool = false,
                     precomputedHTMLFingerprint:
                         ContentFingerprint?? = nil,
                     novelDomain: String? = nil,
                     token: SaveToken? = nil,
                     origin: SaveOrigin = .unknown) -> Bool {
        MainStallDiagnostic.note("保存")
        lock.lock()
        defer { lock.unlock() }
        // An extraction holding no readable body is
        // no extraction: no text file is created for
        // it, and the page data is kept (discarding
        // needs a body to read instead).
        let novelExtraction = novelExtraction.flatMap {
            $0.hasBodyText ? $0 : nil
        }
        let key = normalizedURLKey(pageURL)
        let host = pageURL.host ?? "-"
        let hash = shortHash(forKey: key)
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        // The diagnostic state is calculated only
        // while recording is on; the catalogue
        // rows read for it are the same rows the
        // save itself then judges from.
        var catalog: CachedCatalog?
        var before: DiagnosticState?
        if diagnosticEnabled {
            let read = cachedCatalogLocked(context)
            catalog = read
            before = diagnosticStateLocked(
                context: context, key: key,
                catalogEntries: read.entries,
                catalogIndex: read.byKey)
        }
        func fail(_ reason: String) -> Bool {
            if diagnosticEnabled {
                let after = diagnosticStateLocked(
                    context: context, key: key)
                diagnostic(
                    "保存失敗 入口=\(origin.rawValue) host=\(host) hash=\(hash)"
                        + " 理由=\(reason) 前[\(before?.text ?? "-")] 後[\(after.text)]")
            }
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
        let migrated = migrateToSharedLocked(context)
        if catalog == nil || migrated {
            catalog = cachedCatalogLocked(context)
        }
        let entries = catalog?.entries ?? []
        let entriesByKey = catalog?.byKey ?? [:]
        // The held copy of this page, through the
        // catalogue and its own metadata file. A
        // group with no rows, a row whose files do
        // not stand, and an unsynced migration
        // fall back to scanning the storage
        // folder, as before; `heldPages` then also
        // answers the neighbour lookup below.
        var heldPages: [SavedPage]?
        var existing: SavedPage?
        if let entry = entriesByKey[key] {
            existing = savedPageLocked(
                context: context, entry: entry,
                readingMetadata: true)
            if existing == nil {
                heldPages = pagesInDirectoryLocked(directory)
                existing = heldPages?.first {
                    normalizedURLKey($0.pageURL) == key
                }
            }
        } else if entries.isEmpty
            || (migrated && !canSyncCatalog) {
            heldPages = pagesInDirectoryLocked(directory)
            existing = heldPages?.first {
                normalizedURLKey($0.pageURL) == key
            }
        }
        // The page's folder: its held save-order
        // number, or the next number in this site
        // folder for a page first saved here.
        let base = destinationFolderNameLocked(
            in: directory, existing: existing)
        let now = Date()
        let discarding = discardPageData
            && novelExtraction != nil
        if discarding {
            MainStallDiagnostic.note("破棄")
        }
        let previousURLString =
            novelExtraction?.previousURLString
            ?? novelLinkRecord?.previousURL?.absoluteString
            ?? (preserveNovelText
                ? existing?.novelPreviousURL : nil)
        let nextURLString =
            novelExtraction?.nextURLString
            ?? novelLinkRecord?.nextURL?.absoluteString
            ?? (preserveNovelText
                ? existing?.novelNextURL : nil)
        func neighbourFolder(
            _ urlString: String?, held: String?
        ) -> String? {
            guard let urlString,
                  let url = URL(string: urlString)
            else { return nil }
            let neighbourKey = normalizedURLKey(url)
            if let heldPages,
               let neighbour = heldPages.first(where: {
                   normalizedURLKey($0.pageURL)
                       == neighbourKey
                       && $0.folderName != base
               }) {
                return neighbour.folderName
            }
            if heldPages == nil,
               let entry = entriesByKey[neighbourKey],
               let neighbourBase =
                   catalogFolderName(of: entry),
               neighbourBase != base,
               savedPageLocked(
                   siteDirectory: directory,
                   folderName: neighbourBase,
                   expectedKey: neighbourKey) != nil {
                return neighbourBase
            }
            // Neighbour not held here yet: keep a held
            // link only when it still names this URL,
            // verified against that folder's own
            // metadata rather than trusted blindly.
            guard preserveNovelText, let held,
                  held != base,
                  savedPageLocked(
                      siteDirectory: directory,
                      folderName: held,
                      expectedKey: neighbourKey) != nil
            else { return nil }
            return held
        }
        // A novel page is lightened just before
        // it is saved (see Novel shared parts):
        // the episode file holds the HTML and
        // the images, the domain's shared folder
        // holds the script and CSS. Any failure
        // saves the page whole, as before, and
        // the metadata then records no domain.
        // A page whose data is discarded after
        // extraction stores no file, so there is
        // nothing to lighten. An ordinary site
        // (no novel domain passed in) is always
        // saved whole.
        let lightenedData = discarding
            ? nil
            : novelDomain.flatMap { domain in
                lightenedPageDataLocked(
                    data: data, domain: domain)
            }
        let storedData = lightenedData ?? data
        let sharedPartsDomain = lightenedData == nil
            ? nil : novelDomain
        let savedHTMLFingerprint =
            precomputedHTMLFingerprint
                ?? htmlFingerprint(archiveData: data)
        let savedNovelTextFingerprint =
            novelExtraction.flatMap { record in
                NovelPerformanceCounters
                    .recordFingerprintCalculation()
                return novelTextFingerprint(record)
            } ?? (preserveNovelText
                ? existing?.novelTextFingerprint : nil)
        // Whether this save brings new content:
        // a page not held before, or an
        // overwrite whose held fingerprints
        // differ. Re-saving the same content
        // is not an update, so it earns no
        // last-checked stamp by itself (a
        // confirmed check still stamps through
        // its own result). A held fingerprint
        // that was never recorded cannot prove
        // the content unchanged, so that save
        // counts as new content; when the page
        // data is discarded, the body text
        // alone is the held content and its
        // fingerprint decides.
        let contentChanged: Bool
        if let existing {
            let htmlUnchanged =
                existing.htmlFingerprint != nil
                && existing.htmlFingerprint
                    == savedHTMLFingerprint
            let textUnchanged =
                existing.novelTextFingerprint
                    == savedNovelTextFingerprint
            let discardedTextUnchanged =
                discarding
                && existing.novelTextFingerprint
                    != nil
                && textUnchanged
            contentChanged =
                !(htmlUnchanged && textUnchanged)
                && !discardedTextUnchanged
        } else {
            contentChanged = true
        }
        let metadata = Metadata(
            url: pageURL.absoluteString,
            sourceURL: pageURL.absoluteString,
            savedAt: now,
            firstSavedAt: existing?.firstSavedAt
                ?? existing?.savedAt ?? now,
            etag: etag, lastModified: lastModified,
            novelTitle: novelExtraction?.title
                ?? novelLinkRecord?.title
                ?? (preserveNovelText
                    ? existing?.novelTitle : nil),
            novelChapterHeading:
                novelExtraction?.chapterHeading
                ?? novelLinkRecord?.chapterHeading
                ?? (preserveNovelText
                    ? existing?.novelChapterHeading
                    : nil),
            novelPreviousURL: previousURLString,
            novelNextURL: nextURLString,
            previousPageFolder: neighbourFolder(
                previousURLString,
                held: existing?.previousPageFolder),
            nextPageFolder: neighbourFolder(
                nextURLString,
                held: existing?.nextPageFolder),
            htmlByteCount:
                savedHTMLFingerprint?.byteCount,
            htmlHash: savedHTMLFingerprint?.hash,
            novelTextByteCount:
                savedNovelTextFingerprint?.byteCount,
            novelTextHash:
                savedNovelTextFingerprint?.hash,
            sharedPartsDomain: sharedPartsDomain)
        let layout = pageLayout(
            siteDirectory: directory, base: base)
        let archiveURL = layout.archiveURL
        let metadataURL = layout.metadataURL
        let stagedArchive = directory.appendingPathComponent(
            ".saved-page-staged-\(UUID().uuidString).webarchive")
        let stagedMetadata = directory.appendingPathComponent(
            ".saved-page-staged-\(UUID().uuidString).json")
        var stagedTextDirectory: URL?
        defer {
            try? FileManager.default.removeItem(at: stagedArchive)
            try? FileManager.default.removeItem(at: stagedMetadata)
            if let stagedTextDirectory {
                try? FileManager.default.removeItem(
                    at: stagedTextDirectory)
            }
        }
        var stage = "保存先フォルダ作成"
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            if !discarding {
                stage = "本文の一時書き込み"
                try storedData.write(
                    to: stagedArchive, options: .atomic)
            }
            stage = "記録の一時書き込み"
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(metadata).write(
                to: stagedMetadata, options: .atomic)
            if let novelExtraction {
                stage = "本文テキストの一時作成"
                stagedTextDirectory =
                    try stagedTextDirectoryLocked(
                        record: novelExtraction,
                        base: base, in: directory)
            }
            stage = "配置"
            if preserveNovelText, novelExtraction == nil,
               let existing, existing.hasNovelText,
               standardizedPath(existing.pageDirectoryURL)
                != standardizedPath(layout.pageDirectory) {
                // Putting the same page back under a
                // different page folder: carry its
                // extraction along, whole text-data
                // folder included.
                let carried =
                    try stagedCopyOfTextDirectoryLocked(
                        existing, in: directory,
                        destinationBase: base)
                defer {
                    try? FileManager.default.removeItem(
                        at: carried)
                }
                try installPairLocked(
                    stagedArchive: discarding
                        ? nil : stagedArchive,
                    stagedMetadata: stagedMetadata,
                    stagedTextDirectory: carried,
                    destinationArchive: archiveURL,
                    destinationMetadata: metadataURL,
                    expectedKey: key,
                    expectedArchiveBytes: discarding
                        ? nil : Int64(storedData.count))
            } else {
                try installPairLocked(
                    stagedArchive: discarding
                        ? nil : stagedArchive,
                    stagedMetadata: stagedMetadata,
                    stagedTextDirectory:
                        stagedTextDirectory,
                    removeNovelText: novelExtraction == nil
                        && !preserveNovelText,
                    preserveNovelText: preserveNovelText,
                    destinationArchive: archiveURL,
                    destinationMetadata: metadataURL,
                    expectedKey: key,
                    expectedArchiveBytes: discarding
                        ? nil : Int64(storedData.count))
            }
        } catch {
            return fail(
                "書込み "
                    + writeFailureText(
                        stage: stage, error: error))
        }

        // Remove older duplicates of the same page (for
        // example a copy in a per-site folder). The
        // page just installed is protected by its
        // standardised path, so a duplicate judgement
        // can never delete the new save. Candidates
        // come from the catalogue row read before
        // the install (a row naming a different
        // folder than the one just installed),
        // verified against that folder's own
        // metadata before anything is deleted:
        // deletion is never judged by the
        // catalogue alone. Per-site copies were
        // already moved or deleted by the sharing
        // migration above when a per-site page
        // folder stood. A group with no rows, an
        // unsynced migration, and the startup
        // check protecting the sites unit (when
        // migration does not run) scan the folders
        // for candidates, as before. A duplicate
        // folder no row names is left for the
        // cleanup confirmation, like other
        // uncatalogued files.
        var candidates: [(page: SavedPage, perSite: Bool)] = []
        var candidateCount = 1
        if entries.isEmpty
            || (migrated && !canSyncCatalog)
            || StartupGuard.isProtected("sites") {
            var candidateDirectories: [(URL, Bool)] =
                [(directory, false)]
            if context.isShared {
                candidateDirectories +=
                    context.siblingIDs.compactMap {
                        siteDirectory(for: $0)
                            .map { ($0, true) }
                    }
            }
            for (candidateDirectory, perSite)
                in candidateDirectories {
                for page in pagesInDirectoryLocked(
                    candidateDirectory)
                where normalizedURLKey(page.pageURL) == key {
                    candidates.append((page, perSite))
                }
            }
            candidateCount = candidates.count
        } else if let entry = entriesByKey[key],
                  let entryBase = catalogFolderName(of: entry),
                  entryBase != base,
                  let duplicate = savedPageLocked(
                      siteDirectory: directory,
                      folderName: entryBase,
                      expectedKey: key) {
            candidates = [(duplicate, false)]
            candidateCount = candidates.count + 1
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
                        + " 候補=\(candidateCount) 同名=\(sameArchiveName || sameMetadataName)"
                        + " 同base=\(sameBase) URL等価=\(urlEqual)"
                        + " 標準パス等価=\(pathEqual) 削除=なし")
                }
                continue
            }
            let removal = removePageFilesLocked(
                page,
                catalogEntries: entries.isEmpty
                    ? nil : entries)
            if removal.succeeded {
                duplicateDeleted += 1
                duplicateBytes += removal.bytes
            } else {
                duplicateFailed += 1
            }
            diagnostic(
                "重複削除 入口=\(origin.rawValue) host=\(host) hash=\(hash)"
                    + " 候補=\(candidateCount) 同名=\(sameArchiveName || sameMetadataName)"
                    + " 同base=\(sameBase) URL等価=\(urlEqual)"
                    + " 標準パス等価=\(pathEqual)"
                    + " 削除=\(removal.succeeded)/\(removal.bytes)"
                    + " perSite=\(candidate.perSite)")
        }

        // Success means the complete pair is still there
        // after every deletion above. The catalogue is only
        // written after that check, never as a substitute.
        // The installed page is identified by its
        // metadata file, the same judgement as the
        // post-install check and the duplicate
        // protection above: when the page data was
        // discarded after extraction the archive file
        // does not exist, and its path alone can differ
        // in form for one and the same page folder,
        // which failed every such save after the text
        // and metadata had in fact been installed.
        // Verified from the installed folder's own
        // metadata alone, never by scanning for a
        // page of this key: a duplicate copy in
        // another folder must not stand in for
        // (or fail) the page just installed.
        let installed = savedPageLocked(
            siteDirectory: directory, folderName: base,
            expectedKey: key)
        let sameInstalledPage = installed.map {
            isSameFile(
                $0.metadataURL, protected: metadataURL,
                base: base)
        } ?? false
        let bodyMatches = installed.map {
            discarding
                ? !$0.hasArchive && $0.hasNovelText
                : fileBytes(archiveURL)
                    == Int64(storedData.count)
        } ?? false
        let textMatches = novelExtraction == nil
            || (installed?.hasNovelText ?? false)
        let metadataExists =
            fileManagerFileExists(metadataURL)
        guard let installed, sameInstalledPage,
              bodyMatches, textMatches, metadataExists
        else {
            return fail(
                "保存後確認 判定[置いたページ=\(installed != nil)"
                    + " 記録の場所同一ファイル=\(sameInstalledPage)"
                    + " 本文=\(bodyMatches)"
                    + " 本文テキスト=\(textMatches)"
                    + " 記録あり=\(metadataExists)"
                    + " 破棄=\(discarding)]")
        }
        // Neighbours point back at this page: an
        // inserted page rewrites the previous page's
        // next and the next page's previous with its
        // own metadata.
        let chainSucceeded = updateChainLinksLocked(
            in: directory, folderName: base,
            catalogEntries: entries,
            catalogIndex: entriesByKey)
        var ownersSucceeded = true
        if context.isShared,
           let registeredURL = context.registeredURL {
            ownersSucceeded = recordOwnersIfNeededLocked(
                in: directory,
                registeredURL: registeredURL,
                adding: context.siblingIDs)
        }
        var catalogAttempted = false
        var catalogSucceeded = false
        if canSyncCatalog {
            catalogAttempted = true
            catalogSucceeded = upsertCatalogLocked(
                context: context, page: installed,
                byteCount: discarding
                    ? 0 : Int64(storedData.count),
                novelTitle: metadata.novelTitle,
                novelChapterHeading:
                    metadata.novelChapterHeading,
                novelPreviousURL: metadata.novelPreviousURL,
                novelNextURL: metadata.novelNextURL,
                hasNovelText: installed.hasNovelText)
        }
        // The page files stand, but a save whose
        // chain record, owners record or catalogue
        // rows could not be updated (or whose older
        // duplicate could not be removed) is not a
        // success: the caller counts it as failed
        // and the next entrance retries, instead of
        // the records silently lagging the files.
        // A catalogue sync deferred because
        // `canSyncCatalog` is false is not a
        // failure; it is the existing rule that the
        // catalogue is rebuilt by a later migration.
        let succeeded = chainSucceeded
            && ownersSucceeded
            && duplicateFailed == 0
            && (!catalogAttempted || catalogSucceeded)
        if diagnosticEnabled {
            let after = diagnosticStateLocked(
                context: context, key: key)
            diagnostic(
                (succeeded ? "保存成功" : "保存失敗")
                    + " 入口=\(origin.rawValue) host=\(host) hash=\(hash)"
                    + (succeeded
                        ? "" : " 理由=記録更新")
                    + " 前[\(before?.text ?? "-")] 後[\(after.text)]"
                    + " 破棄=\(discarding)"
                    + " 重複候補=\(candidateCount) 重複削除=\(duplicateDeleted)/\(duplicateBytes)"
                    + " 重複失敗=\(duplicateFailed) owners=\(ownersSucceeded)"
                    + " 目録更新=\(catalogAttempted)/\(catalogSucceeded)"
                    + " 連鎖=\(chainSucceeded)")
        }
        // A page an update entrance actually
        // saved, with new or changed content,
        // stamps the last-checked date of
        // every registration sharing these
        // saved pages, at the moment it was
        // saved. The stamp stands however the
        // update ends after this page:
        // stopped, timed out or failed on a
        // later page. A save that did not
        // succeed as a whole earns no stamp.
        let checkedSiteIDs: Set<UUID> =
            succeeded
            && origin.stampsLastCheckedOnSave
            && contentChanged
            ? Set(context.siblingIDs) : []
        notifySavedPagesChanged(
            Set(context.siblingIDs),
            increasedSiteIDs: existing == nil
                ? Set(context.siblingIDs) : [],
            checkedSiteIDs: checkedSiteIDs,
            checkedAt: checkedSiteIDs.isEmpty
                ? nil : now)
        if succeeded {
            recordPageDataBreakdownIfNeededLocked(
                origin: origin, host: host, data: data)
        }
        return succeeded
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
        return savedPagesCatalogLocked(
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
                entries.append(catalogEntry(
                    siteID: siteID, page: page))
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
    /// validators, and the extracted novel text when
    /// the page has one). Only complete pages (page
    /// data or extracted text, with metadata) are
    /// listed; an incomplete file is not a usable saved
    /// page and stays for the cleanup confirmation.
    struct BackupPageInfo {
        var siteID: UUID
        var pageURL: URL
        var archiveURL: URL
        var hasArchive: Bool
        var novelTextURL: URL?
        /// The extracted text file alone.
        var novelTextByteCount: Int64 = 0
        /// Kept image files of the text-data folder,
        /// by their img name.
        var novelImages: [(
            fileName: String, url: URL, byteCount: Int64
        )] = []
        var novelTitle: String?
        var novelChapterHeading: String?
        var novelPreviousURL: String?
        var novelNextURL: String?
        var fileName: String
        var savedAt: Date
        var firstSavedAt: Date
        var etag: String?
        var lastModified: String?
        var byteCount: Int64
        var extractedByteCount: Int64
        /// Registered URL of the site this page is shared
        /// under, when known.
        var registeredURL: URL? = nil
        /// The address this page was fetched from, as
        /// recorded beside it (see
        /// `Metadata.sourceURL`); the page URL itself
        /// when no separate record is held.
        var sourceURL: URL? = nil
        var htmlFingerprint: ContentFingerprint? = nil
        var novelTextFingerprint: ContentFingerprint? = nil
        /// See `Metadata.sharedPartsDomain`. The
        /// shared parts themselves never travel
        /// in a backup; only this record does, so
        /// a restored page knows to take the
        /// domain's parts back once they stand
        /// again.
        var sharedPartsDomain: String? = nil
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
                let byteCount = fileByteCount(page.archiveURL)
                let imageFiles = page.hasNovelText
                    ? ((try? FileManager.default
                        .contentsOfDirectory(
                            at: page.textDataDirectoryURL,
                            includingPropertiesForKeys: nil))
                        ?? []).filter {
                            $0.lastPathComponent
                                .hasPrefix("img")
                                && $0.pathExtension.isEmpty
                        }.sorted {
                            $0.lastPathComponent
                                < $1.lastPathComponent
                        }.map {
                            (fileName: $0.lastPathComponent,
                             url: $0,
                             byteCount: fileBytes($0))
                        }
                    : []
                infos.append(BackupPageInfo(
                    siteID: siteID, pageURL: page.pageURL,
                    archiveURL: page.archiveURL,
                    hasArchive: page.hasArchive,
                    novelTextURL: page.hasNovelText
                        ? page.novelTextURL : nil,
                    novelTextByteCount: page.hasNovelText
                        ? fileBytes(page.novelTextURL) : 0,
                    novelImages: imageFiles,
                    novelTitle: page.novelTitle,
                    novelChapterHeading:
                        page.novelChapterHeading,
                    novelPreviousURL: page.novelPreviousURL,
                    novelNextURL: page.novelNextURL,
                    fileName: page.archiveURL.lastPathComponent,
                    savedAt: page.savedAt,
                    firstSavedAt: page.firstSavedAt,
                    etag: page.etag,
                    lastModified: page.lastModified,
                    byteCount: byteCount,
                    extractedByteCount: page.novelBytes,
                    registeredURL: registeredURL,
                    sourceURL: page.sourceURL.flatMap {
                        URL(string: $0)
                    } ?? page.pageURL,
                    htmlFingerprint: page.htmlFingerprint,
                    novelTextFingerprint:
                        page.novelTextFingerprint,
                    sharedPartsDomain:
                        page.sharedPartsDomain))
            }
        }
        var siteIDs: Set<UUID> = []
        for file in files {
            // Site directories.
            if let id = UUID(
                uuidString: file.deletingPathExtension()
                    .lastPathComponent) {
                siteIDs.insert(id)
            }
        }
        for siteID in siteIDs {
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
        // One registration can hold the same page in
        // both a per-site and the shared folder while
        // sharing migration is pending; the newest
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
        /// Nil for a text-only novel page (page data
        /// discarded after extraction).
        var stagedArchiveURL: URL?
        var stagedNovelTextURL: URL? = nil
        /// Staged kept-image files, by img name.
        var stagedNovelImages: [(
            fileName: String, url: URL
        )] = []
        var novelTitle: String? = nil
        var novelChapterHeading: String? = nil
        var novelPreviousURL: String? = nil
        var novelNextURL: String? = nil
        var savedAt: Date
        var firstSavedAt: Date
        var etag: String?
        var lastModified: String?
        var byteCount: Int64
        var extractedByteCount: Int64 = 0
        /// Registered URL of the destination site, when the
        /// caller knows it; otherwise it is read from the
        /// database, which a restore has already committed.
        var registeredURL: URL? = nil
        /// The address this page was fetched from, when
        /// the backup recorded it; nil (a backup from
        /// before the record) restores the page URL as
        /// the fetched-from address, which is what
        /// every current save records.
        var sourceURL: URL? = nil
        var htmlFingerprint: ContentFingerprint? = nil
        var novelTextFingerprint: ContentFingerprint? = nil
        /// See `Metadata.sharedPartsDomain`.
        var sharedPartsDomain: String? = nil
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
        var placed: [(
            page: RestoredSavedPage, base: String,
            hasNovelText: Bool)] = []
        do {
            try fileManager.createDirectory(
                at: newTree, withIntermediateDirectories: true)
            // The newest copy of a duplicate page wins;
            // the winners are then placed in first-saved
            // order, which is the order their page
            // folder numbers record.
            var winners: [String: RestoredSavedPage] = [:]
            for page in restored {
                guard let context = contexts[page.destinationID]
                else { continue }
                let storageKey = context.normalizedRegisteredKey
                    ?? page.destinationID.uuidString
                let key = storageKey + "|"
                    + normalizedURLKey(page.pageURL)
                if let existing = winners[key],
                   existing.savedAt >= page.savedAt {
                    continue
                }
                winners[key] = page
            }
            var nextNumberByStorage: [String: Int] = [:]
            var storageDirs: [URL] = []
            for page in winners.values.sorted(by: {
                if $0.firstSavedAt != $1.firstSavedAt {
                    return $0.firstSavedAt < $1.firstSavedAt
                }
                return normalizedURLKey($0.pageURL)
                    < normalizedURLKey($1.pageURL)
            }) {
                guard let context = contexts[page.destinationID]
                else { continue }
                // A text file that cannot be read, or
                // holds no body, is not recreated. With
                // no page data either, the page holds
                // nothing readable and is not placed.
                let textUsable = page.stagedNovelTextURL
                    .map {
                        readableNovelTextRecord(at: $0)
                            != nil
                    } ?? false
                guard page.stagedArchiveURL != nil
                        || textUsable
                else { continue }
                let storageKey = context.normalizedRegisteredKey
                    ?? page.destinationID.uuidString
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
                if !storageDirs.contains(storageDir) {
                    storageDirs.append(storageDir)
                }
                let number =
                    (nextNumberByStorage[storageKey] ?? 0) + 1
                nextNumberByStorage[storageKey] = number
                let base = String(number)
                let layout = pageLayout(
                    siteDirectory: storageDir, base: base)
                try fileManager.createDirectory(
                    at: layout.savedDataDirectory,
                    withIntermediateDirectories: true)
                if let stagedArchiveURL =
                    page.stagedArchiveURL {
                    try fileManager.copyItem(
                        at: stagedArchiveURL,
                        to: layout.archiveURL)
                }
                if textUsable,
                   let stagedNovelTextURL =
                    page.stagedNovelTextURL,
                   let stagedText =
                    try stagedTextDirectoryLocked(
                        stagedNovelTextURL:
                            stagedNovelTextURL,
                        stagedImages:
                            page.stagedNovelImages,
                        base: base, in: storageDir) {
                    try fileManager.moveItem(
                        at: stagedText,
                        to: layout.textDataDirectory)
                }
                let metadata = Metadata(
                    url: page.pageURL.absoluteString,
                    sourceURL: page.sourceURL?
                        .absoluteString
                        ?? page.pageURL.absoluteString,
                    savedAt: page.savedAt,
                    firstSavedAt: page.firstSavedAt,
                    etag: page.etag,
                    lastModified: page.lastModified,
                    novelTitle: page.novelTitle,
                    novelChapterHeading:
                        page.novelChapterHeading,
                    novelPreviousURL: page.novelPreviousURL,
                    novelNextURL: page.novelNextURL,
                    htmlByteCount:
                        page.htmlFingerprint?.byteCount,
                    htmlHash: page.htmlFingerprint?.hash,
                    novelTextByteCount: textUsable
                        ? page.novelTextFingerprint?
                            .byteCount : nil,
                    novelTextHash: textUsable
                        ? page.novelTextFingerprint?.hash
                        : nil,
                    sharedPartsDomain:
                        page.sharedPartsDomain)
                try JSONEncoder().encode(metadata).write(
                    to: layout.metadataURL,
                    options: .atomic)
                if context.isShared,
                   let registered = context.registeredURL,
                   !recordOwnersLocked(
                        in: storageDir,
                        registeredURL: registered,
                        adding: context.siblingIDs) {
                    // Still building beside the
                    // current tree: failing here
                    // leaves the held pages untouched.
                    throw BackupZipError.writeFailed
                }
                placed.append((page, base, textUsable))
            }
            // The last number used in each storage
            // folder of the new tree, recorded with
            // the pages: deleting every restored page
            // afterwards must not restart numbering
            // from a number the restore already used.
            for storageDir in storageDirs {
                guard recordLastPageFolderNumberLocked(
                    largestPageFolderNumber(
                        in: storageDir),
                    in: storageDir)
                else {
                    throw BackupZipError.writeFailed
                }
            }
            // Chain links from the recorded URLs, once
            // every page of the new tree is in place.
            for storageDir in storageDirs {
                guard refreshChainLinksLocked(
                    in: storageDir)
                else {
                    throw BackupZipError.writeFailed
                }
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
        var catalogSucceeded = true
        if canSyncCatalog {
            catalogSucceeded = CoreDatabase
                .removeSavedPageCatalog(except: [])
            for (page, base, hasNovelText) in placed {
                guard let context = contexts[page.destinationID]
                else { continue }
                for siteID in context.siblingIDs {
                    catalogSucceeded = CoreDatabase
                        .upsertSavedPageCatalog(
                        SavedPageCatalogEntry(
                            siteID: siteID,
                            urlString: page.pageURL
                                .absoluteString,
                            normalizedURL: normalizedURLKey(
                                page.pageURL),
                            fileName: base + ".webarchive",
                            savedAt: page.savedAt,
                            firstSavedAt: page.firstSavedAt,
                            etag: page.etag,
                            lastModified: page.lastModified,
                            byteCount: page.byteCount,
                            extractedByteCount: hasNovelText
                                ? page.extractedByteCount
                                : 0,
                            novelTitle: page.novelTitle,
                            novelChapterHeading:
                                page.novelChapterHeading,
                            novelPreviousURL:
                                page.novelPreviousURL,
                            novelNextURL: page.novelNextURL,
                            hasNovelText: hasNovelText,
                            hasArchive:
                                page.stagedArchiveURL != nil,
                            sourceURLString:
                                page.sourceURL?
                                .absoluteString,
                            htmlByteCount:
                                page.htmlFingerprint?
                                .byteCount,
                            htmlHash:
                                page.htmlFingerprint?.hash,
                            novelTextByteCount:
                                page.novelTextFingerprint?
                                .byteCount,
                            novelTextHash:
                                page.novelTextFingerprint?
                                .hash))
                        && catalogSucceeded
                }
            }
        }
        // Every row was rebuilt (or the sync was
        // deferred over a swapped tree): no cached
        // group stands.
        invalidateCatalogCacheLocked(siteIDs: nil)
        notifySavedPagesChanged(nil)
        // The tree is already swapped in, so this
        // cannot be undone here; it is still not a
        // successful restore while the catalogue
        // does not match the restored pages. A
        // deferred sync (`canSyncCatalog` false)
        // keeps the existing rule and is not a
        // failure.
        if !catalogSucceeded {
            throw BackupZipError.writeFailed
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
        var contexts: [UUID: Context] = [:]
        var existingByStorage: [String: Set<String>] = [:]
        var added = 0
        var recordFailed = false
        for page in restored
        where contexts[page.destinationID] == nil {
            contexts[page.destinationID] = makeContext(
                itemID: page.destinationID,
                registeredURL: page.registeredURL)
        }
        // The newest copy of a duplicate page is the
        // one added; additions then run in first-saved
        // order, which is the order their page folder
        // numbers record.
        var winners: [String: RestoredSavedPage] = [:]
        for page in restored {
            guard let context = contexts[page.destinationID]
            else { continue }
            let storageKey = context.normalizedRegisteredKey
                ?? page.destinationID.uuidString
            let key = storageKey + "|"
                + normalizedURLKey(page.pageURL)
            if let existing = winners[key],
               existing.savedAt >= page.savedAt {
                continue
            }
            winners[key] = page
        }
        for page in winners.values.sorted(by: {
            if $0.firstSavedAt != $1.firstSavedAt {
                return $0.firstSavedAt < $1.firstSavedAt
            }
            return normalizedURLKey($0.pageURL)
                < normalizedURLKey($1.pageURL)
        }) {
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
            // As in replace restore: an unreadable or
            // body-less text file is not recreated, and
            // a page holding neither page data nor a
            // readable body is not added.
            let textUsable = page.stagedNovelTextURL
                .map {
                    readableNovelTextRecord(at: $0) != nil
                } ?? false
            guard page.stagedArchiveURL != nil
                    || textUsable
            else { continue }
            let metadata = Metadata(
                url: page.pageURL.absoluteString,
                sourceURL: page.sourceURL?
                    .absoluteString
                    ?? page.pageURL.absoluteString,
                savedAt: page.savedAt,
                firstSavedAt: page.firstSavedAt,
                etag: page.etag,
                lastModified: page.lastModified,
                novelTitle: page.novelTitle,
                novelChapterHeading:
                    page.novelChapterHeading,
                novelPreviousURL: page.novelPreviousURL,
                novelNextURL: page.novelNextURL,
                htmlByteCount:
                    page.htmlFingerprint?.byteCount,
                htmlHash: page.htmlFingerprint?.hash,
                novelTextByteCount: textUsable
                    ? page.novelTextFingerprint?.byteCount
                    : nil,
                novelTextHash: textUsable
                    ? page.novelTextFingerprint?.hash
                    : nil,
                sharedPartsDomain:
                    page.sharedPartsDomain)
            let installed: SavedPage
            do {
                installed = try installPageCopyLocked(
                    PageInstallRequest(
                        pageURL: page.pageURL,
                        metadata: metadata,
                        archiveSourceURL:
                            page.stagedArchiveURL,
                        textSource: textUsable
                            ? page.stagedNovelTextURL.map {
                                .stagedFile(
                                    $0,
                                    page.stagedNovelImages)
                            } ?? .none
                            : .none,
                        removeNovelText: !textUsable,
                        expectedArchiveBytes:
                            page.stagedArchiveURL == nil
                                ? nil : page.byteCount),
                    in: storageDir, existing: nil)
            } catch {
                diagnostic(
                    "移行 host=\(page.pageURL.host ?? "-") hash=\(shortHash(forKey: key))"
                        + " 種別=追加リストア 移動=0 削除=0 失敗=1")
                throw error
            }
            if context.isShared,
               let registered = context.registeredURL,
               !recordOwnersLocked(
                    in: storageDir, registeredURL: registered,
                    adding: context.siblingIDs) {
                recordFailed = true
            }
            existingByStorage[storageKey]?.insert(key)
            added += 1
            if canSyncCatalog {
                for siteID in context.siblingIDs {
                    recordFailed = !CoreDatabase
                        .upsertSavedPageCatalog(
                        SavedPageCatalogEntry(
                            siteID: siteID,
                            urlString: page.pageURL
                                .absoluteString,
                            normalizedURL: key,
                            fileName: installed.archiveURL
                                .lastPathComponent,
                            savedAt: page.savedAt,
                            firstSavedAt: page.firstSavedAt,
                            etag: page.etag,
                            lastModified: page.lastModified,
                            byteCount: page.byteCount,
                            extractedByteCount:
                                installed.hasNovelText
                                ? page.extractedByteCount
                                : 0,
                            novelTitle: page.novelTitle,
                            novelChapterHeading:
                                page.novelChapterHeading,
                            novelPreviousURL:
                                page.novelPreviousURL,
                            novelNextURL: page.novelNextURL,
                            hasNovelText:
                                installed.hasNovelText,
                            hasArchive: installed.hasArchive,
                            sourceURLString:
                                page.sourceURL?
                                .absoluteString,
                            htmlByteCount:
                                page.htmlFingerprint?
                                .byteCount,
                            htmlHash:
                                page.htmlFingerprint?.hash,
                            novelTextByteCount:
                                page.novelTextFingerprint?
                                .byteCount,
                            novelTextHash:
                                page.novelTextFingerprint?
                                .hash))
                        || recordFailed
                }
            }
        }
        if added > 0 {
            diagnostic(
                "移行 種別=追加リストア 移動=\(added) 削除=0"
                    + " 失敗=\(recordFailed ? 1 : 0)")
        }
        invalidateCatalogCacheLocked(
            siteIDs: Set(contexts.values.flatMap {
                $0.siblingIDs
            }))
        notifySavedPagesChanged(
            Set(restored.map(\.destinationID)))
        // Pages were added, but an owners record or
        // catalogue row that could not be written
        // makes this not a successful restore. A
        // deferred catalogue sync is not a failure.
        if recordFailed {
            throw BackupZipError.writeFailed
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
        guard let match = savedPageLocked(
                context: context, key: expectedKey),
            let data = try? Data(contentsOf: match.archiveURL),
            !data.isEmpty
        else { return nil }
        // A lightened page takes its domain's
        // shared parts back here, in the one
        // reading entrance every display and
        // extraction goes through. The domain
        // stands in the page's own metadata,
        // never in the catalogue row alone.
        let domain = match.sharedPartsDomain
            ?? readMetadata(at: match.metadataURL)?
                .sharedPartsDomain
        guard let domain else {
            return (data, match.pageURL)
        }
        return (
            combinedPageDataLocked(
                data: data, domain: domain),
            match.pageURL)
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
        return savedPageLocked(
            context: context, key: key) != nil
    }

    /// Complete-file state for one page. A catalogue row
    /// without a complete page (page data or extracted
    /// novel text, with metadata) is not complete
    /// and must be fetched again on the next update.
    static func savedPageState(
        itemID: UUID, registeredURL: URL?, pageURL: URL
    ) -> SavedPageState {
        lock.lock()
        defer { lock.unlock() }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        let key = normalizedURLKey(pageURL)
        guard let page = savedPageLocked(
            context: context, key: key)
        else { return SavedPageState() }
        return SavedPageState(
            isComplete: true,
            savedAt: page.savedAt,
            byteCount: page.hasArchive
                ? fileBytes(page.archiveURL) : 0,
            fileName: page.archiveURL.lastPathComponent,
            hasArchive: page.hasArchive,
            hasNovelText: page.hasNovelText)
    }

    static func hasSavedPage(itemID: UUID, pageURL: URL) -> Bool {
        hasSavedPage(
            itemID: itemID, registeredURL: nil, pageURL: pageURL)
    }

    /// The address this saved page was fetched from
    /// on the http site, as recorded page by page at
    /// save time: the address to fetch again for
    /// HTML再取得, held even when the page data was
    /// deleted and only the extracted text remains.
    /// A page that is not saved, or whose record
    /// predates the fetched-from record, answers
    /// `pageURL` itself, which is what every current
    /// save records as the fetched-from address.
    static func sourceURL(
        itemID: UUID, registeredURL: URL?, pageURL: URL
    ) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        let key = normalizedURLKey(pageURL)
        // The fetched-from address stands in the
        // catalogue row; a row from before it was
        // catalogued carries none, and that page's
        // own metadata file is read instead.
        guard let page = savedPageLocked(
            context: context, key: key)
        else { return pageURL }
        if let source = page.sourceURL {
            return URL(string: source) ?? page.pageURL
        }
        let recorded = savedPageLocked(
            context: context, key: key,
            readingMetadata: true)
        return recorded?.sourceURL
            .flatMap { URL(string: $0) }
            ?? page.pageURL
    }

    /// What one saved page holds for the unified
    /// novel update's comparison: whether the page
    /// data and the extracted text are held, and
    /// the size/hash records calculated when they
    /// were saved. A fingerprint is nil only for a
    /// page saved before the records existed.
    struct ContentFingerprintState: Equatable {
        var hasArchive = false
        var hasNovelText = false
        var html: ContentFingerprint?
        var novelText: ContentFingerprint?
    }

    static func contentFingerprintState(
        itemID: UUID, registeredURL: URL?, pageURL: URL
    ) -> ContentFingerprintState? {
        lock.lock()
        defer { lock.unlock() }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        let key = normalizedURLKey(pageURL)
        // The size/hash records stand in the
        // catalogue row; a row from before they
        // were catalogued carries neither, and
        // that page's own metadata file is read
        // instead.
        guard var page = savedPageLocked(
            context: context, key: key)
        else { return nil }
        if (page.hasArchive && page.htmlFingerprint == nil)
            || (page.hasNovelText
                && page.novelTextFingerprint == nil),
           let recorded = savedPageLocked(
               context: context, key: key,
               readingMetadata: true) {
            page = recorded
        }
        return ContentFingerprintState(
            hasArchive: page.hasArchive,
            hasNovelText: page.hasNovelText,
            html: page.htmlFingerprint,
            novelText: page.novelTextFingerprint)
    }

    /// Stores size/hash records calculated from the
    /// files already held, for a page saved before
    /// the records existed. Only the records passed
    /// in are written; the page data, the extracted
    /// text and every other metadata field stay as
    /// they are. This is the one first calculation;
    /// later checks read the stored records.
    @discardableResult
    static func storeContentFingerprints(
        itemID: UUID, registeredURL: URL?, pageURL: URL,
        html: ContentFingerprint?,
        novelText: ContentFingerprint?,
        token: SaveToken? = nil
    ) -> Bool {
        guard html != nil || novelText != nil else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        // A removal since the operation began
        // discards this record too: it must not
        // write into a page that was cleared (or
        // cleared and saved again) meanwhile.
        if let token,
           token.generation != clearGeneration {
            return false
        }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        let key = normalizedURLKey(pageURL)
        guard let page = savedPageLocked(
            context: context, key: key,
            readingMetadata: true)
        else { return false }
        var metadata = metadata(of: page)
        if let html {
            metadata.htmlByteCount = html.byteCount
            metadata.htmlHash = html.hash
        }
        if let novelText {
            metadata.novelTextByteCount =
                novelText.byteCount
            metadata.novelTextHash = novelText.hash
        }
        guard writeMetadataLocked(
            metadata, to: page.metadataURL)
        else { return false }
        if canSyncCatalog {
            return upsertCatalogLocked(
                context: context, page: page,
                htmlFingerprint: metadata.htmlByteCount
                    .flatMap { byteCount in
                        metadata.htmlHash.map {
                            ContentFingerprint(
                                byteCount: byteCount,
                                hash: $0)
                        }
                    },
                novelTextFingerprint:
                    metadata.novelTextByteCount
                    .flatMap { byteCount in
                        metadata.novelTextHash.map {
                            ContentFingerprint(
                                byteCount: byteCount,
                                hash: $0)
                        }
                    })
        }
        // Deferred catalogue sync is not a failure.
        return true
    }

    /// Main-resource HTML of a saved page, for next-link lookup and
    /// unchanged comparison during prefetch. A text-only
    /// page has no page data left, so no HTML.
    static func savedHTML(
        itemID: UUID, registeredURL: URL?, pageURL: URL
    ) -> String? {
        guard let saved = load(
            itemID: itemID, registeredURL: registeredURL,
            expectedURL: pageURL),
            normalizedURLKey(saved.pageURL)
                == normalizedURLKey(pageURL)
        else { return nil }
        NovelPerformanceCounters
            .recordHTMLExtraction()
        return mainResourceHTML(from: saved.data)
    }

    /// The one place page data becomes its main
    /// resource HTML, honouring the declared text
    /// encoding. Every caller that holds archive data
    /// (display fallback, extraction, link lookup)
    /// goes through here.
    static func mainResourceHTML(from data: Data) -> String? {
        guard let plist = try? PropertyListSerialization
                .propertyList(
                    from: data, options: [], format: nil),
              let archive = plist as? [String: Any],
              let main = archive["WebMainResource"]
                as? [String: Any],
              let htmlData = main["WebResourceData"] as? Data,
              let mime = main["WebResourceMIMEType"]
                as? String,
              mime.lowercased() == "text/html"
                || mime.lowercased()
                    == "application/xhtml+xml"
        else { return nil }
        let encodingName = (main[
            "WebResourceTextEncodingName"] as? String)?
            .lowercased()
        if encodingName == "utf-8"
            || encodingName == nil {
            return String(decoding: htmlData, as: UTF8.self)
        }
        let cfEncoding = CFStringConvertIANACharSetNameToEncoding(
            encodingName! as CFString)
        if cfEncoding != kCFStringEncodingInvalidId {
            let nsEncoding = CFStringConvertEncodingToNSStringEncoding(
                cfEncoding)
            if let text = String(
                data: htmlData,
                encoding: String.Encoding(
                    rawValue: nsEncoding)) {
                return text
            }
        }
        return String(decoding: htmlData, as: UTF8.self)
    }

    /// Image resources held in page data, keyed by
    /// their resolved URL, for novel body extraction.
    static func archiveImageResources(
        from data: Data
    ) -> [String: (data: Data, mimeType: String?)] {
        // Subresources only, one frame deep, as
        // before: the shared archive walk with the
        // main resources left out.
        guard let parts = archiveResources(
            from: data, includeMainResources: false,
            maxFrameDepth: 1)
        else { return [:] }
        var resources: [String: (data: Data, mimeType: String?)] = [:]
        for part in parts {
            guard let url = part.urlString,
                  !part.data.isEmpty,
                  part.mimeType?.hasPrefix("image/")
                      == true,
                  let parsed = URL(string: url)
            else { continue }
            // Same key the extraction side looks up, so
            // host case, a default port or a fragment
            // cannot split one image into two keys.
            resources[normalizedURLKey(parsed)] =
                (part.data, part.mimeType)
        }
        return resources
    }

    /// Extracted novel body text held for this exact
    /// page, when the save extracted one.
    /// Decoded body-text records kept for repeat
    /// display entrances, keyed by the record
    /// file's path with its modification date
    /// and size: a rewritten record misses and
    /// is read again, so a stale text is never
    /// shown from here. Guarded by `lock`, like
    /// every other store state.
    private static var novelTextCache:
        [String: (modified: Date, bytes: Int64,
                  record: NovelExtractedPage)] = [:]
    private static var novelTextCacheOrder:
        [String] = []

    static func loadNovelText(
        itemID: UUID, registeredURL: URL?, pageURL: URL
    ) -> NovelExtractedPage? {
        MainStallDiagnostic.note("本文読み込み")
        lock.lock()
        defer { lock.unlock() }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        let key = normalizedURLKey(pageURL)
        guard let page = savedPageLocked(
                context: context, key: key),
            page.hasNovelText
        else { return nil }
        let cacheKey = page.novelTextURL.path
        let attributes = try? FileManager.default
            .attributesOfItem(atPath: cacheKey)
        let modified = attributes?[
            .modificationDate] as? Date
        let bytes = (attributes?[.size]
            as? NSNumber)?.int64Value
        if let modified, let bytes,
           let cached = novelTextCache[cacheKey],
           cached.modified == modified,
           cached.bytes == bytes {
            return cached.record
        }
        guard let data = try? Data(
                contentsOf: page.novelTextURL),
            var record = try? JSONDecoder().decode(
                NovelExtractedPage.self, from: data)
        else { return nil }
        // Image bytes live in the img files beside
        // the record; fold them back in for display.
        // A record from an older backup may still
        // embed them, which is used as it is.
        for index in record.blocks.indices
        where record.blocks[index].kind == "image"
            && (record.blocks[index].imageDataBase64
                ?? "").isEmpty {
            guard let fileName = record.blocks[index]
                    .imageFileName,
                  let bytes = try? Data(
                    contentsOf: page.textDataDirectoryURL
                        .appendingPathComponent(fileName)),
                  !bytes.isEmpty
            else { continue }
            record.blocks[index].imageDataBase64 =
                bytes.base64EncodedString()
        }
        if let modified, let bytes {
            if novelTextCache[cacheKey] == nil {
                novelTextCacheOrder.append(cacheKey)
                while novelTextCacheOrder.count > 8 {
                    novelTextCache.removeValue(
                        forKey:
                            novelTextCacheOrder
                            .removeFirst())
                }
            }
            novelTextCache[cacheKey] = (
                modified: modified, bytes: bytes,
                record: record)
        }
        return record
    }

    /// One held page whose page data could go while
    /// its extracted text stays: both are held.
    struct ExtractedHTMLPage {
        var url: URL
        var archiveURL: URL
        var savedAt: Date
        /// Page-data (saved-data folder) bytes: what
        /// deleting it frees.
        var bytes: Int64
    }

    /// Every held page of a registration holding both
    /// page data and an extracted text file, in
    /// first-saved order. Registrations sharing the
    /// same registered URL share these pages, so the
    /// caller lists a shared group once, under any
    /// one of its registrations. Whether the page's
    /// domain discards page data after extraction is
    /// the caller's judgement, per page.
    static func extractedHTMLPages(
        itemID: UUID, registeredURL: URL?
    ) -> [ExtractedHTMLPage] {
        lock.lock()
        defer { lock.unlock() }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        return savedPagesLocked(context)
            .filter { $0.hasArchive && $0.hasNovelText }
            .map { page in
                ExtractedHTMLPage(
                    url: page.pageURL,
                    archiveURL: page.archiveURL,
                    savedAt: page.savedAt,
                    bytes: directoryBytes(
                        page.archiveURL
                            .deletingLastPathComponent()))
            }
    }

    /// Deletes only the saved-data folder of the
    /// named pages, keeping the text data and the
    /// metadata (validators included). A page with
    /// no extracted text would be left incomplete,
    /// so only pages holding text lose their saved
    /// data this way; deleting the page whole stays
    /// `removePages`.
    @discardableResult
    static func removeSavedDataOnly(
        itemID: UUID, registeredURL: URL?,
        pageURLs: [URL], caller: String = "不明"
    ) -> RemovalResult {
        lock.lock()
        defer { lock.unlock() }
        // A removal like every other: a save still
        // in flight from before it must not put
        // the page data back afterwards.
        bumpClearGenerationLocked()
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        // Candidates come from the catalogue rows
        // read once, but each page is verified
        // against its own metadata file and the
        // standing page data / extracted text
        // before anything is deleted: deletion is
        // never judged by the catalogue alone. A
        // group with no rows falls back to the
        // folder scan inside the lookup.
        migrateToSharedLocked(context)
        let catalog = cachedCatalogLocked(context)
        var result = RemovalResult()
        var changedPages: [SavedPage] = []
        for pageURL in pageURLs {
            let key = normalizedURLKey(pageURL)
            guard let page = savedPageLocked(
                    context: context, key: key,
                    readingMetadata: true,
                    catalogEntries: catalog.entries,
                    catalogIndex: catalog.byKey),
                  page.hasArchive, page.hasNovelText
            else { continue }
            let savedDataDirectory = page.archiveURL
                .deletingLastPathComponent()
            let bytes = directoryBytes(savedDataDirectory)
            let removal = removeFileLocked(
                savedDataDirectory)
            result.fileRemovalSucceeded =
                result.fileRemovalSucceeded
                && removal.succeeded
            if removal.succeeded {
                result.removedBytes += bytes
                result.removedFileCount += 1
                changedPages.append(page)
            }
            diagnostic(
                "保存データだけ削除 呼び出し元=\(caller)"
                    + " host=\(pageURL.host ?? "-")"
                    + " hash=\(shortHash(forKey: key))"
                    + " 削除=\(removal.succeeded)/\(bytes)")
        }
        if !changedPages.isEmpty, canSyncCatalog {
            // Only the changed pages' rows move
            // (page data bytes to none); syncing
            // every page here scanned the whole
            // site folder on each cleanup. A row
            // that could not be updated is reported
            // in the result, not counted as removed.
            result.catalogRemovalAttempted = true
            result.catalogRemovalSucceeded = true
            for page in changedPages {
                result.catalogRemovalSucceeded =
                    upsertCatalogLocked(
                        context: context, page: page,
                        byteCount: 0, hasArchive: false)
                    && result.catalogRemovalSucceeded
            }
        }
        if !changedPages.isEmpty {
            NovelExtractionQueueStore.removePages(
                siteIDs: Set(context.siblingIDs),
                pageURLs: changedPages.map(\.pageURL))
        }
        notifySavedPagesChanged(Set(context.siblingIDs))
        return result
    }

    /// Replaces one page's text-data folder with a
    /// fresh extraction, leaving its saved data and
    /// metadata validators exactly as they are.
    /// This is re-extraction from the held saved
    /// data: the caller extracted from the archive
    /// already on disk, so nothing is fetched.
    @discardableResult
    static func replaceNovelText(
        itemID: UUID, registeredURL: URL?,
        pageURL: URL, record: NovelExtractedPage,
        linkRecord: RecordedNovelLinks? = nil,
        expectedHTMLFingerprint: ContentFingerprint? = nil,
        discardPageData: Bool = false,
        token: SaveToken? = nil
    ) -> Bool {
        // A body-less record is never written: the
        // held text (if any) stays as it is.
        guard record.hasBodyText else { return false }
        lock.lock()
        defer { lock.unlock() }
        // Extraction that began before a removal
        // must not put text (or a page-data
        // discard) back onto a cleared page.
        if let token,
           token.generation != clearGeneration {
            return false
        }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        let key = normalizedURLKey(pageURL)
        migrateToSharedLocked(context)
        let catalog = cachedCatalogLocked(context)
        guard let page = savedPageLocked(
                context: context, key: key,
                readingMetadata: true,
                catalogEntries: catalog.entries,
                catalogIndex: catalog.byKey),
            let siteDirectory = context.storageDirectory
        else { return false }
        // Identity, judged under the same lock as
        // the install and the discard below: the
        // extraction was made from one archive, and
        // a newer save that landed meanwhile is
        // neither overwritten by this older text
        // nor deleted as if it were the extracted
        // page data.
        if let expectedHTMLFingerprint {
            guard page.hasArchive,
                  let currentData = try? Data(
                      contentsOf: page.archiveURL),
                  htmlFingerprint(
                      archiveData: currentData)
                      == expectedHTMLFingerprint
            else { return false }
        }
        let base = page.pageDirectoryURL
            .lastPathComponent
        var metadata = metadata(of: page)
        metadata.novelTitle = record.title
            ?? linkRecord?.title ?? page.novelTitle
        metadata.novelChapterHeading =
            record.chapterHeading
            ?? linkRecord?.chapterHeading
            ?? page.novelChapterHeading
        metadata.novelPreviousURL =
            record.previousURLString
            ?? linkRecord?.previousURL?.absoluteString
            ?? page.novelPreviousURL
        metadata.novelNextURL = record.nextURLString
            ?? linkRecord?.nextURL?.absoluteString
            ?? page.novelNextURL
        NovelPerformanceCounters
            .recordFingerprintCalculation()
        let fingerprint = novelTextFingerprint(record)
        metadata.novelTextByteCount =
            fingerprint?.byteCount
        metadata.novelTextHash = fingerprint?.hash
        let stagedMetadata = siteDirectory
            .appendingPathComponent(
                ".saved-page-staged-\(UUID().uuidString).json")
        var stagedTextDirectory: URL?
        defer {
            try? FileManager.default.removeItem(
                at: stagedMetadata)
            if let stagedTextDirectory {
                try? FileManager.default.removeItem(
                    at: stagedTextDirectory)
            }
        }
        do {
            stagedTextDirectory =
                try stagedTextDirectoryLocked(
                    record: record, base: base,
                    in: siteDirectory)
            try JSONEncoder().encode(metadata).write(
                to: stagedMetadata, options: .atomic)
            // The archive is put back as itself: stage
            // a copy so the install verification sees
            // the same page data it replaces.
            var stagedArchive: URL?
            defer {
                if let stagedArchive {
                    try? FileManager.default.removeItem(
                        at: stagedArchive)
                }
            }
            if page.hasArchive, !discardPageData {
                let copy = siteDirectory
                    .appendingPathComponent(
                        ".saved-page-staged-\(UUID().uuidString).webarchive")
                try FileManager.default.copyItem(
                    at: page.archiveURL, to: copy)
                stagedArchive = copy
            }
            try installPairLocked(
                stagedArchive: stagedArchive,
                stagedMetadata: stagedMetadata,
                stagedTextDirectory: stagedTextDirectory,
                destinationArchive: page.archiveURL,
                destinationMetadata: page.metadataURL,
                expectedKey: key,
                expectedArchiveBytes: page.hasArchive
                        && !discardPageData
                    ? fileBytes(page.archiveURL) : nil)
        } catch {
            return false
        }
        // The fresh extraction may name different
        // neighbours (an inserted page): point them
        // back at this page.
        var succeeded = updateChainLinksLocked(
            in: siteDirectory, folderName: base,
            catalogEntries: catalog.entries,
            catalogIndex: catalog.byKey)
        if context.isShared,
           let registered = context.registeredURL {
            succeeded = recordOwnersIfNeededLocked(
                in: siteDirectory,
                registeredURL: registered,
                adding: context.siblingIDs)
                && succeeded
        }
        if canSyncCatalog {
            // Only this page's catalogue row changes;
            // syncing every page here scanned the whole
            // site folder on each extraction.
            succeeded = upsertCatalogLocked(
                context: context, page: page,
                byteCount: page.hasArchive
                        && !discardPageData
                    ? fileBytes(page.archiveURL) : 0,
                novelTitle: metadata.novelTitle,
                novelChapterHeading:
                    metadata.novelChapterHeading,
                novelPreviousURL: metadata.novelPreviousURL,
                novelNextURL: metadata.novelNextURL,
                hasNovelText: true,
                hasArchive: page.hasArchive
                    && !discardPageData,
                novelTextFingerprint: fingerprint)
                && succeeded
        }
        notifySavedPagesChanged(Set(context.siblingIDs))
        // The text stands, but a chain, owners or
        // catalogue record that could not be
        // updated is not a successful extraction.
        // A deferred catalogue sync is not a
        // failure.
        return succeeded
    }

    /// Title and previous/next URLs recorded at save
    /// time for this exact page. Nil when the page is
    /// not saved or carries no record (saved before
    /// extraction, or extraction found nothing);
    /// callers then fall back to parsing the page.
    static func recordedNovelLinks(
        itemID: UUID, registeredURL: URL?, pageURL: URL
    ) -> RecordedNovelLinks? {
        lock.lock()
        defer { lock.unlock() }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        let key = normalizedURLKey(pageURL)
        guard let page = savedPageLocked(
                context: context, key: key),
            page.novelTitle != nil
                || page.novelChapterHeading != nil
                || page.novelPreviousURL != nil
                || page.novelNextURL != nil
                || page.hasNovelText
        else { return nil }
        return RecordedNovelLinks(
            pageURL: page.pageURL,
            title: page.novelTitle,
            chapterHeading: page.novelChapterHeading,
            previousURL: page.novelPreviousURL.flatMap {
                URL(string: $0)
            },
            nextURL: page.novelNextURL.flatMap {
                URL(string: $0)
            },
            hasNovelText: page.hasNovelText)
    }

    /// Every saved page of a site with its recorded
    /// title/previous/next, for building the episode
    /// chain and the saved-episodes contents without
    /// parsing each page again. Pages carrying no
    /// record yet are included with empty fields, so
    /// callers can tell saved-but-not-extracted from
    /// not saved at all.
    static func recordedNovelLinks(
        itemID: UUID, registeredURL: URL?
    ) -> [RecordedNovelLinks] {
        lock.lock()
        defer { lock.unlock() }
        let context = makeContext(
            itemID: itemID, registeredURL: registeredURL)
        return savedPagesCatalogLocked(context).map { page in
            RecordedNovelLinks(
                pageURL: page.pageURL,
                title: page.novelTitle,
                chapterHeading: page.novelChapterHeading,
                previousURL: page.novelPreviousURL.flatMap {
                    URL(string: $0)
                },
                nextURL: page.novelNextURL.flatMap {
                    URL(string: $0)
                },
                hasNovelText: page.hasNovelText)
        }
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
    /// Returns whether every page and record was
    /// handed over; a catalogue or owners record
    /// that could not be written is a failure, not
    /// a successful handover. A deferred catalogue
    /// sync (`canSyncCatalog` false) is not.
    @discardableResult
    static func transferSavedPages(
        from sourceID: UUID, to destinationID: UUID
    ) -> Bool {
        guard sourceID != destinationID else { return true }
        lock.lock()
        defer { lock.unlock() }
        let source = makeContext(itemID: sourceID, registeredURL: nil)
        let destination = makeContext(
            itemID: destinationID, registeredURL: nil)
        let pages = savedPagesLocked(source)
        guard !pages.isEmpty else { return true }
        if source.isShared, destination.isShared,
           source.normalizedRegisteredKey
            == destination.normalizedRegisteredKey {
            var succeeded = true
            if canSyncCatalog {
                succeeded = syncCatalogLocked(
                    context: destination, pages: pages)
            }
            invalidateCatalogCacheLocked(
                siteIDs: [sourceID, destinationID])
            notifySavedPagesChanged(
                Set([sourceID, destinationID]))
            return succeeded
        }
        guard let destinationDir = destination.storageDirectory
        else { return false }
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
            do {
                var metadata = metadata(of: page)
                // Folder links name folders of the
                // source site folder; they are filled in
                // again for the destination by the
                // install.
                metadata.previousPageFolder = nil
                metadata.nextPageFolder = nil
                let installed = try installPageCopyLocked(
                    PageInstallRequest(
                        pageURL: page.pageURL,
                        metadata: metadata,
                        archiveSourceURL: page.hasArchive
                            ? page.archiveURL : nil,
                        textSource: page.hasNovelText
                            ? .copyFolder(page) : .none,
                        removeNovelText: !page.hasNovelText,
                        expectedArchiveBytes:
                            page.hasArchive
                                ? fileBytes(page.archiveURL)
                                : nil),
                    in: destinationDir, existing: nil)
                if source.isShared {
                    copied.append(installed)
                } else {
                    if removePageFilesLocked(page).succeeded {
                        moved.append(installed)
                    } else {
                        failed += 1
                        copied.append(installed)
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
        var succeeded = failed == 0
        if destination.isShared,
           let registered = destination.registeredURL,
           !(moved.isEmpty && copied.isEmpty) {
            succeeded = recordOwnersLocked(
                in: destinationDir, registeredURL: registered,
                adding: destination.siblingIDs)
                && succeeded
        }
        if canSyncCatalog {
            if !moved.isEmpty {
                succeeded = CoreDatabase
                    .removeSavedPageCatalog(
                        siteID: sourceID,
                        normalizedURLs: moved.map {
                            normalizedURLKey($0.pageURL)
                        })
                    && succeeded
            }
            succeeded = syncCatalogLocked(
                context: destination,
                pages: moved + copied) && succeeded
        }
        // The source rows removed above and the
        // destination rows written are both
        // catalogue writes no cached group may
        // keep serving from before.
        invalidateCatalogCacheLocked(
            siteIDs: [sourceID, destinationID])
        notifySavedPagesChanged(
            Set([sourceID, destinationID]))
        return succeeded
    }

    /// Rewrites a shared directory's owners record to
    /// exactly these registrations. Caller must hold
    /// the lock. Returns whether the record was
    /// written.
    @discardableResult
    private static func writeOwnersLocked(
        in directory: URL, registeredURL: URL,
        siteIDs: [UUID]
    ) -> Bool {
        let owners = SharedOwners(
            registeredURL: registeredURL.absoluteString,
            siteIDs: siteIDs.map(\.uuidString).sorted())
        guard let encoded = try? JSONEncoder()
                .encode(owners)
        else { return false }
        do {
            try encoded.write(
                to: ownersURL(in: directory),
                options: .atomic)
            return true
        } catch {
            return false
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
                var metadata = metadata(of: page)
                metadata.sourceURL = page.sourceURL
                    ?? destinationByKey[key]?.sourceURL
                    ?? page.pageURL.absoluteString
                metadata.firstSavedAt = min(
                    page.firstSavedAt,
                    destinationByKey[key]?.firstSavedAt
                        ?? page.firstSavedAt)
                metadata.etag = page.etag
                    ?? destinationByKey[key]?.etag
                metadata.lastModified = page.lastModified
                    ?? destinationByKey[key]?.lastModified
                metadata.novelTitle = page.novelTitle
                    ?? destinationByKey[key]?.novelTitle
                metadata.novelChapterHeading =
                    page.novelChapterHeading
                    ?? destinationByKey[key]?
                        .novelChapterHeading
                metadata.novelPreviousURL =
                    page.novelPreviousURL
                    ?? destinationByKey[key]?
                        .novelPreviousURL
                metadata.novelNextURL = page.novelNextURL
                    ?? destinationByKey[key]?.novelNextURL
                // Folder links name folders of the old
                // site folder; the install fills them
                // in again for the new one.
                metadata.previousPageFolder = nil
                metadata.nextPageFolder = nil
                let placed = try installPageCopyLocked(
                    PageInstallRequest(
                        pageURL: page.pageURL,
                        metadata: metadata,
                        archiveSourceURL: page.hasArchive
                            ? page.archiveURL : nil,
                        textSource: page.hasNovelText
                            ? .copyFolder(page) : .none,
                        removeNovelText: !page.hasNovelText,
                        expectedArchiveBytes:
                            page.hasArchive
                                ? fileBytes(page.archiveURL)
                                : nil),
                    in: destinationDir,
                    existing: destinationByKey[key])
                destinationByKey[key] = placed
                carried.append(placed)
            } catch {
                failed += 1
            }
        }
        var recordSucceeded = true
        if !carried.isEmpty,
           FileManager.default.fileExists(
               atPath: destinationDir.path) {
            recordSucceeded = recordOwnersLocked(
                in: destinationDir, registeredURL: newURL,
                adding: destination.siblingIDs)
        }
        if canSyncCatalog, !carried.isEmpty {
            recordSucceeded = syncCatalogLocked(
                context: destination, pages: carried)
                && recordSucceeded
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
                    if !removePageFilesLocked(page)
                        .succeeded {
                        failed += 1
                    }
                }
                // Incomplete pairs stay, owners record
                // included, for the cleanup confirmation:
                // only the complete pages carried over go.
                if let remaining = try? FileManager.default
                    .contentsOfDirectory(
                        atPath: sourceDir.path),
                   remaining.allSatisfy({
                       $0 == "shared-owners.json"
                           || $0
                               == lastPageFolderNumberFileName
                   }) {
                    // Only the owners record and the
                    // number record are left; numbering
                    // for these pages now lives in the
                    // new site folder.
                    if !removeFileLocked(
                        ownersURL(in: sourceDir))
                        .succeeded {
                        failed += 1
                    }
                    if !removeFileLocked(
                        lastPageFolderNumberURL(
                            in: sourceDir))
                        .succeeded {
                        failed += 1
                    }
                    do {
                        try FileManager.default.removeItem(
                            at: sourceDir)
                    } catch {
                        failed += 1
                    }
                }
            } else if FileManager.default.fileExists(
                atPath: sourceDir.path) {
                recordSucceeded = writeOwnersLocked(
                    in: sourceDir, registeredURL: oldURL,
                    siteIDs: otherOwners)
                    && recordSucceeded
            }
        }
        diagnostic(
            "移行 種別=基準付け替え 移動=\(carried.count)"
                + " 失敗=\(failed)"
                + " sibling=\(source.siblingIDs.count)"
                + "→\(destination.siblingIDs.count)")
        invalidateCatalogCacheLocked(
            siteIDs: Set(source.siblingIDs
                + destination.siblingIDs))
        notifySavedPagesChanged(Set([itemID]))
        return failed == 0 && recordSucceeded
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
        // A removal like every other: a save still
        // in flight from before it must not put a
        // removed page back afterwards.
        bumpClearGenerationLocked()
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
        // Catalogue rows read once for the
        // expected-state judgement and the
        // diagnostic state; the deletion itself
        // below still scans the folders, so a
        // page no row names is deleted too and
        // nothing is deleted by the catalogue
        // alone.
        migrateToSharedLocked(context)
        let catalog = cachedCatalogLocked(context)
        let entries = catalog.entries
        for pageURL in pageURLs {
            let key = normalizedURLKey(pageURL)
            let before = diagnosticEnabled
                ? diagnosticStateLocked(
                    context: context, key: key,
                    catalogEntries: entries,
                    catalogIndex: catalog.byKey)
                : nil
            if let expectedState {
                let current = savedPageLocked(
                    context: context, key: key,
                    catalogEntries: entries,
                    catalogIndex: catalog.byKey)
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
                            + " 理由=保存版が変わった 前[\(before?.text ?? "-")]"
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
                    // Identity by the metadata file,
                    // as everywhere else: the page
                    // data may have been discarded.
                    let identity = page.metadataURL
                        .resolvingSymlinksInPath().path
                    guard seen.insert(identity).inserted else { continue }
                    let fileCount = directoryFileCount(
                        page.pageDirectoryURL)
                    let removal = removePageFilesLocked(page)
                    result.fileRemovalSucceeded =
                        result.fileRemovalSucceeded
                        && removal.succeeded
                    if removal.succeeded {
                        result.removedFileCount += fileCount
                        result.removedBytes += removal.bytes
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
                // The rows are gone (or partly gone,
                // when one removal failed): no cached
                // group may keep serving them, and
                // the diagnostic state below reads
                // the catalogue as it now stands.
                invalidateCatalogCacheLocked(
                    siteIDs: Set(catalogSiteIDs))
            }
            result.catalogRemovalSucceeded =
                result.catalogRemovalAttempted
                && allCatalogSucceeded
            if diagnosticEnabled {
                let after = diagnosticStateLocked(
                    context: context, key: key)
                diagnostic(
                    "削除 呼び出し元=\(caller) host=\(pageURL.host ?? "-")"
                        + " hash=\(shortHash(forKey: key)) 前[\(before?.text ?? "-")] 後[\(after.text)]"
                        + " ファイル削除=\(result.fileRemovalSucceeded)"
                        + " 目録削除=\(catalogAttempted)/\(catalogSucceeded)"
                        + " sibling=\(context.siblingIDs.count)"
                        + " 範囲=\(deletesBody ? "全登録" : "切り離し")")
            }
        }
        NovelExtractionQueueStore.removePages(
            siteIDs: Set(catalogSiteIDs),
            pageURLs: pageURLs)
        notifySavedPagesChanged(Set(context.siblingIDs))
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
        // Counts for the diagnostic line alone,
        // calculated only while recording is on.
        let beforePages = diagnosticEnabled
            ? savedPagesLocked(context).count : 0
        let beforeCatalog = diagnosticEnabled
            ? catalogRowCountLocked(siteID: itemID)
            : 0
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
        if result.catalogRemovalAttempted {
            invalidateCatalogCacheLocked(
                siteIDs: Set(allOwnerIDs))
        }
        if scope == .deleteForAllRegistrations {
            SavedPagePendingStore.removeForSites(
                Set(allOwnerIDs))
            NovelExtractionQueueStore.removeForSites(
                Set(allOwnerIDs))
        }
        let afterPages = diagnosticEnabled
            ? savedPagesLocked(context).count : 0
        let afterCatalog = diagnosticEnabled
            ? catalogRowCountLocked(siteID: itemID)
            : 0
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
        notifySavedPagesChanged(Set(context.siblingIDs))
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
        // The database layer has already removed
        // this site's catalogue rows with the site:
        // a cached group naming it holds rows the
        // database no longer has.
        invalidateCatalogCacheLocked(siteIDs: [itemID])
        var result = RemovalResult()
        func removeTree(_ url: URL?) {
            guard let url,
                  FileManager.default.fileExists(atPath: url.path)
            else { return }
            let bytes = recursiveFileStats(under: url).bytes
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
        NovelExtractionQueueStore.removeForSites([itemID])
        notifySavedPagesChanged([itemID])
        return result
    }

    /// Removes everything in a site folder except
    /// the last-used page folder number record (and,
    /// for a shared folder, the owners record beside
    /// it): deleting every page of a site leaves the
    /// record, so numbering continues where it left
    /// off when the site is saved again, and the
    /// owners record keeps the remaining folder
    /// attributed to its registrations in the
    /// storage breakdown and out of the cleanup
    /// confirmation while they exist. A folder with
    /// no numbering history at all (no record and no
    /// numbered page folder) goes whole, exactly as
    /// before the record existed. Caller must hold
    /// the lock.
    private static func removeSiteFolderContentsLocked(
        _ directory: URL?, keepingOwners: Bool
    ) -> (succeeded: Bool, bytes: Int64, count: Int) {
        guard let directory,
              FileManager.default.fileExists(
                  atPath: directory.path)
        else { return (true, 0, 0) }
        let largest = largestPageFolderNumber(
            in: directory)
        var numberRecordSucceeded = true
        if largest > 0 {
            numberRecordSucceeded =
                recordLastPageFolderNumberLocked(
                    largest, in: directory)
        }
        let hasRecord = recordedLastPageFolderNumber(
            in: directory) != nil
        var keepNames: Set<String> = []
        if hasRecord {
            keepNames.insert(lastPageFolderNumberFileName)
            if keepingOwners {
                keepNames.insert("shared-owners.json")
            }
        }
        guard let entries = try? FileManager.default
            .contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil)
        else { return (false, 0, 0) }
        var succeeded = numberRecordSucceeded
        var bytes: Int64 = 0
        var count = 0
        for entry in entries
        where !keepNames.contains(
            entry.lastPathComponent) {
            var (entryBytes, entryCount) =
                recursiveFileStats(under: entry)
            if entryCount == 0 {
                entryCount = 1
                entryBytes = fileBytes(entry)
            }
            let removal = removeFileLocked(entry)
            if removal.succeeded {
                bytes += entryBytes
                count += entryCount
            } else {
                succeeded = false
            }
        }
        if keepNames.isEmpty, succeeded {
            // No numbering history to keep: the folder
            // itself goes, as it always did.
            succeeded = removeFileLocked(directory)
                .succeeded
        }
        return (succeeded, bytes, count)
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
            var (bytes, count) = recursiveFileStats(
                under: url)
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
        func removeSiteFolder(
            _ url: URL?, keepingOwners: Bool
        ) {
            let removal = removeSiteFolderContentsLocked(
                url, keepingOwners: keepingOwners)
            result.removedFileCount += removal.count
            result.removedBytes += removal.bytes
            if !removal.succeeded {
                result.fileRemovalSucceeded = false
            }
        }
        if scope == .deleteForAllRegistrations {
            // Every sharing registration's unmigrated copy
            // goes too; leaving one would migrate the
            // pages back into the shared directory. The
            // number records stay (see
            // `removeSiteFolderContentsLocked`), so
            // saving the site again continues numbering
            // instead of reusing a deleted page's number.
            for siteID in context.siblingIDs {
                removeSiteFolder(
                    siteDirectory(for: siteID),
                    keepingOwners: false)
                removeTree(legacyArchiveURL(for: siteID))
                removeTree(legacyMetadataURL(for: siteID))
            }
            if context.isShared {
                removeSiteFolder(
                    context.storageDirectory,
                    keepingOwners: true)
            }
            return result
        }
        removeSiteFolder(
            siteDirectory(for: context.itemID),
            keepingOwners: false)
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
        // Existence of a recorded owner is checked
        // against its own row, not the sibling map:
        // an owner whose URL changed since is still
        // an owner. No readable database keeps the
        // pages, as before.
        let existingRecorded: Set<UUID> =
            CoreDatabase.databaseExists
            ? Set(CoreDatabase.loadSites(
                ids: Set(recordedOwners)).map(\.id))
            : Set(recordedOwners)
        let otherRecorded = recordedOwners.filter {
            $0 != context.itemID
                && existingRecorded.contains($0)
        }
        if otherSiblings.isEmpty, otherRecorded.isEmpty {
            removeSiteFolder(
                sharedDir, keepingOwners: true)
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
        /// Page data, metadata, and extracted novel
        /// text together.
        var bytes: Int64
        /// The kept img files alone, part of `bytes`.
        var imageBytes: Int64 = 0
        var savedAt: Date
        var firstSavedAt: Date
    }

    /// One storage group in the read-only inventory: a
    /// shared directory (one registered URL, possibly
    /// several registrations), a per-site directory, or
    /// legacy one-archive files of one site.
    struct InventoryGroup: Equatable {
        /// Kept img files of the group's pages.
        var imageBytes: Int64 {
            pages.reduce(Int64(0)) { $0 + $1.imageBytes }
        }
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

    /// Inventory of every saved page, for the storage
    /// breakdown screen. Unlike `backupPageInfos`
    /// this never migrates, moves or deletes
    /// anything, and a
    /// shared directory with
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
        func groupBytes(_ dir: URL) -> (Int64, Int) {
            recursiveFileStats(under: dir)
        }
        func inventoryPages(_ dir: URL) -> [InventoryPage] {
            deduplicated(pagesInDirectoryLocked(dir)).map {
                InventoryPage(
                    pageURL: $0.pageURL,
                    bytes: $0.totalBytes,
                    imageBytes: $0.imageBytes,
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
                    bytes: fileByteCount(entry), fileCount: 1))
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
                    bytes: fileByteCount(file)
                        + (archive.map(fileBytes) ?? 0),
                    savedAt: metadata.savedAt,
                    firstSavedAt: metadata.firstSavedAt
                        ?? metadata.savedAt))
            }
            groups.append(InventoryGroup(
                registeredURL: nil, siteIDs: [siteID],
                pages: pages,
                bytes: files.reduce(Int64(0)) {
                    $0 + fileByteCount($1)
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
                ownersOnly: names.contains(
                        "shared-owners.json")
                    && names.allSatisfy {
                        $0 == "shared-owners.json"
                            || $0
                                == lastPageFolderNumberFileName
                    }))
        }
        return groups
    }

    /// Total bytes of all saved pages, shown separately from
    /// website data.
    static func totalBytes() -> Int64 {
        recursiveFileStats(under: directory).bytes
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
    /// removed too. Each site folder's last-used page
    /// folder number record stays (with the owners
    /// record of a shared folder), so saving a site
    /// again after the clear continues numbering
    /// instead of reusing a cleared page's number.
    /// A shared directory is kept when any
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
        let beforeCatalog = diagnosticEnabled
            ? catalogRowCountLocked(siteID: nil) : 0
        guard let directory = Self.directory else {
            result.fileRemovalSucceeded = false
            return result
        }
        let fileManager = FileManager.default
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
        if !fileManager.fileExists(atPath: directory.path) {
            removedFiles = true
        } else if let files = try? fileManager
            .contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey]) {
            for file in files {
                if file.lastPathComponent == "shared" {
                    continue
                }
                // Dot files stay: they are not saved
                // pages this clear names.
                if file.lastPathComponent.hasPrefix(".") {
                    continue
                }
                let name = file.deletingPathExtension()
                    .lastPathComponent
                if let id = UUID(uuidString: name) {
                    if keptItemIDs.contains(id) {
                        continue
                    }
                    let isDirectory = (try? file
                        .resourceValues(
                            forKeys: [.isDirectoryKey]))?
                        .isDirectory == true
                    if isDirectory {
                        // A site folder: its pages go,
                        // its number record stays.
                        if !removeSiteFolderContentsLocked(
                            file, keepingOwners: false)
                            .succeeded {
                            removalFailed = true
                        }
                        continue
                    }
                }
                do {
                    try fileManager.removeItem(at: file)
                    if fileManager.fileExists(
                        atPath: file.path) {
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
                if !removeSiteFolderContentsLocked(
                    sharedDir, keepingOwners: true)
                    .succeeded {
                    removalFailed = true
                }
            }
        }
        // Only sync the catalogue when the files were actually
        // dealt with; a listing failure must not drop catalogue
        // rows for files that are still there.
        result.fileRemovalSucceeded = removedFiles
            && !removalFailed
        let afterBytes = totalBytes()
        result.removedBytes = max(0, beforeBytes - afterBytes)
        if removedFiles, canSyncCatalog {
            result.catalogRemovalAttempted = true
            result.catalogRemovalSucceeded = CoreDatabase
                .removeSavedPageCatalog(except: keptCatalogIDs)
        }
        if removedFiles {
            // Every group but the kept sites' lost
            // its rows (or its files, when the sync
            // was deferred): no cached group stands,
            // the kept ones included, rather than
            // judging here which groups the kept
            // registrations share.
            invalidateCatalogCacheLocked(siteIDs: nil)
        }
        if removedFiles {
            if keptCatalogIDs.isEmpty {
                SavedPagePendingStore.cancelAll()
                NovelExtractionQueueStore.cancelAll()
            } else {
                SavedPagePendingStore.cancelExcept(
                    siteIDs: keptCatalogIDs)
                NovelExtractionQueueStore.cancelExcept(
                    siteIDs: keptCatalogIDs)
            }
        }
        diagnostic(
            "削除 呼び出し元=\(caller) 対象=全部"
                + " 前[容量=\(beforeBytes) 目録=\(beforeCatalog)]"
                + " 後[容量=\(afterBytes) 目録=\(diagnosticEnabled ? catalogRowCountLocked(siteID: nil) : 0)]"
                + " ファイル削除=\(result.fileRemovalSucceeded)"
                + " 目録削除=\(result.catalogRemovalAttempted)/\(result.catalogRemovalSucceeded)"
                + " 残す=\(keptItemIDs.count)")
        notifySavedPagesChanged(nil)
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
/// A cookie wait that reached the whole update's
/// deadline. The fetch side means no request was
/// made at all (that site's check fails, and its
/// last-checked date does not move); the
/// write-back side never throws this — the
/// response is already in hand and is used, with
/// only the write-back skipped.
enum BrowserCookieSessionError: Error {
    case cookieFetchTimedOut
}

@MainActor
enum BrowserCookieSession {
    /// `deadline` is the whole update's deadline
    /// (更新全体の制限): the cookie fetch and the
    /// write-back waits end at that moment, never
    /// a fresh overall-length wait from whenever
    /// they happened to start.
    static func data(
        for request: URLRequest, deadline: Date? = nil
    ) async throws -> (Data, URLResponse) {
        // Counted once here, so site checks, novel checks,
        // prefetch validation and the background check all
        // light the indicator through this one entrance.
        try await NetworkActivityCenter.shared.withActivity {
            try await performData(
                for: request, deadline: deadline)
        }
    }

    private static func performData(
        for request: URLRequest, deadline: Date?
    ) async throws -> (Data, URLResponse) {
        let startedAt = Date()
        guard let url = request.url,
              ShareSiteStore.isSupportedScheme(url) else {
            return try await URLSession.shared.data(for: request)
        }

        let diagnostic = BackgroundDiagnosticRun.current
        let cookieStore = WKWebsiteDataStore.default().httpCookieStore
        diagnostic?.stageStart("Cookie取得")
        let browserCookies: [HTTPCookie]
        do {
            browserCookies = try await allCookies(
                from: cookieStore, deadline: deadline)
        } catch {
            diagnostic?.fail(
                stage: "Cookie取得",
                reason: "Cookie取得で更新全体の期限まで待った")
            PageDiagnostic.record(
                "Cookie取得 結果=期限切れ"
                    + " 理由=Cookie取得で更新全体の期限まで待った")
            throw BrowserCookieSessionError
                .cookieFetchTimedOut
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
            let writtenBack = await applyResponseCookies(
                capture.cookies
                    + cookies(from: result.1),
                to: cookieStore, deadline: deadline)
            if writtenBack {
                diagnostic?.stageEnd("Cookie書き戻し")
                // A page that finished normally
                // before the deadline is this
                // domain's previous measured time.
                // A write-back cut off by the
                // deadline records nothing.
                PageProcessingTimeStore.record(
                    host: url.host,
                    seconds: Date()
                        .timeIntervalSince(startedAt),
                    deadline: deadline)
            } else {
                diagnostic?.skip(
                    stage: "Cookie書き戻し",
                    reason: "Cookie書き戻しで更新全体の期限まで待った")
                PageDiagnostic.record(
                    "Cookie書き戻し 結果=見送り"
                        + " 理由=Cookie書き戻しで更新全体の期限まで待った")
            }
            return result
        } catch {
            diagnostic?.fail(
                stage: "通信",
                reason: BackgroundDiagnostic
                    .reasonCode(for: error))
            session.finishTasksAndInvalidate()
            diagnostic?.stageStart("Cookie書き戻し")
            let writtenBack = await applyResponseCookies(
                capture.cookies, to: cookieStore,
                deadline: deadline)
            if writtenBack {
                diagnostic?.stageEnd("Cookie書き戻し")
            } else {
                diagnostic?.skip(
                    stage: "Cookie書き戻し",
                    reason: "Cookie書き戻しで更新全体の期限まで待った")
            }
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

    /// All browser cookies, waiting no later than
    /// the whole update's deadline. The store's
    /// callback may still arrive afterwards; it
    /// resumes nothing then.
    private static func allCookies(
        from store: WKHTTPCookieStore, deadline: Date?
    ) async throws -> [HTTPCookie] {
        try await waitUntilDeadline(deadline) { resume in
            store.getAllCookies { resume($0) }
        }
    }

    /// Writes response cookies back, waiting no
    /// later than the deadline. False when the
    /// deadline cut the write-back short: the
    /// caller keeps its response either way.
    private static func applyResponseCookies(
        _ cookies: [HTTPCookie],
        to store: WKHTTPCookieStore, deadline: Date?
    ) async -> Bool {
        guard !cookies.isEmpty else { return true }
        let current: [HTTPCookie]
        do {
            current = try await allCookies(
                from: store, deadline: deadline)
        } catch {
            return false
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
                    do {
                        try await waitUntilDeadline(
                            deadline
                        ) { (resume: @escaping ((Void)) -> Void) in
                            store.delete(existing) {
                                resume(())
                            }
                        }
                    } catch {
                        return false
                    }
                }
            } else {
                do {
                    try await waitUntilDeadline(
                        deadline
                    ) { (resume: @escaping ((Void)) -> Void) in
                        store.setCookie(cookie) {
                            resume(())
                        }
                    }
                } catch {
                    return false
                }
            }
        }
        return true
    }

    /// One callback wait bounded by the whole
    /// update's deadline: whichever of the
    /// callback and the deadline arrives first
    /// resumes, exactly once. No deadline waits
    /// for the callback as before.
    private static func waitUntilDeadline<T>(
        _ deadline: Date?,
        _ start: (@escaping (T) -> Void) -> Void
    ) async throws -> T {
        guard let deadline else {
            return await withCheckedContinuation {
                continuation in
                start { continuation.resume(returning: $0) }
            }
        }
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else {
            throw BrowserCookieSessionError
                .cookieFetchTimedOut
        }
        let once = ResumeOnce<T>()
        return try await withCheckedThrowingContinuation {
            continuation in
            once.continuation = continuation
            start { once.resume(returning: $0) }
            Task { @MainActor in
                try? await Task.sleep(
                    for: .seconds(remaining))
                once.resume(
                    throwing: BrowserCookieSessionError
                        .cookieFetchTimedOut)
            }
        }
    }

    private final class ResumeOnce<T> {
        private let lock = NSLock()
        var continuation:
            CheckedContinuation<T, Error>?

        func resume(returning value: T) {
            lock.lock()
            let continuation = self.continuation
            self.continuation = nil
            lock.unlock()
            continuation?.resume(returning: value)
        }

        func resume(throwing error: Error) {
            lock.lock()
            let continuation = self.continuation
            self.continuation = nil
            lock.unlock()
            continuation?.resume(throwing: error)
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
/// same either way. The login-screen and error-response
/// judgement lives in `saveArchiveData` below and nowhere
/// else, so no entrance can save either as the page body.
///
/// Only the web-view work is main-actor work:
/// waiting, creating the archive and checking
/// the shown page. Extraction and the save
/// writing run off the main actor, with the
/// shown-page / accept check repeated on the
/// main actor immediately before the write is
/// handed over, and the clear generation still
/// judged inside the save itself.
enum PageSaver {
    /// Whether this loaded page may be saved at
    /// all: a web page, judged by the one scheme
    /// judgement the share extension uses too.
    /// Whether it is a login screen is judged in
    /// `saveArchiveData`, the one save entrance.
    static func shouldSave(finalURL: URL, html: String?) -> Bool {
        ShareSiteStore.isSupportedScheme(finalURL)
    }

    /// Saves the page currently shown in `webView` (the manual
    /// open path). Error pages and login screens are shown
    /// but never saved as the page body, whatever the
    /// entrance. `token` is the clear generation captured
    /// when the operation began (the navigation, the
    /// update, the leaving): it is required, never
    /// captured fresh here, so clearing saved pages
    /// while the page loads or the archive is created
    /// discards this save instead of resurrecting the
    /// page. `etag` / `lastModified` are the main
    /// response's validators when the caller saw them.
    @MainActor
    static func save(webView: WKWebView, itemID: UUID,
                     registeredURL: URL?,
                     pageURL: URL, statusCode: Int?,
                     etag: String? = nil,
                     lastModified: String? = nil,
                     token: PageArchiveStore.SaveToken,
                     origin: PageArchiveStore.SaveOrigin = .manual,
                     itemOverride: LinkItem? = nil,
                     acceptResult: () -> Bool = { true }) async -> Bool {
        guard shouldSave(finalURL: pageURL, html: nil) else { return false }
        if let statusCode,
           UpdateLinkBrokenJudgement
               .isErrorStatus(statusCode) {
            return false
        }
        // Body that arrives after load (the domain's
        // body-extraction wait): wait before creating
        // the archive, then re-check that this page is
        // still the shown one and still accepted, so
        // leaving or cancelling during the wait does
        // not let this save land over a newer one.
        await NovelBodyExtractionService.waitBeforeSave(
            itemID: itemID, pageURL: pageURL,
            itemOverride: itemOverride)
        guard webView.url == pageURL, acceptResult() else {
            PageDiagnostic.record(
                "保存失敗 入口=\(origin.rawValue)"
                    + " host=\(pageURL.host ?? "-") 理由=待ち時間中の離脱")
            return false
        }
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
        // The page data is saved first and text
        // extraction is queued separately: saving
        // never waits for extraction, and the site
        // slot can be released as soon as the page
        // data stands.
        let result = await saveArchiveData(
            itemID: itemID, registeredURL: registeredURL,
            pageURL: pageURL, data: data,
            statusCode: statusCode,
            etag: etag, lastModified: lastModified,
            token: token, origin: origin,
            itemOverride: itemOverride,
            acceptResult: acceptResult)
        return result.saved
    }

    /// How saving fetched page data ended, with a
    /// login screen and an error response told
    /// apart from an ordinary failure: neither is
    /// saved as the page body, but they mean
    /// different things to the caller (a login
    /// screen keeps the previous body and says
    /// nothing about the link; an error response
    /// is a failed fetch).
    struct SaveArchiveResult: Equatable {
        enum Outcome: Equatable {
            case saved
            case loginPage
            case errorStatus
            case failed
        }
        var outcome: Outcome = .failed

        var saved: Bool { outcome == .saved }
        var login: Bool { outcome == .loginPage }
    }

    /// Saves fetched page data and queues its text
    /// extraction (or contents recording) in the
    /// one serial extraction queue. The held body
    /// text stands until the queued extraction
    /// replaces it.
    ///
    /// This is the one save judgement for every
    /// entrance (automatic update, prefetch,
    /// saved-page pending, a page opened by hand,
    /// leaving the page, an ordinary site and a
    /// novel site alike): an error response
    /// (`statusCode` of 400 or more) and a page
    /// the login judgement catches are displayed
    /// but never saved as the body. They overwrite
    /// no held saved page and no held body text,
    /// a page with nothing held is not saved
    /// either, and neither extraction nor
    /// page-data discarding is queued for them.
    /// The login judgement itself is
    /// `LoginPageDetector`'s existing one, neither
    /// widened nor narrowed here.
    ///
    /// `token` is the clear generation captured
    /// when the operation began; it is required
    /// and carried into the save and the queued
    /// extraction, never captured fresh here.
    ///
    /// `precomputedHTMLAndLogin` and
    /// `precomputedHTMLFingerprint` are what a
    /// caller already made for this same `data`
    /// at this same `pageURL` (the novel update's
    /// fetch side takes the HTML out, judges
    /// login over it and hashes it before
    /// queueing): carried in, none of the three
    /// is made again here, in the save below or
    /// for the queued extraction. Either may be
    /// carried alone. A carried nil `html` means
    /// taking the HTML out already failed, and
    /// the save proceeds with no login judgement
    /// and no link record exactly as when that
    /// happens here; a carried HTML with a nil
    /// `login` is judged for login here, so the
    /// login guard is never skipped by carrying
    /// the HTML in. For the fingerprint the
    /// outer nil means not carried in; a carried
    /// nil means the calculation already found
    /// no HTML in this data.
    @MainActor
    static func saveArchiveData(
        itemID: UUID, registeredURL: URL?,
        pageURL: URL, data: Data,
        statusCode: Int?,
        etag: String? = nil,
        lastModified: String? = nil,
        token: PageArchiveStore.SaveToken,
        origin: PageArchiveStore.SaveOrigin = .manual,
        itemOverride: LinkItem? = nil,
        precomputedHTMLAndLogin: (
            html: String?,
            login: LoginPageDetector.Assessment?
        )? = nil,
        precomputedHTMLFingerprint:
            PageArchiveStore.ContentFingerprint?? = nil,
        acceptResult: () -> Bool = { true }
    ) async -> SaveArchiveResult {
        guard shouldSave(finalURL: pageURL, html: nil),
              acceptResult() else {
            return SaveArchiveResult(outcome: .failed)
        }
        if let statusCode,
           UpdateLinkBrokenJudgement
               .isErrorStatus(statusCode) {
            PageDiagnostic.record(
                "保存失敗 入口=\(origin.rawValue)"
                    + " host=\(pageURL.host ?? "-")"
                    + " 理由=エラー応答")
            return SaveArchiveResult(
                outcome: .errorStatus)
        }
        let store = NovelStore.shared
        let item = itemOverride
            ?? store.registration(for: itemID)
        let novelDomain = store.settings.enabled
            && item != nil
            ? store.registeredDomain(
                forHost: pageURL.host)
            : nil
        let isNovelPage = novelDomain != nil
        // The HTML, the login judgement over it
        // and its fingerprint, made once for this
        // page: carried in by a caller that
        // already made them, otherwise made here
        // off the main actor in one detached step
        // and carried into the link judgement,
        // the save and the queued extraction
        // below, so none of them takes the HTML
        // out of the archive or hashes it again.
        // The login judgement still comes first
        // in effect: a login screen returns below
        // before anything is saved or queued, and
        // its fingerprint is not calculated here
        // when it was not carried in.
        let judged: (
            html: String?,
            login: LoginPageDetector.Assessment?,
            fingerprint: PageArchiveStore
                .ContentFingerprint?
        )
        if let precomputedHTMLAndLogin,
           precomputedHTMLAndLogin.html == nil
               || precomputedHTMLAndLogin.login != nil,
           let precomputedHTMLFingerprint {
            judged = (
                html: precomputedHTMLAndLogin.html,
                login: precomputedHTMLAndLogin.login,
                fingerprint: precomputedHTMLFingerprint)
        } else {
            let carriedHTMLAndLogin =
                precomputedHTMLAndLogin
            let carriedFingerprint =
                precomputedHTMLFingerprint
            judged = await Task.detached(
                priority: .userInitiated
            ) { () -> (
                html: String?,
                login: LoginPageDetector
                    .Assessment?,
                fingerprint: PageArchiveStore
                    .ContentFingerprint?
            ) in
                let html: String?
                if let carriedHTMLAndLogin {
                    html = carriedHTMLAndLogin.html
                } else {
                    NovelPerformanceCounters
                        .recordHTMLExtraction()
                    html = PageArchiveStore
                        .mainResourceHTML(from: data)
                }
                guard let html else {
                    return (
                        html: nil,
                        login: carriedHTMLAndLogin?
                            .login,
                        fingerprint:
                            carriedFingerprint ?? nil)
                }
                let login: LoginPageDetector
                    .Assessment
                if let carriedLogin =
                        carriedHTMLAndLogin?.login {
                    login = carriedLogin
                } else {
                    NovelPerformanceCounters
                        .recordLoginJudgement()
                    login = LoginPageDetector.assess(
                        url: pageURL, html: html)
                }
                let fingerprint: PageArchiveStore
                    .ContentFingerprint?
                if let carriedFingerprint {
                    fingerprint = carriedFingerprint
                } else if login.isLikelyLoginPage {
                    fingerprint = nil
                } else {
                    NovelPerformanceCounters
                        .recordFingerprintCalculation()
                    fingerprint = PageArchiveStore
                        .contentFingerprint(
                            of: Data(html.utf8))
                }
                return (
                    html: html, login: login,
                    fingerprint: fingerprint)
            }.value
        }
        let html = judged.html
        let htmlFingerprint = judged.fingerprint
        if html != nil,
           let assessment = judged.login {
            LoginPageDetector.recordDiagnostic(
                url: pageURL, assessment: assessment,
                entrance: origin.rawValue)
            if assessment.isLikelyLoginPage {
                return SaveArchiveResult(
                    outcome: .loginPage)
            }
        }
        let isContents = item.map {
            store.isContentsURL(pageURL, for: $0)
        } ?? false
        var linkRecord:
            PageArchiveStore.RecordedNovelLinks?
        if isNovelPage, !isContents,
           let html, let item {
            // The fingerprint already calculated
            // for this HTML keys the judgement
            // cache, instead of hashing the same
            // HTML again inside the judgement.
            // The judgement itself runs off the
            // main actor, the same entrance the
            // prefetch side already used: over a
            // large HTML its anchor scan held the
            // screen for the whole page. The login
            // judgement above still comes first,
            // and nothing is saved or queued
            // before this returns, so the order
            // and the recorded links are unchanged.
            MainStallDiagnostic.note("判定")
            let links = await NovelLinkDetector
                .judgementOffMain(
                    html: html, currentURL: pageURL,
                    item: item, store: store,
                    fingerprint: htmlFingerprint).links
            if links.previous != nil
                || links.next != nil {
                linkRecord = PageArchiveStore
                    .RecordedNovelLinks(
                        pageURL: pageURL, title: nil,
                        chapterHeading: nil,
                        previousURL: links.previous,
                        nextURL: links.next,
                        hasNovelText: false)
            }
        }
        guard acceptResult() else {
            return SaveArchiveResult(outcome: .failed)
        }
        MainStallDiagnostic.note("保存")
        let saved = await Task.detached(
            priority: .userInitiated
        ) {
            PageArchiveStore.save(
                itemID: itemID,
                registeredURL: registeredURL,
                pageURL: pageURL, data: data,
                etag: etag, lastModified: lastModified,
                novelExtraction: nil,
                novelLinkRecord: linkRecord,
                discardPageData: false,
                preserveNovelText: isNovelPage,
                precomputedHTMLFingerprint:
                    .some(htmlFingerprint),
                novelDomain: novelDomain,
                token: token, origin: origin)
        }.value
        guard saved else {
            return SaveArchiveResult(outcome: .failed)
        }
        if isNovelPage, let item {
            NovelExtractionQueue.shared.enqueueSavedPage(
                item: item, pageURL: pageURL,
                priority: .normal, forceRetry: true,
                archiveFingerprint: htmlFingerprint,
                itemOverride: itemOverride,
                token: token)
        }
        return SaveArchiveResult(outcome: .saved)
    }

    @MainActor
    @discardableResult
    static func save(webView: WKWebView, itemID: UUID,
                     pageURL: URL, statusCode: Int?,
                     token: PageArchiveStore.SaveToken,
                     origin: PageArchiveStore.SaveOrigin = .manual,
                     acceptResult: () -> Bool = { true }) async -> Bool {
        await save(
            webView: webView, itemID: itemID,
            registeredURL: nil, pageURL: pageURL,
            statusCode: statusCode, token: token,
            origin: origin,
            acceptResult: acceptResult)
    }

    struct LoadedPage {
        var saveSucceeded = true
        var savedState: PageArchiveStore.SavedPageState?
        var html: String
        var finalURL: URL
        var statusCode: Int?
        /// The loaded page as a web archive, only
        /// when the caller asked to capture it
        /// instead of saving: the unified novel
        /// update judges the fetched page first and
        /// saves it only when it changed, so the
        /// archive is held unsaved until then.
        var archiveData: Data? = nil
        var etag: String? = nil
        var lastModified: String? = nil
    }

    /// Loads `url` in an off-screen browser exactly like opening
    /// it, then saves it through the same path when `save` is
    /// true. Returns nil on failure or when `timeout` passes;
    /// a timed-out load is stopped and its result discarded, so
    /// the next update retries it. `acceptResult` is checked
    /// after the load and before saving, so a caller whose
    /// domain lease expired mid-load can discard the result.
    /// The clear generation captured when the caller's
    /// operation began is carried into the save this load
    /// may make. A caller whose operation is this load
    /// itself passes none and the generation is captured
    /// as the load begins.
    ///
    /// `offScreenFetch` says explicitly whether this is
    /// one of the off-screen fetches (update check,
    /// prefetch, walking to the reading position,
    /// contents fetch including the editor's button,
    /// saved-page pending) the domain's
    /// text-material-only fetch applies to. It is never guessed from the save
    /// origin: the editor's contents fetch carries the
    /// manual origin and still counts, while HTML再取得
    /// passes false and always fetches as before, like
    /// manual display, reload and 「Webページを見る」,
    /// which never come through here.
    @MainActor
    static func load(itemID: UUID, registeredURL: URL?,
                     url: URL, timeout: TimeInterval,
                     save: Bool,
                     captureArchiveData: Bool = false,
                     origin: PageArchiveStore.SaveOrigin = .autoUpdate,
                     itemOverride: LinkItem? = nil,
                     saveToken: PageArchiveStore.SaveToken? = nil,
                     deadline: Date? = nil,
                     offScreenFetch: Bool = false,
                     acceptResult: @escaping () -> Bool = { true })
        async -> LoadedPage? {
        let startedAt = Date()
        // Text-material-only fetch applies only
        // while every
        // condition stands: an off-screen fetch, novel
        // mode on, a registered domain whose setting
        // is on, and the domain's shared parts already
        // held and judged today. With no shared parts,
        // or before the day's first save judged them,
        // the fetch as before runs so the set can be
        // written; a manual display earlier that day
        // records the judged day, so later off-screen
        // fetches go text-material-only on
        // their own.
        let store = NovelStore.shared
        let item = itemOverride
            ?? store.registration(for: itemID)
        let domain = store.registeredDomain(
            forHost: url.host)
        let settings = store.domainSettings(
            forHost: url.host)
        var textMaterialOnlyRuleList: WKContentRuleList?
        if offScreenFetch, store.settings.enabled,
           let domain,
           settings.excludesNonTextMaterial,
           PageArchiveStore.hasCurrentSharedParts(
               domain: domain) {
            textMaterialOnlyRuleList = await TextMaterialOnlyRuleList
                .compiled()
        }
        let textMaterialOnlyFetch = textMaterialOnlyRuleList != nil

        func attempt(
            textMaterialOnly: Bool,
            timeout: TimeInterval
        ) async -> LoadedPage? {
            // A text-material-only load that would
            // save captures
            // the archive unsaved instead, so the
            // retry judgement below stands before
            // anything is written or the reading
            // position moves.
            let loader = PageLoader(
                itemID: itemID,
                registeredURL: registeredURL,
                origin: origin,
                itemOverride: itemOverride,
                token: saveToken,
                textMaterialOnlyFetch: textMaterialOnly,
                textMaterialOnlyRuleList:
                    textMaterialOnly
                    ? textMaterialOnlyRuleList : nil)
            return await loader.load(
                url: url, timeout: timeout,
                save: textMaterialOnly ? false : save,
                captureArchiveData:
                    captureArchiveData
                    || (textMaterialOnly && save),
                acceptResult: acceptResult)
        }

        var loaded = await attempt(
            textMaterialOnly: textMaterialOnlyFetch,
            timeout: timeout)
        if textMaterialOnlyFetch, let domain,
           let textMaterialOnlyLoaded = loaded,
           textMaterialOnlyLoaded.statusCode.map({
               !UpdateLinkBrokenJudgement
                   .isErrorStatus($0)
           }) ?? true,
           acceptResult(),
           let reason = await textMaterialOnlyRetryReason(
               loaded: textMaterialOnlyLoaded, item: item,
               settings: settings, store: store) {
            TextMaterialOnlyRetryDiagnostic.record(
                domain: domain, reason: reason)
            // One retry, the way as before, inside
            // the same domain slot the caller holds.
            // The retry keeps to what is left of the
            // caller's timeout and deadline, so the
            // pair never runs past either.
            var retryTimeout = timeout
                - Date().timeIntervalSince(startedAt)
            if let deadline {
                retryTimeout = min(
                    retryTimeout,
                    deadline.timeIntervalSinceNow)
            }
            if retryTimeout > 0 {
                loaded = await attempt(
                    textMaterialOnly: false,
                    timeout: retryTimeout)
            } else {
                loaded = nil
            }
        } else if textMaterialOnlyFetch, save,
                  var textMaterialOnlyLoaded = loaded,
                  textMaterialOnlyLoaded.statusCode.map({
                      !UpdateLinkBrokenJudgement
                          .isErrorStatus($0)
                  }) ?? true {
            // The text-material-only page stands:
            // save the held
            // archive through the one save judgement,
            // exactly as the loader's own save would.
            if let archiveData = textMaterialOnlyLoaded.archiveData,
               !archiveData.isEmpty, let saveToken {
                let result = await saveArchiveData(
                    itemID: itemID,
                    registeredURL: registeredURL,
                    pageURL: textMaterialOnlyLoaded.finalURL,
                    data: archiveData,
                    statusCode: textMaterialOnlyLoaded.statusCode,
                    etag: textMaterialOnlyLoaded.etag,
                    lastModified:
                        textMaterialOnlyLoaded.lastModified,
                    token: saveToken,
                    origin: origin,
                    itemOverride: itemOverride,
                    acceptResult: acceptResult)
                textMaterialOnlyLoaded.saveSucceeded =
                    result.outcome == .saved
                if textMaterialOnlyLoaded.saveSucceeded {
                    textMaterialOnlyLoaded.savedState =
                        PageArchiveStore.savedPageState(
                            itemID: itemID,
                            registeredURL: registeredURL,
                            pageURL: textMaterialOnlyLoaded.finalURL)
                    textMaterialOnlyLoaded.saveSucceeded =
                        textMaterialOnlyLoaded.savedState?
                        .isComplete == true
                }
            } else {
                textMaterialOnlyLoaded.saveSucceeded = false
            }
            if !captureArchiveData {
                textMaterialOnlyLoaded.archiveData = nil
            }
            loaded = textMaterialOnlyLoaded
        }
        // A page that loaded normally (no error
        // status) before the whole update's
        // deadline is this domain's previous
        // measured page time, shared by the
        // screen and the batch. A load cut off
        // by its timeout or the deadline records
        // nothing.
        if let loaded,
           loaded.statusCode.map({
               !UpdateLinkBrokenJudgement
                   .isErrorStatus($0)
           }) ?? true {
            PageProcessingTimeStore.record(
                host: url.host,
                seconds: Date()
                    .timeIntervalSince(startedAt),
                deadline: deadline)
        }
        return loaded
    }

    /// Why a text-material-only fetch must be
    /// fetched again the
    /// way as before, or nil when it stands. Only
    /// three judgements retry: a login screen, a
    /// contents page naming no episode link, and
    /// a page whose body markers are registered
    /// but extract no body. A missing previous or
    /// next link alone never retries, and neither
    /// does a communication failure (the caller
    /// only asks about a page that loaded). A
    /// domain with no body markers registered
    /// extracts nothing by design, so it never
    /// retries on the body either.
    @MainActor
    private static func textMaterialOnlyRetryReason(
        loaded: LoadedPage, item: LinkItem?,
        settings: NovelDomainSettings,
        store: NovelStore
    ) async -> String? {
        let login = await Task.detached(
            priority: .userInitiated
        ) {
            NovelLinkDetector.loginAssessment(
                url: loaded.finalURL,
                html: loaded.html)
        }.value
        if login.isLikelyLoginPage {
            return "ログイン判定"
        }
        if let item,
           store.contentsIndex(
               of: loaded.finalURL, for: item) != nil {
            let count = await NovelBodyExtractionService
                .contentsEpisodeCount(
                    item: item,
                    pageURL: loaded.finalURL,
                    html: loaded.html,
                    settings: settings)
            return count == 0 ? "目次リンク0件" : nil
        }
        guard settings.canExtractBodyText else {
            return nil
        }
        let extracted = await Task.detached(
            priority: .userInitiated
        ) {
            NovelTextExtractor.extract(
                html: loaded.html,
                pageURL: loaded.finalURL,
                settings: settings)
        }.value
        return extracted == nil ? "本文なし" : nil
    }

    @MainActor
    static func load(itemID: UUID, url: URL, timeout: TimeInterval,
                     save: Bool,
                     origin: PageArchiveStore.SaveOrigin = .autoUpdate,
                     token: PageArchiveStore.SaveToken? = nil,
                     acceptResult: @escaping () -> Bool = { true })
        async -> LoadedPage? {
        await load(
            itemID: itemID, registeredURL: nil, url: url,
            timeout: timeout, save: save, origin: origin,
            saveToken: token,
            acceptResult: acceptResult)
    }
}

/// The compiled content rule list the
/// text-material-only fetch loads with: only
/// the page's own HTML, images and SVG are
/// fetched. The first rule blocks every other
/// resource kind; the second blocks a document
/// loaded inside a frame (embedded HTML),
/// while an SVG opened as a document is a
/// different kind and stands, as does the
/// page itself in the top frame. Compiled once
/// and kept under the original identifier, so
/// recompiling overwrites the old list and no
/// old rule stands. A compile failure answers
/// nil, records one diagnostic line, and the
/// fetch runs as before instead of failing.
/// Page scripts are stopped separately by the
/// web view's own setting, so inline script
/// neither runs nor is fetched around.
@MainActor
enum TextMaterialOnlyRuleList {
    private static var compiledList: WKContentRuleList?
    private static var compileFailed = false

    static func compiled() async -> WKContentRuleList? {
        if let compiledList { return compiledList }
        if compileFailed { return nil }
        let rules = """
        [{"trigger":{"url-filter":".*","resource-type":["script","style-sheet","font","media","raw","popup","ping","fetch","websocket","csp-report","other"]},"action":{"type":"block"}},{"trigger":{"url-filter":".*","resource-type":["document"],"load-context":["child-frame"]},"action":{"type":"block"}}]
        """
        let (list, error) =
            await withCheckedContinuation {
                (continuation:
                    CheckedContinuation<
                        (WKContentRuleList?, Error?),
                        Never>) in
                WKContentRuleListStore.default()
                    .compileContentRuleList(
                        forIdentifier:
                            "pocketLink.lightFetch",
                        encodedContentRuleList: rules
                    ) { list, error in
                        continuation.resume(
                            returning: (list, error))
                    }
            }
        if let list {
            compiledList = list
        } else {
            compileFailed = true
            PageDiagnostic.record(
                "テキスト素材以外を除外する指定の"
                    + "作成に失敗したため、今までの"
                    + "取得で進みます 理由="
                    + (error?.localizedDescription
                        ?? "不明"))
        }
        return list
    }
}

/// How often the text-material-only fetch had
/// to fetch again the way as before, by domain
/// and reason,
/// counted for this run of the app alone: a
/// domain that retries every time is visible in
/// the diagnostic instead of silently costing
/// two fetches, and nothing stops the
/// text-material-only fetch automatically
/// however often it retries.
@MainActor
enum TextMaterialOnlyRetryDiagnostic {
    private static var counts: [String: Int] = [:]

    static func record(domain: String, reason: String) {
        let key = domain + "|" + reason
        let count = (counts[key] ?? 0) + 1
        counts[key] = count
        PageDiagnostic.record(
            "軽い取得取り直し domain=\(domain)"
                + " 理由=\(reason) 回数=\(count)")
    }
}

/// Collecting a loaded page's own records (local /
/// session storage, cookies, IndexedDB) before the
/// page goes away: the same collect the screen makes
/// before leaving (`ContentView.captureCurrentStorage`
/// is the screen's entrance to this same sequence).
/// The flush waits for a fresh IndexedDB dump, so a
/// write made just before the load finished is held
/// too; the synchronous snapshot, which carries the
/// last dump the bridge took, is only the fallback
/// when the flush cannot run. The held result is
/// acknowledged back to the capturing bridge either
/// way. Collecting is independent of whether the
/// page itself may be saved: a login screen's
/// records are collected exactly as before, and the
/// save judgement is not touched here.
///
/// The wait is bounded by `timeout`: a flush that
/// does not answer in time (or a cancelled caller)
/// gives up instead of holding the load open, and
/// the bridge's pagehide / visibility posts remain
/// the safety net, as on screen.
@MainActor
enum PageStorageCapture {
    static func collect(
        from webView: WKWebView,
        timeout: TimeInterval
    ) async {
        guard timeout > 0 else { return }
        let once = ResumeOnce()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.continuation = continuation
                Task { @MainActor in
                    await flushOrSnapshot(from: webView)
                    once.resume()
                }
                Task { @MainActor in
                    try? await Task.sleep(
                        for: .seconds(timeout))
                    once.resume()
                }
            }
        } onCancel: {
            Task { @MainActor in once.resume() }
        }
    }

    /// Resumes the waiting collect exactly once,
    /// whichever of the flush, the timeout and
    /// cancellation arrives first.
    @MainActor
    private final class ResumeOnce {
        var continuation:
            CheckedContinuation<Void, Never>?
        private var resumed = false

        func resume() {
            guard !resumed else { return }
            resumed = true
            continuation?.resume()
            continuation = nil
        }
    }

    private static func flushOrSnapshot(
        from webView: WKWebView
    ) async {
        let flushed: Any?? = await withCheckedContinuation {
            continuation in
            webView.callAsyncJavaScript(
                SavedPageStorageBridge.flushScript,
                arguments: [:], in: nil, in: .page
            ) { outcome in
                switch outcome {
                case .success(let result):
                    continuation.resume(
                        returning: .some(result))
                case .failure:
                    continuation.resume(returning: nil)
                }
            }
        }
        if let flushed {
            hold(flushed, from: webView)
            return
        }
        let snapshot: Any? = await withCheckedContinuation {
            continuation in
            webView.evaluateJavaScript(
                SavedPageStorageBridge.snapshotScript
            ) { result, _ in
                continuation.resume(returning: result)
            }
        }
        hold(snapshot, from: webView)
    }

    private static func hold(
        _ result: Any?, from webView: WKWebView
    ) {
        guard let result else { return }
        let captureResult =
            SavedPageStorageBridge.handleCapture(result)
        SavedPageStorageBridge.acknowledge(
            captureResult, in: webView)
        if let captureResult,
           !captureResult.rejectedKinds.isEmpty {
            // No screen to tell here; the diagnostic
            // says part of the records could not be
            // held instead of vanishing unnoticed.
            PageDiagnostic.record(
                "ページ記録回収 結果=一部保持不可")
        }
    }
}

/// One off-screen load. Kept alive by the awaiting call; the
/// web view is discarded with it.
@MainActor
private final class PageLoader: NSObject, WKNavigationDelegate {
    private let itemID: UUID
    private let registeredURL: URL?
    private let origin: PageArchiveStore.SaveOrigin
    private let itemOverride: LinkItem?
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
    private var captureArchiveData = false
    /// The text-material-only fetch: only HTML,
    /// images and SVG fetched, everything else
    /// blocked by the rule list, page script not
    /// run, and no body-extraction wait before
    /// saving (the wait belongs to the fetch as
    /// before, which is also the retry when the
    /// text-material-only page cannot stand).
    private let textMaterialOnlyFetch: Bool
    private let textMaterialOnlyRuleList: WKContentRuleList?
    private var acceptResult: () -> Bool = { true }
    /// When this load's timeout runs out. Collecting
    /// the page's records at the end is bounded by
    /// what is left of it, so the collect cannot hold
    /// the load past its own timeout.
    private var deadline: Date?
    /// Captured at creation: a background run in flight
    /// records this load's inner waits; a screen load
    /// captures nil and records nothing.
    private let diagnostic = BackgroundDiagnosticRun.current

    init(itemID: UUID, registeredURL: URL?,
         origin: PageArchiveStore.SaveOrigin,
         itemOverride: LinkItem? = nil,
         token: PageArchiveStore.SaveToken? = nil,
         textMaterialOnlyFetch: Bool = false,
         textMaterialOnlyRuleList: WKContentRuleList? = nil) {
        self.itemID = itemID
        self.registeredURL = registeredURL
        self.origin = origin
        self.itemOverride = itemOverride
        self.saveToken = token
        self.textMaterialOnlyFetch = textMaterialOnlyFetch
        self.textMaterialOnlyRuleList = textMaterialOnlyRuleList
    }

    func load(url: URL, timeout: TimeInterval, save: Bool,
              captureArchiveData: Bool = false,
              acceptResult: @escaping () -> Bool)
        async -> PageSaver.LoadedPage? {
        self.save = save
        self.captureArchiveData = captureArchiveData
        self.acceptResult = acceptResult
        deadline = Date().addingTimeInterval(timeout)
        // The caller's token stands when the
        // operation began before this load; only a
        // load that is the whole operation captures
        // its generation here, as it begins.
        if saveToken == nil {
            saveToken = PageArchiveStore.saveToken()
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        if textMaterialOnlyFetch {
            // No page script runs and only HTML,
            // images and SVG are fetched. The app's
            // own scripts (the
            // storage bridge, taking the HTML out)
            // are not page script and still run.
            configuration.defaultWebpagePreferences
                .allowsContentJavaScript = false
            if let textMaterialOnlyRuleList {
                configuration.userContentController
                    .add(textMaterialOnlyRuleList)
            }
        }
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
        // Cancelling the caller (stopping an update,
        // the background overall limit) stops this
        // load and answers nil, instead of letting
        // the page load on to its timeout behind a
        // check nobody is waiting for.
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                webView.load(request)
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(timeout))
                    self?.finish(nil)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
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
        // Collect the page's own records first, the
        // same collect the screen makes before
        // leaving: the bridge is installed here too,
        // and without the flush an IndexedDB write
        // made just before the load finished would
        // only ride the pagehide safety net of a web
        // view that is about to be discarded. This
        // runs for a login screen and an error
        // response too, exactly as the record
        // collect on screen does; whether the page
        // may be saved is judged afterwards, as
        // before. Bounded by what is left of the
        // load timeout, so it cannot hold the load
        // open past it.
        let remaining = deadline.map {
            $0.timeIntervalSinceNow
        } ?? 0
        Task { @MainActor [weak self] in
            await PageStorageCapture.collect(
                from: webView, timeout: remaining)
            guard let self, !self.finished else {
                return
            }
            self.finishLoadedPage(webView)
        }
    }

    private func finishLoadedPage(_ webView: WKWebView) {
        guard let finalURL = webView.url else {
            finish(nil)
            return
        }
        if let statusCode,
           UpdateLinkBrokenJudgement
               .isErrorStatus(statusCode) {
            // A caller capturing the page for the
            // unified novel update still needs the
            // status, to judge the broken-link mark
            // from the update's own response. Every
            // other caller keeps the old nil.
            if captureArchiveData {
                finish(PageSaver.LoadedPage(
                    saveSucceeded: false, html: "",
                    finalURL: finalURL,
                    statusCode: statusCode))
            } else {
                finish(nil)
            }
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
                    // The token was captured when
                    // this load (or the caller's
                    // operation) began; without one
                    // there is no generation to judge
                    // against, so nothing is saved
                    // rather than capturing a fresh
                    // one here.
                    if let token = self.saveToken {
                        saveSucceeded =
                            await BackgroundDiagnosticRun
                            .$current.withValue(
                                self.diagnostic) {
                                await PageSaver.save(
                                    webView: webView,
                                    itemID: self.itemID,
                                    registeredURL:
                                        self.registeredURL,
                                    pageURL: finalURL,
                                    statusCode: status,
                                    etag: self.etag,
                                    lastModified:
                                        self.lastModified,
                                    token: token,
                                    origin: self.origin,
                                    itemOverride:
                                        self.itemOverride,
                                    acceptResult: {
                                        [weak self] in
                                        guard let self,
                                              !self.finished
                                        else {
                                            return false
                                        }
                                        return self
                                            .acceptResult()
                                    })
                            }
                    } else {
                        saveSucceeded = false
                    }
                }
                var archiveData: Data?
                if self.captureArchiveData, !self.save {
                    // The same wait and archive creation
                    // as a save, held unsaved: the
                    // caller compares this archive
                    // against the saved page and only
                    // then decides to store it.
                    if !self.textMaterialOnlyFetch {
                        await NovelBodyExtractionService
                            .waitBeforeSave(
                                itemID: self.itemID,
                                pageURL: finalURL,
                                itemOverride:
                                    self.itemOverride)
                    }
                    guard !self.finished,
                          webView.url == finalURL,
                          self.acceptResult() else {
                        self.finish(nil)
                        return
                    }
                    archiveData = await withCheckedContinuation {
                        continuation in
                        webView.createWebArchiveData { result in
                            continuation.resume(
                                returning: try? result.get())
                        }
                    }
                    guard let archiveData,
                          !archiveData.isEmpty,
                          !self.finished,
                          self.acceptResult() else {
                        self.finish(nil)
                        return
                    }
                }
                if self.save, saveSucceeded {
                    // The state check reads the
                    // catalogue and the page's own
                    // files; off the main actor, like
                    // the save writing itself.
                    let itemID = self.itemID
                    let registeredURL = self.registeredURL
                    savedState = await Task.detached(
                        priority: .userInitiated
                    ) {
                        PageArchiveStore.savedPageState(
                            itemID: itemID,
                            registeredURL: registeredURL,
                            pageURL: finalURL)
                    }.value
                    saveSucceeded = savedState?.isComplete == true
                }
                self.finish(PageSaver.LoadedPage(
                    saveSucceeded: saveSucceeded,
                    savedState: savedState,
                    html: html, finalURL: finalURL,
                    statusCode: status,
                    archiveData: archiveData,
                    etag: self.etag,
                    lastModified: self.lastModified))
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
