import SwiftUI
import WebKit

// MARK: - Novel mode models

struct NovelSettings: Codable, Equatable {
    var enabled: Bool = true
    var domains: [String] = ["kakuyomu.jp", "ncode.syosetu.com"]
    var barPosition: String = "bottom" // bottom / top
    var autoMode: String = "off" // off / page / time
    var autoSeconds: Int = 30
    var fontScale: Double = 1.0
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
        fontScale = try container.decodeIfPresent(Double.self, forKey: .fontScale) ?? 1.0
        background = try container.decodeIfPresent(String.self, forKey: .background) ?? "default"
    }

    var summary: String {
        let autoLabel = autoMode == "page" ? "自動ページ送り\(autoSeconds)秒" : (autoMode == "time" ? "時間送り\(autoSeconds)秒" : "自動送りオフ")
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

    private let settingsKey = "pocketLink.novelSettings.v1"
    private let progressKey = "pocketLink.novelProgress.v1"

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
    }

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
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
      var items = anchors.slice(0, 600).map(function(a) {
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
        guard let data = json.data(using: .utf8),
              let rawLinks = try? JSONDecoder().decode([RawLink].self, from: data) else {
            return NovelLinkSet(previous: nil, next: nil, tableOfContents: fallbackTableOfContents(currentURL: currentURL))
        }
        var bestNext: (score: Int, url: URL)?
        var bestPrevious: (score: Int, url: URL)?
        var bestContents: (score: Int, url: URL)?

        for raw in rawLinks {
            guard let url = URL(string: raw.href),
                  store.matchesDomain(url),
                  !isSamePage(url, currentURL) else { continue }
            let text = normalize(raw.text + " " + raw.label)
            if let score = score(text: text, rel: raw.rel, kind: .next), bestNext == nil || score > bestNext!.score {
                bestNext = (score, url)
            }
            if let score = score(text: text, rel: raw.rel, kind: .previous), bestPrevious == nil || score > bestPrevious!.score {
                bestPrevious = (score, url)
            }
            if let score = score(text: text, rel: raw.rel, kind: .contents), bestContents == nil || score > bestContents!.score {
                bestContents = (score, url)
            }
        }
        return NovelLinkSet(
            previous: bestPrevious?.url,
            next: bestNext?.url,
            tableOfContents: bestContents?.url ?? fallbackTableOfContents(currentURL: currentURL)
        )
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
            let exact = ["目次", "一覧", "作品トップ", "トップ", "エピソード一覧", "話一覧", "contents", "index"]
            if exact.contains(text) { return 90 }
            let contains = ["目次", "エピソード一覧", "話一覧", "作品トップへ", "一覧へ戻る"]
            if contains.contains(where: { text.contains($0) }) { return 70 }
            return nil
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
        return """
        (function() {
          var id = 'pocket-novel-style';
          var style = document.getElementById(id);
          if (!style) {
            style = document.createElement('style');
            style.id = id;
            (document.head || document.documentElement).appendChild(style);
          }
          style.textContent = 'body { font-size: \(percent)% !important; line-height: 1.8 !important; } \(colorRules.replacingOccurrences(of: "\n", with: " "))';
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
    @Published private(set) var isPaused = false
    @Published private(set) var isDetermined = false

    private weak var page: WebPage?
    private var item: LinkItem?
    private var task: Task<Void, Never>?
    private var scannedURL: URL?
    private var restoredURL: URL?
    private var countdown: Double?
    private var lastAdvanceAt = Date.distantPast
    private var lastSavedY: Double = -1
    private var lastSavedAt = Date.distantPast
    private var lastStyleSignature = ""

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
        isPaused = false
        isDetermined = false
        scannedURL = nil
        restoredURL = nil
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
        countdown = nil
        remainingSeconds = nil
    }

    func pauseForInterruption() {
        saveCurrentProgress(force: true)
        isPaused = true
    }

    func togglePause() {
        isPaused.toggle()
    }

    func goNext() { navigate(to: links.next) }
    func goPrevious() { navigate(to: links.previous) }
    func goTableOfContents() { navigate(to: links.tableOfContents) }

    private func navigate(to url: URL?) {
        guard let url, let page, !page.isLoading else { return }
        guard Date().timeIntervalSince(lastAdvanceAt) > 1 else { return }
        lastAdvanceAt = Date()
        saveCurrentProgress(force: true)
        links = NovelLinkSet(previous: nil, next: nil, tableOfContents: nil)
        isDetermined = false
        scannedURL = nil
        countdown = nil
        remainingSeconds = nil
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
        if page.loadFailed {
            countdown = nil
            remainingSeconds = nil
            return
        }
        guard !page.isLoading, let currentURL = page.webView.url,
              ["http", "https"].contains(currentURL.scheme?.lowercased() ?? "") else {
            return
        }

        if scannedURL != currentURL {
            await scan(page: page, item: item, currentURL: currentURL)
            return
        }

        await applyStyleIfNeeded(page: page)
        saveCurrentProgress(force: false)
        updateAutoAdvance(page: page, settings: store.settings)
    }

    private func scan(page: WebPage, item: LinkItem, currentURL: URL) async {
        let store = NovelStore.shared
        // Only inspect the page already being displayed; never crawl ahead.
        if let result = try? await page.webView.evaluateJavaScript(NovelLinkDetector.extractScript),
           let json = result as? String {
            links = NovelLinkDetector.classify(json: json, currentURL: currentURL, store: store)
        } else {
            links = NovelLinkSet(previous: nil, next: nil, tableOfContents: nil)
        }
        scannedURL = currentURL
        isDetermined = true
        store.updateHasNext(itemID: item.id, url: currentURL, hasNext: links.next != nil)
        await applyStyleIfNeeded(page: page, force: true)
        await restoreScrollIfNeeded(page: page, item: item, currentURL: currentURL)
        countdown = nil
        remainingSeconds = nil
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
              let currentURL = page.webView.url,
              ["http", "https"].contains(currentURL.scheme?.lowercased() ?? ""),
              scannedURL == currentURL else { return }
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
            url: currentURL,
            scrollY: metrics.y,
            scrollRatio: metrics.ratio,
            hasNext: isDetermined ? links.next != nil : nil
        )
    }

    private func updateAutoAdvance(page: WebPage, settings: NovelSettings) {
        guard settings.autoMode != "off", isDetermined, links.next != nil else {
            countdown = nil
            remainingSeconds = nil
            return
        }
        if isPaused {
            if let countdown {
                remainingSeconds = max(0, Int(ceil(countdown)))
            }
            return
        }
        let metrics = scrollMetrics(page: page)
        if settings.autoMode == "page" {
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
    let autoMode: String
    let autoSeconds: Int

    var body: some View {
        HStack(spacing: 6) {
            barButton(title: "前へ", systemImage: "chevron.left", enabled: controller.links.previous != nil) {
                controller.goPrevious()
            }
            barButton(title: "目次", systemImage: "list.bullet", enabled: controller.links.tableOfContents != nil) {
                controller.goTableOfContents()
            }
            barButton(
                title: controller.isPaused ? "再開" : "一時停止",
                systemImage: controller.isPaused ? "play.fill" : "pause.fill",
                enabled: autoMode != "off"
            ) {
                controller.togglePause()
            }
            Text(remainingText)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .frame(minWidth: 44)
                .accessibilityLabel("残り秒数 \(remainingText)")
            barButton(title: "次へ", systemImage: "chevron.right", enabled: controller.links.next != nil) {
                controller.goNext()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .overlay(alignment: .bottom) { Divider() }
    }

    private var remainingText: String {
        if autoMode == "off" { return "—" }
        if let remaining = controller.remainingSeconds { return "\(remaining)秒" }
        return "\(autoSeconds)秒"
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
                Picker("自動送り", selection: binding(\.autoMode)) {
                    Text("オフ").tag("off")
                    Text("自動ページ送り").tag("page")
                    Text("時間送り").tag("time")
                }
                .tint(.primary)
                if store.settings.autoMode != "off" {
                    HStack {
                        Text("秒数")
                        Spacer()
                        TextField("秒数", value: binding(\.autoSeconds), format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 70)
                        Text("秒")
                        Stepper("", value: binding(\.autoSeconds), in: 1...999)
                            .labelsHidden()
                    }
                }
                Picker("文字サイズ", selection: binding(\.fontScale)) {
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
            Text("登録ドメインのサイトを開くと、前へ・目次・次へのバーと続き位置が使えます。次ページの判定はサイトによって当たらないことがあります。文字サイズと背景色を変えると、ページの配置が崩れることがあります。")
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
