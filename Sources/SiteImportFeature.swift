import Foundation

// MARK: - Site entries of the generic import file
//
// The `sites` side of the one import file
// (TaskImportFeature): ordinary sites and novel
// sites in the same file as tasks and templates.
//
// {
//   "format": "mainichi-chotto-task-import",
//   "version": 1,
//   "sites": [ {
//     "title": "…", "url": "https://…",
//     "tags": ["…"], "memo": "…",
//     "contentsURL": "https://…",
//     "readingURL": "https://…", "readingEpisode": 37,
//     "totalEpisodes": 60, "updateExcluded": false
//   } ]
// }
//
// `url` is the registered (base page) URL. Whether
// the site is a novel is decided by the novel domain
// settings, exactly as for a hand registration; a
// reading position is recorded either way, so adding
// the domain later finds the position already there.
// `readingEpisode` alone (no `readingURL`) is also
// accepted: the episode is known but its page URL
// is not, so the position is recorded as
// URL-undetermined and the update check walks from
// a known page to decide it. The same holds when
// `readingURL` is the base page URL while the
// episode differs from the base page's episode.
// Unknown fields are ignored. The app only carries
// the import processing; the data itself always
// comes from a file the user picks.

struct SiteImportEntry: Decodable {
    var title: String?
    /// Alias of `title`, matching the task entries'
    /// `name`. `title` wins when both are written.
    var name: String?
    var url: String?
    var tags: [String]?
    /// Single-tag alias of `tags`, matching the task
    /// entries' `tag`.
    var tag: String?
    var memo: String?
    var contentsURL: String?
    var contentsURLs: [String]?
    /// The page being read and its episode number.
    /// Both together record a reading position (and
    /// its anchor). The episode alone records the
    /// position with its URL undetermined; the URL
    /// alone is a problem entry.
    var readingURL: String?
    var readingEpisode: Int?
    var totalEpisodes: Int?
    var updateExcluded: Bool?
}

/// One checked site ready for the import preview.
struct SiteImportItem: Identifiable {
    let id = UUID()
    /// The registration to add, for a new site. For
    /// a site that already exists this is only the
    /// imported shape; the existing registration is
    /// never replaced.
    var linkItem: LinkItem
    /// The page being read, or the base page URL
    /// as a placeholder when `readingURLUndetermined`
    /// is true.
    var readingURL: URL?
    var readingEpisode: Int?
    /// The episode is known but its page URL is
    /// not (episode-only import, or the base page
    /// URL written for a later episode).
    var readingURLUndetermined: Bool = false
    var totalEpisodes: Int?
    /// Host of the registered URL, for the preview's
    /// novel-domain judgement and grouping.
    var host: String
    /// Set by the preview annotation: what adding
    /// this entry would do.
    var action: Action = .add
    /// Why the entry starts turned off, when it
    /// does (already read further, duplicate in the
    /// file, …). Turning it back on applies it
    /// anyway, as with a duplicate task entry.
    var offReason: String? = nil
    /// Notes shown under the entry (ordinary-site
    /// judgement, a tag that will not be applied…).
    var notes: [String] = []

    enum Action: Equatable {
        /// Register as a new site.
        case add
        /// The URL is already registered; only move
        /// its reading position forward to the
        /// imported one. Carries the existing
        /// registration's ID.
        case advanceExisting(UUID)
        /// Already registered and not behind the
        /// imported position (or the positions
        /// cannot be compared): adding does nothing
        /// unless the user turns it on, which then
        /// moves the position to the imported one.
        case existingNotBehind(UUID)
    }

    var title: String { linkItem.title }

    var detail: String {
        var parts = [host]
        if let readingEpisode {
            if let totalEpisodes {
                parts.append(
                    "\(readingEpisode)/\(totalEpisodes)話")
            } else {
                parts.append("\(readingEpisode)話まで")
            }
        }
        if linkItem.isUpdateExcluded == true {
            parts.append("更新対象外")
        }
        return parts.joined(separator: "・")
    }
}

enum SiteImportParser {
    enum ConvertResult {
        case success(SiteImportItem)
        case failure(String)
    }

    /// A fetchable http(s) URL, or nil. The one URL
    /// judgement for import entries.
    static func webURL(_ text: String?) -> URL? {
        let trimmed = (text ?? "")
            .trimmingCharacters(
                in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              url.scheme == "http"
                || url.scheme == "https",
              url.host != nil else { return nil }
        return url
    }

    static func convert(
        _ entry: SiteImportEntry
    ) -> ConvertResult {
        guard let url = webURL(entry.url) else {
            return .failure(
                "URLがありません。http(s)://で始まるURLを書いてください。")
        }
        let title = (entry.title ?? entry.name ?? "")
            .trimmingCharacters(
                in: .whitespacesAndNewlines)
        var tags: [String] = []
        for tag in (entry.tags ?? [])
            + [entry.tag].compactMap({ $0 }) {
            let value = tag.trimmingCharacters(
                in: .whitespacesAndNewlines)
            if !value.isEmpty, value != "すべて",
               value != "なし", !tags.contains(value) {
                tags.append(value)
            }
        }
        var contents: [String] = []
        for text in [entry.contentsURL]
            .compactMap({ $0 })
            + (entry.contentsURLs ?? []) {
            guard let contentsURL = webURL(text) else {
                return .failure(
                    "目次URL「\(text)」がURLの形になっていません。")
            }
            if !contents.contains(where: {
                SharedURLNormalization.key(forString: $0)
                    == SharedURLNormalization.key(for: contentsURL)
            }) {
                contents.append(
                    contentsURL.absoluteString)
            }
        }
        var readingURL: URL?
        var readingURLUndetermined = false
        var notes: [String] = []
        if entry.readingURL != nil
            || entry.readingEpisode != nil {
            guard let episode = entry.readingEpisode,
                  episode >= 1 else {
                return .failure(
                    "続き位置は readingEpisode（1以上）を書いてください。readingURL は書かなくてもかまいません。")
            }
            if entry.readingURL == nil {
                // Episode alone: the position is
                // recorded with its URL undetermined,
                // the base page URL standing by as
                // the known page to walk from.
                readingURL = url
                readingURLUndetermined = true
            } else if let parsed =
                webURL(entry.readingURL) {
                readingURL = parsed
                // The base page URL written for a
                // different episode names no page:
                // one URL cannot be two episodes.
                // An imported registration's base
                // page is episode 1 (the import
                // format carries no base episode).
                if episode != 1,
                   SharedURLNormalization.key(
                       for: parsed)
                       == SharedURLNormalization.key(
                           for: url) {
                    readingURLUndetermined = true
                }
            } else {
                return .failure(
                    "続き位置の readingURL がURLの形になっていません。")
            }
            if readingURLUndetermined {
                notes.append(
                    "続き位置のURLは未確定です。わかっているページから辿って取得します。")
            }
        }
        var total = entry.totalEpisodes
        if let value = total, value < 1 {
            return .failure(
                "総話数は1以上にしてください。")
        }
        if let episode = entry.readingEpisode,
           let value = total, value < episode {
            // The position itself proves the work
            // reaches that far.
            total = episode
        }
        // A total with no reading position means
        // not started yet: the position is the base
        // page at episode 1, which is also where
        // the remembered total lives. Without this
        // the total would show in the preview and
        // then be lost.
        var readingEpisode = entry.readingEpisode
        if readingURL == nil, total != nil {
            readingURL = url
            readingEpisode = 1
        }
        let linkItem = LinkItem(
            title: title.isEmpty
                ? (url.host ?? url.absoluteString)
                : title,
            urlString: url.absoluteString,
            category: tags.first,
            tags: tags,
            memo: entry.memo,
            createdAt: Date(),
            isOptional: LinkItem.newSiteIsOptional,
            isUpdateExcluded: entry.updateExcluded,
            contentsURLStrings: contents.isEmpty
                ? nil : contents)
        return .success(SiteImportItem(
            linkItem: linkItem,
            readingURL: readingURL,
            readingEpisode: readingEpisode,
            readingURLUndetermined:
                readingURLUndetermined,
            totalEpisodes: total,
            host: url.host ?? "",
            notes: notes))
    }
}

