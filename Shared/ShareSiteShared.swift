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
    private static let fallbackGroupID = "group.com.ya-builds.mainichi-chotto.widget"

    /// Same resolution as PhoneWidgetAppGroup: SideStore/AltStore
    /// rewrites ALTAppGroups to the signing team's actual group.
    private static var groupID: String {
        if let groups = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String],
           let first = groups.first(where: { !$0.isEmpty }) {
            return first
        }
        return fallbackGroupID
    }

    static var defaults: UserDefaults? {
        guard FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: groupID) != nil else {
            return nil
        }
        return UserDefaults(suiteName: groupID)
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
        guard let data = defaults?.data(forKey: inboxKey),
              let decoded = try? JSONDecoder().decode([ShareSiteInboxEntry].self, from: data) else {
            return []
        }
        return decoded
    }

    @discardableResult
    static func appendToInbox(_ entry: ShareSiteInboxEntry) -> Bool {
        guard let defaults else { return false }
        var entries = loadInbox()
        entries.append(entry)
        guard let data = try? JSONEncoder().encode(entries) else { return false }
        defaults.set(data, forKey: inboxKey)
        return true
    }

    static func removeFromInbox(ids: Set<UUID>) {
        guard let defaults, !ids.isEmpty else { return }
        let remaining = loadInbox().filter { !ids.contains($0.id) }
        if remaining.isEmpty {
            defaults.removeObject(forKey: inboxKey)
        } else if let data = try? JSONEncoder().encode(remaining) {
            defaults.set(data, forKey: inboxKey)
        }
    }

    // MARK: Catalog (app publishes, extension reads)

    static func loadCatalog() -> ShareSiteCatalog? {
        guard let data = defaults?.data(forKey: catalogKey) else { return nil }
        return try? JSONDecoder().decode(ShareSiteCatalog.self, from: data)
    }

    static func saveCatalog(_ catalog: ShareSiteCatalog) {
        guard let defaults, let data = try? JSONEncoder().encode(catalog) else { return }
        defaults.set(data, forKey: catalogKey)
    }
}
#endif
