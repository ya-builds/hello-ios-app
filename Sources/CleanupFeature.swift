import Foundation
import SwiftUI
import UIKit
import WebKit

/// One saved page inside an orphaned saved-page group, kept so the
/// cleanup screen can show the page before it is deleted.
struct CleanupSavedPage: Identifiable, Equatable {
    var url: URL
    var archiveURL: URL?
    var savedAt: Date?

    var id: String {
        url.absoluteString + "|" + (archiveURL?.path ?? "")
    }
}

/// One orphaned bundle that the cleanup screen can delete: all
/// saved pages of a site that no longer exists, or a single photo
/// file no record references any more.
struct CleanupItem: Identifiable, Equatable {
    enum Kind: String, CaseIterable, Equatable {
        case savedPages
        case taskPhoto
        case dailyPhoto

        var label: String {
            switch self {
            case .savedPages: return "保存ページ"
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
}

/// Finds stored files whose referencing record is gone, so the
/// user can review and delete them. Nothing here runs on its own:
/// the only automatic path is `runAutomaticAfterBackupIfAllowed()`,
/// which requires its setting and a clean startup check.
enum OrphanCleanup {
    struct Summary: Equatable {
        var count: Int
        var totalBytes: Int64

        var bytes: Int64 { totalBytes }
    }

    private static let cleanupAfterBackupKey =
        "pocketLink.autoBackup.cleanupAfterBackup"

    /// Lists orphaned saved pages and photos.
    ///
    /// A kind is listed only when its referencing data could be
    /// read. If the sites, tasks, or records are missing or
    /// unreadable, their files might still be referenced by data
    /// a restore would bring back, so that kind is skipped rather
    /// than risk deleting live files. A unit that was read and is
    /// simply empty references nothing, so its files are orphans.
    static func scan() -> [CleanupItem] {
        var items: [CleanupItem] = []
        if let siteIDs = referencedSiteIDs() {
            items += orphanedSavedPages(referencedSiteIDs: siteIDs)
        }
        if let photoNames = referencedTaskPhotoNames() {
            items += orphanedPhotos(
                kind: .taskPhoto,
                directoryName: "TaskPhotos",
                referencedNames: photoNames)
        }
        if let photoNames = referencedDailyPhotoNames() {
            items += orphanedPhotos(
                kind: .dailyPhoto,
                directoryName: "DailyNotePhotos",
                referencedNames: photoNames)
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

    /// Count and size for the settings row.
    static func summary() -> Summary {
        let items = scan()
        return Summary(
            count: items.count,
            totalBytes: items.reduce(0) { $0 + $1.bytes })
    }

    /// Deletes the given items, returning how many were removed
    /// and their total size. An item counts only when everything
    /// it owns is gone.
    @discardableResult
    static func delete(items: [CleanupItem]) -> Summary {
        var deletedCount = 0
        var deletedBytes: Int64 = 0
        for item in items {
            let targets = item.deletionURLs.isEmpty
                ? [item.dirURL, item.fileURL].compactMap { $0 }
                : item.deletionURLs
            var removedAll = !targets.isEmpty
            for target in targets {
                guard FileManager.default.fileExists(
                    atPath: target.path) else { continue }
                do {
                    try FileManager.default.removeItem(at: target)
                } catch {
                    removedAll = false
                }
            }
            if removedAll {
                deletedCount += 1
                deletedBytes += item.bytes
            }
        }
        return Summary(count: deletedCount, totalBytes: deletedBytes)
    }

    /// Automatic cleanup after a successful backup. Runs only
    /// when the setting is on and the startup check found no
    /// contradiction, and reports what it removed.
    @discardableResult
    static func runAutomaticAfterBackupIfAllowed() -> Summary {
        guard UserDefaults.standard.bool(forKey: cleanupAfterBackupKey),
              !StartupGuard.evaluate().isContradiction
        else { return Summary(count: 0, totalBytes: 0) }
        return delete(items: scan())
    }

    // MARK: - References

    /// Current site IDs, or nil when the site data is missing or
    /// unreadable (in which case saved pages are not listed).
    private static func referencedSiteIDs() -> Set<UUID>? {
        guard let data = UserDefaults.standard.data(
                forKey: StartupGuard.Unit.sites.defaultsKey),
              let items = try? JSONDecoder().decode(
                [LinkItem].self, from: data)
        else { return nil }
        return Set(items.map(\.id))
    }

    private static func referencedTaskPhotoNames() -> Set<String>? {
        guard let data = UserDefaults.standard.data(
                forKey: StartupGuard.Unit.tasks.defaultsKey),
              let tasks = try? JSONDecoder().decode(
                StartupGuard.TaskSnapshot.self, from: data)
        else { return nil }
        return Set(
            (tasks.definitions.compactMap(\.photoFileName)
                + tasks.templates.compactMap(\.photoFileName))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty })
    }

    private static func referencedDailyPhotoNames() -> Set<String>? {
        guard let data = UserDefaults.standard.data(
                forKey: StartupGuard.Unit.records.defaultsKey),
              let records = try? JSONDecoder().decode(
                [String: DayRecord].self, from: data)
        else { return nil }
        return Set(
            records.values.compactMap(\.dailyPhotoFileName)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty })
    }

    // MARK: - Saved pages

    private struct PageMetadata: Decodable {
        var url: String
        var savedAt: Date
        var firstSavedAt: Date?
    }

    private static func orphanedSavedPages(
        referencedSiteIDs: Set<UUID>
    ) -> [CleanupItem] {
        guard let directory = applicationSupportDirectory?
            .appendingPathComponent("PageArchives", isDirectory: true),
              let entries = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey])
        else { return [] }

        var items: [CleanupItem] = []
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
                items.append(savedPageGroupItem(
                    siteID: siteID, dirURL: entry))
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
            items.append(legacySavedPageItem(siteID: siteID, files: files))
        }
        return items
    }

    private static func savedPageGroupItem(
        siteID: UUID, dirURL: URL
    ) -> CleanupItem {
        let files = regularFiles(under: dirURL)
        var savedPages: [CleanupSavedPage] = []
        var archiveCount = 0
        var latestDate: Date?
        for file in files {
            switch file.pathExtension.lowercased() {
            case "webarchive":
                archiveCount += 1
            case "json":
                guard let data = try? Data(contentsOf: file),
                      let metadata = try? JSONDecoder().decode(
                        PageMetadata.self, from: data),
                      let pageURL = URL(string: metadata.url)
                else { continue }
                let archiveURL = file.deletingPathExtension()
                    .appendingPathExtension("webarchive")
                savedPages.append(CleanupSavedPage(
                    url: pageURL,
                    archiveURL: FileManager.default.fileExists(
                        atPath: archiveURL.path) ? archiveURL : nil,
                    savedAt: metadata.savedAt))
                latestDate = maxDate(latestDate, metadata.savedAt)
            default:
                continue
            }
        }
        savedPages.sort { $0.url.absoluteString < $1.url.absoluteString }
        let pageCount = max(archiveCount, savedPages.count)
        let bytes = files.reduce(Int64(0)) { $0 + fileSize($1) }
        let date = latestDate ?? files.compactMap(modificationDate).max()
        return CleanupItem(
            id: "savedPages-dir-\(siteID.uuidString)",
            kind: .savedPages,
            title: savedPages.first?.url.host ?? "保存ページ",
            detail: savedPageDetail(
                pageCount: pageCount, firstURL: savedPages.first?.url),
            bytes: bytes,
            date: date,
            urls: savedPages.map(\.url),
            fileURL: savedPages.compactMap(\.archiveURL).first,
            dirURL: dirURL,
            thumbnailFileURL: nil,
            savedPages: savedPages,
            pageCount: pageCount,
            deletionURLs: [dirURL])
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
            guard let data = try? Data(contentsOf: file),
                  let metadata = try? JSONDecoder().decode(
                    PageMetadata.self, from: data),
                  let pageURL = URL(string: metadata.url)
            else { continue }
            savedPages.append(CleanupSavedPage(
                url: pageURL,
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
            bytes: files.reduce(Int64(0)) { $0 + fileSize($1) },
            date: latestDate ?? files.compactMap(modificationDate).max(),
            urls: savedPages.map(\.url),
            fileURL: archiveURL,
            dirURL: nil,
            thumbnailFileURL: nil,
            savedPages: savedPages,
            pageCount: pageCount,
            deletionURLs: files)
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
                bytes: fileSize(entry),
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

    private static func regularFiles(under directory: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey])
        else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?
                .isRegularFile == true {
                files.append(url)
            }
        }
        return files
    }

    private static func fileSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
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

// MARK: - Cleanup screen

/// お掃除確認: review orphaned saved pages and photos one by one
/// before deleting them. Deleting always asks first, and the
/// restore warning is shown whatever kinds are listed.
struct CleanupView: View {
    @State private var items: [CleanupItem] = []
    @State private var selectedIDs: Set<String> = []
    @State private var expandedIDs: Set<String> = []
    @State private var pendingDelete: DeleteScope?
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

    var body: some View {
        List {
            Section {
                Label(
                    "別のバックアップをリストアすれば参照が戻る可能性があります。削除すると、その保存ページや写真は戻せません。",
                    systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }

            if items.isEmpty {
                Section {
                    Text("参照先のない保存ページや写真はありません。")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    HStack {
                        Button("まとめて削除（\(selectedItems.count)件）") {
                            pendingDelete = .selected
                        }
                        .disabled(selectedItems.isEmpty)
                        Spacer()
                        Button("全削除", role: .destructive) {
                            pendingDelete = .all
                        }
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
            }
        }
        .onAppear { reload() }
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
            Text("別のバックアップをリストアすれば参照が戻る可能性があります。削除した保存ページや写真は戻せません。")
        }
        .sheet(item: $preview) { preview in
            previewView(for: preview)
        }
    }

    // MARK: Rows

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

                if item.kind != .savedPages {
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

                if item.kind == .savedPages {
                    Image(systemName: expandedIDs.contains(item.id)
                          ? "chevron.up" : "chevron.down")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if item.kind == .savedPages, expandedIDs.contains(item.id) {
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
        parts.append(byteText(item.bytes))
        if let date = item.date {
            parts.append(dateText(date))
        }
        return parts.joined(separator: "・")
    }

    // MARK: Actions

    private func activate(_ item: CleanupItem) {
        switch item.kind {
        case .savedPages:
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
        OrphanCleanup.delete(items: targets)
        reload()
        // Cleanup targets changed, so reminder conditions are
        // judged again by the foreground refresh.
        NotificationCenter.default.post(
            name: Notification.Name("pocketLink.notificationsChanged"),
            object: nil)
    }

    private func reload() {
        items = OrphanCleanup.scan()
        let currentIDs = Set(items.map(\.id))
        selectedIDs.formIntersection(currentIDs)
        expandedIDs.formIntersection(currentIDs)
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
                ToolbarItem(placement: .topBarTrailing) {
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
