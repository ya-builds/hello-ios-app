import SwiftUI
import WebKit

extension DynamicTypeSize {
    /// Whether the size in effect is larger than the standard
    /// size (`.large`). ContentView resolves the app's font
    /// size setting once into the environment: standard stays
    /// `.large`, the in-app large choice is `.xLarge`, and
    /// following the iPhone setting passes the system size
    /// (capped at `.xxxLarge`), so this is true exactly when
    /// the text on screen is larger than standard. Screens
    /// that adapt their layout to large text judge it here
    /// instead of restating the comparison.
    var isLargerThanStandard: Bool { self > .large }
}

// MARK: - Novel mode models

struct NovelDomainSettings: Codable, Equatable {
    var maxConcurrent: Int = 1
    var waitSeconds: Int = 1
    var prefetchCount: Int = 1
    var prefetchBasis: String = "current" // current / loaded
    /// Foreground auto-update interval in minutes; 0 = never
    /// auto-update (manual update still works).
    var autoUpdateIntervalMinutes: Int = 360

    init() {}
    enum CodingKeys: String, CodingKey { case maxConcurrent, waitSeconds, prefetchCount, prefetchBasis, autoUpdateIntervalMinutes }
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Out-of-range values are not moved to a nearby
        // value: that field alone returns to its initial
        // value and is reported in the restore preview.
        maxConcurrent = c.tolerantInt(
            forKey: .maxConcurrent, default: 1,
            label: "小説ドメイン別設定（同時アクセス数）",
            range: 1...3)
        waitSeconds = c.tolerantInt(
            forKey: .waitSeconds, default: 1,
            label: "小説ドメイン別設定（待ち時間）",
            range: 1...10)
        prefetchCount = c.tolerantInt(
            forKey: .prefetchCount, default: 1,
            label: "小説ドメイン別設定（先取り件数）",
            range: 0...20)
        if ![0, 1, 5, 10, 20].contains(prefetchCount) {
            decoder.decodeIssues?.recordUnreadable(
                "小説ドメイン別設定（先取り件数）")
            prefetchCount = 1
        }
        let basis = c.tolerantOptional(
            String.self, forKey: .prefetchBasis,
            label: "小説ドメイン別設定（先取り基準）")
        if let basis, basis != "current", basis != "loaded" {
            decoder.decodeIssues?.recordUnreadable(
                "小説ドメイン別設定（先取り基準）")
        }
        prefetchBasis = basis == "loaded" ? "loaded" : "current"
        autoUpdateIntervalMinutes = c.tolerantInt(
            forKey: .autoUpdateIntervalMinutes, default: 360,
            label: "小説ドメイン別設定（自動更新間隔）",
            range: 0...720)
        if ![0, 30, 60, 120, 360, 720]
            .contains(autoUpdateIntervalMinutes) {
            decoder.decodeIssues?.recordUnreadable(
                "小説ドメイン別設定（自動更新間隔）")
            autoUpdateIntervalMinutes = 360
        }
    }
    mutating func normalized() {
        maxConcurrent = min(3, max(1, maxConcurrent))
        waitSeconds = min(10, max(1, waitSeconds))
        if ![0, 1, 5, 10, 20].contains(prefetchCount) { prefetchCount = 1 }
        if prefetchBasis != "loaded" { prefetchBasis = "current" }
        if ![0, 30, 60, 120, 360, 720].contains(autoUpdateIntervalMinutes) {
            autoUpdateIntervalMinutes = 360
        }
    }
}

struct NovelSettings: Codable, Equatable {
    var enabled: Bool = true
    var domains: [String] = ["kakuyomu.jp", "ncode.syosetu.com"]
    var domainSettings: [String: NovelDomainSettings] = [:]
    var barPosition: String = "bottom" // bottom / top
    var autoMode: String = "off" // off / page / time
    var autoSeconds: Int = 30
    var fontScale: Double = 0 // 0 = 変更しない
    var background: String = "default" // default / white / cream / mint / dark

    init() {}

    enum CodingKeys: String, CodingKey {
        case enabled, domains, domainSettings, barPosition, autoMode, autoSeconds, fontScale, background
    }

    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = container.tolerant(
            Bool.self, forKey: .enabled, default: true,
            label: "小説モード")
        domains = container.contains(.domains)
            ? container.tolerantArray(
                String.self, forKey: .domains,
                label: "小説ドメイン")
            : ["kakuyomu.jp", "ncode.syosetu.com"]
        domainSettings = container.tolerantDictionary(
            NovelDomainSettings.self, forKey: .domainSettings,
            label: "小説ドメイン別設定")
        barPosition = container.tolerant(
            String.self, forKey: .barPosition, default: "bottom",
            label: "小説モードのバーの位置")
        if !["bottom", "top"].contains(barPosition) {
            decoder.decodeIssues?.recordUnreadable(
                "小説モードのバーの位置")
            barPosition = "bottom"
        }
        autoMode = container.tolerant(
            String.self, forKey: .autoMode, default: "off",
            label: "小説モードの自動送り")
        if !["off", "page", "time"].contains(autoMode) {
            decoder.decodeIssues?.recordUnreadable(
                "小説モードの自動送り")
            autoMode = "off"
        }
        autoSeconds = container.tolerantInt(
            forKey: .autoSeconds, default: 30,
            label: "小説モードの自動送りの秒数", range: 1...999)
        fontScale = container.tolerant(
            Double.self, forKey: .fontScale, default: 0,
            label: "小説モードの文字サイズ")
        if ![0.0, 0.85, 1.0, 1.15, 1.3, 1.5].contains(fontScale) {
            decoder.decodeIssues?.recordUnreadable(
                "小説モードの文字サイズ")
            fontScale = 0
        }
        background = container.tolerant(
            String.self, forKey: .background, default: "default",
            label: "小説モードの背景色")
        if !["default", "white", "cream", "mint", "dark"]
            .contains(background) {
            decoder.decodeIssues?.recordUnreadable(
                "小説モードの背景色")
            background = "default"
        }
    }

    /// Normalises domain names and domain-settings keys the
    /// same way everywhere (lowercase host), without losing
    /// a saved per-domain setting: a key that is not in the
    /// domain list — a subdomain, or an upper-case spelling
    /// — joins the list as its own domain instead of being
    /// silently dropped or merged into its parent. When two
    /// keys normalise to the same domain, the one already
    /// written in normalised form wins; the others are
    /// reported as collisions. Keys that are not domains at
    /// all are reported as dropped.
    func normalizedForImport()
        -> (settings: NovelSettings, dropped: [String],
            colliding: [String]) {
        var next = self
        var dropped: [String] = []
        var domains: [String] = []
        for raw in next.domains {
            guard let domain = NovelStore.normalizedDomain(raw)
            else {
                dropped.append(raw)
                continue
            }
            if !domains.contains(domain) {
                domains.append(domain)
            }
        }
        var colliding: [String] = []
        var settingsByDomain: [String: NovelDomainSettings] = [:]
        // Exact normalised keys first, so they win a
        // collision with an upper-case / URL spelling.
        let keys = next.domainSettings.keys.sorted {
            let aExact = NovelStore.normalizedDomain($0) == $0
            let bExact = NovelStore.normalizedDomain($1) == $1
            if aExact != bExact { return aExact }
            return $0 < $1
        }
        for key in keys {
            guard let domain = NovelStore.normalizedDomain(key)
            else {
                dropped.append(key)
                continue
            }
            if settingsByDomain[domain] != nil {
                colliding.append(key)
                continue
            }
            settingsByDomain[domain] = next.domainSettings[key]
        }
        for domain in settingsByDomain.keys.sorted()
        where !domains.contains(domain) {
            domains.append(domain)
        }
        next.domains = domains
        next.domainSettings = settingsByDomain
        return (next, dropped, colliding)
    }

    var summary: String {
        let autoLabel = autoMode == "time" ? "時間送り" : "自動ページ送り"
        return "\(enabled ? "オン" : "オフ")・ドメイン\(domains.count)件・\(autoLabel)"
    }
}

struct NovelProgress: Codable, Equatable {
    var urlString: String
    var scrollY: Double = 0
    var scrollRatio: Double = 0
    var hasNext: Bool? = nil
    var updatedAt: Date? = nil
    /// Episode number of the page last read (current position).
    var currentEpisode: Int? = nil
    /// Largest episode number reached so far, in original
    /// episode numbers (for episode jumps).
    var maxEpisode: Int? = nil
    /// Largest total (saved episode pages) remembered so far.
    /// Deleting read pages lowers it by the deleted count, so
    /// the remaining count does not change. Deleting every
    /// saved page clears it (and maxEpisode) while keeping
    /// the reading position itself. Absent in older data:
    /// maxEpisode is the fallback.
    var rememberedTotalEpisodes: Int? = nil

    init(urlString: String, scrollY: Double = 0, scrollRatio: Double = 0, hasNext: Bool? = nil, updatedAt: Date? = nil, currentEpisode: Int? = nil, maxEpisode: Int? = nil, rememberedTotalEpisodes: Int? = nil) {
        self.urlString = urlString
        self.scrollY = scrollY
        self.scrollRatio = scrollRatio
        self.hasNext = hasNext
        self.updatedAt = updatedAt
        self.currentEpisode = currentEpisode
        self.maxEpisode = maxEpisode
        self.rememberedTotalEpisodes = rememberedTotalEpisodes
    }

    enum CodingKeys: String, CodingKey {
        case urlString, scrollY, scrollRatio, hasNext, updatedAt, currentEpisode, maxEpisode, rememberedTotalEpisodes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        urlString = try container.decode(String.self, forKey: .urlString)
        scrollY = try container.decodeIfPresent(Double.self, forKey: .scrollY) ?? 0
        scrollRatio = try container.decodeIfPresent(Double.self, forKey: .scrollRatio) ?? 0
        hasNext = try container.decodeIfPresent(Bool.self, forKey: .hasNext)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        currentEpisode = try container.decodeIfPresent(Int.self, forKey: .currentEpisode)
        maxEpisode = try container.decodeIfPresent(Int.self, forKey: .maxEpisode)
        rememberedTotalEpisodes = try container.decodeIfPresent(Int.self, forKey: .rememberedTotalEpisodes)
    }
}

struct NovelLinkSet: Equatable {
    var previous: URL?
    var next: URL?
    var tableOfContents: URL?
    var episodeURLs: [URL] = []
    var isContentsPage: Bool = false
    var isEpisodePage: Bool = false
}

// MARK: - Novel store

@MainActor
final class NovelStore: ObservableObject {
    static let shared = NovelStore()

    @Published private(set) var settings: NovelSettings {
        didSet { saveSettings() }
    }
    @Published private(set) var progressByItem: [String: NovelProgress] {
        didSet { saveProgress() }
    }
    @Published private(set) var episodeListsByItem: [String: [String]] {
        didSet { saveEpisodeLists() }
    }
    /// Previous/next relations as ordered segments, with
    /// the pages known to have no previous / no next.
    /// Saved together with position and episode lists.
    @Published private(set) var episodeChainsByItem:
        [String: [[String]]] {
        didSet { saveEpisodeLists() }
    }
    @Published private(set) var episodeChainStartsByItem:
        [String: [String]] {
        didSet { saveEpisodeLists() }
    }
    @Published private(set) var episodeChainEndsByItem:
        [String: [String]] {
        didSet { saveEpisodeLists() }
    }
    /// Bumped whenever saved episode pages change through
    /// fetching (prefetch), so list / card rows recompute
    /// the episode numbers right away. The numbers are
    /// derived from the saved pages on disk, which are
    /// not themselves @Published, so without this the
    /// rows kept showing the pre-fetch numbers until the
    /// list was rebuilt for another reason.
    @Published private(set) var savedPagesVersion = 0
    /// How many times the user themselves moved the
    /// reading position (opening / scrolling an episode
    /// page), per item. Update processing snapshots the
    /// position and restores it afterwards only when
    /// this has not moved, so a manual move during an
    /// update is never overwritten by the restore.
    private var manualPositionRevisionByItem: [String: Int] = [:]

    func noteSavedPagesChanged() {
        savedPagesVersion += 1
    }

    private nonisolated static var settingsKey: String {
        AppSettings.key(.novelSettings)
    }
    /// While true, didSet saves are held back so a change that
    /// touches both position and episode lists is written once,
    /// never as a half-updated pair.
    private var suppressNovelSave = false
    /// Same-URL registrations, read from the database and
    /// cached briefly: list rendering asks for totals per
    /// row, and group membership changes only when sites
    /// are edited. Destructive judgements (read-page
    /// deletion) bypass the cache.
    private var groupCache: (at: Date, items: [LinkItem])?

    private init() {
        // Settings stay in UserDefaults; reading position and
        // episode lists are centre data in the database.
        if let decoded = StoredJSON.load(
            NovelSettings.self, key: Self.settingsKey,
            defaults: .standard) {
            settings = decoded
        } else {
            settings = NovelSettings()
        }
        let novel = CoreDatabase.loadNovelData()
        progressByItem = novel.progressByItem
        episodeListsByItem = novel.episodeListsByItem
        episodeChainsByItem = novel.episodeChainsByItem
        episodeChainStartsByItem =
            novel.episodeChainStartsByItem
        episodeChainEndsByItem = novel.episodeChainEndsByItem
    }

    private func saveSettings() {
        StoredJSON.save(
            settings, key: Self.settingsKey, defaults: .standard)
    }

    /// Re-reads settings, reading position and episode lists
    /// from storage. `shared` may have been created before
    /// the database existed, or while the startup check
    /// protected the novel data, and so hold empty values;
    /// after the first-launch flow creates the database, or
    /// a restore has put novel data into it through another
    /// path, call this before using the store so it sees
    /// that data instead of later saving its stale empty
    /// state over it. Unsaved in-memory changes are
    /// discarded, as with any reload. While there is still
    /// no database (and no legacy data to migrate), or the
    /// novel unit is still protected, there is nothing
    /// authoritative to read, so memory is left as it is
    /// rather than wiped to empty.
    func reloadFromDatabase() {
        guard !StartupGuard.isProtected("novel"),
              CoreDatabase.databaseExists
                || CoreDatabase.legacyDataExists else { return }
        if let decoded = StoredJSON.load(
               NovelSettings.self, key: Self.settingsKey,
               defaults: .standard),
           decoded != settings {
            settings = decoded
        }
        guard let novel = CoreDatabase.loadNovelDataIfReadable()
        else { return }
        // Both halves together, without a save in between
        // that could write a half-updated pair back.
        suppressNovelSave = true
        if progressByItem != novel.progressByItem {
            progressByItem = novel.progressByItem
        }
        if episodeListsByItem != novel.episodeListsByItem {
            episodeListsByItem = novel.episodeListsByItem
        }
        if episodeChainsByItem != novel.episodeChainsByItem {
            episodeChainsByItem = novel.episodeChainsByItem
        }
        if episodeChainStartsByItem
            != novel.episodeChainStartsByItem {
            episodeChainStartsByItem =
                novel.episodeChainStartsByItem
        }
        if episodeChainEndsByItem
            != novel.episodeChainEndsByItem {
            episodeChainEndsByItem =
                novel.episodeChainEndsByItem
        }
        suppressNovelSave = false
    }

    /// Position and episode lists are written together, so the
    /// two halves can never be saved from different moments.
    /// Never creates the database before the first-launch flow.
    private func saveNovelData() {
        guard !suppressNovelSave,
              CoreDatabase.databaseExists
                || CoreDatabase.legacyDataExists else { return }
        CoreDatabase.saveNovelData(CoreNovelData(
            progressByItem: progressByItem,
            episodeListsByItem: episodeListsByItem,
            episodeChainsByItem: episodeChainsByItem,
            episodeChainStartsByItem:
                episodeChainStartsByItem,
            episodeChainEndsByItem: episodeChainEndsByItem))
    }

    private func saveEpisodeLists() {
        saveNovelData()
    }

    /// Drops the in-memory position / episode list of sites
    /// whose deletion was finalised in the database, so a later
    /// save from this store cannot write them back. Called by
    /// the database layer from any thread; the store itself is
    /// main-actor isolated.
    nonisolated static func forgetDeletedSites(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                shared.forgetDeletedSitesInMemory(ids)
            }
        } else {
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    shared.forgetDeletedSitesInMemory(ids)
                }
            }
        }
    }

    private func forgetDeletedSitesInMemory(_ ids: Set<UUID>) {
        // The database rows are already gone; only memory is
        // dropped here, without a save that could write a
        // half-updated pair back.
        suppressNovelSave = true
        for id in ids {
            progressByItem.removeValue(forKey: id.uuidString)
            episodeListsByItem.removeValue(forKey: id.uuidString)
            episodeChainsByItem.removeValue(
                forKey: id.uuidString)
            episodeChainStartsByItem.removeValue(
                forKey: id.uuidString)
            episodeChainEndsByItem.removeValue(
                forKey: id.uuidString)
        }
        suppressNovelSave = false
    }

    /// Applies a change to both halves, then saves once.
    private func updateNovelData(_ change: () -> Void) {
        suppressNovelSave = true
        change()
        suppressNovelSave = false
        saveNovelData()
    }

    /// Every registration of the same URL as `item`,
    /// archived and deletion-pending included: saved
    /// pages and the total episode count are shared by
    /// the group, while the current position stays per
    /// registration.
    func sameURLRegistrations(
        for item: LinkItem, fresh: Bool = false
    ) -> [LinkItem] {
        SameURLSiteGroup.registrations(
            of: item, in: allRegistrations(fresh: fresh))
    }

    private func allRegistrations(fresh: Bool) -> [LinkItem] {
        if !fresh, let groupCache,
           Date().timeIntervalSince(groupCache.at) < 2 {
            return groupCache.items
        }
        let data = CoreDatabase.loadLinkData()
        let items = data.items + data.deletionPendingItems
        groupCache = (Date(), items)
        return items
    }

    private func registration(for itemID: UUID) -> LinkItem? {
        allRegistrations(fresh: false)
            .first { $0.id == itemID }
    }

    /// The remembered episode list is shared by same-URL
    /// registrations: the longest list any of them holds
    /// is the work's list.
    func episodeList(for itemID: UUID) -> [URL] {
        var lists: [[URL]] = [
            (episodeListsByItem[itemID.uuidString] ?? [])
                .compactMap { URL(string: $0) }
        ]
        if let item = registration(for: itemID) {
            for other in sameURLRegistrations(for: item)
            where other.id != itemID {
                lists.append(
                    (episodeListsByItem[other.id.uuidString] ?? [])
                        .compactMap { URL(string: $0) })
            }
        }
        return lists.max { $0.count < $1.count } ?? []
    }

    func saveEpisodeList(itemID: UUID, urls: [URL]) {
        guard urls.count >= 2 else { return }
        // A short list scanned on an episode page (previous/next
        // links only) must never replace the longer list from the
        // TOP.
        guard urls.count >= episodeList(for: itemID).count else { return }
        let strings = urls.map(\.absoluteString)
        if episodeListsByItem[itemID.uuidString] != strings {
            episodeListsByItem[itemID.uuidString] = strings
        }
    }

    private func saveProgress() {
        saveNovelData()
    }

    // MARK: - Episode previous/next chains

    /// Merges ordered segments into the longest segments
    /// the relations support: segments sharing a page
    /// join, and a page seen between two others bridges
    /// them. Order inside a segment is the relation
    /// order, never first-saved order. Conflicting
    /// relations (a page with two different next pages)
    /// keep the first-seen link for storage; ordering
    /// judgements detect the conflict separately and
    /// answer "unknown" instead of guessing.
    static func mergedChains(
        _ segments: [[String]]
    ) -> [[String]] {
        var order: [String] = []
        var display: [String: String] = [:]
        var nextByKey: [String: String] = [:]
        var previousByKey: [String: String] = [:]
        func key(of string: String) -> String {
            URL(string: string).map(
                PageArchiveStore.normalizedPageKey) ?? string
        }
        for segment in segments {
            var previousKey: String?
            for string in segment {
                let pageKey = key(of: string)
                if display[pageKey] == nil {
                    display[pageKey] = string
                    order.append(pageKey)
                }
                if let previousKey, previousKey != pageKey {
                    if nextByKey[previousKey] == nil {
                        nextByKey[previousKey] = pageKey
                    }
                    if previousByKey[pageKey] == nil {
                        previousByKey[pageKey] = previousKey
                    }
                }
                previousKey = pageKey
            }
        }
        var visited: Set<String> = []
        var result: [[String]] = []
        func walk(from start: String) {
            var segment: [String] = []
            var current: String? = start
            while let pageKey = current,
                  !visited.contains(pageKey) {
                visited.insert(pageKey)
                if let string = display[pageKey] {
                    segment.append(string)
                }
                current = nextByKey[pageKey]
            }
            if !segment.isEmpty { result.append(segment) }
        }
        for pageKey in order where previousByKey[pageKey] == nil {
            walk(from: pageKey)
        }
        // Cycles or conflicts leave pages unvisited; keep
        // them as their own segments rather than dropping
        // relations.
        for pageKey in order where !visited.contains(pageKey) {
            walk(from: pageKey)
        }
        return result
    }

    /// Records the previous/next relations of an episode
    /// page that was opened or prefetched. A missing next
    /// (or previous) link is remembered as "no next"
    /// (or "no previous") for that page; finding one
    /// later clears the mark. The registered TOP is
    /// never part of a chain.
    func recordEpisodeLinks(
        itemID: UUID, current: URL,
        previous: URL?, next: URL?
    ) {
        let top = registration(for: itemID)?.url
        func usable(_ url: URL?) -> URL? {
            guard let url,
                  url.scheme == "http"
                    || url.scheme == "https" else { return nil }
            if let top,
               NovelLinkDetector.samePath(url, top) {
                return nil
            }
            if NovelLinkDetector.samePath(url, current),
               url != current {
                return nil
            }
            return url
        }
        guard usable(current) != nil else { return }
        let previous = usable(previous)
        let next = usable(next)
        var segment: [String] = []
        if let previous { segment.append(previous.absoluteString) }
        segment.append(current.absoluteString)
        if let next { segment.append(next.absoluteString) }
        updateNovelData {
            let key = itemID.uuidString
            episodeChainsByItem[key] = Self.mergedChains(
                (episodeChainsByItem[key] ?? []) + [segment])
            var starts = Set(episodeChainStartsByItem[key] ?? [])
            var ends = Set(episodeChainEndsByItem[key] ?? [])
            func remove(_ url: URL, from set: inout Set<String>) {
                let pageKey =
                    PageArchiveStore.normalizedPageKey(url)
                set = set.filter {
                    URL(string: $0).map(
                        PageArchiveStore.normalizedPageKey)
                        != pageKey
                }
            }
            if previous == nil {
                starts.insert(current.absoluteString)
            } else {
                remove(current, from: &starts)
            }
            if next == nil {
                ends.insert(current.absoluteString)
            } else {
                remove(current, from: &ends)
            }
            episodeChainStartsByItem[key] =
                starts.isEmpty ? nil : starts.sorted()
            episodeChainEndsByItem[key] =
                ends.isEmpty ? nil : ends.sorted()
        }
    }

    /// Records one known relation (this page's next is
    /// that page), learned without opening the next page
    /// itself, for example from a saved page's next link
    /// during prefetch.
    func recordEpisodeRelation(
        itemID: UUID, from: URL, to: URL
    ) {
        let top = registration(for: itemID)?.url
        for url in [from, to] {
            guard url.scheme == "http"
                    || url.scheme == "https" else { return }
            if let top, NovelLinkDetector.samePath(url, top) {
                return
            }
        }
        guard !NovelLinkDetector.samePath(from, to) else {
            return
        }
        updateNovelData {
            let key = itemID.uuidString
            episodeChainsByItem[key] = Self.mergedChains(
                (episodeChainsByItem[key] ?? [])
                    + [[from.absoluteString,
                        to.absoluteString]])
            // `from` has a next and `to` has a previous.
            func cleared(
                _ values: [String]?, removing url: URL
            ) -> [String]? {
                let pageKey =
                    PageArchiveStore.normalizedPageKey(url)
                let kept = (values ?? []).filter {
                    URL(string: $0).map(
                        PageArchiveStore.normalizedPageKey)
                        != pageKey
                }
                return kept.isEmpty ? nil : kept
            }
            episodeChainEndsByItem[key] = cleared(
                episodeChainEndsByItem[key], removing: from)
            episodeChainStartsByItem[key] = cleared(
                episodeChainStartsByItem[key], removing: to)
        }
    }

    /// All relation segments for this work: every
    /// same-URL registration's previous/next chains
    /// merged together. The remembered TOP episode list
    /// is not a segment: order comes from the pages'
    /// own previous/next links only, never from the
    /// list or from URL numbers.
    private func chainSegments(for item: LinkItem) -> [[URL]] {
        var segments: [[String]] = []
        for registration in sameURLRegistrations(for: item) {
            segments += episodeChainsByItem[
                registration.id.uuidString] ?? []
        }
        return Self.mergedChains(segments).map {
            $0.compactMap { URL(string: $0) }
        }
    }

    /// Orders `candidates` by the previous/next chain
    /// only. Returns nil when the order cannot be
    /// decided: disconnected segments, conflicting
    /// relations, or no relation information at all. A
    /// number that might be wrong is never produced;
    /// callers show "?" instead. The episode list and
    /// URL numbers never order pages here.
    private func orderedByChain(
        _ candidates: [URL], for item: LinkItem
    ) -> [URL]? {
        guard candidates.count > 1 else { return candidates }
        func pageKey(_ url: URL) -> String {
            PageArchiveStore.normalizedPageKey(url)
        }
        var nextByKey: [String: Set<String>] = [:]
        // A relation learned from a link may spell the
        // same episode differently from its saved copy
        // (trailing slash, query). When exactly one
        // candidate is the same path, the relation is
        // about that candidate; otherwise the exact
        // normalised key stands, so distinct query pages
        // are never merged by guesswork. Without this,
        // the current page failed to match its saved
        // copy and the list numbers vanished.
        func relationKey(_ url: URL) -> String {
            let exact = pageKey(url)
            if candidates.contains(where: {
                pageKey($0) == exact
            }) {
                return exact
            }
            let samePath = candidates.filter {
                NovelLinkDetector.samePath($0, url)
            }
            if samePath.count == 1, let match = samePath.first {
                return pageKey(match)
            }
            return exact
        }
        for segment in chainSegments(for: item) {
            for (before, after) in zip(
                segment, segment.dropFirst()) {
                nextByKey[relationKey(before), default: []]
                    .insert(relationKey(after))
            }
        }
        // Reachable pages from each candidate, following
        // next links through pages that are not saved.
        func reachable(from start: String) -> Set<String> {
            var seen: Set<String> = []
            var stack = Array(nextByKey[start] ?? [])
            while let pageKey = stack.popLast() {
                guard seen.insert(pageKey).inserted else {
                    continue
                }
                stack += nextByKey[pageKey] ?? []
            }
            return seen
        }
        let candidateKeys = candidates.map(pageKey)
        let candidateSet = Set(candidateKeys)
        guard candidateSet.count == candidates.count else {
            return nil
        }
        var ancestorCount: [String: Int] = [:]
        for pageKey in candidateKeys {
            let reached = reachable(from: pageKey)
            // A cycle back to itself, or a page that is
            // both before and after another candidate,
            // means the relations conflict.
            if reached.contains(pageKey) { return nil }
            ancestorCount[pageKey] = candidateSet.filter {
                $0 != pageKey
                    && reachable(from: $0).contains(pageKey)
            }.count
        }
        let counts = candidateKeys.map {
            ancestorCount[$0] ?? 0
        }
        if Set(counts).count == candidates.count,
           counts.max() == candidates.count - 1 {
            return candidates.sorted {
                (ancestorCount[pageKey($0)] ?? 0)
                    < (ancestorCount[pageKey($1)] ?? 0)
            }
        }
        // The chain does not connect everything yet:
        // the order is undecided, not guessed from the
        // episode list or URL numbers.
        return nil
    }

    /// Saved episode pages in chain order, or nil when
    /// that order cannot be decided yet.
    func orderedSavedEpisodeURLs(
        for item: LinkItem
    ) -> [URL]? {
        orderedByChain(savedEpisodeURLs(for: item), for: item)
    }

    /// 1-based position of a page among the saved episode
    /// pages (the page itself included when it is not
    /// saved yet), by chain order. Nil when the position
    /// cannot be decided: disconnected relations, or a
    /// page with no relation to the saved pages.
    func episodePosition(
        for item: LinkItem, url: URL
    ) -> Int? {
        let saved = savedEpisodeURLs(for: item)
        guard !saved.isEmpty else { return nil }
        let key = PageArchiveStore.normalizedPageKey(url)
        var candidates = saved
        let exactMatch = saved.contains(where: {
            PageArchiveStore.normalizedPageKey($0) == key
        })
        // Same episode spelled differently (trailing
        // slash, query) is still that saved page when it
        // matches exactly one of them.
        let samePathMatches = saved.filter {
            NovelLinkDetector.samePath($0, url)
        }
        if !exactMatch, samePathMatches.count != 1 {
            candidates.append(url)
        }
        guard let ordered = orderedByChain(
            candidates, for: item),
              let index = ordered.firstIndex(where: {
                  PageArchiveStore.normalizedPageKey($0) == key
                      || (!exactMatch
                          && samePathMatches.count == 1
                          && NovelLinkDetector.samePath($0, url))
              }) else { return nil }
        return index + 1
    }


    func updateSettings(_ mutate: (inout NovelSettings) -> Void) {
        var next = settings
        mutate(&next)
        next.autoSeconds = min(999, max(1, next.autoSeconds))
        next.domains = next.domains.compactMap(Self.normalizedDomain).reduce(into: [String]()) { result, domain in
            if !result.contains(domain) { result.append(domain) }
        }
        // Domain settings belong to the domain list: deleting a
        // domain deletes its settings, deleting a site does not.
        next.domainSettings = next.domainSettings.filter { next.domains.contains($0.key) }
        for key in Array(next.domainSettings.keys) {
            next.domainSettings[key]?.normalized()
        }
        if next != settings { settings = next }
    }

    func applyBackup(settings backupSettings: NovelSettings?, progress backupProgress: [String: NovelProgress]?) {
        if let backupSettings {
            let normalized =
                backupSettings.normalizedForImport().settings
            updateSettings { $0 = normalized }
        }
        if let backupProgress {
            progressByItem = backupProgress
        }
    }

    /// Imports novel settings, progress and episode lists. Progress and
    /// episode-list keys are item IDs; `idMap` translates backup item IDs
    /// to current item IDs (matched by URL) when links were merged rather
    /// than replaced. In add mode existing settings are kept and, unless
    /// `overwriteConflicts` is set, existing progress for the same site
    /// is kept as well.
    func importBackup(settings backupSettings: NovelSettings?,
                      progress backupProgress: [String: NovelProgress]?,
                      episodeLists backupEpisodeLists: [String: [String]]?,
                      episodeChains backupEpisodeChains:
                        [String: [[String]]]? = nil,
                      episodeChainStarts backupChainStarts:
                        [String: [String]]? = nil,
                      episodeChainEnds backupChainEnds:
                        [String: [String]]? = nil,
                      replace: Bool,
                      overwriteConflicts: Bool,
                      idMap: [String: String]) {
        func mappedKey(_ key: String) -> String { idMap[key] ?? key }
        if let backupSettings {
            let imported =
                backupSettings.normalizedForImport().settings
            if replace {
                updateSettings { $0 = imported }
            } else {
                // Adding keeps this device's single settings
                // (enabled, bar, auto, font, background) and
                // only adds domains / per-domain settings
                // that are not here yet; an existing domain's
                // settings are never overwritten.
                var next = settings
                for domain in imported.domains
                where !next.domains.contains(domain) {
                    next.domains.append(domain)
                }
                for (domain, domainSettings)
                    in imported.domainSettings
                where next.domainSettings[domain] == nil {
                    next.domainSettings[domain] = domainSettings
                    if !next.domains.contains(domain) {
                        next.domains.append(domain)
                    }
                }
                updateSettings { $0 = next }
            }
        }
        if replace {
            updateNovelData {
                if let backupProgress {
                    progressByItem = Dictionary(
                        backupProgress.map { (mappedKey($0.key), $0.value) },
                        uniquingKeysWith: { _, last in last }
                    )
                }
                if let backupEpisodeLists {
                    episodeListsByItem = Dictionary(
                        backupEpisodeLists.map { (mappedKey($0.key), $0.value) },
                        uniquingKeysWith: { _, last in last }
                    )
                }
                // Chains follow the episode list: a file
                // that carries them replaces them (an
                // empty value restores as empty); an older
                // file without them keeps the current
                // relations instead of wiping them.
                if let backupEpisodeChains {
                    episodeChainsByItem = Dictionary(
                        backupEpisodeChains.map {
                            (mappedKey($0.key), $0.value)
                        },
                        uniquingKeysWith: { _, last in last })
                }
                if let backupChainStarts {
                    episodeChainStartsByItem = Dictionary(
                        backupChainStarts.map {
                            (mappedKey($0.key), $0.value)
                        },
                        uniquingKeysWith: { _, last in last })
                }
                if let backupChainEnds {
                    episodeChainEndsByItem = Dictionary(
                        backupChainEnds.map {
                            (mappedKey($0.key), $0.value)
                        },
                        uniquingKeysWith: { _, last in last })
                }
            }
            return
        }
        if let backupProgress {
            var next = progressByItem
            for (key, value) in backupProgress {
                let mapped = mappedKey(key)
                if next[mapped] == nil || overwriteConflicts {
                    next[mapped] = value
                }
            }
            progressByItem = next
        }
        if let backupEpisodeLists {
            var next = episodeListsByItem
            for (key, value) in backupEpisodeLists {
                let mapped = mappedKey(key)
                if next[mapped] == nil || overwriteConflicts {
                    next[mapped] = value
                }
            }
            episodeListsByItem = next
        }
        // Adding chains merges them into the relations
        // already held (segments join where they overlap),
        // unless conflicts are overwritten, in which case
        // the file's chains replace that site's.
        if let backupEpisodeChains {
            updateNovelData {
                for (key, chains) in backupEpisodeChains {
                    let mapped = mappedKey(key)
                    if overwriteConflicts {
                        episodeChainsByItem[mapped] = chains
                    } else {
                        episodeChainsByItem[mapped] =
                            Self.mergedChains(
                                (episodeChainsByItem[mapped]
                                    ?? []) + chains)
                    }
                }
                if let backupChainStarts {
                    for (key, starts) in backupChainStarts {
                        let mapped = mappedKey(key)
                        episodeChainStartsByItem[mapped] =
                            overwriteConflicts
                            ? starts
                            : Array(Set(
                                (episodeChainStartsByItem[mapped]
                                    ?? []) + starts)).sorted()
                    }
                }
                if let backupChainEnds {
                    for (key, ends) in backupChainEnds {
                        let mapped = mappedKey(key)
                        episodeChainEndsByItem[mapped] =
                            overwriteConflicts
                            ? ends
                            : Array(Set(
                                (episodeChainEndsByItem[mapped]
                                    ?? []) + ends)).sorted()
                    }
                }
            }
        }
    }

    nonisolated static func normalizedDomain(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let host = URL(string: text)?.host, host.contains(".") else { return nil }
        return host
    }

    func matchesDomain(_ url: URL?) -> Bool {
        guard let host = url?.host?.lowercased() else { return false }
        return settings.domains.contains { domain in
            host == domain || host.hasSuffix("." + domain)
        }
    }

    func isNovel(_ item: LinkItem) -> Bool {
        settings.enabled && matchesDomain(item.url)
    }

    func isNovelURLString(_ urlString: String) -> Bool {
        matchesDomain(URL(string: urlString))
    }

    /// Settings for one host. Subdomains are separate hosts, so
    /// only an exact host match uses stored settings.
    func domainSettings(forHost host: String?) -> NovelDomainSettings {
        guard let host = host?.lowercased() else { return NovelDomainSettings() }
        return settings.domainSettings[host] ?? NovelDomainSettings()
    }

    func domainSettings(for item: LinkItem) -> NovelDomainSettings {
        domainSettings(forHost: item.url?.host)
    }

    func progress(for item: LinkItem) -> NovelProgress? {
        progressByItem[item.id.uuidString]
    }

    func resumeURL(for item: LinkItem) -> URL? {
        guard isNovel(item), let progress = progress(for: item) else { return nil }
        return URL(string: progress.urlString)
    }

    /// Episode number derived from a URL: position in the remembered
    /// episode list, or a trailing number for numeric episode URLs
    /// (kakuyomu episode IDs under /episodes/ are not episode numbers).
    func derivedEpisode(itemID: UUID, url: URL) -> Int? {
        let list = episodeList(for: itemID)
        if let index = list.firstIndex(where: { NovelLinkDetector.samePath($0, url) }) {
            return index + 1
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        if parts.count >= 2, let last = parts.last,
           parts[parts.count - 2] != "episodes",
           last.allSatisfy({ $0.isNumber }), let number = Int(last), number >= 1 {
            return number
        }
        return nil
    }

    /// Saved episode pages of this work, in first-saved order. The
    /// registered URL (TOP) is a saved page too, but it is not an
    /// episode, so it is not counted. Same-URL registrations
    /// share the saved pages, so the union of the group's
    /// pages (deduplicated by page URL) is the work's set,
    /// whichever registration a page was saved under.
    func savedEpisodeURLs(for item: LinkItem) -> [URL] {
        var seen: Set<String> = []
        var result: [URL] = []
        for registration in sameURLRegistrations(for: item) {
            for saved in PageArchiveStore.savedPageURLs(
                itemID: registration.id,
                registeredURL: registration.url) {
                if let top = item.url,
                   NovelLinkDetector.samePath(saved, top) {
                    continue
                }
                let key = PageArchiveStore.normalizedPageKey(saved)
                if seen.insert(key).inserted {
                    result.append(saved)
                }
            }
        }
        return result
    }

    /// The furthest saved episode page, by the
    /// previous/next chain rather than save order: the
    /// ordered chain first, then a page known to have
    /// no next, then the last saved page of the longest
    /// chain segment. The episode list and URL numbers
    /// never decide this. Save order and episode order
    /// can differ (a later episode saved first, an
    /// earlier one re-saved later), and the prefetch
    /// basis "saved pages" means continuing after the
    /// furthest saved episode. When no chain information
    /// exists at all, this falls back to the last page
    /// in first-saved order, as before; prefetching
    /// from a possibly-wrong basis only follows next
    /// links through already-saved pages (which do not
    /// consume the prefetch count), it never deletes
    /// anything.
    func furthestSavedEpisodeURL(for item: LinkItem) -> URL? {
        let saved = savedEpisodeURLs(for: item)
        // Chain order first: the last page of the ordered
        // saved pages is the furthest saved episode.
        if let ordered = orderedByChain(saved, for: item),
           let last = ordered.last {
            return last
        }
        // A saved page known to have no next episode is
        // the furthest, even if other segments are not
        // connected to it yet.
        let endKeys = Set(
            sameURLRegistrations(for: item).flatMap {
                episodeChainEndsByItem[$0.id.uuidString] ?? []
            }.compactMap {
                URL(string: $0).map(
                    PageArchiveStore.normalizedPageKey)
            })
        if let end = saved.first(where: {
            endKeys.contains(
                PageArchiveStore.normalizedPageKey($0))
        }) {
            return end
        }
        // Disconnected segments: continue from the last
        // saved page of the segment holding the most
        // saved pages. Following next links from there
        // walks through any already-saved pages without
        // consuming the prefetch count.
        let savedKeys = Set(saved.map(
            PageArchiveStore.normalizedPageKey))
        var best: [URL] = []
        for segment in chainSegments(for: item) {
            let inSegment = segment.filter {
                savedKeys.contains(
                    PageArchiveStore.normalizedPageKey($0))
            }
            if inSegment.count > best.count {
                best = inSegment
            }
        }
        return best.last ?? saved.last
    }

    /// 1-based position of a saved page among the saved
    /// episode pages, in chain order. Nil when the page
    /// is not saved, or when the order cannot be decided
    /// yet (disconnected relations): a possibly-wrong
    /// number is never returned.
    func savedEpisodeIndex(for item: LinkItem, url: URL) -> Int? {
        let key = PageArchiveStore.normalizedPageKey(url)
        let saved = savedEpisodeURLs(for: item)
        guard saved.contains(where: {
            PageArchiveStore.normalizedPageKey($0) == key
        }) || saved.filter({
            NovelLinkDetector.samePath($0, url)
        }).count == 1 else { return nil }
        return episodePosition(for: item, url: url)
    }

    func currentEpisode(for item: LinkItem) -> Int? {
        guard let progress = progress(for: item),
              let url = URL(string: progress.urlString) else { return nil }
        // Current position is the page's place in the
        // previous/next chain among the saved episode
        // pages (the page itself counts even when its
        // saved copy was deleted, as long as the chain
        // still places it). When the chain cannot place
        // it, this is nil and the list shows "?/total"
        // instead of dropping the numbers altogether.
        if let position = episodePosition(for: item, url: url) {
            return position
        }
        if savedEpisodeURLs(for: item).isEmpty {
            // Every saved page was deleted. The reading
            // position itself stays (the bar can still
            // show the current episode), but the remembered
            // maximum / total is cleared with the pages,
            // so the list shows no stale current/total pair.
            return progress.currentEpisode
        }
        return nil
    }

    /// Total = number of saved episode pages, but never below
    /// the remembered total while saved pages remain: an
    /// update that has only re-saved the first page so far
    /// must not shrink the displayed total. Deleting read
    /// pages lowers the remembered total by the deleted
    /// count (see deleteReadSavedPages), so that path still
    /// reduces the current/total pair and keeps the
    /// remaining count. Deleting every saved page clears
    /// the remembered maximum / total instead (see
    /// clearRememberedMaxEpisode), so no stale total stays
    /// in the list or the bar; the current episode alone
    /// never stands in for the total.
    func totalEpisode(for item: LinkItem) -> Int? {
        let savedCount = savedEpisodeURLs(for: item).count
        let group = sameURLRegistrations(for: item)
        // The total is shared by same-URL registrations:
        // the largest remembered total among them counts,
        // while each registration's current position is
        // its own.
        let remembered = group
            .compactMap { progress(for: $0) }
            .map {
                $0.rememberedTotalEpisodes
                    ?? $0.maxEpisode
                    ?? 0
            }
            .max() ?? 0
        // Once pages are saved again after a full clear,
        // the total reaches at least the current position
        // (reopening episode 37 saves one page, not a
        // total of 1). With no saved pages the remembered
        // current position must not revive a total.
        let currentFloor = savedCount > 0
            ? group.compactMap { currentEpisode(for: $0) }
                .max() ?? 0
            : 0
        let total = max(savedCount, remembered, currentFloor)
        return total > 0 ? total : nil
    }

    /// Largest episode reached among same-URL
    /// registrations (original episode numbers), shared
    /// like the total.
    func sharedMaxEpisode(for item: LinkItem) -> Int {
        sameURLRegistrations(for: item)
            .compactMap { progress(for: $0)?.maxEpisode }
            .max() ?? 0
    }

    /// Records the current saved-page count as the remembered
    /// total when it has grown (prefetch / opening pages).
    func noteRememberedTotal(for item: LinkItem) {
        let savedCount = savedEpisodeURLs(for: item).count
        guard savedCount > 0,
              var progress = progressByItem[item.id.uuidString]
        else { return }
        let remembered = progress.rememberedTotalEpisodes
            ?? progress.maxEpisode ?? 0
        guard savedCount > remembered else { return }
        progress.rememberedTotalEpisodes = savedCount
        progressByItem[item.id.uuidString] = progress
    }

    /// Clears only the remembered maximum / total episode
    /// count, keeping the reading position (URL, scroll,
    /// current episode) itself. Called after every saved
    /// page of a site was deleted: the list and the bar
    /// must not keep showing the old total (37/44) for
    /// pages that no longer exist. Same-URL registrations
    /// share the pages and the total, so the whole group
    /// is cleared together, and only once no saved page
    /// (TOP included) remains for any of them.
    func clearRememberedMaxEpisode(for item: LinkItem) {
        let group = sameURLRegistrations(for: item, fresh: true)
        let anySavedPageRemains = group.contains {
            !PageArchiveStore.savedPageURLs(
                itemID: $0.id, registeredURL: $0.url).isEmpty
        }
        guard !anySavedPageRemains else { return }
        clearRememberedMaxEpisodes(
            forItemIDs: group.map(\.id))
    }

    /// Settings clear: every saved page is gone, so every
    /// remembered maximum / total goes with them. Reading
    /// positions themselves stay.
    func clearAllRememberedMaxEpisodes() {
        clearRememberedMaxEpisodes(
            forItemIDs: progressByItem.keys.compactMap(
                UUID.init(uuidString:)))
    }

    private func clearRememberedMaxEpisodes(
        forItemIDs itemIDs: [UUID]
    ) {
        let keys = itemIDs.map(\.uuidString).filter {
            progressByItem[$0]?.maxEpisode != nil
                || progressByItem[$0]?
                    .rememberedTotalEpisodes != nil
        }
        guard !keys.isEmpty else { return }
        updateNovelData {
            for key in keys {
                progressByItem[key]?.maxEpisode = nil
                progressByItem[key]?
                    .rememberedTotalEpisodes = nil
            }
        }
    }

    /// Deletes the read saved pages (before the current page)
    /// and lowers the remembered total by the same count, so
    /// current and total both drop and the remaining count is
    /// unchanged. Returns how many pages were deleted.
    ///
    /// Same-URL registrations share the pages, so only
    /// pages before the frontmost current position among
    /// them are deleted: a page another registration has
    /// not reached yet is never removed. A registration
    /// with no position yet counts as standing before the
    /// first page, so nothing is deleted for the group
    /// until every registration has moved past it.
    @discardableResult
    func deleteReadSavedPages(for item: LinkItem) -> Int {
        let group = sameURLRegistrations(for: item, fresh: true)
        // Read pages are deleted by chain order. When
        // that order cannot be decided, nothing is
        // deleted: guessing could remove pages another
        // registration has not read yet.
        guard let saved = orderedSavedEpisodeURLs(for: item),
              !saved.isEmpty else { return 0 }
        var frontmostIndex = saved.count
        for registration in group {
            guard let currentURL = progress(for: registration)
                .flatMap({ URL(string: $0.urlString) }),
                  let index = saved.firstIndex(where: {
                      PageArchiveStore.normalizedPageKey($0)
                          == PageArchiveStore.normalizedPageKey(
                              currentURL)
                  }) else {
                // No position (or a position outside the
                // saved pages): this registration may still
                // need every saved page.
                return 0
            }
            frontmostIndex = min(frontmostIndex, index)
        }
        guard frontmostIndex > 0 else { return 0 }
        let targets = Array(saved[..<frontmostIndex])
        // Pages may sit under any registration of the
        // group; remove through each so the shared set
        // actually loses them.
        for registration in group {
            PageArchiveStore.removePages(
                itemID: registration.id,
                registeredURL: registration.url,
                pageURLs: targets, caller: "既読削除")
        }
        updateNovelData {
            for registration in group {
                guard var progress = progressByItem[
                    registration.id.uuidString] else { continue }
                let remembered = progress.rememberedTotalEpisodes
                    ?? progress.maxEpisode
                    ?? saved.count
                progress.rememberedTotalEpisodes = max(
                    saved.count - frontmostIndex,
                    remembered - frontmostIndex)
                progressByItem[registration.id.uuidString] = progress
            }
        }
        return frontmostIndex
    }

    /// Difference shown in the list: total - current, only when >= 1.
    func unreadDifference(_ item: LinkItem) -> Int {
        guard isNovel(item),
              let current = currentEpisode(for: item),
              let total = totalEpisode(for: item) else { return 0 }
        let difference = total - current
        return difference >= 1 ? difference : 0
    }

    /// Current/total text shown beside the difference badge.
    /// When the current position cannot be decided (the
    /// chain is disconnected, or the current page's saved
    /// copy was deleted and nothing places it), the left
    /// side is "?" rather than the whole text vanishing:
    /// "?/44" still says how much is saved, without
    /// claiming a position that might be wrong.
    func episodeProgressText(_ item: LinkItem) -> String? {
        guard isNovel(item),
              let total = totalEpisode(for: item) else { return nil }
        if let current = currentEpisode(for: item) {
            return "\(current)/\(total)"
        }
        guard progress(for: item) != nil else { return nil }
        return "?/\(total)"
    }

    func saveProgress(itemID: UUID, url: URL, scrollY: Double, scrollRatio: Double, hasNext: Bool?, episode: Int? = nil) {
        let key = itemID.uuidString
        manualPositionRevisionByItem[key, default: 0] += 1
        let old = progressByItem[key]
        let current = episode ?? old?.currentEpisode
        let next = NovelProgress(
            urlString: url.absoluteString,
            scrollY: scrollY,
            scrollRatio: scrollRatio,
            hasNext: hasNext ?? old?.hasNext,
            updatedAt: Date(),
            currentEpisode: current,
            maxEpisode: [old?.maxEpisode, current].compactMap { $0 }.max(),
            rememberedTotalEpisodes: old?.rememberedTotalEpisodes
        )
        if old?.urlString == next.urlString,
           old?.hasNext == next.hasNext,
           old?.currentEpisode == next.currentEpisode,
           old?.maxEpisode == next.maxEpisode,
           old?.rememberedTotalEpisodes
               == next.rememberedTotalEpisodes,
           abs((old?.scrollY ?? 0) - next.scrollY) < 1 {
            return
        }
        progressByItem[key] = next
    }

    /// Records that an episode page was reached: current position moves,
    /// the reached maximum only grows. Scroll position is preserved when
    /// returning to the same episode (e.g. back from the TOP).
    func recordEpisode(itemID: UUID, url: URL, episode: Int?,
                       hasNext: Bool, totalEpisode: Int? = nil) {
        let key = itemID.uuidString
        manualPositionRevisionByItem[key, default: 0] += 1
        var progress = progressByItem[key] ?? NovelProgress(urlString: url.absoluteString)
        if progress.urlString != url.absoluteString {
            progress.urlString = url.absoluteString
            progress.scrollY = 0
            progress.scrollRatio = 0
        }
        progress.hasNext = hasNext
        if let episode {
            progress.currentEpisode = episode
            progress.maxEpisode = max(progress.maxEpisode ?? episode, episode)
        }
        if let totalEpisode, totalEpisode > 0 {
            let remembered = progress.rememberedTotalEpisodes
                ?? progress.maxEpisode ?? 0
            if totalEpisode > remembered {
                progress.rememberedTotalEpisodes = totalEpisode
            }
        }
        progress.updatedAt = Date()
        if progressByItem[key] != progress {
            progressByItem[key] = progress
        }
    }

    /// Reading position held aside while update
    /// processing (prefetch / next-episode check) runs.
    /// Fetching follows next links from a copy of the
    /// URL, never from the reading position itself, and
    /// the position is put back afterwards if the
    /// update moved it. A manual move during the update
    /// (the revision changed) is never overwritten.
    struct ReadingPositionSnapshot {
        var progress: NovelProgress?
        var manualRevision: Int
    }

    func snapshotReadingPosition(
        itemID: UUID
    ) -> ReadingPositionSnapshot {
        ReadingPositionSnapshot(
            progress: progressByItem[itemID.uuidString],
            manualRevision: manualPositionRevisionByItem[
                itemID.uuidString] ?? 0)
    }

    func restoreReadingPosition(
        itemID: UUID, snapshot: ReadingPositionSnapshot
    ) {
        let key = itemID.uuidString
        guard (manualPositionRevisionByItem[key] ?? 0)
                == snapshot.manualRevision else { return }
        guard var before = snapshot.progress else {
            // No position before the update: one created
            // by the update itself is not the reader's.
            if progressByItem[key] != nil {
                progressByItem.removeValue(forKey: key)
            }
            return
        }
        let current = progressByItem[key]
        // What the update legitimately learned stays:
        // whether a next episode exists, and the
        // remembered total grown by prefetching. The
        // reading place itself goes back.
        before.hasNext = current?.hasNext ?? before.hasNext
        before.rememberedTotalEpisodes =
            current?.rememberedTotalEpisodes
                ?? before.rememberedTotalEpisodes
        if current != before {
            progressByItem[key] = before
        }
    }

    /// Update check for a novel: only whether an episode exists after
    /// the current one, decided by the current page's own next link.
    /// The next episode body is never fetched or saved.
    func checkNextEpisode(_ item: LinkItem, mode: UpdateMode = .screen) async {
        let timeout = TimeInterval(TimeoutSettingsStore.parameters(for: mode).nextEpisodeSeconds)
        guard isNovel(item), let progress = progress(for: item),
              let readingURL = URL(string: progress.urlString),
              let topURL = item.url,
              !NovelLinkDetector.samePath(readingURL, topURL) else { return }
        // Fetching uses a copy of the reading URL, never
        // the reading position itself, and the position
        // is put back afterwards if anything moved it.
        let fetchURL = readingURL
        let snapshot = snapshotReadingPosition(itemID: item.id)
        defer {
            restoreReadingPosition(
                itemID: item.id, snapshot: snapshot)
        }
        // Whether a next episode exists is decided by
        // this page's own next link only: first the
        // saved copy, then one fetch of the page itself.
        // The episode list and URL numbers never invent
        // a candidate next page.
        let savedNext = PageArchiveStore.savedHTML(
            itemID: item.id, registeredURL: item.url,
            pageURL: fetchURL).flatMap {
                NovelLinkDetector.nextURL(
                    fromHTML: $0, currentURL: fetchURL,
                    store: self)
            }
        let gateHost = fetchURL.host ?? ""
        let gateSettings = domainSettings(forHost: gateHost)
        let gateToken = await NovelDomainGate.acquire(
            host: gateHost, settings: gateSettings, priority: .update,
            mode: mode)
        defer { NovelDomainGate.release(host: gateHost, token: gateToken) }
        guard gateToken != nil else { return }
        if let savedNext {
            // The page's own next link names the next
            // page; only its existence is confirmed, the
            // body is never fetched.
            var head = URLRequest(url: savedNext)
            head.httpMethod = "HEAD"
            head.timeoutInterval = timeout
            if let (_, response) = try? await BrowserCookieSession.data(for: head),
               let http = response as? HTTPURLResponse {
                if (200..<400).contains(http.statusCode) {
                    applyNextEpisodeExists(
                        true, item: item, progress: progress)
                    return
                }
                if http.statusCode == 404
                    || http.statusCode == 410 {
                    applyNextEpisodeExists(
                        false, item: item, progress: progress)
                    return
                }
            }
        }
        var request = URLRequest(url: fetchURL)
        request.cachePolicy = .reloadRevalidatingCacheData
        request.timeoutInterval = timeout
        guard let (data, _) = try? await BrowserCookieSession.data(for: request)
        else { return }
        let html = String(decoding: data, as: UTF8.self)
        let exists = NovelLinkDetector.nextURL(
            fromHTML: html, currentURL: fetchURL,
            store: self) != nil
        applyNextEpisodeExists(exists, item: item,
                               progress: progress)
    }

    private func applyNextEpisodeExists(
        _ exists: Bool, item: LinkItem,
        progress: NovelProgress
    ) {
        var updated = progressByItem[item.id.uuidString] ?? progress
        // The user may have moved on while checking; only apply to the
        // same current episode.
        guard updated.urlString == progress.urlString else { return }
        updated.hasNext = exists
        updated.updatedAt = Date()
        progressByItem[item.id.uuidString] = updated
    }

    func clearProgress(for itemID: UUID) {
        updateNovelData {
            progressByItem.removeValue(forKey: itemID.uuidString)
            // The remembered episode list belongs to the old work too;
            // leaving it would keep the old work's episodes for jumps.
            episodeListsByItem.removeValue(forKey: itemID.uuidString)
            episodeChainsByItem.removeValue(
                forKey: itemID.uuidString)
            episodeChainStartsByItem.removeValue(
                forKey: itemID.uuidString)
            episodeChainEndsByItem.removeValue(
                forKey: itemID.uuidString)
        }
    }

}

// MARK: - Link detection (generic, DOM only; no crawling or prefetching)

enum NovelLinkDetector {
    static let extractScript = """
    (function() {
      var anchors = Array.from(document.querySelectorAll('a[href]'));
      var items = anchors.slice(0, 5000).map(function(a) {
        return {
          text: (a.innerText || a.textContent || '').trim().replace(/\\s+/g, ' ').slice(0, 80),
          label: (a.getAttribute('aria-label') || a.getAttribute('title') || '').trim().slice(0, 80),
          rel: (a.getAttribute('rel') || '').toLowerCase(),
          href: a.href || ''
        };
      }).filter(function(item) { return item.href.indexOf('http') === 0; });
      return JSON.stringify(items);
    })()
    """

    private struct RawLink: Decodable {
        var text: String
        var label: String
        var rel: String
        var href: String
    }

    @MainActor
    static func classify(json: String, currentURL: URL, store: NovelStore) -> NovelLinkSet {
        let fallback = fallbackTableOfContents(currentURL: currentURL)
        guard let data = json.data(using: .utf8),
              let rawLinks = try? JSONDecoder().decode([RawLink].self, from: data) else {
            return NovelLinkSet(previous: nil, next: nil, tableOfContents: fallback,
                                isEpisodePage: fallback != nil)
        }
        var bestNext: (score: Int, url: URL)?
        var bestPrevious: (score: Int, url: URL)?
        // The URL-derived work top is a strong candidate; a link must beat it
        // clearly, so a site-top link labelled トップ never wins.
        var bestContents: (score: Int, url: URL)? = fallback.map { (80, $0) }
        var allURLs: [URL] = []

        for raw in rawLinks {
            guard let url = URL(string: raw.href),
                  store.matchesDomain(url) else { continue }
            allURLs.append(url)
            guard !isSamePage(url, currentURL) else { continue }
            let text = normalize(raw.text + " " + raw.label)
            if let score = score(text: text, rel: raw.rel, kind: .next), bestNext == nil || score > bestNext!.score {
                bestNext = (score, url)
            }
            if let score = score(text: text, rel: raw.rel, kind: .previous), bestPrevious == nil || score > bestPrevious!.score {
                bestPrevious = (score, url)
            }
            if let score = contentsScore(text: text, url: url, currentURL: currentURL, fallback: fallback),
               bestContents == nil || score > bestContents!.score {
                bestContents = (score, url)
            }
        }

        let contentsURL = bestContents?.url
        // Work prefix: the contents page if known, else the current page.
        let prefix = contentsURL ?? currentURL
        let episodes = episodeURLs(from: allURLs, prefix: prefix, excluding: currentURL)
        let isContents = episodes.count >= 2 && samePath(currentURL, prefix)
        let currentParts = currentURL.pathComponents.filter { $0 != "/" }
        let prefixParts = prefix.pathComponents.filter { $0 != "/" }
        let restParts = currentParts.count > prefixParts.count
            && Array(currentParts.prefix(prefixParts.count)) == prefixParts
            ? Array(currentParts.dropFirst(prefixParts.count)) : []
        let episodeShape = (restParts.count == 2 && restParts[0] == "episodes")
            || (restParts.count == 1 && restParts[0].allSatisfy { $0.isNumber })
        let isEpisode = !isContents && (
            episodeShape
            || ((bestNext != nil || bestPrevious != nil) && !samePath(currentURL, prefix)
                && restParts.count <= 2)
        )
        return NovelLinkSet(
            previous: bestPrevious?.url,
            next: bestNext?.url,
            tableOfContents: isContents ? nil : contentsURL,
            episodeURLs: episodes,
            isContentsPage: isContents,
            isEpisodePage: isEpisode
        )
    }

    /// Strict contents scoring: never the site root, and weak labels such as
    /// トップ/一覧 only count when they point at the URL-derived work top.
    private static func contentsScore(text: String, url: URL, currentURL: URL, fallback: URL?) -> Int? {
        let path = url.pathComponents.filter { $0 != "/" }
        guard !path.isEmpty else { return nil } // site top
        let isFallback = fallback.map { samePath(url, $0) } ?? false
        let related = isFallback
            || isPathPrefix(url, of: currentURL)
            || path.first == currentURL.pathComponents.filter { $0 != "/" }.first
        guard related else { return nil }
        let strong = ["目次", "作品トップ", "エピソード一覧", "話一覧", "contents"]
        if strong.contains(text) { return isFallback ? 95 : 90 }
        if strong.contains(where: { text.contains($0) }) { return isFallback ? 85 : 70 }
        let weak = ["トップ", "一覧", "index"]
        if weak.contains(text) { return isFallback ? 85 : nil }
        return nil
    }

    static func samePath(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.host?.lowercased() == rhs.host?.lowercased()
            && lhs.pathComponents.filter { $0 != "/" } == rhs.pathComponents.filter { $0 != "/" }
    }

    private static func isPathPrefix(_ prefix: URL, of url: URL) -> Bool {
        let a = prefix.pathComponents.filter { $0 != "/" }
        let b = url.pathComponents.filter { $0 != "/" }
        return a.count < b.count && Array(b.prefix(a.count)) == a
            && prefix.host?.lowercased() == url.host?.lowercased()
    }

    /// Episode links under the work prefix, in page order. Only
    /// `<prefix>/episodes/<id>` or `<prefix>/<number>` shapes count, so
    /// reviews and related-work links are excluded.
    static func episodeURLs(from urls: [URL], prefix: URL, excluding current: URL? = nil) -> [URL] {
        let prefixParts = prefix.pathComponents.filter { $0 != "/" }
        var seen = Set<String>()
        var result: [URL] = []
        for url in urls {
            guard url.host?.lowercased() == prefix.host?.lowercased() else { continue }
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count > prefixParts.count,
                  Array(parts.prefix(prefixParts.count)) == prefixParts else { continue }
            let rest = Array(parts.dropFirst(prefixParts.count))
            let isEpisodeShape = (rest.count == 2 && rest[0] == "episodes")
                || (rest.count == 1 && rest[0].allSatisfy { $0.isNumber })
            guard isEpisodeShape else { continue }
            if let current, samePath(url, current) {
                // keep the current episode in the list for index lookup
            }
            var clean = URLComponents(url: url, resolvingAgainstBaseURL: false)
            clean?.fragment = nil
            clean?.query = nil
            guard let cleanURL = clean?.url else { continue }
            if seen.insert(cleanURL.absoluteString).inserted {
                result.append(cleanURL)
            }
        }
        return result
    }

    /// One anchor in fetched HTML: resolved URL, normalized
    /// link text (aria-label / title included, the same
    /// basis as the DOM classification), rel, and where in
    /// the document it sits.
    struct HTMLAnchor {
        var url: URL
        var text: String
        var rel: String
        var position: Int
    }

    static func anchors(fromHTML html: String,
                        baseURL: URL) -> [HTMLAnchor] {
        guard let regex = try? NSRegularExpression(
            pattern: "<a\\b([^>]*)>(.*?)</a>",
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        var result: [HTMLAnchor] = []
        for match in regex.matches(in: html, range: range) {
            guard match.numberOfRanges > 2,
                  let attributesRange = Range(
                    match.range(at: 1), in: html),
                  let textRange = Range(
                    match.range(at: 2), in: html)
            else { continue }
            let attributes = String(html[attributesRange])
            guard let href = attributeValue(
                    "href", in: attributes),
                  let url = URL(
                    string: href,
                    relativeTo: baseURL)?.absoluteURL
            else { continue }
            let rawText = String(html[textRange])
                .replacingOccurrences(
                    of: "<[^>]+>", with: "",
                    options: .regularExpression)
            let label = attributeValue(
                "aria-label", in: attributes)
                ?? attributeValue("title", in: attributes)
                ?? ""
            result.append(HTMLAnchor(
                url: url,
                text: normalize(rawText + " " + label),
                rel: (attributeValue("rel", in: attributes)
                    ?? "").lowercased(),
                position: match.range.location))
        }
        return result
    }

    /// Link texts that point at the first episode itself,
    /// shared by the contents entry and the next-link
    /// scoring so both judge the same way.
    static let startReadingTexts = [
        "1話目から読む", "第1話から読む", "1話から読む",
        "第一話から読む", "最初から読む", "はじめから読む",
        "始めから読む",
    ]

    /// Episode links of a contents (TOP) page, in contents
    /// order. The first href in the document is not the
    /// first episode: work tops put 続きから読む / 最新話
    /// links before the contents, and taking the first
    /// href starts prefetching mid-work (Kakuyomu). So the
    /// contents section decides: episode links after the
    /// 目次 heading, in order. Without a 目次 heading, a
    /// 1話目から読む-style entry link leads, and resume /
    /// latest links never enter the list (they would also
    /// corrupt the remembered episode list order).
    static func contentsEpisodeURLs(fromHTML html: String,
                                    contentsURL: URL) -> [URL] {
        let anchors = anchors(fromHTML: html,
                              baseURL: contentsURL)
        let episodes = anchors.filter {
            episodeURLs(from: [$0.url],
                        prefix: contentsURL).count == 1
        }
        guard !episodes.isEmpty else { return [] }
        if let heading = contentsHeadingPosition(in: html) {
            let inContents = episodes.filter {
                $0.position > heading
            }
            if !inContents.isEmpty {
                return episodeURLs(
                    from: inContents.map(\.url),
                    prefix: contentsURL)
            }
        }
        let resumeTexts = ["続きから", "最新話", "前回",
                           "しおり", "ブックマーク"]
        let listed = episodes.filter { anchor in
            !resumeTexts.contains(where: {
                anchor.text.contains($0)
            })
        }
        let start = listed.first { anchor in
            startReadingTexts.contains(where: {
                anchor.text.contains($0)
            })
        }
        var ordered = listed.map(\.url)
        if let start {
            ordered.removeAll {
                samePath($0, start.url)
            }
            ordered.insert(start.url, at: 0)
        }
        return episodeURLs(from: ordered,
                           prefix: contentsURL)
    }

    /// Where the 目次 heading sits in the document, if the
    /// page has one. Only a heading (or a standalone 目次
    /// label) counts, not the word inside a synopsis.
    private static func contentsHeadingPosition(
        in html: String
    ) -> Int? {
        let patterns = [
            "<h[1-6]\\b[^>]*>[^<]*目次",
            ">\\s*目次\\s*(?:全\\s*[0-9０-９]+\\s*話)?\\s*<",
        ]
        var best: Int?
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(
                pattern: pattern,
                options: [.caseInsensitive]
            ) else { continue }
            let range = NSRange(html.startIndex...,
                                in: html)
            if let match = regex.firstMatch(
                in: html, range: range),
               best == nil || match.range.location < best! {
                best = match.range.location
            }
        }
        return best
    }

    /// The entry episode when starting from the TOP: the
    /// first episode of the contents, never the first
    /// episode href in the document. Every page after the
    /// entry is reached by next links only.
    static func firstEpisodeURL(fromHTML html: String,
                                contentsURL: URL) -> URL? {
        contentsEpisodeURLs(fromHTML: html,
                            contentsURL: contentsURL).first
    }

    /// Extract episode links from a fetched contents page HTML (one page,
    /// only when the user asks to jump). No episode bodies are fetched.
    static func episodeURLs(fromHTML html: String, contentsURL: URL) -> [URL] {
        contentsEpisodeURLs(fromHTML: html,
                            contentsURL: contentsURL)
    }

    /// Next-episode link from a page's HTML, used only to learn whether
    /// a next episode exists. The linked page is not fetched.
    @MainActor
    static func nextURL(fromHTML html: String, currentURL: URL, store: NovelStore) -> URL? {
        linkURL(fromHTML: html, currentURL: currentURL,
                store: store, kind: .next)
    }

    /// Previous-episode link from a page's HTML, for
    /// recording the previous/next chain of a prefetched
    /// page. The linked page is not fetched.
    @MainActor
    static func previousURL(fromHTML html: String, currentURL: URL, store: NovelStore) -> URL? {
        linkURL(fromHTML: html, currentURL: currentURL,
                store: store, kind: .previous)
    }

    /// Same judgement as the DOM classification, over
    /// fetched HTML: link text, aria-label / title and
    /// rel all count, so a next link that only carries
    /// a label is still found without opening the page.
    @MainActor
    private static func linkURL(fromHTML html: String, currentURL: URL, store: NovelStore, kind: Kind) -> URL? {
        var best: (score: Int, url: URL)?
        for anchor in anchors(fromHTML: html,
                              baseURL: currentURL) {
            guard store.matchesDomain(anchor.url),
                  !isSamePage(anchor.url, currentURL)
            else { continue }
            if let value = score(text: anchor.text,
                                 rel: anchor.rel,
                                 kind: kind),
               best == nil || value > best!.score {
                best = (value, anchor.url)
            }
        }
        return best?.url
    }

    private static func attributeValue(
        _ name: String, in attributes: String
    ) -> String? {
        guard let regex = try? NSRegularExpression(
            pattern: "(?:^|\\s)" + name
                + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')",
            options: [.caseInsensitive]
        ) else { return nil }
        let range = NSRange(attributes.startIndex..., in: attributes)
        guard let match = regex.firstMatch(
            in: attributes, range: range) else { return nil }
        for index in 1..<match.numberOfRanges {
            if let valueRange = Range(
                match.range(at: index), in: attributes) {
                return String(attributes[valueRange])
            }
        }
        return nil
    }

    private enum Kind { case next, previous, contents }

    private static func normalize(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "　", with: "")
            .replacingOccurrences(of: "\n", with: "")
    }

    private static func score(text: String, rel: String, kind: Kind) -> Int? {
        switch kind {
        case .next:
            if rel.split(separator: " ").contains("next") { return 100 }
            let exact = ["次へ", "次の話", "次話", "次のエピソード", "次ページ", "つぎへ", "next", "›", "»", "→", "▶", "＞", ">"]
            if exact.contains(text) { return 90 }
            let contains = ["次の話", "次話", "次のエピソード", "次のページ", "次ページへ", "次へ進む"]
            if contains.contains(where: { text.contains($0) }) { return 70 }
            if text.hasPrefix("次へ") || text.hasSuffix("次へ") { return 60 }
            if startReadingTexts.contains(where: { text.contains($0) }) { return 50 }
            return nil
        case .previous:
            if rel.split(separator: " ").contains("prev") || rel.split(separator: " ").contains("previous") { return 100 }
            let exact = ["前へ", "前の話", "前話", "前のエピソード", "前ページ", "まえへ", "previous", "prev", "‹", "«", "←", "◀", "＜", "<"]
            if exact.contains(text) { return 90 }
            let contains = ["前の話", "前話", "前のエピソード", "前のページ", "前ページへ", "前へ戻る"]
            if contains.contains(where: { text.contains($0) }) { return 70 }
            if text.hasPrefix("前へ") || text.hasSuffix("前へ") { return 60 }
            return nil
        case .contents:
            return nil // handled by contentsScore
        }
    }

    private static func isSamePage(_ lhs: URL, _ rhs: URL) -> Bool {
        var left = URLComponents(url: lhs, resolvingAgainstBaseURL: false)
        var right = URLComponents(url: rhs, resolvingAgainstBaseURL: false)
        left?.fragment = nil
        right?.fragment = nil
        return left?.url == right?.url
    }

    private static func fallbackTableOfContents(currentURL: URL) -> URL? {
        let components = currentURL.pathComponents.filter { $0 != "/" }
        guard components.count >= 2, let last = components.last else { return nil }
        var parent = currentURL
        if components.count >= 3, components[components.count - 2] == "episodes" {
            parent.deleteLastPathComponent()
            parent.deleteLastPathComponent()
            return parent
        }
        if last.allSatisfy({ $0.isNumber }) {
            parent.deleteLastPathComponent()
            return parent
        }
        return nil
    }

    static func styleScript(settings: NovelSettings) -> String {
        let percent = Int((settings.fontScale * 100).rounded())
        let background: String
        let foreground: String
        switch settings.background {
        case "white": background = "#ffffff"; foreground = "#222222"
        case "cream": background = "#f7f0dd"; foreground = "#33302a"
        case "mint": background = "#e8f5e9"; foreground = "#24352a"
        case "dark": background = "#1c1c1e"; foreground = "#f2f2f2"
        default: background = ""; foreground = ""
        }
        let colorRules = background.isEmpty ? "" : """
        html, body { background-color: \(background) !important; color: \(foreground) !important; }
        body p, body li { color: \(foreground) !important; }
        """
        // fontScale 0 = 変更しない: leave the site's own size and line height.
        let fontRule = settings.fontScale > 0
            ? "body { font-size: \(percent)% !important; line-height: 1.8 !important; }"
            : ""
        return """
        (function() {
          var id = 'pocket-novel-style';
          var style = document.getElementById(id);
          if (!style) {
            style = document.createElement('style');
            style.id = id;
            (document.head || document.documentElement).appendChild(style);
          }
          style.textContent = '\(fontRule) \(colorRules.replacingOccurrences(of: "\n", with: " "))';
          return true;
        })()
        """
    }
}

// MARK: - Reading controller (bar state, auto advance, resume position)

@MainActor
final class NovelBrowserController: ObservableObject {
    @Published private(set) var links = NovelLinkSet(previous: nil, next: nil, tableOfContents: nil)
    @Published private(set) var remainingSeconds: Int?
    @Published private(set) var isDetermined = false
    @Published private(set) var episodeURLs: [URL] = []
    @Published private(set) var currentEpisode: Int?
    /// True when saved pages exist but the current
    /// position cannot be decided from the chain yet.
    /// The bar shows "?/total" and episode-number jumps
    /// are disabled until the chain connects.
    @Published private(set) var currentEpisodeUnknown = false
    @Published private(set) var currentURL: URL?
    @Published private(set) var isAutoRunning = false
    /// True while the TOP (contents) is shown after coming from an
    /// episode page; the TOP button then acts as a back button.
    @Published private(set) var canReturnFromTop = false
    @Published private(set) var isAtTop = false

    /// Total is the number of saved episode pages, floored at
    /// the remembered total while saved pages remain; never
    /// the contents count. Clearing every saved page clears
    /// the remembered total too, so the bar keeps no stale
    /// total. The page being read counts once it is saved;
    /// until then it is the next saved page. Displayed-number
    /// jumps use this same total.
    var totalEpisodes: Int? {
        guard let item else { return nil }
        let savedCount = NovelStore.shared.savedEpisodeURLs(for: item).count
        var total = NovelStore.shared.totalEpisode(for: item) ?? 0
        if savedCount > 0, let currentURL, links.isEpisodePage,
           NovelStore.shared.savedEpisodeIndex(for: item, url: currentURL) == nil {
            // The page being read is not saved yet. When
            // the chain places it, the total reaches at
            // least its position; otherwise it is the
            // next saved page, as before.
            let position = NovelStore.shared.episodePosition(
                for: item, url: currentURL)
            total = max(total, position ?? savedCount + 1)
        }
        return total > 0 ? total : nil
    }

    private weak var page: WebPage?
    private var item: LinkItem?
    private var task: Task<Void, Never>?
    private var scannedURL: URL?
    private var restoredURL: URL?
    private var countdown: Double?
    private var lastAutoSeconds: Int?
    private var lastAdvanceAt = Date.distantPast
    private var lastSavedY: Double = -1
    private var lastSavedAt = Date.distantPast
    private var lastStyleSignature = ""
    private var scrollToTopOnScan = false
    private var returnTarget: (url: URL, scrollY: Double)?
    private var pendingRestoreY: Double?
    /// Reload of the same URL (back online) must be rescanned, and
    /// the reading position kept if the reload resets the scroll.
    private var wasLoading = false
    private var reloadRestoreY: Double?
    private var scanAttempts = 0
    private var lastScanAttemptAt = Date.distantPast
    private var lastTickAt: Date?
    /// While the current page is being re-saved before a
    /// move, ticks must not rescan it as a new page.
    private var isLeavingPage = false

    func start(item: LinkItem, page: WebPage) {
        if self.item?.id == item.id, self.page === page, task != nil {
            return
        }
        stop(save: true)
        self.item = item
        self.page = page
        links = NovelLinkSet(previous: nil, next: nil, tableOfContents: nil)
        remainingSeconds = nil
        countdown = nil
        isDetermined = false
        scannedURL = nil
        restoredURL = nil
        currentURL = nil
        currentEpisode = nil
        currentEpisodeUnknown = false
        episodeURLs = NovelStore.shared.episodeList(for: item.id)
        isAutoRunning = false
        scrollToTopOnScan = false
        canReturnFromTop = false
        isAtTop = false
        returnTarget = nil
        pendingRestoreY = nil
        wasLoading = false
        reloadRestoreY = nil
        scanAttempts = 0
        lastTickAt = nil
        isLeavingPage = false
        lastSavedY = -1
        lastStyleSignature = ""
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    func stop(save: Bool = true) {
        if save { saveCurrentProgress(force: true) }
        task?.cancel()
        task = nil
        isAutoRunning = false
        countdown = nil
        remainingSeconds = nil
    }

    /// App left / screen locked: save position and stop the countdown.
    /// There is no pause state; auto advance is simply on or off.
    func handleInterruption() {
        saveCurrentProgress(force: true)
        isAutoRunning = false
        countdown = nil
        remainingSeconds = nil
    }

    /// Auto advance starts only when the bar button is tapped. The
    /// settings screen chooses the mode; it never starts by itself.
    func toggleAuto() {
        isAutoRunning.toggle()
        countdown = nil
        remainingSeconds = nil
    }

    func setAutoSeconds(_ seconds: Int) {
        NovelStore.shared.updateSettings { $0.autoSeconds = min(999, max(1, seconds)) }
    }

    func goNext() { if navigate(to: links.next) { returnTarget = nil } }
    func goPrevious() { if navigate(to: links.previous) { returnTarget = nil } }

    /// TOP is the contents page. Coming from an episode page, remember
    /// that page and its scroll position so the back button can return
    /// to exactly where the user was reading.
    func goTop() {
        guard let item, let topURL = item.url else { return }
        if let currentURL, NovelLinkDetector.samePath(currentURL, topURL) {
            return
        }
        let target: (url: URL, scrollY: Double)? =
            (links.isEpisodePage && currentURL != nil && page != nil)
            ? (currentURL!, Double(page!.webView.scrollView.contentOffset.y))
            : nil
        if navigate(to: topURL) {
            returnTarget = target
        }
    }

    func goBackFromTop() {
        guard let target = returnTarget else { return }
        if navigate(to: target.url, force: true, restoreY: target.scrollY) {
            returnTarget = nil
            canReturnFromTop = false
        }
    }

    /// Jump to an episode number. Uses the remembered episode list first;
    /// for numeric URLs it rewrites the number; otherwise it reads the
    /// contents page once (cache first) in the background. Episode bodies
    /// are never prefetched. Returns an error message, or nil on success.
    /// Original episode numbers: the remembered episode list, or
    /// the largest episode reached. Saved-page order can differ
    /// after read pages are deleted.
    var originalTotalEpisodes: Int? {
        let listCount = episodeURLs.count
        let remembered = item.map {
            NovelStore.shared.sharedMaxEpisode(for: $0)
        } ?? 0
        let total = max(listCount, remembered)
        return total > 0 ? total : nil
    }

    var originalCurrentEpisode: Int? {
        guard let currentURL, links.isEpisodePage, let item else { return nil }
        if let index = episodeURLs.firstIndex(where: { NovelLinkDetector.samePath($0, currentURL) }) {
            return index + 1
        }
        return NovelStore.shared.derivedEpisode(itemID: item.id, url: currentURL)
            ?? NovelStore.shared.progress(for: item)?.currentEpisode
    }

    func goToEpisode(_ number: Int, originalNumber: Bool = false) async -> String? {
        guard number >= 1 else { return "話数は1以上で指定してください。" }
        if originalNumber {
            return await goToOriginalEpisode(number)
        }
        guard let total = totalEpisodes else {
            return "総ページ数が分からないため指定できません。"
        }
        guard number <= total else {
            return "総ページ数（\(total)話）を超える話数は指定できません。"
        }
        // While the current position is "?", displayed
        // numbers do not reliably name a page, so
        // episode-number jumps stop until the chain
        // connects (reading 前へ/次へ through the gap
        // connects it).
        if currentEpisodeUnknown {
            return "現在の話数が分からないため、話数指定では移動できません。"
        }
        if number == currentEpisode, links.isEpisodePage {
            return nil
        }
        // Saved episode pages first, in chain order:
        // jumping to one also works offline. When the
        // chain order cannot be decided, saved pages are
        // not guessed at by save order; the episode list
        // / numeric URL below may still decide.
        if let item,
           let saved = NovelStore.shared
               .orderedSavedEpisodeURLs(for: item),
           number <= saved.count {
            if navigate(to: saved[number - 1], force: true) {
                returnTarget = nil
                canReturnFromTop = false
                return nil
            }
            return "その話は保存されていないため、保存ページでは移動できません。"
        }
        // Known episode list next. This also covers jumping while the
        // TOP is shown, where the list comes from the TOP page itself.
        if !episodeURLs.isEmpty, number <= episodeURLs.count {
            if navigate(to: episodeURLs[number - 1], force: true) {
                returnTarget = nil
                canReturnFromTop = false
                return nil
            }
            return "その話は保存されていないため、保存ページでは移動できません。"
        }
        // Numeric episode URLs can be rewritten directly, including
        // from the TOP by using the remembered reading position.
        let template = (links.isEpisodePage ? currentURL : nil)
            ?? item.flatMap { NovelStore.shared.progress(for: $0) }
                .flatMap { URL(string: $0.urlString) }
            ?? episodeURLs.first
        if let template, let target = Self.numericEpisodeURL(template, number: number) {
            if navigate(to: target, force: true) {
                returnTarget = nil
                canReturnFromTop = false
                return nil
            }
            return "その話は保存されていないため、保存ページでは移動できません。"
        }
        if !episodeURLs.isEmpty {
            return "話一覧では\(episodeURLs.count)話までしか確認できません。"
        }
        guard let contentsURL = item?.url else {
            return "TOPが分からないため移動できません。"
        }
        var request = URLRequest(url: contentsURL)
        request.cachePolicy = .returnCacheDataElseLoad
        request.timeoutInterval = TimeInterval(TimeoutSettingsStore.parameters(for: .screen).nextEpisodeSeconds)
        do {
            let (data, _) = try await BrowserCookieSession.data(for: request)
            let html = String(decoding: data, as: UTF8.self)
            let episodes = NovelLinkDetector.episodeURLs(fromHTML: html, contentsURL: contentsURL)
            guard !episodes.isEmpty else {
                return "TOPから話一覧を取得できませんでした。"
            }
            episodeURLs = episodes
            if let item { NovelStore.shared.saveEpisodeList(itemID: item.id, urls: episodes) }
            updateCurrentEpisode()
            guard number <= episodes.count else {
                return "話一覧では\(episodes.count)話までしか確認できません。"
            }
            if navigate(to: episodes[number - 1], force: true) {
                returnTarget = nil
                canReturnFromTop = false
                return nil
            }
            return "その話は保存されていないため、保存ページでは移動できません。"
        } catch {
            return "TOPを取得できませんでした。"
        }
    }

    private func goToOriginalEpisode(_ number: Int) async -> String? {
        if number == originalCurrentEpisode, links.isEpisodePage {
            return nil
        }
        if let total = originalTotalEpisodes, number > total,
           episodeURLs.count >= total {
            return "元の話数では\(total)話までしか確認できません。"
        }
        if number <= episodeURLs.count {
            if navigate(to: episodeURLs[number - 1], force: true) {
                returnTarget = nil
                canReturnFromTop = false
                return nil
            }
            return "その話は保存されていないため、保存ページでは移動できません。"
        }
        let template = (links.isEpisodePage ? currentURL : nil)
            ?? item.flatMap { NovelStore.shared.progress(for: $0) }
                .flatMap { URL(string: $0.urlString) }
            ?? episodeURLs.first
        if let template, let target = Self.numericEpisodeURL(template, number: number) {
            if navigate(to: target, force: true) {
                returnTarget = nil
                canReturnFromTop = false
                return nil
            }
            return "その話は保存されていないため、保存ページでは移動できません。"
        }
        guard let contentsURL = item?.url else {
            return "TOPが分からないため移動できません。"
        }
        var request = URLRequest(url: contentsURL)
        request.cachePolicy = .returnCacheDataElseLoad
        request.timeoutInterval = TimeInterval(TimeoutSettingsStore.parameters(for: .screen).nextEpisodeSeconds)
        do {
            let (data, _) = try await BrowserCookieSession.data(for: request)
            let html = String(decoding: data, as: UTF8.self)
            let episodes = NovelLinkDetector.episodeURLs(fromHTML: html, contentsURL: contentsURL)
            guard !episodes.isEmpty else {
                return "TOPから話一覧を取得できませんでした。"
            }
            episodeURLs = episodes
            if let item { NovelStore.shared.saveEpisodeList(itemID: item.id, urls: episodes) }
            updateCurrentEpisode()
            guard number <= episodes.count else {
                return "元の話数では\(episodes.count)話までしか確認できません。"
            }
            if navigate(to: episodes[number - 1], force: true) {
                returnTarget = nil
                canReturnFromTop = false
                return nil
            }
            return "その話は保存されていないため、保存ページでは移動できません。"
        } catch {
            return "TOPを取得できませんでした。"
        }
    }

    static func numericEpisodeURL(_ url: URL, number: Int) -> URL? {
        let parts = url.pathComponents.filter { $0 != "/" }
        // /episodes/<id> IDs are not episode numbers; never rewrite them.
        guard parts.count >= 2, let last = parts.last,
              parts[parts.count - 2] != "episodes",
              last.allSatisfy({ $0.isNumber }) else { return nil }
        var target = url
        target.deleteLastPathComponent()
        target.appendPathComponent(String(number))
        return target
    }

    @discardableResult
    private func navigate(to url: URL?, force: Bool = false, restoreY: Double? = nil) -> Bool {
        guard let url, let page, !page.isLoading else { return false }
        // Offline saved-page display can only move to pages that are
        // saved. Starting the navigation anyway would be cancelled
        // by the page, and the rescan of the current page would
        // then scroll it back to the top, losing the reading place.
        if page.isOfflineArchiveMode, let item,
           !PageArchiveStore.hasSavedPage(itemID: item.id, registeredURL: item.url, pageURL: url) {
            // Not saved and cannot be fetched now: queue
            // it for the next update opportunity and say
            // so, instead of silently staying.
            page.registerSavedPagePending(url: url)
            return false
        }
        if !force {
            guard Date().timeIntervalSince(lastAdvanceAt) > 1 else { return false }
        }
        lastAdvanceAt = Date()
        saveCurrentProgress(force: true)
        links = NovelLinkSet(previous: nil, next: nil, tableOfContents: nil)
        isDetermined = false
        scannedURL = nil
        countdown = nil
        remainingSeconds = nil
        scrollToTopOnScan = restoreY == nil
        pendingRestoreY = restoreY
        reloadRestoreY = nil
        scanAttempts = 0
        var request = URLRequest(url: url)
        request.cachePolicy = .useProtocolCachePolicy
        // Content that arrives late is saved again before
        // moving, and the page's records are collected;
        // the move itself waits for that, so the archive
        // is of the page being left, not the next one.
        isLeavingPage = true
        let targetItemID = item?.id
        Task { @MainActor [weak self] in
            await page.leaveCurrentPage()
            guard let self else { return }
            self.isLeavingPage = false
            guard self.item?.id == targetItemID,
                  self.page === page else { return }
            page.webView.load(request)
        }
        return true
    }

    private func tick() async {
        guard !isLeavingPage else { return }
        guard let page, let item else { return }
        let store = NovelStore.shared
        guard store.isNovel(item) else {
            stop(save: false)
            return
        }
        // Seconds changed: shift a running countdown by the difference
        // instead of stopping or restarting it.
        if let last = lastAutoSeconds, last != store.settings.autoSeconds, let running = countdown {
            countdown = max(1, running + Double(store.settings.autoSeconds - last))
        }
        lastAutoSeconds = store.settings.autoSeconds

        if page.loadFailed {
            pendingRestoreY = nil
            countdown = nil
            remainingSeconds = nil
            wasLoading = false
            return
        }
        if page.isLoading {
            if !wasLoading, scannedURL != nil, links.isEpisodePage {
                // A reload (for example back online) of the page
                // being read: remember the position so the rescan
                // can put it back if the reload resets the scroll.
                reloadRestoreY = Double(page.webView.scrollView.contentOffset.y)
            }
            wasLoading = true
            return
        }
        guard let url = page.webView.url,
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            return
        }
        if wasLoading {
            wasLoading = false
            if scannedURL == url {
                // Same URL reloaded: links may have changed (a new
                // next episode), so scan again instead of keeping
                // the stale determination.
                scannedURL = nil
                scanAttempts = 0
            }
        }

        if scannedURL != url {
            // A failed extraction is retried a few times (links can
            // appear late), but not on every tick.
            if scanAttempts > 0, scanAttempts < 5,
               Date().timeIntervalSince(lastScanAttemptAt) < 1 {
                return
            }
            await scan(page: page, item: item, currentURL: url)
            return
        }

        await applyStyleIfNeeded(page: page)
        saveCurrentProgress(force: false)
        updateAutoAdvance(page: page, settings: store.settings)
    }

    private func scan(page: WebPage, item: LinkItem, currentURL url: URL) async {
        let store = NovelStore.shared
        // Only inspect the page already being displayed; never crawl ahead.
        lastScanAttemptAt = Date()
        if let result = try? await page.webView.evaluateJavaScript(NovelLinkDetector.extractScript),
           let json = result as? String {
            links = NovelLinkDetector.classify(json: json, currentURL: url, store: store)
            scanAttempts = 0
        } else if scanAttempts < 4 {
            scanAttempts += 1
            return
        } else {
            links = NovelLinkSet(previous: nil, next: nil, tableOfContents: nil)
            scanAttempts = 0
        }
        scannedURL = url
        currentURL = url
        isDetermined = true
        // The registered URL is the TOP (contents). Showing it never
        // overwrites the resume position, regardless of how many
        // episode links were detected on it.
        let atRegisteredTop = item.url.map { NovelLinkDetector.samePath(url, $0) } ?? false
        if atRegisteredTop {
            links.isContentsPage = true
            links.isEpisodePage = false
        }
        isAtTop = atRegisteredTop || links.isContentsPage
        canReturnFromTop = isAtTop && returnTarget != nil
        if !isAtTop {
            // Arriving at an episode page (including by tapping a link
            // on the TOP) ends the TOP/back state.
            returnTarget = nil
            canReturnFromTop = false
        }
        if links.episodeURLs.count >= 2, links.episodeURLs.count >= episodeURLs.count {
            episodeURLs = links.episodeURLs
            store.saveEpisodeList(itemID: item.id, urls: links.episodeURLs)
        } else if isAtTop, !links.episodeURLs.isEmpty {
            // Keep even a short list from the TOP so episode jumps
            // work while the TOP is shown.
            episodeURLs = links.episodeURLs
        } else if episodeURLs.isEmpty {
            episodeURLs = store.episodeList(for: item.id)
        }
        // Learn the previous/next relations of this page
        // (including "no next") before counting, so the
        // displayed number follows the chain from this
        // opening on. TOP pages are not chain pages.
        if links.isEpisodePage {
            store.recordEpisodeLinks(
                itemID: item.id, current: url,
                previous: links.previous, next: links.next)
        }
        updateCurrentEpisode()
        // Contents / work-top pages never overwrite the resume
        // position; only episode pages do. An update
        // check reloading the open page is not the user
        // opening it, so it never records the position:
        // updating must not move the reader's place.
        let autoCheckReload = page.consumeAutoCheckReload()
        if links.isEpisodePage, !autoCheckReload {
            store.recordEpisode(itemID: item.id, url: url, episode: currentEpisode, hasNext: links.next != nil, totalEpisode: totalEpisodes)
        }
        await applyStyleIfNeeded(page: page, force: true)
        if let restoreY = pendingRestoreY {
            pendingRestoreY = nil
            reloadRestoreY = nil
            scrollToTopOnScan = false
            await restoreScroll(page: page, currentURL: url, y: restoreY)
        } else if let reloadY = reloadRestoreY, links.isEpisodePage,
                  page.webView.scrollView.contentOffset.y < 50, reloadY > 50 {
            reloadRestoreY = nil
            await restoreScroll(page: page, currentURL: url, y: reloadY)
        } else if scrollToTopOnScan {
            scrollToTopOnScan = false
            await scrollToTop(page: page, currentURL: url)
        } else if links.isEpisodePage {
            await restoreScrollIfNeeded(page: page, item: item, currentURL: url)
        }
        reloadRestoreY = nil
        countdown = nil
        remainingSeconds = nil
    }

    private func scrollToTop(page: WebPage, currentURL: URL) async {
        restoredURL = currentURL
        _ = try? await page.webView.evaluateJavaScript("window.scrollTo(0, 0); true")
        try? await Task.sleep(for: .milliseconds(500))
        // Layout may settle lower; only re-apply if the user has not
        // already scrolled down on purpose.
        if page.webView.url == currentURL, page.webView.scrollView.contentOffset.y < 50 {
            _ = try? await page.webView.evaluateJavaScript("window.scrollTo(0, 0); true")
        }
        lastSavedY = 0
    }

    private func updateCurrentEpisode() {
        guard let currentURL, links.isEpisodePage, let item else {
            currentEpisode = nil
            currentEpisodeUnknown = false
            return
        }
        // Current episode is this page's place in the
        // previous/next chain among the saved episode
        // pages. When the chain cannot place it (a
        // disconnected segment, or no relation to the
        // saved pages yet), the position is unknown:
        // the bar shows "?/total" and episode-number
        // jumps stop, instead of a possibly-wrong number
        // from first-saved order. Reading through the
        // gap with 前へ/次へ connects the chain and the
        // number comes back.
        if let position = NovelStore.shared.episodePosition(
            for: item, url: currentURL) {
            currentEpisode = position
            currentEpisodeUnknown = false
            return
        }
        // No fallback to the episode list or URL
        // numbers: when the chain cannot place this
        // page, the position stays unknown ("?/total")
        // rather than advancing on a guessed number.
        currentEpisode = nil
        currentEpisodeUnknown = true
    }

    private func applyStyleIfNeeded(page: WebPage, force: Bool = false) async {
        let settings = NovelStore.shared.settings
        let signature = "\(settings.fontScale)-\(settings.background)"
        guard force || signature != lastStyleSignature else { return }
        lastStyleSignature = signature
        _ = try? await page.webView.evaluateJavaScript(NovelLinkDetector.styleScript(settings: settings))
    }

    private func restoreScroll(page: WebPage, currentURL: URL, y: Double) async {
        restoredURL = currentURL
        let targetY = max(0, y)
        _ = try? await page.webView.evaluateJavaScript("window.scrollTo(0, \(targetY)); true")
        try? await Task.sleep(for: .milliseconds(700))
        if page.webView.url == currentURL {
            _ = try? await page.webView.evaluateJavaScript("window.scrollTo(0, \(targetY)); true")
        }
        lastSavedY = targetY
    }

    private func restoreScrollIfNeeded(page: WebPage, item: LinkItem, currentURL: URL) async {
        guard restoredURL != currentURL,
              let progress = NovelStore.shared.progress(for: item),
              progress.urlString == currentURL.absoluteString,
              progress.scrollY > 10 else {
            restoredURL = currentURL
            return
        }
        restoredURL = currentURL
        let y = max(0, progress.scrollY)
        _ = try? await page.webView.evaluateJavaScript("window.scrollTo(0, \(y)); true")
        // Layout can shift after fonts/images settle; apply once more.
        try? await Task.sleep(for: .milliseconds(700))
        if page.webView.url == currentURL {
            _ = try? await page.webView.evaluateJavaScript("window.scrollTo(0, \(y)); true")
        }
        lastSavedY = y
    }

    private func scrollMetrics(page: WebPage) -> (y: Double, ratio: Double, atBottom: Bool, overscrolled: Bool) {
        let scrollView = page.webView.scrollView
        let maxOffset = max(0, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
        let y = Double(scrollView.contentOffset.y)
        let ratio = maxOffset > 0 ? min(1, max(0, y / maxOffset)) : 0
        return (y, ratio, y >= Double(maxOffset) - 8, y > Double(maxOffset) + 50)
    }

    private func saveCurrentProgress(force: Bool) {
        // Scroll saving also stops while an update check
        // reloads the open page, so the reload cannot
        // overwrite the reader's scroll position.
        guard let page, !page.autoCheckReloadInFlight,
              let item, !page.isLoading, !page.loadFailed,
              let url = page.webView.url,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              scannedURL == url,
              links.isEpisodePage else { return }
        let metrics = scrollMetrics(page: page)
        let now = Date()
        if !force {
            if abs(metrics.y - lastSavedY) < 20 { return }
            if now.timeIntervalSince(lastSavedAt) < 2 { return }
        }
        lastSavedY = metrics.y
        lastSavedAt = now
        NovelStore.shared.saveProgress(
            itemID: item.id,
            url: url,
            scrollY: metrics.y,
            scrollRatio: metrics.ratio,
            hasNext: isDetermined ? links.next != nil : nil,
            episode: currentEpisode
        )
    }

    private func updateAutoAdvance(page: WebPage, settings: NovelSettings) {
        guard isAutoRunning, isDetermined, links.isEpisodePage, links.next != nil else {
            countdown = nil
            remainingSeconds = nil
            return
        }
        let metrics = scrollMetrics(page: page)
        if settings.autoMode != "time" {
            if metrics.overscrolled {
                goNext()
                return
            }
            guard metrics.atBottom else {
                countdown = nil
                remainingSeconds = settings.autoSeconds
                return
            }
        }
        if countdown == nil {
            countdown = Double(settings.autoSeconds)
            lastTickAt = Date()
        }
        // Subtract real elapsed time, not a fixed 0.25s: each tick
        // also spends time scanning/saving, so a fixed step would
        // make the countdown run slower than the set seconds.
        let now = Date()
        let elapsed = lastTickAt.map { now.timeIntervalSince($0) } ?? 0.25
        lastTickAt = now
        countdown = (countdown ?? Double(settings.autoSeconds)) - min(max(elapsed, 0), 2)
        remainingSeconds = max(0, Int(ceil(countdown ?? 0)))
        if (countdown ?? 1) <= 0 {
            countdown = nil
            remainingSeconds = nil
            goNext()
        }
    }
}

// MARK: - Novel bar

struct NovelBarView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var controller: NovelBrowserController
    @ObservedObject private var store = NovelStore.shared
    @State private var showingSeconds = false
    @State private var showingEpisodeJump = false
    @State private var episodeText = ""
    @State private var episodeSliderValue = 1.0
    @State private var jumpError: String?
    @State private var isJumping = false
    @State private var jumpOriginalNumber = false

    private var autoOn: Bool { controller.isAutoRunning }

    var body: some View {
        HStack(spacing: 4) {
            barButton(title: "前へ", systemImage: "chevron.left", enabled: controller.links.previous != nil) {
                controller.goPrevious()
            }
            if controller.canReturnFromTop {
                Button {
                    controller.goBackFromTop()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("読んでいた位置に戻る")
            } else {
                barButton(title: "TOP", systemImage: "list.bullet", enabled: true) {
                    controller.goTop()
                }
            }
            barButton(
                title: autoOn ? "自動オン" : "自動オフ",
                systemImage: autoOn ? "play.circle.fill" : "play.circle",
                enabled: true
            ) {
                controller.toggleAuto()
            }
            .contextMenu {
                Button {
                    store.updateSettings { $0.autoMode = "page" }
                } label: {
                    Label("自動ページ送り", systemImage: store.settings.autoMode != "time" ? "checkmark" : "doc.text")
                }
                Button {
                    store.updateSettings { $0.autoMode = "time" }
                } label: {
                    Label("時間送り", systemImage: store.settings.autoMode == "time" ? "checkmark" : "clock")
                }
            }
            Button {
                showingSeconds = true
            } label: {
                VStack(spacing: 1) {
                    Text(remainingText)
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                    // Larger than standard, the bar keeps the
                    // numbers and drops the text labels so the
                    // six controls still fit on one row.
                    if !dynamicTypeSize.isLargerThanStandard {
                        Text("秒数").font(.caption2)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("自動送りの秒数 \(remainingText)")
            Button {
                if let total = controller.totalEpisodes {
                    let current = controller.currentEpisode ?? 1
                    let selected = min(max(current, 1), max(total, 1))
                    episodeText = String(selected)
                    episodeSliderValue = Double(selected)
                } else {
                    episodeText = controller.currentEpisode.map(String.init) ?? ""
                    episodeSliderValue = 1
                }
                jumpError = nil
                showingEpisodeJump = true
            } label: {
                VStack(spacing: 1) {
                    Text(episodeText2)
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                    if !dynamicTypeSize.isLargerThanStandard {
                        Text("話数").font(.caption2)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(controller.currentEpisodeUnknown)
            .opacity(controller.currentEpisodeUnknown ? 0.35 : 1)
            .accessibilityLabel(controller.currentEpisodeUnknown
                ? "話数 \(episodeText2)。現在の話数が分からないため話数指定はできません"
                : "話数 \(episodeText2)。タップで話数指定")
            barButton(title: "次へ", systemImage: "chevron.right", enabled: controller.links.next != nil) {
                controller.goNext()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .overlay(alignment: .bottom) { Divider() }
        .sheet(isPresented: $showingSeconds) { secondsSheet }
        .sheet(isPresented: $showingEpisodeJump) { episodeSheet }
    }

    private var remainingText: String {
        if !autoOn { return "\(store.settings.autoSeconds)秒" }
        if let remaining = controller.remainingSeconds { return "\(remaining)秒" }
        return "\(store.settings.autoSeconds)秒"
    }

    private var episodeText2: String {
        if controller.currentEpisodeUnknown,
           let total = controller.totalEpisodes {
            return "?/\(total)"
        }
        switch (controller.currentEpisode, controller.totalEpisodes) {
        case let (current?, total?): return "\(current)/\(total)"
        case let (current?, nil): return "\(current)話"
        case let (nil, total?): return "最大\(total)話"
        case (nil, nil): return "不明"
        }
    }

    private var secondsSheet: some View {
        NavigationStack {
            Form {
                HStack {
                    Text("自動送りの秒数")
                    Spacer()
                    TextField("秒数", value: Binding(
                        get: { store.settings.autoSeconds },
                        set: { controller.setAutoSeconds($0) }
                    ), format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                    Text("秒")
                    Stepper("", value: Binding(
                        get: { store.settings.autoSeconds },
                        set: { controller.setAutoSeconds($0) }
                    ), in: 1...999)
                    .labelsHidden()
                }
            }
            .navigationTitle("秒数")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") { showingSeconds = false }
                }
            }
        }
        .presentationDetents([.height(180)])
    }

    private var episodeSheet: some View {
        NavigationStack {
            Form {
                HStack {
                    Text("移動する話数")
                    Spacer()
                    TextField("話数", text: $episodeText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                        .onChange(of: episodeText) { _, newValue in
                            guard let total = jumpOriginalNumber ? controller.originalTotalEpisodes : controller.totalEpisodes,
                                  let number = Int(newValue.trimmingCharacters(in: .whitespaces)) else { return }
                            episodeSliderValue = Double(min(max(number, 1), max(total, 1)))
                        }
                    Text("話")
                }
                Picker("話数の数え方", selection: $jumpOriginalNumber) {
                    Text("表示ページ数").tag(false)
                    Text("元の話数").tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: jumpOriginalNumber) { _, original in
                    let total = original ? controller.originalTotalEpisodes : controller.totalEpisodes
                    let current = original ? controller.originalCurrentEpisode : controller.currentEpisode
                    if let total {
                        let selected = min(max(current ?? 1, 1), max(total, 1))
                        episodeText = String(selected)
                        episodeSliderValue = Double(selected)
                    }
                }
                if let total = jumpOriginalNumber ? controller.originalTotalEpisodes : controller.totalEpisodes {
                    VStack(spacing: 2) {
                        Slider(
                            value: Binding(
                                get: { episodeSliderValue },
                                set: { newValue in
                                    let number = Int(newValue.rounded())
                                    episodeSliderValue = Double(number)
                                    episodeText = String(number)
                                }
                            ),
                            in: 1...Double(max(total, 1)),
                            step: 1
                        )
                        .disabled(total <= 1)
                        .accessibilityLabel("移動する話数")
                        .accessibilityValue("\(Int(episodeSliderValue.rounded()))話")
                        HStack {
                            Text("1話")
                            Spacer()
                            Text("\(total)話")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Text(jumpOriginalNumber ? "元の話数で最大\(total)話" : "進んだ最大\(total)話").font(.caption).foregroundStyle(.secondary)
                }
                if let jumpError {
                    Text(jumpError).font(.caption).foregroundStyle(.red)
                }
            }
            .navigationTitle("話数指定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { showingEpisodeJump = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isJumping ? "移動中…" : "移動") {
                        guard let number = Int(episodeText.trimmingCharacters(in: .whitespaces)) else {
                            jumpError = "話数を数字で入力してください。"
                            return
                        }
                        isJumping = true
                        Task {
                            let error = await controller.goToEpisode(number, originalNumber: jumpOriginalNumber)
                            isJumping = false
                            if let error {
                                jumpError = error
                            } else {
                                showingEpisodeJump = false
                            }
                        }
                    }
                    .disabled(isJumping)
                }
            }
        }
        .presentationDetents([.height(340)])
    }

    private func barButton(title: String, systemImage: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Image(systemName: systemImage).font(.body.weight(.semibold))
                if !dynamicTypeSize.isLargerThanStandard {
                    Text(title).font(.caption2)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(title)
    }
}


// MARK: - Novel domain gate and prefetch

enum NovelFetchPriority {
    case manual, update, prefetch
}

/// Per-host fetch slots shared through the App Group, so the
/// foreground screen, a background Shortcut action and prefetch
/// together never exceed the domain's simultaneous-access limit.
/// Leases expire, so a process that stops mid-fetch cannot hold a
/// slot forever. The wait time runs from the last finished fetch
/// on the host to the next start.
enum NovelDomainGate {
    private struct HostState: Codable {
        var leases: [String: Double] = [:] // token -> expiry
        var lastFinishedAt: Double = 0
        var manualWaiting: [String: Double] = [:] // token -> expiry
    }
    private static let key = "novelDomainGate.v1"
    private static let lock = NSLock()

    private static var defaults: UserDefaults {
        PhoneWidgetAppGroup.defaults ?? .standard
    }

    private static func loadLocked() -> [String: HostState] {
        StoredJSON.load(
            [String: HostState].self, key: key,
            defaults: defaults) ?? [:]
    }

    private static func saveLocked(_ states: [String: HostState]) {
        StoredJSON.save(states, key: key, defaults: defaults)
    }

    private static func pruned(_ state: HostState, now: Date) -> HostState {
        var next = state
        let t = now.timeIntervalSince1970
        next.leases = next.leases.filter { $0.value > t }
        next.manualWaiting = next.manualWaiting.filter { $0.value > t }
        return next
    }

    /// Waits for a slot on the host. Manual opens register as
    /// waiting first, and prefetch yields to them. Returns the
    /// lease token to pass to release, or nil when cancelled.
    static func acquire(host: String, settings: NovelDomainSettings,
                        priority: NovelFetchPriority,
                        mode: UpdateMode = .screen) async -> String? {
        let leaseSeconds = TimeInterval(
            TimeoutSettingsStore.parameters(for: mode).domainLeaseSeconds)
        let host = host.lowercased()
        let token = UUID().uuidString
        if priority == .manual {
            lock.lock()
            var states = loadLocked()
            var state = pruned(states[host] ?? HostState(), now: Date())
            state.manualWaiting[token] = Date().timeIntervalSince1970 + 60
            states[host] = state
            saveLocked(states)
            lock.unlock()
        }
        defer {
            if priority == .manual {
                lock.lock()
                var states = loadLocked()
                states[host]?.manualWaiting[token] = nil
                saveLocked(states)
                lock.unlock()
            }
        }
        while !Task.isCancelled {
            let now = Date()
            lock.lock()
            var states = loadLocked()
            var state = pruned(states[host] ?? HostState(), now: now)
            let waitUntil = state.lastFinishedAt + Double(settings.waitSeconds)
            let manualAhead = priority == .prefetch && !state.manualWaiting.isEmpty
            if state.leases.count < settings.maxConcurrent,
               now.timeIntervalSince1970 >= waitUntil, !manualAhead {
                state.leases[token] = now.timeIntervalSince1970 + leaseSeconds
                states[host] = state
                saveLocked(states)
                lock.unlock()
                return token
            }
            states[host] = state
            saveLocked(states)
            lock.unlock()
            try? await Task.sleep(for: .milliseconds(200))
        }
        return nil
    }

    /// Whether this lease is still inside its期限. A fetch that
    /// outlives it discards its result instead of saving it.
    static func isLeaseValid(host: String, token: String?) -> Bool {
        guard let token else { return false }
        lock.lock()
        defer { lock.unlock() }
        let state = pruned(loadLocked()[host.lowercased()] ?? HostState(),
                           now: Date())
        return state.leases[token] != nil
    }

    static func release(host: String, token: String?) {
        guard let token else { return }
        let host = host.lowercased()
        lock.lock()
        defer { lock.unlock() }
        var states = loadLocked()
        var state = pruned(states[host] ?? HostState(), now: Date())
        if state.leases.removeValue(forKey: token) != nil {
            state.lastFinishedAt = Date().timeIntervalSince1970
        }
        states[host] = state
        saveLocked(states)
    }
}

struct NovelPrefetchProgress: Equatable {
    var done: Int
    var total: Int
}

/// Prefetches the next episodes after an update check. Same-host
/// works run in list order; different hosts run in parallel and
/// the domain gate still caps each host. A failure stops that
/// work until the next update; pages are never skipped. Nothing
/// here runs on reading progress alone.
@MainActor
final class NovelPrefetchCoordinator: ObservableObject {
    static let shared = NovelPrefetchCoordinator()
    @Published private(set) var progress: [UUID: NovelPrefetchProgress] = [:]
    private var cancelledIDs: Set<UUID> = []
    private var runningIDs: Set<UUID> = []
    private var manualPauseCount = 0
    /// Sites whose prefetch opened a page but could not
    /// keep it as the saved body (save failed, or a login
    /// screen was fetched instead) in the latest run.
    /// The update result counts these as failed; a plain
    /// fetch failure keeps its existing silent handling.
    private var bodyFailureIDs: Set<UUID> = []
    /// Episode progress reporting for the top progress
    /// bar. `progress` drops an item when it finishes,
    /// so finished counts are kept aside until the run
    /// ends; the reporter receives aggregate
    /// (done, planned) across the run's works.
    private var progressReporters: [UUID: (UUID, Int, Int) -> Void] = [:]
    private var finishedProgressDone: [UUID: Int] = [:]
    private var plannedProgressTotal: [UUID: Int] = [:]

    func cancel(_ id: UUID) { cancelledIDs.insert(id) }
    func cancelAll() { cancelledIDs.formUnion(runningIDs) }
    func beginManualOpen() { manualPauseCount += 1 }
    func endManualOpen() { manualPauseCount = max(0, manualPauseCount - 1) }

    /// Returns the sites that failed to keep a fetched
    /// page as the saved body (see `bodyFailureIDs`).
    @discardableResult
    func run(
        items: [LinkItem], mode: UpdateMode = .screen,
        deadline: Date? = nil,
        diagnostic: BackgroundDiagnosticRun? = nil,
        onProgress: ((UUID, Int, Int) -> Void)? = nil
    ) async -> Set<UUID> {
        let parameters = TimeoutSettingsStore.parameters(for: mode)
        let deadline = deadline ?? Date().addingTimeInterval(
            TimeInterval(parameters.overallSeconds))
        let novels = items.filter { NovelStore.shared.isNovel($0) }
        guard !novels.isEmpty else {
            diagnostic?.stage(
                "先取り", result: "対象0", counts: "対象=0")
            return []
        }
        // Planned episodes: the settings' prefetch count
        // per work. Fewer may actually be fetched (no
        // next episode, failure, already saved); the
        // caller completing its session covers that.
        // Without a caller session (Wi-Fi / background
        // prefetch), this run owns a progress session.
        let plannedTotal = novels.reduce(0) {
            $0 + max(0, NovelStore.shared
                .domainSettings(for: $1).prefetchCount)
        }
        let ownSessionID: UUID? = onProgress == nil
            ? UpdateProgressCenter.shared.begin(total: plannedTotal)
            : nil
        var standaloneDone: [UUID: Int] = [:]
        let reporter: (UUID, Int, Int) -> Void = onProgress
            ?? { itemID, done, _ in
                standaloneDone[itemID] = done
                if let ownSessionID {
                    UpdateProgressCenter.shared.update(
                        ownSessionID,
                        completed: standaloneDone.values
                            .reduce(0, +),
                        total: plannedTotal)
                }
            }
        for item in novels {
            progressReporters[item.id] = reporter
            finishedProgressDone[item.id] = 0
            plannedProgressTotal[item.id] = max(
                0, NovelStore.shared
                    .domainSettings(for: item).prefetchCount)
        }
        PageDiagnostic.record(
            "一括開始 種別=先取り 機会=\(mode == .batch ? "裏処理" : "画面")"
                + " 対象=\(novels.count)")
        diagnostic?.stage(
            "先取り", result: "開始",
            counts: "対象=\(novels.count)")
        bodyFailureIDs.subtract(novels.map(\.id))
        var hosts: [String] = []
        var byHost: [String: [LinkItem]] = [:]
        for item in novels {
            let host = item.url?.host?.lowercased() ?? ""
            if byHost[host] == nil { hosts.append(host) }
            byHost[host, default: []].append(item)
        }
        // Same-host works in list order, hosts in parallel up to
        // the configured並列数; the domain gate caps each host.
        await withTaskGroup(of: Void.self) { group in
            var nextHost = 0
            var running = 0
            while nextHost < hosts.count || running > 0 {
                while nextHost < hosts.count,
                      running < max(1, parameters.parallelCount) {
                    let works = byHost[hosts[nextHost]] ?? []
                    nextHost += 1
                    running += 1
                    group.addTask { @MainActor in
                        for item in works {
                            await self.prefetchOne(
                                item, mode: mode, deadline: deadline)
                        }
                    }
                }
                if running > 0 {
                    await group.next()
                    running -= 1
                }
            }
        }
        for item in novels {
            progressReporters[item.id] = nil
            finishedProgressDone[item.id] = nil
            plannedProgressTotal[item.id] = nil
        }
        if let ownSessionID {
            UpdateProgressCenter.shared.finish(ownSessionID)
        }
        let failures = bodyFailureIDs.intersection(novels.map(\.id))
        PageDiagnostic.record(
            "一括終了 種別=先取り 機会=\(mode == .batch ? "裏処理" : "画面")"
                + " 対象=\(novels.count) 失敗=\(failures.count)")
        diagnostic?.stage(
            "先取り",
            result: failures.isEmpty ? "成功" : "失敗",
            reason: failures.isEmpty ? nil : "取得失敗",
            counts: "対象=\(novels.count) 失敗=\(failures.count)")
        return failures
    }

    /// Reports one work's episode progress; the
    /// session owner sums these per item.
    private func reportEpisodeProgress(_ itemID: UUID) {
        guard let reporter = progressReporters[itemID] else { return }
        let done = max(
            finishedProgressDone[itemID] ?? 0,
            progress[itemID]?.done ?? 0)
        reporter(itemID, done, plannedProgressTotal[itemID] ?? 0)
    }

    private func prefetchOne(_ item: LinkItem, mode: UpdateMode,
                             deadline: Date) async {
        let store = NovelStore.shared
        let settings = store.domainSettings(for: item)
        guard settings.prefetchCount > 0, let host = item.url?.host else { return }
        cancelledIDs.remove(item.id)
        runningIDs.insert(item.id)
        progress[item.id] = NovelPrefetchProgress(done: 0, total: settings.prefetchCount)
        reportEpisodeProgress(item.id)
        // The reading position is held aside for the
        // whole run: fetching advances its own cursor
        // (a copy of the URL) along next links, and the
        // reader's place is put back afterwards if the
        // update moved it. A manual move during the run
        // is never overwritten. Finishing also forces
        // the list / card episode numbers to recompute.
        let positionSnapshot = store.snapshotReadingPosition(
            itemID: item.id)
        defer {
            store.restoreReadingPosition(
                itemID: item.id, snapshot: positionSnapshot)
            store.noteSavedPagesChanged()
            runningIDs.remove(item.id)
            finishedProgressDone[item.id] = max(
                finishedProgressDone[item.id] ?? 0,
                progress[item.id]?.done ?? 0)
            progress[item.id] = nil
            reportEpisodeProgress(item.id)
        }
        // Refill the current page first when it is not saved
        // (for example after saved pages were cleared): without
        // it the progress display has no current position and
        // the following pages would be saved out of order. This
        // does not consume the prefetch count, which is for the
        // pages after the basis.
        //
        // The "saved pages" basis is the exception: its basis
        // is the saved pages themselves, so refilling the
        // reading position first would turn the position into
        // the basis. After every saved page was cleared that
        // made prefetching restart after the reading position
        // (for example at episode 28) instead of from the
        // first episode. With that basis the position page is
        // only saved when prefetching reaches it in order.
        if settings.prefetchBasis != "loaded",
           Date() < deadline,
           !cancelledIDs.contains(item.id),
           let progressURL = store.progress(for: item)
            .flatMap({ URL(string: $0.urlString) }),
           item.url.map({ !NovelLinkDetector.samePath(progressURL, $0) }) == true,
           !PageArchiveStore.hasSavedPage(
               itemID: item.id, registeredURL: item.url,
               pageURL: progressURL) {
            guard let refilled = await fetchAndSave(
                progressURL, item: item, host: host,
                settings: settings, mode: mode)
            else { return }
            store.recordEpisodeLinks(
                itemID: item.id, current: refilled.finalURL,
                previous: NovelLinkDetector.previousURL(
                    fromHTML: refilled.html,
                    currentURL: refilled.finalURL, store: store),
                next: NovelLinkDetector.nextURL(
                    fromHTML: refilled.html,
                    currentURL: refilled.finalURL, store: store))
            store.noteRememberedTotal(for: item)
            store.noteSavedPagesChanged()
        }
        // Fetching cursor: a copy of the basis URL,
        // advanced along next links. It is never the
        // reading position itself.
        var fetchCursorURL: URL?
        if settings.prefetchBasis == "loaded" {
            // The basis is the furthest page actually
            // saved right now, never the remembered
            // maximum and never the reading position:
            // after every saved page was cleared, nothing
            // is saved, so it starts at TOP and the first
            // episode is fetched first, however far the
            // reading position had advanced. When pages
            // are saved, it continues after the furthest
            // saved episode.
            fetchCursorURL = store.furthestSavedEpisodeURL(for: item)
                ?? item.url
        } else {
            fetchCursorURL = store.progress(for: item).flatMap { URL(string: $0.urlString) }
                ?? item.url
        }
        var done = 0
        // Pages this run has already stood on: a next
        // link that leads back to one of them is a
        // cycle, and following it would loop forever
        // now that already-saved pages do not consume
        // the prefetch count.
        var visitedKeys: Set<String> = []
        while done < settings.prefetchCount {
            if cancelledIDs.contains(item.id) || Task.isCancelled { return }
            if Date() >= deadline { return }
            while manualPauseCount > 0 {
                if cancelledIDs.contains(item.id) { return }
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard let base = fetchCursorURL else { return }
            let baseKey = PageArchiveStore
                .normalizedPageKey(base)
            guard visitedKeys.insert(baseKey).inserted
            else { return }
            guard let next = await candidateNext(
                    after: base, item: item, host: host,
                    settings: settings, mode: mode) else { return }
            // Already saved: follow its next link onward
            // without consuming the prefetch count, so a
            // run that starts before already-saved pages
            // still reaches new pages instead of spending
            // the whole count re-counting saved ones.
            if PageArchiveStore.hasSavedPage(
                itemID: item.id, registeredURL: item.url,
                pageURL: next) {
                store.recordEpisodeRelation(
                    itemID: item.id, from: base, to: next)
                fetchCursorURL = next
                continue
            }
            guard let loaded = await fetchAndSave(
                next, item: item, host: host, settings: settings,
                mode: mode) else { return }
            // The prefetched page's relations join the
            // chain, so its position is decided by the
            // chain, not by when it was saved.
            store.recordEpisodeRelation(
                itemID: item.id, from: base, to: loaded.finalURL)
            store.recordEpisodeLinks(
                itemID: item.id, current: loaded.finalURL,
                previous: NovelLinkDetector.previousURL(
                    fromHTML: loaded.html,
                    currentURL: loaded.finalURL, store: store),
                next: NovelLinkDetector.nextURL(
                    fromHTML: loaded.html,
                    currentURL: loaded.finalURL, store: store))
            fetchCursorURL = loaded.finalURL
            store.noteRememberedTotal(for: item)
            store.noteSavedPagesChanged()
            // An unchanged page (304) was already saved:
            // it does not consume the count either.
            if loaded.statusCode == 304 { continue }
            done += 1
            progress[item.id] = NovelPrefetchProgress(done: done, total: settings.prefetchCount)
            reportEpisodeProgress(item.id)
        }
    }

    /// Next episode URL after `base`, decided by the
    /// base page's own next link only: first the saved
    /// copy's next link, then one load of the base page
    /// itself (a copy, never the page being read) to
    /// read its next link. The episode list and URL
    /// numbers never decide the next page. The one
    /// exception is starting from the TOP, which has no
    /// next link: the first episode of its contents
    /// (目次) is the entry, and every page after that is
    /// reached by next links only. The first episode
    /// href in the document is not the entry: work tops
    /// put 続きから読む / 最新話 links before the
    /// contents, so that started mid-work (Kakuyomu).
    ///
    /// When a saved copy exists but its entry / next
    /// link cannot be read from it, the base page is
    /// loaded again with the unchanged check bypassed:
    /// a 304 would hand back the same unreadable saved
    /// HTML and prefetching would fetch nothing, every
    /// time (the TOP-registered work fetched 0 pages).
    private func candidateNext(after base: URL, item: LinkItem, host: String,
                               settings: NovelDomainSettings,
                               mode: UpdateMode) async -> URL? {
        let store = NovelStore.shared
        let isTop = item.url.map {
            NovelLinkDetector.samePath(base, $0)
        } == true
        var savedCopyUnreadable = false
        if let html = PageArchiveStore.savedHTML(itemID: item.id, registeredURL: item.url, pageURL: base) {
            if isTop {
                if let first = NovelLinkDetector.firstEpisodeURL(fromHTML: html, contentsURL: base) {
                    return first
                }
            } else if let next = NovelLinkDetector.nextURL(fromHTML: html, currentURL: base, store: store) {
                store.recordEpisodeRelation(
                    itemID: item.id, from: base, to: next)
                return next
            }
            savedCopyUnreadable = true
        }
        guard let loaded = await fetchPage(
            base, item: item, host: host, settings: settings,
            mode: mode, save: false,
            bypassUnchangedCheck: savedCopyUnreadable)
        else { return nil }
        let html = loaded.html
        if isTop {
            let episodes = NovelLinkDetector.contentsEpisodeURLs(fromHTML: html, contentsURL: base)
            if episodes.count >= 2 {
                store.saveEpisodeList(itemID: item.id, urls: episodes)
            }
            return episodes.first
        }
        guard let next = NovelLinkDetector.nextURL(fromHTML: html, currentURL: base, store: store)
        else { return nil }
        store.recordEpisodeRelation(
            itemID: item.id, from: base, to: next)
        return next
    }

    private func fetchAndSave(_ url: URL, item: LinkItem, host: String,
                              settings: NovelDomainSettings,
                              mode: UpdateMode) async -> PageSaver.LoadedPage? {
        await fetchPage(url, item: item, host: host, settings: settings,
                        mode: mode, save: true)
    }

    /// One gated load through the shared page saver: the page is
    /// opened in a browser and saved exactly like a page the user
    /// opens, images included. An unchanged saved page (304) is
    /// skipped. Failures, timeouts and loads that outlive the
    /// domain lease return nil without saving, so the next update
    /// retries the same page. A login-looking result never
    /// replaces the previous saved body, and a save that did
    /// not land is a failure, not a fetched page: both stop
    /// this work and count in the update result as failed.
    private func fetchPage(_ url: URL, item: LinkItem, host: String,
                           settings: NovelDomainSettings,
                           mode: UpdateMode,
                           save: Bool,
                           bypassUnchangedCheck: Bool = false) async -> PageSaver.LoadedPage? {
        let parameters = TimeoutSettingsStore.parameters(for: mode)
        guard let token = await NovelDomainGate.acquire(
            host: host, settings: settings, priority: .prefetch,
            mode: mode) else { return nil }
        defer { NovelDomainGate.release(host: host, token: token) }
        if cancelledIDs.contains(item.id) { return nil }
        let timeout = TimeInterval(parameters.prefetchSeconds)
        // Unchanged check first, so a saved page that has not
        // changed is not loaded and saved all over again.
        // Validators may sit under a same-URL registration,
        // so the group is consulted, not only this site.
        let validators = groupValidators(for: item, url: url)
        if !bypassUnchangedCheck,
           validators.etag != nil || validators.lastModified != nil {
            if await isUnchanged(
                url: url, validators: validators,
                timeout: timeout),
               let html = groupSavedHTML(for: item, url: url) {
                return PageSaver.LoadedPage(
                    html: html, finalURL: url, statusCode: 304)
            }
            if cancelledIDs.contains(item.id) { return nil }
            guard NovelDomainGate.isLeaseValid(host: host, token: token)
            else { return nil }
        }
        if save {
            let outcome = await AutoPageFetcher.fetchAndSave(
                itemID: item.id, registeredURL: item.url,
                url: url, timeout: timeout, origin: .prefetch,
                acceptResult: {
                    NovelDomainGate.isLeaseValid(
                        host: host, token: token)
                })
            switch outcome {
            case .saved(let loaded):
                return loaded
            case .loginPage, .saveFailed:
                bodyFailureIDs.insert(item.id)
                return nil
            case .fetchFailed:
                return nil
            }
        }
        guard let loaded = await PageSaver.load(
            itemID: item.id, registeredURL: item.url,
            url: url, timeout: timeout,
            save: false, origin: .prefetch,
            acceptResult: {
                NovelDomainGate.isLeaseValid(host: host, token: token)
            }) else { return nil }
        let assessment = LoginPageDetector.assess(
            url: loaded.finalURL, html: loaded.html)
        LoginPageDetector.recordDiagnostic(
            url: loaded.finalURL, assessment: assessment,
            entrance: PageArchiveStore.SaveOrigin.prefetch.rawValue)
        if assessment.isLikelyLoginPage {
            bodyFailureIDs.insert(item.id)
            return nil
        }
        return loaded
    }

    /// ETag / Last-Modified held for this page under any
    /// same-URL registration.
    private func groupValidators(
        for item: LinkItem, url: URL
    ) -> (etag: String?, lastModified: String?) {
        for registration in NovelStore.shared
            .sameURLRegistrations(for: item) {
            let validators = PageArchiveStore.validators(
                itemID: registration.id,
                registeredURL: registration.url, pageURL: url)
            if validators.etag != nil
                || validators.lastModified != nil {
                return validators
            }
        }
        return (nil, nil)
    }

    private func groupSavedHTML(
        for item: LinkItem, url: URL
    ) -> String? {
        for registration in NovelStore.shared
            .sameURLRegistrations(for: item) {
            if let html = PageArchiveStore.savedHTML(
                itemID: registration.id,
                registeredURL: registration.url, pageURL: url) {
                return html
            }
        }
        return nil
    }

    /// Conditional request judgement, like the update
    /// check's: HEAD first (GET when HEAD is refused),
    /// and when both validators are held but the ETag did
    /// not match, one retry with Last-Modified only,
    /// because some servers vary the ETag between edge
    /// copies of an unchanged page.
    private func isUnchanged(
        url: URL,
        validators: (etag: String?, lastModified: String?),
        timeout: TimeInterval
    ) async -> Bool {
        if await conditionalStatus(
            url: url, validators: validators,
            includeETag: true, timeout: timeout) == 304 {
            return true
        }
        guard validators.etag != nil,
              validators.lastModified != nil else { return false }
        return await conditionalStatus(
            url: url, validators: validators,
            includeETag: false, timeout: timeout) == 304
    }

    private func conditionalStatus(
        url: URL,
        validators: (etag: String?, lastModified: String?),
        includeETag: Bool, timeout: TimeInterval
    ) async -> Int? {
        func request(method: String) -> URLRequest {
            var request = URLRequest(
                url: url, timeoutInterval: timeout)
            request.httpMethod = method
            request.cachePolicy = .reloadIgnoringLocalCacheData
            if includeETag, let etag = validators.etag {
                request.setValue(
                    etag, forHTTPHeaderField: "If-None-Match")
            }
            if let lastModified = validators.lastModified {
                request.setValue(
                    lastModified,
                    forHTTPHeaderField: "If-Modified-Since")
            }
            return request
        }
        var status: Int?
        if let (_, response) = try? await BrowserCookieSession
            .data(for: request(method: "HEAD")) {
            status = (response as? HTTPURLResponse)?.statusCode
        }
        if status == 405 || status == 501 {
            if let (_, response) = try? await BrowserCookieSession
                .data(for: request(method: "GET")) {
                status = (response as? HTTPURLResponse)?.statusCode
            }
        }
        return status
    }
}

// MARK: - Novel settings section

struct NovelSettingsSection: View {
    @Binding var isExpanded: Bool
    /// Owned by the settings screen: a sheet attached inside
    /// this DisclosureGroup row is dismissed as soon as the
    /// form rebuilds (same failure as the 7.23 fixed-text
    /// editor), so presentation lives one level up.
    @Binding var editingDomain: String?
    @ObservedObject private var store = NovelStore.shared
    @State private var newDomain = ""

    var body: some View {
        DisclosureGroup("小説", isExpanded: $isExpanded) {
            Toggle("小説モード", isOn: binding(\.enabled))
            if store.settings.enabled {
                Picker("バーの位置", selection: binding(\.barPosition)) {
                    Text("下").tag("bottom")
                    Text("上").tag("top")
                }
                .tint(.primary)
                Picker("自動送りのモード", selection: Binding(
                    get: { store.settings.autoMode == "time" ? "time" : "page" },
                    set: { value in store.updateSettings { $0.autoMode = value } }
                )) {
                    Text("自動ページ送り").tag("page")
                    Text("時間送り").tag("time")
                }
                .tint(.primary)
                Picker("小説モードの文字サイズ", selection: binding(\.fontScale)) {
                    Text("変更しない").tag(0.0)
                    Text("小").tag(0.85)
                    Text("標準").tag(1.0)
                    Text("大").tag(1.15)
                    Text("特大").tag(1.3)
                    Text("最大").tag(1.5)
                }
                .tint(.primary)
                Picker("背景色", selection: binding(\.background)) {
                    Text("サイトのまま").tag("default")
                    Text("白").tag("white")
                    Text("クリーム").tag("cream")
                    Text("薄緑").tag("mint")
                    Text("暗め").tag("dark")
                }
                .tint(.primary)
            }
            Text("登録ドメインのサイトを開くと、前へ・TOP・次へのバーと続き位置が使えます。自動送りはバーのボタンを押したときだけ始まり、秒数はバーで変えます。次ページの判定はサイトによって当たらないことがあります。小説モードの文字サイズと背景色を変えると、ページの配置が崩れることがあります。")
                .font(.caption)
                .foregroundStyle(.secondary)

            if store.settings.enabled {
                Text("小説モードにするドメイン")
                    .font(.subheadline.weight(.semibold))
                ForEach(store.settings.domains, id: \.self) { domain in
                    HStack {
                        Button {
                            editingDomain = domain
                        } label: {
                            HStack {
                                Text(domain).font(.subheadline)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(domain)の小説ドメイン設定")
                        Button(role: .destructive) {
                            store.updateSettings { $0.domains.removeAll { $0 == domain } }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(domain)を削除")
                    }
                }
                Text("ドメインをタップすると、同時アクセス・待ち時間・先取りを設定できます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    TextField("example.com", text: $newDomain)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("追加") {
                        if let domain = NovelStore.normalizedDomain(newDomain) {
                            store.updateSettings { settings in
                                if !settings.domains.contains(domain) {
                                    settings.domains.append(domain)
                                }
                            }
                            newDomain = ""
                        }
                    }
                    .disabled(NovelStore.normalizedDomain(newDomain) == nil)
                }
            }
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<NovelSettings, Value>) -> Binding<Value> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { value in store.updateSettings { $0[keyPath: keyPath] = value } }
        )
    }
}


struct NovelDomainSheetItem: Identifiable {
    let domain: String
    var id: String { domain }
}

/// Per-domain fetch settings, opened by tapping a domain in the
/// novel domain list.
struct NovelDomainSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = NovelStore.shared
    let domain: String
    /// Registered sites on this exact host, in list order.
    /// Empty means no confirmation button is shown.
    var registeredSites: [LinkItem] = []
    @State private var confirmationSite: LinkItem?

    private var settings: NovelDomainSettings {
        store.domainSettings(forHost: domain)
    }

    var body: some View {
        NavigationStack {
            Form {
                if !registeredSites.isEmpty {
                    Section {
                        ForEach(registeredSites) { site in
                            Button {
                                confirmationSite = site
                            } label: {
                                HStack(spacing: 8) {
                                    Text(site.title)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    Spacer(minLength: 8)
                                    Text("開く")
                                        .foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(
                                "\(site.title)を開いてログインや確認をする")
                        }
                    } header: {
                        Text("ログイン・確認")
                    } footer: {
                        Text("登録済みサイトを開いて、ログインや確認画面を進められます。Cookieはアプリのブラウザに保存され、更新確認や先取りでも使われます。ここで開いただけでは保存ページや続き位置は変わらず、閉じても自動更新しません。")
                    }
                }
                Section("取得") {
                    Picker("同時アクセス最大数", selection: binding(\.maxConcurrent)) {
                        Text("1").tag(1)
                        Text("2").tag(2)
                        Text("3").tag(3)
                    }
                    .tint(.primary)
                    Picker("待ち時間", selection: binding(\.waitSeconds)) {
                        ForEach(1...10, id: \.self) { seconds in
                            Text("\(seconds)秒").tag(seconds)
                        }
                    }
                    .tint(.primary)
                    Text("前景の更新、裏の全更新、先取りの全部に効きます。1ページ取って次へ行く前に待ちます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("自動更新") {
                    Picker("自動更新間隔", selection: binding(\.autoUpdateIntervalMinutes)) {
                        Text("更新しない").tag(0)
                        Text("30分").tag(30)
                        Text("60分").tag(60)
                        Text("120分").tag(120)
                        Text("360分").tag(360)
                        Text("720分").tag(720)
                    }
                    .tint(.primary)
                    Text("画面を開いたときの自動更新は、この間隔がたってから行います。「更新しない」でも手動更新はできます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("先取り") {
                    Picker("先取り件数", selection: binding(\.prefetchCount)) {
                        Text("0件").tag(0)
                        Text("1件").tag(1)
                        Text("5件").tag(5)
                        Text("10件").tag(10)
                        Text("20件").tag(20)
                    }
                    .tint(.primary)
                    Picker("先取りの基準", selection: binding(\.prefetchBasis)) {
                        Text("現在のページ").tag("current")
                        Text("保存済みのページ").tag("loaded")
                    }
                    .tint(.primary)
                    Text("更新したときに、次のページを裏で取って保存します。現在のページが基準なら現在から先の分だけを保ち、保存済みのページが基準なら更新のたびに増えていきます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(domain)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") { dismiss() }
                }
            }
            .sheet(item: $confirmationSite) { site in
                NovelDomainConfirmationView(item: site)
            }
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<NovelDomainSettings, Value>) -> Binding<Value> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { value in
                store.updateSettings { all in
                    var next = all.domainSettings[domain] ?? NovelDomainSettings()
                    next[keyPath: keyPath] = value
                    all.domainSettings[domain] = next
                }
            }
        )
    }
}

/// Confirmation-only browser opened from novel domain
/// settings. It shares the in-app browser's cookie store so a
/// login or confirmation the user completes here is kept, but
/// it deliberately has no saved-page, progress or checked
/// handling: opening it changes none of those, and closing it
/// starts no update.
struct NovelDomainConfirmationView: View {
    @Environment(\.dismiss) private var dismiss
    let item: LinkItem
    @StateObject private var controller =
        NovelDomainConfirmationController()

    var body: some View {
        NavigationStack {
            NovelDomainConfirmationWebView(
                controller: controller,
                initialURL: item.url)
            .navigationTitle(item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button {
                        controller.goBack()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(!controller.canGoBack)
                    .accessibilityLabel("戻る")
                    Button {
                        controller.goForward()
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(!controller.canGoForward)
                    .accessibilityLabel("進む")
                    Spacer()
                    if controller.isLoading {
                        ProgressView()
                    }
                    Button {
                        controller.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("再読み込み")
                }
            }
        }
    }
}

@MainActor
private final class NovelDomainConfirmationController:
    NSObject, ObservableObject, WKNavigationDelegate,
    WKUIDelegate {
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isLoading = false

    let webView: WKWebView
    private var didLoadInitialURL = false
    /// This confirmation browser only ever loads from the
    /// network, so its navigation counts as communication.
    private var networkToken: NetworkActivityToken?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        webView = WKWebView(
            frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
    }

    func loadIfNeeded(_ url: URL?) {
        guard !didLoadInitialURL, let url,
              url.scheme == "http" || url.scheme == "https"
        else { return }
        didLoadInitialURL = true
        webView.load(URLRequest(url: url))
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }
    func reload() { webView.reload() }

    private func refreshState() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
        if webView.isLoading {
            if networkToken == nil {
                networkToken = NetworkActivityToken()
            }
        } else {
            networkToken?.invalidate()
            networkToken = nil
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        let scheme = navigationAction.request.url?.scheme
        decisionHandler(
            scheme == "http" || scheme == "https"
                || scheme == "about" ? .allow : .cancel)
    }

    func webView(
        _ webView: WKWebView,
        didStartProvisionalNavigation navigation: WKNavigation!
    ) {
        refreshState()
    }

    func webView(
        _ webView: WKWebView,
        didFinish navigation: WKNavigation!
    ) {
        refreshState()
    }

    func webView(
        _ webView: WKWebView,
        didFail navigation: WKNavigation!,
        withError error: Error
    ) {
        refreshState()
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        refreshState()
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // Login and confirmation flows sometimes open a new
        // window; keep them in this sheet and cookie store.
        if navigationAction.targetFrame == nil,
           let url = navigationAction.request.url,
           url.scheme == "http" || url.scheme == "https" {
            webView.load(URLRequest(url: url))
        }
        return nil
    }
}

private struct NovelDomainConfirmationWebView:
    UIViewRepresentable {
    let controller: NovelDomainConfirmationController
    let initialURL: URL?

    func makeUIView(context: Context) -> WKWebView {
        controller.loadIfNeeded(initialURL)
        return controller.webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}
