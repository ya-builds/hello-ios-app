import Foundation

/// Saves the latest loaded page per site as a web archive in the app's
/// own storage. WKWebView's automatic HTTP cache is not guaranteed to
/// survive (especially for pages loaded only for checking), so offline
/// display must not rely on it. Only the newest archive per site is
/// kept. The caller saves pages the user opened (including novel
/// episodes) but not bodies fetched only for update checking.
enum PageArchiveStore {
    private struct Metadata: Codable {
        var url: String
        var savedAt: Date
    }

    private static let maxBytes = 20 * 1024 * 1024
    private static let lock = NSLock()

    static var directory: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("PageArchives", isDirectory: true)
    }

    private static func archiveURL(for itemID: UUID) -> URL? {
        directory?.appendingPathComponent("\(itemID.uuidString).webarchive")
    }

    private static func metadataURL(for itemID: UUID) -> URL? {
        directory?.appendingPathComponent("\(itemID.uuidString).json")
    }

    /// Writes the archive atomically, replacing the previous one.
    /// Failures are ignored so display and records are never broken.
    static func save(itemID: UUID, pageURL: URL, data: Data) {
        guard !data.isEmpty, data.count <= maxBytes,
              let directory = Self.directory, let archiveURL = archiveURL(for: itemID),
              let metadataURL = metadataURL(for: itemID) else { return }
        lock.lock()
        defer { lock.unlock() }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: archiveURL, options: .atomic)
            let metadata = Metadata(url: pageURL.absoluteString, savedAt: Date())
            if let encoded = try? JSONEncoder().encode(metadata) {
                try? encoded.write(to: metadataURL, options: .atomic)
            }
        } catch {
            // Keep the previous archive if the write failed midway.
        }
    }

    /// Returns the saved archive when it belongs to the same host as
    /// the page being opened, so a changed registration never shows a
    /// stale page from another site.
    static func load(itemID: UUID, expectedURL: URL) -> (data: Data, pageURL: URL)? {
        guard let archiveURL = archiveURL(for: itemID),
              let metadataURL = metadataURL(for: itemID),
              let metadataData = try? Data(contentsOf: metadataURL),
              let metadata = try? JSONDecoder().decode(Metadata.self, from: metadataData),
              let pageURL = URL(string: metadata.url),
              pageURL.host?.lowercased() == expectedURL.host?.lowercased(),
              let data = try? Data(contentsOf: archiveURL), !data.isEmpty else { return nil }
        return (data, pageURL)
    }

    static func remove(itemID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        if let archiveURL = archiveURL(for: itemID) {
            try? FileManager.default.removeItem(at: archiveURL)
        }
        if let metadataURL = metadataURL(for: itemID) {
            try? FileManager.default.removeItem(at: metadataURL)
        }
    }

    /// Total bytes of saved pages, shown separately from website data.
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
        lock.lock()
        defer { lock.unlock() }
        if let directory = Self.directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    /// Drops archives whose site no longer exists (deleted or replaced
    /// by an import), so storage cannot grow without bound.
    static func prune(validItemIDs: Set<UUID>) {
        guard let directory = Self.directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        lock.lock()
        defer { lock.unlock() }
        for file in files {
            let name = file.deletingPathExtension().lastPathComponent
            if let id = UUID(uuidString: name), !validItemIDs.contains(id) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}

