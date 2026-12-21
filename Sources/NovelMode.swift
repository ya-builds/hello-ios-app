import SwiftUI
import WebKit

// MARK: - Novel mode models

struct NovelSettings: Codable, Equatable {
    var enabled: Bool = true
    var domains: [String] = ["kakuyomu.jp", "ncode.syosetu.com"]
    var barPosition: String = "bottom" // bottom / top
    var autoMode: String = "off" // off / page / time
    var autoSeconds: Int = 30
    var fontScale: Double = 0 // 0 = 変更しない
    var background: String = "default" // default / white / cream / mint / dark

    init() {}

    enum CodingKeys: String, CodingKey {
        case enabled, domains, barPosition, autoMode, autoSeconds, fontScale, background
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        domains = try container.decodeIfPresent([String].self, forKey: .domains) ?? ["kakuyomu.jp", "ncode.syosetu.com"]
        barPosition = try container.decodeIfPresent(String.self, forKey: .barPosition) ?? "bottom"
        autoMode = try container.decodeIfPresent(String.self, forKey: .autoMode) ?? "off"
        autoSeconds = min(999, max(1, try container.decodeIfPresent(Int.self, forKey: .autoSeconds) ?? 30))
        fontScale = try container.decodeIfPresent(Double.self, forKey: .fontScale) ?? 0
        background = try container.decodeIfPresent(String.self, forKey: .background) ?? "default"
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

    init(urlString: String, scrollY: Double = 0, scrollRatio: Double = 0, hasNext: Bool? = nil, updatedAt: Date? = nil) {
        self.urlString = urlString
        self.scrollY = scrollY
        self.scrollRatio = scrollRatio
        self.hasNext = hasNext
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case urlString, scrollY, scrollRatio, hasNext, updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        urlString = try container.decode(String.self, forKey: .urlString)
        scrollY = try container.decodeIfPresent(Double.self, forKey: .scrollY) ?? 0
        scrollRatio = try container.decodeIfPresent(Double.self, forKey: .scrollRatio) ?? 0
        hasNext = try container.decodeIfPresent(Bool.self, forKey: .hasNext)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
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

    private let settingsKey = "pocketLink.novelSettings.v1"
    private let progressKey = "pocketLink.novelProgress.v1"
    private let episodeListsKey = "pocketLink.novelEpisodeLists.v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(NovelSettings.self, from: data) {
            settings = decoded
        } else {
            settings = NovelSettings()
        }
        if let data = UserDefaults.standard.data(forKey: progressKey),
           let decoded = try? JSONDecoder().decode([String: NovelProgress].self, from: data) {
            progressByItem = decoded
        } else {
            progressByItem = [:]
        }
        if let data = UserDefaults.standard.data(forKey: episodeListsKey),
           let decoded = try? JSONDecoder().decode([String: [String]].self, from: data) {
            episodeListsByItem = decoded
        } else {
            episodeListsByItem = [:]
        }
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
    }

    private func saveEpisodeLists() {
        if let data = try? JSONEncoder().encode(episodeListsByItem) {
            UserDefaults.standard.set(data, forKey: episodeListsKey)
        }
    }

    func episodeList(for itemID: UUID) -> [URL] {
        (episodeListsByItem[itemID.uuidString] ?? []).compactMap { URL(string: $0) }
    }

    func saveEpisodeList(itemID: UUID, urls: [URL]) {
        guard urls.count >= 2 else { return }
        let strings = urls.map(\.absoluteString)
        if episodeListsByItem[itemID.uuidString] != strings {
            episodeListsByItem[itemID.uuidString] = strings
        }
    }

    private func saveProgress() {
        if let data = try? JSONEncoder().encode(progressByItem) {
            UserDefaults.standard.set(data, forKey: progressKey)
        }
    }

    func updateSettings(_ mutate: (inout NovelSettings) -> Void) {
        var next = settings
        mutate(&next)
        next.autoSeconds = min(999, max(1, next.autoSeconds))
        next.domains = next.domains.compactMap(Self.normalizedDomain).reduce(into: [String]()) { result, domain in
            if !result.contains(domain) { result.append(domain) }
        }
        if next != settings { settings = next }
    }

    func applyBackup(settings backupSettings: NovelSettings?, progress backupProgress: [String: NovelProgress]?) {
        if let backupSettings {
            updateSettings { $0 = backupSettings }
        }
        if let backupProgress {
            progressByItem = backupProgress
        }
    }

    static func normalizedDomain(_ raw: String) -> String? {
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

    func progress(for item: LinkItem) -> NovelProgress? {
        progressByItem[item.id.uuidString]
    }

    func resumeURL(for item: LinkItem) -> URL? {
        guard isNovel(item), let progress = progress(for: item) else { return nil }
        return URL(string: progress.urlString)
    }

    func hasUnread(_ item: LinkItem) -> Bool {
        isNovel(item) && progress(for: item)?.hasNext == true
    }

    func saveProgress(itemID: UUID, url: URL, scrollY: Double, scrollRatio: Double, hasNext: Bool?) {
        let key = itemID.uuidString
        let old = progressByItem[key]
        let next = NovelProgress(
            urlString: url.absoluteString,
            scrollY: scrollY,
            scrollRatio: scrollRatio,
            hasNext: hasNext ?? old?.hasNext,
            updatedAt: Date()
        )
        if old?.urlString == next.urlString,
           old?.hasNext == next.hasNext,
           abs((old?.scrollY ?? 0) - next.scrollY) < 1 {
            return
        }
        progressByItem[key] = next
    }

    func updateHasNext(itemID: UUID, url: URL, hasNext: Bool) {
        let key = itemID.uuidString
        var progress = progressByItem[key] ?? NovelProgress(urlString: url.absoluteString)
        if progress.urlString != url.absoluteString {
            progress = NovelProgress(urlString: url.absoluteString, scrollY: 0, scrollRatio: 0, hasNext: hasNext, updatedAt: Date())
        } else {
            progress.hasNext = hasNext
            progress.updatedAt = Date()
        }
        progressByItem[key] = progress
    }

    func clearProgress(for itemID: UUID) {
        progressByItem.removeValue(forKey: itemID.uuidString)
    }

    /// Deletes cached website data for the work's domain. iOS groups website
    /// data by domain, so other works on the same domain share the deletion;
    /// local storage / records are not touched.
    func clearCache(forURLString urlString: String) async {
        guard let host = URL(string: urlString)?.host?.lowercased() else { return }
        let types: Set<String> = [
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeFetchCache,
            WKWebsiteDataTypeOfflineWebApplicationCache
        ]
        let store = WKWebsiteDataStore.default()
        let records: [WKWebsiteDataRecord] = await withCheckedContinuation { continuation in
            store.fetchDataRecords(ofTypes: types) { records in
                continuation.resume(returning: records)
            }
        }
        let matching = records.filter { record in
            let name = record.displayName.lowercased()
            return host == name || host.hasSuffix("." + name) || name.hasSuffix("." + host)
        }
        if !matching.isEmpty {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.removeData(ofTypes: types, for: matching) {
                    continuation.resume()
                }
            }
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

    /// Extract episode links from a fetched contents page HTML (one page,
    /// only when the user asks to jump). No episode bodies are fetched.
    static func episodeURLs(fromHTML html: String, contentsURL: URL) -> [URL] {
        guard let regex = try? NSRegularExpression(pattern: "href\\s*=\\s*[\'\"]([^\'\"]+)[\'\"]", options: [.caseInsensitive]) else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        var urls: [URL] = []
        for match in regex.matches(in: html, range: range) {
            guard match.numberOfRanges > 1,
                  let r = Range(match.range(at: 1), in: html),
                  let url = URL(string: String(html[r]), relativeTo: contentsURL)?.absoluteURL else { continue }
            urls.append(url)
        }
        return episodeURLs(from: urls, prefix: contentsURL)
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
            let startReading = ["最初から読む", "はじめから読む", "第1話から読む", "1話から読む"]
            if startReading.contains(where: { text.contains($0) }) { return 50 }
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
    @Published private(set) var currentURL: URL?
    @Published private(set) var isAutoRunning = false

    var totalEpisodes: Int? { episodeURLs.count >= 2 ? episodeURLs.count : nil }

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
    private var didFetchTopEpisodeList = false

    func start(item: LinkItem, page: WebPage) {
        if self.item?.id == item.id, self.page === page, task != nil {
            return
        }
        stop(save: false)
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
        episodeURLs = NovelStore.shared.episodeList(for: item.id)
        isAutoRunning = false
        scrollToTopOnScan = false
        didFetchTopEpisodeList = false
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

    func goNext() { navigate(to: links.next) }
    func goPrevious() { navigate(to: links.previous) }
    func goTop() { navigate(to: item?.url) }

    /// Jump to an episode number. Uses the remembered episode list first;
    /// for numeric URLs it rewrites the number; otherwise it reads the
    /// contents page once (cache first) in the background. Episode bodies
    /// are never prefetched. Returns an error message, or nil on success.
    func goToEpisode(_ number: Int) async -> String? {
        guard number >= 1 else { return "話数は1以上で指定してください。" }
        if episodeURLs.count >= 2 {
            guard number <= episodeURLs.count else {
                return "全\(episodeURLs.count)話までしかありません。"
            }
            navigate(to: episodeURLs[number - 1], force: true)
            return nil
        }
        if links.isEpisodePage, let currentURL, let target = Self.numericEpisodeURL(currentURL, number: number) {
            navigate(to: target, force: true)
            return nil
        }
        guard let contentsURL = item?.url else {
            return "TOPが分からないため移動できません。"
        }
        var request = URLRequest(url: contentsURL)
        request.cachePolicy = .returnCacheDataElseLoad
        request.timeoutInterval = 15
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let html = String(decoding: data, as: UTF8.self)
            let episodes = NovelLinkDetector.episodeURLs(fromHTML: html, contentsURL: contentsURL)
            guard episodes.count >= 2 else {
                return "TOPから話一覧を取得できませんでした。"
            }
            episodeURLs = episodes
            if let item { NovelStore.shared.saveEpisodeList(itemID: item.id, urls: episodes) }
            updateCurrentEpisode()
            guard number <= episodes.count else {
                return "全\(episodes.count)話までしかありません。"
            }
            navigate(to: episodes[number - 1], force: true)
            return nil
        } catch {
            return "TOPを取得できませんでした。"
        }
    }

    private static func numericEpisodeURL(_ url: URL, number: Int) -> URL? {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2, let last = parts.last,
              last.allSatisfy({ $0.isNumber }) else { return nil }
        var target = url
        target.deleteLastPathComponent()
        target.appendPathComponent(String(number))
        return target
    }

    private func navigate(to url: URL?, force: Bool = false) {
        guard let url, let page, !page.isLoading else { return }
        if !force {
            guard Date().timeIntervalSince(lastAdvanceAt) > 1 else { return }
        }
        lastAdvanceAt = Date()
        saveCurrentProgress(force: true)
        links = NovelLinkSet(previous: nil, next: nil, tableOfContents: nil)
        isDetermined = false
        scannedURL = nil
        countdown = nil
        remainingSeconds = nil
        scrollToTopOnScan = true
        var request = URLRequest(url: url)
        request.cachePolicy = .useProtocolCachePolicy
        page.webView.load(request)
    }

    private func tick() async {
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
            countdown = nil
            remainingSeconds = nil
            return
        }
        guard !page.isLoading, let url = page.webView.url,
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            return
        }

        if scannedURL != url {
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
        if let result = try? await page.webView.evaluateJavaScript(NovelLinkDetector.extractScript),
           let json = result as? String {
            links = NovelLinkDetector.classify(json: json, currentURL: url, store: store)
        } else {
            links = NovelLinkSet(previous: nil, next: nil, tableOfContents: nil)
        }
        scannedURL = url
        currentURL = url
        isDetermined = true
        // The registered URL is the TOP. Showing it never overwrites the
        // resume position, even if link detection sees a next link there.
        if let topURL = item.url, NovelLinkDetector.samePath(url, topURL),
           links.episodeURLs.count >= 2 {
            links.isContentsPage = true
            links.isEpisodePage = false
        }
        if links.episodeURLs.count >= 2 {
            episodeURLs = links.episodeURLs
            store.saveEpisodeList(itemID: item.id, urls: links.episodeURLs)
        } else if episodeURLs.isEmpty {
            episodeURLs = store.episodeList(for: item.id)
        }
        updateCurrentEpisode()
        Task { await fetchTopEpisodeListIfNeeded(item: item, currentURL: url) }
        // Contents / work-top pages never overwrite the resume position
        // or the unread flag; only episode pages do.
        if links.isEpisodePage {
            store.updateHasNext(itemID: item.id, url: url, hasNext: links.next != nil)
        }
        await applyStyleIfNeeded(page: page, force: true)
        if scrollToTopOnScan {
            scrollToTopOnScan = false
            await scrollToTop(page: page, currentURL: url)
        } else if links.isEpisodePage {
            await restoreScrollIfNeeded(page: page, item: item, currentURL: url)
        }
        countdown = nil
        remainingSeconds = nil
    }

    /// Reads the registered TOP page once in the background (cache first)
    /// to learn the episode list / total. No episode bodies are fetched
    /// and the visible page never switches to the TOP.
    private func fetchTopEpisodeListIfNeeded(item: LinkItem, currentURL url: URL) async {
        guard !didFetchTopEpisodeList, let topURL = item.url,
              !NovelLinkDetector.samePath(url, topURL) else { return }
        didFetchTopEpisodeList = true
        var request = URLRequest(url: topURL)
        request.cachePolicy = .returnCacheDataElseLoad
        request.timeoutInterval = 15
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return }
        let html = String(decoding: data, as: UTF8.self)
        let episodes = NovelLinkDetector.episodeURLs(fromHTML: html, contentsURL: topURL)
        guard episodes.count >= 2 else { return }
        episodeURLs = episodes
        NovelStore.shared.saveEpisodeList(itemID: item.id, urls: episodes)
        updateCurrentEpisode()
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
        guard let currentURL else { currentEpisode = nil; return }
        if let index = episodeURLs.firstIndex(where: { NovelLinkDetector.samePath($0, currentURL) }) {
            currentEpisode = index + 1
            return
        }
        guard links.isEpisodePage else { currentEpisode = nil; return }
        let parts = currentURL.pathComponents.filter { $0 != "/" }
        if parts.count >= 2, let last = parts.last, last.allSatisfy({ $0.isNumber }),
           let number = Int(last) {
            currentEpisode = number
            return
        }
        currentEpisode = nil
    }

    private func applyStyleIfNeeded(page: WebPage, force: Bool = false) async {
        let settings = NovelStore.shared.settings
        let signature = "\(settings.fontScale)-\(settings.background)"
        guard force || signature != lastStyleSignature else { return }
        lastStyleSignature = signature
        _ = try? await page.webView.evaluateJavaScript(NovelLinkDetector.styleScript(settings: settings))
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
        guard let page, let item, !page.isLoading, !page.loadFailed,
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
            hasNext: isDetermined ? links.next != nil : nil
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
        }
        countdown = (countdown ?? Double(settings.autoSeconds)) - 0.25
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
    @ObservedObject var controller: NovelBrowserController
    @ObservedObject private var store = NovelStore.shared
    @State private var showingSeconds = false
    @State private var showingEpisodeJump = false
    @State private var episodeText = ""
    @State private var jumpError: String?
    @State private var isJumping = false

    private var autoOn: Bool { controller.isAutoRunning }

    var body: some View {
        HStack(spacing: 4) {
            barButton(title: "前へ", systemImage: "chevron.left", enabled: controller.links.previous != nil) {
                controller.goPrevious()
            }
            barButton(title: "TOP", systemImage: "list.bullet", enabled: true) {
                controller.goTop()
            }
            barButton(
                title: autoOn ? "自動オン" : "自動オフ",
                systemImage: autoOn ? "play.circle.fill" : "play.circle",
                enabled: true
            ) {
                controller.toggleAuto()
            }
            Button {
                showingSeconds = true
            } label: {
                VStack(spacing: 1) {
                    Text(remainingText)
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                    Text("秒数").font(.caption2)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("自動送りの秒数 \(remainingText)")
            Button {
                episodeText = controller.currentEpisode.map(String.init) ?? ""
                jumpError = nil
                showingEpisodeJump = true
            } label: {
                VStack(spacing: 1) {
                    Text(episodeText2)
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                    Text("話数").font(.caption2)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("話数 \(episodeText2)。タップで話数指定")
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
        switch (controller.currentEpisode, controller.totalEpisodes) {
        case let (current?, total?): return "\(current)/\(total)"
        case let (current?, nil): return "\(current)話"
        case let (nil, total?): return "全\(total)話"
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
                    Text("話")
                }
                if let total = controller.totalEpisodes {
                    Text("全\(total)話").font(.caption).foregroundStyle(.secondary)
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
                            let error = await controller.goToEpisode(number)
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
        .presentationDetents([.height(220)])
    }

    private func barButton(title: String, systemImage: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Image(systemName: systemImage).font(.body.weight(.semibold))
                Text(title).font(.caption2)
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

// MARK: - Novel settings section

struct NovelSettingsSection: View {
    @ObservedObject private var store = NovelStore.shared
    @State private var newDomain = ""

    var body: some View {
        Section {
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
                Picker("文字サイズ", selection: binding(\.fontScale)) {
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
        } header: {
            Text("小説モード")
        } footer: {
            Text("登録ドメインのサイトを開くと、前へ・TOP・次へのバーと続き位置が使えます。自動送りはバーのボタンを押したときだけ始まり、秒数はバーで変えます。次ページの判定はサイトによって当たらないことがあります。文字サイズと背景色を変えると、ページの配置が崩れることがあります。")
        }

        if store.settings.enabled {
            Section("小説モードにするドメイン") {
                ForEach(store.settings.domains, id: \.self) { domain in
                    HStack {
                        Text(domain).font(.subheadline)
                        Spacer()
                        Button(role: .destructive) {
                            store.updateSettings { $0.domains.removeAll { $0 == domain } }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(domain)を削除")
                    }
                }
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
