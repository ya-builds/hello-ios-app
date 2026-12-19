import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WebKit

struct LinkItem: Identifiable, Codable, Equatable {
    var id: UUID
    var title: String
    var urlString: String
    var isPinned: Bool
    var lastOpenedAt: Date?

    init(id: UUID = UUID(), title: String, urlString: String, isPinned: Bool = false, lastOpenedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.urlString = urlString
        self.isPinned = isPinned
        self.lastOpenedAt = lastOpenedAt
    }

    var url: URL? { URL(string: urlString) }
    var host: String { url?.host ?? urlString }
    var initials: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("IPA") { return "PM" }
        return String(trimmed.prefix(1)).isEmpty ? "?" : String(trimmed.prefix(1))
    }
}

@MainActor
final class LinkStore: ObservableObject {
    @Published var items: [LinkItem] = [] {
        didSet { save() }
    }

    private let itemsKey = "pocketLink.items.v1"
    private let seededKey = "pocketLink.seeded.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: itemsKey),
           let decoded = try? JSONDecoder().decode([LinkItem].self, from: data) {
            items = decoded
        } else if !UserDefaults.standard.bool(forKey: seededKey) {
            items = Self.defaults
            UserDefaults.standard.set(true, forKey: seededKey)
            save()
        }
    }

    static let defaults: [LinkItem] = [
        LinkItem(title: "IPA過去問 PM・DB", urlString: "https://muse.ai/s/ipaguo-qu-wen-db-pm-xnxv6xtb0yvxr63/IMl9ld2DcmHlQfmlK5xYA7dqdYmCarNwMjqCyEopaCM"),
        LinkItem(title: "共通テスト朝トレ 10教科", urlString: "https://muse.ai/s/gong-tong-tesutoqing-bao-1ri-1wen-yt6xt9u7qxm84/xx_RfN9mDUz5Tseu47GXBUSI656j7QFwxxDGweEjQ9g"),
        LinkItem(title: "暗記カード", urlString: "https://muse.ai/s/an-ji-kado-pxh6xtysxuxnxxxxxv/zidCAMMK_hL-7ByG6H20G56vYpqBgBUPZR-CtSzIGmA"),
        LinkItem(title: "英作文練習", urlString: "https://muse.ai/s/ying-zuo-wen-lian-xi-xzb6xtxat6velxr/Kb33hESXUIzt_TZvnzYhaRBVsovs8B9ch2XfN-XX9AU")
    ]

    var sortedItems: [LinkItem] {
        items.enumerated().sorted { lhs, rhs in
            if lhs.element.isPinned != rhs.element.isPinned {
                return lhs.element.isPinned && !rhs.element.isPinned
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    func upsert(_ item: LinkItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        } else {
            items.append(item)
        }
    }

    func delete(_ item: LinkItem) {
        items.removeAll { $0.id == item.id }
    }

    func togglePin(_ item: LinkItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].isPinned.toggle()
    }

    func markOpened(_ item: LinkItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].lastOpenedAt = Date()
    }

    func move(_ item: LinkItem, by offset: Int) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let destination = index + offset
        guard items.indices.contains(destination) else { return }
        items.swapAt(index, destination)
    }

    func move(fromOffsets: IndexSet, toOffset: Int) {
        items.move(fromOffsets: fromOffsets, toOffset: toOffset)
    }

    func exportJSON() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(items),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }

    func importJSON(_ data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode([LinkItem].self, from: data)
        items = decoded
        UserDefaults.standard.set(true, forKey: seededKey)
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: itemsKey)
    }
}

enum DisplayMode: String, CaseIterable {
    case list
    case card

    var label: String { self == .list ? "一覧" : "カード" }
    var icon: String { self == .list ? "list.bullet" : "square.grid.2x2" }
}

struct ContentView: View {
    @StateObject private var store = LinkStore()
    @AppStorage("pocketLink.displayMode") private var displayModeRaw = DisplayMode.list.rawValue
    @State private var searchText = ""
    @State private var editingItem: LinkItem?
    @State private var showingAdd = false
    @State private var browsingItem: LinkItem?
    @State private var showingImporter = false
    @State private var message: String?

    private var displayMode: DisplayMode {
        DisplayMode(rawValue: displayModeRaw) ?? .list
    }

    private var visibleItems: [LinkItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.sortedItems }
        return store.sortedItems.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.urlString.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if visibleItems.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "リンクがありません" : "見つかりません",
                        systemImage: "link",
                        description: Text(searchText.isEmpty ? "右上の＋から追加できます。" : "検索語を変えてみてください。")
                    )
                } else if displayMode == .list {
                    listView
                } else {
                    cardView
                }
            }
            .navigationTitle("ポケットリンク")
            .searchable(text: $searchText, prompt: "検索")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        displayModeRaw = (displayMode == .list ? DisplayMode.card : DisplayMode.list).rawValue
                    } label: {
                        Image(systemName: displayMode == .list ? DisplayMode.card.icon : DisplayMode.list.icon)
                    }
                    .accessibilityLabel(displayMode == .list ? "カード表示" : "一覧表示")

                    Menu {
                        ShareLink(item: store.exportJSON()) {
                            Label("リンク一覧を書き出す", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            showingImporter = true
                        } label: {
                            Label("リンク一覧を読み込む", systemImage: "square.and.arrow.down")
                        }
                        Button {
                            clearWebCache()
                        } label: {
                            Label("Webキャッシュを掃除", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }

                    Button {
                        showingAdd = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("リンクを追加")
                }
            }
        }
        .sheet(isPresented: $showingAdd) {
            LinkEditView(item: nil) { store.upsert($0) }
        }
        .sheet(item: $editingItem) { item in
            LinkEditView(item: item) { store.upsert($0) }
        }
        .fullScreenCover(item: $browsingItem) { item in
            BrowserView(item: item)
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.json]) { result in
            importFile(result)
        }
        .alert("ポケットリンク", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button("OK", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private var listView: some View {
        List {
            ForEach(visibleItems) { item in
                Button {
                    open(item)
                } label: {
                    LinkRow(item: item)
                }
                .buttonStyle(.plain)
                .contextMenu { itemMenu(item) }
            }
            .onMove { offsets, destination in
                guard searchText.isEmpty else { return }
                // Pinned items are displayed first, so direct moving is only
                // unambiguous when nothing is pinned.
                guard !store.items.contains(where: \.isPinned) else {
                    message = "固定中のリンクがあるため、長押しメニューの「上へ」「下へ」で並び替えてください。"
                    return
                }
                store.move(fromOffsets: offsets, toOffset: destination)
            }
            .onDelete { offsets in
                offsets.map { visibleItems[$0] }.forEach(store.delete)
            }
        }
        .listStyle(.insetGrouped)
    }

    private var cardView: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(visibleItems) { item in
                    Button {
                        open(item)
                    } label: {
                        LinkCard(item: item)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { itemMenu(item) }
                }
            }
            .padding()
        }
    }

    @ViewBuilder
    private func itemMenu(_ item: LinkItem) -> some View {
        Button {
            store.togglePin(item)
        } label: {
            Label(item.isPinned ? "固定を外す" : "上に固定", systemImage: item.isPinned ? "pin.slash" : "pin")
        }
        Button {
            editingItem = item
        } label: {
            Label("編集", systemImage: "pencil")
        }
        Button {
            store.move(item, by: -1)
        } label: {
            Label("上へ", systemImage: "arrow.up")
        }
        Button {
            store.move(item, by: 1)
        } label: {
            Label("下へ", systemImage: "arrow.down")
        }
        if let url = item.url {
            ShareLink(item: url) {
                Label("共有", systemImage: "square.and.arrow.up")
            }
            Button {
                UIPasteboard.general.url = url
            } label: {
                Label("リンクをコピー", systemImage: "doc.on.doc")
            }
            Button {
                UIApplication.shared.open(url)
            } label: {
                Label("Safariで開く", systemImage: "safari")
            }
        }
        Button(role: .destructive) {
            store.delete(item)
        } label: {
            Label("削除", systemImage: "trash")
        }
    }

    private func open(_ item: LinkItem) {
        store.markOpened(item)
        browsingItem = item
    }

    private func clearWebCache() {
        let types: Set<String> = [
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeFetchCache,
            WKWebsiteDataTypeOfflineWebApplicationCache
        ]
        WKWebsiteDataStore.default().removeData(
            ofTypes: types,
            modifiedSince: .distantPast
        ) {
            Task { @MainActor in
                message = "Webキャッシュを掃除しました。各サイトの記録は消していません。"
            }
        }
    }

    private func importFile(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            try store.importJSON(data)
            message = "リンク一覧を読み込みました。"
        } catch {
            message = "読み込めませんでした。書き出したJSONファイルを選んでください。"
        }
    }
}

struct LinkRow: View {
    let item: LinkItem

    var body: some View {
        HStack(spacing: 12) {
            LinkIcon(item: item, size: 42)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(item.title)
                        .font(.body.weight(.semibold))
                        .lineLimit(2)
                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(lastOpenedText(item.lastOpenedAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 3)
    }
}

struct LinkCard: View {
    let item: LinkItem

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                LinkIcon(item: item, size: 44)
                Spacer()
                if item.isPinned {
                    Image(systemName: "pin.fill")
                        .foregroundStyle(.secondary)
                }
            }
            Text(item.title)
                .font(.headline)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
            Spacer(minLength: 0)
            Text(lastOpenedText(item.lastOpenedAt))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .leading)
        .padding(14)
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 18))
    }
}

struct LinkIcon: View {
    let item: LinkItem
    let size: CGFloat

    var body: some View {
        Text(item.initials)
            .font(.system(size: size * 0.38, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color, in: RoundedRectangle(cornerRadius: size * 0.28))
    }

    private var color: Color {
        let palette: [Color] = [.indigo, .teal, .orange, .pink, .green, .purple, .blue, .brown]
        let value = item.title.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[value % palette.count]
    }
}

func lastOpenedText(_ date: Date?) -> String {
    guard let date else { return "まだ開いていません" }
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return "今日開いた" }
    if calendar.isDateInYesterday(date) { return "昨日開いた" }
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: Date())).day ?? 0
    if days > 0 && days < 30 { return "\(days)日前に開いた" }
    return date.formatted(date: .abbreviated, time: .omitted) + "に開いた"
}

struct LinkEditView: View {
    @Environment(\.dismiss) private var dismiss
    let original: LinkItem?
    let onSave: (LinkItem) -> Void

    @State private var title: String
    @State private var urlString: String
    @State private var isPinned: Bool
    @State private var isFetchingTitle = false
    @State private var errorMessage: String?

    init(item: LinkItem?, onSave: @escaping (LinkItem) -> Void) {
        original = item
        self.onSave = onSave
        _title = State(initialValue: item?.title ?? "")
        _urlString = State(initialValue: item?.urlString ?? "")
        _isPinned = State(initialValue: item?.isPinned ?? false)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("リンク") {
                    TextField("名前", text: $title)
                    TextField("URL", text: $urlString)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    HStack {
                        Button("コピーしたURLを貼る") {
                            if let copied = UIPasteboard.general.string {
                                urlString = copied.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        }
                        Spacer()
                        Button(isFetchingTitle ? "取得中…" : "名前を取得") {
                            Task { await fetchTitle() }
                        }
                        .disabled(isFetchingTitle || normalizedURL == nil)
                    }
                }
                Section {
                    Toggle("上に固定", isOn: $isPinned)
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(original == nil ? "リンクを追加" : "リンクを編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(normalizedURL == nil)
                }
            }
        }
    }

    private var normalizedURL: URL? {
        var text = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") {
            text = "https://" + text
        }
        guard let url = URL(string: text),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil else { return nil }
        return url
    }

    private func save() {
        guard let url = normalizedURL else {
            errorMessage = "URLを確認してください。"
            return
        }
        let finalTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave(LinkItem(
            id: original?.id ?? UUID(),
            title: finalTitle.isEmpty ? (url.host ?? "リンク") : finalTitle,
            urlString: url.absoluteString,
            isPinned: isPinned,
            lastOpenedAt: original?.lastOpenedAt
        ))
        dismiss()
    }

    private func fetchTitle() async {
        guard let url = normalizedURL else { return }
        isFetchingTitle = true
        defer { isFetchingTitle = false }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 10
            let (data, _) = try await URLSession.shared.data(for: request)
            let html = String(decoding: data.prefix(200_000), as: UTF8.self)
            if let fetched = Self.extractTitle(from: html), !fetched.isEmpty {
                title = fetched
                errorMessage = nil
            } else {
                errorMessage = "名前を取得できませんでした。手で入力してください。"
            }
        } catch {
            errorMessage = "名前を取得できませんでした。手で入力してください。"
        }
    }

    private static func extractTitle(from html: String) -> String? {
        guard let regex = try? NSRegularExpression(
            pattern: "<title[^>]*>(.*?)</title>",
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else { return nil }
        let range = NSRange(html.startIndex..., in: html)
        guard let match = regex.firstMatch(in: html, range: range),
              match.numberOfRanges > 1,
              let titleRange = Range(match.range(at: 1), in: html) else { return nil }
        return String(html[titleRange])
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct BrowserView: View {
    @Environment(\.dismiss) private var dismiss
    let item: LinkItem
    @State private var reloadToken = UUID()
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                if let url = item.url {
                    WebView(url: url, reloadToken: reloadToken, isLoading: $isLoading)
                } else {
                    ContentUnavailableView("URLを開けません", systemImage: "link.badge.plus")
                }
                if isLoading {
                    ProgressView()
                        .padding(.top, 8)
                }
            }
            .navigationTitle(item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Label("ポケットリンク", systemImage: "chevron.left")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        reloadToken = UUID()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("再読み込み")

                    if let url = item.url {
                        Menu {
                            ShareLink(item: url) {
                                Label("共有", systemImage: "square.and.arrow.up")
                            }
                            Button {
                                UIPasteboard.general.url = url
                            } label: {
                                Label("リンクをコピー", systemImage: "doc.on.doc")
                            }
                            Button {
                                UIApplication.shared.open(url)
                            } label: {
                                Label("Safariで開く", systemImage: "safari")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }
        }
    }
}

struct WebView: UIViewRepresentable {
    let url: URL
    let reloadToken: UUID
    @Binding var isLoading: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(isLoading: $isLoading)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.loadedURL = url
        context.coordinator.reloadToken = reloadToken
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if context.coordinator.reloadToken != reloadToken {
            context.coordinator.reloadToken = reloadToken
            webView.reload()
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        @Binding var isLoading: Bool
        var loadedURL: URL?
        var reloadToken: UUID?

        init(isLoading: Binding<Bool>) {
            _isLoading = isLoading
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }
    }
}
