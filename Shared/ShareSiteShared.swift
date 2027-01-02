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
/// registered (for the duplicate check), the normal tag names (for
/// the confirmation screen), whether the confirmation screen is
/// on, the novel domains and the site / novel default tags
/// (追加時の既定タグ).
struct ShareSiteCatalog: Codable, Equatable {
    var urls: [String]
    var tags: [String]
    var confirmation: Bool
    var updatedAt: Date
    /// Face ID lock on/off. Optional so catalogs published by older
    /// versions still decode; absent means the lock is off.
    var lockEnabled: Bool? = nil
    /// Novel domains for the default-tag judgement.
    /// Optional so catalogs published by older
    /// versions still decode; absent means the
    /// catalog predates default tags, and the
    /// extension adds tagless, as before, until the
    /// app opens and republishes.
    var novelDomains: [String]? = nil
    /// The site / novel default-tag definitions:
    /// `Defined` false is unset (the old initial
    /// value), true with an empty list is the
    /// 「タグなし」 definition. Absent with the
    /// domains above.
    var siteDefaultTagsDefined: Bool? = nil
    var siteDefaultTags: [String]? = nil
    var novelDefaultTagsDefined: Bool? = nil
    var novelDefaultTags: [String]? = nil

    /// The tags a shared site starts with, through
    /// the one `DefaultTags` decision. An older
    /// catalog (no domains recorded) keeps the old
    /// tagless start.
    func initialTags(urlString: String) -> [String] {
        guard let novelDomains else { return [] }
        let kind = DefaultTags.siteKind(
            urlStrings: [urlString],
            domains: novelDomains)
        let defined: [String]?
        switch kind {
        case .novel:
            defined = novelDefaultTagsDefined == true
                ? (novelDefaultTags ?? []) : nil
        case .site, .task:
            defined = siteDefaultTagsDefined == true
                ? (siteDefaultTags ?? []) : nil
        }
        return DefaultTags.initialTags(
            defined: defined, kind: kind,
            available: tags)
    }
}

/// The one URL identity used everywhere a page or a
/// registration is matched: saved pages, same-URL
/// registrations, the share-sheet duplicate check and
/// backup/restore matching. It lives in the shared code so
/// the share extension judges exactly like the app. Only
/// the safe equivalences are folded: scheme and host case,
/// a default port, and the fragment (a fragment difference
/// is the same page). The query is never touched, so a
/// query difference is a different page, and a trailing
/// slash stays different too.
enum SharedURLNormalization {
    static func key(for url: URL) -> String {
        guard var components = URLComponents(
            url: url, resolvingAgainstBaseURL: false)
        else { return url.absoluteString }
        components.fragment = nil
        if let scheme = components.scheme {
            components.scheme = scheme.lowercased()
        }
        if let host = components.host {
            components.host = host.lowercased()
        }
        if let port = components.port,
           (components.scheme == "https" && port == 443)
            || (components.scheme == "http" && port == 80) {
            components.port = nil
        }
        return components.string ?? url.absoluteString
    }

    /// String form of `key(for:)`: surrounding whitespace
    /// is trimmed first; text that is not a URL keeps its
    /// trimmed form so it only ever matches itself.
    static func key(forString value: String) -> String {
        let trimmed = value.trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            return trimmed
        }
        return key(for: url)
    }
}

enum ShareSiteStore {
    private static let inboxKey = "shareSite.inbox.v1"
    private static let catalogKey = "shareSite.catalog.v1"

    static var defaults: UserDefaults? {
        AppGroupResolver.defaults(
            fallbackID: AppGroupResolver.phoneFallbackID)
    }

    static var isAvailable: Bool { defaults != nil }

    /// Duplicate comparison for the share sheet: the same
    /// normalisation the app uses for a registration's
    /// base page URL and contents URL
    /// (`SharedURLNormalization`), so the extension and
    /// the app never disagree about whether a shared URL
    /// is already registered.
    static func normalizedURLString(_ value: String) -> String {
        SharedURLNormalization.key(forString: value)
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
