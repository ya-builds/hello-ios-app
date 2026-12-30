import Foundation

// MARK: - Same-URL registrations (shared saved pages)

/// Several registrations can point at the same URL; their
/// saved pages are one shared set. The current reading
/// position stays per registration, but the rules that
/// protect the shared pages follow the strictest
/// registration: the hardest-to-delete saved-page setting
/// and the strictest fetch condition
/// (手動 > キャッシュ利用 > Wi-Fi時のみ > 常時).
/// Archived and deletion-pending registrations still count
/// as remaining registrations here; a registration stops
/// counting only when its deletion is finalised.
enum SameURLSiteGroup {
    /// Identity of a registered site URL, using the same
    /// normalisation saved pages use: scheme and host case,
    /// a default port and the fragment are folded, while
    /// http vs https and a trailing slash stay different.
    static func key(for item: LinkItem) -> String? {
        guard let url = item.url else { return nil }
        return PageArchiveStore.normalizedRegisteredURLKey(url)
    }

    static func registrations(
        of item: LinkItem, in all: [LinkItem]
    ) -> [LinkItem] {
        guard let groupKey = key(for: item) else { return [item] }
        let group = all.filter { key(for: $0) == groupKey }
        return group.isEmpty ? [item] : group
    }

    /// Strictness order for fetch conditions; larger is
    /// stricter (fetches less readily).
    static func strictness(of timing: CheckTiming) -> Int {
        switch timing {
        case .always: return 0
        case .wifiOnly: return 1
        case .cache: return 2
        case .manual: return 3
        }
    }

    static func stricter(
        _ lhs: CheckTiming, _ rhs: CheckTiming
    ) -> CheckTiming {
        strictness(of: lhs) >= strictness(of: rhs) ? lhs : rhs
    }

    /// One registration's own fetch condition. An
    /// update-excluded site counts as 手動, as everywhere
    /// else in the app.
    static func ownTiming(
        of item: LinkItem, global: CheckTiming
    ) -> CheckTiming {
        if item.isUpdateExcludedSite { return .manual }
        return item.checkTiming.flatMap(CheckTiming.init(rawValue:))
            ?? global
    }

    /// The fetch condition the shared saved pages follow:
    /// the strictest among the same-URL registrations.
    static func effectiveTiming(
        for item: LinkItem, in all: [LinkItem],
        global: CheckTiming
    ) -> CheckTiming {
        registrations(of: item, in: all)
            .map { ownTiming(of: $0, global: global) }
            .max { strictness(of: $0) < strictness(of: $1) }
            ?? ownTiming(of: item, global: global)
    }

    /// The same judgement for many registrations at once:
    /// every registration is grouped by its URL key once,
    /// then each item reads its group's strictest timing.
    /// The list rows use this so drawing N rows does not
    /// scan all registrations N times. Results match
    /// `effectiveTiming(for:in:global:)` item by item,
    /// including a registration with no usable URL (its
    /// own timing) and one missing from `all` (its group
    /// is empty, so its own timing, as before).
    static func effectiveTimings(
        for items: [LinkItem], in all: [LinkItem],
        global: CheckTiming
    ) -> [UUID: CheckTiming] {
        var strictestByKey: [String: CheckTiming] = [:]
        for registration in all {
            guard let groupKey = key(for: registration)
            else { continue }
            let own = ownTiming(of: registration, global: global)
            if let current = strictestByKey[groupKey] {
                strictestByKey[groupKey] = stricter(current, own)
            } else {
                strictestByKey[groupKey] = own
            }
        }
        var result: [UUID: CheckTiming] = [:]
        for item in items {
            if let groupKey = key(for: item),
               let strictest = strictestByKey[groupKey] {
                result[item.id] = strictest
            } else {
                result[item.id] = ownTiming(
                    of: item, global: global)
            }
        }
        return result
    }

    /// Hardness order for the saved-page deletion scope;
    /// larger is harder to delete.
    static func deleteHardness(of scope: String) -> Int {
        switch scope {
        case "never": return 2
        case "read": return 1
        default: return 0
        }
    }

    static func harderScope(_ lhs: String, _ rhs: String) -> String {
        deleteHardness(of: lhs) >= deleteHardness(of: rhs)
            ? lhs : rhs
    }

    /// The deletion scope the shared saved pages follow:
    /// the hardest to delete among the same-URL
    /// registrations (消さない > 既読は消せる > 全部消せる).
    static func effectiveDeleteScope(
        for item: LinkItem, in all: [LinkItem]
    ) -> String {
        registrations(of: item, in: all)
            .map(\.savedPageDeleteScope)
            .max { deleteHardness(of: $0) < deleteHardness(of: $1) }
            ?? item.savedPageDeleteScope
    }
}

// MARK: - Login-page detection (generic)

/// Whether a fetched page looks like a login screen rather
/// than the page body. Generic signals only (password
/// field, login wording, login-shaped URL); no site is
/// special-cased. Used for automatic fetches (update check,
/// prefetch, saved-page pending) so a login screen never
/// overwrites the saved body. A page the user opens by hand
/// is saved as before, login screen included.
///
/// The judgement is deliberately biased towards detecting:
/// a false positive only delays one automatic update (and
/// shows it as failed), while a false negative replaces
/// the saved body with a login screen. A long article that
/// merely carries a login form in its header is not
/// treated as a login screen.
enum LoginPageDetector {
    struct Assessment {
        var hasPasswordField = false
        var hasLoginWording = false
        var urlLooksLogin = false
        var textLengthCategory = "本文なし"
        var isLikelyLoginPage = false
    }

    static func assess(url: URL, html: String?) -> Assessment {
        let urlText = (url.absoluteString.removingPercentEncoding
            ?? url.absoluteString).lowercased()
        let urlLooksLogin = [
            "/login", "/signin", "/sign-in", "/auth",
            "login?", "signin?", "ログイン", "サインイン"
        ].contains { urlText.contains($0) }
        var result = Assessment(urlLooksLogin: urlLooksLogin)
        guard let html, !html.isEmpty else { return result }
        let lower = html.lowercased()
        result.hasPasswordField = lower.contains("type=\"password\"")
            || lower.contains("type='password'")
            || lower.contains("type=password")
        result.hasLoginWording = [
            "ログイン", "サインイン", "sign in", "log in", "login"
        ].contains { lower.contains($0) }
        let textLength = visibleTextLength(of: html)
        result.textLengthCategory = textLength < 1500
            ? "短い" : (textLength < 4000 ? "中くらい" : "長い")
        guard result.hasPasswordField
            || (urlLooksLogin && result.hasLoginWording)
        else { return result }
        if result.hasPasswordField,
           urlLooksLogin || result.hasLoginWording {
            result.isLikelyLoginPage = textLength < 4000
        } else {
            result.isLikelyLoginPage = urlLooksLogin
                && result.hasLoginWording && textLength < 1500
        }
        return result
    }

    static func isLikelyLoginPage(url: URL, html: String?) -> Bool {
        assess(url: url, html: html).isLikelyLoginPage
    }

    static func recordDiagnostic(
        url: URL, assessment: Assessment, entrance: String
    ) {
        PageDiagnostic.record(
            "ログイン判定 入口=\(entrance) host=\(url.host ?? "-")"
                + " password=\(assessment.hasPasswordField)"
                + " 文言=\(assessment.hasLoginWording)"
                + " URL形=\(assessment.urlLooksLogin)"
                + " 本文量=\(assessment.textLengthCategory)"
                + " 判定=\(assessment.isLikelyLoginPage)")
    }

    private static func visibleTextLength(of html: String) -> Int {
        var text = html
        for pattern in [
            "(?is)<script.*?</script>",
            "(?is)<style.*?</style>",
            "(?s)<[^>]+>"
        ] {
            text = text.replacingOccurrences(
                of: pattern, with: " ",
                options: .regularExpression)
        }
        return text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .count
    }
}

// MARK: - Saved-page save verification

/// Whether a save actually landed. `PageSaver` does not
/// report its result, so the catalogue (centre data) is
/// compared before and after: a save that created the
/// archive but could not be written (too large, archive
/// creation failed) leaves the catalogue entry untouched.
/// Any catalogue row for the page URL counts, because
/// same-URL registrations share the saved pages and the
/// row may sit under another registration.
enum SavedPageSaveVerifier {
    struct Snapshot: Equatable {
        var savedAt: Date?
        var byteCount: Int64?
        var fileSavedAt: Date?
        var fileByteCount: Int64?
        var fileName: String?
        var isComplete = false
    }

    static func snapshot(
        itemID: UUID, registeredURL: URL? = nil, pageURL: URL
    ) -> Snapshot {
        let key = PageArchiveStore.normalizedPageKey(pageURL)
        let entry = CoreDatabase.savedPageCatalog()
            .filter { $0.normalizedURL == key }
            .max { $0.savedAt < $1.savedAt }
        let state = PageArchiveStore.savedPageState(
            itemID: itemID, registeredURL: registeredURL,
            pageURL: pageURL)
        return Snapshot(
            savedAt: entry?.savedAt, byteCount: entry?.byteCount,
            fileSavedAt: state.savedAt,
            fileByteCount: state.byteCount,
            fileName: state.fileName,
            isComplete: state.isComplete)
    }

    /// True only when a complete archive/metadata pair is
    /// present after the save and is newer than before, or
    /// is a first complete save. A catalogue row alone
    /// never counts as a saved page.
    static func didSave(
        itemID: UUID, registeredURL: URL? = nil,
        pageURL: URL, before: Snapshot
    ) -> Bool {
        let after = snapshot(
            itemID: itemID, registeredURL: registeredURL,
            pageURL: pageURL)
        guard after.isComplete,
              let afterSavedAt = after.fileSavedAt
        else { return false }
        guard let beforeSavedAt = before.fileSavedAt,
              before.isComplete else { return true }
        if afterSavedAt > beforeSavedAt { return true }
        return afterSavedAt >= beforeSavedAt
            && (after.fileByteCount != before.fileByteCount
                || after.fileName != before.fileName)
    }
}

// MARK: - Automatic page fetch with login guard

/// One automatic fetch-and-save (prefetch / saved-page
/// pending): loads the page through the shared page saver
/// exactly like opening it, but a login-looking result is
/// not kept as the body — the previous saved page is
/// restored (or the just-saved login page removed when
/// there was none) — and a save that did not land is
/// reported as failure instead of success.
///
/// `PageSaver.load` saves before its HTML can be judged
/// here, so the previous archive is held aside and put
/// back when the result is a login screen. A
/// `shouldSave` decision inside `PageSaver` would avoid
/// the restore; until that API exists this keeps the
/// previous body intact with the existing API.
@MainActor
enum AutoPageFetcher {
    enum Outcome {
        case saved(PageSaver.LoadedPage)
        /// The page opened but looks like a login screen;
        /// the previous saved page was kept.
        case loginPage
        /// The page opened but saving it failed.
        case saveFailed
        /// The page could not be opened at all.
        case fetchFailed
    }

    static func fetchAndSave(
        itemID: UUID, registeredURL: URL?, url: URL,
        timeout: TimeInterval,
        origin: PageArchiveStore.SaveOrigin = .autoUpdate,
        itemOverride: LinkItem? = nil,
        acceptResult: @escaping () -> Bool = { true }
    ) async -> Outcome {
        let previous = PageArchiveStore.load(
            itemID: itemID, registeredURL: registeredURL,
            expectedURL: url)
        let previousIsThisPage = previous.map {
            PageArchiveStore.normalizedPageKey($0.pageURL)
                == PageArchiveStore.normalizedPageKey(url)
        } ?? false
        let before = SavedPageSaveVerifier.snapshot(
            itemID: itemID, registeredURL: registeredURL,
            pageURL: url)
        guard let loaded = await PageSaver.load(
            itemID: itemID, registeredURL: registeredURL,
            url: url, timeout: timeout,
            save: true, origin: origin,
            itemOverride: itemOverride,
            acceptResult: acceptResult)
        else { return .fetchFailed }
        if let status = loaded.statusCode,
           UpdateLinkBrokenJudgement
               .isErrorStatus(status) {
            return .fetchFailed
        }
        let assessment = LoginPageDetector.assess(
            url: loaded.finalURL, html: loaded.html)
        LoginPageDetector.recordDiagnostic(
            url: loaded.finalURL, assessment: assessment,
            entrance: origin.rawValue)
        if assessment.isLikelyLoginPage {
            // Only the version this fetch just saved may be
            // removed or replaced. If a manual save landed
            // after it, the current complete pair is newer
            // and is left exactly as it is.
            let current = PageArchiveStore.savedPageState(
                itemID: itemID, registeredURL: registeredURL,
                pageURL: loaded.finalURL)
            let stillJustSaved = loaded.savedState.map {
                current.isComplete
                    && current.savedAt == $0.savedAt
                    && current.byteCount == $0.byteCount
                    && current.fileName == $0.fileName
            } ?? false
            if stillJustSaved {
                if let previous, previousIsThisPage,
                   PageArchiveStore.normalizedPageKey(previous.pageURL)
                    == PageArchiveStore.normalizedPageKey(loaded.finalURL) {
                    let extraction =
                        await NovelBodyExtractionService.prepare(
                            itemID: itemID,
                            registeredURL: registeredURL,
                            pageURL: previous.pageURL,
                            archiveData: previous.data,
                            itemOverride: itemOverride)
                    PageArchiveStore.save(
                        itemID: itemID, registeredURL: registeredURL,
                        pageURL: previous.pageURL,
                        data: previous.data,
                        novelExtraction: extraction.record,
                        novelLinkRecord: extraction.linkRecord,
                        discardPageData:
                            extraction.discardPageData,
                        origin: origin)
                } else if let savedState = loaded.savedState {
                    PageArchiveStore.removePages(
                        itemID: itemID, registeredURL: registeredURL,
                        pageURLs: [loaded.finalURL],
                        caller: "ログイン判定",
                        expectedState: savedState)
                }
            } else {
                PageDiagnostic.record(
                    "ログイン判定削除見送り 入口=\(origin.rawValue)"
                        + " host=\(loaded.finalURL.host ?? "-")"
                        + " 理由=保存版が変わった")
            }
            return .loginPage
        }
        guard loaded.saveSucceeded else { return .saveFailed }
        // The archive is saved under the final URL, which
        // a redirect may have changed.
        let finalBefore = PageArchiveStore.normalizedPageKey(
            loaded.finalURL)
            == PageArchiveStore.normalizedPageKey(url)
            ? before
            : SavedPageSaveVerifier.Snapshot()
        guard SavedPageSaveVerifier.didSave(
            itemID: itemID, registeredURL: registeredURL,
            pageURL: loaded.finalURL, before: finalBefore)
        else { return .saveFailed }
        return .saved(loaded)
    }
}

// MARK: - Saved-page pending (保存待ち)

/// One page the user tried to open while it was not saved
/// and could not be fetched (offline display). It is
/// fetched at the site's next update opportunity for the
/// fetch condition captured when it was queued, and stays
/// queued until it is saved or the user cancels it;
/// failures never remove it automatically. One entry per
/// site and page URL; external links queue the same way.
/// No count or age limit.
struct SavedPagePendingEntry: Identifiable, Codable, Equatable {
    var id: UUID
    var siteID: UUID
    /// Site name when queued, shown if the site is gone
    /// from the list the cleanup screen can see.
    var siteTitle: String
    var urlString: String
    var normalizedURL: String
    /// Fetch condition captured when queued (raw value of
    /// `CheckTiming`); later setting changes do not move
    /// this entry to a different opportunity.
    var timingRaw: String
    var createdAt: Date
    var failureCount: Int
    var lastAttemptAt: Date?

    var url: URL? { URL(string: urlString) }
    var timing: CheckTiming {
        CheckTiming(rawValue: timingRaw) ?? .always
    }
}

/// Persistence for saved-page pending entries. Like the
/// check validators and site-check marks, this is a small
/// on-device store in UserDefaults through `StoredJSON`;
/// it is not centre data. It travels in ZIP backups in
/// the catalogue (`pendingSavedPages`), converted by
/// `backupEntries(sites:)` and restored by
/// `replaceWithRestored` / `addMissingRestored` below.
enum SavedPagePendingStore {
    private static let key = "pocketLink.savedPagePending.v1"
    private static let lock = NSLock()

    private static func loadLocked() -> [SavedPagePendingEntry] {
        StoredJSON.load(
            [SavedPagePendingEntry].self, key: key,
            defaults: .standard) ?? []
    }

    private static func saveLocked(
        _ entries: [SavedPagePendingEntry]
    ) {
        StoredJSON.save(entries, key: key, defaults: .standard)
    }

    static func all() -> [SavedPagePendingEntry] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    /// Cleanup-screen order: entries that failed three or
    /// more times first, then oldest first within each
    /// group.
    static func sortedForCleanup(
        _ entries: [SavedPagePendingEntry]
    ) -> [SavedPagePendingEntry] {
        entries.sorted {
            let lhsFailed = $0.failureCount >= 3
            let rhsFailed = $1.failureCount >= 3
            if lhsFailed != rhsFailed { return lhsFailed }
            if $0.createdAt != $1.createdAt {
                return $0.createdAt < $1.createdAt
            }
            return $0.urlString < $1.urlString
        }
    }

    /// Queues a page. The same site and page URL queue
    /// only once; queueing again keeps the original entry
    /// (its captured condition and failure count).
    @discardableResult
    static func add(
        siteID: UUID, siteTitle: String, url: URL,
        timing: CheckTiming
    ) -> SavedPagePendingEntry? {
        guard url.scheme == "http" || url.scheme == "https"
        else { return nil }
        let normalized = PageArchiveStore.normalizedPageKey(url)
        lock.lock()
        defer { lock.unlock() }
        var entries = loadLocked()
        if let existing = entries.first(where: {
            $0.siteID == siteID && $0.normalizedURL == normalized
        }) {
            return existing
        }
        let entry = SavedPagePendingEntry(
            id: UUID(), siteID: siteID, siteTitle: siteTitle,
            urlString: url.absoluteString,
            normalizedURL: normalized,
            timingRaw: timing.rawValue,
            createdAt: Date(), failureCount: 0,
            lastAttemptAt: nil)
        entries.append(entry)
        saveLocked(entries)
        return entry
    }

    /// Drops the entry for a page that has just been
    /// saved by another path (opened online, manual
    /// reload), so it is not fetched again later.
    static func remove(siteID: UUID, url: URL) {
        let normalized = PageArchiveStore.normalizedPageKey(url)
        lock.lock()
        defer { lock.unlock() }
        var entries = loadLocked()
        entries.removeAll {
            $0.siteID == siteID && $0.normalizedURL == normalized
        }
        saveLocked(entries)
    }

    static func remove(id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        var entries = loadLocked()
        entries.removeAll { $0.id == id }
        saveLocked(entries)
    }

    /// Cancels every entry of a site whose deletion was
    /// finalised.
    static func removeForSites(_ siteIDs: Set<UUID>) {
        guard !siteIDs.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var entries = loadLocked()
        entries.removeAll { siteIDs.contains($0.siteID) }
        saveLocked(entries)
    }

    /// Cancels every entry (saved pages were all
    /// deleted, so nothing may be fetched back).
    static func cancelAll() {
        lock.lock()
        defer { lock.unlock() }
        saveLocked([])
    }

    /// Cancels every entry except the named sites'
    /// (saved pages were deleted except those sites').
    /// Entries whose site no longer exists are cancelled
    /// too: their pages went with the same clear.
    static func cancelExcept(siteIDs keptSiteIDs: Set<UUID>) {
        lock.lock()
        defer { lock.unlock() }
        let entries = loadLocked()
        let kept = entries.filter {
            keptSiteIDs.contains($0.siteID)
        }
        if kept.count != entries.count {
            saveLocked(kept)
        }
    }

    /// Cancels the named pages' entries for the named
    /// sites (read pages being deleted, for example, so
    /// a deleted page is not fetched back). Other pages
    /// and other sites keep waiting.
    static func cancel(
        siteIDs: Set<UUID>, pageURLs: [URL]
    ) {
        guard !siteIDs.isEmpty, !pageURLs.isEmpty else { return }
        let keys = Set(pageURLs.map {
            PageArchiveStore.normalizedPageKey($0)
        })
        lock.lock()
        defer { lock.unlock() }
        let entries = loadLocked()
        let kept = entries.filter {
            !(siteIDs.contains($0.siteID)
                && keys.contains($0.normalizedURL))
        }
        if kept.count != entries.count {
            saveLocked(kept)
        }
    }

    static func recordFailure(id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        var entries = loadLocked()
        guard let index = entries.firstIndex(
            where: { $0.id == id }) else { return }
        entries[index].failureCount += 1
        entries[index].lastAttemptAt = Date()
        saveLocked(entries)
    }

    /// Entries whose site no longer exists (deleted and
    /// finalised through an entrance that did not cancel
    /// them, or restored without their site). They are
    /// never dropped automatically: the cleanup screen
    /// lists them and only the user cancels them. Empty
    /// while the site data cannot be read (before the
    /// first database, or while the sites unit is
    /// protected), so unreadable data never makes a live
    /// entry look orphaned.
    static func orphanEntries() -> [SavedPagePendingEntry] {
        guard !StartupGuard.isProtected("sites") else { return [] }
        let data = CoreDatabase.loadLinkData()
        guard data.hasData else { return [] }
        let known = Set(
            data.items.map(\.id)
                + data.deletionPendingItems.map(\.id))
        return all().filter { !known.contains($0.siteID) }
    }

    /// Cleanup targets (お掃除対象) among the pending
    /// entries: entries that failed three or more times,
    /// and entries whose site no longer exists. They are
    /// counted alongside the orphaned files without
    /// being deletion targets themselves; cancelling one
    /// is always the user's own confirmed action.
    static func cleanupTargetCount() -> Int {
        let orphanIDs = Set(orphanEntries().map(\.id))
        return all().filter {
            $0.failureCount >= 3 || orphanIDs.contains($0.id)
        }.count
    }

    // MARK: Backup form

    /// The queue in backup form, for the ZIP catalogue.
    /// The live queue holds one entry per site and page,
    /// but the backup form holds one per page (the same
    /// page queued through several same-URL registrations
    /// is one 保存待ち under saved-page sharing, and the
    /// catalogue reader rejects a repeated page), so
    /// same-page entries merge: the strictest captured
    /// fetch condition, the highest failure count, the
    /// earliest queue date and the latest attempt are
    /// kept, so a restore never fetches sooner or resets
    /// the お掃除確認 threshold. The entry is attached to
    /// a registration that can still fetch it when one
    /// exists (not archived, not deletion-pending), then
    /// the earliest queued. `sites` supplies each site's
    /// registered URL for the restore mapping; an entry
    /// whose site is not in `sites` still travels with
    /// its site ID and title. An empty queue returns an
    /// empty array, which the catalogue records as
    /// "recorded, nothing waiting".
    static func backupEntries(
        sites: [LinkItem]
    ) -> [SavedPageBackupManifest.PendingSavedPage] {
        backupForm(of: all(), sites: sites)
    }

    private static func backupForm(
        of entries: [SavedPagePendingEntry],
        sites: [LinkItem]
    ) -> [SavedPageBackupManifest.PendingSavedPage] {
        let sitesByID = Dictionary(
            sites.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        var groups: [String: [SavedPagePendingEntry]] = [:]
        for entry in entries {
            // The key is recomputed from the URL, never
            // trusted from storage: an entry queued under
            // an older normalisation must not make the
            // whole ZIP unreadable on restore (the reader
            // checks the recorded key against the URL).
            // An entry with no fetchable URL cannot be
            // restored either, so it does not travel.
            guard let url = entry.url,
                  url.scheme == "http" || url.scheme == "https"
            else { continue }
            groups[PageArchiveStore.normalizedPageKey(url),
                   default: []].append(entry)
        }
        let merged = groups.values.map {
            group -> SavedPageBackupManifest.PendingSavedPage in
            func rank(_ entry: SavedPagePendingEntry) -> Int {
                guard let site = sitesByID[entry.siteID]
                else { return 2 }
                return site.isArchived == true
                    || site.deletionPendingAt != nil ? 1 : 0
            }
            let chosen = group.sorted { lhs, rhs in
                if rank(lhs) != rank(rhs) {
                    return rank(lhs) < rank(rhs)
                }
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.urlString < rhs.urlString
            }.first ?? group[0]
            let site = sitesByID[chosen.siteID]
            return SavedPageBackupManifest.PendingSavedPage(
                siteID: chosen.siteID,
                siteTitle: site?.title ?? chosen.siteTitle,
                siteURLString: site?.urlString,
                pageURLString: chosen.urlString,
                normalizedURL: chosen.url.map {
                    PageArchiveStore.normalizedPageKey($0)
                } ?? chosen.normalizedURL,
                checkTimingRawValue: group
                    .map(\.timing)
                    .reduce(chosen.timing) {
                        SameURLSiteGroup.stricter($0, $1)
                    }
                    .rawValue,
                failureCount: group
                    .map(\.failureCount).max() ?? 0,
                queuedAt: group.map(\.createdAt).min(),
                lastAttemptAt: group
                    .compactMap(\.lastAttemptAt).max())
        }
        return merged.sorted { lhs, rhs in
            let lhsQueued = lhs.queuedAt ?? .distantPast
            let rhsQueued = rhs.queuedAt ?? .distantPast
            if lhsQueued != rhsQueued {
                return lhsQueued < rhsQueued
            }
            return lhs.normalizedURL < rhs.normalizedURL
        }
    }

    /// Replace restore (リンク置換 with a recorded
    /// 保存待ち): the queue becomes the backup's list as
    /// written. An entry whose site is not among the
    /// restored `sites` keeps its original site ID (an
    /// orphan, exactly as it was in the backup, like a
    /// restored saved page); an entry with no site ID
    /// and no URL match has nothing to attach to and is
    /// skipped.
    static func replaceWithRestored(
        _ restored: [SavedPageBackupManifest.PendingSavedPage],
        sites: [LinkItem]
    ) {
        let entries = restoredEntries(
            restored, sites: sites,
            keepUnmappedSiteID: true)
        lock.lock()
        defer { lock.unlock() }
        saveLocked(entries)
    }

    /// Add restore (リンク追加): only pages not already
    /// queued join, by normalized page URL
    /// (`PendingSavedPageBackupMerge.addingMissing`);
    /// what is already queued keeps its site, captured
    /// condition and failure count untouched, including
    /// the same page queued through several
    /// registrations. An entry whose site cannot be
    /// mapped to `sites` is skipped, since there is no
    /// site to attach it to.
    static func addMissingRestored(
        _ restored: [SavedPageBackupManifest.PendingSavedPage],
        sites: [LinkItem]
    ) {
        lock.lock()
        defer { lock.unlock() }
        let current = loadLocked()
        let merged = PendingSavedPageBackupMerge
            .addingMissing(
                current: backupForm(of: current, sites: sites),
                restored: restored)
        // Recomputed keys, as in `backupForm`, so an
        // entry queued under an older normalisation
        // still counts as already queued.
        let currentKeys = Set(current.compactMap { entry in
            entry.url.map {
                PageArchiveStore.normalizedPageKey($0)
            }
        })
        let additions = merged.filter {
            !currentKeys.contains($0.normalizedURL)
        }
        let newEntries = restoredEntries(
            additions, sites: sites,
            keepUnmappedSiteID: false)
            .filter { !currentKeys.contains($0.normalizedURL) }
        guard !newEntries.isEmpty else { return }
        saveLocked(current + newEntries)
    }

    /// Backup form back to live entries. The site is
    /// mapped by ID first and by registered URL second
    /// (the same normalisation as saved-page sharing, so
    /// scheme/host case, a default port and a fragment
    /// do not break the match, while http vs https and a
    /// trailing slash stay different sites). A missing
    /// or unknown fetch condition follows the mapped
    /// site's current condition, as a fresh queue entry
    /// would. Validators in the backup form (etag /
    /// lastModified) have no live field and are dropped.
    private static func restoredEntries(
        _ restored: [SavedPageBackupManifest.PendingSavedPage],
        sites: [LinkItem],
        keepUnmappedSiteID: Bool
    ) -> [SavedPagePendingEntry] {
        let siteByID = Dictionary(
            sites.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        var siteByRegisteredKey: [String: LinkItem] = [:]
        for site in sites {
            guard let url = site.url else { continue }
            let key = PageArchiveStore
                .normalizedRegisteredURLKey(url)
            if siteByRegisteredKey[key] == nil {
                siteByRegisteredKey[key] = site
            }
        }
        let globalTiming = CheckTiming(
            rawValue: AppSettings.string(
                .checkTiming, defaults: .standard)) ?? .always
        var seen: Set<String> = []
        var result: [SavedPagePendingEntry] = []
        for pending in restored {
            guard let pageURL = URL(
                    string: pending.pageURLString),
                  pageURL.scheme == "http"
                    || pageURL.scheme == "https"
            else { continue }
            let normalized = PageArchiveStore
                .normalizedPageKey(pageURL)
            guard seen.insert(normalized).inserted
            else { continue }
            let mapped = pending.siteID
                .flatMap { siteByID[$0] }
                ?? pending.siteURLString
                    .flatMap { URL(string: $0) }
                    .flatMap {
                        siteByRegisteredKey[
                            PageArchiveStore
                                .normalizedRegisteredURLKey($0)]
                    }
            let siteID: UUID
            let siteTitle: String
            if let mapped {
                siteID = mapped.id
                siteTitle = mapped.title
            } else if keepUnmappedSiteID,
                      let originalID = pending.siteID {
                siteID = originalID
                siteTitle = pending.siteTitle ?? ""
            } else {
                continue
            }
            let timing = pending.checkTimingRawValue
                .flatMap(CheckTiming.init(rawValue:))
                ?? mapped.map {
                    SameURLSiteGroup.ownTiming(
                        of: $0, global: globalTiming)
                }
                ?? globalTiming
            result.append(SavedPagePendingEntry(
                id: UUID(), siteID: siteID,
                siteTitle: siteTitle,
                urlString: pending.pageURLString,
                normalizedURL: normalized,
                timingRaw: timing.rawValue,
                createdAt: pending.queuedAt ?? Date(),
                failureCount: max(0, pending.failureCount),
                lastAttemptAt: pending.lastAttemptAt))
        }
        return result
    }
}

// MARK: - Saved-page pending processing

/// Fetches queued pages at the update opportunity that
/// matches each entry's captured fetch condition:
///
/// - 常時: when connectivity returns (also foreground /
///   background update while online)
/// - Wi-Fi時のみ: on Wi-Fi (or a manual update the user
///   explicitly started)
/// - 手動: at a manual update of that site
/// - キャッシュ利用: when the site is opened (or a manual
///   update)
///
/// A stricter same-URL registration raises the required
/// opportunity, so a shared page is never fetched against
/// another registration's condition. Archived sites pause
/// (entries stay and resume when unarchived);
/// deletion-pending sites pause until the deletion is
/// finalised (which cancels) or undone. Success removes
/// the entry silently; failure counts and keeps it.
/// Attempts are not started while known offline, so being
/// offline never inflates the failure count.
@MainActor
enum SavedPagePendingProcessor {
    enum Opportunity {
        /// Connectivity (re)appeared or the app came to
        /// the foreground online.
        case connectivity(isWiFi: Bool)
        /// Background update run.
        case background(isWiFi: Bool)
        /// The user manually updated this site.
        case manualUpdate(siteID: UUID, isOnline: Bool, isWiFi: Bool)
        /// The user opened this site.
        case siteOpened(siteID: UUID, isOnline: Bool, isWiFi: Bool)
    }

    private static var inFlightIDs: Set<UUID> = []
    private static var isProcessing = false

    static func process(
        opportunity: Opportunity,
        mode: UpdateMode = .screen,
        deadline: Date? = nil,
        tag: String? = nil,
        diagnostic: BackgroundDiagnosticRun? = nil
    ) async {
        // One pass at a time; opportunities that arrive
        // during a pass are covered by the next trigger
        // (foreground, connectivity, open, manual update).
        guard !isProcessing else {
            diagnostic?.skip(stage: "保存待ち", reason: "実行中")
            return
        }
        isProcessing = true
        defer { isProcessing = false }
        // Entries whose site no longer exists are not
        // dropped here; they stay for the cleanup screen
        // and are skipped below because no site matches.
        let entries = SavedPagePendingStore.all()
            .sorted { $0.createdAt < $1.createdAt }
        guard !entries.isEmpty else {
            diagnostic?.stage(
                "保存待ち", result: "対象0", counts: "対象=0")
            return
        }
        let opportunityLabel: String
        switch opportunity {
        case .connectivity: opportunityLabel = "接続復帰"
        case .background: opportunityLabel = "裏処理"
        case .manualUpdate: opportunityLabel = "手動更新"
        case .siteOpened: opportunityLabel = "サイトオープン"
        }
        var attempted = 0
        var succeededCount = 0
        var failedCount = 0
        var skippedCount = 0
        var timedOut = false
        PageDiagnostic.record(
            "一括開始 種別=保存待ち 機会=\(opportunityLabel)"
                + " 対象=\(entries.count)")
        diagnostic?.stage(
            "保存待ち", result: "開始",
            counts: "対象=\(entries.count)")
        defer {
            PageDiagnostic.record(
                "一括終了 種別=保存待ち 機会=\(opportunityLabel)"
                    + " 対象=\(entries.count) 実行=\(attempted)"
                    + " 成功=\(succeededCount) 失敗=\(failedCount)"
                    + " 見送り=\(skippedCount)")
            diagnostic?.stage(
                "保存待ち",
                result: timedOut
                    ? "時間切れ"
                    : (failedCount > 0 ? "失敗" : "成功"),
                reason: timedOut
                    ? "全体期限超過"
                    : (failedCount > 0 ? "取得失敗" : nil),
                counts: "対象=\(entries.count) 実行=\(attempted)"
                    + " 成功=\(succeededCount)"
                    + " 失敗=\(failedCount)"
                    + " 見送り=\(skippedCount)")
        }
        let data = CoreDatabase.loadLinkData()
        guard data.hasData else { return }
        let allRegistrations = data.items
            + data.deletionPendingItems
        let globalTiming = CheckTiming(
            rawValue: AppSettings.string(
                .checkTiming, defaults: .standard)) ?? .always
        let configuredTimeout = TimeInterval(
            TimeoutSettingsStore.parameters(for: mode)
                .prefetchSeconds)

        for entry in entries {
            if Task.isCancelled { return }
            if let deadline, Date() >= deadline {
                timedOut = true
                return
            }
            guard !inFlightIDs.contains(entry.id),
                  let url = entry.url,
                  let site = data.items.first(
                    where: { $0.id == entry.siteID })
            else { skippedCount += 1; continue }
            // Archived pauses; deletion-pending sites are
            // not in `items`, so they pause here too.
            guard site.isArchived != true else {
                skippedCount += 1; continue
            }
            if let tag, !tag.isEmpty, tag != "すべて" {
                if tag == "なし" {
                    guard site.tagNames.isEmpty else {
                        skippedCount += 1; continue
                    }
                } else {
                    guard site.tagNames.contains(tag)
                    else { skippedCount += 1; continue }
                }
            }
            let required = SameURLSiteGroup.stricter(
                entry.timing,
                SameURLSiteGroup.effectiveTiming(
                    for: site, in: allRegistrations,
                    global: globalTiming))
            guard isEligible(
                required: required, siteID: site.id,
                opportunity: opportunity)
            else { skippedCount += 1; continue }
            // Already saved by another path (opened online,
            // prefetch, a same-URL registration): the
            // purpose is met, drop silently.
            if PageArchiveStore.hasSavedPage(
                itemID: site.id, registeredURL: site.url,
                pageURL: url) {
                SavedPagePendingStore.remove(id: entry.id)
                skippedCount += 1
                continue
            }
            guard let timeout = UpdateDeadline.timeout(
                configured: configuredTimeout,
                deadline: deadline) else {
                timedOut = true
                return
            }
            attempted += 1
            inFlightIDs.insert(entry.id)
            let succeeded = await fetch(
                entry: entry, site: site, url: url,
                timeout: timeout, mode: mode,
                deadline: deadline)
            inFlightIDs.remove(entry.id)
            if succeeded {
                succeededCount += 1
                SavedPagePendingStore.remove(id: entry.id)
            } else if let deadline, Date() >= deadline {
                // Cut off by the whole update's deadline,
                // not by the site: leave the entry for the
                // next run without counting a failure.
                skippedCount += 1
                timedOut = true
                return
            } else {
                failedCount += 1
                SavedPagePendingStore.recordFailure(id: entry.id)
            }
        }
    }

    /// The post-save steps a prefetched page gets,
    /// shared by a pending page that just arrived: the
    /// remembered total may grow now that the page is
    /// actually saved (never before the save succeeds),
    /// and the list numbers recompute at once. Whether
    /// the arrived page counts toward the total and the
    /// saved-furthest figure (base-connected range only)
    /// is `NovelStore`'s judgement inside these calls.
    private static func noteSavedPageArrived(
        for site: LinkItem
    ) {
        if NovelStore.shared.isNovel(site) {
            NovelStore.shared.noteRememberedTotal(for: site)
        }
        NovelStore.shared.noteSavedPagesChanged(for: site)
    }

    private static func isEligible(
        required: CheckTiming, siteID: UUID,
        opportunity: Opportunity
    ) -> Bool {
        switch opportunity {
        case .connectivity(let isWiFi), .background(let isWiFi):
            switch required {
            case .always: return true
            case .wifiOnly: return isWiFi
            case .cache, .manual: return false
            }
        case .manualUpdate(let targetID, let isOnline, _):
            // A manual update is the user's explicit access
            // for this site, whatever the condition; it
            // still needs connectivity to attempt.
            return targetID == siteID && isOnline
        case .siteOpened(let targetID, let isOnline, let isWiFi):
            guard targetID == siteID, isOnline else {
                return false
            }
            switch required {
            case .always, .cache: return true
            case .wifiOnly: return isWiFi
            case .manual: return false
            }
        }
    }

    private static func fetch(
        entry: SavedPagePendingEntry, site: LinkItem,
        url: URL, timeout: TimeInterval, mode: UpdateMode,
        deadline: Date?
    ) async -> Bool {
        // Novel pages take a domain slot like an update
        // check, so pending fetches share the domain's
        // simultaneous-access limit and wait time.
        var gateHost: String?
        var gateToken: String?
        if NovelStore.shared.isNovel(site),
           let host = url.host,
           host.lowercased() == site.url?.host?.lowercased() {
            let settings = NovelStore.shared
                .domainSettings(forHost: host)
            gateToken = await NovelDomainGate.acquire(
                host: host, settings: settings,
                priority: .update, mode: mode,
                deadline: deadline)
            guard gateToken != nil else { return false }
            gateHost = host
        }
        defer {
            if let gateHost {
                NovelDomainGate.release(
                    host: gateHost, token: gateToken)
            }
        }
        guard let remainingTimeout = UpdateDeadline.timeout(
            configured: timeout,
            deadline: deadline) else { return false }
        let outcome = await AutoPageFetcher.fetchAndSave(
            itemID: site.id, registeredURL: site.url,
            url: url, timeout: remainingTimeout, origin: .pending,
            acceptResult: {
                guard let gateHost else { return true }
                return NovelDomainGate.isLeaseValid(
                    host: gateHost, token: gateToken)
            })
        if case .saved(let loaded) = outcome {
            // A novel page fetched for the pending queue
            // joins the previous/next chain like a
            // prefetched page.
            if NovelStore.shared.isNovel(site) {
                let store = NovelStore.shared
                store.recordEpisodeLinks(
                    itemID: site.id, current: loaded.finalURL,
                    previous: NovelLinkDetector.previousURL(
                        fromHTML: loaded.html,
                        currentURL: loaded.finalURL,
                        store: store),
                    next: NovelLinkDetector.nextURL(
                        fromHTML: loaded.html,
                        currentURL: loaded.finalURL,
                        store: store))
            }
            noteSavedPageArrived(for: site)
            return true
        }
        return false
    }
}
