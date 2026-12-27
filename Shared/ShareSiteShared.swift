#if os(iOS)
import Foundation

/// One site handed over from the share extension. The extension
/// cannot see the app's own storage, so it appends entries to this
/// inbox in the App Group and the app imports them on launch /
/// foreground. Saving is the source of truth; no live signal is
/// needed for the import to happen.
struct ShareSiteInboxEntry: Codable, Equatable, Identifiable {
    var id: UUID
    var title: String
    var urlString: String
    var tags: [String]
    var createdAt: Date
}

/// What the app publishes for the share extension: the URLs already
/// registered (for the duplicate check), the tag names (for the
/// confirmation screen) and whether the confirmation screen is on.
struct ShareSiteCatalog: Codable, Equatable {
    var urls: [String]
    var tags: [String]
    var confirmation: Bool
    var updatedAt: Date
    /// Face ID lock on/off. Optional so catalogs published by older
    /// versions still decode; absent means the lock is off.
    var lockEnabled: Bool? = nil
}

enum ShareSiteStore {
    private static let inboxKey = "shareSite.inbox.v1"
    private static let catalogKey = "shareSite.catalog.v1"

    static var defaults: UserDefaults? {
        AppGroupResolver.defaults(
            fallbackID: AppGroupResolver.phoneFallbackID)
    }

    static var isAvailable: Bool { defaults != nil }

    /// Minimal duplicate comparison: surrounding whitespace and a
    /// trailing slash do not make a different site. Nothing else is
    /// normalized, matching the app's own add/import handling.
    static func normalizedURLString(_ value: String) -> String {
        var result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while result.hasSuffix("/") && !result.hasSuffix("://") {
            result.removeLast()
        }
        return result
    }

    static func isSupportedScheme(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    // MARK: Inbox (extension writes, app imports)

    static func loadInbox() -> [ShareSiteInboxEntry] {
        StoredJSON.load(
            [ShareSiteInboxEntry].self, key: inboxKey,
            defaults: defaults) ?? []
    }

    @discardableResult
    static func appendToInbox(_ entry: ShareSiteInboxEntry) -> Bool {
        guard let defaults else { return false }
        var entries = loadInbox()
        entries.append(entry)
        return StoredJSON.save(entries, key: inboxKey, defaults: defaults)
    }

    static func removeFromInbox(ids: Set<UUID>) {
        guard let defaults, !ids.isEmpty else { return }
        let remaining = loadInbox().filter { !ids.contains($0.id) }
        if remaining.isEmpty {
            defaults.removeObject(forKey: inboxKey)
        } else {
            StoredJSON.save(remaining, key: inboxKey, defaults: defaults)
        }
    }

    // MARK: Catalog (app publishes, extension reads)

    static func loadCatalog() -> ShareSiteCatalog? {
        StoredJSON.load(
            ShareSiteCatalog.self, key: catalogKey, defaults: defaults)
    }

    static func saveCatalog(_ catalog: ShareSiteCatalog) {
        StoredJSON.save(catalog, key: catalogKey, defaults: defaults)
    }
}
#endif
