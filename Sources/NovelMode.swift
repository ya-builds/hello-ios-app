import Combine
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

/// How a registered previous/next wording is compared
/// with a link's text (or label). The wording itself is
/// always literal text: characters such as "*" and "\"
/// have no special meaning, so a wording containing
/// them can be registered and matched as written.
enum NovelWordingMatchKind: String, Codable, CaseIterable,
    Identifiable {
    case exact
    case prefix
    case suffix
    case contains

    var id: String { rawValue }

    var label: String {
        switch self {
        case .exact: return "完全一致"
        case .prefix: return "前方一致"
        case .suffix: return "後方一致"
        case .contains: return "部分一致"
        }
    }

    /// `wording` and `target` are both already trimmed.
    /// An empty wording never matches.
    func matches(wording: String, target: String) -> Bool {
        guard !wording.isEmpty else { return false }
        switch self {
        case .exact: return target == wording
        case .prefix: return target.hasPrefix(wording)
        case .suffix: return target.hasSuffix(wording)
        case .contains: return target.contains(wording)
        }
    }
}

/// One registered previous/next wording: the literal
/// text plus how it is compared. The order of the
/// entries in each list is the priority order (the
/// topmost matching wording wins), so the list order
/// is part of the saved value.
///
/// Older saved data and older backups carry each
/// wording as a plain string; those decode as exact
/// match, unchanged. Nothing converts them to another
/// match kind automatically.
struct NovelWording: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var text: String
    var matchKind: NovelWordingMatchKind = .exact

    init(
        id: UUID = UUID(), text: String,
        matchKind: NovelWordingMatchKind = .exact
    ) {
        self.id = id
        self.text = text
        self.matchKind = matchKind
    }

    /// Equality is the registered content (text and
    /// match kind); the identity only keeps list rows
    /// distinct, so freshly issued identities do not
    /// make the same wording set look changed.
    static func == (
        lhs: NovelWording, rhs: NovelWording
    ) -> Bool {
        lhs.text == rhs.text
            && lhs.matchKind == rhs.matchKind
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, matchKind
    }

    init(from decoder: Decoder) throws {
        // Older form: a plain string, read as exact match.
        if let single = try? decoder.singleValueContainer(),
           let plain = try? single.decode(String.self) {
            id = UUID()
            text = plain
            matchKind = .exact
            return
        }
        let container = try decoder.container(
            keyedBy: CodingKeys.self)
        id = container.tolerant(
            UUID.self, forKey: .id, default: UUID(),
            label: "小説ドメイン別設定（前へ・次へ文言）")
        text = container.tolerant(
            String.self, forKey: .text, default: "",
            label: "小説ドメイン別設定（前へ・次へ文言）")
        let rawKind = container.tolerant(
            String.self, forKey: .matchKind,
            default: NovelWordingMatchKind.exact.rawValue,
            label: "小説ドメイン別設定（前へ・次へ文言の一致の種類）")
        if let kind = NovelWordingMatchKind(
            rawValue: rawKind) {
            matchKind = kind
        } else {
            decoder.decodeIssues?.recordUnreadable(
                "小説ドメイン別設定（前へ・次へ文言の一致の種類）")
            matchKind = .exact
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(
            keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(text, forKey: .text)
        try container.encode(matchKind, forKey: .matchKind)
    }

    /// The wording as judgement sees it: surrounding
    /// whitespace trimmed, nothing else folded.
    var trimmedText: String {
        NovelLinkDetector.trimmedWording(text)
    }

    var isEmpty: Bool { trimmedText.isEmpty }

    func matches(_ target: String) -> Bool {
        matchKind.matches(
            wording: trimmedText,
            target: NovelLinkDetector.trimmedWording(target))
    }
}

/// Which display a novel page opens in: the page
/// itself, or its extracted body text. One choice
/// type for the domain default and the per-site
/// choice, so the two never name the displays
/// differently. A site may also follow its domain
/// (stored as no choice on the site); that state
/// belongs to the site, not to this type.
enum NovelOpeningDisplay: String, Codable,
    CaseIterable, Identifiable {
    case page
    case textWithImages
    case textWithoutImages
    var id: String { rawValue }
    var label: String {
        switch self {
        case .page: return "ページ表示"
        case .textWithImages:
            return "テキスト表示（画像あり）"
        case .textWithoutImages:
            return "テキスト表示（画像なし）"
        }
    }
    /// Whether this choice opens in body-text
    /// display at all.
    var isText: Bool { self != .page }
    /// Whether body text shown under this choice
    /// carries its kept images. Page display says
    /// nothing about images; the caller decides
    /// that case (see
    /// NovelStore.displayDecision).
    var showsImages: Bool {
        self == .textWithImages
    }
}

/// The scene a page is shown in. Display is
/// decided by scene first: reading a registered
/// novel follows the display settings, while
/// unregistered web surfing and the domain
/// settings confirmation browser are page
/// display whatever the settings say. An
/// unregistered page is not necessarily a page
/// about to be registered — searching the site,
/// tapping another novel and opening another
/// domain all happen in that scene.
enum NovelDisplayScene {
    case reading
    case unregisteredBrowsing
    case domainConfirmation
}

/// The one display decision every entrance
/// reads: which form is chosen, and whether
/// body text under that choice shows its kept
/// images. Decided once, in
/// `NovelStore.displayDecision`, so the form
/// and the images never come from different
/// readings of the settings.
struct NovelDisplayDecision {
    let choice: NovelOpeningDisplay
    let showsImages: Bool
    var isText: Bool { choice.isText }
    static let page = NovelDisplayDecision(
        choice: .page, showsImages: true)
}

/// Which update occasion a prefetch count applies
/// to: the background batch, a bulk update on
/// screen, or an individual update on screen.
enum NovelPrefetchContext {
    case batch
    case bulk
    case individual
}

/// Why one site's update check failed, for the
/// diagnostic's one-line breakdown. The screen
/// bulk update and the background update share
/// this one classification; a site contributes
/// exactly one reason, decided where its check
/// actually stopped. A walk to an undetermined
/// reading position and a contents-only first
/// episode resolution keep their stage's reason
/// whatever stopped them inside the stage.
enum UpdateFailureReason: Equatable, CaseIterable {
    case readingPosition
    case contents
    case timeLimit
    case fetchFailure
    case errorResponse
    case login
    case prefetchSaveFailure
    case stopped
    case other

    var label: String {
        switch self {
        case .readingPosition: return "続き位置確定"
        case .contents: return "目次確定"
        case .timeLimit: return "時間切れ"
        case .fetchFailure: return "取得失敗"
        case .errorResponse: return "エラー応答"
        case .login: return "ログイン判定"
        case .prefetchSaveFailure:
            return "先取り保存失敗"
        case .stopped: return "停止"
        case .other: return "その他"
        }
    }

    /// The parenthesised breakdown after a
    /// failure count, in the fixed order above,
    /// omitting zero reasons. Any shortfall
    /// against the failure count is その他, so
    /// the reasons always add up to the count;
    /// an excess is trimmed from その他 first,
    /// then from the last reasons, for the same
    /// guarantee if a caller double-counted.
    static func breakdownSuffix(
        failed: Int, counts: [UpdateFailureReason: Int]
    ) -> String {
        guard failed > 0 else { return "" }
        var counts = counts.filter { $0.value > 0 }
        var total = counts.values.reduce(0, +)
        if total < failed {
            counts[.other, default: 0] += failed - total
            total = failed
        }
        if total > failed {
            var excess = total - failed
            for reason in allCases.reversed() {
                guard excess > 0 else { break }
                let cut = min(excess, counts[reason] ?? 0)
                counts[reason, default: 0] -= cut
                excess -= cut
            }
        }
        let parts = allCases.compactMap { reason in
            (counts[reason] ?? 0) > 0
                ? "\(reason.label)\(counts[reason] ?? 0)"
                : nil
        }
        return parts.isEmpty
            ? "" : "（" + parts.joined(separator: "・") + "）"
    }
}

/// The one episode-fetch budget for one site's
/// check-then-prefetch unit in an update: walking
/// to an undetermined reading position and the
/// prefetch after it draw on the same count, the
/// occasion's prefetch count, so a walk that
/// fetched five new episodes leaves no prefetch
/// in a bulk update whose count is five, and a
/// walk that resolved within the count leaves
/// exactly the remainder to prefetch. Only a
/// newly fetched and saved episode counts:
/// following saved pages, a 304 handed back for
/// a saved page, the contents resolution, the
/// unified check's own fetch and re-reading the
/// last saved page to read its next link never
/// count, exactly as prefetch has always counted
/// (the prefetch basis refill keeps its own
/// existing rule: it counts only on the
/// "saved pages" basis with nothing saved).
/// A display entrance passes no budget: opening
/// a novel walks to the reading episode as
/// before, under its fetch condition alone.
@MainActor
final class NovelEpisodeFetchBudget {
    let limit: Int
    private(set) var done = 0
    private let onProgress: ((Int) -> Void)?

    init(limit: Int,
         onProgress: ((Int) -> Void)? = nil) {
        self.limit = max(0, limit)
        self.onProgress = onProgress
    }

    var remaining: Int { max(0, limit - done) }
    var isExhausted: Bool { remaining == 0 }

    /// Records one fetched page. Returns whether
    /// it counted: a 304 was already saved and
    /// never counts.
    @discardableResult
    func recordFetched(statusCode: Int?) -> Bool {
        guard statusCode != 304 else { return false }
        done += 1
        onProgress?(done)
        return true
    }
}

struct NovelDomainSettings: Codable, Equatable {
    /// The one name this setting is shown under,
    /// in the domain settings row and in the
    /// restore preview alike.
    static let textMaterialOnlyFetchName =
        "テキスト素材以外を除外"
    var maxConcurrent: Int = 1
    var waitSeconds: Int = 1
    /// Whether off-screen fetches of this domain
    /// fetch only text material (HTML, images
    /// and SVG), exclude everything else and
    /// run no page script, to save battery on
    /// prefetch. Stored under the original key
    /// `skipScriptStyleFontFetch` so existing
    /// settings and backups read as they are.
    /// Optional so older
    /// data decodes as unrecorded and reads as
    /// off: an existing domain stays off until
    /// chosen (or filled by 「初期を登録」 while
    /// unrecorded), and an old backup restores
    /// as off instead of keeping the current
    /// choice, so this field is deliberately
    /// not part of the unrecorded-body-settings
    /// carry-over. The initial registration
    /// turns it on for カクヨム・なろう・
    /// ベリーズカフェ and off for アルファポリス,
    /// whose body only arrives through script.
    var textMaterialOnlyFetch: Bool? = nil
    /// Prefetch count for the background batch. This
    /// is the original single count, kept under its
    /// original key so existing settings carry over
    /// unchanged as the batch count.
    var prefetchCount: Int = 1
    /// Prefetch count for a bulk update on screen.
    /// Nil (older data, never chosen) means the
    /// initial 5; nothing writes it back into
    /// existing domains.
    var bulkPrefetchCount: Int? = nil
    /// Prefetch count for an individual update on
    /// screen. Nil (older data, never chosen) means
    /// the initial 10.
    var individualPrefetchCount: Int? = nil
    var prefetchBasis: String = "current" // current / loaded
    /// Foreground auto-update interval in minutes; 0 = never
    /// auto-update (manual update still works).
    var autoUpdateIntervalMinutes: Int = 360
    /// Link texts judged as "previous" / "next". Each
    /// entry carries its literal text and match kind
    /// (exact / prefix / suffix / contains), and the
    /// list order is the priority order: judgement
    /// checks the entries from the top and uses the
    /// first match. Only these registered wordings
    /// (plus rel="prev"/"next", which wins over
    /// wordings) decide; there is no built-in wording
    /// list in the judgement itself. Empty by default:
    /// an existing user, a re-registered domain and a
    /// domain added later all start empty and register
    /// wordings explicitly (the settings screen offers
    /// the initial wordings as a button). Only a
    /// brand-new / reset NovelSettings carries the
    /// initial wordings, for its initial domains.
    var previousWording: [NovelWording] = []
    var nextWording: [NovelWording] = []
    /// The same, for paging inside the contents
    /// (目次) while it is shown. Kept separate from the
    /// episode wordings so a contents pager link is
    /// never mistaken for the next episode, and an
    /// episode link is never used to page the
    /// contents. Empty by default, like the episode
    /// wordings; the initial set enters only through
    /// the explicit registration button or a reset.
    var contentsPreviousWording: [NovelWording] = []
    var contentsNextWording: [NovelWording] = []
    /// Wordings naming the link that starts the
    /// work from its first episode on the contents
    /// page (「1話目から読む」 and the like), judged
    /// against the link's text, id and class like
    /// the other wordings. A contents page may
    /// show a continue / latest-episode link, or
    /// the last-read episode, before the episode
    /// list, so the first episode link in page
    /// order is not always the first episode;
    /// a link matching one of these wordings is
    /// the first episode ahead of page order.
    /// Optional like the body markers: older data
    /// decodes as unrecorded, existing domains are
    /// never filled in automatically, and the
    /// initial set enters only through the explicit
    /// registration button or a reset. Empty means
    /// page order decides, as before.
    var firstEpisodeWording: [NovelWording]? = nil
    /// Optional patterns a previous/next link target must
    /// match (partial match against path + query). When
    /// several are registered, matching any one is enough;
    /// when none is registered, no filtering happens. A
    /// pattern that does not compile is ignored on its own
    /// and reported on the settings screen.
    var episodeRegexPatterns: [String] = []
    /// Body-text extraction markers, judged like the
    /// previous/next wordings against an element's text,
    /// id and class. Optional so data written before
    /// body-text extraction existed decodes as "not
    /// recorded": a restore then keeps the current
    /// domain's body settings instead of clearing them,
    /// and the effective value is empty (no extraction)
    /// until markers are registered explicitly or a
    /// reset applies the initial set. The chapter-title
    /// list names the page's chapter title element,
    /// kept apart from the body: the title is recorded
    /// on its own and never enters the body blocks, so
    /// a work title outside the body range stays out
    /// too. The body start list is tried in order
    /// (first matching element starts the range); the
    /// body end list is tried in order and the last
    /// element matching the first matching entry ends
    /// the range, so a fallback entry can name the
    /// body container when an optional closing part
    /// (an afterword) is absent. A chapter title is
    /// optional: a page without one extracts its body
    /// alone.
    var chapterTitleWording: [NovelWording]? = nil
    /// Chapter-heading markers for the saved-episodes
    /// contents: elements on the contents page (and,
    /// where a site shows it there, on an episode
    /// page) that name the chapter the following
    /// episodes belong to. Kept apart from
    /// `chapterTitleWording`, which names one
    /// episode's title element: a heading is shown
    /// once, without a link, when it first appears
    /// and is not repeated while it stays the same.
    /// Optional like the body markers: older data
    /// decodes as unrecorded, existing domains are
    /// never filled in automatically, and the
    /// initial set enters only through the explicit
    /// registration button or a reset.
    var chapterHeadingWording: [NovelWording]? = nil
    var bodyStartWording: [NovelWording]? = nil
    var bodyEndWording: [NovelWording]? = nil
    /// Keep furigana (ruby readings) in the extracted
    /// text. Nil (not recorded) means keep.
    var bodyKeepFurigana: Bool? = nil
    /// Keep images found in the extracted range.
    /// Nil (not recorded) means keep.
    var bodyKeepImages: Bool? = nil
    /// Discard the saved page data when extraction
    /// succeeds, keeping only the extracted text (and
    /// kept images). Nil (not recorded) means keep the
    /// page data. Extraction failure always keeps it.
    var bodyDiscardPageData: Bool? = nil
    /// Seconds to wait after the page finishes
    /// loading, before saving it and extracting the
    /// body, for sites that fill the body in after
    /// load. Nil (not recorded) means no wait; the
    /// initial value is 0 except アルファポリス,
    /// whose body arrives after load and starts at 3.
    var bodyExtractionWaitSeconds: Int? = nil
    /// Display a page of this domain opens in
    /// (NovelOpeningDisplay raw value). Nil (older
    /// data, never chosen) means page display, the
    /// display before this setting existed; nothing
    /// writes the default back into existing
    /// domains. A site choice wins over this; a
    /// site following its domain uses this value.
    var openingDisplay: String? = nil

    var effectiveFirstEpisodeWording: [NovelWording] {
        (firstEpisodeWording ?? []).filter { !$0.isEmpty }
    }
    var effectiveChapterTitleWording: [NovelWording] {
        (chapterTitleWording ?? []).filter { !$0.isEmpty }
    }
    var effectiveChapterHeadingWording: [NovelWording] {
        (chapterHeadingWording ?? []).filter { !$0.isEmpty }
    }
    var effectiveBodyStartWording: [NovelWording] {
        (bodyStartWording ?? []).filter { !$0.isEmpty }
    }
    var effectiveBodyEndWording: [NovelWording] {
        (bodyEndWording ?? []).filter { !$0.isEmpty }
    }
    var keepsFurigana: Bool { bodyKeepFurigana ?? true }
    var keepsBodyImages: Bool { bodyKeepImages ?? true }
    var discardsPageDataAfterExtraction: Bool {
        bodyDiscardPageData ?? false
    }
    var effectiveBodyExtractionWaitSeconds: Int {
        bodyExtractionWaitSeconds ?? 0
    }
    var excludesNonTextMaterial: Bool {
        textMaterialOnlyFetch ?? false
    }
    /// The display pages of this domain open in:
    /// page display unless body-text display was
    /// chosen for the domain.
    var openingDisplayValue: NovelOpeningDisplay {
        openingDisplay
            .flatMap(NovelOpeningDisplay.init(rawValue:))
            ?? .page
    }
    /// The prefetch count for one update occasion:
    /// the batch keeps the original count as
    /// recorded, a bulk update starts at 5 and an
    /// individual update at 10 until chosen.
    func prefetchCount(
        for context: NovelPrefetchContext
    ) -> Int {
        switch context {
        case .batch: return prefetchCount
        case .bulk: return bulkPrefetchCount ?? 5
        case .individual:
            return individualPrefetchCount ?? 10
        }
    }
    /// Whether extraction can run at all for this
    /// domain: both markers must be registered.
    var canExtractBodyText: Bool {
        !effectiveBodyStartWording.isEmpty
            && !effectiveBodyEndWording.isEmpty
    }

    /// The initial wording set, kept only as the initial
    /// value for a brand-new / reset settings and for the
    /// explicit "初期を登録" button. Never filled in
    /// by decoding. It is only the Kakuyomu previous/next
    /// link ids and the Shosetsuka ni Naro previous/next
    /// link classes, all contains matches judged against
    /// the link's id or class. Other sites' wordings are
    /// added from the judgement check screen. Computed,
    /// not stored, so each registration gets fresh entry
    /// identities. Existing registrations are never
    /// converted; the new initial set only enters through
    /// the explicit registration button or a settings
    /// reset.
    static var initialPreviousWording: [NovelWording] {
        [
            "contentMain-readPreviousEpisode",
            "c-pager__item--before",
        ].map {
            NovelWording(text: $0, matchKind: .contains)
        }
    }
    static var initialNextWording: [NovelWording] {
        [
            "contentMain-readNextEpisode",
            "c-pager__item--next",
        ].map {
            NovelWording(text: $0, matchKind: .contains)
        }
    }

    init() {}

    /// Initial value for a brand-new / reset settings:
    /// fetch defaults plus the initial wordings. This
    /// is the shared base of the four initial domains,
    /// so their common initial values live here once:
    /// page data is discarded after a successful
    /// extraction. Existing domains keep whatever
    /// they record (unrecorded still reads as keep);
    /// this value enters only for a brand-new / reset
    /// settings, a missing initial domain added by
    /// hand, or the explicit "初期を登録" button
    /// while the choice is still unrecorded.
    static func initial() -> NovelDomainSettings {
        var settings = NovelDomainSettings()
        settings.previousWording = initialPreviousWording
        settings.nextWording = initialNextWording
        settings.contentsPreviousWording =
            initialPreviousWording
        settings.contentsNextWording = initialNextWording
        settings.firstEpisodeWording = []
        settings.chapterTitleWording = []
        settings.chapterHeadingWording = []
        settings.bodyStartWording = []
        settings.bodyEndWording = []
        settings.bodyDiscardPageData = true
        settings.bodyExtractionWaitSeconds = 0
        settings.textMaterialOnlyFetch = true
        return settings
    }

    /// カクヨム initial value: the initial wordings
    /// plus a chapter-title marker for the episode
    /// title element and body markers around the
    /// episode body element (the author comment lives
    /// inside the body, so it is included as written).
    static func kakuyomuInitial() -> NovelDomainSettings {
        var settings = initial()
        // The work page's fixed read button reads
        // 「1話目から読む」 until reading starts and
        // 「続きから読む」 after, and the last-read
        // episode is shown above the contents, so
        // page order alone can name a later episode
        // first. The button wording names the first
        // episode ahead of page order.
        settings.firstEpisodeWording = [
            NovelWording(
                text: "1話目から読む",
                matchKind: .contains),
            NovelWording(
                text: "1話目を読む",
                matchKind: .contains),
        ]
        settings.chapterTitleWording = [
            NovelWording(
                text: "widget-episodeTitle",
                matchKind: .contains),
        ]
        settings.chapterHeadingWording = [
            NovelWording(
                text: "widget-toc-chapter",
                matchKind: .contains),
        ]
        settings.bodyStartWording = [
            NovelWording(
                text: "widget-episodeBody",
                matchKind: .contains),
        ]
        settings.bodyEndWording = [
            NovelWording(
                text: "widget-episodeBody",
                matchKind: .contains),
        ]
        return settings
    }

    /// 小説家になろう initial value: the initial
    /// wordings plus episode-title markers and
    /// body markers around the body container,
    /// which holds the preface, the body and the
    /// afterword. The episode title element takes
    /// two forms: `p-novel__title--rensai` (the
    /// serial episode page's heading; plain
    /// `p-novel__title` is the work title on the
    /// contents page, so it must not match) and
    /// `p-novel__subtitle-episode`. Both are
    /// registered, in that order, so either form
    /// is recorded.
    static func narouInitial() -> NovelDomainSettings {
        var settings = initial()
        settings.chapterTitleWording = [
            NovelWording(
                text: "p-novel__title--rensai",
                matchKind: .contains),
            NovelWording(
                text: "p-novel__subtitle-episode",
                matchKind: .contains),
        ]
        settings.chapterHeadingWording = [
            NovelWording(
                text: "p-eplist__chapter-title",
                matchKind: .contains),
        ]
        settings.bodyStartWording = [
            NovelWording(
                text: "p-novel__body",
                matchKind: .contains),
        ]
        settings.bodyEndWording = [
            NovelWording(
                text: "p-novel__body",
                matchKind: .contains),
        ]
        return settings
    }

    /// アルファポリス initial value: the pager links
    /// read 前の話 / 次の話 and point at
    /// /novel/<author>/<work>/episode/<id>, plus a
    /// chapter-title marker for the episode title
    /// element and body markers around the body
    /// element (id `novelBody`, class
    /// `p-novel-episode__text js-novel-body` in the
    /// saved page, after the page fills it in).
    static func alphapolisInitial() -> NovelDomainSettings {
        var settings = initial()
        settings.previousWording = [
            NovelWording(text: "前の話"),
        ]
        settings.nextWording = [
            NovelWording(text: "次の話"),
        ]
        settings.contentsPreviousWording =
            settings.previousWording
        settings.contentsNextWording =
            settings.nextWording
        // No first-episode wording is confirmed for
        // this domain yet, so none is registered:
        // page order decides until one is entered
        // in the domain settings.
        settings.firstEpisodeWording = []
        settings.episodeRegexPatterns = [
            #"^https://www\.alphapolis\.co\.jp/novel/[0-9]+/[0-9]+/episode/[0-9]+/?$"#,
        ]
        settings.chapterTitleWording = [
            NovelWording(
                text: "p-novel-episode__episode-title",
                matchKind: .contains),
        ]
        // The contents list (`div.episodes`) puts
        // each chapter heading in an `h3` with no
        // class of its own, between the episode
        // rows; the marker names that tag.
        settings.chapterHeadingWording = [
            NovelWording(
                text: "h3", matchKind: .exact),
        ]
        settings.bodyStartWording = [
            NovelWording(
                text: "p-novel-episode__text",
                matchKind: .contains),
        ]
        settings.bodyEndWording = [
            NovelWording(
                text: "p-novel-episode__text",
                matchKind: .contains),
        ]
        // The body is fetched after load and filled
        // into the empty body element, so saving
        // waits for it to arrive.
        settings.bodyExtractionWaitSeconds = 3
        // The body only arrives through script,
        // so text-material-only fetch starts
        // off here.
        settings.textMaterialOnlyFetch = false
        return settings
    }

    /// ベリーズカフェ initial value: the pager links
    /// read 前へ / 次へ and point at
    /// /book/<id>/<page>, so the wording and the
    /// domain-carrying pattern together (AND) pick
    /// them out.
    static func berrysCafeInitial() -> NovelDomainSettings {
        var settings = initial()
        settings.previousWording = [
            NovelWording(text: "前へ"),
        ]
        settings.nextWording = [
            NovelWording(text: "次へ"),
        ]
        settings.contentsPreviousWording =
            settings.previousWording
        settings.contentsNextWording =
            settings.nextWording
        settings.firstEpisodeWording = []
        settings.episodeRegexPatterns = [
            #"^https://www\.berrys-cafe\.jp/book/[^/]+/[0-9]+/?$"#,
        ]
        // Chapter-title marker for the chapter title
        // element (absent on some pages, which then
        // extract the body alone) and body markers
        // around the body element. The work title
        // element sits outside the body range and is
        // not taken in.
        settings.chapterTitleWording = [
            NovelWording(
                text: "chapterTit", matchKind: .contains),
        ]
        // The same element is the chapter heading:
        // it stands on the chapter's first page and
        // is absent from the pages after it, so the
        // heading is recorded there and carried
        // until the next chapter's first page.
        settings.chapterHeadingWording = [
            NovelWording(
                text: "chapterTit", matchKind: .contains),
        ]
        settings.bodyStartWording = [
            NovelWording(
                text: "bookBody", matchKind: .contains),
        ]
        settings.bodyEndWording = [
            NovelWording(
                text: "bookBody", matchKind: .contains),
        ]
        settings.bodyExtractionWaitSeconds = 0
        return settings
    }

    /// Registered patterns that do not compile. Each is
    /// ignored on its own; the rest still filter.
    var invalidEpisodeRegexPatterns: [String] {
        episodeRegexPatterns.filter {
            !$0.trimmingCharacters(
                in: .whitespacesAndNewlines).isEmpty
                && (try? NSRegularExpression(pattern: $0)) == nil
        }
    }

    /// The registered novel-page patterns, compiled.
    /// A pattern that does not compile is ignored on
    /// its own; the rest still filter.
    var compiledEpisodeRegexPatterns:
        [NSRegularExpression] {
        episodeRegexPatterns
            .map {
                $0.trimmingCharacters(
                    in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }
            .compactMap {
                try? NSRegularExpression(pattern: $0)
            }
    }

    /// Whether a URL matches a registered
    /// novel-page pattern. A pattern may name the
    /// domain, so it is tried against the full URL
    /// as well as the path + query. False when no
    /// pattern is registered; callers that treat
    /// "no pattern" as "no filtering" check
    /// `compiledEpisodeRegexPatterns` themselves.
    /// The one pattern judgement, shared by the
    /// previous/next link judgement and the
    /// contents-page recording.
    func matchesEpisodeRegexPatterns(
        _ url: URL
    ) -> Bool {
        let patterns = compiledEpisodeRegexPatterns
        guard !patterns.isEmpty else { return false }
        var target = url.path
        if let query = url.query, !query.isEmpty {
            target += "?" + query
        }
        return patterns.contains { pattern in
            [target, url.absoluteString].contains {
                pattern.firstMatch(
                    in: $0,
                    range: NSRange(
                        $0.startIndex..., in: $0))
                    != nil
            }
        }
    }

    enum CodingKeys: String, CodingKey { case maxConcurrent, waitSeconds, textMaterialOnlyFetch = "skipScriptStyleFontFetch", prefetchCount, bulkPrefetchCount, individualPrefetchCount, prefetchBasis, autoUpdateIntervalMinutes, previousWording, nextWording, contentsPreviousWording, contentsNextWording, firstEpisodeWording, episodeRegexPatterns, chapterTitleWording, chapterHeadingWording, bodyStartWording, bodyEndWording, bodyKeepFurigana, bodyKeepImages, bodyDiscardPageData, bodyExtractionWaitSeconds, openingDisplay }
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
        textMaterialOnlyFetch = c.tolerantOptional(
            Bool.self, forKey: .textMaterialOnlyFetch,
            label: "小説ドメイン別設定（\(Self.textMaterialOnlyFetchName)）",
            recordMissing: false)
        prefetchCount = c.tolerantInt(
            forKey: .prefetchCount, default: 1,
            label: "小説ドメイン別設定（先取り件数）",
            range: 0...30)
        if ![0, 1, 5, 10, 20, 30].contains(prefetchCount) {
            decoder.decodeIssues?.recordUnreadable(
                "小説ドメイン別設定（先取り件数）")
            prefetchCount = 1
        }
        // Bulk / individual counts absent in older
        // data stay unrecorded (nil): their initial
        // values apply without changing the recorded
        // batch count.
        bulkPrefetchCount = c.tolerantOptionalInt(
            forKey: .bulkPrefetchCount,
            label: "小説ドメイン別設定（一括更新の先取り件数）",
            range: 0...30)
        if let bulkPrefetchCount,
           ![0, 1, 5, 10, 20, 30].contains(bulkPrefetchCount) {
            decoder.decodeIssues?.recordUnreadable(
                "小説ドメイン別設定（一括更新の先取り件数）")
            self.bulkPrefetchCount = nil
        }
        individualPrefetchCount = c.tolerantOptionalInt(
            forKey: .individualPrefetchCount,
            label: "小説ドメイン別設定（個別更新の先取り件数）",
            range: 0...30)
        if let individualPrefetchCount,
           ![0, 1, 5, 10, 20, 30].contains(individualPrefetchCount) {
            decoder.decodeIssues?.recordUnreadable(
                "小説ドメイン別設定（個別更新の先取り件数）")
            self.individualPrefetchCount = nil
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
        // Wordings / patterns absent in older data stay
        // empty. They are never filled with the initial
        // wordings here: an existing user registers them
        // explicitly from the settings screen.
        // Each wording decodes from either the current
        // object form (text + match kind + order) or
        // the older plain-string form, which reads as
        // an exact match in its written order.
        previousWording = c.tolerantArray(
            NovelWording.self, forKey: .previousWording,
            label: "小説ドメイン別設定（前へ文言）")
        nextWording = c.tolerantArray(
            NovelWording.self, forKey: .nextWording,
            label: "小説ドメイン別設定（次へ文言）")
        contentsPreviousWording = c.tolerantArray(
            NovelWording.self,
            forKey: .contentsPreviousWording,
            label: "小説ドメイン別設定（目次前へ文言）")
        contentsNextWording = c.tolerantArray(
            NovelWording.self,
            forKey: .contentsNextWording,
            label: "小説ドメイン別設定（目次次へ文言）")
        firstEpisodeWording = c.tolerantOptionalArray(
            NovelWording.self,
            forKey: .firstEpisodeWording,
            label: "小説ドメイン別設定（目次1話目文言）")
        episodeRegexPatterns = c.tolerantArray(
            String.self, forKey: .episodeRegexPatterns,
            label: "小説ドメイン別設定（小説ページ正規表現）")
        // Body-text settings absent in older data stay
        // unrecorded (nil), never filled with initial
        // markers here.
        chapterTitleWording = c.tolerantOptionalArray(
            NovelWording.self, forKey: .chapterTitleWording,
            label: "小説ドメイン別設定（本文テキストのチャプタータイトル目印）")
        chapterHeadingWording = c.tolerantOptionalArray(
            NovelWording.self, forKey: .chapterHeadingWording,
            label: "小説ドメイン別設定（本文テキストの章見出し目印）")
        bodyStartWording = c.tolerantOptionalArray(
            NovelWording.self, forKey: .bodyStartWording,
            label: "小説ドメイン別設定（本文テキストの本文開始目印）")
        bodyEndWording = c.tolerantOptionalArray(
            NovelWording.self, forKey: .bodyEndWording,
            label: "小説ドメイン別設定（本文テキストの本文終了目印）")
        bodyKeepFurigana = c.tolerantOptional(
            Bool.self, forKey: .bodyKeepFurigana,
            label: "小説ドメイン別設定（本文テキストのふりがな）")
        bodyKeepImages = c.tolerantOptional(
            Bool.self, forKey: .bodyKeepImages,
            label: "小説ドメイン別設定（本文テキストの画像を残す）")
        bodyDiscardPageData = c.tolerantOptional(
            Bool.self, forKey: .bodyDiscardPageData,
            label: "小説ドメイン別設定（本文テキスト抽出後にページデータを破棄）")
        bodyExtractionWaitSeconds = c.tolerantOptionalInt(
            forKey: .bodyExtractionWaitSeconds,
            label: "小説ドメイン別設定（本文抽出までの待ち時間）",
            range: 0...10)
        openingDisplay = c.tolerantOptional(
            String.self, forKey: .openingDisplay,
            label: "小説ドメイン別設定（表示切替）",
            recordMissing: false)
        if let openingDisplay,
           NovelOpeningDisplay(
               rawValue: openingDisplay) == nil {
            decoder.decodeIssues?.recordUnreadable(
                "小説ドメイン別設定（表示切替）")
            self.openingDisplay = nil
        }
    }
    mutating func normalized() {
        maxConcurrent = min(3, max(1, maxConcurrent))
        waitSeconds = min(10, max(1, waitSeconds))
        if ![0, 1, 5, 10, 20, 30].contains(prefetchCount) { prefetchCount = 1 }
        if let bulkPrefetchCount,
           ![0, 1, 5, 10, 20, 30].contains(bulkPrefetchCount) {
            self.bulkPrefetchCount = nil
        }
        if let individualPrefetchCount,
           ![0, 1, 5, 10, 20, 30].contains(individualPrefetchCount) {
            self.individualPrefetchCount = nil
        }
        if prefetchBasis != "loaded" { prefetchBasis = "current" }
        if ![0, 30, 60, 120, 360, 720].contains(autoUpdateIntervalMinutes) {
            autoUpdateIntervalMinutes = 360
        }
        if let bodyExtractionWaitSeconds {
            self.bodyExtractionWaitSeconds =
                min(10, max(0, bodyExtractionWaitSeconds))
        }
        if let openingDisplay,
           NovelOpeningDisplay(
               rawValue: openingDisplay) == nil {
            self.openingDisplay = nil
        }
        // Wording entries and pattern lines are left as
        // written (order included: it is the priority
        // order); judgement trims each wording and
        // ignores empties. Only a duplicated entry
        // identity (from a hand-edited backup) is
        // re-issued, so list rows stay distinct.
        func uniqueIdentities(
            _ entries: [NovelWording]
        ) -> [NovelWording] {
            var seen: Set<UUID> = []
            return entries.map { entry in
                var entry = entry
                if !seen.insert(entry.id).inserted {
                    entry.id = UUID()
                    seen.insert(entry.id)
                }
                return entry
            }
        }
        previousWording = uniqueIdentities(previousWording)
        nextWording = uniqueIdentities(nextWording)
        contentsPreviousWording =
            uniqueIdentities(contentsPreviousWording)
        contentsNextWording =
            uniqueIdentities(contentsNextWording)
        if let firstEpisodeWording {
            self.firstEpisodeWording =
                uniqueIdentities(firstEpisodeWording)
        }
        if let chapterTitleWording {
            self.chapterTitleWording =
                uniqueIdentities(chapterTitleWording)
        }
        if let chapterHeadingWording {
            self.chapterHeadingWording =
                uniqueIdentities(chapterHeadingWording)
        }
        if let bodyStartWording {
            self.bodyStartWording =
                uniqueIdentities(bodyStartWording)
        }
        if let bodyEndWording {
            self.bodyEndWording =
                uniqueIdentities(bodyEndWording)
        }
    }

    /// Fills body-text fields this value does not
    /// record (an older backup) from the current
    /// settings, so restoring it keeps the current
    /// body settings instead of clearing them.
    mutating func fillUnrecordedBodySettings(
        from current: NovelDomainSettings
    ) {
        if firstEpisodeWording == nil {
            firstEpisodeWording =
                current.firstEpisodeWording
        }
        if chapterTitleWording == nil {
            chapterTitleWording =
                current.chapterTitleWording
        }
        if chapterHeadingWording == nil {
            chapterHeadingWording =
                current.chapterHeadingWording
        }
        if bodyStartWording == nil {
            bodyStartWording = current.bodyStartWording
        }
        if bodyEndWording == nil {
            bodyEndWording = current.bodyEndWording
        }
        if bodyKeepFurigana == nil {
            bodyKeepFurigana = current.bodyKeepFurigana
        }
        if bodyKeepImages == nil {
            bodyKeepImages = current.bodyKeepImages
        }
        if bodyDiscardPageData == nil {
            bodyDiscardPageData = current.bodyDiscardPageData
        }
        if bodyExtractionWaitSeconds == nil {
            bodyExtractionWaitSeconds =
                current.bodyExtractionWaitSeconds
        }
        if openingDisplay == nil {
            openingDisplay = current.openingDisplay
        }
    }
}

struct NovelSettings: Codable, Equatable {
    var enabled: Bool = true
    var domains: [String] = ["kakuyomu.jp", "ncode.syosetu.com", "berrys-cafe.jp"]
    var domainSettings: [String: NovelDomainSettings] = [:]
    // Note: the stored defaults above are only the shape;
    // init() below is the brand-new / reset value and
    // carries the initial wordings for the initial
    // domains. Decoding never adds them.
    var barPosition: String = "bottom" // bottom / top
    var autoMode: String = "off" // off / page / time
    var autoSeconds: Int = 30
    var fontScale: Double = 0 // 0 = 変更しない
    /// The one 小説の文字サイズ choice list, shared
    /// by the settings screen and the novel screen
    /// menu so the entrances cannot drift apart.
    /// These coefficients are the novel text's
    /// own: サイトの表示倍率 and the widget icon
    /// size keep their separate values, so 大 and
    /// 特大 intentionally mean different
    /// multipliers there.
    static let fontScaleOptions:
        [(value: Double, label: String)] = [
        (0.0, "変更しない"), (0.85, "小"),
        (1.0, "標準"), (1.2, "大"),
        (1.5, "特大"), (2.0, "最大"),
    ]
    var background: String = "default" // default / white / cream / mint / dark

    /// Reading background / foreground as hex, the
    /// one mapping the page style and the spinner
    /// cover share, so the cover never flashes a
    /// different colour from the page it covers.
    /// Nil for the default background, which keeps
    /// the system colours.
    var backgroundHex: (background: String,
                        foreground: String)? {
        switch background {
        case "white": return ("#ffffff", "#222222")
        case "cream": return ("#f7f0dd", "#33302a")
        case "mint": return ("#e8f5e9", "#24352a")
        case "dark": return ("#1c1c1e", "#f2f2f2")
        default: return nil
        }
    }
    /// 未保存の話へ移るとき、モバイル回線を使う
    /// 前に確認する。初期値は確認する。常時は
    /// モバイル回線を使う設定なので確認せず、
    /// Wi-Fiのときもモバイル回線を使わないため
    /// 確認しない。対象はWi-Fi時のみ・
    /// キャッシュ利用・手動でモバイル通信のとき。
    /// オフは「確認しなくてよい」なので、そのまま
    /// 取得する。自動の最新確認・先読み・
    /// 更新確認の取得条件は変えない。
    var confirmUnsavedEpisodeOnMobile: Bool = true
    /// 本文の左右スワイプで前へ・次へ移動する。
    /// 初期値はオン。未設定の既存設定もオンとして
    /// 読む（変換はしない）。
    var swipePageSwitchEnabled: Bool = true

    /// Brand-new / settings-reset value: the initial
    /// domains carry the initial previous/next wordings.
    /// Settings reset uses exactly this value
    /// (`NovelSettings.initialForReset`, same thing), so
    /// resetting returns the wordings to the initial set
    /// while registered sites, saved pages, reading
    /// positions and totals are untouched (they are not
    /// part of settings).
    /// Initial domains and their initial settings, in
    /// registration order. Brand-new / reset settings
    /// carry all of them; existing users add the
    /// missing ones with 「初期ドメインを追加し直す」.
    static let initialDomainSettings:
        [(domain: String, settings: NovelDomainSettings)] = [
        ("kakuyomu.jp",
         NovelDomainSettings.kakuyomuInitial()),
        ("ncode.syosetu.com",
         NovelDomainSettings.narouInitial()),
        ("berrys-cafe.jp",
         NovelDomainSettings.berrysCafeInitial()),
        ("alphapolis.co.jp",
         NovelDomainSettings.alphapolisInitial()),
    ]

    init() {
        domains = Self.initialDomainSettings.map(\.domain)
        domainSettings = Dictionary(
            uniqueKeysWithValues:
                Self.initialDomainSettings.map {
                    ($0.domain, $0.settings)
                })
    }

    /// The value settings reset applies. Identical to a
    /// freshly created NovelSettings; named so the reset
    /// side reads as reset, not as "new user".
    static var initialForReset: NovelSettings {
        NovelSettings()
    }

    /// The registered domain a host belongs to: an exact
    /// match, or the longest registered domain the host
    /// is a subdomain of. Settings registered for a
    /// domain are inherited by its subdomains. Judged
    /// on the settings value alone, so callers without
    /// the main-actor store (the cleanup scan) judge
    /// exactly like the store does.
    func registeredDomain(forHost host: String?) -> String? {
        guard let host = host?.lowercased() else { return nil }
        return domains
            .filter { host == $0 || host.hasSuffix("." + $0) }
            .max { $0.count < $1.count }
    }

    /// Settings for one host, inherited from the
    /// registered domain it belongs to (subdomains
    /// included). A host under no registered domain, or
    /// a domain with nothing stored yet, gets the plain
    /// defaults: wordings empty, never auto-registered.
    func domainSettings(
        forHost host: String?
    ) -> NovelDomainSettings {
        guard let domain = registeredDomain(forHost: host)
        else { return NovelDomainSettings() }
        return domainSettings[domain]
            ?? NovelDomainSettings()
    }

    enum CodingKeys: String, CodingKey {
        case enabled, domains, domainSettings, barPosition, autoMode, autoSeconds, fontScale, background, confirmUnsavedEpisodeOnMobile, swipePageSwitchEnabled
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
            : ["kakuyomu.jp", "ncode.syosetu.com", "berrys-cafe.jp"]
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
            label: "小説の文字サイズ")
        if !Self.fontScaleOptions.contains(
            where: { $0.value == fontScale }) {
            // 7.145で大・特大の係数を変えたため、
            // 旧「大」1.15と旧「特大」1.3は選択肢に
            // ない。変換はせず「変更しない」として
            // 読むが、読めない記録は残さない。
            // 記録すると小説設定の変更が保存され
            // なくなり、選び直しも保存できないため。
            // 旧「最大」1.5は新しい「特大」として
            // そのまま読まれる。その他の値は
            // 現行の保護どおり読めない記録を残す。
            if fontScale != 1.15 && fontScale != 1.3 {
                decoder.decodeIssues?.recordUnreadable(
                    "小説の文字サイズ")
            }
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
        // Older data without the field reads as the
        // initial value (confirm), with no conversion.
        confirmUnsavedEpisodeOnMobile = container.tolerant(
            Bool.self,
            forKey: .confirmUnsavedEpisodeOnMobile,
            default: true,
            label: "未保存の話へ移る前の確認")
        // Older data without the field reads as the
        // initial value (on), with no conversion.
        swipePageSwitchEnabled = container.tolerant(
            Bool.self,
            forKey: .swipePageSwitchEnabled,
            default: true,
            label: "スワイプでページ切替")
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
    /// Total episodes known to exist because a page that
    /// far was saved successfully, remembered per
    /// registration (same-URL registrations do not share
    /// it). Deleting saved pages (read pages, or all of
    /// them) never lowers it; a next page merely seen by
    /// an update check or waiting to be saved does not
    /// raise it until its save succeeds.
    var rememberedTotalEpisodes: Int? = nil
    /// 起点の記録: a page whose episode number is
    /// known without following the previous/next
    /// chain from the base page, recorded when a
    /// reading position is imported from a site
    /// import file. Episode numbering seeds from
    /// the base page and from this anchor alike, so
    /// moving to the next / previous episode from
    /// an imported position numbers correctly even
    /// though no chain connects it to the first
    /// episode yet. It rides inside the progress
    /// record, so the database payload, backup /
    /// restore and the settings reset (which keeps
    /// reading positions) all carry it with no
    /// separate handling. Nil in older data.
    var anchorURLString: String? = nil
    var anchorEpisode: Int? = nil
    /// 続き位置のURLは未確定: the reading
    /// episode is known (imported by episode
    /// number alone) but its page URL is not.
    /// `urlString` then holds the base page URL
    /// as a placeholder — a known page to walk
    /// from — and no anchor is recorded. The
    /// update check walks from a known page to
    /// the episode and replaces `urlString` and
    /// the anchor with the page it reaches.
    /// Rides inside the progress record like the
    /// anchor, so the database payload, backup /
    /// restore and the settings reset carry it
    /// with no separate handling. Nil in older
    /// data and once the URL is decided.
    var readingURLUndetermined: Bool? = nil

    init(urlString: String, scrollY: Double = 0, scrollRatio: Double = 0, hasNext: Bool? = nil, updatedAt: Date? = nil, currentEpisode: Int? = nil, maxEpisode: Int? = nil, rememberedTotalEpisodes: Int? = nil, anchorURLString: String? = nil, anchorEpisode: Int? = nil, readingURLUndetermined: Bool? = nil) {
        self.urlString = urlString
        self.scrollY = scrollY
        self.scrollRatio = scrollRatio
        self.hasNext = hasNext
        self.updatedAt = updatedAt
        self.currentEpisode = currentEpisode
        self.maxEpisode = maxEpisode
        self.rememberedTotalEpisodes = rememberedTotalEpisodes
        self.anchorURLString = anchorURLString
        self.anchorEpisode = anchorEpisode
        self.readingURLUndetermined =
            readingURLUndetermined
    }

    enum CodingKeys: String, CodingKey {
        case urlString, scrollY, scrollRatio, hasNext, updatedAt, currentEpisode, maxEpisode, rememberedTotalEpisodes, anchorURLString, anchorEpisode, readingURLUndetermined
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
        anchorURLString = try container.decodeIfPresent(String.self, forKey: .anchorURLString)
        anchorEpisode = try container.decodeIfPresent(Int.self, forKey: .anchorEpisode)
        readingURLUndetermined = try container.decodeIfPresent(Bool.self, forKey: .readingURLUndetermined)
    }
}

struct NovelLinkSet: Equatable {
    var previous: URL? = nil
    var next: URL? = nil
    /// Why the previous / next link was chosen
    /// (rel attribute, or the registered wording that
    /// matched), for the judgement check screen.
    var previousReason: String? = nil
    var nextReason: String? = nil
    var previousText: String? = nil
    var nextText: String? = nil
    /// The chosen links' id / class attributes, for the
    /// judgement check screen.
    var previousElementID: String? = nil
    var previousElementClass: String? = nil
    var nextElementID: String? = nil
    var nextElementClass: String? = nil
    /// Contents paging links, judged with the contents
    /// wordings while the contents is shown. Separate
    /// from previous/next so paging the contents never
    /// moves the reading position.
    var contentsPrevious: URL? = nil
    var contentsNext: URL? = nil
    var contentsPreviousReason: String? = nil
    var contentsNextReason: String? = nil
    var contentsPreviousText: String? = nil
    var contentsNextText: String? = nil
    var contentsPreviousElementID: String? = nil
    var contentsPreviousElementClass: String? = nil
    var contentsNextElementID: String? = nil
    var contentsNextElementClass: String? = nil
    /// Every link seen on the page with how it was
    /// judged, for the judgement check screen.
    var inspectedLinks: [NovelInspectedLink] = []
    /// The page shown is the registered contents page.
    var isContentsPage: Bool = false
    /// The page shown counts as an episode page: moving
    /// the reading position is recorded only then. A page
    /// reached through a link that is neither previous
    /// nor next is shown but does not move the position.
    var isEpisodePage: Bool = false
}

/// One link on a page and how the previous/next
/// judgement treated it.
struct NovelInspectedLink: Equatable, Identifiable {
    var text: String
    var label: String
    /// The link element's id / class attributes, also
    /// judgement material for the registered wordings.
    var elementID: String = ""
    var elementClass: String = ""
    var url: URL
    /// Chosen as previous / next, a candidate that was
    /// passed over, or not a candidate, with the reason.
    var decision: String
    var isCandidate: Bool
    var id: String {
        url.absoluteString + "\u{1}" + text + "\u{1}" + label
            + "\u{1}" + elementID + "\u{1}" + elementClass
    }
}

/// Material for the "前へ・次へ判定を確認" screen: the
/// chosen links with their reasons, and the link texts
/// that were not candidates (to pick a wording from).
struct NovelLinkInspection: Equatable {
    var previousText: String?
    var previousURL: URL?
    var previousReason: String?
    var nextText: String?
    var nextURL: URL?
    var nextReason: String?
    var previousElementID: String?
    var previousElementClass: String?
    var nextElementID: String?
    var nextElementClass: String?
    var contentsPreviousText: String?
    var contentsPreviousURL: URL?
    var contentsPreviousReason: String?
    var contentsNextText: String?
    var contentsNextURL: URL?
    var contentsNextReason: String?
    var contentsPreviousElementID: String?
    var contentsPreviousElementClass: String?
    var contentsNextElementID: String?
    var contentsNextElementClass: String?
    var nonCandidateLinks: [NovelInspectedLink] = []
}

/// Why the base page (基準ページURL / baseEpisode) is
/// being moved. Manual moves are confirmed by the UI
/// before calling; read-page deletion and moving before
/// the base page move it without an extra confirmation.
enum NovelBaseChangeReason: Equatable {
    case manual
    case readDeletion
    case movedBeforeBase
    /// A contents-only registration (the top /
    /// contents page registered as the base page)
    /// resolved its first episode from the
    /// contents at update time.
    case contentsOnlyFirstEpisode
}

/// A request to move a registration's base page. The
/// registration itself (LinkItem.urlString /
/// baseEpisode) is owned outside NovelMode, so the
/// owner applies this; nothing is deleted by the move.
struct NovelBaseChangeRequest: Equatable {
    var itemID: UUID
    var newBaseURL: URL
    var newBaseEpisode: Int
    var reason: NovelBaseChangeReason
    /// The contents list to register together with
    /// the move, when the move also records the
    /// contents page it came from (a contents-only
    /// registration keeps its top page as the
    /// contents page). Nil leaves the registered
    /// contents list as it is.
    var contentsURLStrings: [String]? = nil
}

/// Result of deleting the read saved pages. On success
/// the caller moves the base page to
/// `newBaseURL` / `newBaseEpisode` (the current page);
/// the total is not lowered. On failure nothing was
/// deleted and `message` says why.
struct NovelReadDeletionResult: Equatable {
    var deletedCount: Int
    var message: String
    var newBaseURL: URL?
    var newBaseEpisode: Int?
    var failureReason: String?
    var succeeded: Bool { failureReason == nil }
}

/// Diagnostic counters for the novel update /
/// prefetch work, so a slow full update can be
/// judged by how much judgement work it actually
/// did instead of by feel. Plain counts since the
/// last `reset()` (or launch); nothing here is
/// stored, shown to the user, or used to decide
/// behaviour. Thread-safe: judgements and
/// fingerprints are counted from off-main work
/// too, and other files may read a snapshot or
/// record their own share (for example the
/// pages an import traces back to the reading
/// position, through `recordTracedPages`) so the
/// counts cover the whole common update path,
/// not only this file.
enum NovelPerformanceCounters {
    struct Snapshot: Equatable {
        /// Previous/next judgements actually run
        /// (the one judgement body in
        /// `NovelLinkDetector`), cache hits aside.
        var previousNextJudgements = 0
        /// HTML judgements answered from the
        /// remembered judgement instead of
        /// judging the same HTML again.
        var judgementCacheHits = 0
        /// Login-screen judgements recorded
        /// through `recordLoginJudgement()` by
        /// the entrances wired to count (this
        /// file, the extraction preparation and
        /// the archive save entrance). This is a
        /// subset of every assessment:
        /// `LoginPageDetector.assessmentCount`
        /// counts each `assess` itself, including
        /// entrances that never record here, and
        /// is the count the full-update
        /// diagnostic line shows.
        var loginJudgements = 0
        /// HTML strings taken out of a web
        /// archive, recorded by whichever file
        /// takes them out (this file, the
        /// extraction preparation, the archive
        /// store's counted entrances).
        var htmlExtractions = 0
        /// Size/hash fingerprints calculated
        /// (page HTML and extracted text),
        /// recorded by whichever file calculates
        /// them, the archive store's counted
        /// entrances included.
        var fingerprintCalculations = 0
        /// Held episode-number countings run
        /// (one per same-URL group counted), and
        /// the registrations they covered.
        var episodeNumbersRecalculations = 0
        var episodeNumbersRecalculatedSites = 0
        /// Connected episode-number derivations
        /// (chain numbering) run.
        var connectedEpisodeNumbersCalculations = 0
        /// Pages traced while following relations
        /// back to the reading position. The
        /// tracing fetch itself is not part of
        /// this file; whoever traces records each
        /// page it follows here, so a full update
        /// diagnostic can show the traced count
        /// beside the judgement counts.
        var tracedPages = 0
        /// Domain-gate waits polled and gate
        /// states written back, so a wait that
        /// writes nothing while nothing changed
        /// is visible as polls without writes.
        var domainGatePolls = 0
        var domainGateWrites = 0
        /// Registration-list reloads attempted
        /// during the counted span, by entrance,
        /// and how many of them actually replaced
        /// the in-memory list (the rest read the
        /// database, found it unchanged, and
        /// returned). A reload that runs every
        /// few seconds during a bulk update
        /// shows here instead of being guessed
        /// at from the elapsed time.
        var registrationReloadsForeground = 0
        var registrationReloadsNotification = 0
        var registrationReloadsDeletionFinalize = 0
        var registrationReloadsOther = 0
        var registrationReloadsApplied = 0
        /// Database write entrances called, by
        /// kind, plus the outermost transactions
        /// actually committed. The kinds are the
        /// entrances a site update uses: the
        /// whole registration-list save, the
        /// targeted check-metadata (timestamps)
        /// write with the rows it really changed,
        /// novel data (whole-store and named-site
        /// forms), held episode numbers, the
        /// saved-page catalogue, and contents
        /// records. A kind called far more often
        /// than the sites or pages it serves is
        /// the duplicated write made visible;
        /// committed transactions beyond the
        /// named kinds are other domains' saves
        /// (day records and the like) in the
        /// same span.
        var databaseTransactions = 0
        var databaseLinkDataSaves = 0
        var databaseCheckMetadataWrites = 0
        var databaseCheckMetadataChangedRows = 0
        var databaseNovelWholeSaves = 0
        var databaseNovelSiteSaves = 0
        var databaseNovelSiteSaveTargets = 0
        var databaseEpisodeNumberSaves = 0
        var databaseCatalogWrites = 0
        var databaseCatalogWriteSuccesses = 0
        var databaseContentsRecordWrites = 0
        var databaseContentsRecords = 0
        /// Domain-gate acquisitions: how many
        /// waits there were, how long they took
        /// in total and at most, and how many
        /// ended without a slot (cancelled or
        /// past the deadline). The wait runs
        /// from entering `acquire` to taking
        /// the slot, so an immediate slot counts
        /// near zero and the one-second domain
        /// interval shows in the total.
        var domainGateAcquires = 0
        var domainGateWaitSeconds = 0.0
        var domainGateMaxWaitSeconds = 0.0
        var domainGateAcquireFailures = 0
        /// Domain-gated accesses by kind and by
        /// site, counted when the slot is taken
        /// (one gated fetch follows). The site
        /// map is what makes accesses per site
        /// readable: how many sites were entered
        /// once, twice, or more, across check
        /// and prefetch together. Ordinary-site
        /// checks load outside the gate and are
        /// not counted here.
        var updateAccesses = 0
        var prefetchAccesses = 0
        var manualAccesses = 0
        var contentsAccesses = 0
        var pendingAccesses = 0
        var refetchAccesses = 0
        var titleAccesses = 0
        var accessesBySite: [UUID: Int] = [:]
    }

    /// Which entrance re-read the registration
    /// list. Diagnostic only; the reload itself
    /// is the same one entrance whatever this
    /// says.
    enum RegistrationReloadSource {
        case foreground, notification
        case deletionFinalize, other
    }

    /// What a domain-gated access was for.
    /// Diagnostic only, beside the fetch
    /// priority that decides the order: the
    /// priority alone cannot tell a contents
    /// fetch from the check that asked for it.
    enum SiteAccessKind {
        case update, prefetch, manual
        case contents, pending, refetch, title
    }

    private static let lock = NSLock()
    private static var counts = Snapshot()

    static func snapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return counts
    }

    static func reset() {
        lock.lock()
        counts = Snapshot()
        lock.unlock()
    }

    private static func add(
        _ change: (inout Snapshot) -> Void
    ) {
        lock.lock()
        change(&counts)
        lock.unlock()
    }

    static func recordPreviousNextJudgement() {
        add { $0.previousNextJudgements += 1 }
    }

    static func recordJudgementCacheHit() {
        add { $0.judgementCacheHits += 1 }
    }

    static func recordLoginJudgement() {
        add { $0.loginJudgements += 1 }
    }

    static func recordHTMLExtraction() {
        add { $0.htmlExtractions += 1 }
    }

    static func recordFingerprintCalculation() {
        add { $0.fingerprintCalculations += 1 }
    }

    static func recordEpisodeNumbersRecalculation(
        sites: Int
    ) {
        add {
            $0.episodeNumbersRecalculations += 1
            $0.episodeNumbersRecalculatedSites += sites
        }
    }

    static func recordConnectedEpisodeNumbersCalculation() {
        add {
            $0.connectedEpisodeNumbersCalculations += 1
        }
    }

    /// Records pages followed while tracing
    /// relations back to the reading position:
    /// one per page traced, however the tracing
    /// entrance is entered. This only counts;
    /// the tracing itself stays in the common
    /// update processing, never in a bulk-only
    /// path.
    static func recordTracedPages(_ count: Int = 1) {
        guard count > 0 else { return }
        add { $0.tracedPages += count }
    }

    static func recordDomainGatePoll() {
        add { $0.domainGatePolls += 1 }
    }

    static func recordDomainGateWrite() {
        add { $0.domainGateWrites += 1 }
    }

    static func recordRegistrationReload(
        source: RegistrationReloadSource,
        applied: Bool
    ) {
        add {
            switch source {
            case .foreground:
                $0.registrationReloadsForeground += 1
            case .notification:
                $0.registrationReloadsNotification += 1
            case .deletionFinalize:
                $0.registrationReloadsDeletionFinalize += 1
            case .other:
                $0.registrationReloadsOther += 1
            }
            if applied {
                $0.registrationReloadsApplied += 1
            }
        }
    }

    static func recordDatabaseTransaction() {
        add { $0.databaseTransactions += 1 }
    }

    static func recordDatabaseLinkDataSave() {
        add { $0.databaseLinkDataSaves += 1 }
    }

    static func recordDatabaseCheckMetadataWrite(
        changedRows: Int
    ) {
        add {
            $0.databaseCheckMetadataWrites += 1
            $0.databaseCheckMetadataChangedRows +=
                changedRows
        }
    }

    static func recordDatabaseNovelWholeSave() {
        add { $0.databaseNovelWholeSaves += 1 }
    }

    static func recordDatabaseNovelSiteSave(
        targets: Int
    ) {
        add {
            $0.databaseNovelSiteSaves += 1
            $0.databaseNovelSiteSaveTargets += targets
        }
    }

    static func recordDatabaseEpisodeNumberSave() {
        add { $0.databaseEpisodeNumberSaves += 1 }
    }

    static func recordDatabaseCatalogWrite(
        succeeded: Bool
    ) {
        add {
            $0.databaseCatalogWrites += 1
            if succeeded {
                $0.databaseCatalogWriteSuccesses += 1
            }
        }
    }

    static func recordDatabaseContentsRecordWrite(
        records: Int
    ) {
        add {
            $0.databaseContentsRecordWrites += 1
            $0.databaseContentsRecords += records
        }
    }

    /// One domain-gate wait ending, with the
    /// site and kind it was for when the slot
    /// was taken. A wait that ends without a
    /// slot counts as a failure and no access:
    /// nothing was fetched.
    static func recordDomainGateAcquire(
        waitSeconds: Double, acquired: Bool,
        siteID: UUID?, kind: SiteAccessKind
    ) {
        add {
            $0.domainGateAcquires += 1
            $0.domainGateWaitSeconds += waitSeconds
            $0.domainGateMaxWaitSeconds = max(
                $0.domainGateMaxWaitSeconds,
                waitSeconds)
            guard acquired else {
                $0.domainGateAcquireFailures += 1
                return
            }
            switch kind {
            case .update: $0.updateAccesses += 1
            case .prefetch: $0.prefetchAccesses += 1
            case .manual: $0.manualAccesses += 1
            case .contents: $0.contentsAccesses += 1
            case .pending: $0.pendingAccesses += 1
            case .refetch: $0.refetchAccesses += 1
            case .title: $0.titleAccesses += 1
            }
            if let siteID {
                $0.accessesBySite[siteID, default: 0] += 1
            }
        }
    }
}

// MARK: - Novel store

/// The novel settings alone, as an observable
/// slice of `NovelStore`: the novel bar and the
/// settings screens read only the settings, so
/// they observe this instead of the whole store
/// and a full update changing hundreds of other
/// sites' episode numbers no longer redraws
/// them. Updated only when the settings value
/// actually changes (see `NovelStore.settings`).
@MainActor
final class NovelSettingsObservation:
    ObservableObject {
    @Published private(set) var settings: NovelSettings

    init(_ settings: NovelSettings) {
        self.settings = settings
    }

    func update(_ settings: NovelSettings) {
        if self.settings != settings {
            self.settings = settings
        }
    }
}

@MainActor
final class NovelStore: ObservableObject {
    static let shared = NovelStore()

    @Published private(set) var settings: NovelSettings {
        didSet {
            saveSettings()
            // Only an actual settings change moves
            // the version a remembered judgement is
            // keyed by; assigning the same value
            // (a reset landing on the initial
            // value) must not throw the remembered
            // judgement away.
            if settings != oldValue {
                settingsVersion += 1
                settingsObservation.update(settings)
            }
        }
    }
    /// Bumped when the settings value actually
    /// changes. The HTML judgement cache keys on
    /// this instead of comparing the whole
    /// settings value (every domain's wordings
    /// and markers) on every judgement, and
    /// instead of a version that also moved
    /// whenever any site's position, chains or
    /// saved pages changed mid-work, which made
    /// the cache miss exactly between the steps
    /// of one page's processing.
    private(set) var settingsVersion = 0
    /// The settings-only observation slice (see
    /// `NovelSettingsObservation`).
    let settingsObservation: NovelSettingsObservation
    /// Reading positions. Not @Published, and a
    /// position change sends no objectWillChange
    /// either: while reading, the scroll position
    /// is saved every few seconds, and publishing
    /// each save redrew the whole reading screen
    /// (toolbar menu included) under the reader.
    /// No screen reads the position itself live:
    /// the list and the novel bar read the held
    /// episode numbers (published when they
    /// change), the bar's episode and links come
    /// from the reading controller, and the
    /// settings screens read the settings. A
    /// position change during a full update
    /// therefore redraws neither the list nor
    /// the reading screen; the numbers it moves
    /// still publish through
    /// `episodeNumbersByItem`.
    private var progressStorage:
        [String: NovelProgress] = [:] {
        didSet {
            noteNovelDataChanged(
                kind: .progress,
                old: oldValue, new: progressStorage)
        }
    }
    private(set) var progressByItem:
        [String: NovelProgress] {
        get { progressStorage }
        set { progressStorage = newValue }
    }
    /// Remembered episode lists. Not @Published:
    /// no screen reads the lists live (episode
    /// jumps ask `episodeList(for:)` when they
    /// open), so a list change during an update
    /// must not redraw the site list or the
    /// reading screen.
    private(set) var episodeListsByItem: [String: [String]] {
        didSet {
            if !noteNovelDataChanged(
                kind: .episodeLists,
                old: oldValue, new: episodeListsByItem
            ).isEmpty {
                parsedEpisodeListCache = [:]
                parsedEpisodeListKeysCache = [:]
            }
        }
    }
    /// Previous/next relations as ordered segments, with
    /// the pages known to have no previous / no next.
    /// Saved together with position and episode lists.
    /// Not @Published: the site list never reads
    /// the relations (its numbers come from
    /// `episodeNumbersByItem`), and the one live
    /// reader, the reading controller adopting a
    /// newly recorded next link for the page being
    /// read, is told through
    /// `episodeChainsChangedSubject` with the
    /// registrations that actually changed, so a
    /// relation recorded for another site during
    /// a full update neither redraws the list
    /// nor wakes the reading screen.
    private(set) var episodeChainsByItem:
        [String: [[String]]] {
        didSet {
            let changed = noteNovelDataChanged(
                kind: .chains,
                old: oldValue, new: episodeChainsByItem)
            if !changed.isEmpty {
                episodeChainsChangedSubject.send(changed)
            }
        }
    }
    private(set) var episodeChainStartsByItem:
        [String: [String]] {
        didSet {
            noteNovelDataChanged(
                kind: .chainStarts,
                old: oldValue,
                new: episodeChainStartsByItem)
        }
    }
    private(set) var episodeChainEndsByItem:
        [String: [String]] {
        didSet {
            noteNovelDataChanged(
                kind: .chainEnds,
                old: oldValue,
                new: episodeChainEndsByItem)
        }
    }
    /// Registrations whose previous/next chains
    /// actually changed, by dictionary key. The
    /// reading controller listens and adopts the
    /// recorded links only when its own work (or
    /// a same-URL registration of it) is named.
    let episodeChainsChangedSubject =
        PassthroughSubject<Set<String>, Never>()
    /// Bumped whenever saved episode pages change through
    /// fetching (prefetch). Not @Published: the
    /// list / card rows read the held episode
    /// numbers, which publish when they change,
    /// so publishing this version only redrew
    /// the whole list (and the reading screen)
    /// once per fetched page for a value no row
    /// reads. The one live reader, the reading
    /// controller switching to body text that
    /// arrived behind the shown page, is told
    /// through `savedPagesChangedSubject` with
    /// the registrations that changed (nil when
    /// every site may have changed), and ignores
    /// changes for other works.
    private(set) var savedPagesVersion = 0
    let savedPagesChangedSubject =
        PassthroughSubject<Set<UUID>?, Never>()
    /// Episode numbers held in the database
    /// (`novel_episode_numbers`), by registration ID.
    /// The list / card rows read only this: no folder
    /// scan, no metadata reading, no counting while
    /// drawing or scrolling. Written when a page is
    /// saved or deleted (one page at a time, so the
    /// row's numbers move during prefetch too), when
    /// the reader moves, and when the base page or
    /// the novel domains change. A registration with
    /// no row here shows no numbers and no unread dot
    /// until its next save or read writes one.
    @Published private(set) var episodeNumbersByItem:
        [String: NovelEpisodeNumbersRecord] = [:]
    /// Registrations whose held episode numbers
    /// actually changed (nil when every site may
    /// have changed: a reload, an import clear).
    /// The reading controller listens and follows
    /// only its own work's numbers, so another
    /// site's numbers changing during a full
    /// update neither redraws the novel bar nor
    /// replaces the page being shown; the bar's
    /// own total still follows its site.
    let episodeNumbersChangedSubject =
        PassthroughSubject<Set<UUID>?, Never>()
    /// A reading position whose URL was
    /// undetermined has just been decided by
    /// walking from a known page, naming the
    /// registration. The reading controller
    /// listens and, only when its screen still
    /// shows the fixed failure content for a
    /// different page, returns that screen to
    /// the ordinary display processing. This
    /// is not a general progress change signal:
    /// the progress record itself stays
    /// unpublished, so scroll saving never
    /// redraws the reading screen.
    let readingURLResolvedSubject =
        PassthroughSubject<UUID, Never>()
    /// How many times the user themselves moved the
    /// reading position (opening / scrolling an episode
    /// page), per item. Update processing snapshots the
    /// position and restores it afterwards only when
    /// this has not moved, so a manual move during an
    /// update is never overwritten by the restore.
    private var manualPositionRevisionByItem: [String: Int] = [:]
    /// Which novel-data dictionary a change
    /// belongs to, for the per-registration
    /// versions below.
    enum NovelDataKind: String {
        case progress
        case episodeLists
        case chains
        case chainStarts
        case chainEnds
    }
    /// The registrations one in-flight mutation
    /// is about to touch, named by the mutating
    /// entrance through `mutateNovelData`. The
    /// dictionaries' didSet then compares only
    /// those registrations instead of every
    /// registration's value (hundreds of sites,
    /// each chain a whole work's episode URLs)
    /// on every single page's relation record.
    /// Nil for a whole-dictionary replacement
    /// (reload, import), which compares whole,
    /// as before.
    private var novelDataChangeHint: Set<String>?
    /// Version per registration and dictionary,
    /// bumped only when that registration's
    /// value in that dictionary actually
    /// changes. Caches over one site's chains
    /// key on its chain version, so another
    /// site's change (or this site's position
    /// change) does not throw them away.
    private var novelDataVersionByKey: [String: Int] = [:]

    func novelDataVersion(
        kind: NovelDataKind, key: String
    ) -> Int {
        novelDataVersionByKey[
            kind.rawValue + "|" + key] ?? 0
    }

    /// Runs one mutation that touches only the
    /// named registrations, so the changed-key
    /// judgement in didSet compares those alone.
    /// The hint is restored afterwards, so
    /// nested mutations keep their own scope.
    func mutateNovelData(
        keys: Set<String>, _ change: () -> Void
    ) {
        let previous = novelDataChangeHint
        novelDataChangeHint = keys
        change()
        novelDataChangeHint = previous
    }
    /// Episode-numbers refresh requests not yet
    /// counted, by registration ID. Requests for
    /// one site coalesce here and are counted once
    /// when the site's current piece of work (one
    /// fetched episode, one update check) ends, or
    /// on the next main-actor turn for entrances
    /// with no such scope, instead of recounting
    /// after every step of that work. The
    /// page-increase material each request carries
    /// is merged, never dropped, while it waits.
    private var pendingEpisodeNumbersRefreshes:
        [UUID: PendingEpisodeNumbersRefresh] = [:]
    /// Page-increase stamps for ordinary sites,
    /// waiting with the refresh requests above so
    /// one saved page stamps and counts together.
    /// The date is the moment the increase was
    /// learned, not the moment of the flush.
    private var pendingOrdinaryPageIncreaseStamps:
        [UUID: Date] = [:]
    /// Depth of `beginEpisodeNumbersBatch` scopes
    /// per site: while a site is inside one, its
    /// refresh requests wait for the scope's end
    /// instead of flushing on the next turn in the
    /// middle of fetching that episode.
    private var episodeNumbersBatchDepthByItem:
        [UUID: Int] = [:]
    private var pendingWorkFlushScheduled = false
    /// Registrations whose novel data (position,
    /// episode list, chains) changed in memory and
    /// has not been written yet, by the dictionary
    /// key those records are held under. A save
    /// with nothing dirty writes nothing at all.
    private var novelDataDirtyKeys: Set<String> = []
    /// Held episode numbers changed in memory and
    /// not yet written, by registration ID; a nil
    /// value removes the row. Written together at
    /// the end of a refresh, before any
    /// page-increase stamp that refresh earns.
    private var pendingEpisodeNumberWrites:
        [UUID: NovelEpisodeNumbersRecord?] = [:]
    /// Same-URL index over the `groupCache`
    /// snapshot: registrations by ID and IDs by
    /// normalised registered-URL key, in snapshot
    /// order. Built once per snapshot instead of
    /// parsing every registered URL on every
    /// same-URL lookup.
    private var registrationIndex: (
        snapshotAt: Date,
        itemsByID: [UUID: LinkItem],
        idsBySameURLKey: [String: [UUID]])?
    /// Normalised registered-URL key per
    /// registration, remembered against the exact
    /// URL string it was parsed from, so finding
    /// same-URL siblings from the database's
    /// current rows parses only URLs that changed.
    private var parsedRegisteredURLKeys:
        [UUID: (urlString: String, key: String?)] = [:]
    /// Parsed episode lists by registration ID,
    /// cleared when any list changes or the
    /// registration snapshot is reloaded.
    private var parsedEpisodeListCache:
        [String: [URL]] = [:]
    /// Normalised page keys of the parsed
    /// episode lists above, beside them, so
    /// asking whether a page is in the list
    /// (judgement material) does not
    /// re-normalise every episode URL of the
    /// work on every judgement. Cleared with
    /// the parsed lists.
    private var parsedEpisodeListKeysCache:
        [String: [String]] = [:]
    /// Normalised page keys of one site's held
    /// chains, remembered against that site's
    /// chain version: recording a relation
    /// merges into the chains without
    /// re-normalising every episode URL the
    /// work already holds, and a relation that
    /// already stands is recognised from the
    /// remembered keys alone. One entry per
    /// site, replaced when its chains change
    /// through an entrance that did not carry
    /// the keys with it.
    private struct ChainKeysCacheEntry {
        var version: Int
        /// Whether the held chains already stand
        /// in merged form, so a segment that
        /// already stands adjacently in them
        /// changes nothing and the merge itself
        /// can be skipped.
        var isMergedForm: Bool
        var keysBySegment: [[String]]
        /// Page key -> (segment, position) of its
        /// first standing place in the chains.
        var positionByKey: [String: (Int, Int)]
    }
    private var chainKeysCache:
        [String: ChainKeysCacheEntry] = [:]
    /// Next-page map from the recorded
    /// relations, remembered per registration
    /// against the stamp it was built under
    /// (the same-URL group's chain versions,
    /// contents pages and the saved-pages
    /// version). Walking saved pages asks for
    /// the next page at every step; rebuilding
    /// the map there re-read every saved
    /// page's record and re-merged the whole
    /// chain per step, so one step cost the
    /// whole work. Any save, deletion or
    /// relation change moves the stamp and
    /// the map is built afresh.
    private var nextEpisodeURLsCache:
        [String: (stamp: String,
                  map: [String: URL])] = [:]
    /// Running unified update checks by site and
    /// checked page, so the same episode is never
    /// checked twice at once: a second entrance
    /// (display, manual update, background) joins
    /// the running check instead of fetching the
    /// same page again.
    private struct RunningUpdateCheck {
        var id: UUID
        var generation: Int
        var task: Task<NovelUpdateCheckOutcome, Never>
        var startedAt: Date
        var deadline: Date?
        /// Entrances sharing this one fetch. A
        /// stopped entrance cancels the fetch only
        /// when it is the last participant; while
        /// another entrance still waits on the
        /// same page, the fetch continues for it.
        var participants: Set<UUID>
    }
    private var updateCheckTasks:
        [String: RunningUpdateCheck] = [:]
    /// Update judgements already fetched and
    /// queued for extraction, by site and checked
    /// page. Site access is over for these; a
    /// second entrance for the same page joins
    /// the queued judgement instead of fetching
    /// the page again, and returns at once as
    /// 判定待ち.
    private var pendingUpdateJudgements:
        [String: UUID] = [:]
    /// What is carried from the update check's
    /// fetch to its queued half, by extraction
    /// job: only the page HTML's fingerprint
    /// already calculated there, so the queued
    /// half does not hash the HTML again for
    /// the changed-or-not judgement or the
    /// changed page's save. The HTML itself
    /// and the login judgement over it are
    /// not carried: retaining the HTML would
    /// hold a page body in memory for every
    /// queued job, so the queued half's
    /// preparation still takes the HTML out
    /// of the staged archive and judges login
    /// over it, as it does for a job that
    /// outlived the process (which simply
    /// calculates the fingerprint there too).
    /// Memory only.
    struct CarriedFetchedPageJudgement {
        var pageURL: URL
        var htmlFingerprint:
            PageArchiveStore.ContentFingerprint
    }
    private var carriedFetchedPageJudgements:
        [UUID: CarriedFetchedPageJudgement] = [:]
    /// Generation per site and checked page,
    /// bumped when a check for that page starts:
    /// an older check that finishes late must not
    /// save over the newer check's result. A
    /// check for a different page of the same
    /// work does not supersede a queued
    /// judgement for this page.
    private var updateCheckGenerations:
        [String: Int] = [:]

    func clearPendingUpdateJudgements(
        notIn presentJobIDs: Set<UUID>
    ) {
        pendingUpdateJudgements =
            pendingUpdateJudgements.filter {
                presentJobIDs.contains($0.value)
            }
        carriedFetchedPageJudgements =
            carriedFetchedPageJudgements.filter {
                presentJobIDs.contains($0.key)
            }
    }

    /// The queued update judgement for one page,
    /// when it is still in the extraction queue.
    /// Prefetch uses it only where its next step
    /// depends on that judgement's save.
    func pendingUpdateJudgementJobID(
        itemID: UUID, pageURL: URL
    ) -> UUID? {
        let key = itemID.uuidString + "|"
            + PageArchiveStore.normalizedURLKey(
                pageURL)
        if let jobID = pendingUpdateJudgements[key] {
            // The job file must still be readable,
            // not merely present by name: an
            // unreadable job can never decide this
            // page, and joining it forever would
            // make every later update end as
            // 判定待ち without fetching. Dropping
            // only this registration lets the next
            // check fetch again; the unreadable
            // file, saved page and body text stay.
            if NovelExtractionQueueStore
                .updateCheckJob(
                    siteID: itemID, targetURL: pageURL)?
                .id == jobID {
                return jobID
            }
            pendingUpdateJudgements[key] = nil
            PageDiagnostic.record(
                "抽出キュー 判定待ち登録を自己回復 理由=ジョブを読めない")
        }
        // A judgement queued before this process
        // started (app exit, background run) is
        // still in the store; joining it avoids
        // fetching the same page again.
        guard let job = NovelExtractionQueueStore
            .updateCheckJob(
                siteID: itemID, targetURL: pageURL)
        else { return nil }
        pendingUpdateJudgements[key] = job.id
        return job.id
    }
    /// When a display acquisition (opening or
    /// moving to an unsaved episode, an explicit
    /// re-fetch) last fetched and saved a page of
    /// this site. That fetch is the acquisition
    /// itself, so a display entrance right after
    /// it does not fetch the same episode again
    /// as an update check.
    private var lastDisplayAcquisitionByItem:
        [UUID: Date] = [:]

    func noteDisplayAcquisition(itemID: UUID) {
        lastDisplayAcquisitionByItem[itemID] = Date()
    }

    /// Applied by the owner of LinkItem when the base
    /// page must move without a return channel (moving
    /// before the base page with 前へ). The owner writes
    /// newBaseURL into urlString and newBaseEpisode into
    /// baseEpisode, deleting nothing. Manual moves and
    /// read-page deletion hand the request / result to
    /// the UI instead, which applies it the same way.
    var onBasePageChangeRequested:
        ((NovelBaseChangeRequest) -> Void)?

    /// Asks the owner to move the base page. The UI
    /// confirms manual moves before calling this;
    /// read-page deletion and moving before the base
    /// page need no extra confirmation. Returns false
    /// when no owner is wired up, so callers do not
    /// pretend the base moved.
    @discardableResult
    func requestBasePageChange(
        item: LinkItem, newBaseURL: URL,
        newBaseEpisode: Int,
        reason: NovelBaseChangeReason
    ) -> Bool {
        guard newBaseEpisode >= 1,
              let onBasePageChangeRequested else { return false }
        onBasePageChangeRequested(NovelBaseChangeRequest(
            itemID: item.id, newBaseURL: newBaseURL,
            newBaseEpisode: newBaseEpisode, reason: reason))
        return true
    }

    /// The registered URL itself is the base page
    /// (基準ページURL), at first the first episode.
    func baseURL(for item: LinkItem) -> URL? { item.url }

    /// Which episode the base page is. Unregistered
    /// means the first episode.
    func baseEpisode(for item: LinkItem) -> Int {
        max(1, item.baseEpisode ?? 1)
    }

    /// 続き位置のURLは未確定かどうか, the one
    /// judgement every entrance shares: the
    /// episode is known but its page URL is not.
    /// True when the progress record carries the
    /// undetermined mark, and also for a record
    /// imported before the mark existed whose
    /// reading URL (or anchor) is the base page
    /// URL while its episode differs from the
    /// base page's episode — one URL cannot be
    /// two episodes, so that record names no
    /// page. Such records are never rewritten by
    /// a conversion; they are only judged here,
    /// and the update check walking from a known
    /// page is what decides the URL.
    func readingURLUndetermined(
        for item: LinkItem
    ) -> Bool {
        guard let progress = progress(for: item)
        else { return false }
        return readingURLUndetermined(
            progress: progress, for: item)
    }

    func readingURLUndetermined(
        progress: NovelProgress, for item: LinkItem
    ) -> Bool {
        if progress.readingURLUndetermined == true {
            return true
        }
        guard let base = baseURL(for: item) else {
            return false
        }
        let baseKey = PageArchiveStore
            .normalizedURLKey(base)
        let baseEpisode = baseEpisode(for: item)
        if let episode = progress.currentEpisode,
           episode != baseEpisode,
           let url = URL(string: progress.urlString),
           PageArchiveStore.normalizedURLKey(url)
               == baseKey {
            return true
        }
        if let anchorEpisode = progress.anchorEpisode,
           anchorEpisode != baseEpisode,
           let anchorURLString =
               progress.anchorURLString,
           let anchorURL = URL(
               string: anchorURLString),
           PageArchiveStore.normalizedURLKey(
               anchorURL) == baseKey {
            return true
        }
        return false
    }

    /// Whether an anchor record may seed episode
    /// numbering / name its episode: never when
    /// the reading URL is undetermined, because
    /// the anchor then either does not exist or
    /// is the contradictory base-page record.
    private func usableAnchor(
        progress: NovelProgress, for item: LinkItem
    ) -> (url: URL, episode: Int)? {
        guard !readingURLUndetermined(
            progress: progress, for: item),
            let anchorURLString =
                progress.anchorURLString,
            let anchorEpisode = progress.anchorEpisode,
            anchorEpisode >= 1,
            let anchorURL = URL(
                string: anchorURLString)
        else { return nil }
        return (anchorURL, anchorEpisode)
    }

    /// The contents pages, registered separately (in
    /// the order the user added them) and used for
    /// viewing: never a prefetch / jump entry and
    /// never counted. The one exception is a
    /// contents-only registration (below), whose
    /// first contents page is fetched at update
    /// time to identify the first episode.
    /// Contents pages are never fetched
    /// automatically to follow pagination.
    func contentsURLs(for item: LinkItem) -> [URL] {
        item.contentsURLs
    }

    /// The first contents page, for callers that only
    /// need one (title fetching, existence checks).
    func contentsURL(for item: LinkItem) -> URL? {
        contentsURLs(for: item).first
    }

    func isContentsURL(_ url: URL, for item: LinkItem) -> Bool {
        contentsIndex(of: url, for: item) != nil
    }

    /// Which registered contents page this URL is
    /// (0-based, in registration order), or nil.
    func contentsIndex(
        of url: URL, for item: LinkItem
    ) -> Int? {
        contentsURLs(for: item).firstIndex {
            NovelLinkDetector.isSamePage(url, $0)
        }
    }

    // MARK: - Contents-only registration

    /// The result of resolving a contents-only
    /// registration before an update: the
    /// registration to update (its base page moved
    /// to the first episode when one was found),
    /// and why it could not be resolved when the
    /// registration is known to hold only the
    /// contents page. A fetch failure carries no
    /// message of its own; the update itself
    /// reports the failure as usual.
    struct ContentsOnlyResolution {
        var item: LinkItem
        var failureMessage: String? = nil
        var fetchFailed = false
    }

    private enum ContentsOnlyCandidate {
        /// The base page is itself the first
        /// registered contents page: the user
        /// registered the top / contents page in
        /// both places, so it is known not to be
        /// an episode.
        case explicit(contentsURL: URL)
        /// No contents page is registered and
        /// nothing is read or saved yet: the base
        /// page may be the top / contents page
        /// alone, or the first episode as usual.
        /// Fetching it decides; finding no first
        /// episode there leaves it as the base
        /// episode page, unchanged.
        case implicit(contentsURL: URL)

        var contentsURL: URL {
            switch self {
            case .explicit(let url), .implicit(let url):
                return url
            }
        }
        var isExplicit: Bool {
            if case .explicit = self { return true }
            return false
        }
    }

    private func contentsOnlyCandidate(
        for item: LinkItem
    ) -> ContentsOnlyCandidate? {
        guard isNovel(item), let base = baseURL(for: item)
        else { return nil }
        if let index = contentsIndex(of: base, for: item) {
            // Only the first contents page names the
            // first episode; a later contents page
            // registered as the base page is left
            // alone rather than guessed from.
            return index == 0
                ? .explicit(contentsURL: base) : nil
        }
        guard contentsURLs(for: item).isEmpty,
              (item.baseEpisode ?? 1) == 1,
              progress(for: item) == nil,
              episodeList(for: item.id).isEmpty,
              (episodeChainsByItem[item.id.uuidString]
                  ?? []).isEmpty
        else { return nil }
        // A base page matching the domain's
        // novel-page patterns is an episode page.
        let settings = domainSettings(for: item)
        if !settings.compiledEpisodeRegexPatterns.isEmpty,
           settings.matchesEpisodeRegexPatterns(base) {
            return nil
        }
        // Saved pages beyond the base page itself
        // mean reading already started from an
        // episode base; never reinterpret it.
        let otherSaved = savedEpisodeURLs(for: item)
            .contains {
                !NovelLinkDetector.isSamePage($0, base)
            }
        guard !otherSaved else { return nil }
        return .implicit(contentsURL: base)
    }


    /// The registration as the contents parser
    /// should see it for one contents page: the
    /// page itself (and the page it redirected to)
    /// counted among the contents pages, whether
    /// or not it was registered as one yet. The
    /// one shape both the update-time resolution
    /// and the editor's button judge with.
    private func contentsParseItem(
        _ item: LinkItem, contentsURL: URL,
        pageURL: URL
    ) -> LinkItem {
        var parseItem = item
        var parseContents = contentsURLs(for: item)
        if !parseContents.contains(where: {
            NovelLinkDetector.isSamePage(
                $0, contentsURL)
        }) {
            parseContents.insert(contentsURL, at: 0)
        }
        if !NovelLinkDetector.isSamePage(
            pageURL, contentsURL),
           !parseContents.contains(where: {
               NovelLinkDetector.isSamePage(
                   $0, pageURL)
           }) {
            parseContents.append(pageURL)
        }
        parseItem.setContentsURLStrings(
            parseContents.map(\.absoluteString))
        return parseItem
    }

    /// The first episode one contents page names,
    /// or nil. The judgement is the contents
    /// parser's existing one, with an episode
    /// whose link matches the domain's
    /// first-episode wordings ahead of page order
    /// (see `contentsEpisodeURLs`). An implicit
    /// contents-only candidate needs at least two
    /// episode links before its base page is
    /// reinterpreted as the contents page: one
    /// link under an episode page (a sub-page)
    /// must not move the base. A known contents
    /// page — an explicit registration, or the
    /// editor's button — needs only one.
    private func firstEpisodeURL(
        item: LinkItem, contentsURL: URL,
        pageURL: URL, html: String,
        settings: NovelDomainSettings,
        requireMultiple: Bool
    ) -> URL? {
        let parseItem = contentsParseItem(
            item, contentsURL: contentsURL,
            pageURL: pageURL)
        let episodeURLs = NovelBodyExtractionService
            .contentsEpisodeURLs(
                item: parseItem, pageURL: pageURL,
                html: html, settings: settings,
                store: self)
            .filter {
                !NovelLinkDetector.isSamePage(
                    $0, contentsURL)
                    && !NovelLinkDetector.isSamePage(
                        $0, pageURL)
                    && matchesDomain($0)
                    && !isContentsURL(
                        $0, for: parseItem)
            }
        return requireMultiple
            ? (episodeURLs.count >= 2
                ? episodeURLs.first : nil)
            : episodeURLs.first
    }

    private enum ContentsPageFetchOutcome {
        case saved(html: String, finalURL: URL)
        case failed
        /// The caller no longer needs the page
        /// (another entrance resolved the
        /// registration while waiting for the
        /// domain slot); nothing was fetched.
        case abandoned
    }

    /// Fetches and saves one contents page through
    /// the shared automatic path, under the
    /// domain gate: a 400-or-more response and a
    /// login screen are failures and overwrite
    /// nothing. The one fetch both the update-time
    /// resolution and the editor's button use, so
    /// the page is saved the same way from either
    /// entrance. `stillValid` is re-checked after
    /// the domain slot is taken.
    /// `saveToken` is the clear generation
    /// captured when the caller's operation began;
    /// a caller whose operation is this fetch
    /// itself passes none and it is captured here,
    /// before waiting for the domain slot.
    private func fetchContentsPage(
        item: LinkItem, registeredURL: URL?,
        contentsURL: URL, mode: UpdateMode,
        deadline: Date?,
        priority: NovelFetchPriority,
        savingPage: Bool = true,
        saveToken: PageArchiveStore.SaveToken? = nil,
        stillValid: () -> Bool = { true }
    ) async -> ContentsPageFetchOutcome {
        let saveToken = saveToken
            ?? PageArchiveStore.saveToken()
        guard let host = contentsURL.host else {
            return .failed
        }
        let settings = domainSettings(forHost: host)
        guard let token = await NovelDomainGate.acquire(
            host: host, settings: settings,
            priority: priority, mode: mode,
            deadline: deadline, siteID: item.id,
            accessKind: .contents)
        else { return .failed }
        defer {
            NovelDomainGate.release(
                host: host, token: token)
        }
        guard stillValid() else { return .abandoned }
        let configuredTimeout = TimeInterval(
            priority == .prefetch
                ? TimeoutSettingsStore
                    .parameters(for: mode)
                    .prefetchSeconds
                : TimeoutSettingsStore
                    .parameters(for: mode)
                    .updateCheckSeconds)
        guard let timeout = UpdateDeadline.timeout(
            configured: configuredTimeout,
            deadline: deadline)
        else { return .failed }
        let origin: PageArchiveStore.SaveOrigin =
            priority == .prefetch
            ? .prefetch
            : (priority == .manual
                ? .manual : .autoUpdate)
        let acceptResult = {
            NovelDomainGate.isLeaseValid(
                host: host, token: token)
                && !Task.isCancelled
        }
        if !savingPage {
            // Judgement only, from an unregistered
            // preview's registration screen: the
            // page is fetched and read, never
            // saved or queued for extraction, so
            // cancelling the registration leaves
            // no saved page behind. An error
            // status and a login screen fail the
            // same way as the saving fetch.
            guard let loaded = await PageSaver.load(
                itemID: item.id,
                registeredURL: registeredURL,
                url: contentsURL, timeout: timeout,
                save: false, origin: origin,
                itemOverride: contentsParseItem(
                    item, contentsURL: contentsURL,
                    pageURL: contentsURL),
                saveToken: saveToken,
                deadline: deadline,
                offScreenFetch: true,
                acceptResult: acceptResult)
            else { return .failed }
            if let status = loaded.statusCode,
               UpdateLinkBrokenJudgement
                   .isErrorStatus(status) {
                return .failed
            }
            let loginAssessment = await Task.detached(
                priority: .userInitiated
            ) {
                NovelLinkDetector.loginAssessment(
                    url: loaded.finalURL,
                    html: loaded.html)
            }.value
            if loginAssessment.isLikelyLoginPage {
                return .failed
            }
            return .saved(
                html: loaded.html,
                finalURL: loaded.finalURL)
        }
        let outcome = await AutoPageFetcher.fetchAndSave(
            itemID: item.id,
            registeredURL: registeredURL,
            url: contentsURL, timeout: timeout,
            origin: origin,
            itemOverride: contentsParseItem(
                item, contentsURL: contentsURL,
                pageURL: contentsURL),
            token: saveToken,
            deadline: deadline,
            offScreenFetch: true,
                acceptResult: acceptResult)
        guard case .saved(let loaded) = outcome else {
            return .failed
        }
        return .saved(
            html: loaded.html,
            finalURL: loaded.finalURL)
    }

    /// The editor's 「目次から1話目を設定」 result:
    /// the first episode to put in the base-page
    /// field, or why none could be set. The base
    /// field is never rewritten on failure.
    enum ContentsFirstEpisodeResult {
        case found(URL)
        case failed(String)
    }

    /// Fetches the first contents page named by
    /// the editor's draft registration and reads
    /// its first episode with the same judgement
    /// the update-time resolution uses. The page
    /// is saved under the contents URL as the
    /// registered URL; the editor hands the saved
    /// pages across to the base page when it
    /// saves, so cancelling the editor moves
    /// nothing. Chapter headings and episode
    /// titles are recorded from the fetched page
    /// here, as they are when a contents page is
    /// saved.
    /// The first episode a contents page already
    /// on screen names, judged from its shown HTML
    /// with the same judgement as
    /// 「目次から1話目を設定」. Nothing is fetched
    /// or saved: registering from an unregistered
    /// preview must not leave a saved page behind
    /// when the registration is cancelled.
    func firstEpisodeFromDisplayedContents(
        item: LinkItem, contentsURL: URL,
        pageURL: URL, html: String
    ) -> URL? {
        guard let host = contentsURL.host,
              registeredDomain(forHost: host) != nil
        else { return nil }
        return firstEpisodeURL(
            item: item, contentsURL: contentsURL,
            pageURL: pageURL, html: html,
            settings: domainSettings(forHost: host),
            requireMultiple: false)
    }

    func fetchFirstEpisodeFromContents(
        item: LinkItem, contentsURL: URL,
        savingPage: Bool = true
    ) async -> ContentsFirstEpisodeResult {
        let saveToken = PageArchiveStore.saveToken()
        guard let host = contentsURL.host,
              registeredDomain(forHost: host) != nil
        else {
            return .failed(
                "目次URLのドメインが小説ドメインに"
                + "登録されていません。"
                + "設定でドメインを登録してください。")
        }
        let settings = domainSettings(forHost: host)
        let outcome = await fetchContentsPage(
            item: item, registeredURL: contentsURL,
            contentsURL: contentsURL, mode: .screen,
            deadline: nil, priority: .manual,
            savingPage: savingPage,
            saveToken: saveToken)
        guard case .saved(let html, let finalURL)
            = outcome else {
            PageDiagnostic.record(
                "目次から1話目を設定 結果=取得失敗")
            return .failed(
                "目次ページを取得できませんでした。")
        }
        guard let first = firstEpisodeURL(
            item: item, contentsURL: contentsURL,
            pageURL: finalURL, html: html,
            settings: settings,
            requireMultiple: false)
        else {
            PageDiagnostic.record(
                "目次から1話目を設定 結果=1話目なし")
            return .failed(
                "目次から1話目が見つかりませんでした。"
                + "基準ページURLに1話目を"
                + "登録してください。")
        }
        var recorded = item
        recorded.urlString = first.absoluteString
        recorded.baseEpisode = 1
        var contents = contentsURLs(for: item)
        if !contents.contains(where: {
            NovelLinkDetector.isSamePage(
                $0, contentsURL)
        }) {
            contents.insert(contentsURL, at: 0)
        }
        recorded.setContentsURLStrings(
            contents.map(\.absoluteString))
        if savingPage {
            // The fetched contents page is already
            // saved and its recording queued by that
            // save; queueing again coalesces, and the
            // recording uses the registration as it now
            // stands. Title / heading reflection may
            // lag behind the first-episode resolution.
            // A judgement-only fetch saved nothing,
            // so nothing is queued either.
            NovelExtractionQueue.shared.enqueueSavedPage(
                item: recorded, pageURL: finalURL,
                priority: .normal, forceRetry: true,
                itemOverride: recorded,
                token: saveToken)
        }
        PageDiagnostic.record(
            "目次から1話目を設定 結果=1話目解決")
        return .found(first)
    }

    /// Resolves a contents-only registration at
    /// update time: fetch the contents page (and
    /// save it, like every opened page), read its
    /// first episode link with the existing
    /// contents judgement, and move the base page
    /// to that episode, keeping the contents page
    /// registered as the contents page. From
    /// there the ordinary update check, prefetch,
    /// reading position and episode numbers run
    /// on the first episode exactly as a
    /// registration that named it from the start.
    ///
    /// The link judgement is the contents parser's
    /// existing one (known episode, under the
    /// contents page's own path, or matching the
    /// domain's novel-page patterns), with the
    /// domain's first-episode wordings ahead of
    /// page order. The contents wordings page
    /// inside the contents and the episode-title
    /// markers name titles; neither identifies an
    /// episode link.
    ///
    /// A registration whose base page is already
    /// an episode is returned unchanged and
    /// fetches nothing here. An implicit candidate
    /// whose page names no first episode is the
    /// first episode itself and is also unchanged.
    /// An explicit contents-only registration
    /// whose contents page names no first episode
    /// fails with a message instead of guessing
    /// another page as the base.
    func resolveContentsOnlyRegistration(
        _ item: LinkItem, mode: UpdateMode,
        deadline: Date?,
        priority: NovelFetchPriority,
        saveToken: PageArchiveStore.SaveToken? = nil,
        onFetchStarted: (() -> Void)? = nil
    ) async -> ContentsOnlyResolution {
        let saveToken = saveToken
            ?? PageArchiveStore.saveToken()
        let current = registration(for: item.id) ?? item
        guard let candidate = contentsOnlyCandidate(
            for: current)
        else { return ContentsOnlyResolution(item: current) }
        let contentsURL = candidate.contentsURL
        guard let host = contentsURL.host else {
            return ContentsOnlyResolution(
                item: current, fetchFailed: true)
        }
        let settings = domainSettings(forHost: host)
        func firstEpisode(
            html: String, pageURL: URL
        ) -> URL? {
            firstEpisodeURL(
                item: current,
                contentsURL: contentsURL,
                pageURL: pageURL, html: html,
                settings: settings,
                requireMultiple: !candidate.isExplicit)
        }
        func finish(
            firstEpisode: URL, html: String,
            pageURL: URL
        ) -> ContentsOnlyResolution {
            let updated = applyContentsOnlyRegistration(
                current, firstEpisode: firstEpisode,
                contentsURL: contentsURL)
            if !candidate.isExplicit {
                // The page was saved before it was
                // registered as the contents page,
                // so its chapter headings and
                // episode titles were not recorded
                // then; record them now.
                NovelExtractionQueue.shared
                    .enqueueSavedPage(
                        item: updated, pageURL: pageURL,
                        priority: .normal,
                        forceRetry: true,
                        itemOverride: updated,
                        token: saveToken)
            }
            noteSavedPagesChanged(for: updated)
            PageDiagnostic.record(
                "目次だけ登録 結果=1話目解決")
            return ContentsOnlyResolution(item: updated)
        }
        // A held saved copy decides without another
        // fetch: a contents page already saved
        // names its first episode from the copy,
        // and an implicit candidate whose saved
        // page names none is the first episode
        // itself, so later updates never fetch it
        // twice. Only an explicit contents page
        // whose copy names no first episode is
        // fetched again, in case the first episode
        // has been posted since.
        if let savedHTML = PageArchiveStore.savedHTML(
            itemID: current.id,
            registeredURL: current.url,
            pageURL: contentsURL) {
            if let first = firstEpisode(
                html: savedHTML, pageURL: contentsURL) {
                return finish(
                    firstEpisode: first, html: savedHTML,
                    pageURL: contentsURL)
            }
            if !candidate.isExplicit {
                return ContentsOnlyResolution(item: current)
            }
        } else if !candidate.isExplicit,
                  PageArchiveStore.loadNovelText(
                      itemID: current.id,
                      registeredURL: current.url,
                      pageURL: contentsURL) != nil {
            // Body text held with no page data: an
            // episode page, not the contents.
            return ContentsOnlyResolution(item: current)
        }
        // Another entrance may have resolved this
        // registration while this one waited for
        // the domain slot; the fetch re-checks
        // before loading anything.
        onFetchStarted?()
        let outcome = await fetchContentsPage(
            item: current, registeredURL: current.url,
            contentsURL: contentsURL, mode: mode,
            deadline: deadline, priority: priority,
            saveToken: saveToken,
            stillValid: { [self] in
                guard let latest = contentsOnlyCandidate(
                    for: registration(for: item.id)
                        ?? current)
                else { return false }
                return NovelLinkDetector.isSamePage(
                    latest.contentsURL, contentsURL)
            })
        switch outcome {
        case .abandoned:
            return ContentsOnlyResolution(
                item: registration(for: item.id)
                    ?? current)
        case .failed:
            PageDiagnostic.record(
                "目次だけ登録 結果=取得失敗")
            return ContentsOnlyResolution(
                item: current,
                failureMessage: candidate.isExplicit
                    ? "目次ページを取得できませんでした。"
                    : nil,
                fetchFailed: true)
        case .saved(let loadedHTML, let loadedURL):
            guard let first = firstEpisode(
                html: loadedHTML, pageURL: loadedURL)
            else {
                if candidate.isExplicit {
                    PageDiagnostic.record(
                        "目次だけ登録 結果=1話目なし")
                    return ContentsOnlyResolution(
                        item: current,
                        failureMessage:
                            "目次から1話目が見つかりませんでした。"
                            + "基準ページURLに1話目を登録してください。")
                }
                return ContentsOnlyResolution(item: current)
            }
            return finish(
                firstEpisode: first, html: loadedHTML,
                pageURL: loadedURL)
        }
    }

    /// Moves a contents-only registration's base
    /// page to its first episode, keeping the
    /// contents page registered. The registration
    /// owner applies it when wired up (saved
    /// pages carried across, numbers rewritten);
    /// a background update with no owner applies
    /// the same change to the database directly
    /// and tells the foreground to reload, so the
    /// resolution does not depend on the list
    /// screen having appeared.
    private func applyContentsOnlyRegistration(
        _ item: LinkItem, firstEpisode: URL,
        contentsURL: URL
    ) -> LinkItem {
        var updated = item
        updated.urlString = firstEpisode.absoluteString
        updated.baseEpisode = 1
        var contents = contentsURLs(for: item)
        if !contents.contains(where: {
            NovelLinkDetector.isSamePage($0, contentsURL)
        }) {
            contents.insert(contentsURL, at: 0)
        }
        updated.setContentsURLStrings(
            contents.map(\.absoluteString))
        if let onBasePageChangeRequested {
            onBasePageChangeRequested(
                NovelBaseChangeRequest(
                    itemID: item.id,
                    newBaseURL: firstEpisode,
                    newBaseEpisode: 1,
                    reason: .contentsOnlyFirstEpisode,
                    contentsURLStrings: updated
                        .registeredContentsURLStrings))
        } else {
            if let oldURL = item.url,
               !PageArchiveStore.transferSavedPages(
                    itemID: item.id,
                    fromRegisteredURL: oldURL,
                    toRegisteredURL: firstEpisode) {
                // The saved pages or their owners /
                // catalogue records could not be
                // handed over: moving the
                // registration anyway would orphan
                // them under the old base page.
                // Keep the registration as it is;
                // the next resolution retries.
                PageDiagnostic.record(
                    "目次だけ登録 結果=引き継ぎ失敗")
                return item
            }
            try? CoreDatabase.transaction {
                var data = CoreDatabase.loadLinkData()
                guard data.hasData else { return }
                if let index = data.items.firstIndex(
                    where: { $0.id == item.id }) {
                    data.items[index].urlString =
                        updated.urlString
                    data.items[index].baseEpisode = 1
                    data.items[index]
                        .setContentsURLStrings(
                            updated
                                .registeredContentsURLStrings)
                } else if let index = data
                    .deletionPendingItems.firstIndex(
                        where: { $0.id == item.id }) {
                    data.deletionPendingItems[index]
                        .urlString = updated.urlString
                    data.deletionPendingItems[index]
                        .baseEpisode = 1
                    data.deletionPendingItems[index]
                        .setContentsURLStrings(
                            updated
                                .registeredContentsURLStrings)
                } else {
                    return
                }
                CoreDatabase.saveLinkData(data)
            }
            NotificationCenter.default.post(
                name: Notification.Name(
                    "pocketLink.notificationsChanged"),
                object: nil)
        }
        groupCache = nil
        refreshEpisodeNumbers(
            for: updated, recordsPageIncrease: false)
        return registration(for: item.id) ?? updated
    }

    /// Copies reading position, remembered total,
    /// episode list and previous/next chains from one
    /// registration to another (duplication). Saved
    /// pages are shared, so they are not copied.
    func duplicateProgress(from sourceID: UUID, to targetID: UUID) {
        mutateNovelData(keys: [targetID.uuidString]) {
        updateNovelData(siteIDs: [targetID]) {
            progressByItem[targetID.uuidString] =
                progressByItem[sourceID.uuidString]
            episodeListsByItem[targetID.uuidString] =
                episodeListsByItem[sourceID.uuidString]
            episodeChainsByItem[targetID.uuidString] =
                episodeChainsByItem[sourceID.uuidString]
            episodeChainStartsByItem[targetID.uuidString] =
                episodeChainStartsByItem[sourceID.uuidString]
            episodeChainEndsByItem[targetID.uuidString] =
                episodeChainEndsByItem[sourceID.uuidString]
        }
        }
        CoreDatabase.copyNovelContentsRecords(
            from: sourceID, to: targetID)
        if let target = registration(for: targetID) {
            refreshEpisodeNumbers(
                for: target, recordsPageIncrease: false)
        }
    }

    /// Saved pages changed through a caller that knows
    /// the registration: refresh that site's held
    /// numbers (and its same-URL registrations') right
    /// away. Callers without a registration only bump
    /// the version; the archive store's own signal
    /// (`handleSavedPagesChanged`) refreshes the
    /// numbers for every entrance, including those.
    /// Whether a numbers refresh may stamp a site's
    /// page-increase date. `numbersChange` is an
    /// entrance that can learn a larger total /
    /// furthest saved episode (acquisition, unified
    /// check, prefetch, contents, movement): it
    /// stamps only against a held numbers row, so
    /// merely counting a site for the first time
    /// (opening it after an upgrade, a restore, a
    /// domain change) never invents an increase.
    /// `savedPageIncrease` is the archive store's
    /// signal that a fetched page was first saved:
    /// with no held row yet, that save itself is the
    /// increase the date records.
    private enum PageIncreaseRecord {
        case none
        case numbersChange
        case savedPageIncrease(Set<UUID>)

        /// The stronger of two requests waiting for
        /// the same counting: a first-save signal is
        /// never weakened by a plain numbers-change
        /// request that coalesces with it, and the
        /// first-saved site IDs accumulate.
        func merged(
            with other: PageIncreaseRecord
        ) -> PageIncreaseRecord {
            switch (self, other) {
            case (.savedPageIncrease(let lhs),
                  .savedPageIncrease(let rhs)):
                return .savedPageIncrease(
                    lhs.union(rhs))
            case (.savedPageIncrease, _):
                return self
            case (_, .savedPageIncrease):
                return other
            case (.numbersChange, _), (_, .numbersChange):
                return .numbersChange
            case (.none, .none):
                return .none
            }
        }
    }

    /// One waiting refresh request. `item` is the
    /// registration as the caller holds it (a
    /// just-edited base page is counted as passed,
    /// not read back); nil loads the current row
    /// by ID when the request is counted.
    /// `requestedAt` is when the change was
    /// learned, which is the date a page increase
    /// earned here is stamped with.
    private struct PendingEpisodeNumbersRefresh {
        var item: LinkItem?
        var record: PageIncreaseRecord
        var requestedAt: Date
    }

    func noteSavedPagesChanged(
        for item: LinkItem? = nil,
        refreshNumbers: Bool = true
    ) {
        savedPagesVersion += 1
        savedPagesChangedSubject.send(
            item.map { [$0.id] })
        if let item, refreshNumbers {
            refreshEpisodeNumbers(for: item)
        }
    }

    // MARK: - Held episode numbers

    /// The numbers the list / card rows and the novel
    /// bar read. A plain dictionary lookup: drawing or
    /// scrolling the list never counts, never reads
    /// the database and never touches saved-page
    /// files. Nil until a save, a read or another
    /// change writes the row. A refresh request
    /// still waiting to be counted is not forced
    /// here, so drawing never writes; it lands at
    /// the end of the work that asked for it, or on
    /// the next main-actor turn.
    func heldEpisodeNumbers(
        for item: LinkItem
    ) -> NovelEpisodeNumbersRecord? {
        episodeNumbersByItem[item.id.uuidString]
    }

    /// Opens a scope in which one site's refresh
    /// requests, novel-data saves and numbers
    /// writes wait and are settled together at
    /// `endEpisodeNumbersBatch`: one fetched
    /// episode (its relation records, its save
    /// signal, its remembered-total note) counts
    /// and writes once, at the end, instead of
    /// after every step. Scopes nest per site;
    /// other sites keep flushing on their own.
    /// Every scope must end on every path,
    /// failure included, so the numbers and the
    /// page-increase stamp a failed fetch still
    /// earned are settled rather than left waiting.
    func beginEpisodeNumbersBatch(itemID: UUID) {
        episodeNumbersBatchDepthByItem[itemID, default: 0]
            += 1
    }

    func endEpisodeNumbersBatch(itemID: UUID) {
        let depth =
            (episodeNumbersBatchDepthByItem[itemID] ?? 1)
            - 1
        if depth > 0 {
            episodeNumbersBatchDepthByItem[itemID] = depth
            return
        }
        episodeNumbersBatchDepthByItem[itemID] = nil
        flushPendingEpisodeNumbers(for: itemID)
        // Work for other sites that waited behind
        // this scope's novel-data save goes now too.
        schedulePendingWorkFlush()
    }

    private func isInEpisodeNumbersBatch(
        _ itemID: UUID
    ) -> Bool {
        (episodeNumbersBatchDepthByItem[itemID] ?? 0) > 0
    }

    /// Asks for the waiting work to settle on the
    /// next main-actor turn: refresh requests
    /// outside a batch scope, dirty novel data and
    /// unwritten numbers. A burst of requests in
    /// one turn (a relation record, a
    /// remembered-total note and a saved-pages
    /// note for the same page) therefore counts
    /// and writes once. The flush is an
    /// unstructured task, so cancelling the work
    /// that asked does not cancel the settling.
    private func schedulePendingWorkFlush() {
        guard !pendingWorkFlushScheduled else { return }
        let hasRefresh =
            pendingEpisodeNumbersRefreshes.keys.contains {
                !isInEpisodeNumbersBatch($0)
            }
            || pendingOrdinaryPageIncreaseStamps.keys
                .contains {
                    !isInEpisodeNumbersBatch($0)
                }
        let hasNovelData = !novelDataDirtyKeys.isEmpty
            && episodeNumbersBatchDepthByItem.isEmpty
        let hasNumberWrites =
            !pendingEpisodeNumberWrites.isEmpty
            && episodeNumbersBatchDepthByItem.isEmpty
        guard hasRefresh || hasNovelData
            || hasNumberWrites else { return }
        pendingWorkFlushScheduled = true
        Task { @MainActor in
            self.pendingWorkFlushScheduled = false
            self.flushPendingWork()
        }
    }

    /// Settles waiting work that no batch scope is
    /// holding: counts the waiting refreshes, then
    /// writes the dirty novel data and any numbers
    /// still unwritten.
    private func flushPendingWork() {
        flushPendingEpisodeNumbers()
        if episodeNumbersBatchDepthByItem.isEmpty {
            saveNovelData()
            flushEpisodeNumberWrites()
        }
    }

    /// Counts waiting refresh requests now: the
    /// named site's (with its same-URL
    /// registrations, whose waiting requests merge
    /// into the same counting), or every site's
    /// that no batch scope holds. `force` counts
    /// even inside a batch scope, for the entrances
    /// that replace the underlying data (a reload,
    /// an import, a full recount) and must not
    /// leave a first-save stamp behind.
    func flushPendingEpisodeNumbers(
        for itemID: UUID? = nil, force: Bool = false
    ) {
        let entryIDs: Set<UUID>
        if let itemID {
            entryIDs = [itemID]
        } else if force {
            entryIDs = Set(
                pendingEpisodeNumbersRefreshes.keys)
                .union(
                    pendingOrdinaryPageIncreaseStamps.keys)
        } else {
            entryIDs = Set(
                pendingEpisodeNumbersRefreshes.keys
                    .filter {
                        !isInEpisodeNumbersBatch($0)
                    })
                .union(
                    pendingOrdinaryPageIncreaseStamps.keys
                        .filter {
                            !isInEpisodeNumbersBatch($0)
                        })
        }
        guard !entryIDs.isEmpty else { return }
        MainStallDiagnostic.note("再計算")
        var entries:
            [UUID: PendingEpisodeNumbersRefresh] = [:]
        for id in entryIDs {
            if let entry =
                pendingEpisodeNumbersRefreshes
                    .removeValue(forKey: id) {
                entries[id] = entry
            }
        }
        var ordinaryStamps: [UUID: Date] = [:]
        for id in entryIDs {
            if let date =
                pendingOrdinaryPageIncreaseStamps
                    .removeValue(forKey: id) {
                ordinaryStamps[id] = date
            }
        }
        // Expand each request to its same-URL
        // cluster. A waiting request for a sibling
        // joins the same counting with its record
        // merged in, so the cluster counts once
        // however many of its registrations asked.
        var clusters:
            [String: (items: [LinkItem],
                      record: PageIncreaseRecord,
                      requestedAt: Date)] = [:]
        var clusterOrder: [String] = []
        for id in entryIDs {
            let entry = entries[id]
            let item = entry?.item
                ?? CoreDatabase.loadSites(ids: [id]).first
            guard let item else {
                // No such registration any more
                // (deleted): its held numbers go
                // with it, and there is no row left
                // to stamp.
                storeEpisodeNumbers(nil, for: id)
                ordinaryStamps[id] = nil
                continue
            }
            var group = [item]
            if let key = SameURLSiteGroup.key(for: item) {
                let siblingIDs = siblingSiteIDs(
                    forSameURLKeys: [key],
                    excluding: [item.id])
                group += CoreDatabase.loadSites(
                    ids: siblingIDs)
            }
            let clusterKey = SameURLSiteGroup.key(for: item)
                ?? "id:" + item.id.uuidString
            var record = entry?.record ?? .none
            var requestedAt = entry?.requestedAt ?? Date()
            for registration in group
            where registration.id != id {
                if let siblingEntry =
                    pendingEpisodeNumbersRefreshes
                        .removeValue(
                            forKey: registration.id) {
                    record = record.merged(
                        with: siblingEntry.record)
                    requestedAt = max(
                        requestedAt,
                        siblingEntry.requestedAt)
                }
                if let stampDate =
                    pendingOrdinaryPageIncreaseStamps
                        .removeValue(
                            forKey: registration.id),
                   ordinaryStamps[registration.id] == nil {
                    ordinaryStamps[registration.id] =
                        stampDate
                }
            }
            if var cluster = clusters[clusterKey] {
                let known = Set(cluster.items.map(\.id))
                cluster.items += group.filter {
                    !known.contains($0.id)
                }
                cluster.record = cluster.record.merged(
                    with: record)
                cluster.requestedAt = max(
                    cluster.requestedAt, requestedAt)
                clusters[clusterKey] = cluster
            } else {
                clusters[clusterKey] = (
                    items: group, record: record,
                    requestedAt: requestedAt)
                clusterOrder.append(clusterKey)
            }
        }
        // Ordinary sites stamp from the first-save
        // signal alone; novel sites stamp inside
        // the counting below, only when a figure
        // actually rose.
        var stampsByDate: [Date: Set<UUID>] = [:]
        for (id, date) in ordinaryStamps {
            stampsByDate[date, default: []].insert(id)
        }
        for (date, ids) in stampsByDate {
            stampPageIncrease(ids: ids, at: date)
        }
        for clusterKey in clusterOrder {
            guard let cluster = clusters[clusterKey]
            else { continue }
            refreshEpisodeNumbers(
                group: cluster.items,
                record: cluster.record,
                requestedAt: cluster.requestedAt)
        }
        flushEpisodeNumberWrites()
        if episodeNumbersBatchDepthByItem.isEmpty {
            saveNovelData()
        }
    }

    private func scheduleEpisodeNumbersRefresh(
        item: LinkItem?, itemID: UUID,
        record: PageIncreaseRecord
    ) {
        if var pending =
            pendingEpisodeNumbersRefreshes[itemID] {
            if let item { pending.item = item }
            pending.record = pending.record.merged(
                with: record)
            pending.requestedAt = max(
                pending.requestedAt, Date())
            pendingEpisodeNumbersRefreshes[itemID] =
                pending
        } else {
            pendingEpisodeNumbersRefreshes[itemID] =
                PendingEpisodeNumbersRefresh(
                    item: item, record: record,
                    requestedAt: Date())
        }
        schedulePendingWorkFlush()
    }

    /// The archive store's change signal: only the
    /// changed sites' numbers are reloaded and
    /// rewritten (their same-URL registrations share
    /// the saved pages, so they are included), never
    /// the whole list. Nil means every site may have
    /// changed (all-pages clear, replace restore).
    /// Each saved page signals separately, so during
    /// prefetch the row's total / furthest saved /
    /// difference move one episode at a time: the
    /// request waits only for the rest of that
    /// episode's own steps, never for later pages.
    func handleSavedPagesChanged(
        _ ids: Set<UUID>?,
        increasedSiteIDs: Set<UUID> = [],
        recordsPageIncrease: Bool = true,
        checkedSiteIDs: Set<UUID> = [],
        checkedAt: Date? = nil
    ) {
        savedPagesVersion += 1
        savedPagesChangedSubject.send(ids)
        // A page an update entrance saved
        // stamps the last-checked date at
        // once, before the numbers counting
        // below: the stamp is already earned,
        // and stopping or failing the rest
        // of the update must not lose it.
        if !checkedSiteIDs.isEmpty,
           let checkedAt {
            stampLastChecked(
                ids: checkedSiteIDs, at: checkedAt)
        }
        guard let ids else {
            refreshAllEpisodeNumbers()
            return
        }
        if recordsPageIncrease,
           !increasedSiteIDs.isEmpty {
            // An ordinary site has no total /
            // furthest figures: a newly fetched
            // page first saved is its page
            // increase. Which of the increased
            // sites are ordinary is judged from
            // their current rows here, as before;
            // a novel site stamps inside the
            // counting, only when its total or
            // furthest saved episode actually rose,
            // so saving a contents page alone does
            // not count.
            let increasedItems = CoreDatabase.loadSites(
                ids: increasedSiteIDs)
            let now = Date()
            for item in increasedItems
            where !isNovel(item) {
                pendingOrdinaryPageIncreaseStamps[item.id]
                    = max(
                        pendingOrdinaryPageIncreaseStamps[
                            item.id] ?? .distantPast,
                        now)
            }
        }
        for id in ids {
            scheduleEpisodeNumbersRefresh(
                item: nil, itemID: id,
                record: recordsPageIncrease
                    ? .savedPageIncrease(increasedSiteIDs)
                    : .none)
        }
        schedulePendingWorkFlush()
    }

    /// Asks for one registration's held numbers
    /// (and its same-URL registrations') to be
    /// recounted. The passed registration is taken
    /// as current (a just-edited base page is not
    /// read back from the database); siblings are
    /// loaded by ID only when the counting runs.
    /// The counting itself is coalesced per site
    /// (see `pendingEpisodeNumbersRefreshes`): it
    /// runs at the end of the site's batch scope,
    /// or on the next main-actor turn, and
    /// `flushPendingEpisodeNumbers(for:)` settles
    /// it immediately where a caller reads the
    /// numbers straight after asking.
    func refreshEpisodeNumbers(
        for item: LinkItem,
        recordsPageIncrease: Bool = true
    ) {
        scheduleEpisodeNumbersRefresh(
            item: item, itemID: item.id,
            record: recordsPageIncrease
                ? .numbersChange : .none)
    }

    /// Every registration, for the changes that can
    /// move any site's numbers: the novel domains or
    /// the mode itself changed, a restore, or every
    /// saved page was cleared. Not used for an
    /// ordinary save or read. Runs immediately, as
    /// before; waiting requests settle first so a
    /// first-save stamp they carry is not lost to
    /// the full recount's no-stamp record.
    func refreshAllEpisodeNumbers() {
        flushPendingEpisodeNumbers(force: true)
        let items = allRegistrations(fresh: true)
        let known = Set(items.map(\.id.uuidString))
        for key in Array(episodeNumbersByItem.keys)
        where !known.contains(key) {
            if let id = UUID(uuidString: key) {
                storeEpisodeNumbers(nil, for: id)
            }
        }
        refreshEpisodeNumbers(
            clustersOf: items, record: .none,
            requestedAt: Date())
        flushEpisodeNumberWrites()
        if episodeNumbersBatchDepthByItem.isEmpty {
            saveNovelData()
        }
    }

    /// Same-URL sibling IDs for the given
    /// normalised registered-URL keys, from the
    /// database's current rows. Only the ID and
    /// registered URL of each row are read, and a
    /// URL is parsed and normalised only when its
    /// string changed since it was last seen, so
    /// this no longer parses every registration on
    /// every refresh. (A database-side index on
    /// the normalised key would remove the
    /// remaining per-row lookup; see the report.)
    private func siblingSiteIDs(
        forSameURLKeys keys: Set<String>,
        excluding excluded: Set<UUID>
    ) -> Set<UUID> {
        guard !keys.isEmpty else { return [] }
        let indexed = CoreDatabase.sameURLSiteIDs(
            forNormalizedKeys: keys)
        if !indexed.isEmpty {
            return indexed.subtracting(excluded)
        }
        // Fallback for rows whose normalised key has
        // not been filled yet: the previous scan,
        // parsing only URLs whose string changed.
        let registered = CoreDatabase.siteRegisteredURLs()
        if parsedRegisteredURLKeys.count
            > registered.count {
            parsedRegisteredURLKeys =
                parsedRegisteredURLKeys.filter {
                    registered[$0.key] != nil
                }
        }
        var result: Set<UUID> = []
        for (id, urlString) in registered
        where !excluded.contains(id) {
            let key: String?
            if let cached = parsedRegisteredURLKeys[id],
               cached.urlString == urlString {
                key = cached.key
            } else {
                key = URL(string: urlString).map(
                    PageArchiveStore
                        .normalizedRegisteredURLKey)
                parsedRegisteredURLKeys[id] = (
                    urlString: urlString, key: key)
            }
            if let key, keys.contains(key) {
                result.insert(id)
            }
        }
        return result
    }

    private func refreshEpisodeNumbers(
        clustersOf items: [LinkItem],
        record: PageIncreaseRecord,
        requestedAt: Date
    ) {
        var clusters: [String: [LinkItem]] = [:]
        var clusterOrder: [String] = []
        for item in items {
            let key = SameURLSiteGroup.key(for: item)
                ?? "id:" + item.id.uuidString
            if clusters[key] == nil {
                clusterOrder.append(key)
            }
            clusters[key, default: []].append(item)
        }
        for key in clusterOrder {
            guard let cluster = clusters[key]
            else { continue }
            refreshEpisodeNumbers(
                group: cluster, record: record,
                requestedAt: requestedAt)
        }
    }

    /// Relation segments from the database alone:
    /// the remembered chains plus each saved page's
    /// recorded previous / next from the catalogue.
    /// The one segment shape the held-numbers count
    /// and the saved-episodes contents both number
    /// from, so neither reads saved-page files.
    private func catalogueChainSegments(
        group: [LinkItem],
        entryByKey: [String: SavedPageCatalogEntry],
        contentsKeys: Set<String>
    ) -> [[String]] {
        var rawSegments: [[String]] = []
        for registration in group {
            rawSegments += episodeChainsByItem[
                registration.id.uuidString] ?? []
        }
        for entry in entryByKey.values {
            if contentsKeys.contains(
                entry.normalizedURL) { continue }
            func usable(_ urlString: String?) -> String? {
                guard let urlString,
                      let url = URL(string: urlString),
                      !contentsKeys.contains(
                          PageArchiveStore
                              .normalizedURLKey(url)),
                      PageArchiveStore.normalizedURLKey(url)
                          != entry.normalizedURL
                else { return nil }
                return urlString
            }
            var segment: [String] = []
            if let previous = usable(
                entry.novelPreviousURL) {
                segment.append(previous)
            }
            segment.append(entry.urlString)
            if let next = usable(entry.novelNextURL) {
                segment.append(next)
            }
            if segment.count > 1 {
                rawSegments.append(segment)
            }
        }
        return rawSegments
    }

    /// The group's saved pages from the database
    /// catalogue, keyed by normalised page URL,
    /// with the group's contents-page keys beside
    /// them. The one catalogue read the held
    /// numbers and the saved-episodes contents
    /// share, so neither scans saved-page folders
    /// and the two cannot disagree about which
    /// pages are saved.
    private func catalogueEntries(
        group: [LinkItem]
    ) -> (contentsKeys: Set<String>,
          entryByKey: [String: SavedPageCatalogEntry]) {
        let contentsKeys = Set(group.flatMap {
            contentsURLs(for: $0).map(
                PageArchiveStore.normalizedURLKey)
        })
        var entryByKey: [String: SavedPageCatalogEntry]
            = [:]
        for registration in group {
            for entry in CoreDatabase.savedPageCatalog(
                siteID: registration.id)
            where entryByKey[entry.normalizedURL] == nil {
                entryByKey[entry.normalizedURL] = entry
            }
        }
        return (contentsKeys, entryByKey)
    }

    /// Counts one same-URL group's numbers from the
    /// database catalogue and the remembered chains
    /// and position, and writes each registration's
    /// row. No saved-page folder is scanned and no
    /// metadata file is read: the catalogue rows
    /// carry the title / previous / next recorded at
    /// save time, copied there from the page's record
    /// when it was saved. The counting itself is the
    /// existing one (chain order from the base page,
    /// contents pages excluded, total is the larger
    /// of the remembered total and the furthest
    /// connected saved page); a disconnected segment
    /// is simply not counted, and conflicting
    /// relations make the connected range undecided
    /// exactly as before, never guessed.
    private func refreshEpisodeNumbers(
        group: [LinkItem],
        record: PageIncreaseRecord,
        requestedAt: Date
    ) {
        guard !group.isEmpty else { return }
        MainStallDiagnostic.note("再計算")
        NovelPerformanceCounters
            .recordEpisodeNumbersRecalculation(
                sites: group.count)
        let (contentsKeys, entryByKey) =
            catalogueEntries(group: group)
        let savedKeys = Set(entryByKey.keys)
            .subtracting(contentsKeys)
        let rawSegments = catalogueChainSegments(
            group: group, entryByKey: entryByKey,
            contentsKeys: contentsKeys)
        var pageIncreasedIDs: Set<UUID> = []
        for target in group {
            guard isNovel(target) else {
                storeEpisodeNumbers(nil, for: target.id)
                continue
            }
            let numbers = connectedEpisodeNumbers(
                for: target, rawSegments: rawSegments)
            let connectedSaved = numbers.map { numbers in
                savedKeys.compactMap { numbers[$0] }
                    .sorted()
            }
            let furthest = connectedSaved?.last
            var progress = progress(for: target)
            let unopenedCurrent = progress == nil
                ? connectedSaved?.first(where: {
                    $0 == baseEpisode(for: target)
                })
                : nil
            // An undetermined reading URL names no
            // page: the placeholder is the base
            // page, whose chain number must not
            // stand for the reading episode. The
            // list shows the recorded episode.
            let current = progress.flatMap {
                readingURLUndetermined(
                    progress: $0, for: target)
                    ? $0.currentEpisode : nil
            } ?? progress
                .flatMap { URL(string: $0.urlString) }
                .flatMap {
                    numbers?[PageArchiveStore
                        .normalizedURLKey($0)]
                }
                ?? progress?.currentEpisode
                ?? unopenedCurrent
            // The remembered total rises here, for
            // every entrance alike, to the furthest
            // episode known to exist: a furthest
            // connected saved page (saved successfully),
            // or an episode the reader has actually
            // reached. The reached side matters after
            // saved pages are deleted: the position
            // and total stay (e.g. "3/3(0)"), and
            // reading on to episode 4 must correct the
            // total to 4 even while that page is still
            // unsaved in the contents, instead of
            // leaving "4/3" behind. Only ever raised,
            // and only for a registration that has a
            // reading position, as before.
            let knownReached = [
                furthest,
                progress == nil ? nil : current,
                progress?.maxEpisode
            ].compactMap { $0 }.max()
            if let knownReached, var held = progress,
               knownReached
                   > (held.rememberedTotalEpisodes ?? 0) {
                held.rememberedTotalEpisodes = knownReached
                mutateNovelData(
                    keys: [target.id.uuidString]) {
                    progressByItem[
                        target.id.uuidString] = held
                }
                progress = held
            }
            let remembered =
                progress?.rememberedTotalEpisodes
            let total = [remembered, furthest, knownReached]
                .compactMap { $0 }.max()
            let episodeNumbers = EpisodeNumbers(
                current: current,
                total: (total ?? 0) > 0 ? total : nil,
                furthestSavedConnected: numbers == nil
                    ? nil : (furthest ?? 0))
            let difference: Int
            if let total = episodeNumbers.total {
                let unread = current.map {
                    total - $0
                } ?? 0
                let unsaved = episodeNumbers
                    .furthestSavedConnected
                    .map { total - $0 } ?? 0
                let value = max(unread, unsaved)
                difference = value >= 1 ? value : 0
            } else {
                difference = 0
            }
            let progressText: String?
            if episodeNumbers.total == nil
                || (current == nil && progress == nil) {
                progressText = nil
            } else {
                progressText = episodeNumbers.text
            }
            let numbersRecord = NovelEpisodeNumbersRecord(
                currentEpisode: current,
                totalEpisodes:
                    episodeNumbers.total,
                furthestSavedEpisode: episodeNumbers
                    .furthestSavedConnected,
                difference: difference,
                progressText: progressText)
            // The page-increase date moves only when
            // the known total or the furthest saved
            // episode rose (1/20(10): the 20 or the
            // 10 grew). A deletion lowering the
            // furthest figure, or a total corrected
            // downwards, is not a page increase.
            let previous =
                episodeNumbersByItem[target.id.uuidString]
            let figuresRose =
                (numbersRecord.totalEpisodes ?? 0)
                    > (previous?.totalEpisodes ?? 0)
                || (numbersRecord.furthestSavedEpisode
                        ?? 0)
                    > (previous?.furthestSavedEpisode
                        ?? 0)
            let qualifies: Bool
            switch record {
            case .none:
                qualifies = false
            case .numbersChange:
                qualifies = previous != nil && figuresRose
            case .savedPageIncrease(let increasedIDs):
                qualifies = increasedIDs.contains(target.id)
                    && (previous != nil
                        ? figuresRose
                        : (numbersRecord.totalEpisodes
                                ?? 0) > 0
                            || (numbersRecord
                                    .furthestSavedEpisode
                                    ?? 0) > 0)
            }
            if qualifies {
                pageIncreasedIDs.insert(target.id)
            }
            storeEpisodeNumbers(
                numbersRecord, for: target.id)
        }
        // The numbers land before the stamp they
        // earned, so a stamp never stands without
        // the figures that earned it.
        flushEpisodeNumberWrites()
        if !pageIncreasedIDs.isEmpty {
            stampPageIncrease(
                ids: pageIncreasedIDs, at: requestedAt)
        }
    }

    /// Posted when registrations' page-increase
    /// dates move, carrying only the registrations
    /// that moved and the date they moved to, so
    /// the list can update those rows in place
    /// instead of reloading every store. The
    /// generic `pocketLink.notificationsChanged`
    /// reload is no longer posted for a stamp:
    /// nothing else changed, and reloading moved
    /// rows whose update was still running. A row
    /// held still by the list's sort freeze keeps
    /// its held sort key; only its recorded date
    /// updates, and it takes its new place when
    /// its own update ends, as before.
    static let pageIncreaseNotification =
        Notification.Name("pocketLink.sitePageIncreased")
    /// `userInfo` key holding the `[UUID]` whose
    /// page-increase date moved.
    static let pageIncreaseSiteIDsKey = "siteIDs"
    /// `userInfo` key holding the `Date` those
    /// registrations' dates moved to.
    static let pageIncreaseDateKey = "lastPageIncreasedAt"

    /// Keeps the registration snapshot and its
    /// index in step in place for the named
    /// registrations, instead of dropping the
    /// snapshot and reloading every registration
    /// on the next lookup. The snapshot's age
    /// does not restart.
    private func updateRegistrationSnapshot(
        ids: Set<UUID>,
        mutate: (inout LinkItem) -> Void
    ) {
        if var cache = groupCache {
            for index in cache.items.indices
            where ids.contains(cache.items[index].id) {
                mutate(&cache.items[index])
            }
            groupCache = cache
            if var index = registrationIndex {
                for id in ids {
                    if var item =
                        index.itemsByID[id] {
                        mutate(&item)
                        index.itemsByID[id] = item
                    }
                }
                registrationIndex = index
            }
        }
    }

    /// Stamps the last-checked date on the named
    /// registrations (deletion-pending included,
    /// so same-URL siblings sharing the saved
    /// pages stay in step), through the targeted
    /// metadata entrance, and tells the list to
    /// reflect those rows in place. A stamp
    /// never moves backwards; only the named
    /// rows are read to decide which actually
    /// move, and when none does, nothing is
    /// written and nothing is posted. The one
    /// stamp both the update check's judgement
    /// and a page saved by an update entrance
    /// earn, so the two cannot drift apart.
    /// Returns the registrations that moved.
    @discardableResult
    private func stampLastChecked(
        ids: Set<UUID>, at date: Date
    ) -> Set<UUID> {
        let current = CoreDatabase.loadSites(ids: ids)
        let moving = Set(current.filter {
            date > ($0.lastCheckedAt
                ?? .distantPast)
        }.map(\.id))
        guard !moving.isEmpty else { return [] }
        let changed = CoreDatabase
            .updateSiteCheckMetadata(
                Dictionary(
                    uniqueKeysWithValues:
                        moving.map {
                            ($0,
                             SiteCheckMetadataUpdate(
                                lastCheckedAt:
                                    .set(date),
                                isLinkBroken:
                                    .set(false)))
                        }))
        guard !changed.isEmpty else { return [] }
        updateRegistrationSnapshot(ids: changed) {
            $0.lastCheckedAt = date
            $0.isLinkBroken = false
        }
        NotificationCenter.default.post(
            name: Notification.Name(
                "pocketLink.siteChecked"),
            object: self,
            userInfo: [
                "siteIDs": Array(changed),
                "checkedAt": date
            ])
        return changed
    }

    /// Stamps the page-increase date on the named
    /// registrations (deletion-pending included, so
    /// same-URL siblings stay in step). A stamp never
    /// moves backwards. Only the named rows are
    /// read to decide which actually move; when
    /// none does, nothing is written and nothing
    /// is posted.
    private func stampPageIncrease(
        ids: Set<UUID>, at date: Date
    ) {
        let current = CoreDatabase.loadSites(ids: ids)
        let moving = Set(current.filter {
            date > ($0.lastPageIncreasedAt
                ?? .distantPast)
        }.map(\.id))
        guard !moving.isEmpty else { return }
        let changed = persistPageIncrease(
            ids: moving, at: date)
        guard !changed.isEmpty else { return }
        updateRegistrationSnapshot(ids: changed) {
            $0.lastPageIncreasedAt = date
        }
        NotificationCenter.default.post(
            name: Self.pageIncreaseNotification,
            object: self,
            userInfo: [
                Self.pageIncreaseSiteIDsKey:
                    Array(changed),
                Self.pageIncreaseDateKey: date
            ])
    }

    /// Writes the stamp to the named rows only,
    /// through the targeted-row entrance, and
    /// returns the registrations that actually
    /// moved. No whole-list read or save runs.
    private func persistPageIncrease(
        ids: Set<UUID>, at date: Date
    ) -> Set<UUID> {
        CoreDatabase.stampPageIncrease(
            ids: ids, at: date)
    }

    /// Holds one registration's numbers in memory,
    /// only when they changed, so an unchanged
    /// refresh does not redraw the list row. The
    /// database write waits with the other waiting
    /// writes and lands together at the end of
    /// the refresh (before any stamp), at a batch
    /// scope's end, or on the next main-actor turn.
    private func storeEpisodeNumbers(
        _ record: NovelEpisodeNumbersRecord?,
        for id: UUID
    ) {
        let key = id.uuidString
        guard episodeNumbersByItem[key] != record
        else { return }
        if let record {
            episodeNumbersByItem[key] = record
        } else {
            episodeNumbersByItem.removeValue(forKey: key)
        }
        pendingEpisodeNumberWrites.updateValue(
            record, forKey: id)
        episodeNumbersChangedSubject.send([id])
        schedulePendingWorkFlush()
    }

    /// Writes the waiting held numbers, one row
    /// per registration through the existing
    /// per-site entrance. (A batch entrance
    /// taking the whole dictionary would make
    /// this one transaction; the waiting set is
    /// already exactly its input.)
    private func flushEpisodeNumberWrites() {
        guard !pendingEpisodeNumberWrites.isEmpty
        else { return }
        let writes = pendingEpisodeNumberWrites
        pendingEpisodeNumberWrites = [:]
        for (id, record) in writes {
            CoreDatabase.saveNovelEpisodeNumbers(
                siteID: id, record: record)
        }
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
        let loadedSettings = StoredJSON.load(
            NovelSettings.self, key: Self.settingsKey,
            defaults: .standard) ?? NovelSettings()
        settings = loadedSettings
        settingsObservation =
            NovelSettingsObservation(loadedSettings)
        let novel = CoreDatabase.loadNovelData()
        progressStorage = novel.progressByItem
        episodeListsByItem = novel.episodeListsByItem
        episodeChainsByItem = novel.episodeChainsByItem
        episodeChainStartsByItem =
            novel.episodeChainStartsByItem
        episodeChainEndsByItem = novel.episodeChainEndsByItem
        episodeNumbersByItem =
            CoreDatabase.loadNovelEpisodeNumbers()
        // Saved pages changing through any entrance
        // (save, deletion, extraction, transfer,
        // restore placement) refreshes only the
        // changed sites' numbers, counted from the
        // database catalogue. The handler may be
        // called with the archive lock held and from
        // any thread, so it hops to the main actor;
        // saves in a prefetch are separated by
        // fetches, so each page's refresh lands before
        // the next page and the list row moves one
        // episode at a time.
        PageArchiveStore.savedPagesChangedHandler = {
            change in
            Task { @MainActor in
                NovelStore.shared
                    .handleSavedPagesChanged(
                        change.siteIDs,
                        increasedSiteIDs:
                            change.increasedSiteIDs,
                        checkedSiteIDs:
                            change.checkedSiteIDs,
                        checkedAt: change.checkedAt)
            }
        }
    }

    /// Whether a stored settings value exists but
    /// cannot be read back whole: the value itself
    /// does not decode, or part of it (a per-domain
    /// setting in `domainSettings`, a domain list
    /// element, a written value of the wrong shape)
    /// is dropped or falls back while decoding.
    /// The per-domain wordings, markers and regular
    /// expressions in it are user-made settings:
    /// loading the readable remainder (or the
    /// initial value) must not lead to that being
    /// saved over the stored value, the same rule
    /// the notification settings and the 過ごし方
    /// list follow. A field that is simply absent
    /// (older data) is not unreadable and never
    /// blocks a save. Only an explicit settings
    /// reset or a confirmed restore replacement
    /// may overwrite it.
    static var hasUnreadableStoredSettings: Bool {
        guard let stored = UserDefaults.standard
            .object(forKey: settingsKey)
        else { return false }
        guard let data = stored as? Data else {
            return true
        }
        let collector = DecodeIssueCollector()
        let decoder = JSONDecoder()
        decoder.userInfo[.decodeIssues] = collector
        guard (try? decoder.decode(
            NovelSettings.self, from: data)) != nil
        else { return true }
        return !collector.unreadable.isEmpty
    }

    /// True only while an explicit settings reset
    /// or a confirmed restore replacement is
    /// applying its value, the two entrances that
    /// may replace an unreadable stored value.
    private var replacingUnreadableSettings = false

    private func saveSettings() {
        // Never overwrite a stored value that
        // cannot be read back whole with one built
        // without seeing the unreadable part,
        // unless this save is the explicit reset /
        // confirmed-restore replacement. The
        // in-memory value still applies for this
        // session, as with the notification
        // settings; it just does not replace the
        // stored one.
        guard replacingUnreadableSettings
                || !Self.hasUnreadableStoredSettings
        else { return }
        StoredJSON.save(
            settings, key: Self.settingsKey, defaults: .standard)
    }

    /// The explicit settings reset for the novel
    /// settings: back to the initial value, and
    /// the one ordinary-looking entrance that may
    /// replace a stored value that cannot be read
    /// back. Registered sites, saved pages,
    /// reading positions and totals are not
    /// settings and are untouched.
    func resetSettings() {
        replacingUnreadableSettings = true
        defer { replacingUnreadableSettings = false }
        updateSettings { $0 = .initialForReset }
        // When the in-memory value already was the
        // initial value (an unreadable stored value
        // loaded as exactly that), the update above
        // changed nothing and saved nothing; the
        // reset still replaces the stored value.
        saveSettings()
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
        // Waiting work settles before memory is
        // replaced from the database, so a refresh
        // request's first-save stamp, dirty novel
        // data and unwritten numbers are not
        // discarded by the reload or written back
        // over it afterwards.
        flushPendingEpisodeNumbers(force: true)
        saveNovelData()
        flushEpisodeNumberWrites()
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
        // What was just read back is not dirty.
        novelDataDirtyKeys = []
        let numbers =
            CoreDatabase.loadNovelEpisodeNumbers()
        if episodeNumbersByItem != numbers {
            episodeNumbersByItem = numbers
            episodeNumbersChangedSubject.send(nil)
        }
    }

    /// One novel-data dictionary changed: remember
    /// which registrations actually differ, so a
    /// save writes only for those and an assignment
    /// that changed nothing (a relation record
    /// whose merged chain already stood, a scroll
    /// save landing on the same values) writes
    /// nothing at all. Returns the changed keys.
    /// When the mutating entrance named the
    /// registrations it touched
    /// (`mutateNovelData`), only those are
    /// compared: a single page's relation record
    /// no longer compares every registration's
    /// chains (each a whole work's episode URLs)
    /// to learn that one site changed. A
    /// whole-dictionary replacement names no
    /// hint and compares whole, as before.
    @discardableResult
    private func noteNovelDataChanged<Value: Equatable>(
        kind: NovelDataKind,
        old: [String: Value], new: [String: Value]
    ) -> Set<String> {
        var changed: Set<String> = []
        let keys = novelDataChangeHint
            ?? Set(old.keys).union(new.keys)
        for key in keys where old[key] != new[key] {
            changed.insert(key)
        }
        guard !changed.isEmpty else { return changed }
        for key in changed {
            novelDataVersionByKey[
                kind.rawValue + "|" + key, default: 0] += 1
        }
        novelDataDirtyKeys.formUnion(changed)
        if !suppressNovelSave {
            schedulePendingWorkFlush()
        }
        return changed
    }

    /// Writes the dirty novel data, and nothing
    /// when nothing is dirty. Position, episode
    /// lists and chains are written together, so
    /// the halves can never be saved from
    /// different moments. Never creates the
    /// database before the first-launch flow, and
    /// while the novel unit is protected the dirty
    /// set is kept for a later flush instead of
    /// being dropped.
    ///
    /// Saves only the dirty registrations, row by
    /// row, through the targeted entrance. Called
    /// once per settled piece of work, only when
    /// something actually changed.
    private func saveNovelData() {
        guard !suppressNovelSave,
              !novelDataDirtyKeys.isEmpty,
              !StartupGuard.isProtected("novel"),
              CoreDatabase.databaseExists
                || CoreDatabase.legacyDataExists else { return }
        CoreDatabase.saveNovelData(
            CoreNovelData(
                progressByItem: progressByItem,
                episodeListsByItem: episodeListsByItem,
                episodeChainsByItem: episodeChainsByItem,
                episodeChainStartsByItem:
                    episodeChainStartsByItem,
                episodeChainEndsByItem:
                    episodeChainEndsByItem),
            siteIDs: Set(novelDataDirtyKeys.compactMap(
                UUID.init(uuidString:))))
        novelDataDirtyKeys = []
    }

    /// Settles dirty novel data immediately, for
    /// entrances outside this file that are about
    /// to read the database as the truth (a backup
    /// export, a restore) after changing a
    /// position or a chain through this store.
    func flushNovelData() {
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
        // half-updated pair back. Waiting work for the
        // deleted registrations goes with them, so a
        // later flush cannot write their numbers or
        // stamp back.
        let numbersRemoved = ids.filter {
            episodeNumbersByItem[$0.uuidString] != nil
        }
        suppressNovelSave = true
        mutateNovelData(
            keys: Set(ids.map(\.uuidString))) {
        for id in ids {
            progressByItem.removeValue(forKey: id.uuidString)
            episodeListsByItem.removeValue(forKey: id.uuidString)
            episodeChainsByItem.removeValue(
                forKey: id.uuidString)
            episodeChainStartsByItem.removeValue(
                forKey: id.uuidString)
            episodeChainEndsByItem.removeValue(
                forKey: id.uuidString)
            episodeNumbersByItem.removeValue(
                forKey: id.uuidString)
            novelDataDirtyKeys.remove(id.uuidString)
            pendingEpisodeNumbersRefreshes[id] = nil
            pendingOrdinaryPageIncreaseStamps[id] = nil
            pendingEpisodeNumberWrites[id] = nil
            parsedEpisodeListCache[id.uuidString] = nil
            parsedEpisodeListKeysCache[
                id.uuidString] = nil
            chainKeysCache[id.uuidString] = nil
        }
        }
        suppressNovelSave = false
        if !numbersRemoved.isEmpty {
            episodeNumbersChangedSubject
                .send(numbersRemoved)
        }
    }

    /// Applies a change to both halves, then saves
    /// once — unless every named site is inside a
    /// batch scope, in which case the save waits
    /// and settles with the rest of that episode's
    /// work at the scope's end. A change that
    /// turned out to change nothing saves nothing.
    private func updateNovelData(
        siteIDs: Set<UUID> = [],
        _ change: () -> Void
    ) {
        suppressNovelSave = true
        change()
        suppressNovelSave = false
        if !siteIDs.isEmpty,
           siteIDs.allSatisfy({
               isInEpisodeNumbersBatch($0)
           }) {
            return
        }
        saveNovelData()
    }

    /// Every registration of the same URL as `item`,
    /// archived and deletion-pending included: saved
    /// pages and the total episode count are shared by
    /// the group, while the current position stays per
    /// registration. Answered from the snapshot
    /// index, in snapshot order, exactly as
    /// filtering the snapshot did.
    func sameURLRegistrations(
        for item: LinkItem, fresh: Bool = false
    ) -> [LinkItem] {
        let items = allRegistrations(fresh: fresh)
        guard let key = SameURLSiteGroup.key(for: item)
        else { return [item] }
        guard let index = registrationIndex,
              index.snapshotAt == groupCache?.at
        else {
            return SameURLSiteGroup.registrations(
                of: item, in: items)
        }
        let group = (index.idsBySameURLKey[key] ?? [])
            .compactMap { index.itemsByID[$0] }
        return group.isEmpty ? [item] : group
    }

    private func allRegistrations(fresh: Bool) -> [LinkItem] {
        if !fresh, let groupCache,
           Date().timeIntervalSince(groupCache.at) < 2 {
            if registrationIndex?.snapshotAt
                != groupCache.at {
                rebuildRegistrationIndex(
                    items: groupCache.items,
                    at: groupCache.at)
            }
            return groupCache.items
        }
        let data = CoreDatabase.loadLinkData()
        let items = data.items + data.deletionPendingItems
        let now = Date()
        groupCache = (now, items)
        rebuildRegistrationIndex(items: items, at: now)
        parsedEpisodeListCache = [:]
        parsedEpisodeListKeysCache = [:]
        return items
    }

    /// Builds the same-URL index over one snapshot:
    /// each registration's URL is parsed and
    /// normalised once here, however many lookups
    /// the snapshot then answers.
    private func rebuildRegistrationIndex(
        items: [LinkItem], at date: Date
    ) {
        var itemsByID: [UUID: LinkItem] = [:]
        var idsBySameURLKey: [String: [UUID]] = [:]
        for item in items {
            if itemsByID[item.id] == nil {
                itemsByID[item.id] = item
            }
            if let key = SameURLSiteGroup.key(for: item) {
                idsBySameURLKey[key, default: []]
                    .append(item.id)
            }
        }
        registrationIndex = (
            snapshotAt: date, itemsByID: itemsByID,
            idsBySameURLKey: idsBySameURLKey)
    }

    func registration(for itemID: UUID) -> LinkItem? {
        _ = allRegistrations(fresh: false)
        if let index = registrationIndex,
           index.snapshotAt == groupCache?.at {
            return index.itemsByID[itemID]
        }
        return groupCache?.items.first { $0.id == itemID }
    }

    /// The remembered episode list is shared by same-URL
    /// registrations: the longest list any of them holds
    /// is the work's list.
    func episodeList(for itemID: UUID) -> [URL] {
        // Reloading an expired registration
        // snapshot clears the cache, so a cached
        // list never outlives the snapshot whose
        // same-URL group decided it.
        _ = allRegistrations(fresh: false)
        if let cached =
            parsedEpisodeListCache[itemID.uuidString] {
            return cached
        }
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
        let result = lists.max { $0.count < $1.count } ?? []
        parsedEpisodeListCache[itemID.uuidString] = result
        return result
    }

    func saveEpisodeList(itemID: UUID, urls: [URL]) {
        guard urls.count >= 2 else { return }
        // A short list scanned on an episode page (previous/next
        // links only) must never replace the longer remembered
        // list. Callers must not update the list from the
        // contents page; it is for episode jumps only.
        guard urls.count >= episodeList(for: itemID).count else { return }
        let strings = urls.map(\.absoluteString)
        if episodeListsByItem[itemID.uuidString] != strings {
            mutateNovelData(keys: [itemID.uuidString]) {
                episodeListsByItem[
                    itemID.uuidString] = strings
            }
        }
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
    static func chainKey(of string: String) -> String {
        URL(string: string).map(
            PageArchiveStore.normalizedPageKey) ?? string
    }

    static func mergedChains(
        _ segments: [[String]]
    ) -> [[String]] {
        mergedChainsWithKeys(
            segments,
            keysBySegment: segments.map {
                $0.map(chainKey(of:))
            }).chains
    }

    /// The same merge, with the segments' page
    /// keys already known and the merged
    /// segments' keys returned beside them, so
    /// recording one relation into a work's
    /// held chains neither re-normalises every
    /// episode URL the work holds nor loses the
    /// keys for the next record. One merge body
    /// either way, so the two entrances cannot
    /// drift apart.
    static func mergedChainsWithKeys(
        _ segments: [[String]],
        keysBySegment: [[String]]
    ) -> (chains: [[String]],
          keysBySegment: [[String]]) {
        var order: [String] = []
        var display: [String: String] = [:]
        var nextByKey: [String: String] = [:]
        var previousByKey: [String: String] = [:]
        for (segment, segmentKeys) in zip(
            segments, keysBySegment) {
            var previousKey: String?
            for (string, pageKey) in zip(
                segment, segmentKeys) {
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
        var resultKeys: [[String]] = []
        func walk(from start: String) {
            var segment: [String] = []
            var segmentKeys: [String] = []
            var current: String? = start
            while let pageKey = current,
                  !visited.contains(pageKey) {
                visited.insert(pageKey)
                if let string = display[pageKey] {
                    segment.append(string)
                    segmentKeys.append(pageKey)
                }
                current = nextByKey[pageKey]
            }
            if !segment.isEmpty {
                result.append(segment)
                resultKeys.append(segmentKeys)
            }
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
        return (result, resultKeys)
    }

    /// The remembered page keys of one site's
    /// held chains, built once per chain version
    /// and reused by every relation record until
    /// the chains change through another
    /// entrance.
    private func chainKeysEntry(
        key: String, chains: [[String]]
    ) -> ChainKeysCacheEntry {
        let version = novelDataVersion(
            kind: .chains, key: key)
        if let cached = chainKeysCache[key],
           cached.version == version {
            return cached
        }
        let keysBySegment = chains.map {
            $0.map(Self.chainKey(of:))
        }
        let entry = ChainKeysCacheEntry(
            version: version,
            isMergedForm: Self.mergedChainsWithKeys(
                chains, keysBySegment: keysBySegment
            ).chains == chains,
            keysBySegment: keysBySegment,
            positionByKey: Self.chainPositions(
                keysBySegment: keysBySegment))
        chainKeysCache[key] = entry
        return entry
    }

    private static func chainPositions(
        keysBySegment: [[String]]
    ) -> [String: (Int, Int)] {
        var positions: [String: (Int, Int)] = [:]
        for (segmentIndex, segmentKeys)
            in keysBySegment.enumerated() {
            for (position, pageKey)
                in segmentKeys.enumerated()
            where positions[pageKey] == nil {
                positions[pageKey] =
                    (segmentIndex, position)
            }
        }
        return positions
    }

    /// Records the previous/next relations of an episode
    /// page that was opened or prefetched. The contents
    /// page is never part of a chain; the base page is
    /// an ordinary episode page and is. A missing
    /// previous/next link is not recorded as "no
    /// previous / no next": the judgement may simply
    /// have missed it (wordings not registered yet), so
    /// it is judged again next time. Finding a link
    /// clears any old mark.
    /// Returns whether the held chains actually
    /// changed, so a caller holding judgement
    /// material captured before the record (the
    /// shown page's chained episode number) can
    /// tell whether that material still stands
    /// or the number must be counted again.
    @discardableResult
    func recordEpisodeLinks(
        itemID: UUID, current: URL,
        previous: URL?, next: URL?
    ) -> Bool {
        let item = registration(for: itemID)
        func usable(_ url: URL?) -> URL? {
            guard let url,
                  ShareSiteStore.isSupportedScheme(url)
            else { return nil }
            if let item, isContentsURL(url, for: item) {
                return nil
            }
            return url
        }
        guard usable(current) != nil else { return false }
        let previous = usable(previous).flatMap {
            NovelLinkDetector.isSamePage($0, current)
                ? nil : $0
        }
        let next = usable(next).flatMap {
            NovelLinkDetector.isSamePage($0, current)
                ? nil : $0
        }
        var segment: [String] = []
        if let previous { segment.append(previous.absoluteString) }
        segment.append(current.absoluteString)
        if let next { segment.append(next.absoluteString) }
        return recordChainSegment(
            itemID: itemID, item: item, segment: segment,
            clearStartMarksFor: previous == nil
                ? [] : [current],
            clearEndMarksFor: next == nil
                ? [] : [current])
    }

    /// Records one known relation (this page's next is
    /// that page), learned without opening the next page
    /// itself, for example from a saved page's next link
    /// during prefetch.
    func recordEpisodeRelation(
        itemID: UUID, from: URL, to: URL
    ) {
        let item = registration(for: itemID)
        for url in [from, to] {
            guard ShareSiteStore.isSupportedScheme(url)
            else { return }
            if let item, isContentsURL(url, for: item) {
                return
            }
        }
        guard !NovelLinkDetector.isSamePage(from, to) else {
            return
        }
        // `from` has a next and `to` has a previous.
        recordChainSegment(
            itemID: itemID, item: item,
            segment: [from.absoluteString,
                      to.absoluteString],
            clearStartMarksFor: [to],
            clearEndMarksFor: [from])
    }

    /// The one relation record both entrances
    /// share: merge the segment into the held
    /// chains and clear the start/end marks the
    /// new links disprove. When the merged chain
    /// and the marks already stand as they would
    /// be written — the usual case when prefetch
    /// follows relations it already knows — there
    /// is no save, no publish and no recount at
    /// all. A newly learned relation can connect
    /// saved pages that were not counted before,
    /// so a changed chain asks for a recount,
    /// coalesced with the rest of that episode's
    /// work.
    @discardableResult
    private func recordChainSegment(
        itemID: UUID, item: LinkItem?,
        segment: [String],
        clearStartMarksFor: [URL],
        clearEndMarksFor: [URL]
    ) -> Bool {
        let key = itemID.uuidString
        let chainsBefore = episodeChainsByItem[key]
        let entry = chainKeysEntry(
            key: key, chains: chainsBefore ?? [])
        let segmentKeys = segment.map(Self.chainKey(of:))
        // The segment already stands in the held
        // chains, adjacently and in order: the
        // merge would return the chains exactly
        // as they stand, so it is skipped whole.
        // This is the usual prefetch step, which
        // follows relations it already knows and
        // records them again at every page.
        let segmentAlreadyStands =
            entry.isMergedForm
            && !segmentKeys.isEmpty
            && segmentKeys.allSatisfy {
                entry.positionByKey[$0] != nil
            }
            && zip(segmentKeys, segmentKeys.dropFirst())
                .allSatisfy { before, after in
                    guard let beforePosition =
                            entry.positionByKey[before],
                          let afterPosition =
                            entry.positionByKey[after]
                    else { return false }
                    return beforePosition.0
                        == afterPosition.0
                        && afterPosition.1
                            == beforePosition.1 + 1
                }
        func cleared(
            _ values: [String]?, removing urls: [URL]
        ) -> [String]? {
            guard !urls.isEmpty else { return values }
            let pageKeys = Set(urls.map(
                PageArchiveStore.normalizedURLKey))
            let kept = (values ?? []).filter {
                guard let url = URL(string: $0)
                else { return true }
                return !pageKeys.contains(
                    PageArchiveStore.normalizedURLKey(url))
            }
            return kept.isEmpty ? nil : kept
        }
        let startsBefore = episodeChainStartsByItem[key]
        let startsAfter = cleared(
            startsBefore, removing: clearStartMarksFor)
        let endsBefore = episodeChainEndsByItem[key]
        let endsAfter = cleared(
            endsBefore, removing: clearEndMarksFor)
        if segmentAlreadyStands,
           startsAfter == startsBefore,
           endsAfter == endsBefore {
            return false
        }
        let mergedResult = segmentAlreadyStands
            ? (chains: chainsBefore ?? [],
               keysBySegment: entry.keysBySegment)
            : Self.mergedChainsWithKeys(
                (chainsBefore ?? []) + [segment],
                keysBySegment: entry.keysBySegment
                    + [segmentKeys])
        let merged = mergedResult.chains
        // The merged keys decide whether the
        // chains changed: the display spelling of
        // a page already held stands (the held
        // chains are scanned first), so equal
        // keys mean equal chains, without
        // comparing every episode URL string.
        let chainsChanged =
            mergedResult.keysBySegment
                != entry.keysBySegment
            || (chainsBefore == nil && !merged.isEmpty)
        guard chainsChanged
            || startsAfter != startsBefore
            || endsAfter != endsBefore else {
            return false
        }
        mutateNovelData(keys: [key]) {
            updateNovelData(siteIDs: [itemID]) {
                if chainsChanged {
                    episodeChainsByItem[key] = merged
                }
                if startsAfter != startsBefore {
                    episodeChainStartsByItem[key] =
                        startsAfter
                }
                if endsAfter != endsBefore {
                    episodeChainEndsByItem[key] =
                        endsAfter
                }
            }
        }
        if chainsChanged {
            // The keys the merge already worked
            // out stand for the new chains, so the
            // next record reuses them instead of
            // normalising the whole work again.
            chainKeysCache[key] = ChainKeysCacheEntry(
                version: novelDataVersion(
                    kind: .chains, key: key),
                isMergedForm: true,
                keysBySegment:
                    mergedResult.keysBySegment,
                positionByKey: Self.chainPositions(
                    keysBySegment:
                        mergedResult.keysBySegment))
        }
        if chainsChanged, let item {
            refreshEpisodeNumbers(for: item)
        }
        return chainsChanged
    }

    /// All relation segments for this work: every
    /// same-URL registration's previous/next chains
    /// merged together. The remembered episode list
    /// is not a segment: order comes from the pages'
    /// own previous/next links only, never from the
    /// list or from URL numbers.
    /// Title and previous/next recorded at save time
    /// for one page, from any same-URL registration.
    /// Callers prefer this record and only parse the
    /// page itself when there is none.
    func recordedNovelLinks(
        for item: LinkItem, pageURL: URL
    ) -> PageArchiveStore.RecordedNovelLinks? {
        for registration in sameURLRegistrations(for: item) {
            if let recorded = PageArchiveStore
                .recordedNovelLinks(
                    itemID: registration.id,
                    registeredURL: registration.url,
                    pageURL: pageURL) {
                return recorded
            }
        }
        return nil
    }

    /// Relation segments from the save-time records
    /// of every same-URL registration's saved pages,
    /// in the same shape the remembered chains use.
    private func recordedChainSegments(
        for item: LinkItem
    ) -> [[String]] {
        var segments: [[String]] = []
        for registration in sameURLRegistrations(for: item) {
            for recorded in PageArchiveStore
                .recordedNovelLinks(
                    itemID: registration.id,
                    registeredURL: registration.url) {
                func usable(_ url: URL?) -> URL? {
                    guard let url,
                          !isContentsURL(url, for: item),
                          !NovelLinkDetector.isSamePage(
                            url, recorded.pageURL)
                    else { return nil }
                    return url
                }
                guard !isContentsURL(
                    recorded.pageURL, for: item)
                else { continue }
                var segment: [String] = []
                if let previous = usable(
                    recorded.previousURL) {
                    segment.append(previous.absoluteString)
                }
                segment.append(
                    recorded.pageURL.absoluteString)
                if let next = usable(recorded.nextURL) {
                    segment.append(next.absoluteString)
                }
                if segment.count > 1 {
                    segments.append(segment)
                }
            }
        }
        return segments
    }

    private func chainSegments(for item: LinkItem) -> [[URL]] {
        var segments: [[String]] = []
        for registration in sameURLRegistrations(for: item) {
            segments += episodeChainsByItem[
                registration.id.uuidString] ?? []
        }
        segments += recordedChainSegments(for: item)
        return Self.mergedChains(segments).map {
            $0.compactMap { URL(string: $0) }
        }
    }

    /// The pages whose episode numbers the chain
    /// decides, with their numbers. Numbering seeds
    /// from the base page (`baseEpisode`, forward
    /// along next links, as before: pages before the
    /// base page are not counted from it) and from
    /// each same-URL registration's anchor record
    /// (起点の記録: this URL is episode N, imported
    /// with a reading position), which counts both
    /// ways along its segment so the episodes around
    /// an imported position number correctly before
    /// any chain connects them to the first episode.
    /// Segments reaching neither seed are not
    /// included (they are kept, just not counted).
    /// Nil when the relations conflict (a page with
    /// two different next or previous pages in a
    /// counted range, or the base page and an anchor
    /// disagreeing where their segments meet): the
    /// order is then undecided, never guessed from
    /// the episode list or URL shape. This is the
    /// one place episode numbers are derived from
    /// the chain.
    func connectedEpisodeNumbers(
        for item: LinkItem
    ) -> [String: Int]? {
        // Raw segments, not merged ones: merging keeps
        // only the first of conflicting relations, which
        // would hide the conflict.
        var rawSegments: [[String]] = []
        for registration in sameURLRegistrations(for: item) {
            rawSegments += episodeChainsByItem[
                registration.id.uuidString] ?? []
        }
        rawSegments += recordedChainSegments(for: item)
        return connectedEpisodeNumbers(
            for: item, rawSegments: rawSegments)
    }

    /// The same numbering from segments the caller
    /// already holds. The held-numbers refresh passes
    /// segments built from the database catalogue, so
    /// counting there reads no saved-page files; the
    /// on-demand path above builds them from the
    /// save-time records on disk. One numbering rule
    /// either way.
    func connectedEpisodeNumbers(
        for item: LinkItem, rawSegments: [[String]]
    ) -> [String: Int]? {
        NovelPerformanceCounters
            .recordConnectedEpisodeNumbersCalculation()
        guard let base = baseURL(for: item) else { return [:] }
        let baseKey = PageArchiveStore.normalizedURLKey(base)
        var nextByKey: [String: Set<String>] = [:]
        var previousByKey: [String: Set<String>] = [:]
        for segment in rawSegments {
            let urls = segment.compactMap { URL(string: $0) }
            for (before, after) in zip(
                urls, urls.dropFirst()) {
                let beforeKey =
                    PageArchiveStore.normalizedURLKey(before)
                let afterKey =
                    PageArchiveStore.normalizedURLKey(after)
                guard beforeKey != afterKey else { continue }
                nextByKey[beforeKey, default: []].insert(afterKey)
                previousByKey[afterKey, default: []]
                    .insert(beforeKey)
            }
        }
        // Seeds: the base page counts forward only
        // (a previous link on it may name the top /
        // contents page, which is not an episode);
        // an anchor counts both ways along its
        // segment, stopping before episode 1 for
        // the same reason.
        var numbers: [String: Int] = [:]
        var countsBackward: Set<String> = []
        var frontier: [String] = []
        func seed(
            _ key: String, _ episode: Int,
            backward: Bool
        ) -> Bool {
            guard episode >= 1 else { return true }
            if let existing = numbers[key] {
                guard existing == episode else {
                    return false
                }
            } else {
                numbers[key] = episode
            }
            if backward,
               !countsBackward.contains(key) {
                countsBackward.insert(key)
                frontier.append(key)
            } else if !backward,
                      numbers[key] == episode,
                      !frontier.contains(key) {
                frontier.append(key)
            }
            return true
        }
        guard seed(
            baseKey, baseEpisode(for: item),
            backward: false) else { return nil }
        for registration in sameURLRegistrations(
            for: item) {
            guard let progress = progress(
                for: registration),
                  let anchor = usableAnchor(
                    progress: progress,
                    for: registration)
            else { continue }
            guard seed(
                PageArchiveStore.normalizedURLKey(
                    anchor.url),
                anchor.episode, backward: true)
            else { return nil }
        }
        var visitedBackward: Set<String> = []
        while let key = frontier.popLast() {
            guard let number = numbers[key] else {
                continue
            }
            let backward = countsBackward.contains(key)
            if backward {
                if visitedBackward.contains(key) {
                    continue
                }
                visitedBackward.insert(key)
            }
            let nexts = nextByKey[key] ?? []
            if nexts.count > 1 { return nil }
            for next in nexts {
                if (previousByKey[next] ?? []).count > 1 {
                    return nil
                }
                if let existing = numbers[next] {
                    if existing != number + 1 {
                        return nil
                    }
                    if backward,
                       !countsBackward.contains(next) {
                        countsBackward.insert(next)
                        frontier.append(next)
                    }
                } else {
                    numbers[next] = number + 1
                    if backward {
                        countsBackward.insert(next)
                    }
                    frontier.append(next)
                }
            }
            guard backward, number > 1 else { continue }
            let previouses = previousByKey[key] ?? []
            if previouses.count > 1 { return nil }
            for previous in previouses {
                if (nextByKey[previous] ?? []).count > 1 {
                    return nil
                }
                if let existing = numbers[previous] {
                    if existing != number - 1 {
                        return nil
                    }
                    if !countsBackward.contains(previous) {
                        countsBackward.insert(previous)
                        frontier.append(previous)
                    }
                } else {
                    numbers[previous] = number - 1
                    countsBackward.insert(previous)
                    frontier.append(previous)
                }
            }
        }
        return numbers
    }

    /// The page known to be a given episode, from
    /// the counted chain, the base page or an anchor
    /// record, or nil when no record names it. The
    /// one lookup episode jumps and the
    /// saved-episodes contents share, so an imported
    /// position's own episode is reachable even
    /// before its page is saved or chained.
    func knownEpisodeURL(
        for item: LinkItem, episode: Int
    ) -> URL? {
        guard episode >= 1 else { return nil }
        if episode == baseEpisode(for: item),
           let base = baseURL(for: item) {
            return base
        }
        for registration in sameURLRegistrations(
            for: item) {
            guard let progress = progress(
                for: registration),
                  let anchor = usableAnchor(
                    progress: progress,
                    for: registration),
                  anchor.episode == episode
            else { continue }
            return anchor.url
        }
        guard let numbers = connectedEpisodeNumbers(
            for: item) else { return nil }
        for segment in chainSegments(for: item) {
            for url in segment
            where numbers[PageArchiveStore
                .normalizedURLKey(url)] == episode {
                return url
            }
        }
        return nil
    }

    /// The known page nearest to `episode` in the
    /// base page's episode direction: among the
    /// pages whose episode the chain decides, the
    /// furthest one not past `episode`. Walking
    /// to an undetermined reading position starts
    /// here, or at the base page when the chain
    /// decides nothing nearer (including when
    /// the relations conflict and numbering is
    /// undecided). Nil only when there is no base
    /// page at or before `episode`.
    func knownEpisodePage(
        for item: LinkItem, atOrBefore episode: Int
    ) -> (url: URL, episode: Int)? {
        guard let base = baseURL(for: item),
              baseEpisode(for: item) <= episode
        else { return nil }
        var best: (url: URL, episode: Int) = (
            base, baseEpisode(for: item))
        guard let numbers = connectedEpisodeNumbers(
            for: item) else { return best }
        var urlByKey: [String: URL] = [
            PageArchiveStore.normalizedURLKey(base):
                base
        ]
        for segment in chainSegments(for: item) {
            for url in segment {
                let key = PageArchiveStore
                    .normalizedURLKey(url)
                if urlByKey[key] == nil {
                    urlByKey[key] = url
                }
            }
        }
        for (key, number) in numbers
        where number <= episode
            && number > best.episode {
            if let url = urlByKey[key] {
                best = (url, number)
            }
        }
        return best
    }

    /// The episode number the counted chain
    /// decides for one page, or nil when the
    /// chain does not decide it. Used to name an
    /// episode whose acquisition just completed;
    /// never guessed from the URL shape.
    func episodeNumber(
        for item: LinkItem, pageURL: URL
    ) -> Int? {
        connectedEpisodeNumbers(for: item)?[
            PageArchiveStore.normalizedURLKey(pageURL)]
    }

    /// Records the page walking reached as the
    /// reading position's page: only the URL and
    /// the anchor change, the episode, total and
    /// scroll stay. A position the reader has
    /// since decided by hand is never
    /// overwritten.
    func applyResolvedReadingURL(
        for item: LinkItem, url: URL, episode: Int
    ) {
        let key = item.id.uuidString
        guard var progress = progressByItem[key],
              readingURLUndetermined(
                progress: progress, for: item),
              progress.currentEpisode == episode
        else { return }
        progress.urlString = url.absoluteString
        progress.anchorURLString = url.absoluteString
        progress.anchorEpisode = episode
        progress.readingURLUndetermined = nil
        progress.updatedAt = Date()
        mutateNovelData(keys: [key]) {
            progressByItem[key] = progress
        }
        refreshEpisodeNumbers(for: item)
        // The one place a walked-to page becomes
        // the reading position, whatever entrance
        // walked (display, individual, bulk): the
        // open screen is told from here alone, so
        // no entrance carries its own copy of the
        // failure-display judgement.
        readingURLResolvedSubject.send(item.id)
    }

    /// Saved pages connected to the base page, in
    /// episode order with their episode numbers. Nil
    /// when the order cannot be decided (conflicting
    /// relations).
    func connectedSavedEpisodes(
        for item: LinkItem
    ) -> [(url: URL, episode: Int)]? {
        guard let numbers = connectedEpisodeNumbers(for: item)
        else { return nil }
        return savedEpisodeURLs(for: item)
            .compactMap { url in
                numbers[PageArchiveStore.normalizedURLKey(url)]
                    .map { (url: url, episode: $0) }
            }
            .sorted { $0.episode < $1.episode }
    }

    /// Saved episode pages connected to the base page,
    /// in episode order, or nil when that order cannot
    /// be decided yet.
    func orderedSavedEpisodeURLs(
        for item: LinkItem
    ) -> [URL]? {
        connectedSavedEpisodes(for: item)?.map(\.url)
    }

    /// One row of the saved-episodes contents shown
    /// in text display: every episode from the first
    /// to the known total, saved or not. `url` is nil
    /// when no known relation or remembered list
    /// names that episode's page, so the row is a
    /// frame only and cannot be opened.
    struct SavedContentsEntry: Identifiable, Equatable {
        var episode: Int
        var url: URL?
        var title: String?
        /// Chapter heading to show, without a link,
        /// directly above this episode: set only on
        /// the first episode where the heading
        /// appears, and left nil while the same
        /// heading continues, so it is never repeated
        /// for the episodes after it.
        var chapterHeading: String? = nil
        var isSaved: Bool
        var hasNovelText: Bool
        /// Extraction was tried for this episode
        /// and failed with the current settings
        /// record; shown as 抽出失敗 instead of
        /// 未抽出 while no body text is held.
        var extractionFailed: Bool = false
        var id: Int { episode }
    }

    /// The saved-episodes contents, built from the
    /// database records alone: the saved-page
    /// catalogue (saved or not, body text or not),
    /// the remembered chains and episode list for
    /// the numbering, and the contents records for
    /// episode titles and chapter headings. No
    /// saved-page folder is scanned, no metadata
    /// file is read and no contents page is read
    /// again, however many episodes the work has:
    /// titles and headings were recorded when each
    /// page was saved or extracted. Unsaved
    /// episodes appear as frames up to the known
    /// total; their URL comes from the chain (a
    /// saved page's recorded next page, and so on)
    /// or from the remembered list, the same
    /// sources episode jumps use. Episodes neither
    /// source names stay frames without a URL. When
    /// the chain relations conflict, numbering
    /// falls back to the remembered list alone,
    /// like episode jumps do. A chapter heading is
    /// shown once, on the first episode recorded
    /// under it, and not again while the same
    /// heading continues; when it changes, the new
    /// heading is added there.
    func savedContentsEntries(
        for item: LinkItem
    ) -> [SavedContentsEntry] {
        // Opening the contents is a read of the novel:
        // write the held numbers from the catalogue
        // first, so the total here and the list's
        // numbers are the same row.
        refreshEpisodeNumbers(for: item)
        // The total below is read straight after
        // asking, so this site's waiting counting
        // settles now instead of on the next turn.
        flushPendingEpisodeNumbers(for: item.id)
        let group = sameURLRegistrations(for: item)
        let failureKeys = NovelExtractionQueueStore
            .failureKeys(siteIDs: Set(group.map(\.id)))
        let (contentsKeys, entryByKey) =
            catalogueEntries(group: group)
        var recordByKey: [String: NovelContentsRecord]
            = [:]
        for record in CoreDatabase
            .loadNovelContentsRecords(
                siteIDs: group.map(\.id))
        where recordByKey[record.normalizedURL] == nil {
            recordByKey[record.normalizedURL] = record
        }
        var urlByEpisode: [Int: URL] = [:]
        let rawSegments = catalogueChainSegments(
            group: group, entryByKey: entryByKey,
            contentsKeys: contentsKeys)
        if let numbers = connectedEpisodeNumbers(
            for: item, rawSegments: rawSegments) {
            for segment in rawSegments {
                for urlString in segment {
                    guard let url = URL(
                        string: urlString),
                          let episode = numbers[
                            PageArchiveStore
                                .normalizedURLKey(url)],
                          urlByEpisode[episode] == nil
                    else { continue }
                    urlByEpisode[episode] = url
                }
            }
            // A saved page's own URL wins over a
            // neighbour's recorded spelling of it.
            for entry in entryByKey.values {
                if let episode = numbers[
                    entry.normalizedURL],
                   let url = URL(
                       string: entry.urlString) {
                    urlByEpisode[episode] = url
                }
            }
        }
        for (index, url) in episodeList(for: item.id)
            .enumerated() where urlByEpisode[index + 1] == nil {
            urlByEpisode[index + 1] = url
        }
        // The base page and an imported position's
        // anchor name their episodes even before
        // either page is saved or chained, so those
        // rows are openable frames, not dead ones.
        if let base = baseURL(for: item),
           urlByEpisode[baseEpisode(for: item)] == nil {
            urlByEpisode[baseEpisode(for: item)] = base
        }
        for registration in group {
            guard let progress = progress(
                for: registration),
                  let anchor = usableAnchor(
                    progress: progress,
                    for: registration),
                  urlByEpisode[anchor.episode] == nil
            else { continue }
            urlByEpisode[anchor.episode] = anchor.url
        }
        let total = [
            episodeNumbers(for: item).total ?? 0,
            urlByEpisode.keys.max() ?? 0
        ].max() ?? 0
        guard total > 0 else { return [] }
        var entries: [SavedContentsEntry] = []
        entries.reserveCapacity(total)
        var currentHeading: String?
        var shownHeading: String?
        for episode in 1...total {
            let url = urlByEpisode[episode]
            let key = url.map(
                PageArchiveStore.normalizedURLKey)
            let saved = key.flatMap { entryByKey[$0] }
            let record = key.flatMap { recordByKey[$0] }
            func cleaned(_ text: String?) -> String? {
                let trimmed = text?
                    .trimmingCharacters(
                        in: .whitespacesAndNewlines)
                return (trimmed?.isEmpty == false)
                    ? trimmed : nil
            }
            if let heading = cleaned(
                record?.chapterHeading)
                ?? cleaned(saved?.novelChapterHeading) {
                currentHeading = heading
            }
            var headingToShow: String?
            if let currentHeading,
               currentHeading != shownHeading {
                headingToShow = currentHeading
                shownHeading = currentHeading
            }
            var title = cleaned(record?.title)
                ?? cleaned(saved?.novelTitle)
            // A page whose recorded title is the
            // chapter heading itself (the heading
            // element doubling as the title element)
            // would print the same words twice in a
            // row; the heading row already says them.
            if title != nil, title == currentHeading {
                title = nil
            }
            entries.append(SavedContentsEntry(
                episode: episode,
                url: url,
                title: title,
                chapterHeading: headingToShow,
                isSaved: saved.map {
                    !contentsKeys.contains(
                        $0.normalizedURL)
                } ?? false,
                hasNovelText: saved?.hasNovelText
                    ?? false,
                extractionFailed: key.map {
                    failureKeys.contains($0)
                } ?? false))
        }
        return entries
    }

    /// Actual episode number of a page, from the base
    /// page along the chain. Nil when the page is not
    /// connected to the base page (including pages
    /// before it) or the relations conflict.
    func episodePosition(
        for item: LinkItem, url: URL
    ) -> Int? {
        connectedEpisodeNumbers(for: item)?[
            PageArchiveStore.normalizedURLKey(url)]
    }

    /// Where the page being shown stands: its
    /// episode number, or unknown (the bar's
    /// "?/total", jumps disabled) when the chain
    /// cannot place it and no number recorded for
    /// this same page stands. A page that is not
    /// an episode page is neither.
    struct ShownEpisodePlacement: Equatable {
        var episode: Int?
        var unknown: Bool
    }

    /// The one placement judgement for the shown
    /// page, for this site only. `carriedPosition`
    /// is the chained number captured with the
    /// judgement material for this same page
    /// before its relations were recorded; it is
    /// used only when the caller knows the chains
    /// and the base page did not move since the
    /// capture, so the whole chain is not counted
    /// again to learn the same number. Nil (no
    /// capture, or the chains / base moved)
    /// counts from the chain as before.
    func shownEpisodePlacement(
        for item: LinkItem, url: URL?,
        isEpisodePage: Bool,
        carriedPosition: Int?? = nil
    ) -> ShownEpisodePlacement {
        guard let url, isEpisodePage else {
            return ShownEpisodePlacement(
                episode: nil, unknown: false)
        }
        let position: Int?
        if let carriedPosition {
            position = carriedPosition
        } else {
            position = episodePosition(
                for: item, url: url)
        }
        if let position {
            return ShownEpisodePlacement(
                episode: position, unknown: false)
        }
        // When the chain cannot place this page, a
        // number recorded for this same page
        // earlier still stands; otherwise the
        // position is unknown rather than guessed
        // from the episode list or URL shape.
        if let progress = progress(for: item),
           !readingURLUndetermined(
               progress: progress, for: item),
           let progressURL = URL(
               string: progress.urlString),
           NovelLinkDetector.isSamePage(
               progressURL, url),
           let stored = progress.currentEpisode {
            return ShownEpisodePlacement(
                episode: stored, unknown: false)
        }
        return ShownEpisodePlacement(
            episode: nil, unknown: true)
    }

    /// Records the shown episode page in one
    /// place, for every entrance that shows one
    /// (a scan, a delayed rescan whose links
    /// changed, recording after registration):
    /// the relation record, the placement, and
    /// the reading-position record settle
    /// together inside this site's episode-numbers
    /// batch, so its numbers count and write once
    /// at the end. `afterRecordingLinks` runs
    /// between the relation record and the
    /// placement — the scan's base-page shift
    /// belongs there, and the placement must see
    /// the shifted base — and returns the
    /// registration as it then stands.
    /// `carriedPosition` is the judgement
    /// material's chained number for this page
    /// (see `shownEpisodePlacement`); it stands
    /// only when the relation record changed no
    /// chain and the base page did not move, and
    /// is counted again otherwise.
    /// `recordPosition` is false when this
    /// showing must not move the reading position
    /// (an update check reloading the open page);
    /// the relations and the placement still run.
    @discardableResult
    func recordShownEpisode(
        item: LinkItem, url: URL,
        previous: URL?, next: URL?,
        isEpisodePage: Bool,
        recordPosition: Bool,
        carriedPosition: Int?? = nil,
        afterRecordingLinks: () -> LinkItem
    ) -> (item: LinkItem,
          placement: ShownEpisodePlacement) {
        beginEpisodeNumbersBatch(itemID: item.id)
        defer { endEpisodeNumbersBatch(itemID: item.id) }
        var chainsChanged = false
        if isEpisodePage {
            chainsChanged = recordEpisodeLinks(
                itemID: item.id, current: url,
                previous: previous, next: next)
        }
        let effectiveItem = afterRecordingLinks()
        let baseMoved =
            effectiveItem.urlString != item.urlString
            || effectiveItem.baseEpisode
                != item.baseEpisode
        let placement = shownEpisodePlacement(
            for: effectiveItem, url: url,
            isEpisodePage: isEpisodePage,
            carriedPosition: chainsChanged || baseMoved
                ? nil : carriedPosition)
        if isEpisodePage, recordPosition {
            recordEpisode(
                itemID: effectiveItem.id, url: url,
                episode: placement.episode,
                hasNext: next != nil ? true : nil)
        }
        return (effectiveItem, placement)
    }

    /// Whether a page is part of this
    /// registration: its base page, one of its
    /// contents pages, or a page the recorded
    /// previous / next chain connects to the
    /// base page. The one belonging judgement
    /// for a page shown while registering from
    /// an unregistered preview whose base page
    /// was edited to another page: until the
    /// shown page belongs, it is neither saved
    /// under the registration nor recorded as
    /// its reading position, relations or
    /// episode number.
    func pageBelongsToRegistration(
        _ url: URL, for item: LinkItem
    ) -> Bool {
        if let base = baseURL(for: item),
           NovelLinkDetector.isSamePage(url, base) {
            return true
        }
        if isContentsURL(url, for: item) {
            return true
        }
        return episodePosition(for: item, url: url)
            != nil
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
        if next != settings {
            let judgementChanged =
                next.enabled != settings.enabled
                || next.domains != settings.domains
            settings = next
            // Which sites are novels changed (a domain
            // added / removed, the mode switched, a
            // settings reset): numbers of sites that
            // stopped being novels go, and sites that
            // became novels are counted from the
            // catalogue. Domain wordings and other
            // settings do not move the numbers.
            if judgementChanged {
                refreshAllEpisodeNumbers()
            }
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
                      contentsRecords backupContentsRecords:
                        [String: [NovelContentsRecord]]?
                        = nil,
                      replace: Bool,
                      overwriteConflicts: Bool,
                      idMap: [String: String]) {
        func mappedKey(_ key: String) -> String { idMap[key] ?? key }
        if let backupSettings {
            var imported =
                backupSettings.normalizedForImport().settings
            // Body-text fields an older backup does not
            // record keep this device's current values
            // for the same domain, in replace mode too.
            for domain in Array(imported.domainSettings.keys) {
                if let current = settings.domainSettings[domain] {
                    imported.domainSettings[domain]?
                        .fillUnrecordedBodySettings(from: current)
                }
            }
            if replace {
                // A confirmed restore replacement is
                // an explicit replacement: it may
                // overwrite a stored value that
                // cannot be read back whole.
                replacingUnreadableSettings = true
                updateSettings { $0 = imported }
                // As with the reset: an imported
                // value equal to the in-memory one
                // still replaces the stored value.
                saveSettings()
                replacingUnreadableSettings = false
            } else if Self.hasUnreadableStoredSettings {
                // Adding merges into the current
                // settings; when part of the stored
                // value cannot be read, the merge
                // would be built without that part
                // and saving it would silently drop
                // the unreadable per-domain
                // settings. The settings part of
                // this restore is skipped instead;
                // progress and the rest below still
                // import, and a replace restore or
                // a settings reset remains the way
                // to replace the stored value.
                PageDiagnostic.record(
                    "小説設定追加復元 結果=読めない保存値のため見送り")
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
            // Contents records follow the chains: a
            // file that carries them replaces them;
            // an older file without them keeps the
            // current records instead of wiping them.
            if let backupContentsRecords {
                CoreDatabase.clearNovelContentsRecords()
                for (key, records)
                    in backupContentsRecords {
                    if let id = UUID(
                        uuidString: mappedKey(key)) {
                        CoreDatabase
                            .mergeNovelContentsRecords(
                                siteID: id,
                                records: records)
                    }
                }
            }
            clearAndRefreshEpisodeNumbersAfterImport()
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
            mutateNovelData(keys: Set(
                backupProgress.keys.map(mappedKey))) {
                progressByItem = next
            }
        }
        if let backupEpisodeLists {
            var next = episodeListsByItem
            for (key, value) in backupEpisodeLists {
                let mapped = mappedKey(key)
                if next[mapped] == nil || overwriteConflicts {
                    next[mapped] = value
                }
            }
            mutateNovelData(keys: Set(
                backupEpisodeLists.keys.map(mappedKey))) {
                episodeListsByItem = next
            }
        }
        // Adding chains merges them into the relations
        // already held (segments join where they overlap),
        // unless conflicts are overwritten, in which case
        // the file's chains replace that site's.
        if let backupEpisodeChains {
            mutateNovelData(keys: Set(
                backupEpisodeChains.keys.map(mappedKey)
                + (backupChainStarts?.keys
                    .map(mappedKey) ?? [])
                + (backupChainEnds?.keys
                    .map(mappedKey) ?? []))) {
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
        if let backupContentsRecords {
            for (key, records)
                in backupContentsRecords {
                guard let id = UUID(
                    uuidString: mappedKey(key))
                else { continue }
                if overwriteConflicts {
                    CoreDatabase
                        .clearNovelContentsRecords(
                            siteID: id)
                }
                CoreDatabase.mergeNovelContentsRecords(
                    siteID: id, records: records)
            }
        }
        clearAndRefreshEpisodeNumbersAfterImport()
    }

    /// Episode numbers are derived, so a backup does
    /// not carry them. Importing novel data drops the
    /// held numbers and counts them again from the
    /// catalogue and the imported position; saved
    /// pages placed by the same restore afterwards
    /// refresh their sites again through the archive
    /// store's change signal.
    private func clearAndRefreshEpisodeNumbersAfterImport() {
        // The imported novel data lands before the
        // numbers are dropped and recounted, and
        // numbers written before the import do not
        // resurrect after the clear.
        saveNovelData()
        pendingEpisodeNumberWrites = [:]
        CoreDatabase.clearNovelEpisodeNumbers()
        if !episodeNumbersByItem.isEmpty {
            episodeNumbersByItem = [:]
            episodeNumbersChangedSubject.send(nil)
        }
        refreshAllEpisodeNumbers()
    }

    nonisolated static func normalizedDomain(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let host = URL(string: text)?.host, host.contains(".") else { return nil }
        return host
    }

    func registeredDomain(forHost host: String?) -> String? {
        settings.registeredDomain(forHost: host)
    }

    func matchesDomain(_ url: URL?) -> Bool {
        registeredDomain(forHost: url?.host) != nil
    }

    func isNovel(_ item: LinkItem) -> Bool {
        settings.enabled && matchesDomain(item.url)
    }

    func isNovelURLString(_ urlString: String) -> Bool {
        matchesDomain(URL(string: urlString))
    }

    func domainSettings(forHost host: String?) -> NovelDomainSettings {
        settings.domainSettings(forHost: host)
    }

    /// The stored settings as they stand, read without
    /// the main-actor store: the cleanup scan runs off
    /// the main actor (automatic cleanup after a
    /// backup, the reminder condition) and judges the
    /// per-domain discard setting from this snapshot,
    /// through the same `NovelSettings` judgement the
    /// store uses. Nothing stored yet means the plain
    /// defaults, exactly like the store's first read.
    nonisolated static func storedSettings() -> NovelSettings {
        StoredJSON.load(
            NovelSettings.self, key: settingsKey,
            defaults: .standard) ?? NovelSettings()
    }

    func domainSettings(for item: LinkItem) -> NovelDomainSettings {
        domainSettings(forHost: item.url?.host)
    }

    /// The display a site opens in, decided in one
    /// place: the site's own choice when it has one,
    /// otherwise its domain's default (page display
    /// when the domain never chose). The menu switch
    /// while reading is separate and never writes
    /// either setting.
    private func openingDisplayChoice(
        for item: LinkItem
    ) -> NovelOpeningDisplay {
        if let raw = item.novelOpeningDisplay,
           let choice = NovelOpeningDisplay(
               rawValue: raw) {
            return choice
        }
        return domainSettings(for: item)
            .openingDisplayValue
    }

    /// Whether body text for this site shows its
    /// kept images, decided in one place with
    /// openingDisplay: an explicit site text choice
    /// (画像あり／画像なし) decides; a site
    /// following a domain set to 画像なし hides
    /// them; otherwise the site's older
    /// 「画像を表示する」 value stands (shown
    /// unless it was turned off), so a site that
    /// had images off keeps them off without any
    /// conversion, until its opening display is
    /// chosen explicitly, which clears that older
    /// value. Page display as the opening choice
    /// says nothing about images, so the older
    /// value decides there too, for the menu
    /// switch into body text while reading.
    private func openingTextShowsImagesChoice(
        for item: LinkItem
    ) -> Bool {
        if let raw = item.novelOpeningDisplay,
           let choice = NovelOpeningDisplay(
               rawValue: raw) {
            if choice.isText {
                return choice.showsImages
            }
            return item.novelShowImages ?? true
        }
        if domainSettings(for: item)
            .openingDisplayValue
            == .textWithoutImages {
            return false
        }
        return item.novelShowImages ?? true
    }

    /// The one display decision for a site in a
    /// scene: the form and the image choice read
    /// together from the same settings, at the
    /// moment of deciding. Every entrance —
    /// opening, a retained screen shown again,
    /// an episode move, the display switch,
    /// registration, a saved-page recovery —
    /// reads this and nothing else for which
    /// form to show. Scenes other than reading
    /// are page display by scene, not by
    /// ignoring a setting.
    func displayDecision(
        for item: LinkItem,
        scene: NovelDisplayScene = .reading
    ) -> NovelDisplayDecision {
        guard scene == .reading else {
            return .page
        }
        return NovelDisplayDecision(
            choice: openingDisplayChoice(for: item),
            showsImages:
                openingTextShowsImagesChoice(
                    for: item))
    }

    /// Adds the initial domains that are not registered
    /// yet, with their initial settings. Registered
    /// domains and their settings are untouched.
    /// Returns how many were added.
    @discardableResult
    func addMissingInitialDomains() -> Int {
        var added = 0
        updateSettings { all in
            for initial in NovelSettings.initialDomainSettings
            where !all.domains.contains(initial.domain) {
                all.domains.append(initial.domain)
                all.domainSettings[initial.domain] =
                    initial.settings
                added += 1
            }
        }
        return added
    }

    /// The initial body markers for one domain, when
    /// the domain is an initial domain that carries
    /// any of them (a chapter-title marker alone
    /// counts). Nil for other domains: their markers
    /// start blank and are registered by hand.
    func initialBodyWording(
        forDomain domain: String
    ) -> (chapterTitle: [NovelWording],
          chapterHeading: [NovelWording],
          start: [NovelWording],
          end: [NovelWording],
          waitSeconds: Int)? {
        guard let initial = NovelSettings
            .initialDomainSettings.first(where: {
                $0.domain == domain
            })?.settings,
            !initial.effectiveChapterTitleWording.isEmpty
                || !initial.effectiveChapterHeadingWording
                    .isEmpty
                || !initial.effectiveBodyStartWording
                    .isEmpty
                || !initial.effectiveBodyEndWording
                    .isEmpty
        else { return nil }
        return (initial.effectiveChapterTitleWording,
                initial.effectiveChapterHeadingWording,
                initial.effectiveBodyStartWording,
                initial.effectiveBodyEndWording,
                initial.effectiveBodyExtractionWaitSeconds)
    }

    /// Adds one wording to the domain a host belongs to
    /// (for the judgement check screen). The entry goes
    /// to the bottom of its list (lowest priority); the
    /// same text with a different match kind is a
    /// separate entry. Returns false when the host is
    /// under no registered domain.
    @discardableResult
    func addWording(
        _ wording: String, isNext: Bool,
        isContents: Bool = false,
        matchKind: NovelWordingMatchKind = .exact,
        forHost host: String?
    ) -> Bool {
        let text = NovelLinkDetector.trimmedWording(wording)
        guard !text.isEmpty,
              let domain = registeredDomain(forHost: host)
        else { return false }
        updateSettings { all in
            var next = all.domainSettings[domain]
                ?? NovelDomainSettings()
            let entry = NovelWording(
                text: text, matchKind: matchKind)
            let keyPath: WritableKeyPath<
                NovelDomainSettings, [NovelWording]> =
                isContents
                ? (isNext
                    ? \.contentsNextWording
                    : \.contentsPreviousWording)
                : (isNext
                    ? \.nextWording
                    : \.previousWording)
            if !next[keyPath: keyPath].contains(where: {
                $0.trimmedText == text
                    && $0.matchKind == matchKind
            }) {
                next[keyPath: keyPath].append(entry)
            }
            all.domainSettings[domain] = next
        }
        return true
    }

    func progress(for item: LinkItem) -> NovelProgress? {
        progressByItem[item.id.uuidString]
    }

    func resumeURL(for item: LinkItem) -> URL? {
        guard isNovel(item), let progress = progress(for: item) else { return nil }
        return URL(string: progress.urlString)
    }

    /// Episode number from the remembered episode list
    /// (kept only for episode-number jumps), or nil.
    /// URL shape never decides an episode number.
    func derivedEpisode(itemID: UUID, url: URL) -> Int? {
        let key = PageArchiveStore.normalizedURLKey(url)
        let list = episodeList(for: itemID)
        // The list's normalised keys stand beside
        // the parsed list, in list order, so this
        // judgement material does not
        // re-normalise every episode URL of the
        // work until it finds the page. First
        // position wins, as the scan before did.
        let keys: [String]
        if let cached = parsedEpisodeListKeysCache[
            itemID.uuidString],
           cached.count == list.count {
            keys = cached
        } else {
            keys = list.map(
                PageArchiveStore.normalizedURLKey)
            parsedEpisodeListKeysCache[
                itemID.uuidString] = keys
        }
        if let index = keys.firstIndex(of: key) {
            return index + 1
        }
        return nil
    }

    /// Saved episode pages of this work, in first-saved
    /// order. The contents page is not an episode and is
    /// not counted; the base page is an episode page and
    /// is. Same-base-URL registrations share the saved
    /// pages, so the union of the group's pages
    /// (deduplicated by page URL) is the work's set.
    /// Pages not connected to the base page stay in this
    /// set; counting uses `connectedSavedEpisodes`.
    func savedEpisodeURLs(for item: LinkItem) -> [URL] {
        let group = sameURLRegistrations(for: item)
        let contentsKeys = Set(group.flatMap {
            contentsURLs(for: $0).map(
                PageArchiveStore.normalizedURLKey)
        })
        var seen: Set<String> = []
        var result: [URL] = []
        for registration in group {
            for saved in PageArchiveStore.savedPageURLs(
                itemID: registration.id,
                registeredURL: registration.url) {
                let key = PageArchiveStore.normalizedURLKey(saved)
                if contentsKeys.contains(key) { continue }
                if seen.insert(key).inserted {
                    result.append(saved)
                }
            }
        }
        return result
    }

    /// The furthest saved page connected to the base
    /// page: the prefetch basis "saved pages" continues
    /// after this one. Pages not connected to the base
    /// page are never the basis.
    func furthestSavedEpisodeURL(for item: LinkItem) -> URL? {
        connectedSavedEpisodes(for: item)?.last?.url
    }

    /// Next page known from the recorded previous/next
    /// relations alone (save-time records and remembered
    /// chains), without opening or parsing any page.
    /// Nil when no relation names a next page; that is
    /// not proof there is none.
    func knownNextEpisodeURL(
        for item: LinkItem, after pageURL: URL
    ) -> URL? {
        nextEpisodeURLs(for: item)[
            PageArchiveStore.normalizedURLKey(pageURL)]
    }

    private func nextEpisodeURLs(
        for item: LinkItem
    ) -> [String: URL] {
        let group = sameURLRegistrations(for: item)
        let stamp = group.map { registration in
            registration.id.uuidString
                + ":"
                + String(novelDataVersion(
                    kind: .chains,
                    key: registration.id.uuidString))
                + ":"
                + registration
                    .registeredContentsURLStrings
                    .joined(separator: ",")
        }.joined(separator: "|")
            + "#" + String(savedPagesVersion)
        let cacheKey = item.id.uuidString
        if let cached =
            nextEpisodeURLsCache[cacheKey],
           cached.stamp == stamp {
            return cached.map
        }
        var nextByKey: [String: URL] = [:]
        for segment in chainSegments(for: item) {
            for (before, after) in zip(
                segment, segment.dropFirst()) {
                let key =
                    PageArchiveStore.normalizedURLKey(before)
                if nextByKey[key] == nil {
                    nextByKey[key] = after
                }
            }
        }
        nextEpisodeURLsCache[cacheKey] = (
            stamp: stamp, map: nextByKey)
        return nextByKey
    }

    /// Whether this exact episode page is saved
    /// (contents pages are not episode pages).
    func isSavedEpisodePage(
        for item: LinkItem, pageURL: URL
    ) -> Bool {
        let key = PageArchiveStore.normalizedURLKey(pageURL)
        return savedEpisodeURLs(for: item).contains {
            PageArchiveStore.normalizedURLKey($0) == key
        }
    }

    /// The last saved page rule, one rule for every
    /// site: a saved page whose next page is also saved
    /// is skipped by update checks (no conditional
    /// check, no re-fetch); only the last saved page —
    /// its next page is not saved, or no next link is
    /// known — is checked. A site that is not a novel
    /// holds one page, so that page is its last page
    /// and stays a check target as before; this
    /// judgement is only asked for novel pages, whose
    /// saved set and relations are held here.
    func isLastSavedPage(
        for item: LinkItem, pageURL: URL
    ) -> Bool {
        isLastSavedPage(
            pageURL,
            savedURLs: savedEpisodeURLs(for: item),
            nextByKey: nextEpisodeURLs(for: item))
    }

    private func isLastSavedPage(
        _ pageURL: URL, savedURLs: [URL],
        nextByKey: [String: URL]
    ) -> Bool {
        let savedKeys = Set(savedURLs.map(
            PageArchiveStore.normalizedURLKey))
        let key = PageArchiveStore.normalizedURLKey(pageURL)
        guard savedKeys.contains(key) else { return false }
        guard let next = nextByKey[key] else { return true }
        return !savedKeys.contains(
            PageArchiveStore.normalizedURLKey(next))
    }

    /// Whether automatic update checks skip this
    /// page. The last-page rule wins over the site
    /// setting ページが保存してある場合は再取得しない:
    /// the last saved page is always checked, setting
    /// on or off, because its next page has not been
    /// found yet and only an update can find it. On
    /// (the initial value), saved pages before the
    /// last are skipped without any check. Off, a
    /// saved page is fetched and checked for changes
    /// whether it is saved or not, as before.
    /// Opening a site follows the same setting
    /// without the last-page exception: a saved
    /// page is shown without fetching while the
    /// setting is on (WebPage's initial load), and
    /// only an explicit re-fetch (再読み込み,
    /// HTML再取得) fetches it again.
    func isSkippedSavedPage(
        for item: LinkItem, pageURL: URL
    ) -> Bool {
        let savedURLs = savedEpisodeURLs(for: item)
        let key = PageArchiveStore.normalizedURLKey(pageURL)
        guard savedURLs.contains(where: {
            PageArchiveStore.normalizedURLKey($0) == key
        }) else { return false }
        if isLastSavedPage(
            pageURL, savedURLs: savedURLs,
            nextByKey: nextEpisodeURLs(for: item)) {
            return false
        }
        return item.skipsRefetchIfSaved
    }

    /// The latest saved page that is a last page (see
    /// `isLastSavedPage`): the one page an update check
    /// may confirm. Saved pages are in first-saved
    /// order, so the last candidate in that order is
    /// the latest. Nil when nothing is saved.
    func lastSavedPageURL(for item: LinkItem) -> URL? {
        let savedURLs = savedEpisodeURLs(for: item)
        guard !savedURLs.isEmpty else { return nil }
        let nextByKey = nextEpisodeURLs(for: item)
        return savedURLs.last {
            isLastSavedPage(
                $0, savedURLs: savedURLs,
                nextByKey: nextByKey)
        } ?? savedURLs.last
    }

    /// Episode number of a saved page connected to the
    /// base page, or nil when it is not saved, not
    /// connected, or the order cannot be decided.
    func savedEpisodeIndex(for item: LinkItem, url: URL) -> Int? {
        let key = PageArchiveStore.normalizedURLKey(url)
        guard savedEpisodeURLs(for: item).contains(where: {
            PageArchiveStore.normalizedURLKey($0) == key
        }) else { return nil }
        return episodePosition(for: item, url: url)
    }

    /// Current / total / furthest-saved numbers for one
    /// registration, calculated in this one place.
    /// Total is the remembered count known from
    /// successful saves and episodes actually reached
    /// (per registration, never shared, never lowered
    /// by deletion, and never below the current
    /// episode); while nothing is remembered yet, the
    /// furthest connected saved page is the known
    /// total. The parenthesis value is the
    /// furthest page saved and connected to the base
    /// page (0 when none), shown only when it differs
    /// from the total: "10/60(40)", "10/60", "10/60(0)".
    struct EpisodeNumbers: Equatable {
        var current: Int?
        var total: Int?
        var furthestSavedConnected: Int?
        /// "現在/総数" only, for narrow places such as
        /// the novel screen's bottom bar, where the
        /// parenthesis would wrap to a second line.
        var compactText: String? {
            guard let total else { return nil }
            let left = current.map(String.init) ?? "?"
            return "\(left)/\(total)"
        }
        var text: String? {
            guard let total, let compactText else { return nil }
            if let furthestSavedConnected,
               furthestSavedConnected != total {
                return "\(compactText)(\(furthestSavedConnected))"
            }
            return compactText
        }
    }

    /// The held numbers as `EpisodeNumbers`, for the
    /// novel bar and the saved-episodes contents.
    /// Reading them never counts: they were written
    /// when a page was saved or deleted, when the
    /// reader moved, or when the base page / novel
    /// domains changed. No row yet (nothing saved or
    /// read since the numbers were held) reads as no
    /// numbers, exactly like the list.
    func episodeNumbers(for item: LinkItem) -> EpisodeNumbers {
        guard let held = heldEpisodeNumbers(for: item)
        else {
            return EpisodeNumbers(
                current: nil, total: nil,
                furthestSavedConnected: nil)
        }
        return EpisodeNumbers(
            current: held.currentEpisode,
            total: held.totalEpisodes,
            furthestSavedConnected:
                held.furthestSavedEpisode)
    }

    func currentEpisode(for item: LinkItem) -> Int? {
        episodeNumbers(for: item).current
    }

    func totalEpisode(for item: LinkItem) -> Int? {
        episodeNumbers(for: item).total
    }

    /// Largest episode reached among same-URL
    /// registrations. Kept for callers that show a
    /// reached maximum; totals are per registration
    /// (`episodeNumbers`) and never use this.
    func sharedMaxEpisode(for item: LinkItem) -> Int {
        sameURLRegistrations(for: item)
            .compactMap { progress(for: $0)?.maxEpisode }
            .max() ?? 0
    }

    /// Records that the work is known to reach at
    /// least the furthest connected saved page or
    /// the episode actually reached. Only ever
    /// raises this registration's remembered total;
    /// a page merely waiting, or saved outside the
    /// connected range, does not raise it. Call
    /// after every successful save (prefetch,
    /// pending-save retry, opening a page).
    func noteRememberedTotal(for item: LinkItem) {
        // The refresh counts from the catalogue (no
        // folder scan) and raises the remembered total
        // to the furthest connected saved page as part
        // of writing the held numbers, so this and the
        // archive store's own change signal cannot
        // disagree about the total.
        refreshEpisodeNumbers(for: item)
    }

    /// Saved pages were deleted (all of them, or every
    /// site's). The reading position and the remembered
    /// total stay: the list then shows e.g. "10/60(0)".
    /// Kept as a no-op so existing callers keep working;
    /// new callers should simply not clear anything and
    /// call `noteSavedPagesChanged()`.
    func clearRememberedMaxEpisode(for item: LinkItem) {
        noteSavedPagesChanged()
    }

    func clearAllRememberedMaxEpisodes() {
        noteSavedPagesChanged()
    }

    /// Deletes the read saved pages (connected pages
    /// before the current page) and reports the base
    /// page move to the current page for the caller to
    /// apply. The remembered total is not lowered.
    /// Pages another same-URL registration still needs
    /// (from its current page on) are kept, so with
    /// A at 20/60 and B at 10/50 only up to episode 9
    /// is deleted and neither display changes. When the
    /// order cannot be decided, the current page is not
    /// among the saved pages, or a needed position is
    /// unknown, nothing is deleted and the reason is
    /// returned. Pending saves of the targets are
    /// cancelled; while prefetching a group member,
    /// deletion waits instead of racing the fetch.
    func deleteReadSavedPages(
        for item: LinkItem
    ) -> NovelReadDeletionResult {
        func failure(_ reason: String)
            -> NovelReadDeletionResult {
            NovelReadDeletionResult(
                deletedCount: 0, message: reason,
                newBaseURL: nil, newBaseEpisode: nil,
                failureReason: reason)
        }
        let group = sameURLRegistrations(for: item, fresh: true)
        if group.contains(where: {
            NovelPrefetchCoordinator.shared
                .isPrefetching(itemID: $0.id)
        }) {
            for registration in group {
                NovelPrefetchCoordinator.shared
                    .cancel(registration.id)
            }
            return failure(
                "先取り中のため、既読分の保存ページを削除できませんでした。少し待ってからもう一度お試しください。")
        }
        guard let currentProgress = progress(for: item),
              let currentURL = URL(
                string: currentProgress.urlString)
        else {
            return failure(
                "現在のページが分からないため、既読分の保存ページを削除できませんでした。")
        }
        guard let connected = connectedSavedEpisodes(for: item)
        else {
            return failure(
                "ページの並びが決まらないため、既読分の保存ページを削除できませんでした。")
        }
        let currentKey =
            PageArchiveStore.normalizedURLKey(currentURL)
        guard let current = connected.first(where: {
            PageArchiveStore.normalizedURLKey($0.url)
                == currentKey
        }) else {
            return failure(
                "現在のページが保存ページ内にないため、既読分の保存ページを削除できませんでした。")
        }
        // Pages other registrations still need: from
        // their current page on, in this chain's order.
        var keepFromEpisode = current.episode
        var protectedKeys: Set<String> = [currentKey]
        for registration in group where registration.id != item.id {
            guard let otherProgress = progress(for: registration),
                  let otherURL = URL(
                    string: otherProgress.urlString),
                  let other = connected.first(where: {
                      PageArchiveStore.normalizedURLKey($0.url)
                          == PageArchiveStore.normalizedURLKey(
                              otherURL)
                  }) else {
                return failure(
                    "同じURLの別の登録の現在のページが分からないため、既読分の保存ページを削除できませんでした。")
            }
            keepFromEpisode = min(keepFromEpisode, other.episode)
            protectedKeys.insert(
                PageArchiveStore.normalizedURLKey(otherURL))
            for contents in contentsURLs(for: registration) {
                protectedKeys.insert(
                    PageArchiveStore.normalizedURLKey(contents))
            }
        }
        for contents in contentsURLs(for: item) {
            protectedKeys.insert(
                PageArchiveStore.normalizedURLKey(contents))
        }
        let targets = connected.filter {
            $0.episode < keepFromEpisode
                && !protectedKeys.contains(
                    PageArchiveStore.normalizedURLKey($0.url))
        }.map(\.url)
        // Cancel pending saves of the targets so a
        // deleted page is not fetched back.
        let targetKeys = Set(targets.map(
            PageArchiveStore.normalizedURLKey))
        let groupIDs = Set(group.map(\.id))
        for entry in SavedPagePendingStore.all()
        where groupIDs.contains(entry.siteID)
            && targetKeys.contains(entry.normalizedURL) {
            SavedPagePendingStore.remove(id: entry.id)
        }
        for registration in group {
            PageArchiveStore.removePages(
                itemID: registration.id,
                registeredURL: registration.url,
                pageURLs: targets, caller: "既読削除")
        }
        noteSavedPagesChanged(for: item)
        let message = targets.isEmpty
            ? "削除する既読分の保存ページはありませんでした。基準ページを現在のページへ移しました。"
            : "既読分の保存ページを\(targets.count)件削除し、基準ページを現在のページへ移しました。"
        return NovelReadDeletionResult(
            deletedCount: targets.count, message: message,
            newBaseURL: currentURL,
            newBaseEpisode: current.episode,
            failureReason: nil)
    }

    /// Difference shown by the dot on the list's
    /// update mark: episodes ahead of the reading
    /// position, or episodes up to the known total
    /// that are not saved yet, whichever is larger.
    /// Deleting every saved page keeps the position
    /// and total (e.g. "1/1(0)"), so without the
    /// unsaved side a caught-up novel showed no dot
    /// even though nothing was fetched.
    func unreadDifference(_ item: LinkItem) -> Int {
        guard isNovel(item) else { return 0 }
        return heldEpisodeNumbers(for: item)?
            .difference ?? 0
    }

    /// "現在/総数" text beside the difference badge,
    /// with the furthest connected saved page in
    /// parentheses only when it differs from the total.
    func episodeProgressText(_ item: LinkItem) -> String? {
        guard isNovel(item) else { return nil }
        return heldEpisodeNumbers(for: item)?
            .progressText
    }

    func saveProgress(itemID: UUID, url: URL, scrollY: Double, scrollRatio: Double, hasNext: Bool?, episode: Int? = nil) {
        let key = itemID.uuidString
        manualPositionRevisionByItem[key, default: 0] += 1
        let old = progressByItem[key]
        let current = episode ?? old?.currentEpisode
        // An undetermined reading URL is decided
        // by the reader moving to a page by hand:
        // a different URL clears the mark (and a
        // contradictory anchor with it), while
        // re-saving the placeholder page itself
        // decides nothing.
        let wasUndetermined = old.map { old in
            registration(for: itemID).map {
                readingURLUndetermined(
                    progress: old, for: $0)
            } ?? (old.readingURLUndetermined == true)
        } ?? false
        let movedFromPlaceholder = wasUndetermined
            && old.map {
                PageArchiveStore.normalizedURLKey(url)
                    != (URL(string: $0.urlString).map(
                        PageArchiveStore
                            .normalizedURLKey) ?? "")
            } ?? false
        let next = NovelProgress(
            urlString: url.absoluteString,
            scrollY: scrollY,
            scrollRatio: scrollRatio,
            hasNext: hasNext ?? old?.hasNext,
            updatedAt: Date(),
            currentEpisode: current,
            maxEpisode: [old?.maxEpisode, current].compactMap { $0 }.max(),
            rememberedTotalEpisodes: old?.rememberedTotalEpisodes,
            anchorURLString: movedFromPlaceholder
                ? nil : old?.anchorURLString,
            anchorEpisode: movedFromPlaceholder
                ? nil : old?.anchorEpisode,
            readingURLUndetermined:
                wasUndetermined
                    && !movedFromPlaceholder
                ? true : nil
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
        mutateNovelData(keys: [key]) {
            progressByItem[key] = next
        }
        // Scroll-only saves do not move the numbers;
        // a moved position does.
        if old?.urlString != next.urlString
            || old?.currentEpisode != next.currentEpisode
            || old?.rememberedTotalEpisodes
                != next.rememberedTotalEpisodes,
           let item = registration(for: itemID) {
            refreshEpisodeNumbers(for: item)
        }
    }

    /// Records that an episode page was reached: current
    /// position moves, the reached maximum only grows.
    /// Scroll position is preserved when returning to
    /// the same episode. The numbers refresh below
    /// raises the remembered total to the reached
    /// episode when it was behind, so reading on
    /// after saved pages were deleted corrects the
    /// total even before the page is saved again.
    func recordEpisode(itemID: UUID, url: URL, episode: Int?,
                       hasNext: Bool?) {
        let key = itemID.uuidString
        manualPositionRevisionByItem[key, default: 0] += 1
        var progress = progressByItem[key] ?? NovelProgress(urlString: url.absoluteString)
        if progress.urlString != url.absoluteString {
            // Moving by hand to another page decides
            // an undetermined reading URL; the mark
            // and a contradictory anchor go with it.
            let wasUndetermined =
                registration(for: itemID).map {
                    readingURLUndetermined(
                        progress: progress, for: $0)
                } ?? (progress
                    .readingURLUndetermined == true)
            if wasUndetermined {
                progress.readingURLUndetermined = nil
                progress.anchorURLString = nil
                progress.anchorEpisode = nil
            }
            progress.urlString = url.absoluteString
            progress.scrollY = 0
            progress.scrollRatio = 0
            if episode == nil {
                // The old page's number must not stand
                // for this page.
                progress.currentEpisode = nil
            }
        }
        progress.hasNext = hasNext
        if let episode {
            progress.currentEpisode = episode
            progress.maxEpisode = max(progress.maxEpisode ?? episode, episode)
        }
        progress.updatedAt = Date()
        let before = progressByItem[key]
        if before != progress {
            mutateNovelData(keys: [key]) {
                progressByItem[key] = progress
            }
            if before?.urlString != progress.urlString
                || before?.currentEpisode
                    != progress.currentEpisode,
               let item = registration(for: itemID) {
                refreshEpisodeNumbers(for: item)
            }
        }
    }

    /// One reading position an import brings in:
    /// the page being read, its episode number and
    /// the total known at import time.
    struct ImportedReadingPosition {
        var itemID: UUID
        /// The page being read, or the base page
        /// URL as a placeholder when
        /// `urlUndetermined` is true.
        var url: URL
        var episode: Int
        var totalEpisodes: Int?
        /// The episode is known but its page URL
        /// is not; recorded with the undetermined
        /// mark and no anchor.
        var urlUndetermined: Bool = false
    }

    /// Applies imported reading positions in one
    /// save. The caller has already decided each
    /// one may move the position forward (a new
    /// registration, or an import ahead of the
    /// current position); this only records them:
    /// position at the episode's first character
    /// (scroll 0, the import carries no scroll),
    /// reached maximum and remembered total only
    /// ever raised, and the anchor record set to
    /// the imported page so numbering around it
    /// works before any chain exists. The held
    /// numbers are the caller's to refresh once,
    /// after the sites themselves are registered.
    func applyImportedReadingPositions(
        _ positions: [ImportedReadingPosition]
    ) {
        guard !positions.isEmpty else { return }
        updateNovelData(
            siteIDs: Set(positions.map(\.itemID))) {
            for position in positions
            where position.episode >= 1 {
                let key = position.itemID.uuidString
                var progress = progressByItem[key]
                    ?? NovelProgress(
                        urlString: position.url
                            .absoluteString)
                progress.urlString =
                    position.url.absoluteString
                progress.scrollY = 0
                progress.scrollRatio = 0
                progress.currentEpisode = position.episode
                progress.maxEpisode = max(
                    progress.maxEpisode ?? position.episode,
                    position.episode)
                if let total = position.totalEpisodes,
                   total >= position.episode {
                    progress.rememberedTotalEpisodes = max(
                        progress.rememberedTotalEpisodes
                            ?? total, total)
                    progress.hasNext =
                        total > position.episode
                        ? true : progress.hasNext
                }
                if position.urlUndetermined {
                    progress.anchorURLString = nil
                    progress.anchorEpisode = nil
                    progress.readingURLUndetermined =
                        true
                } else {
                    progress.anchorURLString =
                        position.url.absoluteString
                    progress.anchorEpisode =
                        position.episode
                    progress.readingURLUndetermined =
                        nil
                }
                progress.updatedAt = Date()
                mutateNovelData(keys: [key]) {
                    progressByItem[key] = progress
                }
            }
        }
    }

    /// Reading position held aside while update
    /// processing (prefetch / the unified update check) runs.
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
                mutateNovelData(keys: [key]) {
                    progressByItem.removeValue(
                        forKey: key)
                }
                if let item = registration(for: itemID) {
                    refreshEpisodeNumbers(for: item)
                }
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
            mutateNovelData(keys: [key]) {
                progressByItem[key] = before
            }
            if current?.urlString != before.urlString
                || current?.currentEpisode
                    != before.currentEpisode
                || current?.rememberedTotalEpisodes
                    != before.rememberedTotalEpisodes,
               let item = registration(for: itemID) {
                refreshEpisodeNumbers(for: item)
            }
        }
    }

    /// HTML再取得 from the novel screen menu: fetch
    /// this saved page again from the source address
    /// held with it and save it over, whether it
    /// changed or not. The fetch itself is the shared
    /// automatic fetch-and-save path, so a
    /// login-looking result keeps the previous page
    /// and text (no extraction, no page-data discard
    /// for it), and a kept page is extracted and its
    /// page data discarded or not exactly as the
    /// domain settings say, like every other save.
    /// Nil when no source address is held for the
    /// page, so there is nothing to fetch from.
    func refetchSavedPage(
        _ item: LinkItem, pageURL: URL
    ) async -> AutoPageFetcher.Outcome? {
        let saveToken = PageArchiveStore.saveToken()
        guard let sourceURL = PageArchiveStore.sourceURL(
            itemID: item.id, registeredURL: item.url,
            pageURL: pageURL),
            let host = sourceURL.host else { return nil }
        // One fetched page settles once, at the
        // end, however it ends.
        beginEpisodeNumbersBatch(itemID: item.id)
        defer { endEpisodeNumbersBatch(itemID: item.id) }
        let settings = domainSettings(forHost: host)
        guard let token = await NovelDomainGate.acquire(
            host: host, settings: settings,
            priority: .manual, siteID: item.id,
            accessKind: .refetch)
        else { return .fetchFailed(statusCode: nil) }
        defer { NovelDomainGate.release(host: host, token: token) }
        // No timeout parameter of its own: a manual
        // re-fetch is one page fetched and saved, the
        // same work the prefetch timeout covers.
        let timeout = TimeInterval(
            TimeoutSettingsStore.parameters(for: .screen)
                .prefetchSeconds)
        let outcome = await AutoPageFetcher.fetchAndSave(
            itemID: item.id, registeredURL: item.url,
            url: sourceURL, timeout: timeout,
            origin: .manual,
            token: saveToken,
            offScreenFetch: false,
            acceptResult: {
                NovelDomainGate.isLeaseValid(
                    host: host, token: token)
            })
        if case .saved(let loaded) = outcome {
            let judgement = await NovelLinkDetector
                .judgementOffMain(
                    html: loaded.html,
                    currentURL: loaded.finalURL,
                    item: item, store: self)
            recordEpisodeLinks(
                itemID: item.id, current: loaded.finalURL,
                previous: judgement.links.previous,
                next: judgement.links.next)
            noteRememberedTotal(for: item)
            noteSavedPagesChanged(for: item)
            noteDisplayAcquisition(itemID: item.id)
        }
        return outcome
    }

    /// The result of one novel update check, shared
    /// by the screen update and the background
    /// update: whether the checked page was fetched
    /// as changed (取得), confirmed unchanged
    /// (キャッシュ), or could not be confirmed
    /// (失敗), and what the response says about the
    /// broken-link mark. A nil mark means the
    /// response says nothing (a login response, or
    /// no response at all) and the mark stays.
    struct NovelUpdateCheckOutcome: Equatable {
        enum Kind: Equatable {
            case fresh
            case cache
            case failed
            /// A display entrance judged that no
            /// fetch was needed (fetch condition,
            /// auto-update interval, or a saved
            /// page the setting spares), or an
            /// update whose walk to an
            /// undetermined reading position
            /// reached the occasion's prefetch
            /// count before deciding the page.
            /// Counted as 見送り, never as 失敗:
            /// the position stays undetermined
            /// and the next update walks on from
            /// where this one reached. Pages
            /// saved on the way still stamp the
            /// last-checked date by the saved-page
            /// signal, as any saved page does.
            case skipped
            /// Site access finished and the fetched
            /// page is queued for extraction and
            /// the changed-or-not judgement. The
            /// result is not decided yet, so it is
            /// counted as 判定待ち, never as 取得,
            /// キャッシュ or 失敗. The queued job
            /// still saves, stamps the last-checked
            /// date and reflects links and counts
            /// when it finishes.
            case queued
        }
        var kind: Kind
        var isLinkBroken: Bool?
        /// The extraction-queue job deciding a
        /// `.queued` outcome, for an entrance
        /// that needs the final result without
        /// holding site access or a spinner.
        var queuedJobID: UUID? = nil
        /// Why the check failed, when the reason
        /// is worth showing as it stands (a
        /// contents-only registration whose
        /// contents page names no first episode).
        /// Nil for ordinary failures, which the
        /// update result counts as 失敗.
        var failureMessage: String? = nil
        /// The diagnostic failure classification,
        /// set on every `.failed` outcome the
        /// check itself decides. Nil only where
        /// an older construction site did not
        /// classify; callers count that as その他.
        var failureReason: UpdateFailureReason? = nil
    }

    /// How an update check was entered. A manual
    /// or background update always fetches its one
    /// page, as before. A display entrance (opening
    /// the novel, moving to an episode, returning
    /// to the retained screen, coming back to the
    /// app) passes through the same one check, and
    /// whether it fetches at all is judged inside
    /// the check: the fetch condition (常時 /
    /// Wi-Fi時のみ / キャッシュ利用 / 手動), the
    /// domain's auto-update interval, and the
    /// saved-page sparing rule decide, so showing
    /// a held page never fetches on its own under
    /// a condition that may not fetch. The one
    /// part that runs either way is deciding an
    /// undetermined reading URL by walking known
    /// pages without fetching: that walk stops
    /// before any fetch the condition does not
    /// allow, and a novel that is not open is
    /// never singled out for it — automatic
    /// checks keep their existing target
    /// selection.
    enum UpdateCheckEntrance {
        case manual
        case display(
            timing: CheckTiming, isWiFi: Bool,
            isOnline: Bool)
    }

    /// The page the unified check confirms: the
    /// prefetch basis page — the reading episode
    /// on the "current page" basis, the furthest
    /// saved episode on the "saved pages" basis,
    /// and the base page when neither is decided
    /// (never opened yet, or reading the contents).
    private func updateCheckTargetURL(
        for item: LinkItem
    ) -> URL? {
        let settings = domainSettings(for: item)
        let readingURL = progress(for: item)
            .flatMap { URL(string: $0.urlString) }
            .flatMap {
                isContentsURL($0, for: item) ? nil : $0
            }
        if settings.prefetchBasis == "loaded" {
            return furthestSavedEpisodeURL(for: item)
                ?? baseURL(for: item)
        }
        return readingURL ?? baseURL(for: item)
    }

    /// Whether a display entrance fetches, judged
    /// in the one check (see `UpdateCheckEntrance`).
    private func displayCheckMayFetch(
        _ item: LinkItem, targetURL: URL,
        timing: CheckTiming, isWiFi: Bool,
        isOnline: Bool
    ) -> Bool {
        guard timing.mayFetch(
            isWiFi: isWiFi, isOnline: isOnline)
        else { return false }
        let interval = domainSettings(for: item)
            .autoUpdateIntervalMinutes
        // The shared interval judgement; the
        // automatic check's target selection
        // reads the same one. The display
        // entrance's own acquisition date
        // below stays with this entrance.
        guard CheckTiming
            .autoUpdateIntervalHasElapsed(
                intervalMinutes: interval,
                lastCheckedAt: item.lastCheckedAt)
        else { return false }
        if let acquired =
            lastDisplayAcquisitionByItem[item.id],
           Date().timeIntervalSince(acquired)
               < TimeInterval(interval * 60) {
            return false
        }
        // A saved page before the last saved page
        // is spared while the site setting is on;
        // the last saved page is always the check
        // target, because only the check finds
        // whether a next episode was posted. The
        // one exception is an undetermined
        // reading URL: the check target is then
        // only the placeholder base page, and
        // sparing it would stop the whole check —
        // including walking from known pages to
        // decide the reading page — before it
        // starts. Walking itself never refetches
        // a saved page (recorded next links and
        // the saved copy carry it; only unsaved
        // pages are fetched), so the setting's
        // purpose stands. This judgement now
        // decides only whether the entrance may
        // fetch: walking from known pages without
        // fetching runs either way (see
        // `checkForUpdate`), and only an unsaved
        // page's fetch follows the fetch condition
        // and the auto-update interval above.
        if !readingURLUndetermined(for: item),
           isSkippedSavedPage(
            for: item, pageURL: targetURL) {
            return false
        }
        return true
    }

    /// The one novel update check, shared by the
    /// screen update (individual, batch, automatic
    /// Wi-Fi, and the novel screen's own update
    /// entries) and the background update. A novel
    /// used to be confirmed twice per update: once
    /// as a site (changed or not, reachable or not)
    /// and once for the next episode (the same
    /// page's next link), each fetching the same
    /// page separately. Now the page the prefetch
    /// basis names is fetched exactly once, with no
    /// ETag / Last-Modified shortcut, and that one
    /// fetch answers everything: the login
    /// judgement first, then changed-or-not in the
    /// order previous/next link, extracted text
    /// size/hash, and only when there is no
    /// extracted text the HTML size/hash. Changed
    /// (取得) saves the fetched page and its
    /// extracted text over the held ones; unchanged
    /// (キャッシュ) saves nothing; a login screen
    /// or any failure saves nothing either, so a
    /// good saved page is never overwritten by a
    /// bad fetch. The checked page is fetched
    /// off-screen, never by reloading the page
    /// being read, so the reading episode, its
    /// position and auto-advance do not move.
    /// Prefetch itself is unchanged and runs after
    /// this, from the same basis.
    func checkForUpdate(
        _ item: LinkItem, mode: UpdateMode = .screen,
        deadline: Date? = nil,
        entrance: UpdateCheckEntrance = .manual,
        budget: NovelEpisodeFetchBudget?,
        fetchPriority: NovelFetchPriority = .update,
        onFetchStarted: (() -> Void)? = nil,
        onSiteAccessFinished: (() -> Void)? = nil
    ) async -> NovelUpdateCheckOutcome {
        // The clear generation of the whole check,
        // captured as it begins and carried through
        // the contents resolution, the fetch and
        // the queued judgement: clearing saved
        // pages at any point discards the result
        // instead of putting the page back.
        let saveToken = PageArchiveStore.saveToken()
        let failed = NovelUpdateCheckOutcome(
            kind: .failed, isLinkBroken: nil,
            failureReason: .other)
        guard isNovel(item),
              let initialTargetURL =
                  updateCheckTargetURL(for: item),
              initialTargetURL.host != nil
        else { return failed }
        // The common updating state's fetch
        // signal for this check, sent only when
        // a fetch is about to run (contents
        // resolution, the walk, or the checked
        // page itself), so a round skipped
        // without fetching never flashes a
        // spinner. The caller owns the registered
        // work and its ending.
        var fetchStarted = false
        func beginActivity() {
            guard !fetchStarted else { return }
            fetchStarted = true
            onFetchStarted?()
        }
        // Whether this entrance may fetch at all.
        // A manual entrance always may, exactly as
        // before: the auto-update interval never
        // stops a manual update. A display
        // entrance may fetch only under its fetch
        // condition, interval and connectivity.
        // Either way, deciding an undetermined
        // reading URL by walking known pages
        // without fetching runs: the fetch
        // condition governs only the unsaved
        // pages' fetch, never the walk itself.
        let displayMayFetch: Bool?
        if case .display(
            let timing, let isWiFi, let isOnline
        ) = entrance {
            displayMayFetch = displayCheckMayFetch(
                item, targetURL: initialTargetURL,
                timing: timing, isWiFi: isWiFi,
                isOnline: isOnline)
        } else {
            displayMayFetch = nil
        }
        var item = item
        if displayMayFetch != false {
            // A contents-only registration resolves
            // its first episode from the contents
            // page first, so the check below
            // confirms the first episode, never the
            // contents page as if it were an
            // episode. A display entrance reaches
            // here only when it may fetch, so the
            // contents fetch follows the same fetch
            // condition; one that may not fetch
            // walks known pages only, below.
            SiteUpdateActivityCenter.shared
                .noteActivity(
                    siteID: item.id,
                    activity: .contentsResolution)
            let resolution =
                await resolveContentsOnlyRegistration(
                    item, mode: mode,
                    deadline: deadline,
                    priority: fetchPriority,
                    saveToken: saveToken,
                    onFetchStarted: beginActivity)
            if resolution.fetchFailed
                || resolution.failureMessage != nil {
                return NovelUpdateCheckOutcome(
                    kind: .failed, isLinkBroken: nil,
                    failureMessage:
                        resolution.failureMessage,
                    failureReason: .contents)
            }
            item = resolution.item
        }
        // An undetermined reading URL is decided
        // first, here in the one check every
        // entrance shares (individual, bulk,
        // background and display alike). Walking
        // is the check side of this site's
        // 確認→先取り unit and draws on the same
        // budget as the prefetch after it: the
        // occasion's prefetch count covers both,
        // so a bulk update never walks fifty
        // episodes for one site. A display
        // entrance passes no budget and walks to
        // the reading episode as before. A
        // display entrance that
        // may not fetch walks without fetching
        // and stops before an unsaved page's
        // fetch and before the last saved page's
        // re-read: that round is skipped, the
        // last-checked date does not move, and
        // the position stays undetermined for a
        // later entrance. Until the walk decides
        // the page, there is no page to confirm:
        // a walk cut short by the deadline or
        // unable to continue is this round's
        // failure, while a walk that reached the
        // budget is this round's 見送り, not a
        // failure. Either way the position stays
        // undetermined for the next update to walk
        // on from where this one reached.
        if readingURLUndetermined(for: item),
           let episode = progress(for: item)?
               .currentEpisode {
            let walkDeadline = deadline
                ?? Date().addingTimeInterval(
                    TimeInterval(
                        TimeoutSettingsStore
                            .parameters(for: mode)
                            .overallSeconds))
            let snapshot = snapshotReadingPosition(
                itemID: item.id)
            SiteUpdateActivityCenter.shared
                .noteActivity(
                    siteID: item.id,
                    activity: .readingPositionWalk)
            let walk = await NovelPrefetchCoordinator
                .shared.resolveUndeterminedReadingURL(
                    item, episode: episode,
                    mode: mode, deadline: walkDeadline,
                    mayFetch: displayMayFetch ?? true,
                    budget: budget,
                    saveToken: saveToken,
                    onFetchStarted: beginActivity)
            restoreReadingPosition(
                itemID: item.id, snapshot: snapshot)
            switch walk {
            case .resolved(_, let fetched, _),
                 .partial(let fetched, _),
                 .budgetReached(let fetched, _),
                 .failed(let fetched, _, _):
                NovelPerformanceCounters
                    .recordTracedPages(fetched)
            case .needsFetch:
                break
            }
            switch walk {
            case .resolved(
                let url, let fetched, let walked):
                PageDiagnostic.record(
                    "続き位置URL確定 対象話数=\(episode)"
                        + " 辿った=\(walked)"
                        + " 取得=\(fetched) 結果=確定")
                applyResolvedReadingURL(
                    for: item, url: url,
                    episode: episode)
                if displayMayFetch == false {
                    // Decided without fetching. The
                    // confirm fetch and prefetch
                    // behind it still follow the
                    // fetch condition, so this
                    // entrance ends here as skipped
                    // and the last-checked date does
                    // not move.
                    onSiteAccessFinished?()
                    return NovelUpdateCheckOutcome(
                        kind: .skipped,
                        isLinkBroken: nil)
                }
            case .partial(let fetched, let walked):
                PageDiagnostic.record(
                    "続き位置URL確定 対象話数=\(episode)"
                        + " 辿った=\(walked)"
                        + " 取得=\(fetched) 結果=途中")
                onSiteAccessFinished?()
                return NovelUpdateCheckOutcome(
                    kind: .failed, isLinkBroken: nil,
                    failureReason: .readingPosition)
            case .budgetReached(
                let fetched, let walked):
                PageDiagnostic.record(
                    "続き位置URL確定 対象話数=\(episode)"
                        + " 辿った=\(walked)"
                        + " 取得=\(fetched) 結果=上限途中")
                onSiteAccessFinished?()
                return NovelUpdateCheckOutcome(
                    kind: .skipped, isLinkBroken: nil)
            case .needsFetch(let walked):
                PageDiagnostic.record(
                    "続き位置URL確定 対象話数=\(episode)"
                        + " 辿った=\(walked)"
                        + " 取得=0 結果=取得待ち")
                onSiteAccessFinished?()
                return NovelUpdateCheckOutcome(
                    kind: .skipped, isLinkBroken: nil)
            case .failed(
                let fetched, let walked,
                let statusCode):
                PageDiagnostic.record(
                    "続き位置URL確定 対象話数=\(episode)"
                        + " 辿った=\(walked)"
                        + " 取得=\(fetched) 結果=失敗")
                onSiteAccessFinished?()
                return NovelUpdateCheckOutcome(
                    kind: .failed,
                    isLinkBroken: statusCode.flatMap {
                        UpdateLinkBrokenJudgement
                            .isBroken(statusCode: $0)
                    },
                    failureReason: .readingPosition)
            }
        } else if displayMayFetch == false {
            // Nothing to decide without fetching,
            // and this entrance may not fetch:
            // skipped, exactly as before.
            return NovelUpdateCheckOutcome(
                kind: .skipped, isLinkBroken: nil)
        }
        guard let targetURL = updateCheckTargetURL(
            for: item),
              targetURL.host != nil
        else { return failed }
        // The same episode is never checked twice
        // at once, whatever the entrance: join the
        // running check for this page instead of
        // fetching it again. Showing the page is
        // not updated by the result either way;
        // only the saved copy and the previous /
        // next links move.
        let key = item.id.uuidString + "|"
            + PageArchiveStore.normalizedURLKey(
                targetURL)
        if let jobID = pendingUpdateJudgementJobID(
            itemID: item.id, pageURL: targetURL) {
            // Already fetched; extraction and the
            // judgement are queued. Joining them
            // must not fetch the page again or
            // wait for extraction here.
            onSiteAccessFinished?()
            return NovelUpdateCheckOutcome(
                kind: .queued, isLinkBroken: nil,
                queuedJobID: jobID)
        }
        if var running = updateCheckTasks[key] {
            // A running check past its own deadline
            // (or, with no deadline, past the
            // mode's existing overall limit) is no
            // longer joined forever: this entrance
            // supersedes it below, and the older
            // generation's queued judgement cannot
            // overwrite the newer result. The older
            // fetch itself is not cancelled here;
            // the domain gate still serialises the
            // same host.
            let staleAt = running.deadline
                ?? running.startedAt
                    .addingTimeInterval(
                        TimeInterval(
                            TimeoutSettingsStore
                                .parameters(for: mode)
                                .overallSeconds))
            if Date() < staleAt {
                beginActivity()
                let participantID = UUID()
                running.participants.insert(participantID)
                updateCheckTasks[key] = running
                // Join the running check. Stopping
                // this entrance removes only its
                // participation; the shared fetch
                // is cancelled only when no
                // entrance still waits on it. An
                // extraction job already queued is
                // never cancelled either way.
                // Whoever observes completion cleans
                // the entry up, by identity, so a
                // completed check is never joined
                // again for a stale result.
                let outcome =
                    await withTaskCancellationHandler {
                        await running.task.value
                    } onCancel: {
                        Task { @MainActor [weak self] in
                            self?.participantCancelled(
                                key: key,
                                runningID: running.id,
                                participantID:
                                    participantID)
                        }
                    }
                leaveRunningUpdateCheck(
                    key: key, runningID: running.id,
                    participantID: participantID)
                if updateCheckTasks[key]?.id
                    == running.id {
                    updateCheckTasks[key] = nil
                }
                onSiteAccessFinished?()
                return outcome
            }
            PageDiagnostic.record(
                "更新確認 終わらない確認への合流を自己回復")
            updateCheckTasks[key] = nil
        }
        beginActivity()
        SiteUpdateActivityCenter.shared
            .noteActivity(
                siteID: item.id,
                activity: .updateCheck)
        let generation =
            (updateCheckGenerations[key] ?? 0) + 1
        updateCheckGenerations[key] = generation
        let runningID = UUID()
        let participantID = UUID()
        let task = Task { @MainActor in
            await self.performCheckForUpdate(
                item, targetURL: targetURL, key: key,
                mode: mode, deadline: deadline,
                generation: generation,
                fetchPriority: fetchPriority,
                saveToken: saveToken,
                onSiteAccessFinished:
                    onSiteAccessFinished)
        }
        updateCheckTasks[key] = RunningUpdateCheck(
            id: runningID, generation: generation,
            task: task, startedAt: Date(),
            deadline: deadline,
            participants: [participantID])
        let outcome = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.participantCancelled(
                    key: key, runningID: runningID,
                    participantID: participantID)
            }
        }
        leaveRunningUpdateCheck(
            key: key, runningID: runningID,
            participantID: participantID)
        if updateCheckTasks[key]?.id == runningID {
            updateCheckTasks[key] = nil
        }
        return outcome
    }

    /// One entrance sharing a running check was
    /// stopped. The shared fetch is cancelled
    /// only when that was its last participant.
    private func participantCancelled(
        key: String, runningID: UUID,
        participantID: UUID
    ) {
        guard var running = updateCheckTasks[key],
              running.id == runningID,
              running.participants
                .remove(participantID) != nil
        else { return }
        updateCheckTasks[key] = running
        if running.participants.isEmpty {
            running.task.cancel()
        } else {
            PageDiagnostic.record(
                "更新確認 合流した入口だけ停止し取得は継続")
        }
    }

    private func leaveRunningUpdateCheck(
        key: String, runningID: UUID,
        participantID: UUID
    ) {
        guard var running = updateCheckTasks[key],
              running.id == runningID
        else { return }
        running.participants.remove(participantID)
        updateCheckTasks[key] = running
    }

    private func performCheckForUpdate(
        _ item: LinkItem, targetURL: URL, key: String,
        mode: UpdateMode, deadline: Date?,
        generation: Int,
        fetchPriority: NovelFetchPriority,
        saveToken: PageArchiveStore.SaveToken,
        onSiteAccessFinished: (() -> Void)? = nil
    ) async -> NovelUpdateCheckOutcome {
        func failed(
            _ reason: UpdateFailureReason
        ) -> NovelUpdateCheckOutcome {
            NovelUpdateCheckOutcome(
                kind: .failed, isLinkBroken: nil,
                failureReason: reason)
        }
        var siteAccessFinished = false
        func finishSiteAccess() {
            guard !siteAccessFinished else { return }
            siteAccessFinished = true
            onSiteAccessFinished?()
        }
        defer { finishSiteAccess() }
        let readingURL = progress(for: item)
            .flatMap { URL(string: $0.urlString) }
            .flatMap {
                isContentsURL($0, for: item) ? nil : $0
            }
        guard let gateHost = targetURL.host
        else { return failed(.other) }
        func isCurrentGeneration() -> Bool {
            updateCheckGenerations[key] == generation
        }
        let gateSettings = domainSettings(
            forHost: gateHost)
        guard let gateToken = await NovelDomainGate
            .acquire(
                host: gateHost, settings: gateSettings,
                priority: fetchPriority, mode: mode,
                deadline: deadline, siteID: item.id,
                accessKind: .update)
        else {
            return failed(
                Task.isCancelled ? .stopped
                    : (deadline.map { Date() >= $0 }
                        == true ? .timeLimit : .other))
        }
        var gateReleased = false
        func releaseGate() {
            guard !gateReleased else { return }
            gateReleased = true
            NovelDomainGate.release(
                host: gateHost, token: gateToken)
            finishSiteAccess()
        }
        defer { releaseGate() }
        guard !Task.isCancelled
        else { return failed(.stopped) }

        // What is held for the checked page, before
        // fetching. Missing size/hash records are
        // calculated from the held files this once
        // and stored, as before.
        var held = PageArchiveStore
            .contentFingerprintState(
                itemID: item.id, registeredURL: item.url,
                pageURL: targetURL)
        if var state = held {
            // Missing fingerprints are calculated
            // from the held files off the main
            // actor: reading the held HTML / text
            // and hashing them is plain computation
            // on values, and the domain slot being
            // held meanwhile must not also hold the
            // screen.
            let needsHTML = state.hasArchive
                && state.html == nil
            let needsText = state.hasNovelText
                && state.novelText == nil
            var calculatedHTML:
                PageArchiveStore.ContentFingerprint?
            var calculatedText:
                PageArchiveStore.ContentFingerprint?
            if needsHTML || needsText {
                let itemID = item.id
                let registeredURL = item.url
                let calculated = await Task.detached(
                    priority: .userInitiated
                ) { () -> (
                    html: PageArchiveStore
                        .ContentFingerprint?,
                    text: PageArchiveStore
                        .ContentFingerprint?
                ) in
                    var htmlFingerprint: PageArchiveStore
                        .ContentFingerprint?
                    var textFingerprint: PageArchiveStore
                        .ContentFingerprint?
                    if needsHTML,
                       let html = PageArchiveStore
                           .savedHTML(
                               itemID: itemID,
                               registeredURL:
                                   registeredURL,
                               pageURL: targetURL) {
                        htmlFingerprint =
                            NovelLinkDetector
                                .htmlFingerprint(
                                    html: html)
                    }
                    if needsText,
                       let record = PageArchiveStore
                           .loadNovelText(
                               itemID: itemID,
                               registeredURL:
                                   registeredURL,
                               pageURL: targetURL) {
                        NovelPerformanceCounters
                            .recordFingerprintCalculation()
                        textFingerprint =
                            PageArchiveStore
                                .novelTextFingerprint(
                                    record)
                    }
                    return (htmlFingerprint,
                            textFingerprint)
                }.value
                calculatedHTML = calculated.html
                calculatedText = calculated.text
                if let calculatedHTML {
                    state.html = calculatedHTML
                }
                if let calculatedText {
                    state.novelText = calculatedText
                }
            }
            if calculatedHTML != nil
                || calculatedText != nil,
               !PageArchiveStore.storeContentFingerprints(
                    itemID: item.id,
                    registeredURL: item.url,
                    pageURL: targetURL,
                    html: calculatedHTML,
                    novelText: calculatedText,
                    token: saveToken) {
                // The comparison below still uses
                // the calculated values; a record
                // that could not be stored is
                // calculated again next check, and
                // is not hidden.
                PageDiagnostic.record(
                    "小説更新確認 結果=指紋記録失敗")
            }
            held = state
        }
        let recorded = recordedNovelLinks(
            for: item, pageURL: targetURL)
        var heldPrevious = recorded?.previousURL
        var heldNext = recorded?.nextURL
            ?? knownNextEpisodeURL(
                for: item, after: targetURL)
        if recorded == nil {
            // No save-time record: the held text,
            // then the held HTML judged, name the
            // held links. Reading them and judging
            // the HTML run off the main actor, as
            // with the fetched page below.
            let itemID = item.id
            let registeredURL = item.url
            let initialPrevious = heldPrevious
            let initialNext = heldNext
            let heldFiles = await Task.detached(
                priority: .userInitiated
            ) { () -> (record: NovelExtractedPage?,
                        html: String?) in
                let record = PageArchiveStore
                    .loadNovelText(
                        itemID: itemID,
                        registeredURL: registeredURL,
                        pageURL: targetURL)
                // The held HTML is read only when
                // the record still leaves a side
                // unnamed, as before.
                let needsHTML =
                    (initialPrevious
                        ?? record?.previousURL) == nil
                    || (initialNext
                        ?? record?.nextURL) == nil
                return (
                    record: record,
                    html: needsHTML
                        ? PageArchiveStore.savedHTML(
                            itemID: itemID,
                            registeredURL:
                                registeredURL,
                            pageURL: targetURL)
                        : nil)
            }.value
            if let record = heldFiles.record {
                heldPrevious = heldPrevious
                    ?? record.previousURL
                heldNext = heldNext ?? record.nextURL
            }
            if (heldPrevious == nil || heldNext == nil),
               let html = heldFiles.html {
                let links = await NovelLinkDetector
                    .judgementOffMain(
                        html: html,
                        currentURL: targetURL,
                        item: item, store: self).links
                heldPrevious = heldPrevious
                    ?? links.previous
                heldNext = heldNext ?? links.next
            }
        }

        let configuredTimeout = TimeInterval(
            TimeoutSettingsStore.parameters(for: mode)
                .updateCheckSeconds)
        guard let timeout = UpdateDeadline.timeout(
            configured: configuredTimeout,
            deadline: deadline)
        else { return failed(.timeLimit) }
        // The one fetch. The archive is captured
        // unsaved: nothing is overwritten until the
        // queued judgement says the page changed.
        guard let loaded = await PageSaver.load(
            itemID: item.id, registeredURL: item.url,
            url: targetURL, timeout: timeout,
            save: false, captureArchiveData: true,
            origin: .autoUpdate,
            saveToken: saveToken,
            deadline: deadline,
            offScreenFetch: true,
                acceptResult: {
                NovelDomainGate.isLeaseValid(
                    host: gateHost, token: gateToken)
                    && !Task.isCancelled
                    && isCurrentGeneration()
            })
        else {
            return failed(
                Task.isCancelled ? .stopped
                    : (deadline.map { Date() >= $0 }
                        == true
                        ? .timeLimit : .fetchFailure))
        }
        guard !Task.isCancelled
        else { return failed(.stopped) }
        if let statusCode = loaded.statusCode,
           UpdateLinkBrokenJudgement.isErrorStatus(statusCode) {
            return NovelUpdateCheckOutcome(
                kind: .failed,
                isLinkBroken: UpdateLinkBrokenJudgement
                    .isBroken(statusCode: statusCode),
                failureReason: .errorResponse)
        }
        guard let archiveData = loaded.archiveData
        else {
            return NovelUpdateCheckOutcome(
                kind: .failed, isLinkBroken: false,
                failureReason: .fetchFailure)
        }
        // Taking the HTML out of the archive, the
        // login judgement over it and its
        // fingerprint are plain computation on
        // values: off the main actor, in one
        // detached step, so the same HTML is
        // extracted, judged and hashed once here
        // and the results are carried to the
        // queued half instead of being made again
        // there. The login judgement still comes
        // first in effect: a login screen is a
        // failure and overwrites nothing, and the
        // broken-link mark stays as it was.
        let fetched = await Task.detached(
            priority: .userInitiated
        ) { () -> (
            html: String?,
            login: LoginPageDetector.Assessment?,
            fingerprint: PageArchiveStore
                .ContentFingerprint?
        ) in
            NovelPerformanceCounters
                .recordHTMLExtraction()
            guard let html = PageArchiveStore
                .mainResourceHTML(from: archiveData)
            else { return (nil, nil, nil) }
            return (
                html: html,
                login: NovelLinkDetector
                    .loginAssessment(
                        url: loaded.finalURL,
                        html: html),
                fingerprint: NovelLinkDetector
                    .htmlFingerprint(html: html))
        }.value
        guard let html = fetched.html,
              let loginAssessment = fetched.login,
              let htmlFingerprint = fetched.fingerprint
        else {
            return NovelUpdateCheckOutcome(
                kind: .failed, isLinkBroken: false,
                failureReason: .fetchFailure)
        }
        LoginPageDetector.recordDiagnostic(
            url: loaded.finalURL,
            assessment: loginAssessment,
            entrance: PageArchiveStore.SaveOrigin
                .autoUpdate.rawValue)
        guard !loginAssessment.isLikelyLoginPage else {
            return failed(.login)
        }
        guard isCurrentGeneration(),
              NovelDomainGate.isLeaseValid(
                  host: gateHost, token: gateToken)
        else { return failed(.stopped) }
        let judgement = await NovelLinkDetector
            .judgementOffMain(
                html: html, currentURL: loaded.finalURL,
                item: item, store: self,
                fingerprint: htmlFingerprint)
        let links = judgement.links
        // The judgement ran off-main; a newer
        // check for this page, or a stop, while
        // it ran means this fetched page is no
        // longer the one to queue or record.
        guard isCurrentGeneration(),
              !Task.isCancelled
        else { return failed(.stopped) }
        // Extraction and the changed-or-not
        // judgement are queued separately from the
        // site slot: stage the fetched archive,
        // queue it, release the slot, and return
        // as 判定待ち. The caller, the next site
        // access (manual display first) and
        // prefetch never wait for this extraction;
        // the queued job still runs and reflects
        // its result, including after the update
        // is stopped.
        let jobID = UUID()
        // Staging the fetched archive is a file
        // write of the whole archive: off the main
        // actor, in the same detached shape the
        // staged read in the queued half already
        // uses, so a full update staging one page
        // per site does not stall the screen on
        // each write. Waiting for the write opens
        // a window the synchronous write did not
        // have, so the generation and the clear
        // token are judged again before queueing:
        // a check superseded or cleared while
        // staging is discarded whole (its staged
        // archive removed, nothing queued), the
        // same failure the guards above return,
        // instead of coalescing over a newer
        // check's queued job with this older
        // page. A merely stopped update (cancelled,
        // generation still current) still queues,
        // as before: its queued judgement runs
        // and reflects its result.
        guard let staged = await Task.detached(
            priority: .userInitiated,
            operation: {
                NovelExtractionQueueStore.stageArchive(
                    archiveData, jobID: jobID)
            }).value
        else {
            return NovelUpdateCheckOutcome(
                kind: .failed, isLinkBroken: false,
                failureReason: .prefetchSaveFailure)
        }
        guard isCurrentGeneration(),
              PageArchiveStore.isCurrent(saveToken)
        else {
            if !staged.contains("/"),
               let directory = NovelExtractionQueueStore
                   .stagedDirectory {
                try? FileManager.default.removeItem(
                    at: directory.appendingPathComponent(
                        staged))
            }
            return failed(.stopped)
        }
        let job = NovelExtractionQueueStore.enqueue(
            NovelExtractionJob(
                id: jobID, kind: .updateCheck,
                priority: .normal, sequence: 0,
                createdAt: Date(), siteID: item.id,
                siteTitle: item.title,
                registeredURLString: item.urlString,
                pageURLString:
                    loaded.finalURL.absoluteString,
                normalizedURL:
                    PageArchiveStore.normalizedURLKey(
                        loaded.finalURL),
                forceRetry: true,
                clearGeneration: PageArchiveStore
                    .capturedGeneration(of: saveToken),
                stagedArchiveFileName: staged,
                targetURLString:
                    targetURL.absoluteString,
                etag: loaded.etag,
                lastModified: loaded.lastModified,
                heldHasArchive: held?.hasArchive,
                heldHasNovelText: held?.hasNovelText,
                heldHTMLFingerprint: held?.html,
                heldNovelTextFingerprint:
                    held?.novelText,
                heldPreviousURLString:
                    heldPrevious?.absoluteString,
                heldNextURLString:
                    heldNext?.absoluteString,
                linksPreviousURLString:
                    links.previous?.absoluteString,
                linksNextURLString:
                    links.next?.absoluteString,
                readingURLString:
                    readingURL?.absoluteString,
                updateGeneration: generation))
        pendingUpdateJudgements[key] = job.id
        carriedFetchedPageJudgements[job.id] =
            CarriedFetchedPageJudgement(
                pageURL: loaded.finalURL,
                htmlFingerprint: htmlFingerprint)
        NovelExtractionQueue.shared.start()
        releaseGate()
        // The fetched page's links are known now,
        // before extraction: record them so
        // prefetch starting from here follows the
        // new next link instead of fetching this
        // page again to learn it. Saving the page
        // itself still waits for the judgement.
        // A removal since this check began records
        // nothing: the queued job is discarded by
        // its generation, and the relations must
        // not outlive the cleared page either.
        if PageArchiveStore.isCurrent(saveToken) {
            recordEpisodeLinks(
                itemID: item.id,
                current: loaded.finalURL,
                previous: links.previous,
                next: links.next)
            applyNextEpisodeExists(
                item: item, targetURL: targetURL,
                readingURL: readingURL,
                links: (previous: links.previous,
                        next: links.next))
        }
        // This episode's acquisition completed in
        // this update (its save / judgement
        // continues in the extraction queue): the
        // failure screen's one line names it until
        // the next completed episode replaces it.
        if let episode = episodeNumber(
            for: item, pageURL: loaded.finalURL) {
            SiteUpdateEpisodeProgressCenter.shared
                .noteCompletedEpisode(
                    siteID: item.id, episode: episode)
        }
        return NovelUpdateCheckOutcome(
            kind: .queued, isLinkBroken: nil,
            queuedJobID: job.id)
    }

    /// The queued half of the unified update
    /// check: extraction, the existing body-text
    /// size/hash changed-or-not judgement, saving
    /// a changed page, contents recording, and
    /// the relation / total / next-episode
    /// reflection. Runs in the serial extraction
    /// queue, never under a domain slot. The shown
    /// page is never replaced by the result.
    func completeQueuedUpdateCheck(
        _ job: NovelExtractionJob
    ) async -> NovelExtractionResult {
        defer {
            pendingUpdateJudgements =
                pendingUpdateJudgements.filter {
                    $0.value != job.id
                }
            carriedFetchedPageJudgements[job.id] = nil
        }
        let failed = NovelUpdateCheckOutcome(
            kind: .failed, isLinkBroken: nil)
        func failure(
            _ outcome: NovelUpdateCheckOutcome = failed,
            signature:
                NovelExtractionSettingsSignature? = nil
        ) -> NovelExtractionResult {
            NovelExtractionResult(
                outcome: .updateFailed,
                signature: signature,
                updateOutcome: outcome)
        }
        guard let item = registration(for: job.siteID),
              let pageURL = job.pageURL,
              let targetURL = job.targetURLString
                  .flatMap(URL.init(string:))
        else { return failure() }
        let key = item.id.uuidString + "|"
            + PageArchiveStore.normalizedURLKey(
                targetURL)
        func isCurrentGeneration() -> Bool {
            guard let generation = job.updateGeneration,
                  let current =
                      updateCheckGenerations[key]
            else { return true }
            return current == generation
        }
        if !isCurrentGeneration() {
            // A newer check for this page started
            // after this fetch; its result stands.
            return failure()
        }
        // A saved-page removal since this check
        // began discards the whole judgement: the
        // fetched page is not saved back, its
        // contents are not recorded and the
        // last-checked date is not stamped.
        if let token = job.saveToken,
           !PageArchiveStore.isCurrent(token) {
            return NovelExtractionResult(
                outcome: .superseded,
                updateOutcome: failed)
        }
        // The staged archive is read off the main
        // actor; it is a file read, not screen
        // work.
        let stagedFileName = job.stagedArchiveFileName
        guard let archiveData = await Task.detached(
            priority: .userInitiated,
            operation: {
                NovelExtractionQueueStore
                    .stagedArchiveData(
                        fileName: stagedFileName)
            }).value
        else { return failure() }
        // The fetch half hashed this page's HTML
        // and carried the fingerprint here, so
        // it is not hashed again. The HTML and
        // its login judgement are not carried
        // (see `CarriedFetchedPageJudgement`):
        // with a carried fingerprint the
        // preparation below still takes the
        // HTML out and judges login. Only a job
        // that outlived the process (no carried
        // fingerprint) judges here, off the main
        // actor in the same detached shape, and
        // that branch hands the HTML and login
        // judgement it just made to the
        // preparation instead of discarding the
        // HTML for it to take out and judge
        // again.
        let htmlFingerprint: PageArchiveStore
            .ContentFingerprint
        var precomputedHTMLAndLogin: (
            html: String?,
            login: LoginPageDetector.Assessment?
        )?
        if let carried =
                carriedFetchedPageJudgements[job.id],
           PageArchiveStore.normalizedURLKey(
               carried.pageURL)
               == PageArchiveStore.normalizedURLKey(
                   pageURL) {
            htmlFingerprint = carried.htmlFingerprint
        } else {
            let fetched = await Task.detached(
                priority: .userInitiated
            ) { () -> (
                html: String?,
                login: LoginPageDetector.Assessment?,
                fingerprint: PageArchiveStore
                    .ContentFingerprint?
            ) in
                NovelPerformanceCounters
                    .recordHTMLExtraction()
                guard let html = PageArchiveStore
                    .mainResourceHTML(
                        from: archiveData)
                else { return (nil, nil, nil) }
                return (
                    html: html,
                    login: NovelLinkDetector
                        .loginAssessment(
                            url: pageURL, html: html),
                    fingerprint: NovelLinkDetector
                        .htmlFingerprint(html: html))
            }.value
            guard let html = fetched.html,
                  let loginAssessment = fetched.login,
                  let fingerprint = fetched.fingerprint
            else { return failure() }
            guard !loginAssessment.isLikelyLoginPage
            else {
                return NovelExtractionResult(
                    outcome: .login,
                    updateOutcome: failed)
            }
            htmlFingerprint = fingerprint
            precomputedHTMLAndLogin = (
                html: html, login: loginAssessment)
        }
        let links: (previous: URL?, next: URL?) = (
            previous: job.linksPreviousURLString
                .flatMap(URL.init(string:)),
            next: job.linksNextURLString
                .flatMap(URL.init(string:)))
        let heldPrevious = job.heldPreviousURLString
            .flatMap(URL.init(string:))
        let heldNext = job.heldNextURLString
            .flatMap(URL.init(string:))
        let readingURL = job.readingURLString
            .flatMap(URL.init(string:))

        beginEpisodeNumbersBatch(itemID: item.id)
        defer { endEpisodeNumbersBatch(itemID: item.id) }
        let snapshot = snapshotReadingPosition(
            itemID: item.id)
        defer {
            restoreReadingPosition(
                itemID: item.id, snapshot: snapshot)
        }

        // Compare-only preparation: a contents
        // page's recording is carried, not written,
        // until the page is judged changed.
        let compared = await NovelBodyExtractionService
            .prepare(
                itemID: item.id,
                registeredURL: item.url,
                pageURL: pageURL,
                archiveData: archiveData,
                shouldRecordContentsPage: false,
                judgedLinks: links,
                precomputedHTMLAndLogin:
                    precomputedHTMLAndLogin,
                token: job.saveToken)
        if compared.outcome == .superseded {
            return NovelExtractionResult(
                outcome: .superseded,
                updateOutcome: failed)
        }
        if compared.outcome == .login {
            return NovelExtractionResult(
                outcome: .login, updateOutcome: failed)
        }
        func sameLink(_ lhs: URL?, _ rhs: URL?) -> Bool {
            switch (lhs, rhs) {
            case (nil, nil): return true
            case let (lhs?, rhs?):
                return PageArchiveStore
                    .normalizedURLKey(lhs)
                    == PageArchiveStore
                        .normalizedURLKey(rhs)
            default: return false
            }
        }
        let heldExists = job.heldHasArchive != nil
            || job.heldHasNovelText != nil
        let isFresh: Bool
        if !heldExists {
            isFresh = true
        } else if !sameLink(heldPrevious, links.previous)
            || !sameLink(heldNext, links.next) {
            isFresh = true
        } else if job.heldHasNovelText == true,
                  let record = compared.record {
            // Hashing the whole extracted record
            // is plain computation on a value: off
            // the main actor.
            let candidate = await Task.detached(
                priority: .userInitiated
            ) {
                NovelPerformanceCounters
                    .recordFingerprintCalculation()
                return PageArchiveStore
                    .novelTextFingerprint(record)
            }.value
            isFresh = candidate == nil
                || job.heldNovelTextFingerprint == nil
                || candidate
                    != job.heldNovelTextFingerprint
        } else if job.heldHasArchive == true {
            // The fetched HTML's fingerprint was
            // already calculated once, at fetch
            // time or above; it is not hashed
            // again here.
            isFresh = job.heldHTMLFingerprint == nil
                || htmlFingerprint
                    != job.heldHTMLFingerprint
        } else {
            isFresh = true
        }

        func applyNextEpisode() {
            applyNextEpisodeExists(
                item: item, targetURL: targetURL,
                readingURL: readingURL, links: links)
        }

        // Deleted while preparing (site, saved
        // page, cleanup, restore): save, record
        // and stamp nothing for the deleted job.
        guard NovelExtractionQueueStore.contains(
            jobID: job.id)
        else {
            return NovelExtractionResult(
                outcome: .superseded,
                updateOutcome: failed)
        }

        // Extraction failure is recorded with its
        // settings even when the page itself is
        // judged unchanged by HTML.
        let failureSignature =
            compared.outcome == .failed
                ? compared.signature : nil

        // The queue completion stamps the
        // last-checked date itself, through the
        // targeted metadata entrance, so stopping
        // the update caller (or its deadline)
        // after the fetch cannot lose the
        // reflection when extraction finishes.
        // The foreground reflects the named row
        // from the notification without a reload.
        func stampChecked() -> Bool {
            let date = Date()
            if stampLastChecked(
                ids: [item.id], at: date)
                .contains(item.id) {
                return true
            }
            // Already stamped at or after this
            // moment (a page this update saved
            // stamped it first): the date stands
            // and never moves backwards, and
            // that is still a confirmed check.
            // Anything else means the write did
            // not land.
            return CoreDatabase
                .loadSites(ids: [item.id]).first?
                .lastCheckedAt
                .map { $0 >= date } ?? false
        }

        if !isFresh {
            // Unchanged by judgement, but the
            // fetched episode itself still
            // extracts: when no body text is held
            // and this fetch extracted, install it
            // (discarding page data when that
            // setting is on) instead of leaving
            // the episode unextracted. Other
            // saved pages are not touched.
            if job.heldHasNovelText != true,
               let comparedRecord = compared.record {
                // Before writing: the job must
                // still stand, no removal may have
                // superseded it, and no newer check
                // for this page may have started.
                // The shown page is never replaced
                // by this path; only the held text
                // is installed, under the same
                // expected-fingerprint guard inside
                // the install itself.
                guard NovelExtractionQueueStore
                        .contains(jobID: job.id),
                      isCurrentGeneration(),
                      job.saveToken.map(
                          PageArchiveStore.isCurrent)
                          ?? true
                else {
                    return NovelExtractionResult(
                        outcome: .superseded,
                        updateOutcome: failed)
                }
                // Installing the text is file and
                // catalogue work under the archive
                // store's own lock: off the main
                // actor, in the same detached shape
                // as the changed page's save below,
                // instead of holding the screen for
                // it. The expected fingerprint is
                // the one already calculated for
                // this fetched page, not a fresh
                // extraction and hash of the archive.
                let replaced = await Task.detached(
                    priority: .userInitiated
                ) {
                    PageArchiveStore.replaceNovelText(
                        itemID: item.id,
                        registeredURL: item.url,
                        pageURL: pageURL,
                        record: comparedRecord,
                        linkRecord: compared.linkRecord,
                        expectedHTMLFingerprint:
                            htmlFingerprint,
                        discardPageData:
                            compared.discardPageData,
                        token: job.saveToken)
                }.value
                if !replaced {
                    // The text install or its chain,
                    // owners or catalogue record
                    // failed: not a cache success.
                    // A removal meanwhile is
                    // superseded, as elsewhere.
                    if let token = job.saveToken,
                       !PageArchiveStore
                           .isCurrent(token) {
                        return NovelExtractionResult(
                            outcome: .superseded,
                            updateOutcome: failed)
                    }
                    return failure(
                        NovelUpdateCheckOutcome(
                            kind: .failed,
                            isLinkBroken: false),
                        signature: failureSignature)
                }
            }
            if compared.contentsRecording != nil {
                if let token = job.saveToken,
                   !PageArchiveStore.isCurrent(token) {
                    return NovelExtractionResult(
                        outcome: .superseded,
                        updateOutcome: failed)
                }
                await NovelBodyExtractionService
                    .recordContentsPage(from: compared)
            }
            guard NovelExtractionQueueStore.contains(
                jobID: job.id)
            else {
                return NovelExtractionResult(
                    outcome: .superseded,
                    updateOutcome: failed)
            }
            if let token = job.saveToken,
               !PageArchiveStore.isCurrent(token) {
                return NovelExtractionResult(
                    outcome: .superseded,
                    updateOutcome: failed)
            }
            guard stampChecked() else {
                return failure(
                    NovelUpdateCheckOutcome(
                        kind: .failed,
                        isLinkBroken: false),
                    signature: failureSignature)
            }
            recordEpisodeLinks(
                itemID: item.id, current: pageURL,
                previous: links.previous,
                next: links.next)
            applyNextEpisode()
            PageDiagnostic.record(
                "小説更新確認 結果=キャッシュ")
            return NovelExtractionResult(
                outcome: .updateCache,
                signature: failureSignature,
                updateOutcome: NovelUpdateCheckOutcome(
                    kind: .cache, isLinkBroken: false))
        }

        // Changed: save the fetched page with
        // its extraction in one install first,
        // then record a contents page, so a
        // failed save leaves no contents records
        // for a page that was not kept. Held
        // text stands when this fetch could not
        // be extracted. Before writing, the job
        // must still stand, no removal may have
        // superseded it, and no newer check for
        // this page may have started; the shown
        // page is never replaced by the save.
        guard NovelExtractionQueueStore.contains(
                jobID: job.id),
              isCurrentGeneration(),
              job.saveToken.map(
                  PageArchiveStore.isCurrent) ?? true
        else {
            return NovelExtractionResult(
                outcome: .superseded,
                updateOutcome: failed)
        }
        let novelDomain = registeredDomain(
            forHost: pageURL.host)
        let saved = await Task.detached(
            priority: .userInitiated
        ) {
            PageArchiveStore.save(
                itemID: item.id,
                registeredURL: item.url,
                pageURL: pageURL, data: archiveData,
                etag: job.etag,
                lastModified: job.lastModified,
                novelExtraction: compared.record,
                novelLinkRecord: compared.linkRecord,
                discardPageData:
                    compared.discardPageData,
                preserveNovelText:
                    compared.record == nil
                    && job.heldHasNovelText == true,
                precomputedHTMLFingerprint:
                    htmlFingerprint,
                novelDomain: novelDomain,
                token: job.saveToken,
                origin: .autoUpdate)
        }.value
        let isComplete = await Task.detached(
            priority: .userInitiated
        ) {
            PageArchiveStore.savedPageState(
                itemID: item.id,
                registeredURL: item.url,
                pageURL: pageURL).isComplete
        }.value
        guard saved, isComplete
        else {
            return failure(
                NovelUpdateCheckOutcome(
                    kind: .failed, isLinkBroken: false),
                signature: failureSignature)
        }
        if compared.contentsRecording != nil {
            if let token = job.saveToken,
               !PageArchiveStore.isCurrent(token) {
                return NovelExtractionResult(
                    outcome: .superseded,
                    updateOutcome: failed)
            }
            await NovelBodyExtractionService
                .recordContentsPage(from: compared)
        }
        guard NovelExtractionQueueStore.contains(
            jobID: job.id)
        else {
            return NovelExtractionResult(
                outcome: .superseded,
                updateOutcome: failed)
        }
        if let token = job.saveToken,
           !PageArchiveStore.isCurrent(token) {
            return NovelExtractionResult(
                outcome: .superseded,
                updateOutcome: failed)
        }
        guard stampChecked() else {
            return failure(
                NovelUpdateCheckOutcome(
                    kind: .failed, isLinkBroken: false),
                signature: failureSignature)
        }
        recordEpisodeLinks(
            itemID: item.id, current: pageURL,
            previous: links.previous, next: links.next)
        noteRememberedTotal(for: item)
        noteSavedPagesChanged(for: item)
        applyNextEpisode()
        PageDiagnostic.record(
            "小説更新確認 結果=取得")
        return NovelExtractionResult(
            outcome: .updateFresh,
            signature: failureSignature,
            updateOutcome: NovelUpdateCheckOutcome(
                kind: .fresh, isLinkBroken: false))
    }

    private func applyNextEpisodeExists(
        _ exists: Bool, item: LinkItem,
        progress: NovelProgress
    ) {
        var updated = progressByItem[item.id.uuidString] ?? progress
        // The user may have moved on while checking; only apply to the
        // same current episode.
        guard updated.urlString == progress.urlString else { return }
        // Not finding a next link does not prove there
        // is none (wordings may be unregistered), so it
        // stays unknown and is judged again next time.
        // The total is not raised here either: only a
        // successful save of the next page raises it.
        updated.hasNext = exists ? true : nil
        updated.updatedAt = Date()
        mutateNovelData(keys: [item.id.uuidString]) {
            progressByItem[item.id.uuidString] = updated
        }
    }

    /// The next-episode existence a fetched page
    /// proves, applied the same way when site
    /// access ends (so prefetch and the reading
    /// screen can use the new next link without
    /// waiting for extraction) and again when
    /// the queued judgement finishes.
    private func applyNextEpisodeExists(
        item: LinkItem, targetURL: URL,
        readingURL: URL?,
        links: (previous: URL?, next: URL?)
    ) {
        guard let progress = progress(for: item),
              URL(string: progress.urlString).map({
                  !isContentsURL($0, for: item)
              }) ?? false
        else { return }
        let checksReadingPage = readingURL.map {
            PageArchiveStore.normalizedURLKey($0)
                == PageArchiveStore
                    .normalizedURLKey(targetURL)
        } ?? false
        let exists: Bool
        if checksReadingPage {
            exists = links.next != nil
        } else if let readingURL {
            exists = recordedNovelLinks(
                for: item, pageURL: readingURL)?
                .nextURL != nil
                || knownNextEpisodeURL(
                    for: item, after: readingURL)
                    != nil
        } else {
            exists = links.next != nil
        }
        applyNextEpisodeExists(
            exists, item: item, progress: progress)
    }

}


/// What an update response says about the
/// broken-link mark, one judgement for the screen
/// update and the background update, novels and
/// ordinary sites alike: a page that came back
/// clears the mark, a "no such page" answer sets
/// it, and a login-required answer says nothing
/// (the page may well exist behind the login), so
/// the mark stays. No response at all also says
/// nothing; callers keep the mark then too.
enum UpdateLinkBrokenJudgement {
    /// The one error-status judgement: a response
    /// of 400 or more is an error page, never a
    /// page to save, record or show as the work.
    /// Every entrance (display, unified check,
    /// prefetch, pending fetch, background check)
    /// asks here instead of comparing on its own.
    static func isErrorStatus(_ statusCode: Int) -> Bool {
        statusCode >= 400
    }

    static func isBroken(statusCode: Int) -> Bool? {
        if statusCode == 401 || statusCode == 403
            || statusCode == 405 {
            return nil
        }
        return isErrorStatus(statusCode)
    }
}

// MARK: - Link detection (generic, DOM only; no crawling or prefetching)

/// Everything a previous/next judgement reads
/// besides the page's links, as a value: the
/// settings (whole, for the novel-domain
/// judgement, and this host's domain settings,
/// for the wordings and patterns), the
/// registration's contents pages, and whether
/// the page is already known as an episode page
/// through the base page, the reading position,
/// the chain or the episode list. Captured on
/// the main actor from the store, then the
/// judgement itself is a pure function of this
/// value and the links, so a caller that will
/// judge off the main actor snapshots this
/// first and hands the value over instead of
/// reaching back into the store.
struct NovelLinkJudgementContext: Equatable {
    var settings: NovelSettings
    var domainSettings: NovelDomainSettings
    var itemID: UUID?
    var contentsURLs: [URL]
    var isBasePage: Bool
    var isReadingPositionPage: Bool
    var isChainedEpisodePage: Bool
    var isListedEpisodePage: Bool
    /// The chained episode number captured with
    /// the material, for the shown page's
    /// placement after its relations are
    /// recorded (see
    /// `NovelStore.recordShownEpisode`). The
    /// outer nil means no number was captured
    /// (a contents page, no registration); the
    /// inner nil means the chain does not place
    /// the page. Carried so the placement does
    /// not count the whole chain a second time
    /// in the same showing when the record
    /// changed no chain.
    var chainedEpisodePosition: Int?? = nil
}

/// One HTML page's previous/next judgement,
/// carried between the steps that would
/// otherwise judge the same HTML again (the
/// update check, extraction, the relation
/// record, the next prefetch step). It names
/// the settings and contents pages it was
/// judged under, so a carrier can tell whether
/// it still stands before reusing it.
struct NovelPageJudgement: Equatable {
    var links: NovelLinkSet
    var currentURL: URL
    var itemID: UUID?
    var settings: NovelSettings
    /// The store's settings version this was
    /// judged under, when judged through the
    /// store, so a carrier can tell whether the
    /// settings still stand by comparing one
    /// number instead of the whole settings
    /// value. Nil for a judgement made from a
    /// captured context value alone.
    var settingsVersion: Int? = nil
    var contentsURLStrings: [String]
}

enum NovelLinkDetector {
    static let extractScript = """
    (function() {
      var anchors = Array.from(document.querySelectorAll('a[href]'));
      var items = anchors.slice(0, 5000).map(function(a) {
        return {
          text: (a.innerText || a.textContent || '').trim().replace(/\\s+/g, ' ').slice(0, 80),
          label: (a.getAttribute('aria-label') || a.getAttribute('title') || '').trim().slice(0, 80),
          elementID: (a.getAttribute('id') || '').trim().slice(0, 80),
          elementClass: (a.getAttribute('class') || '').trim().replace(/\\s+/g, ' ').slice(0, 80),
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
        var elementID: String
        var elementClass: String
        var rel: String
        var href: String

        private enum CodingKeys: String, CodingKey {
            case text, label, elementID, elementClass, rel, href
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(
                keyedBy: CodingKeys.self)
            text = try container.decodeIfPresent(
                String.self, forKey: .text) ?? ""
            label = try container.decodeIfPresent(
                String.self, forKey: .label) ?? ""
            elementID = try container.decodeIfPresent(
                String.self, forKey: .elementID) ?? ""
            elementClass = try container.decodeIfPresent(
                String.self, forKey: .elementClass) ?? ""
            rel = try container.decodeIfPresent(
                String.self, forKey: .rel) ?? ""
            href = try container.decodeIfPresent(
                String.self, forKey: .href) ?? ""
        }
    }

    /// One extracted link, in the shape both extraction
    /// paths produce: the DOM script for the page being
    /// shown and the saved-HTML scan for prefetching.
    /// The registered wordings are judged against the
    /// text, the label (aria-label / title), the id and
    /// the class, in that order within one wording.
    struct ExtractedLink {
        var text: String
        var label: String
        var elementID: String
        var elementClass: String
        var rel: String
        var url: URL
    }

    /// Wording comparison basis: surrounding whitespace
    /// (including full-width spaces) trimmed from both
    /// the registered wording and the link text, then
    /// compared by the entry's match kind. Nothing
    /// else is folded, and the wording is literal text
    /// ("*" and "\" have no special meaning).
    static func trimmedWording(_ text: String) -> String {
        text.trimmingCharacters(
            in: CharacterSet.whitespacesAndNewlines
                .union(CharacterSet(charactersIn: "\u{3000}")))
    }

    /// Same page: query differences are different pages,
    /// fragment differences are the same page. The one
    /// normalisation, shared with saved pages.
    static func isSamePage(_ lhs: URL, _ rhs: URL) -> Bool {
        PageArchiveStore.normalizedURLKey(lhs)
            == PageArchiveStore.normalizedURLKey(rhs)
    }

    /// Kept for callers that only need host + path
    /// identity. Episode judgement does not use this:
    /// it uses `isSamePage`.
    static func samePath(_ lhs: URL, _ rhs: URL) -> Bool {
        PageArchiveStore.hasSameHost(lhs, rhs)
            && lhs.pathComponents.filter { $0 != "/" }
                == rhs.pathComponents.filter { $0 != "/" }
    }

    private enum Kind { case next, previous }

    /// One link as judged, before choosing.
    private struct Candidate {
        var text: String
        var label: String
        var elementID: String
        var elementClass: String
        var url: URL
        var kind: Kind?
        var reason: String?
        var decision: String
        var isCandidate: Bool
        /// Choosing priority within one direction: rel
        /// first, then the wording list order (topmost
        /// matching wording first), then page order.
        var isRel: Bool = false
        var wordingIndex: Int = Int.max
        var pageIndex: Int = 0
        /// The same judgement with the contents
        /// wordings, for paging inside the contents.
        var contentsKind: Kind? = nil
        var contentsReason: String? = nil
        var contentsIsCandidate: Bool = false
        var contentsIsRel: Bool = false
        var contentsWordingIndex: Int = Int.max
    }

    /// Captures the judgement material for one
    /// page from the store, once: the chain and
    /// episode-list signals are each asked a
    /// single time here, where the judgement
    /// itself used to ask them twice.
    @MainActor
    static func judgementContext(
        store: NovelStore, item: LinkItem?,
        currentURL: URL
    ) -> NovelLinkJudgementContext {
        let contentsURLs = item.map {
            store.contentsURLs(for: $0)
        } ?? []
        let atContents = contentsURLs.contains {
            isSamePage(currentURL, $0)
        }
        var isBasePage = false
        var isReadingPositionPage = false
        var isChainedEpisodePage = false
        var isListedEpisodePage = false
        var chainedEpisodePosition: Int?? = nil
        if let item, !atContents {
            isBasePage = store.baseURL(for: item).map {
                isSamePage(currentURL, $0)
            } ?? false
            isReadingPositionPage = store.progress(
                for: item).flatMap {
                    URL(string: $0.urlString)
                }.map {
                    isSamePage(currentURL, $0)
                } ?? false
            chainedEpisodePosition = store
                .episodePosition(
                    for: item, url: currentURL)
            isChainedEpisodePage =
                (chainedEpisodePosition ?? nil) != nil
            isListedEpisodePage = store.derivedEpisode(
                itemID: item.id, url: currentURL) != nil
        }
        return NovelLinkJudgementContext(
            settings: store.settings,
            domainSettings: store.domainSettings(
                forHost: currentURL.host),
            itemID: item?.id,
            contentsURLs: contentsURLs,
            isBasePage: isBasePage,
            isReadingPositionPage: isReadingPositionPage,
            isChainedEpisodePage: isChainedEpisodePage,
            isListedEpisodePage: isListedEpisodePage,
            chainedEpisodePosition:
                chainedEpisodePosition)
    }

    @MainActor
    private static func judge(
        links: [ExtractedLink],
        currentURL: URL, item: LinkItem?,
        browsingContents: Bool, store: NovelStore
    ) -> NovelLinkSet {
        judge(
            links: links, currentURL: currentURL,
            browsingContents: browsingContents,
            context: judgementContext(
                store: store, item: item,
                currentURL: currentURL))
    }

    /// Judges every link of a page. Previous/next are
    /// decided only by rel="prev"/"next" and the domain
    /// settings' registered wordings (each compared by
    /// its own match kind, in list order from the top);
    /// there is no built-in wording, contents
    /// wording, heading or URL-shape judgement. When
    /// episode regex patterns are registered, a wording
    /// match whose target (path + query) matches none of
    /// the valid patterns is passed over and the search
    /// continues; invalid patterns are ignored one by
    /// one. While browsing the contents, a link back to
    /// the contents path (contents pagination, even when
    /// its wording matches "next") is not an episode
    /// link, unless a registered pattern matches it.
    /// The judgement itself, pure in the links
    /// and the captured context: no store, no
    /// main actor. The shown page, fetched HTML
    /// and an off-main caller holding a context
    /// value all judge through this one body.
    private static func judge(
        links: [ExtractedLink],
        currentURL: URL,
        browsingContents: Bool,
        context: NovelLinkJudgementContext
    ) -> NovelLinkSet {
        NovelPerformanceCounters
            .recordPreviousNextJudgement()
        let settings = context.domainSettings
        let previousWordings = settings.previousWording
            .filter { !$0.isEmpty }
        let nextWordings = settings.nextWording
            .filter { !$0.isEmpty }
        let contentsPreviousWordings =
            settings.contentsPreviousWording
                .filter { !$0.isEmpty }
        let contentsNextWordings =
            settings.contentsNextWording
                .filter { !$0.isEmpty }
        /// The topmost wording entry matching this link,
        /// with its position in the list (that position
        /// is the priority) and which judgement material
        /// it matched: text first, then label, id, class.
        func firstMatch(
            in wordings: [NovelWording],
            link: ExtractedLink
        ) -> (index: Int, entry: NovelWording,
              material: String)? {
            let materials: [(name: String, value: String)] = [
                ("リンク文言", link.text),
                ("補助文言", link.label),
                ("id", link.elementID),
                ("class", link.elementClass),
            ]
            for (index, entry) in wordings.enumerated() {
                for material in materials
                where entry.matches(material.value) {
                    return (index, entry, material.name)
                }
            }
            return nil
        }
        let patterns =
            settings.compiledEpisodeRegexPatterns
        func matchesPatterns(_ url: URL) -> Bool {
            guard !patterns.isEmpty else { return true }
            return settings
                .matchesEpisodeRegexPatterns(url)
        }
        let contentsURLs = context.contentsURLs
        func isRegisteredContents(_ url: URL) -> Bool {
            contentsURLs.contains {
                isSamePage(url, $0)
            }
        }
        func sharesContentsPath(_ url: URL) -> Bool {
            contentsURLs.contains { samePath(url, $0) }
        }
        var judged: [Candidate] = []
        for (pageIndex, rawLink) in links.enumerated() {
            let link = ExtractedLink(
                text: trimmedWording(rawLink.text),
                label: trimmedWording(rawLink.label),
                elementID: trimmedWording(rawLink.elementID),
                elementClass: trimmedWording(
                    rawLink.elementClass),
                rel: rawLink.rel, url: rawLink.url)
            let text = link.text
            let label = link.label
            guard context.settings.registeredDomain(
                forHost: link.url.host) != nil else {
                judged.append(Candidate(
                    text: text, label: label,
                    elementID: link.elementID,
                    elementClass: link.elementClass,
                    url: link.url, kind: nil, reason: nil,
                    decision: "小説ドメイン外のため候補外",
                    isCandidate: false,
                    pageIndex: pageIndex))
                continue
            }
            if isSamePage(link.url, currentURL) {
                judged.append(Candidate(
                    text: text, label: label,
                    elementID: link.elementID,
                    elementClass: link.elementClass,
                    url: link.url, kind: nil, reason: nil,
                    decision: "同じページのため候補外",
                    isCandidate: false,
                    pageIndex: pageIndex))
                continue
            }
            let relTokens = link.rel.lowercased()
                .split(separator: " ").map(String.init)
            /// One direction judgement from one wording
            /// pair: rel first, then the wordings in
            /// list order from the top. A link matching
            /// both directions belongs to the direction
            /// whose matching wording sits higher (next
            /// wins a tie, as before). Used for both the
            /// episode wordings and the contents
            /// wordings, so the two never drift apart.
            func direction(
                previousWordings: [NovelWording],
                nextWordings: [NovelWording],
                previousLabel: String,
                nextLabel: String
            ) -> (kind: Kind?, reason: String?,
                  isRel: Bool, wordingIndex: Int) {
                if relTokens.contains("next") {
                    return (.next, "rel=\"next\"",
                            true, Int.max)
                }
                if relTokens.contains("prev")
                    || relTokens.contains("previous") {
                    return (.previous, "rel=\"prev\"",
                            true, Int.max)
                }
                let nextMatch = firstMatch(
                    in: nextWordings, link: link)
                let previousMatch = firstMatch(
                    in: previousWordings, link: link)
                func wordingReason(
                    _ label: String,
                    _ match: (index: Int,
                              entry: NovelWording,
                              material: String)
                ) -> String {
                    "\(label)文言「\(match.entry.trimmedText)」に\(match.entry.matchKind.label)（判定材料：\(match.material)）"
                }
                switch (nextMatch, previousMatch) {
                case let (next?, previous?)
                    where previous.index < next.index:
                    return (.previous,
                            wordingReason(
                                previousLabel, previous),
                            false, previous.index)
                case let (next?, _):
                    return (.next,
                            wordingReason(
                                nextLabel, next),
                            false, next.index)
                case let (nil, previous?):
                    return (.previous,
                            wordingReason(
                                previousLabel, previous),
                            false, previous.index)
                case (nil, nil):
                    return (nil, nil, false, Int.max)
                }
            }
            let episode = direction(
                previousWordings: previousWordings,
                nextWordings: nextWordings,
                previousLabel: "前へ", nextLabel: "次へ")
            let contents = direction(
                previousWordings: contentsPreviousWordings,
                nextWordings: contentsNextWordings,
                previousLabel: "目次前へ",
                nextLabel: "目次次へ")
            // Episode candidacy, as before: a registered
            // contents page and contents pagination are
            // never episode links (a registered pattern
            // matching the target rescues a genuine
            // episode link on the contents path), and a
            // target matching no registered pattern is
            // passed over.
            var episodeDecision: String
            var episodeCandidate = false
            if isRegisteredContents(link.url) {
                episodeDecision = "目次ページのため候補外"
            } else if episode.kind == nil {
                episodeDecision =
                    "前へ・次へ文言にもrelにも一致しないため候補外"
            } else if browsingContents,
                      sharesContentsPath(link.url),
                      patterns.isEmpty
                        || !matchesPatterns(link.url) {
                episodeDecision =
                    "目次ページ送りのため小説の前へ・次へとして扱わない"
            } else if !matchesPatterns(link.url) {
                episodeDecision =
                    "文言は一致したが、リンク先が小説ページ正規表現に当たらないため候補外"
            } else {
                episodeDecision = "候補"
                episodeCandidate = true
            }
            // Contents candidacy, only while browsing
            // the contents: the contents wordings decide,
            // and the target must stay inside the
            // contents (a registered contents page, or
            // the same path with a different query, as
            // contents pagination links are). The href
            // is used exactly as the page carries it;
            // no query parameter is ever assembled. The
            // episode regex does not filter contents
            // paging.
            var contentsCandidate = false
            if browsingContents, contents.kind != nil,
               isRegisteredContents(link.url)
                || sharesContentsPath(link.url) {
                contentsCandidate = true
            }
            let decision: String
            if episodeCandidate, contentsCandidate {
                decision = "候補（本文・目次）"
            } else if contentsCandidate {
                decision = "目次候補（\(episodeDecision)）"
            } else {
                decision = episodeDecision
            }
            judged.append(Candidate(
                text: text, label: label,
                elementID: link.elementID,
                elementClass: link.elementClass,
                url: link.url,
                kind: episode.kind,
                reason: episode.reason,
                decision: decision,
                isCandidate: episodeCandidate
                    || contentsCandidate,
                isRel: episode.isRel,
                wordingIndex: episode.wordingIndex,
                pageIndex: pageIndex,
                contentsKind: contents.kind,
                contentsReason: contents.reason,
                contentsIsCandidate: contentsCandidate,
                contentsIsRel: contents.isRel,
                contentsWordingIndex:
                    contents.wordingIndex))
        }
        // Choosing priority: rel first, then the
        // wording list order from the top (the first
        // matching wording wins), then page order.
        func choose(_ kind: Kind) -> Candidate? {
            judged.filter {
                $0.isCandidate && $0.kind == kind
            }.min {
                ($0.isRel ? 0 : 1, $0.wordingIndex,
                 $0.pageIndex)
                    < ($1.isRel ? 0 : 1, $1.wordingIndex,
                       $1.pageIndex)
            }
        }
        let previous = choose(.previous)
        let next = choose(.next)
        func chooseContents(_ kind: Kind) -> Candidate? {
            judged.filter {
                $0.contentsIsCandidate
                    && $0.contentsKind == kind
            }.min {
                ($0.contentsIsRel ? 0 : 1,
                 $0.contentsWordingIndex, $0.pageIndex)
                    < ($1.contentsIsRel ? 0 : 1,
                       $1.contentsWordingIndex,
                       $1.pageIndex)
            }
        }
        let contentsPrevious = chooseContents(.previous)
        let contentsNext = chooseContents(.next)
        let inspected = judged.map { entry in
            var decision = entry.decision
            if entry.isCandidate {
                var parts: [String] = []
                if let previous,
                   entry.pageIndex == previous.pageIndex {
                    parts.append(
                        "前へとして選択（\(entry.reason ?? "")）")
                } else if let next,
                          entry.pageIndex == next.pageIndex {
                    parts.append(
                        "次へとして選択（\(entry.reason ?? "")）")
                }
                if let contentsPrevious,
                   entry.pageIndex
                    == contentsPrevious.pageIndex {
                    parts.append(
                        "目次前へとして選択（\(entry.contentsReason ?? "")）")
                } else if let contentsNext,
                          entry.pageIndex
                            == contentsNext.pageIndex {
                    parts.append(
                        "目次次へとして選択（\(entry.contentsReason ?? "")）")
                }
                decision = parts.isEmpty
                    ? "候補だが別のリンクが選ばれた（\(entry.reason ?? entry.contentsReason ?? "")）"
                    : parts.joined(separator: "／")
            }
            return NovelInspectedLink(
                text: entry.text, label: entry.label,
                elementID: entry.elementID,
                elementClass: entry.elementClass,
                url: entry.url, decision: decision,
                isCandidate: entry.isCandidate)
        }
        var result = NovelLinkSet(
            previous: previous?.url, next: next?.url,
            previousReason: previous?.reason,
            nextReason: next?.reason,
            previousText: previous.map {
                $0.text.isEmpty ? $0.label : $0.text
            },
            nextText: next.map {
                $0.text.isEmpty ? $0.label : $0.text
            },
            previousElementID: previous?.elementID,
            previousElementClass: previous?.elementClass,
            nextElementID: next?.elementID,
            nextElementClass: next?.elementClass,
            contentsPrevious: contentsPrevious?.url,
            contentsNext: contentsNext?.url,
            contentsPreviousReason:
                contentsPrevious?.contentsReason,
            contentsNextReason:
                contentsNext?.contentsReason,
            contentsPreviousText: contentsPrevious.map {
                $0.text.isEmpty ? $0.label : $0.text
            },
            contentsNextText: contentsNext.map {
                $0.text.isEmpty ? $0.label : $0.text
            },
            contentsPreviousElementID:
                contentsPrevious?.elementID,
            contentsPreviousElementClass:
                contentsPrevious?.elementClass,
            contentsNextElementID:
                contentsNext?.elementID,
            contentsNextElementClass:
                contentsNext?.elementClass,
            inspectedLinks: inspected)
        // Episode-page judgement: the contents page is
        // not one. The base page, the reading position, a
        // page in the chain or the episode list, and a
        // page matching a registered pattern are. A page
        // with a previous/next candidate is one too,
        // except while browsing the contents, where that
        // alone does not turn a contents page into an
        // episode (choosing an episode from the contents
        // still counts through the signals above, or
        // through its own previous/next links pointing
        // away from the contents path, which survive the
        // pagination filter).
        let atContents = isRegisteredContents(currentURL)
        result.isContentsPage = atContents
        if atContents {
            result.isEpisodePage = false
        } else if context.itemID != nil {
            let known = context.isBasePage
                || context.isReadingPositionPage
                || context.isChainedEpisodePage
                || context.isListedEpisodePage
            let patternMatch = !patterns.isEmpty
                && matchesPatterns(currentURL)
            let hasCandidate = previous != nil || next != nil
            // A further contents page (same path as a
            // registered contents page, different query)
            // stays contents browsing: pagination there
            // never moves the reading position. It counts
            // as an episode only with positive material:
            // the base page / chain / episode list, a
            // registered pattern matching this page, or
            // a surviving previous/next candidate (one
            // pointing away from the contents path, or
            // rescued by a pattern). Same-path wording
            // alone is ambiguous between contents
            // pagination and an episode link, and the
            // contents reading wins.
            let contentsPathPage = browsingContents
                && sharesContentsPath(currentURL)
            let strongKnown = context.isBasePage
                || context.isChainedEpisodePage
                || context.isListedEpisodePage
            result.isEpisodePage = contentsPathPage
                ? (strongKnown || patternMatch)
                : (known || patternMatch || hasCandidate)
        } else {
            result.isEpisodePage =
                previous != nil || next != nil
        }
        return result
    }

    /// DOM classification of the page being shown.
    @MainActor
    static func classify(
        json: String, currentURL: URL, item: LinkItem?,
        browsingContents: Bool = false, store: NovelStore
    ) -> NovelLinkSet {
        classifyWithJudgementContext(
            json: json, currentURL: currentURL,
            item: item,
            browsingContents: browsingContents,
            store: store).links
    }

    /// The same classification, with the
    /// judgement material it was judged under
    /// carried back: the shown page's placement
    /// reuses the captured chained number when
    /// recording its relations changed no chain,
    /// instead of capturing / counting the same
    /// material again in the same showing. The
    /// material is this site's alone (its chain,
    /// its episode list, its contents pages).
    @MainActor
    static func classifyWithJudgementContext(
        json: String, currentURL: URL, item: LinkItem?,
        browsingContents: Bool = false, store: NovelStore
    ) -> (links: NovelLinkSet,
          context: NovelLinkJudgementContext?) {
        guard let data = json.data(using: .utf8),
              let rawLinks = try? JSONDecoder().decode(
                [RawLink].self, from: data) else {
            var result = NovelLinkSet()
            if let item,
               store.isContentsURL(currentURL, for: item) {
                result.isContentsPage = true
            }
            return (result, nil)
        }
        let context = judgementContext(
            store: store, item: item,
            currentURL: currentURL)
        return (
            judge(
                links: rawLinks.compactMap { raw in
                    URL(string: raw.href).map {
                        ExtractedLink(
                            text: raw.text,
                            label: raw.label,
                            elementID: raw.elementID,
                            elementClass:
                                raw.elementClass,
                            rel: raw.rel, url: $0)
                    }
                },
                currentURL: currentURL,
                browsingContents: browsingContents,
                context: context),
            context)
    }

    /// One anchor in fetched HTML.
    struct HTMLAnchor {
        var url: URL
        var text: String
        var label: String
        var elementID: String
        var elementClass: String
        var rel: String
        var position: Int

        var extractedLink: ExtractedLink {
            ExtractedLink(
                text: text, label: label,
                elementID: elementID,
                elementClass: elementClass,
                rel: rel, url: url)
        }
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
                text: trimmedWording(rawText),
                label: trimmedWording(label),
                elementID: trimmedWording(
                    attributeValue("id", in: attributes)
                        ?? ""),
                elementClass: trimmedWording(
                    attributeValue("class", in: attributes)
                        ?? ""),
                rel: (attributeValue("rel", in: attributes)
                    ?? "").lowercased(),
                position: match.range.location))
        }
        return result
    }

    /// The last HTML judgement per registration,
    /// remembered so the steps of one piece of
    /// work that each hold the same HTML — the
    /// update check judging the fetched page,
    /// extraction judging it again inside
    /// `prepare`, the save judging it, a
    /// previous/next pair asked as two calls —
    /// judge it once between them. One entry per
    /// registration (not one entry whole), so
    /// works on different domains proceeding in
    /// parallel do not evict each other's
    /// judgement between steps. Keyed by the
    /// HTML's fingerprint (the same size/hash
    /// identity the update check already trusts
    /// for change judgement, so no page HTML is
    /// retained), the page, the registration and
    /// its contents pages, and the settings
    /// version. The key deliberately names
    /// nothing that moves while one page is
    /// being processed — not the position, the
    /// chains or the saved-pages version: those
    /// change exactly between the steps that
    /// would reuse the judgement (the relation
    /// is recorded, the page is saved), and
    /// keying on them made the cache miss every
    /// time it was needed. They cannot move the
    /// previous/next answer, which is all an
    /// HTML caller reads; the episode-page
    /// signal is the only field they could
    /// leave standing from the cache, and no
    /// HTML caller reads it (the shown page is
    /// judged through `classify`, uncached).
    /// The inspected-link list is not retained:
    /// no HTML caller reads it, and holding
    /// every link of every work's last page
    /// would keep hundreds of pages' links in
    /// memory for nothing.
    private struct HTMLJudgementCacheKey: Equatable {
        var fingerprint: PageArchiveStore
            .ContentFingerprint
        var currentURL: URL
        var itemID: UUID?
        var itemURLString: String?
        var contentsURLStrings: [String]
        var settingsVersion: Int
    }

    @MainActor
    private static var htmlJudgementCacheBySite:
        [String: (key: HTMLJudgementCacheKey,
                  links: NovelLinkSet)] = [:]

    /// The page HTML's fingerprint, counted.
    /// The one calculation the judgement cache
    /// key and the update check's changed-or-not
    /// judgement share, so a caller that already
    /// holds it hands it in instead of hashing
    /// the same HTML again.
    static func htmlFingerprint(
        html: String
    ) -> PageArchiveStore.ContentFingerprint {
        NovelPerformanceCounters
            .recordFingerprintCalculation()
        return PageArchiveStore.contentFingerprint(
            of: Data(html.utf8))
    }

    /// The login judgement, counted, in one
    /// place for this file's entrances.
    static func loginAssessment(
        url: URL, html: String?
    ) -> LoginPageDetector.Assessment {
        NovelPerformanceCounters
            .recordLoginJudgement()
        return LoginPageDetector.assess(
            url: url, html: html)
    }

    @MainActor
    private static func judgementCacheKey(
        fingerprint: PageArchiveStore
            .ContentFingerprint,
        currentURL: URL, item: LinkItem?,
        store: NovelStore
    ) -> HTMLJudgementCacheKey {
        HTMLJudgementCacheKey(
            fingerprint: fingerprint,
            currentURL: currentURL,
            itemID: item?.id,
            itemURLString: item?.urlString,
            contentsURLStrings:
                item?.registeredContentsURLStrings ?? [],
            settingsVersion: store.settingsVersion)
    }

    @MainActor
    private static func cachedJudgement(
        key: HTMLJudgementCacheKey
    ) -> NovelLinkSet? {
        let siteKey = key.itemID?.uuidString ?? ""
        guard let cached =
                htmlJudgementCacheBySite[siteKey],
              cached.key == key else { return nil }
        NovelPerformanceCounters
            .recordJudgementCacheHit()
        return cached.links
    }

    @MainActor
    private static func rememberJudgement(
        key: HTMLJudgementCacheKey,
        links: NovelLinkSet
    ) {
        var remembered = links
        remembered.inspectedLinks = []
        htmlJudgementCacheBySite[
            key.itemID?.uuidString ?? ""] =
            (key: key, links: remembered)
    }

    /// Previous/next judgement from a page's HTML, in
    /// one place for every caller that holds HTML
    /// rather than a shown page.
    @MainActor
    static func judgeHTML(
        html: String, currentURL: URL,
        item: LinkItem? = nil, store: NovelStore
    ) -> NovelLinkSet {
        judgement(
            html: html, currentURL: currentURL,
            item: item, store: store).links
    }

    /// The same judgement as a value to carry to
    /// the next step of the same work, so that
    /// step reuses it instead of judging the same
    /// HTML again. `fingerprint` is the HTML's
    /// already-calculated fingerprint when the
    /// caller holds one.
    @MainActor
    static func judgement(
        html: String, currentURL: URL,
        item: LinkItem? = nil, store: NovelStore,
        fingerprint: PageArchiveStore
            .ContentFingerprint? = nil
    ) -> NovelPageJudgement {
        let key = judgementCacheKey(
            fingerprint: fingerprint
                ?? htmlFingerprint(html: html),
            currentURL: currentURL, item: item,
            store: store)
        let links: NovelLinkSet
        if let cached = cachedJudgement(key: key) {
            links = cached
        } else {
            links = judge(
                links: anchors(
                    fromHTML: html, baseURL: currentURL)
                    .map(\.extractedLink),
                currentURL: currentURL, item: item,
                browsingContents: false, store: store)
            rememberJudgement(key: key, links: links)
        }
        return NovelPageJudgement(
            links: links, currentURL: currentURL,
            itemID: item?.id, settings: store.settings,
            settingsVersion: store.settingsVersion,
            contentsURLStrings:
                item?.registeredContentsURLStrings ?? [])
    }

    /// The same judgement with the heavy part —
    /// hashing the HTML, taking its anchors out
    /// and judging them — off the main actor, in
    /// the same detached shape the extraction
    /// already uses. The judgement material is
    /// captured on the main actor first (the
    /// settings, contents pages and known-page
    /// signals, as one value), and the result is
    /// remembered and handed back on the main
    /// actor; nothing here decides display,
    /// moves a position or writes a record, so
    /// the shown page cannot be replaced by it.
    /// When the settings change while the
    /// judgement runs off-main, the result was
    /// judged under settings that no longer
    /// stand, so it is judged again under the
    /// current ones instead of being applied.
    @MainActor
    static func judgementOffMain(
        html: String, currentURL: URL,
        item: LinkItem? = nil, store: NovelStore,
        fingerprint: PageArchiveStore
            .ContentFingerprint? = nil
    ) async -> NovelPageJudgement {
        MainStallDiagnostic.note("判定")
        let resolvedFingerprint: PageArchiveStore
            .ContentFingerprint
        if let fingerprint {
            resolvedFingerprint = fingerprint
        } else {
            resolvedFingerprint =
                await Task.detached(
                    priority: .userInitiated
                ) {
                    htmlFingerprint(html: html)
                }.value
        }
        let key = judgementCacheKey(
            fingerprint: resolvedFingerprint,
            currentURL: currentURL, item: item,
            store: store)
        if let cached = cachedJudgement(key: key) {
            return NovelPageJudgement(
                links: cached, currentURL: currentURL,
                itemID: item?.id,
                settings: store.settings,
                settingsVersion: store.settingsVersion,
                contentsURLStrings: item?
                    .registeredContentsURLStrings ?? [])
        }
        let context = judgementContext(
            store: store, item: item,
            currentURL: currentURL)
        let settingsVersion = store.settingsVersion
        let links = await Task.detached(
            priority: .userInitiated
        ) {
            judge(
                links: anchors(
                    fromHTML: html, baseURL: currentURL)
                    .map(\.extractedLink),
                currentURL: currentURL,
                browsingContents: false,
                context: context)
        }.value
        guard store.settingsVersion == settingsVersion
        else {
            // Judged again under the current
            // settings, off the main actor like
            // the first judgement: the synchronous
            // entrance would hold the screen for
            // the whole HTML exactly when the
            // settings changed mid-judgement.
            return await judgementOffMain(
                html: html, currentURL: currentURL,
                item: item, store: store,
                fingerprint: resolvedFingerprint)
        }
        rememberJudgement(key: key, links: links)
        return NovelPageJudgement(
            links: links, currentURL: currentURL,
            itemID: item?.id, settings: context.settings,
            settingsVersion: settingsVersion,
            contentsURLStrings: item?
                .registeredContentsURLStrings ?? [])
    }

    /// Judgement from a captured context value,
    /// for a caller off the main actor: snapshot
    /// the context with `judgementContext` first,
    /// then judge here without the store. This
    /// path does not use the cache above, which
    /// is main-actor state.
    static func judgement(
        html: String, currentURL: URL,
        context: NovelLinkJudgementContext
    ) -> NovelPageJudgement {
        NovelPageJudgement(
            links: judge(
                links: anchors(
                    fromHTML: html, baseURL: currentURL)
                    .map(\.extractedLink),
                currentURL: currentURL,
                browsingContents: false,
                context: context),
            currentURL: currentURL,
            itemID: context.itemID,
            settings: context.settings,
            contentsURLStrings: context.contentsURLs
                .map(\.absoluteString))
    }

    /// Next-episode link from a page's HTML. The linked
    /// page is not fetched, and finding one never raises
    /// the total by itself. Asking previous and next
    /// as a pair judges the HTML once between the
    /// two calls, through the cache above; new
    /// callers that need both take `judgement`.
    @MainActor
    static func nextURL(
        fromHTML html: String, currentURL: URL,
        item: LinkItem? = nil, store: NovelStore
    ) -> URL? {
        judgeHTML(
            html: html, currentURL: currentURL,
            item: item, store: store).next
    }

    /// Previous-episode link from a page's HTML.
    @MainActor
    static func previousURL(
        fromHTML html: String, currentURL: URL,
        item: LinkItem? = nil, store: NovelStore
    ) -> URL? {
        judgeHTML(
            html: html, currentURL: currentURL,
            item: item, store: store).previous
    }

    /// Judgement material for the check screen, from
    /// fetched HTML.
    @MainActor
    static func inspect(
        html: String, currentURL: URL, item: LinkItem?,
        browsingContents: Bool = false, store: NovelStore
    ) -> NovelLinkInspection {
        inspection(from: judge(
            links: anchors(fromHTML: html, baseURL: currentURL)
                .map(\.extractedLink),
            currentURL: currentURL, item: item,
            browsingContents: browsingContents, store: store))
    }

    static func inspection(
        from links: NovelLinkSet
    ) -> NovelLinkInspection {
        NovelLinkInspection(
            previousText: links.previousText,
            previousURL: links.previous,
            previousReason: links.previousReason,
            nextText: links.nextText,
            nextURL: links.next,
            nextReason: links.nextReason,
            previousElementID: links.previousElementID,
            previousElementClass:
                links.previousElementClass,
            nextElementID: links.nextElementID,
            nextElementClass: links.nextElementClass,
            contentsPreviousText:
                links.contentsPreviousText,
            contentsPreviousURL: links.contentsPrevious,
            contentsPreviousReason:
                links.contentsPreviousReason,
            contentsNextText: links.contentsNextText,
            contentsNextURL: links.contentsNext,
            contentsNextReason:
                links.contentsNextReason,
            contentsPreviousElementID:
                links.contentsPreviousElementID,
            contentsPreviousElementClass:
                links.contentsPreviousElementClass,
            contentsNextElementID:
                links.contentsNextElementID,
            contentsNextElementClass:
                links.contentsNextElementClass,
            // Wording-less links are shown too (as
            // 「（文言なし）」): hiding them made it
            // impossible to tell whether a next link was
            // extracted at all.
            nonCandidateLinks: links.inspectedLinks.filter {
                !$0.isCandidate
            })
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

    /// The same style as a document-start user
    /// script, installed before a load so the page
    /// is styled from its first paint instead of
    /// flashing the site's own look and then
    /// switching. The post-load apply stays for
    /// settings changed while reading.
    static func styleUserScript(
        settings: NovelSettings,
        applyBackground: Bool = false
    ) -> WKUserScript {
        WKUserScript(
            source: styleScript(
                settings: settings,
                applyBackground: applyBackground),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true)
    }

    /// The reading style for one shown form.
    /// Font size applies to page display and
    /// contents alike, as decided; the novel
    /// background colour is for body-text
    /// display only. Page display keeps the
    /// site's own colours: applying the novel
    /// background to html/body alone left inner
    /// containers in the site's colours, and
    /// light text on a light container read as
    /// washed out.
    static func styleScript(
        settings: NovelSettings,
        applyBackground: Bool = false
    ) -> String {
        let percent = Int((settings.fontScale * 100).rounded())
        let background = applyBackground
            ? settings.backgroundHex?.background ?? ""
            : ""
        let foreground = applyBackground
            ? settings.backgroundHex?.foreground ?? ""
            : ""
        let colorRules = background.isEmpty ? "" : """
        html, body { background-color: \(background) !important; color: \(foreground) !important; }
        body p, body li { color: \(foreground) !important; }
        """
        // fontScale 0 = 変更しない: leave the site's own size and line height.
        // When the size is enlarged, also keep the
        // text inside the screen width: long lines,
        // long URLs and wide elements wrap or shrink
        // instead of running off the side.
        let fontRule = settings.fontScale > 0
            ? "html, body { max-width: 100% !important; overflow-x: hidden !important; } body { font-size: \(percent)% !important; line-height: 1.8 !important; \(NovelTextWrapStyle.importantDeclarations) -webkit-text-size-adjust: 100% !important; } body p, body li, body h1, body h2, body h3, body div, body span, body pre, body blockquote { max-width: 100% !important; \(NovelTextWrapStyle.importantDeclarations) box-sizing: border-box !important; } body table { max-width: 100% !important; table-layout: fixed !important; } body img { max-width: 100% !important; height: auto !important; }"
            : ""
        // At document start there is no head yet,
        // so the style lands on the document
        // element; parsing can then drop or move
        // it, and the site's own look shows until
        // the post-load apply. Keep re-ensuring
        // the style until the document is parsed:
        // on DOMContentLoaded, and whenever the
        // head changes before that.
        return """
        (function() {
          var id = 'pocket-novel-style';
          var css = '\(fontRule) \(colorRules.replacingOccurrences(of: "\n", with: " "))';
          function ensure() {
            var style = document.getElementById(id);
            if (!style) {
              style = document.createElement('style');
              style.id = id;
            }
            if (style.textContent !== css) {
              style.textContent = css;
            }
            var parent = document.head || document.documentElement;
            if (style.parentNode !== parent) {
              parent.appendChild(style);
            }
          }
          ensure();
          if (document.readyState === 'loading') {
            var observer = new MutationObserver(ensure);
            observer.observe(document.documentElement, { childList: true, subtree: true });
            document.addEventListener('DOMContentLoaded', function() {
              ensure();
              observer.disconnect();
            });
          }
          return true;
        })()
        """
    }
}

// MARK: - Reading controller (bar state, auto advance, resume position)

/// Fetch condition and connectivity at the moment
/// an explicit move to an unsaved episode is
/// requested, judged by BrowserView with the same
/// effective timing and Wi-Fi judgement as the
/// reload button.
struct NovelUnsavedMoveContext {
    var timing: CheckTiming
    var isOnline: Bool
    var isWiFi: Bool
}

/// What an explicit move to a page does about
/// fetching. The confirmation is about using
/// mobile data: 常時 already allows it and Wi-Fi
/// does not use it, so neither confirms. Under
/// Wi-Fi時のみ・キャッシュ利用・手動 on mobile
/// data, the novel setting decides between
/// confirming first and fetching at once.
enum NovelUnsavedMoveDecision: Equatable {
    /// Held already: show the saved page / text.
    case savedPage
    /// Fetch now. The flag says the fetch may
    /// leave offline saved-page display through
    /// loadUnsavedPage. Every fetch decision
    /// carries it: the page being read may be a
    /// retained saved-page display whose saved
    /// copy was deleted underneath it, and an
    /// explicit move the judgement approved must
    /// not then be refused as an unsaved page
    /// in offline display (that left the next
    /// episode and the contents unfetchable, the
    /// contents stuck at 未保存, and the total
    /// uncorrected). loadUnsavedPage is also
    /// the manual load that takes a domain slot
    /// and saves on arrival, for every fetch
    /// condition alike.
    case fetch(allowUnsavedFetch: Bool)
    /// Ask before using mobile data. Cancelling
    /// queues the page as saved-pending and
    /// stays on the episode being read, whatever
    /// the fetch condition (Wi-Fi時のみ,
    /// キャッシュ利用 or 手動).
    case confirm(message: String)
    /// No usable network path: keep the existing
    /// saved-pending flow instead of confirming
    /// mobile data that is not there.
    case queue
}

/// Left / right swipes on the novel body: left
/// moves to the next episode, right to the
/// previous one, through the same goNext /
/// goPrevious as the bar buttons. Attached to
/// the shown page's web view only while the
/// novel controller runs, so page display and
/// body-text display (the same web view) both
/// carry it and plain sites never do.
@MainActor
final class NovelSwipeGestureHandler: NSObject,
    UIGestureRecognizerDelegate {
    var onSwipe:
        ((UISwipeGestureRecognizer.Direction) -> Void)?
    private weak var webView: WKWebView?
    private var recognizers: [UISwipeGestureRecognizer] = []

    func attach(to webView: WKWebView) {
        detach()
        self.webView = webView
        for direction in [
            UISwipeGestureRecognizer.Direction.left, .right
        ] {
            let recognizer = UISwipeGestureRecognizer(
                target: self,
                action: #selector(handleSwipe(_:)))
            recognizer.direction = direction
            recognizer.delegate = self
            webView.addGestureRecognizer(recognizer)
            recognizers.append(recognizer)
        }
    }

    func detach() {
        recognizers.forEach {
            webView?.removeGestureRecognizer($0)
        }
        recognizers = []
        webView = nil
    }

    @objc private func handleSwipe(
        _ recognizer: UISwipeGestureRecognizer
    ) {
        onSwipe?(recognizer.direction)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldReceive touch: UITouch
    ) -> Bool {
        guard NovelStore.shared.settings
            .swipePageSwitchEnabled,
            let webView
        else { return false }
        // The screen edges belong to the web
        // view's back / forward gestures; a body
        // swipe starts away from them, so one
        // gesture never both goes back in history
        // and moves an episode.
        let point = touch.location(in: webView)
        let edge: CGFloat = 24
        guard point.x > edge,
              point.x < webView.bounds.width - edge
        else { return false }
        // A page that scrolls sideways (wide
        // content, or zoomed in) keeps its
        // horizontal scrolling; the swipe does
        // not move an episode there.
        let scrollView = webView.scrollView
        guard scrollView.contentSize.width
            <= scrollView.bounds.width + 1
        else { return false }
        return true
    }

    /// Vertical scrolling, link taps and text
    /// selection keep working beside the swipe:
    /// only a quick, mostly horizontal flick
    /// recognises, and recognising cancels the
    /// touch in the page so a link under the
    /// swipe is not also tapped.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith
            otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }
}

@MainActor
final class NovelBrowserController: ObservableObject {
    @Published private(set) var links = NovelLinkSet()
    @Published private(set) var remainingSeconds: Int?

    /// Assigning the same value to a @Published property
    /// still sends an update, which redraws every view
    /// observing this controller (including an open
    /// menu). Only publish an actual change.
    private func setRemainingSeconds(_ value: Int?) {
        if remainingSeconds != value {
            remainingSeconds = value
        }
    }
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
    /// True while the contents page is shown after coming from an
    /// episode page; the contents button then acts as a back button.
    @Published private(set) var canReturnFromTop = false
    @Published private(set) var isAtTop = false
    /// Browsing the contents (目次を見ている状態): entered
    /// at a registered contents page and kept while
    /// moving inside the contents, including contents
    /// pagination. While it lasts, the reading position,
    /// total and prefetch basis are never updated from
    /// the pages shown, and contents pagination is not
    /// treated as the next episode. The bar's 前へ/次へ
    /// switch the registered contents pages in order,
    /// and 本文 returns to the reading position.
    /// Choosing an episode from the contents ends it and
    /// records the position as usual.
    @Published private(set) var isBrowsingContents = false
    /// Which registered contents page is shown (or was
    /// shown last this session), in registration order.
    @Published private(set) var contentsIndex = 0
    /// Body-text display instead of the page itself,
    /// for this reading session. Kept across episode
    /// moves; each new page shows its extracted text
    /// when it has one, and the page itself when not.
    @Published private(set) var isTextDisplay = false {
        didSet { page?.novelTextPriority = isTextDisplay }
    }
    /// An unsaved-episode move waiting for the
    /// mobile-data confirmation. The bar presents
    /// it; auto advance waits here instead of
    /// fetching or counting down.
    @Published private(set) var
        isConfirmingUnsavedMove = false
    /// Confirmation wording for the waiting move,
    /// by fetch condition.
    @Published private(set) var
        pendingUnsavedMoveMessage: String?
    /// This work's held episode numbers, followed
    /// only when this work's own numbers change
    /// (see `NovelStore.episodeNumbersChangedSubject`):
    /// the bar redraws for its own total moving
    /// during an update, never for another site's.
    /// The numbers the bar reads still come from
    /// the store at draw time, so an action never
    /// acts on a stale copy; this is the redraw
    /// signal, held beside it.
    @Published private(set) var
        heldEpisodeNumbers: NovelEpisodeNumbersRecord?
    /// Bumped when this work's own saved pages
    /// change (a save, an extraction, a deletion
    /// behind the shown page), so the saved-
    /// episodes contents marks follow this work
    /// without the bar observing the whole store.
    /// The shown page itself is never replaced.
    @Published private(set) var
        ownSavedPagesVersion = 0

    private func refreshHeldEpisodeNumbers() {
        let next = item.flatMap {
            NovelStore.shared.heldEpisodeNumbers(for: $0)
        }
        if heldEpisodeNumbers != next {
            heldEpisodeNumbers = next
        }
    }
    private var pendingUnsavedMoveAction:
        (() -> Void)?
    private var pendingUnsavedMoveCancelAction:
        (() -> Void)?
    /// Fetch condition and connectivity for an
    /// unsaved move, judged by the owner with the
    /// same effective timing and Wi-Fi judgement
    /// as the reload button. Set by BrowserView.
    var unsavedMoveContext:
        (LinkItem) -> NovelUnsavedMoveContext = { _ in
            NovelUnsavedMoveContext(
                timing: .always, isOnline: true,
                isWiFi: false)
        }
    /// Asks the owner to pass this display
    /// entrance through the one unified update
    /// check (episode moves, link moves judged
    /// here). Set by BrowserView; whether it
    /// fetches is judged inside the check.
    var displayCheckRequest: (LinkItem) -> Void = { _ in }
    /// Opened from 「リンクで追加」 before
    /// registration: previous / next judgement and
    /// moving work, but no reading position,
    /// episode relations, saved-page pending or
    /// update check is recorded until the
    /// registration is saved.
    private(set) var isUnregisteredPreview = false
    /// Registered from the preview screen while
    /// the page being shown was not part of what
    /// was registered (the base page was edited
    /// to another page): the shown page records
    /// nothing until it belongs to the
    /// registration — its base page, a contents
    /// page, or a page the recorded chain
    /// reaches — judged by the one
    /// `pageBelongsToRegistration`.
    private var shownPageDetachedFromRegistration =
        false
    /// The scene this screen is in. Unregistered
    /// web surfing is page display by scene;
    /// registering ends that scene at once, and
    /// the registered screen reads the display
    /// settings from that moment.
    private var displayScene:
        NovelDisplayScene = .reading

    /// Reads the one display decision for this
    /// screen's scene and keeps the session
    /// values (form, images, the page's
    /// priority) in step with it. Every entrance
    /// that decides a form goes through here,
    /// so a setting changed since the last
    /// decision applies and no entrance keeps a
    /// stale reading.
    @discardableResult
    private func applyDisplayDecision(
        for item: LinkItem
    ) -> NovelDisplayDecision {
        let decision = NovelStore.shared
            .displayDecision(
                for: item, scene: displayScene)
        isTextDisplay = decision.isText
        textShowsImages = decision.showsImages
        page?.novelTextPriority = decision.isText
        return decision
    }

    private func requestDisplayCheck(_ item: LinkItem) {
        guard !isUnregisteredPreview else { return }
        displayCheckRequest(item)
    }

    /// Whether the shown page may be recorded
    /// under the registration now. A page
    /// detached at registration time starts
    /// recording as soon as it belongs to the
    /// registration; the detachment then ends.
    private func shownPageRecordsAllowed(
        url: URL, item: LinkItem
    ) -> Bool {
        guard shownPageDetachedFromRegistration
        else { return true }
        guard NovelStore.shared
            .pageBelongsToRegistration(url, for: item)
        else { return false }
        shownPageDetachedFromRegistration = false
        return true
    }
    private var pendingTextScrollRatio: Double?
    /// Reading place carried back from body text
    /// to the saved page by ratio, applied by
    /// the judgement scan of the shown archive.
    private var pendingPageScrollRatio:
        (url: URL, ratio: Double)?
    /// Whether body text in this reading session
    /// shows its kept images, from the opening
    /// display settings when the site was opened.
    /// Changing the setting while reading applies
    /// from the next opening, like the display
    /// itself.
    private var textShowsImages = true

    var currentItem: LinkItem? { item }

    /// The one judgement for entrances that act
    /// on the shown page: while the reading
    /// episode is known but its page URL is not
    /// decided, the screen shows the fixed
    /// failure content whose address is the
    /// base page, so no entrance may treat
    /// that address as the page being read —
    /// doing so overwrote the reading position
    /// with the base episode. Every such
    /// entrance (title popup, site menu,
    /// 本文 return) reads this instead of
    /// judging again on its own.
    var isReadingURLUndetermined: Bool {
        guard !isUnregisteredPreview,
              let item else { return false }
        return NovelStore.shared
            .readingURLUndetermined(for: item)
    }

    /// The display decision for this screen now,
    /// for entrances outside the controller (the
    /// site menu's explicit actions) so they read
    /// the same one decision instead of a session
    /// flag a menu result may have left behind.
    func currentDisplayDecision()
        -> NovelDisplayDecision {
        guard let item else { return .page }
        return NovelStore.shared.displayDecision(
            for: item, scene: displayScene)
    }
    var contentsURLs: [URL] {
        item.map { NovelStore.shared.contentsURLs(for: $0) }
            ?? []
    }
    var contentsURL: URL? { contentsURLs.first }
    var canGoContents: Bool { !contentsURLs.isEmpty }
    /// Whether the bar's 前へ/次へ can move: while
    /// browsing the contents, the contents paging link
    /// judged on the shown page, or the registered
    /// contents pages in order when no such link was
    /// judged; episode links otherwise.
    var canGoPrevious: Bool {
        isBrowsingContents
            ? links.contentsPrevious != nil
                || contentsIndex > 0
            : links.previous != nil
    }
    var canGoNext: Bool {
        isBrowsingContents
            ? links.contentsNext != nil
                || contentsIndex < contentsURLs.count - 1
            : links.next != nil
    }
    /// The one judgement for an explicit move to
    /// `url`: previous / next, episode jump, the
    /// saved-episodes contents and auto advance
    /// all read it. Confirmation is about using
    /// mobile data, so 常時 (mobile data already
    /// allowed) and Wi-Fi (no mobile data) never
    /// confirm; Wi-Fi時のみ・キャッシュ利用・
    /// 手動 on mobile data confirm when the novel
    /// setting is on and fetch at once when it is
    /// off. Cache-only / manual on Wi-Fi fetch
    /// the explicitly chosen episode without
    /// confirming: no mobile data is used, and
    /// their no-fetch rule is about automatic
    /// checks, prefetch and update checks, which
    /// this does not change.
    func unsavedMoveDecision(
        to url: URL
    ) -> NovelUnsavedMoveDecision {
        explicitFetchDecision(
            to: url, savedPageFirst: true,
            confirmMessage: nil)
    }

    /// The same judgement for 「Webページを見る」:
    /// the online page comes first even when the
    /// episode is held saved, so the saved page
    /// is never read first here, and the
    /// mobile-data confirmation names opening
    /// the web page instead of fetching an
    /// unsaved episode (nothing is saved). The
    /// caller reads `.queue` as "cannot go
    /// online" and falls back to the saved page
    /// or a message; cancelling the confirmation
    /// queues nothing either.
    func webPageViewDecision(
        to url: URL
    ) -> NovelUnsavedMoveDecision {
        explicitFetchDecision(
            to: url, savedPageFirst: false,
            confirmMessage:
                "モバイル通信でWebページを開きますか？")
    }

    /// The page 「Webページを見る」 opens: the
    /// episode being read, fixed when the menu
    /// is opened. While the contents page is
    /// being browsed the shown address is the
    /// contents, so the reading position's page
    /// is opened instead, never the contents
    /// being looked at. Otherwise the shown
    /// page's own address (the redirect target).
    var webPageViewTargetURL: URL? {
        guard !isUnregisteredPreview,
              !isReadingURLUndetermined,
              let item else { return nil }
        if isBrowsingContents {
            guard let readingURL =
                    NovelStore.shared
                        .progress(for: item)
                        .flatMap({
                            URL(string: $0.urlString)
                        }),
                  !NovelStore.shared.isContentsURL(
                      readingURL, for: item)
            else { return nil }
            return readingURL
        }
        return currentPageURL
    }

    /// The one explicit-fetch judgement behind
    /// both entrances above. Only whether a held
    /// saved page is read first, and the
    /// confirmation wording, differ by entrance;
    /// the fetch condition, connectivity and
    /// mobile-data judgement are the same.
    private func explicitFetchDecision(
        to url: URL, savedPageFirst: Bool,
        confirmMessage: String?
    ) -> NovelUnsavedMoveDecision {
        guard let item else { return .queue }
        if isUnregisteredPreview {
            // Explicit moves fetch the page itself;
            // a held saved page of a same-URL
            // registration is never used, and nothing
            // is queued for saving.
            return unsavedMoveContext(item).isOnline
                ? .fetch(allowUnsavedFetch: true)
                : .queue
        }
        if savedPageFirst,
           PageArchiveStore.hasSavedPage(
            itemID: item.id, registeredURL: item.url,
            pageURL: url) {
            return .savedPage
        }
        let context = unsavedMoveContext(item)
        guard context.isOnline else { return .queue }
        // The fetch conditions are named the
        // same way as in the shared judgements
        // on `CheckTiming`, but this judgement
        // itself stays separate: an explicit
        // move is the user's own choice, so
        // キャッシュ利用 and 手動 fetch on
        // Wi-Fi here even though they never
        // fetch automatically, and Wi-Fi時のみ
        // confirms on mobile data below
        // instead of simply not fetching.
        switch context.timing {
        case .always:
            return .fetch(allowUnsavedFetch: true)
        case .wifiOnly, .cache, .manual:
            break
        }
        if context.isWiFi {
            return .fetch(allowUnsavedFetch: true)
        }
        // Mobile data under a fetch condition that
        // does not use it as a matter of course.
        guard NovelStore.shared.settings
            .confirmUnsavedEpisodeOnMobile
        else { return .fetch(allowUnsavedFetch: true) }
        if let confirmMessage {
            return .confirm(message: confirmMessage)
        }
        let message: String
        switch context.timing {
        case .always:
            message = ""
        case .wifiOnly:
            message = "Wi-Fi時のみ確認する設定です。"
                + "モバイル通信で最新確認しますか？"
        case .cache:
            message = "キャッシュ利用の設定です。"
                + "モバイル通信で未保存の話を取得しますか？"
        case .manual:
            message = "手動の設定です。"
                + "モバイル通信で未保存の話を取得しますか？"
        }
        return .confirm(message: message)
    }

    /// Confirmation wording for this page, by
    /// fetch condition, when one is needed.
    func unsavedMoveConfirmationMessage(
        to url: URL
    ) -> String? {
        if case .confirm(let message) =
            unsavedMoveDecision(to: url) {
            return message
        }
        return nil
    }

    /// Cancelling the contents sheet's mobile-data
    /// confirmation: the chosen page queues as
    /// saved-pending and the episode being read
    /// stays shown, whatever the fetch condition.
    func queueUnsavedMoveOnCancel(to url: URL) {
        guard !isUnregisteredPreview else { return }
        if case .confirm =
            unsavedMoveDecision(to: url) {
            page?.registerSavedPagePending(url: url)
        }
    }

    /// Runs a move to `url` under the judgement
    /// above. The action receives whether an
    /// unsaved fetch is approved to leave offline
    /// saved-page display, so navigate can fetch
    /// instead of queueing the page as
    /// saved-pending. Returns the action's
    /// result, or nil while the confirmation is
    /// waiting; the caller then treats the move
    /// as accepted and the bar presents the
    /// confirmation. Cancelling queues the page
    /// as saved-pending, stays on the episode
    /// being read and stops auto advance, so it
    /// does not ask again at once, whatever the
    /// fetch condition.
    private func requestMove(
        to url: URL?,
        action: @escaping (Bool) -> Bool
    ) -> Bool? {
        guard let url else { return action(false) }
        switch unsavedMoveDecision(to: url) {
        case .savedPage, .queue:
            return action(false)
        case .fetch(let allowUnsavedFetch):
            return action(allowUnsavedFetch)
        case .confirm(let message):
            guard !isConfirmingUnsavedMove else {
                return nil
            }
            pendingUnsavedMoveAction = { [weak self] in
                guard let self else { return }
                _ = action(true)
                self.wake()
            }
            pendingUnsavedMoveCancelAction = {
                [weak self] in
                self?.page?
                    .registerSavedPagePending(
                        url: url)
            }
            pendingUnsavedMoveMessage = message
            countdown = nil
            setRemainingSeconds(nil)
            isConfirmingUnsavedMove = true
            return nil
        }
    }

    private func clearPendingUnsavedMove() {
        pendingUnsavedMoveAction = nil
        pendingUnsavedMoveCancelAction = nil
        pendingUnsavedMoveMessage = nil
        isConfirmingUnsavedMove = false
    }

    /// The bar's confirmation for an unsaved move.
    func confirmUnsavedMove() {
        guard pendingUnsavedMoveAction != nil else {
            return
        }
        let action = pendingUnsavedMoveAction
        clearPendingUnsavedMove()
        action?()
    }

    func cancelUnsavedMove() {
        // The alert binding also reports dismissal
        // after アクセスする; that is not a cancel.
        guard pendingUnsavedMoveAction != nil else {
            return
        }
        let cancelAction =
            pendingUnsavedMoveCancelAction
        clearPendingUnsavedMove()
        pendingBaseShift = nil
        isAutoRunning = false
        countdown = nil
        setRemainingSeconds(nil)
        cancelAction?()
        wake()
    }

    /// Judgement material of the page being shown, for
    /// the "前へ・次へ判定を確認" screen.
    var linkInspection: NovelLinkInspection {
        NovelLinkDetector.inspection(from: links)
    }
    /// Page shown, for registering it as the base page
    /// or the contents page from the title popup.
    /// The displayed page's own URL comes first:
    /// currentURL is only set once the link judgement
    /// (scan) has run, and actions on the shown page
    /// must not wait for that judgement. The judged
    /// URL stands in only while the web view has no
    /// http/https URL of its own.
    var currentPageURL: URL? {
        if let shown = page?.webView.url,
           ["http", "https"].contains(
               shown.scheme?.lowercased() ?? "") {
            return shown
        }
        return currentURL
    }

    /// Title of the page being shown, for
    /// handing the shown page over to the
    /// new-registration screen.
    var currentPageTitle: String {
        (page?.webView.title ?? "")
            .trimmingCharacters(
                in: .whitespacesAndNewlines)
    }

    /// The owner applied a base-page move (or edited the
    /// registration): adopt the fresh registration.
    func refreshItem(_ newItem: LinkItem) {
        guard !isUnregisteredPreview,
              item?.id == newItem.id else { return }
        item = newItem
        let count = NovelStore.shared
            .contentsURLs(for: newItem).count
        contentsIndex = count == 0
            ? 0 : min(contentsIndex, count - 1)
        if let currentURL,
           let index = NovelStore.shared.contentsIndex(
               of: currentURL, for: newItem) {
            contentsIndex = index
            isBrowsingContents = true
        }
        if count == 0 { isBrowsingContents = false }
        updateCurrentEpisode()
        wake()
    }

    /// Extracted body text held for the page being
    /// read, when the save extracted one.
    var currentNovelText: NovelExtractedPage? {
        guard !isUnregisteredPreview,
              let item, let pageURL = currentPageURL
        else { return nil }
        return PageArchiveStore.loadNovelText(
            itemID: item.id, registeredURL: item.url,
            pageURL: pageURL)
    }

    /// Back from body text to the held saved
    /// page, keeping the reading place by ratio
    /// for the scan of the shown archive. False
    /// when no page data is held; the text stays.
    private func switchToPageDisplay(
        page: WebPage, pageURL: URL
    ) -> Bool {
        pendingPageScrollRatio = (
            url: pageURL,
            ratio: scrollMetrics(page: page).ratio)
        guard page.showPageDisplay(pageURL: pageURL)
        else {
            pendingPageScrollRatio = nil
            return false
        }
        scannedURL = nil
        scanAttempts = 0
        return true
    }

    /// The 表示切替 choice was just recorded for
    /// this site (reading menu or site edit share
    /// the one recorded choice): switch the page
    /// being read to it now. The site's choice
    /// wins; a site following its domain uses the
    /// domain's value. Without extracted text the
    /// recorded choice stays as chosen and the
    /// page itself is shown.
    func applyDisplaySwitch(item updated: LinkItem) {
        guard !isUnregisteredPreview,
              item?.id == updated.id else { return }
        displayScene = .reading
        item = updated
        let decision = applyDisplayDecision(
            for: updated)
        let display = decision.choice
        guard let page, let pageURL = currentPageURL
        else {
            wake()
            return
        }
        if display.isText {
            if page.showingNovelText {
                // Already text: only the image
                // choice may have changed.
                reloadTextDisplay()
            } else {
                switchToTextDisplay(
                    page: page, pageURL: pageURL,
                    item: updated,
                    keepTextChoice: true)
            }
        } else if page.showingNovelText {
            if switchToPageDisplay(
                page: page, pageURL: pageURL) {
                isTextDisplay = false
                isBrowsingContents = false
                wake()
            } else {
                // Text-only page: the text is all
                // that is held, so it stays shown;
                // the recorded choice is page
                // display from here on.
                isTextDisplay = false
                page.showTransientMessage(
                    "ページデータは残っていないため、"
                        + "本文テキストを表示しています")
            }
        } else {
            isTextDisplay = false
        }
        requestDisplayCheck(updated)
    }

    /// Into body-text display for the shown page.
    /// Without an extraction (or on the contents
    /// page) the page stays, the recorded choice
    /// is untouched, and the reason is shown.
    private func switchToTextDisplay(
        page: WebPage, pageURL: URL, item: LinkItem,
        keepTextChoice: Bool = false
    ) {
        if NovelStore.shared.isContentsURL(
            pageURL, for: item) {
            // A recorded text choice stays the
            // choice for the next episode; only
            // this contents page shows as a page.
            isTextDisplay = keepTextChoice
            page.showTransientMessage(
                "目次ページではテキスト表示に"
                    + "切り替えられません")
            return
        }
        guard let record = currentNovelText else {
            // No text yet is not the finished
            // no-text state: extraction from the
            // shown page or its saved copy runs
            // under the gate (spinner only, the
            // page display not left showing), and
            // its result decides. Nothing is
            // fetched for the switch itself; the
            // update check behind it is the
            // ordinary one. Only a finished
            // extraction with no text shows this
            // page as a page, with the reason,
            // the recorded choice untouched.
            isTextDisplay = keepTextChoice
            page.beginDisplayExtractionFromShownPage(
                pageURL: pageURL)
            return
        }
        pendingTextScrollRatio =
            scrollMetrics(page: page).ratio
        pendingPageScrollRatio = nil
        isTextDisplay = true
        isBrowsingContents = false
        page.showNovelText(
            record, pageURL: pageURL,
            showImages: textShowsImages)
        wake()
    }

    /// After the site menu deleted this page's HTML
    /// side, or re-extracted its text: show the held
    /// body text as this action's result, for this
    /// page only (switching to it when the page
    /// itself was shown, so the deleted HTML is not
    /// left on screen to be saved again on leaving).
    /// The session display decision is untouched:
    /// the next episode move or reopening decides
    /// from the settings again, so an explicit
    /// action's result never carries its form into
    /// later pages.
    func showHeldTextAfterMenuAction() {
        guard let page, let item,
              let pageURL = currentPageURL,
              let record = currentNovelText else {
            return
        }
        let decision = NovelStore.shared
            .displayDecision(for: item)
        pendingTextScrollRatio =
            scrollMetrics(page: page).ratio
        pendingPageScrollRatio = nil
        page.showNovelText(
            record, pageURL: pageURL,
            showImages: decision.showsImages)
        wake()
    }

    /// Re-shows the body text after the site's
    /// image-display setting changed, keeping the
    /// reading place by ratio.
    private func reloadTextDisplay() {
        guard let page, let item,
              let pageURL = currentPageURL,
              page.showingNovelText,
              let record = currentNovelText else { return }
        pendingTextScrollRatio =
            scrollMetrics(page: page).ratio
        page.showNovelText(
            record, pageURL: pageURL,
            showImages: NovelStore.shared
                .displayDecision(for: item)
                .showsImages)
        wake()
    }

    /// Total known from successful saves and the
    /// episode actually reached, per registration
    /// (see NovelStore.episodeNumbers).
    var totalEpisodes: Int? {
        guard !isUnregisteredPreview else { return nil }
        return item.flatMap {
            NovelStore.shared.totalEpisode(for: $0)
        }
    }

    /// "現在/総数" only. The bottom bar is narrow, so
    /// the furthest-saved parenthesis the list shows
    /// is left out here (it wrapped to a second line).
    var episodeProgressText: String? {
        guard let item else { return nil }
        let numbers = NovelStore.shared.episodeNumbers(for: item)
        if let current = currentEpisode,
           let total = numbers.total {
            var copy = numbers
            copy.current = current
            return copy.compactText
        }
        return numbers.compactText
    }

    private weak var page: WebPage?
    private var item: LinkItem?

    /// This work's registration IDs (itself and
    /// its same-URL registrations), read fresh
    /// each time so a group change while reading
    /// is never missed; the store answers it
    /// from its registration index, so filtering
    /// other sites' changes during a full update
    /// stays a small set lookup.
    private func ownRegistrationIDs() -> Set<UUID> {
        guard let item else { return [] }
        return Set(
            NovelStore.shared
                .sameURLRegistrations(for: item)
                .map(\.id))
    }
    private var task: Task<Void, Never>?
    /// Wake signal for the check loop. The loop only
    /// runs while something needs checking: a page
    /// loading, previous/next judgement (including
    /// its delayed rescans), or auto advance. Once
    /// judgement is done and auto advance is off —
    /// text display included, where judgement came
    /// from the save-time record — the loop waits
    /// here instead of re-checking every 250ms, and
    /// page moves wake it through the observations
    /// below (URL / loading / scroll / settings).
    private let wakeStream: AsyncStream<Void>
    private nonisolated let wakeYield:
        AsyncStream<Void>.Continuation
    private var pageObservations: [NSKeyValueObservation] = []
    private var pageCancellables: Set<AnyCancellable> = []
    /// Waits for the fixed failure content's own
    /// load to finish when a reading URL is
    /// decided during it, so the one judgement
    /// runs once the screen has settled.
    private var failureSettleCancellable:
        AnyCancellable?
    private var scheduledWakeTask: Task<Void, Never>?
    /// Body swipes for 前へ / 次へ, attached in
    /// start and detached in stop.
    private let swipeGestureHandler =
        NovelSwipeGestureHandler()

    init() {
        var yield: AsyncStream<Void>.Continuation?
        wakeStream = AsyncStream<Void>(
            bufferingPolicy: .bufferingNewest(1)
        ) { yield = $0 }
        wakeYield = yield!
        swipeGestureHandler.onSwipe = { [weak self] direction in
            self?.handleBodySwipe(direction)
        }
    }

    /// Yielding is thread-safe, so observations on
    /// any queue can wake the loop directly.
    private nonisolated func wake() {
        wakeYield.yield(())
    }

    /// Wakes the check loop after a delay, for the
    /// judgement retries that are spaced one second
    /// apart. A newer schedule replaces the old one.
    private func scheduleWake(after seconds: TimeInterval) {
        scheduledWakeTask?.cancel()
        scheduledWakeTask = Task { [weak self] in
            try? await Task.sleep(
                for: .seconds(max(0, seconds)))
            guard !Task.isCancelled else { return }
            self?.wake()
        }
    }

    /// Whether the check loop must keep running on
    /// its 250ms cadence: only auto advance counting
    /// down (time mode, or page mode once the bottom
    /// is reached). Auto advance waiting for the
    /// bottom is woken by scrolling instead.
    private var needsPeriodicCheck: Bool {
        guard !isConfirmingUnsavedMove,
              isAutoRunning, isDetermined, let page,
              !page.isLoading, !page.loadFailed
        else { return false }
        let canAdvance = isBrowsingContents
            ? canGoNext
            : links.isEpisodePage && links.next != nil
        guard canAdvance else { return false }
        if NovelStore.shared.settings.autoMode == "time" {
            return true
        }
        let metrics = scrollMetrics(page: page)
        return metrics.atBottom || metrics.overscrolled
    }

    /// Delay until the next judgement retry, or nil
    /// when no retry is pending: a failed scan is
    /// retried a few times one second apart, and a
    /// page missing a previous/next link is rescanned
    /// up to four times, also one second apart.
    private var judgementRetryDelay: TimeInterval? {
        guard let page, !page.isLoading, !page.loadFailed,
              let url = page.webView.url
        else { return nil }
        if scannedURL != url {
            guard scanAttempts > 0, scanAttempts < 5
            else { return nil }
            return max(
                0,
                1 - Date().timeIntervalSince(
                    lastScanAttemptAt))
        }
        let missingLink = isBrowsingContents
            ? links.contentsPrevious == nil
                || links.contentsNext == nil
            : links.previous == nil || links.next == nil
        guard isDetermined, missingLink,
              rescanAttempts < 4
        else { return nil }
        return max(
            0,
            1 - Date().timeIntervalSince(lastRescanAt))
    }

    /// Observes the shown page so moves wake the
    /// check loop without polling: URL and loading
    /// changes (link taps, reloads, back/forward),
    /// scrolling (auto advance reaching the bottom,
    /// and saving the reading position as it moves),
    /// and novel settings (style, auto seconds/mode).
    private func observePage(_ page: WebPage) {
        pageObservations.forEach { $0.invalidate() }
        pageObservations = []
        pageCancellables.removeAll()
        pageObservations.append(
            page.webView.observe(\.url, options: [.new]) {
                [weak self] _, _ in
                Task { @MainActor in self?.wake() }
            })
        pageObservations.append(
            page.webView.scrollView.observe(
                \.contentOffset, options: [.new]
            ) { [weak self] _, _ in
                Task { @MainActor in
                    guard let self else { return }
                    // The reading position is saved as
                    // it moves (throttled inside), so
                    // stopping the periodic check does
                    // not lose it; leaving, stopping and
                    // interruption still save forced.
                    self.saveCurrentProgress(force: false)
                    if self.isAutoRunning {
                        self.wake()
                    }
                }
            })
        page.$isLoading
            .dropFirst()
            .sink { [weak self] _ in self?.wake() }
            .store(in: &pageCancellables)
        NovelStore.shared.$settings
            .dropFirst()
            .sink { [weak self] _ in self?.wake() }
            .store(in: &pageCancellables)
        // Only this work's own relation and
        // saved-page changes wake the reading
        // screen: a full update records relations
        // and saves pages for hundreds of other
        // sites behind it, and none of those may
        // make it re-read its recorded links or
        // look for arrived body text. A nil
        // saved-page change names every site
        // (all-pages clear, replace restore).
        NovelStore.shared.episodeChainsChangedSubject
            .sink { [weak self] changedKeys in
                guard let self, self.item != nil
                else { return }
                let ownKeys = Set(
                    self.ownRegistrationIDs()
                        .map(\.uuidString))
                if !changedKeys.isDisjoint(with: ownKeys) {
                    self.mergeRecordedLinks()
                }
            }
            .store(in: &pageCancellables)
        NovelStore.shared.savedPagesChangedSubject
            .sink { [weak self] changedIDs in
                guard let self, self.item != nil
                else { return }
                if let changedIDs {
                    guard !changedIDs.isDisjoint(
                        with: self.ownRegistrationIDs())
                    else { return }
                }
                self.ownSavedPagesVersion += 1
                self.showTextIfRecordArrived()
            }
            .store(in: &pageCancellables)
        // Only this work's own held numbers wake
        // the bar: another site's numbers changing
        // during a full update must not redraw the
        // reading screen. A nil change names every
        // site (a reload, an import clear).
        NovelStore.shared.episodeNumbersChangedSubject
            .sink { [weak self] changedIDs in
                guard let self, self.item != nil
                else { return }
                if let changedIDs {
                    guard !changedIDs.isDisjoint(
                        with: self.ownRegistrationIDs())
                    else { return }
                }
                self.refreshHeldEpisodeNumbers()
            }
            .store(in: &pageCancellables)
        // This work's undetermined reading URL
        // was decided by walking from a known
        // page, behind this screen, whichever
        // entrance walked. The one judgement
        // below decides whether this screen
        // returns from the fixed failure content
        // to the ordinary display processing.
        NovelStore.shared.readingURLResolvedSubject
            .sink { [weak self] resolvedID in
                guard let self, self.item != nil,
                      self.ownRegistrationIDs()
                          .contains(resolvedID)
                else { return }
                self.showDecidedReadingPageFromFailure()
            }
            .store(in: &pageCancellables)
    }
    private var scannedURL: URL?
    private var restoredURL: URL?
    private var countdown: Double?
    private var lastAutoSeconds: Int?
    private var lastAdvanceAt = Date.distantPast
    private var lastSavedY: Double = -1
    private var lastSavedAt = Date.distantPast
    private var lastStyleSignature = ""
    private var lastStyledURL: URL?
    private var scrollToTopOnScan = false
    private var returnTarget: (url: URL, scrollY: Double)?
    private var pendingRestoreY: Double?
    /// Reload of the same URL (back online) must be rescanned, and
    /// the reading position kept if the reload resets the scroll.
    private var wasLoading = false
    private var reloadRestoreY: Double?
    private var scanAttempts = 0
    private var lastScanAttemptAt = Date.distantPast
    /// A page can gain its footer previous/next links
    /// after loading finishes (script-built footers);
    /// the first scan then finds no next link even
    /// though the page has one. While either direction
    /// is missing, the shown page is re-extracted a few
    /// times, one second apart, and only an actual
    /// change is published.
    private var rescanAttempts = 0
    private var lastRescanAt = Date.distantPast
    private var lastTickAt: Date?
    /// While the current page is being re-saved before a
    /// move, ticks must not rescan it as a new page.
    private var isLeavingPage = false
    /// Moving before the base page with 前へ: on arrival
    /// the base page shifts to that page.
    private var pendingBaseShift:
        (target: URL, baseEpisode: Int)?

    /// The one judgement for returning this
    /// screen from the fixed failure content to
    /// the ordinary display processing: the
    /// screen shows the failure content, the
    /// reading URL is no longer undetermined,
    /// and the decided reading page differs
    /// from the failure display's placeholder
    /// page. Only then does the screen move, by
    /// the same navigation every explicit move
    /// uses — gate, fetch, save, extraction and
    /// display decision included; there is no
    /// decided-position display path of its
    /// own. Anything else leaves the screen as
    /// it is: a body being read is never
    /// replaced, contents browsing stays on the
    /// contents, a failure whose page did not
    /// change is never fetched again, and
    /// material that does not all stand falls
    /// to not updating, where showing the site
    /// again still displays the decided page.
    /// A decided page held saved shows without
    /// fetching; an unsaved one fetches only
    /// under the fetch condition, so under
    /// キャッシュ利用 or 手動 (or Wi-Fi時のみ
    /// on mobile data, or offline) the failure
    /// content stays. The scroll place follows
    /// the reading position's record, and the
    /// top when none is recorded.
    private func showDecidedReadingPageFromFailure() {
        guard !isUnregisteredPreview,
              !isBrowsingContents,
              let page, let item,
              page.showingFailureContent,
              !page.isDisplayCovered,
              let placeholder =
                  page.failureContentPageURL,
              !NovelStore.shared
                  .readingURLUndetermined(for: item),
              let decided = NovelStore.shared
                  .resumeURL(for: item),
              !NovelLinkDetector.isSamePage(
                  placeholder, decided),
              !NovelStore.shared.isContentsURL(
                  decided, for: item)
        else { return }
        if page.isLoading {
            // The failure content itself is still
            // loading; judge again once it has
            // settled, from the same one place.
            failureSettleCancellable = page.$isLoading
                .dropFirst()
                .filter { !$0 }
                .first()
                .sink { [weak self] _ in
                    self?.failureSettleCancellable = nil
                    self?
                        .showDecidedReadingPageFromFailure()
                }
            return
        }
        let held = PageArchiveStore.hasSavedPage(
            itemID: item.id,
            registeredURL: item.url,
            pageURL: decided)
        let context = unsavedMoveContext(item)
        let mayFetch = context.timing.mayFetch(
            isWiFi: context.isWiFi,
            isOnline: context.isOnline)
        guard held || mayFetch else { return }
        let recordedY = NovelStore.shared
            .progress(for: item)?.scrollY
        _ = navigate(
            to: decided, force: true,
            restoreY: recordedY.flatMap {
                $0 > 0 ? $0 : nil
            },
            allowUnsavedFetch: !held && mayFetch)
    }

    /// Body text for the episode being read was
    /// saved behind the shown page (the unified
    /// check, prefetch, or extraction of a held
    /// page finishing after the display was
    /// decided): when text display is chosen and
    /// the HTML is still showing only because no
    /// text was held at decision time, switch to
    /// the text now, keeping the reading place
    /// by ratio. While the gate is up the display
    /// decision itself handles it, and a page
    /// display choice is never overridden.
    private func showTextIfRecordArrived() {
        guard displayScene == .reading,
              let page, let item, let currentURL,
              isTextDisplay, isDetermined,
              links.isEpisodePage, !isBrowsingContents,
              scannedURL == currentURL,
              !page.showingNovelText,
              !page.showingFailureContent,
              !page.isLoading, !page.isDisplayCovered,
              let record = PageArchiveStore.loadNovelText(
                  itemID: item.id, registeredURL: item.url,
                  pageURL: currentURL)
        else { return }
        pendingTextScrollRatio =
            scrollMetrics(page: page).ratio
        pendingPageScrollRatio = nil
        page.showNovelText(
            record, pageURL: currentURL,
            showImages: textShowsImages)
        countdown = nil
        setRemainingSeconds(nil)
        wake()
    }

    /// The unified check (or prefetch) recorded
    /// new previous / next relations behind the
    /// shown page: adopt them for the episode
    /// being read, so a newly posted next episode
    /// becomes tappable without replacing what is
    /// shown. The recorded relations are the ones
    /// save time judged; the shown page itself is
    /// not rescanned or reloaded for this.
    private func mergeRecordedLinks() {
        guard !isUnregisteredPreview,
              let item, let currentURL,
              shownPageRecordsAllowed(
                  url: currentURL, item: item),
              isDetermined, links.isEpisodePage,
              !isBrowsingContents,
              let recorded = NovelStore.shared
                  .recordedNovelLinks(
                      for: item, pageURL: currentURL)
        else { return }
        if links.previous != recorded.previousURL
            || links.next != recorded.nextURL {
            links.previous = recorded.previousURL
            links.next = recorded.nextURL
            updateCurrentEpisode()
            wake()
        }
    }

    func start(
        item: LinkItem, page: WebPage,
        isUnregisteredPreview: Bool = false,
        scene: NovelDisplayScene = .reading
    ) {
        if self.item?.id == item.id, self.page === page, task != nil {
            self.isUnregisteredPreview =
                isUnregisteredPreview
            self.displayScene = isUnregisteredPreview
                ? .unregisteredBrowsing : scene
            // A retained screen shown again is a
            // display entrance: the opening
            // display is re-read and applied to
            // the page being read, and the one
            // unified check runs behind it.
            self.item = item
            refreshHeldEpisodeNumbers()
            applyDisplayDecision(for: item)
            if currentURL != nil,
               self.displayScene == .reading {
                applyOpeningDisplayToCurrentPage()
            }
            requestDisplayCheck(item)
            wake()
            return
        }
        stop(save: true)
        // A retained page registered from the
        // preview screen carries its detachment
        // with it, so reopening the site does
        // not start recording the shown page
        // before it belongs to the registration.
        shownPageDetachedFromRegistration =
            page.shownPageDetachedFromRegistration
        self.isUnregisteredPreview =
            isUnregisteredPreview
        self.displayScene = isUnregisteredPreview
            ? .unregisteredBrowsing : scene
        self.item = item
        self.page = page
        refreshHeldEpisodeNumbers()
        links = NovelLinkSet()
        setRemainingSeconds(nil)
        countdown = nil
        isDetermined = false
        scannedURL = nil
        restoredURL = nil
        currentURL = nil
        currentEpisode = nil
        currentEpisodeUnknown = false
        episodeURLs = isUnregisteredPreview
            ? []
            : NovelStore.shared.episodeList(for: item.id)
        isAutoRunning = false
        scrollToTopOnScan = false
        canReturnFromTop = false
        isAtTop = false
        isBrowsingContents = false
        contentsIndex = 0
        // Opening display from the settings: the
        // site's choice first, then its domain's
        // default. A page without extracted text
        // still shows the page itself (the scan
        // only switches when a record is held), and
        // a text-only page shows its text as before.
        applyDisplayDecision(for: item)
        pendingTextScrollRatio = nil
        pendingPageScrollRatio = nil
        pendingBaseShift = nil
        clearPendingUnsavedMove()
        returnTarget = nil
        pendingRestoreY = nil
        wasLoading = false
        reloadRestoreY = nil
        scanAttempts = 0
        rescanAttempts = 0
        lastTickAt = nil
        isLeavingPage = false
        lastSavedY = -1
        lastStyleSignature = ""
        lastStyledURL = nil
        observePage(page)
        swipeGestureHandler.attach(to: page.webView)
        page.novelTextPriority = isTextDisplay
        requestDisplayCheck(item)
        task = Task { [weak self] in
            guard let self else { return }
            var iterator = self.wakeStream
                .makeAsyncIterator()
            while !Task.isCancelled {
                await self.tick()
                if Task.isCancelled { break }
                if self.needsPeriodicCheck {
                    try? await Task.sleep(
                        for: .milliseconds(250))
                } else {
                    // Judgement done and auto advance
                    // not counting: wait for a page
                    // move, a scroll, a settings
                    // change, or the next judgement
                    // retry, instead of re-checking
                    // every 250ms.
                    if let delay =
                        self.judgementRetryDelay {
                        self.scheduleWake(after: delay)
                    }
                    _ = await iterator.next()
                }
            }
        }
    }

    /// The registration was saved from the
    /// unregistered preview screen. Registration
    /// is a display entrance like any other, not
    /// an exception: the browsing scene ends and
    /// the display settings decide from this
    /// moment. A shown contents page is contents
    /// browsing (page display, reading position
    /// unmoved, 本文 returns to the base page).
    /// A shown episode under a text choice goes
    /// under the gate at once — spinner only —
    /// until the shown page is saved and its
    /// extraction decides, in
    /// `finishRegistrationDisplay`. A shown page
    /// that is not part of the registration stays
    /// as the browsing page it was until it
    /// belongs; nothing is recorded from it.
    func didRegister(
        item: LinkItem, page: WebPage,
        shownIsContents: Bool,
        shownBelongsToRegistration: Bool = true
    ) {
        if self.item?.id != item.id || self.page !== page {
            start(item: item, page: page)
        }
        isUnregisteredPreview = false
        shownPageDetachedFromRegistration =
            !shownBelongsToRegistration
        displayScene = .reading
        self.item = item
        refreshHeldEpisodeNumbers()
        let decision = applyDisplayDecision(
            for: item)
        let shownURL = currentPageURL
        if shownIsContents
            || shownURL.map({
                NovelStore.shared.isContentsURL(
                    $0, for: item)
            }) == true {
            isBrowsingContents = true
            isAtTop = true
            canReturnFromTop = true
            returnTarget = nil
            if let shownURL,
               let index = NovelStore.shared
                   .contentsIndex(
                       of: shownURL, for: item) {
                contentsIndex = index
            }
        } else {
            isBrowsingContents = false
            isAtTop = false
            canReturnFromTop = false
            if decision.isText,
               shownBelongsToRegistration,
               !page.showingNovelText {
                page.beginDisplayCover()
            }
        }
        updateCurrentEpisode()
        wake()
    }

    /// The shown page has been saved under the
    /// new registration: finish the registration
    /// display decision. Text held shows as
    /// text; otherwise extraction from the saved
    /// copy decides under the gate, and a
    /// finished extraction with no text shows
    /// the page with the reason. Contents
    /// browsing and a detached shown page keep
    /// the page they show.
    func finishRegistrationDisplay() {
        guard !isUnregisteredPreview,
              !isBrowsingContents,
              !shownPageDetachedFromRegistration,
              let page, let item,
              let pageURL = currentPageURL,
              !NovelStore.shared.isContentsURL(
                  pageURL, for: item)
        else { return }
        let decision = applyDisplayDecision(
            for: item)
        guard decision.isText,
              !page.showingNovelText else { return }
        if let record = currentNovelText {
            pendingTextScrollRatio =
                scrollMetrics(page: page).ratio
            pendingPageScrollRatio = nil
            page.showNovelText(
                record, pageURL: pageURL,
                showImages: decision.showsImages)
            wake()
            return
        }
        page.beginDisplayExtractionFromShownPage(
            pageURL: pageURL)
    }

    /// Records the episode being read once the
    /// registration and its saved page exist.
    /// Contents browsing records nothing; a page
    /// whose judgement has not run yet is recorded
    /// by its scan, which now runs registered.
    func recordShownPageAfterRegistration() {
        guard !isUnregisteredPreview,
              !isBrowsingContents,
              let item, let currentURL,
              shownPageRecordsAllowed(
                  url: currentURL, item: item),
              links.isEpisodePage,
              !NovelStore.shared.isContentsURL(
                  currentURL, for: item)
        else { return }
        let recorded = NovelStore.shared
            .recordShownEpisode(
                item: item, url: currentURL,
                previous: links.previous,
                next: links.next,
                isEpisodePage: links.isEpisodePage,
                recordPosition: true
            ) { item }
        applyPlacement(recorded.placement)
        saveCurrentProgress(force: true)
    }

    func stop(save: Bool = true) {
        if save { saveCurrentProgress(force: true) }
        task?.cancel()
        task = nil
        scheduledWakeTask?.cancel()
        scheduledWakeTask = nil
        pageObservations.forEach { $0.invalidate() }
        pageObservations = []
        pageCancellables.removeAll()
        failureSettleCancellable = nil
        swipeGestureHandler.detach()
        clearPendingUnsavedMove()
        isAutoRunning = false
        countdown = nil
        setRemainingSeconds(nil)
    }

    /// App left / screen locked: save position and stop the countdown.
    /// There is no pause state; auto advance is simply on or off.
    func handleInterruption() {
        saveCurrentProgress(force: true)
        clearPendingUnsavedMove()
        isAutoRunning = false
        countdown = nil
        setRemainingSeconds(nil)
    }

    /// Auto advance starts only when the bar button is tapped. The
    /// settings screen chooses the mode; it never starts by itself.
    func toggleAuto() {
        isAutoRunning.toggle()
        countdown = nil
        setRemainingSeconds(nil)
        wake()
    }

    func setAutoSeconds(_ seconds: Int) {
        NovelStore.shared.updateSettings { $0.autoSeconds = min(999, max(1, seconds)) }
        wake()
    }

    /// A body swipe: left is 次へ, right is 前へ,
    /// through the same goNext / goPrevious as
    /// the bar buttons, so contents paging, the
    /// unsaved-episode mobile-data confirmation
    /// and auto advance all behave exactly as
    /// the buttons do. With no move that way
    /// (the button would be disabled) nothing
    /// happens. While text is selected the
    /// swipe belongs to the selection, not to
    /// episode moving.
    private func handleBodySwipe(
        _ direction: UISwipeGestureRecognizer.Direction
    ) {
        guard NovelStore.shared.settings
            .swipePageSwitchEnabled,
            !isConfirmingUnsavedMove,
            let page
        else { return }
        let canMove = direction == .left
            ? canGoNext : canGoPrevious
        guard canMove else { return }
        let url = page.webView.url
        Task { [weak self] in
            guard let self else { return }
            let selected = (try? await page.webView
                .evaluateJavaScript(
                    "window.getSelection"
                    + " ? String(window.getSelection())"
                    + " : ''")) as? String
            guard selected?.isEmpty ?? true,
                  page.webView.url == url
            else { return }
            if direction == .left {
                goNext()
            } else {
                goPrevious()
            }
        }
    }

    func goNext() {
        guard !isConfirmingUnsavedMove else { return }
        if isBrowsingContents {
            let target = links.contentsNext
                ?? (contentsURLs.indices.contains(
                    contentsIndex + 1)
                    ? contentsURLs[contentsIndex + 1]
                    : nil)
            _ = requestMove(to: target) {
                [weak self] approved in
                guard let self else { return false }
                return self.goContentsLink(
                    self.links.contentsNext, by: 1,
                    allowUnsavedFetch: approved)
            }
            return
        }
        _ = requestMove(to: links.next) {
            [weak self] approved in
            guard let self else { return false }
            if self.navigate(
                to: self.links.next,
                allowUnsavedFetch: approved) {
                self.returnTarget = nil
                return true
            }
            return false
        }
    }
    func goPrevious() {
        guard !isConfirmingUnsavedMove else { return }
        if isBrowsingContents {
            let target = links.contentsPrevious
                ?? (contentsIndex > 0
                    ? contentsURLs[contentsIndex - 1]
                    : nil)
            _ = requestMove(to: target) {
                [weak self] approved in
                guard let self else { return false }
                return self.goContentsLink(
                    self.links.contentsPrevious, by: -1,
                    allowUnsavedFetch: approved)
            }
            return
        }
        // Leaving the base page backwards shifts the
        // base page to the page before it (no extra
        // confirmation). Jumping before the base page
        // from the contents or by episode number does
        // not shift it.
        if !isUnregisteredPreview,
           let item, let currentURL,
           let base = NovelStore.shared.baseURL(for: item),
           NovelLinkDetector.isSamePage(currentURL, base),
           let previous = links.previous {
            pendingBaseShift = (
                target: previous,
                baseEpisode: NovelStore.shared
                    .baseEpisode(for: item))
        }
        let result = requestMove(to: links.previous) {
            [weak self] approved in
            guard let self else { return false }
            if self.navigate(
                to: self.links.previous,
                allowUnsavedFetch: approved) {
                self.returnTarget = nil
                return true
            }
            return false
        }
        // nil means the confirmation is waiting;
        // cancelling clears the base shift there.
        if result == false {
            pendingBaseShift = nil
        }
    }

    /// Pages inside the contents: the paging link
    /// judged on the shown page first (its href used
    /// exactly as carried), and the registered
    /// contents pages in order only when no such link
    /// was judged. Nothing here updates the reading
    /// position, total or prefetch basis.
    @discardableResult
    private func goContentsLink(
        _ url: URL?, by offset: Int,
        allowUnsavedFetch: Bool = false
    ) -> Bool {
        if let url {
            if navigate(
                to: url, force: true,
                allowUnsavedFetch: allowUnsavedFetch) {
                isBrowsingContents = true
                if let item,
                   let index = NovelStore.shared
                    .contentsIndex(of: url, for: item) {
                    contentsIndex = index
                }
                return true
            }
            return false
        }
        return goContentsPage(
            by: offset,
            allowUnsavedFetch: allowUnsavedFetch)
    }

    /// Switches the registered contents pages in
    /// registration order.
    @discardableResult
    private func goContentsPage(
        by offset: Int,
        allowUnsavedFetch: Bool = false
    ) -> Bool {
        let urls = contentsURLs
        let destination = contentsIndex + offset
        guard urls.indices.contains(destination) else {
            return false
        }
        if navigate(
            to: urls[destination], force: true,
            allowUnsavedFetch: allowUnsavedFetch) {
            contentsIndex = destination
            isBrowsingContents = true
            return true
        }
        return false
    }

    /// Contents pages (目次), registered separately and
    /// viewed only. Disabled when none is registered.
    /// Coming from an episode page, remember that page
    /// and its scroll position so 本文 can return to
    /// exactly where the user was reading. The move
    /// goes through the same unsaved-fetch judgement
    /// as an episode move: a contents page whose
    /// saved copy was deleted is fetched (and saved
    /// again, chapter headings and episode titles
    /// recorded with it) instead of being refused
    /// as an unsaved page in offline saved-page
    /// display, which left the contents unfetchable
    /// after saved pages were deleted.
    func goTop() {
        let urls = contentsURLs
        guard !urls.isEmpty else { return }
        let index = min(max(contentsIndex, 0),
                        urls.count - 1)
        if isBrowsingContents,
           let currentURL,
           NovelLinkDetector.isSamePage(
               currentURL, urls[index]) {
            return
        }
        let target: (url: URL, scrollY: Double)? =
            (links.isEpisodePage && currentURL != nil && page != nil)
            ? (currentURL!, Double(page!.webView.scrollView.contentOffset.y))
            : returnTarget
        _ = requestMove(to: urls[index]) {
            [weak self] approved in
            guard let self else { return false }
            if self.navigate(
                to: urls[index], force: true,
                allowUnsavedFetch: approved) {
                self.contentsIndex = index
                self.isBrowsingContents = true
                self.returnTarget = target
                return true
            }
            return false
        }
    }

    /// Back to the body (本文): the page and scroll
    /// position left for the contents, or the reading
    /// position when the contents was opened directly.
    /// The same unsaved-fetch judgement as goTop, so
    /// an episode whose saved copy was deleted is
    /// fetched and saved again on the way back.
    func goBackFromTop() {
        // While the reading page URL is
        // undetermined there is no body page
        // to return to: the recorded URL and
        // the base page fallback below both
        // name the base page, and moving
        // there would record it as the
        // reading position. Stay on the
        // contents until the update check
        // decides the page.
        guard !isReadingURLUndetermined
        else { return }
        let store = NovelStore.shared
        let progress = item.flatMap {
            store.progress(for: $0)
        }
        let targetURL = returnTarget?.url
            ?? progress.flatMap { URL(string: $0.urlString) }
            ?? item.flatMap { store.baseURL(for: $0) }
        guard let targetURL else { return }
        let restoreY = returnTarget?.scrollY
            ?? progress?.scrollY
        _ = requestMove(to: targetURL) {
            [weak self] approved in
            guard let self else { return false }
            if self.navigate(
                to: targetURL, force: true,
                restoreY: restoreY,
                allowUnsavedFetch: approved) {
                self.returnTarget = nil
                self.canReturnFromTop = false
                self.isBrowsingContents = false
                self.isAtTop = false
                return true
            }
            return false
        }
    }

    /// Jump to an episode number (actual episode
    /// numbers; there is no separate displayed/original
    /// numbering). The remembered episode list is used
    /// only for this jump: it is not updated from the
    /// contents page, the contents is never fetched to
    /// build it, and it never decides the total.
    /// Connected saved pages come first (works offline),
    /// then the remembered list. Returns an error
    /// message, or nil on success.
    func goToEpisode(_ number: Int) async -> String? {
        guard number >= 1 else {
            return "話数は1以上で指定してください。"
        }
        if number == currentEpisode, links.isEpisodePage {
            return nil
        }
        if !isUnregisteredPreview, let item,
           let connected = NovelStore.shared
               .connectedSavedEpisodes(for: item),
           let target = connected.first(where: {
               $0.episode == number
           }) {
            let result = requestMove(to: target.url) {
                [weak self] approved in
                guard let self else { return false }
                if self.navigate(
                    to: target.url, force: true,
                    allowUnsavedFetch: approved) {
                    self.returnTarget = nil
                    self.canReturnFromTop = false
                    return true
                }
                return false
            }
            // nil: confirmation waiting in the bar.
            if result != false { return nil }
            return "その話は保存されていないため、保存ページでは移動できません。"
        }
        // A page the chain, the base page or an
        // imported position's anchor names, even
        // when it is not saved yet.
        if !isUnregisteredPreview, let item,
           let target = NovelStore.shared
               .knownEpisodeURL(
                   for: item, episode: number) {
            let result = requestMove(to: target) {
                [weak self] approved in
                guard let self else { return false }
                if self.navigate(
                    to: target, force: true,
                    allowUnsavedFetch: approved) {
                    self.returnTarget = nil
                    self.canReturnFromTop = false
                    return true
                }
                return false
            }
            if result != false { return nil }
            return "その話は保存されていないため、保存ページでは移動できません。"
        }
        if number <= episodeURLs.count {
            let target = episodeURLs[number - 1]
            let result = requestMove(to: target) {
                [weak self] approved in
                guard let self else { return false }
                if self.navigate(
                    to: target, force: true,
                    allowUnsavedFetch: approved) {
                    self.returnTarget = nil
                    self.canReturnFromTop = false
                    return true
                }
                return false
            }
            if result != false { return nil }
            return "その話は保存されていないため、保存ページでは移動できません。"
        }
        if let total = totalEpisodes, number > total {
            return "総数（\(total)話）を超える話数は指定できません。"
        }
        return "その話への移動先が分からないため、話数指定では移動できません。"
    }

    /// Rows of the saved-episodes contents for the
    /// site being read (text display's 目次).
    var savedContentsEntries:
        [NovelStore.SavedContentsEntry] {
        guard !isUnregisteredPreview else { return [] }
        return item.map {
            NovelStore.shared.savedContentsEntries(for: $0)
        } ?? []
    }

    /// The work's title, shown at the top of the
    /// saved-episodes contents list and scrolling
    /// with it (the sheet's own 「目次」 title stays
    /// fixed above the list).
    var savedContentsTitle: String? {
        let title = item?.title.trimmingCharacters(
            in: .whitespacesAndNewlines)
        return (title?.isEmpty == false) ? title : nil
    }

    /// Opens one episode chosen from the
    /// saved-episodes contents, through the same
    /// navigation as episode moves and jumps. The
    /// display follows the opening-display settings
    /// (site first, then domain), re-read here so a
    /// setting changed while reading applies to the
    /// chosen episode. An unsaved episode is fetched
    /// by that same navigation, which saves and
    /// extracts it on arrival; the mobile-data
    /// confirmation before fetching is the caller's
    /// (the bar asks before calling this).
    @discardableResult
    func openSavedContentsEntry(
        _ entry: NovelStore.SavedContentsEntry,
        mobileFetchConfirmed: Bool = false
    ) -> Bool {
        guard !isUnregisteredPreview,
              let item, let url = entry.url else {
            return false
        }
        // Choosing the episode already shown
        // changes nothing: not a new display.
        if let currentURL,
           NovelLinkDetector.isSamePage(currentURL, url),
           links.isEpisodePage {
            return true
        }
        // Same judgement as every explicit move.
        // A confirmation decision only fetches when
        // the caller says the user already approved
        // using mobile data in the sheet.
        let allowUnsavedFetch: Bool
        switch unsavedMoveDecision(to: url) {
        case .savedPage, .queue:
            allowUnsavedFetch = false
        case .fetch(let approved):
            allowUnsavedFetch = approved
        case .confirm:
            guard mobileFetchConfirmed else {
                return false
            }
            allowUnsavedFetch = true
        }
        if navigate(
            to: url, force: true,
            allowUnsavedFetch: allowUnsavedFetch) {
            returnTarget = nil
            canReturnFromTop = false
            isBrowsingContents = false
            return true
        }
        return false
    }

    /// The contents chose the episode already shown:
    /// only the display may need to follow the
    /// opening-display settings.
    private func applyOpeningDisplayToCurrentPage() {
        guard let page, let currentURL, let item,
              !page.isDisplayCovered,
              !isBrowsingContents,
              !isReadingURLUndetermined,
              !page.showingFailureContent,
              !shownPageDetachedFromRegistration,
              !NovelStore.shared.isContentsURL(
                  currentURL, for: item)
        else { return }
        if isTextDisplay {
            if !page.showingNovelText {
                if let record = currentNovelText {
                    pendingTextScrollRatio =
                        scrollMetrics(page: page).ratio
                    pendingPageScrollRatio = nil
                    page.showNovelText(
                        record, pageURL: currentURL,
                        showImages: textShowsImages)
                } else {
                    // No record yet: extraction from
                    // the saved data decides, under
                    // the gate, before the page
                    // shows as the fallback.
                    page.beginDisplayExtraction(
                        pageURL: currentURL,
                        showReasonOnNoText: true)
                }
            }
        } else if page.showingNovelText,
                  !switchToPageDisplay(
                    page: page, pageURL: currentURL) {
            // Text-only page: the text is all
            // that is held, so it stays shown.
            isTextDisplay = true
        }
        wake()
    }

    @discardableResult
    private func navigate(
        to url: URL?, force: Bool = false,
        restoreY: Double? = nil,
        allowUnsavedFetch: Bool = false
    ) -> Bool {
        guard let url, let page, !page.isLoading else { return false }
        // Every move to another page decides its
        // form from the settings at this moment,
        // through the one decision. An explicit
        // menu action's result on the page being
        // left, and any stale session reading,
        // end here.
        if let item {
            applyDisplayDecision(for: item)
        }
        // Offline saved-page display can only move to pages that are
        // saved. Starting the navigation anyway would be cancelled
        // by the page, and the rescan of the current page would
        // then scroll it back to the top, losing the reading place.
        if page.isOfflineArchiveMode, !allowUnsavedFetch,
           let item,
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
        pendingPageScrollRatio = nil
        saveCurrentProgress(force: true)
        links = NovelLinkSet()
        isDetermined = false
        scannedURL = nil
        countdown = nil
        setRemainingSeconds(nil)
        scrollToTopOnScan = restoreY == nil
        pendingRestoreY = restoreY
        reloadRestoreY = nil
        scanAttempts = 0
        rescanAttempts = 0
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
            // A saved episode is shown from storage,
            // online or offline: moving to it is not
            // a re-fetch. Only an unsaved page is
            // fetched here, through the page's own
            // navigation policy and fetch condition.
            if !page.showSavedPageIfHeld(url: url) {
                if allowUnsavedFetch {
                    page.loadUnsavedPage(url: url)
                } else {
                    page.loadDisplayRequest(request)
                }
            }
            if let item = self.item {
                self.requestDisplayCheck(item)
            }
            self.wake()
        }
        wake()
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
            setRemainingSeconds(nil)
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
        if page.showingNovelText, scannedURL == url {
            // The body text replaced the page at the
            // same URL: links and position already
            // judged from the page stand, and the text
            // itself is never rescanned as a page.
            wasLoading = false
            await applyStyleIfNeeded(page: page)
            if let ratio = pendingTextScrollRatio {
                pendingTextScrollRatio = nil
                _ = try? await page.webView
                    .evaluateJavaScript(
                        "window.scrollTo(0, "
                            + "Math.max(0, "
                            + "(document.documentElement"
                            + ".scrollHeight - window.innerHeight)"
                            + " * \(ratio))); true")
            }
            saveCurrentProgress(force: false)
            updateAutoAdvance(
                page: page, settings: store.settings)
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

        if isDetermined,
           isBrowsingContents
            ? links.contentsPrevious == nil
                || links.contentsNext == nil
            : links.previous == nil || links.next == nil,
           rescanAttempts < 4,
           Date().timeIntervalSince(lastRescanAt) >= 1 {
            rescanAttempts += 1
            lastRescanAt = Date()
            await refreshLinks(page: page, item: item,
                               currentURL: url)
            return
        }

        await applyStyleIfNeeded(page: page)
        saveCurrentProgress(force: false)
        updateAutoAdvance(page: page, settings: store.settings)
    }

    private func scan(page: WebPage, item: LinkItem, currentURL url: URL) async {
        let store = NovelStore.shared
        if page.showingFailureContent {
            // The fixed failure content is not a
            // page of the work: no links are judged
            // from it and the reading position does
            // not move to it.
            links = NovelLinkSet()
            scannedURL = url
            currentURL = url
            isDetermined = true
            scanAttempts = 0
            if store.readingURLUndetermined(
                for: item) {
                // The reading episode is known but
                // its page is not: 前へ・次へ have
                // no links to follow, and the
                // episode jump stays untappable
                // until the page is decided. The
                // bar still shows the recorded
                // episode.
                currentEpisode = store.progress(
                    for: item)?.currentEpisode
                currentEpisodeUnknown = true
            }
            return
        }
        // Only inspect the page already being displayed; never crawl ahead.
        lastScanAttemptAt = Date()
        let atContents = store.isContentsURL(url, for: item)
        if atContents {
            isBrowsingContents = true
            if let index = store.contentsIndex(
                of: url, for: item) {
                contentsIndex = index
            }
        }
        var judgementContext:
            NovelLinkJudgementContext?
        if let result = try? await page.webView.evaluateJavaScript(NovelLinkDetector.extractScript),
           let json = result as? String {
            let classified = NovelLinkDetector
                .classifyWithJudgementContext(
                    json: json, currentURL: url,
                    item: item,
                    browsingContents:
                        isBrowsingContents,
                    store: store)
            judgementContext = classified.context
            if classified.links != links {
                links = classified.links
            }
            scanAttempts = 0
        } else if scanAttempts < 4 {
            scanAttempts += 1
            return
        } else {
            links = NovelLinkSet()
            links.isContentsPage = atContents
            scanAttempts = 0
        }
        if !isUnregisteredPreview,
           !isBrowsingContents, !atContents {
            // Recorded previous/next from save time
            // fill what the shown page did not judge
            // (a text-only page has no links of its
            // own at all).
            if let recorded = store.recordedNovelLinks(
                for: item, pageURL: url) {
                if links.previous == nil,
                   let previous = recorded.previousURL {
                    links.previous = previous
                }
                if links.next == nil,
                   let next = recorded.nextURL {
                    links.next = next
                }
                if (recorded.previousURL != nil
                    || recorded.nextURL != nil),
                   !links.isEpisodePage {
                    links.isEpisodePage = true
                }
            }
        }
        if page.showingNovelText,
           displayScene == .reading,
           NovelStore.shared
               .displayDecision(for: item).isText {
            isTextDisplay = true
        }
        scannedURL = url
        currentURL = url
        isDetermined = true
        rescanAttempts = 0
        lastRescanAt = Date()
        if links.isEpisodePage {
            // Choosing an episode (from the contents or
            // anywhere) ends contents browsing and is a
            // normal move. A page that is neither
            // previous nor next does not become an
            // episode page, so it never moves the
            // reading position.
            isBrowsingContents = false
        }
        isAtTop = isBrowsingContents || links.isContentsPage
        canReturnFromTop = isBrowsingContents
        if !isAtTop {
            returnTarget = nil
            canReturnFromTop = false
        }
        if isBrowsingContents {
            // Contents pagination is not the next
            // episode: the bar's 前へ/次へ switch the
            // registered contents pages instead, and
            // nothing here updates position, total or
            // basis.
            links.previous = nil
            links.next = nil
        }
        // The episode list is for episode-number jumps
        // only and is not updated from pages shown
        // (contents included).
        if episodeURLs.isEmpty,
           !isUnregisteredPreview {
            episodeURLs = store.episodeList(for: item.id)
        }
        // The relation record, a possible base-page
        // move and the position record for this
        // page settle together below, once. A page
        // detached at registration time records
        // nothing until it belongs to the
        // registration.
        if !isUnregisteredPreview,
           shownPageRecordsAllowed(
               url: url, item: item) {
            // The relation record, a possible
            // base-page move, the placement and the
            // position record settle together in
            // the store, for this site only. Only
            // episode pages move the reading
            // position, and an update check
            // reloading the open page is not the
            // user opening it, so it never records
            // the position either.
            let recorded = store.recordShownEpisode(
                item: item, url: url,
                previous: links.previous,
                next: links.next,
                isEpisodePage: links.isEpisodePage,
                recordPosition:
                    !page.consumeAutoCheckReload(),
                carriedPosition: judgementContext?
                    .chainedEpisodePosition
            ) { [self] in
                // Moving before the base page with
                // 前へ shifts the base page to this
                // page, between the relation record
                // and the placement.
                if let shift = pendingBaseShift,
                   NovelLinkDetector.isSamePage(
                       url, shift.target) {
                    pendingBaseShift = nil
                    if shift.baseEpisode > 1,
                       store.requestBasePageChange(
                           item: item, newBaseURL: url,
                           newBaseEpisode:
                               shift.baseEpisode - 1,
                           reason: .movedBeforeBase) {
                        var moved = item
                        moved.urlString =
                            url.absoluteString
                        moved.baseEpisode =
                            shift.baseEpisode - 1
                        self.item = moved
                    }
                } else if pendingBaseShift != nil,
                          links.isEpisodePage {
                    pendingBaseShift = nil
                }
                return self.item ?? item
            }
            applyPlacement(recorded.placement)
        } else {
            pendingBaseShift = nil
            updateCurrentEpisode(
                carriedPosition: judgementContext?
                    .chainedEpisodePosition)
            _ = page.consumeAutoCheckReload()
        }
        await applyStyleIfNeeded(page: page, force: true)
        if isTextDisplay, !page.showingNovelText,
           links.isEpisodePage,
           let record = PageArchiveStore.loadNovelText(
               itemID: item.id, registeredURL: item.url,
               pageURL: url) {
            // Body-text display carries across episode
            // moves. The scroll decision below is the
            // page's; the text keeps the same place by
            // ratio when there is one to keep.
            let ratio: Double?
            if pendingRestoreY != nil
                || scrollToTopOnScan {
                ratio = nil
            } else if !isUnregisteredPreview,
                      let progress = store.progress(
                        for: item),
                      progress.urlString
                        == url.absoluteString {
                ratio = progress.scrollRatio
            } else {
                ratio = nil
            }
            pendingRestoreY = nil
            reloadRestoreY = nil
            scrollToTopOnScan = false
            pendingTextScrollRatio = ratio
            page.showNovelText(
                record, pageURL: url,
                showImages: textShowsImages)
            countdown = nil
            setRemainingSeconds(nil)
            return
        }
        if let pending = pendingPageScrollRatio,
           !NovelLinkDetector.isSamePage(
               pending.url, url)
               || !links.isEpisodePage {
            // A move superseded the display switch
            // that queued this place, or the shown
            // page is not an episode to place.
            pendingPageScrollRatio = nil
        }
        if let pending = pendingPageScrollRatio,
           links.isEpisodePage {
            pendingPageScrollRatio = nil
            pendingRestoreY = nil
            reloadRestoreY = nil
            scrollToTopOnScan = false
            await restoreScroll(
                page: page, currentURL: url,
                y: maxScrollOffset(page: page)
                    * pending.ratio)
        } else if let restoreY = pendingRestoreY {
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
        setRemainingSeconds(nil)
        // A page reached by a link, back / forward
        // or a form is a display entrance too: the
        // one unified check, behind the shown page.
        requestDisplayCheck(item)
    }

    /// Re-extracts the shown page's links and adopts
    /// the result only when it changed. Used for the
    /// delayed rescans after loading and when the
    /// judgement check screen opens, so neither the bar
    /// nor the check screen keeps showing a scan from
    /// before the page's footer links appeared.
    private func refreshLinks(
        page: WebPage, item: LinkItem, currentURL url: URL
    ) async {
        guard page.webView.url == url, !page.isLoading,
              let result = try? await page.webView
                .evaluateJavaScript(
                    NovelLinkDetector.extractScript),
              let json = result as? String else { return }
        let classified = NovelLinkDetector
            .classifyWithJudgementContext(
                json: json, currentURL: url, item: item,
                browsingContents: isBrowsingContents,
                store: NovelStore.shared)
        var refreshed = classified.links
        if isBrowsingContents {
            refreshed.previous = nil
            refreshed.next = nil
        }
        guard refreshed != links else { return }
        let materialChange =
            refreshed.previous != links.previous
            || refreshed.next != links.next
            || refreshed.isEpisodePage != links.isEpisodePage
        links = refreshed
        if links.isEpisodePage {
            isBrowsingContents = false
            isAtTop = false
            canReturnFromTop = false
        }
        if materialChange, links.isEpisodePage,
           !isUnregisteredPreview,
           shownPageRecordsAllowed(
               url: url, item: item) {
            let recorded = NovelStore.shared
                .recordShownEpisode(
                    item: item, url: url,
                    previous: links.previous,
                    next: links.next,
                    isEpisodePage: links.isEpisodePage,
                    recordPosition: true,
                    carriedPosition: classified.context?
                        .chainedEpisodePosition
                ) { item }
            applyPlacement(recorded.placement)
        }
    }

    /// The judgement check screen opens on a fresh
    /// extraction of the page being shown.
    func refreshLinkInspection() async {
        guard let page, let item, let url = currentURL,
              scannedURL == url,
              !page.showingNovelText else { return }
        await refreshLinks(page: page, item: item,
                           currentURL: url)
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

    /// Applies a placement only when it actually
    /// changed: assigning the same episode /
    /// unknown values still publishes and redraws
    /// the bar (an open menu included).
    private func applyPlacement(
        _ placement: NovelStore.ShownEpisodePlacement
    ) {
        if currentEpisode != placement.episode {
            currentEpisode = placement.episode
        }
        if currentEpisodeUnknown != placement.unknown {
            currentEpisodeUnknown = placement.unknown
        }
    }

    private func updateCurrentEpisode(
        carriedPosition: Int?? = nil
    ) {
        if isUnregisteredPreview {
            // Only the entered page itself can be
            // placed, as the base episode it was
            // opened as; anything else is unknown
            // rather than read from a same-URL
            // registration's records.
            if let currentURL, links.isEpisodePage,
               let item,
               let base = NovelStore.shared
                   .baseURL(for: item),
               NovelLinkDetector.isSamePage(
                   currentURL, base) {
                applyPlacement(.init(
                    episode: NovelStore.shared
                        .baseEpisode(for: item),
                    unknown: false))
            } else if links.isEpisodePage {
                applyPlacement(.init(
                    episode: nil, unknown: true))
            } else {
                applyPlacement(.init(
                    episode: nil, unknown: false))
            }
            return
        }
        guard let item else {
            applyPlacement(.init(
                episode: nil, unknown: false))
            return
        }
        // The placement judgement itself lives in
        // the store (this site only); the screen
        // only applies the result. A carried
        // chained number from this showing's
        // judgement material stands when nothing
        // recorded since the capture.
        applyPlacement(NovelStore.shared
            .shownEpisodePlacement(
                for: item, url: currentURL,
                isEpisodePage: links.isEpisodePage,
                carriedPosition: carriedPosition))
    }

    private func applyStyleIfNeeded(page: WebPage, force: Bool = false) async {
        let settings = NovelStore.shared.settings
        let signature = "\(settings.fontScale)-\(settings.background)-\(page.showingNovelText)"
        // Force means "a scan ran", not "restyle the
        // document being read": injecting the style
        // again shifts layout under the reader.
        // Only a new document (URL changed since
        // styling) or a changed setting restyles.
        let url = page.webView.url
        guard signature != lastStyleSignature
            || (force && lastStyledURL != url)
        else { return }
        lastStyleSignature = signature
        lastStyledURL = url
        page.refreshNovelStyleUserScript()
        _ = try? await page.webView.evaluateJavaScript(NovelLinkDetector.styleScript(settings: settings, applyBackground: page.showingNovelText))
    }

    private func restoreScroll(page: WebPage, currentURL: URL, y: Double) async {
        restoredURL = currentURL
        let targetY = max(0, y)
        _ = try? await page.webView.evaluateJavaScript("window.scrollTo(0, \(targetY)); true")
        try? await Task.sleep(for: .milliseconds(700))
        // Second apply only for layout settling:
        // never pull the page back while the
        // reader is already scrolling it.
        let scrollView = page.webView.scrollView
        if page.webView.url == currentURL,
           !scrollView.isDragging,
           !scrollView.isDecelerating,
           !scrollView.isTracking {
            _ = try? await page.webView.evaluateJavaScript("window.scrollTo(0, \(targetY)); true")
        }
        lastSavedY = targetY
    }

    private func restoreScrollIfNeeded(page: WebPage, item: LinkItem, currentURL: URL) async {
        guard !isUnregisteredPreview,
              restoredURL != currentURL,
              let progress = NovelStore.shared.progress(for: item),
              progress.urlString == currentURL.absoluteString,
              progress.scrollY > 10 else {
            restoredURL = currentURL
            return
        }
        restoredURL = currentURL
        let y = max(0, progress.scrollY)
        _ = try? await page.webView.evaluateJavaScript("window.scrollTo(0, \(y)); true")
        // Layout can shift after fonts/images settle; apply once more,
        // unless the reader is already scrolling.
        try? await Task.sleep(for: .milliseconds(700))
        let scrollView = page.webView.scrollView
        if page.webView.url == currentURL,
           !scrollView.isDragging,
           !scrollView.isDecelerating,
           !scrollView.isTracking {
            _ = try? await page.webView.evaluateJavaScript("window.scrollTo(0, \(y)); true")
        }
        lastSavedY = y
    }

    private func maxScrollOffset(page: WebPage) -> Double {
        let scrollView = page.webView.scrollView
        return max(0, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
    }

    private func scrollMetrics(page: WebPage) -> (y: Double, ratio: Double, atBottom: Bool, overscrolled: Bool) {
        let scrollView = page.webView.scrollView
        let maxOffset = maxScrollOffset(page: page)
        let y = Double(scrollView.contentOffset.y)
        let ratio = maxOffset > 0 ? min(1, max(0, y / maxOffset)) : 0
        return (y, ratio, y >= Double(maxOffset) - 8, y > Double(maxOffset) + 50)
    }

    private func saveCurrentProgress(force: Bool) {
        guard !isUnregisteredPreview else { return }
        // Scroll saving also stops while an update check
        // reloads the open page, so the reload cannot
        // overwrite the reader's scroll position.
        guard let page, !page.autoCheckReloadInFlight,
              let item, !page.isLoading, !page.loadFailed,
              let url = page.webView.url,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              scannedURL == url,
              links.isEpisodePage,
              shownPageRecordsAllowed(
                  url: url, item: item)
        else { return }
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
            hasNext: isDetermined && links.next != nil ? true : nil,
            episode: currentEpisode
        )
    }

    private func updateAutoAdvance(page: WebPage, settings: NovelSettings) {
        // Waiting for the unsaved-move
        // confirmation: auto advance stops here
        // and does not count down or fetch.
        guard !isConfirmingUnsavedMove else {
            countdown = nil
            setRemainingSeconds(nil)
            return
        }
        guard isAutoRunning, isDetermined,
              isBrowsingContents
                ? canGoNext
                : links.isEpisodePage && links.next != nil
        else {
            countdown = nil
            setRemainingSeconds(nil)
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
                setRemainingSeconds(settings.autoSeconds)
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
        setRemainingSeconds(max(0, Int(ceil(countdown ?? 0))))
        if (countdown ?? 1) <= 0 {
            countdown = nil
            setRemainingSeconds(nil)
            goNext()
        }
    }
}

// MARK: - Novel bar

struct NovelBarView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var controller: NovelBrowserController
    /// Only the settings are observed here (font
    /// scale, auto mode / seconds): this work's
    /// episode numbers and saved pages follow
    /// through the controller, and another site's
    /// numbers changing during a full update must
    /// not redraw the bar under the reader.
    @ObservedObject private var settingsObservation =
        NovelStore.shared.settingsObservation
    private var store: NovelStore { .shared }
    private var settings: NovelSettings {
        settingsObservation.settings
    }
    // Base sizes for the text contents. The app's
    // text size (Dynamic Type) does not stack on
    // top here: 小説の文字サイズ alone decides
    // the size, multiplied in contentsFont below.
    // The row base matches the body text's 16, so
    // episode numbers and titles read at the same
    // size as the body.
    private let contentsTitleBaseSize = 17.0
    private let contentsChapterBaseSize = 15.0
    private let contentsRowBaseSize = 16.0
    private let contentsMarkBaseSize = 12.0

    /// 小説の文字サイズ for the text contents:
    /// 「変更しない」 keeps the app's own size.
    private var contentsFontScale: Double {
        settings.fontScale > 0
            ? settings.fontScale : 1
    }

    private func contentsFont(
        _ baseSize: Double,
        weight: Font.Weight = .regular
    ) -> Font {
        .system(
            size: baseSize * contentsFontScale,
            weight: weight)
    }
    @State private var showingSeconds = false
    @State private var showingEpisodeJump = false
    @State private var showingSavedContents = false
    /// The saved-episodes contents as they stood
    /// when the sheet was opened: rows, title and
    /// the episode being read. While the sheet is
    /// open, this work's own prefetch and text
    /// extraction keep saving episodes behind it,
    /// and rebuilding the list from those saves
    /// flickered the sheet and sent its scroll
    /// back to the top. The captured rows stand
    /// until the sheet is closed; opening it
    /// again captures the state afresh, saved
    /// marks included.
    @State private var openedSavedContentsEntries:
        [NovelStore.SavedContentsEntry]?
    @State private var openedSavedContentsTitle:
        String?
    @State private var openedSavedContentsCurrentEpisode:
        Int?
    /// The contents row waiting on the move
    /// confirmation, with its wording and
    /// whether confirming it also approves
    /// fetching an unsaved episode over mobile
    /// data (so the mobile-data confirmation
    /// is not asked a second time).
    @State private var pendingContentsEntry:
        NovelStore.SavedContentsEntry?
    @State private var pendingContentsMessage: String?
    @State private var pendingContentsMobileConfirmed =
        false
    /// Whether episode titles and chapter
    /// headings wrap in full in the text
    /// contents. Not remembered: every opening
    /// starts from the one-line display.
    @State private var contentsWrapsTitles = false
    /// The episode whose state bubble
    /// （抽出済み / 未抽出 / 未保存 / 抽出失敗）
    /// is showing beside its state icon.
    @State private var markBubbleEpisode: Int?
    @State private var markBubbleTask: Task<Void, Never>?
    @State private var contentsError: String?
    @State private var episodeText = ""
    @State private var episodeSliderValue = 1.0
    @State private var jumpError: String?
    @State private var isJumping = false

    private var autoOn: Bool { controller.isAutoRunning }

    var body: some View {
        HStack(spacing: 4) {
            barButton(title: "前へ", systemImage: "chevron.left", enabled: controller.canGoPrevious) {
                controller.goPrevious()
            }
            if controller.isBrowsingContents {
                barButton(title: "本文", systemImage: "book", enabled: !controller.isReadingURLUndetermined) {
                    controller.goBackFromTop()
                }
            } else {
                // 目次 follows the display: page display
                // opens the site's contents page as
                // before, text display opens the
                // saved-episodes contents. There is no
                // direct choice between the two.
                barButton(
                    title: "目次",
                    systemImage: "list.bullet",
                    enabled: controller.isTextDisplay
                        || controller.canGoContents
                ) {
                    if controller.isTextDisplay {
                        contentsError = nil
                        contentsWrapsTitles = false
                        markBubbleEpisode = nil
                        openedSavedContentsEntries =
                            controller.savedContentsEntries
                        openedSavedContentsTitle =
                            controller.savedContentsTitle
                        openedSavedContentsCurrentEpisode =
                            controller.currentEpisode
                        showingSavedContents = true
                    } else {
                        controller.goTop()
                    }
                }
            }
            barButton(
                title: autoOn ? "自動オン" : "自動オフ",
                systemImage: autoOn ? "stop.circle.fill" : "play.circle",
                enabled: true
            ) {
                controller.toggleAuto()
            }
            .contextMenu {
                Button {
                    store.updateSettings { $0.autoMode = "page" }
                } label: {
                    Label("自動ページ送り", systemImage: settings.autoMode != "time" ? "checkmark" : "doc.text")
                }
                Button {
                    store.updateSettings { $0.autoMode = "time" }
                } label: {
                    Label("時間送り", systemImage: settings.autoMode == "time" ? "checkmark" : "clock")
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
            barButton(title: "次へ", systemImage: "chevron.right", enabled: controller.canGoNext) {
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
        .sheet(isPresented: $showingSavedContents) {
            savedContentsSheet
        }
        .alert(
            "アクセスしますか？",
            isPresented: Binding(
                get: {
                    controller.isConfirmingUnsavedMove
                },
                set: {
                    if !$0 {
                        controller.cancelUnsavedMove()
                    }
                })
        ) {
            Button("やめる", role: .cancel) {
                controller.cancelUnsavedMove()
            }
            Button("アクセスする") {
                controller.confirmUnsavedMove()
            }
        } message: {
            Text(controller.pendingUnsavedMoveMessage
                ?? "モバイル通信で未保存の話を取得しますか？")
        }
    }

    private var remainingText: String {
        if !autoOn { return "\(settings.autoSeconds)秒" }
        if let remaining = controller.remainingSeconds { return "\(remaining)秒" }
        return "\(settings.autoSeconds)秒"
    }

    private var episodeText2: String {
        if let text = controller.episodeProgressText {
            return text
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
                        get: { settings.autoSeconds },
                        set: { controller.setAutoSeconds($0) }
                    ), format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                    Text("秒")
                    Stepper("", value: Binding(
                        get: { settings.autoSeconds },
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
                            guard let total = controller.totalEpisodes,
                                  let number = Int(newValue.trimmingCharacters(in: .whitespaces)) else { return }
                            episodeSliderValue = Double(min(max(number, 1), max(total, 1)))
                        }
                    Text("話")
                }
                if let total = controller.totalEpisodes {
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
                    Text("総数\(total)話").font(.caption).foregroundStyle(.secondary)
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
        .presentationDetents([.height(340)])
    }

    /// Saved-episodes contents (text display's 目次):
    /// every episode from the first to the known
    /// total, unsaved ones as frames, opened at the
    /// episode being read.
    private var savedContentsSheet: some View {
        // The rows captured when the sheet opened,
        // not the live ones: this work's own
        // prefetch saving behind the open sheet
        // must not rebuild the list under the
        // reader's scroll. The live rows are only
        // the fallback for a sheet shown without
        // the capture above.
        let entries: [NovelStore.SavedContentsEntry] =
            openedSavedContentsEntries
            ?? controller.savedContentsEntries
        let contentsTitle =
            openedSavedContentsEntries != nil
            ? openedSavedContentsTitle
            : controller.savedContentsTitle
        let currentEpisode =
            openedSavedContentsEntries != nil
            ? openedSavedContentsCurrentEpisode
            : controller.currentEpisode
        return NavigationStack {
            Group {
                if entries.isEmpty {
                    ContentUnavailableView(
                        "保存済みの話がありません",
                        systemImage: "list.bullet")
                } else {
                    ScrollViewReader { proxy in
                        List {
                            // The work's title heads
                            // the list itself and
                            // scrolls away with it;
                            // only the sheet's 「目次」
                            // title above stays fixed.
                            if let title =
                                contentsTitle {
                                Text(title)
                                    .font(contentsFont(
                                        contentsTitleBaseSize,
                                        weight: .semibold))
                                    .accessibilityLabel(
                                        "小説タイトル \(title)")
                            }
                            ForEach(entries) { entry in
                                if let heading =
                                    entry.chapterHeading {
                                    // Chapter heading:
                                    // no link, shown
                                    // once where it
                                    // first appears.
                                    Text(heading)
                                        .font(contentsFont(
                                            contentsChapterBaseSize,
                                            weight: .semibold))
                                        .lineLimit(
                                            contentsWrapsTitles
                                                ? nil : 1)
                                        .foregroundStyle(
                                            .secondary)
                                        .accessibilityLabel(
                                            "章 \(heading)")
                                }
                                savedContentsRow(entry)
                                    .id(entry.episode)
                            }
                        }
                        .onAppear {
                            if let current =
                                currentEpisode,
                               entries.contains(where: {
                                   $0.episode == current
                               }) {
                                DispatchQueue.main.async {
                                    proxy.scrollTo(
                                        current,
                                        anchor: .center)
                                }
                            }
                        }
                        .toolbar {
                            ToolbarItem(
                                placement: .topBarTrailing
                            ) {
                                Button {
                                    contentsWrapsTitles
                                        .toggle()
                                    // Keep the episode
                                    // being read on
                                    // screen across
                                    // the row heights
                                    // changing.
                                    if let current =
                                        currentEpisode {
                                        DispatchQueue.main
                                            .async {
                                                proxy.scrollTo(
                                                    current,
                                                    anchor:
                                                        .center)
                                            }
                                    }
                                } label: {
                                    Image(
                                        systemName:
                                            contentsWrapsTitles
                                            ? "text.justify"
                                            : "text.alignleft")
                                        .foregroundStyle(
                                            contentsWrapsTitles
                                                ? Color.accentColor
                                                : Color.secondary)
                                }
                                .accessibilityLabel(
                                    "話タイトルと章見出しの折り返し")
                                .accessibilityValue(
                                    contentsWrapsTitles
                                        ? "折り返して全部表示"
                                        : "1行で表示")
                            }
                        }
                    }
                }
            }
            .navigationTitle("目次")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(
                    placement: .cancellationAction
                ) {
                    Button("閉じる") {
                        showingSavedContents = false
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let contentsError {
                    Text(contentsError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(.bar)
                }
            }
            .alert(
                "移動しますか？",
                isPresented: Binding(
                    get: { pendingContentsEntry != nil },
                    set: {
                        if !$0 {
                            cancelPendingContentsEntry()
                        }
                    })
            ) {
                Button("やめる", role: .cancel) {
                    cancelPendingContentsEntry()
                }
                Button("移動する") {
                    if let entry =
                        pendingContentsEntry {
                        let mobileConfirmed =
                            pendingContentsMobileConfirmed
                        pendingContentsEntry = nil
                        pendingContentsMessage = nil
                        pendingContentsMobileConfirmed =
                            false
                        openContentsEntry(
                            entry,
                            mobileFetchConfirmed:
                                mobileConfirmed)
                    }
                }
            } message: {
                Text(pendingContentsMessage ?? "")
            }
        }
    }

    private func savedContentsRow(
        _ entry: NovelStore.SavedContentsEntry
    ) -> some View {
        let isCurrent = entry.episode
            == (openedSavedContentsEntries != nil
                ? openedSavedContentsCurrentEpisode
                : controller.currentEpisode)
        let mark: String = !entry.isSaved
            ? "未保存"
            : entry.hasNovelText ? "抽出済み"
            : entry.extractionFailed ? "抽出失敗"
            : "未抽出"
        // The state by shape, not colour alone:
        // a page with lines of text, a blank
        // page, a cloud with a down arrow.
        let markIcon: String = !entry.isSaved
            ? "icloud.and.arrow.down"
            : entry.hasNovelText ? "doc.text"
            : entry.extractionFailed
                ? "exclamationmark.circle"
            : "doc"
        var rowLabel = "\(entry.episode)話"
        if let title = entry.title {
            rowLabel += " \(title)"
        }
        rowLabel += " \(mark)"
        if isCurrent {
            rowLabel += " 今読んでいる話"
        }
        if entry.url == nil, !isCurrent {
            rowLabel +=
                " 移動先が分からないため開けません"
        }
        return HStack(spacing: 8) {
            Button {
                tapContentsEntry(
                    entry, isCurrent: isCurrent)
            } label: {
                HStack(spacing: 8) {
                    // The episode being read is
                    // underlined on its episode
                    // number alone; no checkmark
                    // and no bold.
                    Text("\(entry.episode)話")
                        .font(contentsFont(
                            contentsRowBaseSize))
                        .underline(isCurrent)
                        .monospacedDigit()
                        .fixedSize(
                            horizontal: true,
                            vertical: false)
                    if let title = entry.title {
                        Text(title)
                            .font(contentsFont(
                                contentsRowBaseSize))
                            .lineLimit(
                                contentsWrapsTitles
                                    ? nil : 1)
                            .frame(
                                maxWidth: .infinity,
                                alignment: .leading)
                    } else {
                        Spacer(minLength: 0)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(entry.url == nil && !isCurrent)
            .opacity(
                entry.url == nil && !isCurrent
                    ? 0.45 : 1)
            .accessibilityLabel(rowLabel)
            // The state icon alone: tapping it
            // neither moves nor asks, it shows
            // the state word in a small bubble
            // for two seconds, overlaid so the
            // row and the title keep their size.
            Button {
                showMarkBubble(for: entry.episode)
            } label: {
                Image(systemName: markIcon)
                    .font(contentsFont(
                        contentsMarkBaseSize + 3))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                "\(mark)。タップで状態を表示")
            .overlay(alignment: .topTrailing) {
                if markBubbleEpisode == entry.episode {
                    Text(mark)
                        .font(contentsFont(
                            contentsMarkBaseSize))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            .regularMaterial,
                            in: Capsule())
                        .shadow(radius: 3)
                        .offset(x: 4, y: -30)
                        .accessibilityHidden(true)
                }
            }
            .zIndex(
                markBubbleEpisode == entry.episode
                    ? 1 : 0)
        }
    }

    /// A contents row was tapped. The episode
    /// being read only closes the contents,
    /// back to the place being read. Any other
    /// episode asks first, saved or not; for an
    /// unsaved episode the same one
    /// confirmation also covers fetching it,
    /// and over mobile data under a fetch
    /// condition that confirms first, it says
    /// so instead of asking twice. Cancelling
    /// neither fetches nor moves (and does not
    /// queue the page as saved-pending).
    private func tapContentsEntry(
        _ entry: NovelStore.SavedContentsEntry,
        isCurrent: Bool
    ) {
        if isCurrent {
            showingSavedContents = false
            return
        }
        guard let entryURL = entry.url else {
            return
        }
        let titlePart = entry.title.map {
            "『\($0)』"
        } ?? ""
        let mobileConfirmed = !entry.isSaved
            && controller
                .unsavedMoveConfirmationMessage(
                    to: entryURL) != nil
        pendingContentsMessage = entry.isSaved
            ? "\(entry.episode)話\(titlePart)へ移動しますか？"
            : mobileConfirmed
                ? "\(entry.episode)話\(titlePart)は未保存です。モバイル通信で取得して移動しますか？"
                : "\(entry.episode)話\(titlePart)は未保存です。取得して移動しますか？"
        pendingContentsMobileConfirmed =
            mobileConfirmed
        pendingContentsEntry = entry
    }

    private func showMarkBubble(for episode: Int) {
        markBubbleTask?.cancel()
        markBubbleEpisode = episode
        markBubbleTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled,
               markBubbleEpisode == episode {
                markBubbleEpisode = nil
            }
        }
    }

    private func cancelPendingContentsEntry() {
        pendingContentsEntry = nil
        pendingContentsMessage = nil
        pendingContentsMobileConfirmed = false
    }

    private func openContentsEntry(
        _ entry: NovelStore.SavedContentsEntry,
        mobileFetchConfirmed: Bool = false
    ) {
        if controller.openSavedContentsEntry(
            entry,
            mobileFetchConfirmed:
                mobileFetchConfirmed) {
            contentsError = nil
            showingSavedContents = false
        } else {
            contentsError = entry.isSaved
                ? "その話へ移動できませんでした。"
                : "その話は保存されていないため、今は移動できません。"
        }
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

/// Fetch priority at a domain slot. Manual
/// display (the page being read) goes first,
/// then the novel screen's user-operated
/// update, then ordinary update confirmation,
/// then prefetch. Communication already in
/// progress is never cancelled for any of
/// them; priority only orders the wait.
enum NovelFetchPriority {
    case manual, priorityUpdate, update, prefetch
}

/// Per-host fetch slots shared through the App Group, so the
/// foreground screen, a background Shortcut action and prefetch
/// together never exceed the domain's simultaneous-access limit.
/// Leases expire, so a process that stops mid-fetch cannot hold a
/// slot forever. The wait time runs from the last finished fetch
/// on the host to the next start.
enum NovelDomainGate {
    private struct HostState: Codable, Equatable {
        var leases: [String: Double] = [:] // token -> expiry
        var lastFinishedAt: Double = 0
        var manualWaiting: [String: Double] = [:] // token -> expiry
        // Optional so state written before this
        // field existed still decodes.
        var priorityWaiting: [String: Double]? = nil
    }
    private static let key = "novelDomainGate.v1"
    private static let lock = NSLock()
    /// How long a manual-waiting marker stands
    /// without renewal. The marker is renewed
    /// only once half of this has run out (see
    /// `acquire`), so a manual wait writes the
    /// gate state about once per half marker
    /// life instead of on every poll, while the
    /// marker itself never expires under a
    /// waiter that is still polling.
    private static let manualMarkerSeconds = 60.0

    private static var defaults: UserDefaults {
        PhoneWidgetAppGroup.defaults ?? .standard
    }

    private static func loadLocked() -> [String: HostState] {
        StoredJSON.load(
            [String: HostState].self, key: key,
            defaults: defaults) ?? [:]
    }

    private static func saveLocked(_ states: [String: HostState]) {
        NovelPerformanceCounters.recordDomainGateWrite()
        StoredJSON.save(states, key: key, defaults: defaults)
    }

    /// Writes one host's state back only when it
    /// actually changed from what was read: a
    /// waiter polling for a slot re-reads every
    /// host's state each poll (another process
    /// may hold a lease), but while nothing
    /// changed — no lease taken or expired, no
    /// manual marker renewed — writing the whole
    /// state back every poll is pure cost, and
    /// it also rewrites other hosts' entries
    /// exactly as read.
    private static func saveIfChangedLocked(
        _ states: [String: HostState], host: String,
        state: HostState, stored: HostState?
    ) {
        if let stored {
            guard state != stored else { return }
        } else {
            guard state != HostState() else { return }
        }
        var next = states
        next[host] = state
        saveLocked(next)
    }

    private static func pruned(_ state: HostState, now: Date) -> HostState {
        var next = state
        let t = now.timeIntervalSince1970
        next.leases = next.leases.filter { $0.value > t }
        next.manualWaiting = next.manualWaiting.filter { $0.value > t }
        next.priorityWaiting = (next.priorityWaiting ?? [:])
            .filter { $0.value > t }
        return next
    }

    /// Waits for a slot on the host. Manual opens register as
    /// waiting first, and prefetch yields to them. Returns the
    /// lease token to pass to release, or nil when cancelled
    /// or when the whole update's deadline passes while
    /// waiting: waiting for a slot is part of the update, so
    /// it must not carry a background run past its deadline.
    static func acquire(host: String, settings: NovelDomainSettings,
                        priority: NovelFetchPriority,
                        mode: UpdateMode = .screen,
                        deadline: Date? = nil,
                        siteID: UUID? = nil,
                        accessKind:
                            NovelPerformanceCounters
                            .SiteAccessKind? = nil)
        async -> String? {
        // Diagnostic only: how long this wait
        // took and what access followed it. The
        // kind defaults from the priority; a
        // caller whose fetch is not what its
        // priority says (contents, pending,
        // re-fetch) names its own.
        let waitStartedAt = Date()
        let kind = accessKind ?? {
            switch priority {
            case .manual: return .manual
            case .priorityUpdate, .update: return .update
            case .prefetch: return .prefetch
            }
        }()
        func recordWait(acquired: Bool) {
            NovelPerformanceCounters
                .recordDomainGateAcquire(
                    waitSeconds: Date()
                        .timeIntervalSince(
                            waitStartedAt),
                    acquired: acquired,
                    siteID: siteID, kind: kind)
        }
        let leaseSeconds = TimeInterval(
            TimeoutSettingsStore.parameters(for: mode).domainLeaseSeconds)
        let host = host.lowercased()
        let token = UUID().uuidString
        if priority == .manual
            || priority == .priorityUpdate {
            lock.lock()
            var states = loadLocked()
            var state = pruned(states[host] ?? HostState(), now: Date())
            let expiry = Date().timeIntervalSince1970
                + manualMarkerSeconds
            if priority == .manual {
                state.manualWaiting[token] = expiry
            } else {
                state.priorityWaiting = state.priorityWaiting ?? [:]
                state.priorityWaiting?[token] = expiry
            }
            states[host] = state
            saveLocked(states)
            lock.unlock()
        }
        defer {
            if priority == .manual
                || priority == .priorityUpdate {
                lock.lock()
                var states = loadLocked()
                var changed = false
                if states[host]?.manualWaiting
                    .removeValue(forKey: token) != nil {
                    changed = true
                }
                if states[host]?.priorityWaiting?
                    .removeValue(forKey: token) != nil {
                    changed = true
                }
                if changed {
                    saveLocked(states)
                }
                lock.unlock()
            }
        }
        while !Task.isCancelled {
            if let deadline, Date() >= deadline {
                recordWait(acquired: false)
                return nil
            }
            NovelPerformanceCounters.recordDomainGatePoll()
            let now = Date()
            lock.lock()
            var states = loadLocked()
            let stored = states[host]
            var state = pruned(stored ?? HostState(), now: now)
            let waitUntil = state.lastFinishedAt + Double(settings.waitSeconds)
            // Manual display goes before the
            // priority update, update confirmation,
            // prefetch and pending-save fetch for
            // the next slot; the priority update
            // goes before ordinary update
            // confirmation and prefetch.
            // Communication already in progress is
            // never stopped.
            let manualAhead = priority != .manual && !state.manualWaiting.isEmpty
            let priorityAhead =
                (priority == .update
                    || priority == .prefetch)
                && !(state.priorityWaiting ?? [:]).isEmpty
            if state.leases.count < settings.maxConcurrent,
               now.timeIntervalSince1970 >= waitUntil,
               !manualAhead, !priorityAhead {
                state.leases[token] = now.timeIntervalSince1970 + leaseSeconds
                // The manual marker ends with the
                // wait, in this same write: the
                // defer below then finds no marker
                // to remove and writes nothing, so
                // taking a slot is one gate write,
                // not two. Other manual waiters'
                // markers stand.
                state.manualWaiting[token] = nil
                state.priorityWaiting?[token] = nil
                states[host] = state
                saveLocked(states)
                lock.unlock()
                recordWait(acquired: true)
                return token
            }
            if priority == .manual
                || priority == .priorityUpdate {
                // Renew while waiting, so a long
                // communication ahead cannot expire
                // the manual priority marker — but
                // only once half its life has run
                // out. Renewing to a fresh expiry on
                // every poll was a write of the
                // whole gate state every poll for a
                // marker that still stood; leaving a
                // standing marker as read is not a
                // change, and `saveIfChangedLocked`
                // then writes nothing. The poll
                // itself continues, so the half-life
                // renewal still lands long before
                // expiry.
                let expiry = priority == .manual
                    ? (state.manualWaiting[token] ?? 0)
                    : (state.priorityWaiting?[token] ?? 0)
                if expiry - now.timeIntervalSince1970
                    <= manualMarkerSeconds / 2 {
                    let renewed =
                        now.timeIntervalSince1970
                        + manualMarkerSeconds
                    if priority == .manual {
                        state.manualWaiting[token] = renewed
                    } else {
                        state.priorityWaiting =
                            state.priorityWaiting ?? [:]
                        state.priorityWaiting?[token] =
                            renewed
                    }
                }
            }
            saveIfChangedLocked(
                states, host: host, state: state,
                stored: stored)
            lock.unlock()
            try? await Task.sleep(for: .milliseconds(200))
        }
        recordWait(acquired: false)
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
        let states = loadLocked()
        let stored = states[host]
        var state = pruned(stored ?? HostState(), now: Date())
        if state.leases.removeValue(forKey: token) != nil {
            state.lastFinishedAt = Date().timeIntervalSince1970
        }
        saveIfChangedLocked(
            states, host: host, state: state,
            stored: stored)
    }
}

/// Gives the main actor back during a walk
/// that follows saved pages without fetching:
/// such a walk has no fetch wait to rest in,
/// so without this it can hold the screen
/// through hundreds of steps (and the numbers
/// recount each fetched episode settles at
/// its batch end) while taps and the
/// "更新中です" dismissal wait behind it.
/// Yields every 50 steps, or once 8
/// milliseconds have passed since the last
/// yield, whichever comes first. One gate
/// per walk; it decides nothing about the
/// walk itself.
struct MainActorYieldGate {
    private var steps = 0
    private var lastYield = Date()

    mutating func yieldIfNeeded() async {
        steps += 1
        let now = Date()
        guard steps >= 50
            || now.timeIntervalSince(lastYield)
                >= 0.008
        else { return }
        steps = 0
        await Task.yield()
        lastYield = Date()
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
    /// The site whose prefetch progress actually
    /// changed, so a list row can follow its own
    /// site's spinner / done-total alone instead
    /// of observing the whole coordinator and
    /// redrawing for every other site's page.
    let progressChangedSubject =
        PassthroughSubject<UUID, Never>()

    private func setProgress(
        _ value: NovelPrefetchProgress?,
        for itemID: UUID
    ) {
        guard progress[itemID] != value else { return }
        progress[itemID] = value
        progressChangedSubject.send(itemID)
    }
    private var cancelledIDs: Set<UUID> = []
    /// Running prefetch units by site, counted:
    /// an earlier unit finishing must not clear
    /// a later unit's running mark.
    private var runningCounts: [UUID: Int] = [:]
    /// Manual display loads pausing prefetch,
    /// held by token so one load ending cannot
    /// lift another's pause and a missed ending
    /// can be cleared by site when its page
    /// closes.
    private var manualPauseSiteByToken:
        [UUID: UUID] = [:]
    /// Novel-screen user-operated updates now
    /// running at highest priority. Other sites'
    /// prefetch waits between episodes while one
    /// stands; its own prefetch does not wait.
    private var priorityUpdateIDs: Set<UUID> = []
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
    /// A newly pressed / started update clears a
    /// stop mark left by the previous unit, so
    /// stopping once cannot make every later
    /// walk or prefetch end immediately.
    func clearCancellation(_ id: UUID) {
        cancelledIDs.remove(id)
    }
    func isPrefetching(itemID: UUID) -> Bool {
        (runningCounts[itemID] ?? 0) > 0
    }
    func cancelAll() {
        cancelledIDs.formUnion(runningCounts.keys)
    }
    @discardableResult
    func beginManualOpen(siteID: UUID) -> UUID {
        let token = UUID()
        manualPauseSiteByToken[token] = siteID
        return token
    }
    func endManualOpen(token: UUID?) {
        guard let token else { return }
        manualPauseSiteByToken[token] = nil
    }
    func endManualOpen(siteID: UUID) {
        manualPauseSiteByToken =
            manualPauseSiteByToken.filter {
                $0.value != siteID
            }
    }
    func beginPriorityUpdate(_ id: UUID) {
        priorityUpdateIDs.insert(id)
    }
    func endPriorityUpdate(_ id: UUID) {
        priorityUpdateIDs.remove(id)
    }
    func isPriorityUpdate(_ id: UUID) -> Bool {
        priorityUpdateIDs.contains(id)
    }
    /// Whether this site's prefetch must wait
    /// between episodes: a manual display load
    /// is waiting / loading, or another site's
    /// priority update is running. Communication
    /// already in progress is never cut; the
    /// wait is only between episodes.
    private func shouldPausePrefetch(
        for itemID: UUID
    ) -> Bool {
        if !manualPauseSiteByToken.isEmpty {
            return true
        }
        return priorityUpdateIDs.contains {
            $0 != itemID
        }
    }

    /// One prefetch run's held state, from
    /// `beginRun` to `finishRun`: the works, the
    /// settings they run under, and the progress
    /// session. A bulk update holds one session
    /// for the whole update and prefetches each
    /// site inside it as that site's own
    /// check-then-prefetch unit comes up, so the
    /// run's diagnostics, progress reporting,
    /// cancellation marks and saved-page clear
    /// generation span the update exactly as
    /// they spanned the old prefetch-only phase.
    final class RunSession {
        /// Works registered so far. A deferred
        /// run (the batch) registers each work
        /// only when its own unit starts, so
        /// preparation never scales with every
        /// target; a screen run registers all of
        /// them when it opens, as before.
        fileprivate var novels: [LinkItem]
        fileprivate let mode: UpdateMode
        fileprivate let context: NovelPrefetchContext
        fileprivate let deadline: Date
        fileprivate let saveToken:
            PageArchiveStore.SaveToken
        fileprivate let diagnostic:
            BackgroundDiagnosticRun?
        fileprivate var ownSessionID: UUID?
        fileprivate let deferredRegistration: Bool
        /// Novel works the run was opened over,
        /// registered or not yet.
        fileprivate let plannedTargetCount: Int
        fileprivate var plannedTotal = 0
        fileprivate var standaloneDone: [UUID: Int] = [:]
        /// Newly saved pages per site in this
        /// run, noted by the caller from the
        /// site's shared budget when its
        /// check-then-prefetch unit ends. The
        /// budget is the one count for the walk
        /// and the prefetch together, so noting
        /// its done here covers a walk whose
        /// prefetch never ran (deadline, priority
        /// wait) and an undetermined novel the
        /// fetch condition kept out of prefetch,
        /// without counting any page twice: one
        /// entry per site, the largest done seen.
        fileprivate var recordedDone: [UUID: Int] = [:]
        /// Newly saved pages in the whole run,
        /// settled by `finishRun`.
        var newSavedPageCount = 0
        fileprivate var reporter:
            ((UUID, Int, Int) -> Void)?
        /// Novel works registered in this run.
        var targetCount: Int { novels.count }
        /// Whether this site's prefetch belongs
        /// to this run (registered when the run
        /// opened, or when its unit started in a
        /// deferred run).
        func contains(_ itemID: UUID) -> Bool {
            novels.contains { $0.id == itemID }
        }
        fileprivate init(
            novels: [LinkItem], mode: UpdateMode,
            context: NovelPrefetchContext,
            deadline: Date,
            saveToken: PageArchiveStore.SaveToken,
            diagnostic: BackgroundDiagnosticRun?,
            deferredRegistration: Bool,
            plannedTargetCount: Int
        ) {
            self.novels = novels
            self.mode = mode
            self.context = context
            self.deadline = deadline
            self.saveToken = saveToken
            self.diagnostic = diagnostic
            self.deferredRegistration =
                deferredRegistration
            self.plannedTargetCount =
                plannedTargetCount
        }
    }

    /// Opens a prefetch run over `items` (the
    /// novel works among them): captures the
    /// saved-page clear generation, registers
    /// progress reporting, records the run's
    /// start and clears stale cancellation
    /// marks. Nil when there is no novel work,
    /// with the 対象0 diagnostic recorded here
    /// as the one-run entrance always did.
    func beginRun(
        items: [LinkItem], mode: UpdateMode = .screen,
        context: NovelPrefetchContext,
        deadline: Date? = nil,
        diagnostic: BackgroundDiagnosticRun? = nil,
        onProgress: ((UUID, Int, Int) -> Void)? = nil,
        deferredRegistration: Bool = false
    ) -> RunSession? {
        // The clear generation of the whole run,
        // captured as it begins: clearing saved
        // pages while it runs must not let a later
        // work of the same run fetch its pages back.
        let saveToken = PageArchiveStore.saveToken()
        let parameters = TimeoutSettingsStore.parameters(for: mode)
        let deadline = deadline ?? Date().addingTimeInterval(
            TimeInterval(parameters.overallSeconds))
        let novels = items.filter { NovelStore.shared.isNovel($0) }
        guard !novels.isEmpty else {
            diagnostic?.stage(
                "先取り", result: "対象0", counts: "対象=0")
            return nil
        }
        // Planned episodes: the settings' prefetch count
        // per work. Fewer may actually be fetched (no
        // next episode, failure, already saved); the
        // caller completing its session covers that.
        // Without a caller session (Wi-Fi / background
        // prefetch), this run owns a progress session.
        let session = RunSession(
            novels: [],
            mode: mode, context: context,
            deadline: deadline, saveToken: saveToken,
            diagnostic: diagnostic,
            deferredRegistration: deferredRegistration,
            plannedTargetCount: novels.count)
        if onProgress == nil {
            session.ownSessionID =
                UpdateProgressCenter.shared.begin(total: 0)
        }
        session.reporter = onProgress
            ?? { [weak session] itemID, done, _ in
                guard let session else { return }
                session.standaloneDone[itemID] = done
                if let ownSessionID =
                    session.ownSessionID {
                    UpdateProgressCenter.shared.update(
                        ownSessionID,
                        completed: session
                            .standaloneDone.values
                            .reduce(0, +),
                        total: session.plannedTotal)
                }
            }
        PageDiagnostic.record(
            "一括開始 種別=先取り 機会=\(mode == .batch ? "裏処理" : "画面")"
                + " 対象=\(novels.count)")
        diagnostic?.stage(
            "先取り", result: "開始",
            counts: "対象=\(novels.count)")
        if !deferredRegistration {
            for item in novels {
                register(item, in: session)
            }
        }
        return session
    }

    /// Registers one work in a run: progress
    /// reporting, the planned episode total, and
    /// clearing stale cancellation / body-failure
    /// marks. A screen run registers every work
    /// when it opens; a deferred run registers a
    /// work only when its unit starts, so the
    /// preparation is only for work actually
    /// started. Cancellation marks from an
    /// earlier run do not carry in; a mark set
    /// during this run stays until it ends.
    @discardableResult
    func register(
        _ item: LinkItem, in session: RunSession
    ) -> Bool {
        guard !session.contains(item.id),
              NovelStore.shared.isNovel(item)
        else { return session.contains(item.id) }
        session.novels.append(item)
        let planned = max(
            0, NovelStore.shared
                .domainSettings(for: item)
                .prefetchCount(for: session.context))
        session.plannedTotal += planned
        progressReporters[item.id] = session.reporter
        finishedProgressDone[item.id] = 0
        plannedProgressTotal[item.id] = planned
        bodyFailureIDs.remove(item.id)
        cancelledIDs.remove(item.id)
        if let ownSessionID = session.ownSessionID {
            UpdateProgressCenter.shared.update(
                ownSessionID,
                completed: session.standaloneDone
                    .values.reduce(0, +),
                total: session.plannedTotal)
        }
        return true
    }

    /// Prefetches one site inside a run opened
    /// by `beginRun`, under the run's mode,
    /// context, deadline and clear generation.
    /// The caller decides the order sites come
    /// in: a bulk update calls this right after
    /// the same site's update check, one site
    /// at a time per host.
    func prefetch(
        _ item: LinkItem, in session: RunSession,
        budget: NovelEpisodeFetchBudget? = nil
    ) async {
        // A deferred run prepares this work
        // only now, when its unit starts.
        if session.deferredRegistration {
            register(item, in: session)
        }
        await prefetchOne(
            item, mode: session.mode,
            context: session.context,
            deadline: session.deadline,
            budget: budget,
            saveToken: session.saveToken)
    }

    /// Closes a run opened by `beginRun`:
    /// progress reporting ends, the run's end
    /// is recorded, and the sites that failed
    /// to keep a fetched page as the saved body
    /// are returned (see `bodyFailureIDs`).
    /// Notes one site's newly saved pages in
    /// this run from its shared budget (see
    /// `RunSession.recordedDone`).
    func noteNewSavedPages(
        _ session: RunSession, itemID: UUID, done: Int
    ) {
        session.recordedDone[itemID] = max(
            session.recordedDone[itemID] ?? 0, done)
    }

    @discardableResult
    func finishRun(_ session: RunSession) -> Set<UUID> {
        let novels = session.novels
        // Newly saved pages: the largest done
        // seen per site across the caller's
        // budget note, the finished progress and
        // the standalone progress, summed over
        // distinct sites. The walk and the
        // prefetch share one budget, so its done
        // already counts both together and a
        // site appearing twice still counts once.
        var doneBySite = session.recordedDone
        for item in novels {
            doneBySite[item.id] = max(
                doneBySite[item.id] ?? 0,
                finishedProgressDone[item.id] ?? 0,
                progress[item.id]?.done ?? 0,
                session.standaloneDone[item.id] ?? 0)
        }
        session.newSavedPageCount =
            doneBySite.values.reduce(0, +)
        for item in novels {
            progressReporters[item.id] = nil
            finishedProgressDone[item.id] = nil
            plannedProgressTotal[item.id] = nil
        }
        if let ownSessionID = session.ownSessionID {
            UpdateProgressCenter.shared.finish(ownSessionID)
        }
        let failures = bodyFailureIDs.intersection(novels.map(\.id))
        PageDiagnostic.record(
            "一括終了 種別=先取り 機会=\(session.mode == .batch ? "裏処理" : "画面")"
                + " 対象=\(session.plannedTargetCount)"
                + " 開始対象=\(novels.count) 失敗=\(failures.count)"
                + " 新規保存ページ=\(session.newSavedPageCount)"
                + " "
                + SiteUpdateActivityCenter.shared
                    .diagnosticResidualText)
        let timedOut = Date() >= session.deadline
        session.diagnostic?.stage(
            "先取り",
            result: timedOut
                ? "時間切れ"
                : (failures.isEmpty ? "成功" : "失敗"),
            reason: timedOut
                ? "全体期限超過"
                : (failures.isEmpty ? nil : "取得失敗"),
            counts: "対象=\(session.plannedTargetCount)"
                + " 開始対象=\(novels.count) 失敗=\(failures.count)"
                + " 新規保存ページ=\(session.newSavedPageCount)")
        return failures
    }

    /// One whole prefetch run in one call, for
    /// entrances with no check to interleave
    /// (an individual update): same-host works
    /// in the order given, hosts in parallel up
    /// to the configured 並列数, the domain
    /// gate still capping each host. Returns
    /// the sites that failed to keep a fetched
    /// page as the saved body.
    @discardableResult
    func run(
        items: [LinkItem], mode: UpdateMode = .screen,
        context: NovelPrefetchContext,
        deadline: Date? = nil,
        diagnostic: BackgroundDiagnosticRun? = nil,
        budget: NovelEpisodeFetchBudget? = nil,
        onItemFinished: ((UUID) -> Void)? = nil,
        onProgress: ((UUID, Int, Int) -> Void)? = nil
    ) async -> Set<UUID> {
        guard let session = beginRun(
            items: items, mode: mode,
            context: context, deadline: deadline,
            diagnostic: diagnostic,
            onProgress: onProgress)
        else { return [] }
        let parameters = TimeoutSettingsStore.parameters(for: mode)
        var hosts: [String] = []
        var byHost: [String: [LinkItem]] = [:]
        for item in session.novels {
            let host = item.updateHostKey
            if byHost[host] == nil { hosts.append(host) }
            byHost[host, default: []].append(item)
        }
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
                            await self.prefetch(
                                item, in: session,
                                budget: budget)
                            // This site's prefetch is
                            // over however it ended
                            // (done, failed, no next
                            // episode, deadline,
                            // cancelled): tell the
                            // caller now so its
                            // spinner ends with this
                            // site, not with the run.
                            onItemFinished?(item.id)
                        }
                    }
                }
                if running > 0 {
                    await group.next()
                    running -= 1
                }
            }
        }
        return finishRun(session)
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

    private func prefetchOne(_ passedItem: LinkItem,
                             mode: UpdateMode,
                             context: NovelPrefetchContext,
                             deadline: Date,
                             budget passedBudget:
                                 NovelEpisodeFetchBudget?,
                             saveToken: PageArchiveStore
                                 .SaveToken) async {
        let store = NovelStore.shared
        // The caller may hold the registration as
        // it was before the update check resolved
        // a contents-only base page to its first
        // episode; prefetch from the current
        // registration, never the stale copy.
        var item = store.registration(for: passedItem.id)
            ?? passedItem
        // The shared budget of this site's
        // check-then-prefetch unit: episodes the
        // walk already fetched count here, and
        // only the remainder is prefetched. A
        // prefetch-only entrance gets a fresh
        // budget of the occasion's count, so the
        // counting itself is the one place either
        // way.
        let budget = passedBudget
            ?? NovelEpisodeFetchBudget(
                limit: store.domainSettings(for: item)
                    .prefetchCount(for: context))
        let count = budget.limit
        guard count > 0, item.url?.host != nil else { return }
        SiteUpdateActivityCenter.shared
            .noteActivity(
                siteID: item.id,
                activity: .prefetch)
        runningCounts[item.id, default: 0] += 1
        setProgress(
            NovelPrefetchProgress(
                done: budget.done, total: count),
            for: item.id)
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
            // Each episode settled its own numbers
            // at its batch end; finishing settles
            // only what restoring the reading
            // position asked for, before the caller
            // ends this site's spinner (and releases
            // its held sort place). The saved-page
            // change is named for this site only, and
            // the numbers refresh is the flush below,
            // not a second request through it.
            store.noteSavedPagesChanged(
                for: item, refreshNumbers: false)
            store.flushPendingEpisodeNumbers(for: item.id)
            if let remaining =
                runningCounts[item.id] {
                if remaining > 1 {
                    runningCounts[item.id] =
                        remaining - 1
                } else {
                    runningCounts[item.id] = nil
                }
            }
            finishedProgressDone[item.id] = max(
                finishedProgressDone[item.id] ?? 0,
                progress[item.id]?.done ?? 0)
            setProgress(nil, for: item.id)
            reportEpisodeProgress(item.id)
        }
        // The walk already used the whole count:
        // no contents resolution, basis refill or
        // prefetch fetch runs past the budget.
        guard !budget.isExhausted else { return }
        // A contents-only registration resolves its
        // first episode from the contents page
        // first (the update check usually did this
        // already; a prefetch-only entrance does it
        // here), so prefetch starts at the first
        // episode, never at the contents page.
        let resolution: NovelStore.ContentsOnlyResolution
        do {
            store.beginEpisodeNumbersBatch(itemID: item.id)
            defer {
                store.endEpisodeNumbersBatch(itemID: item.id)
            }
            resolution =
                await store.resolveContentsOnlyRegistration(
                    item, mode: mode, deadline: deadline,
                    priority: isPriorityUpdate(item.id)
                        ? .priorityUpdate : .prefetch,
                    saveToken: saveToken)
        }
        if resolution.fetchFailed
            || resolution.failureMessage != nil {
            bodyFailureIDs.insert(item.id)
            return
        }
        item = resolution.item
        let settings = store.domainSettings(for: item)
        guard let host = item.url?.host else { return }
        // On the "current page" basis, deciding an
        // undetermined reading URL (in the update
        // check) wins over prefetching: while it
        // is still undetermined there is no
        // current page to prefetch from, and the
        // placeholder base page must not stand in
        // for it. On the "saved pages" basis
        // prefetch runs as before, from the
        // furthest saved page.
        if settings.prefetchBasis != "loaded",
           store.readingURLUndetermined(for: item) {
            return
        }
        // Prefetch entry is limited to the base page,
        // the reading position, or the furthest saved
        // page connected to the base page.
        let baseURL = store.baseURL(for: item)
        let progressURL = store.progress(for: item)
            .flatMap { URL(string: $0.urlString) }
            .flatMap {
                store.isContentsURL($0, for: item) ? nil : $0
            }
        var fetchCursorURL: URL?
        var basisNeedsSaveCounting = false
        if settings.prefetchBasis == "loaded" {
            // Furthest connected saved page; with none
            // saved, the base page itself is saved first
            // (counting as one prefetched page, as the
            // first episode did before).
            let furthestSaved =
                store.furthestSavedEpisodeURL(for: item)
            fetchCursorURL = furthestSaved ?? baseURL
            basisNeedsSaveCounting = furthestSaved == nil
        } else {
            fetchCursorURL = progressURL ?? baseURL
        }
        // The episode the cursor stands on, when
        // the chain decides it, carried forward
        // one by one so each completed acquisition
        // can be named in order without recounting
        // the whole chain per episode.
        var fetchCursorEpisode = fetchCursorURL
            .flatMap {
                store.episodeNumber(
                    for: item, pageURL: $0)
            }
        // The judgement of the page the cursor
        // stands on, carried into the next step so
        // its next link is not judged again from
        // the saved copy.
        var carriedJudgement: NovelPageJudgement?
        // The one prefetch step that depends on a
        // queued update judgement: the basis page
        // was fetched by the update check but is
        // not saved until its judgement finishes.
        // Refilling it here would fetch the same
        // page again, so this work's prefetch
        // waits for that judgement (other works
        // proceed). When the basis page is already
        // saved, its recorded next link is enough
        // and prefetch does not wait.
        if let basis = fetchCursorURL,
           !PageArchiveStore.hasSavedPage(
               itemID: item.id, registeredURL: item.url,
               pageURL: basis) {
            while store.pendingUpdateJudgementJobID(
                itemID: item.id, pageURL: basis)
                != nil {
                if cancelledIDs.contains(item.id)
                    || Task.isCancelled
                    || Date() >= deadline {
                    return
                }
                try? await Task.sleep(
                    for: .milliseconds(200))
            }
            if cancelledIDs.contains(item.id)
                || Task.isCancelled
                || Date() >= deadline {
                return
            }
            // The judgement may have saved a newer
            // furthest page; follow it instead of
            // the stale basis.
            if settings.prefetchBasis == "loaded",
               let furthestSaved =
                   store.furthestSavedEpisodeURL(
                       for: item) {
                fetchCursorURL = furthestSaved
                fetchCursorEpisode = store
                    .episodeNumber(
                        for: item,
                        pageURL: furthestSaved)
                basisNeedsSaveCounting = false
            }
        }
        // Save the basis page itself first when it is not
        // saved (reading position cleared of saved pages,
        // or nothing saved yet on the "saved pages"
        // basis): without it the following pages would be
        // saved out of order. On the "current page" basis
        // this refill does not consume the prefetch count.
        if let basis = fetchCursorURL,
           Date() < deadline,
           PageProcessingTimeStore.canStart(
               host: host, deadline: deadline),
           !cancelledIDs.contains(item.id),
           !PageArchiveStore.hasSavedPage(
               itemID: item.id, registeredURL: item.url,
               pageURL: basis) {
            store.beginEpisodeNumbersBatch(itemID: item.id)
            defer {
                store.endEpisodeNumbersBatch(itemID: item.id)
            }
            guard let refilled = await fetchAndSave(
                basis, item: item, host: host,
                settings: settings, mode: mode,
                deadline: deadline,
                saveToken: saveToken).loaded
            else { return }
            let judgement = await NovelLinkDetector
                .judgementOffMain(
                    html: refilled.html,
                    currentURL: refilled.finalURL,
                    item: item, store: store)
            carriedJudgement = judgement
            store.recordEpisodeLinks(
                itemID: item.id, current: refilled.finalURL,
                previous: judgement.links.previous,
                next: judgement.links.next)
            fetchCursorURL = refilled.finalURL
            store.noteRememberedTotal(for: item)
            store.noteSavedPagesChanged(for: item)
            fetchCursorEpisode = store.episodeNumber(
                for: item, pageURL: refilled.finalURL)
                ?? fetchCursorEpisode
            if refilled.statusCode != 304,
               let episode = fetchCursorEpisode {
                SiteUpdateEpisodeProgressCenter.shared
                    .noteCompletedEpisode(
                        siteID: item.id,
                        episode: episode)
            }
            if basisNeedsSaveCounting,
               budget.recordFetched(
                   statusCode: refilled.statusCode) {
                setProgress(
                    NovelPrefetchProgress(
                        done: budget.done, total: count),
                    for: item.id)
                reportEpisodeProgress(item.id)
            }
        }
        // Pages this run has already stood on: a next
        // link that leads back to one of them is a
        // cycle, and following it would loop forever
        // now that already-saved pages do not consume
        // the prefetch count.
        var visitedKeys: Set<String> = []
        var yieldGate = MainActorYieldGate()
        while !budget.isExhausted {
            MainStallDiagnostic.note("辿り")
            await yieldGate.yieldIfNeeded()
            // One episode's worth of change — the
            // relation that found it, its save
            // signal, its relation record and the
            // remembered-total note — counts and
            // writes once when the iteration ends,
            // however it ends, so the row still
            // moves one episode at a time and a
            // failed or stopped page still settles
            // what it learned.
            store.beginEpisodeNumbersBatch(itemID: item.id)
            defer {
                store.endEpisodeNumbersBatch(itemID: item.id)
            }
            if cancelledIDs.contains(item.id) || Task.isCancelled { return }
            if Date() >= deadline { return }
            while shouldPausePrefetch(for: item.id) {
                if cancelledIDs.contains(item.id) { return }
                if Date() >= deadline { return }
                try? await Task.sleep(for: .milliseconds(250))
            }
            if Date() >= deadline { return }
            guard let base = fetchCursorURL else { return }
            let baseKey = PageArchiveStore
                .normalizedPageKey(base)
            guard visitedKeys.insert(baseKey).inserted
            else { return }
            guard let next = await candidateNext(
                    after: base, item: item, host: host,
                    settings: settings, mode: mode,
                    deadline: deadline,
                    saveToken: saveToken,
                    carried: carriedJudgement).next
            else { return }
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
                if let episode = fetchCursorEpisode {
                    fetchCursorEpisode = episode + 1
                }
                carriedJudgement = nil
                continue
            }
            guard PageProcessingTimeStore.canStart(
                host: host, deadline: deadline) else {
                return
            }
            guard let loaded = await fetchAndSave(
                next, item: item, host: host, settings: settings,
                mode: mode, deadline: deadline,
                saveToken: saveToken).loaded
            else { return }
            // The prefetched page's relations join the
            // chain, so its position is decided by the
            // chain, not by when it was saved.
            store.recordEpisodeRelation(
                itemID: item.id, from: base, to: loaded.finalURL)
            let judgement = await NovelLinkDetector
                .judgementOffMain(
                    html: loaded.html,
                    currentURL: loaded.finalURL,
                    item: item, store: store)
            carriedJudgement = judgement
            store.recordEpisodeLinks(
                itemID: item.id, current: loaded.finalURL,
                previous: judgement.links.previous,
                next: judgement.links.next)
            fetchCursorURL = loaded.finalURL
            store.noteRememberedTotal(for: item)
            store.noteSavedPagesChanged(for: item)
            fetchCursorEpisode = store.episodeNumber(
                for: item, pageURL: loaded.finalURL)
                ?? fetchCursorEpisode.map { $0 + 1 }
            if loaded.statusCode != 304,
               let episode = fetchCursorEpisode {
                SiteUpdateEpisodeProgressCenter.shared
                    .noteCompletedEpisode(
                        siteID: item.id,
                        episode: episode)
            }
            // An unchanged page (304) was already saved:
            // it does not consume the count either.
            guard budget.recordFetched(
                statusCode: loaded.statusCode)
            else { continue }
            setProgress(
                NovelPrefetchProgress(
                    done: budget.done, total: count),
                for: item.id)
            reportEpisodeProgress(item.id)
        }
    }

    /// How walking to an undetermined reading
    /// position ended. `fetched` counts pages
    /// actually fetched and saved on the way
    /// (saved pages followed through their
    /// records do not count) and `walked` counts
    /// the episodes advanced from the starting
    /// known page, both for the diagnostic.
    enum UndeterminedReadingResolution {
        /// The reading episode's page is decided.
        case resolved(url: URL, fetched: Int, walked: Int)
        /// The overall deadline (or a stop) cut
        /// the walk short; the pages reached stay
        /// saved, so the next update walks on
        /// from nearer the position.
        case partial(fetched: Int, walked: Int)
        /// The occasion's prefetch count was
        /// reached before the page was decided:
        /// an unsaved page is next and fetching
        /// it would pass the count (or the count
        /// is zero, so no walk fetch runs at
        /// all). Saved pages past the count are
        /// still followed for free, so this is
        /// only reached when a fetch is actually
        /// needed. That round is 見送り, never a
        /// failure, and the next update walks on
        /// from nearer the position. Kept apart
        /// from `partial`, which is the deadline
        /// or a stop and stays a failure.
        case budgetReached(fetched: Int, walked: Int)
        /// Walking without fetching reached a
        /// page only a fetch can pass: an unsaved
        /// page, or the last saved page whose
        /// next link only its re-read can tell.
        /// That round is skipped, never a
        /// failure, and the position stays
        /// undetermined for a later entrance.
        case needsFetch(walked: Int)
        /// The walk cannot continue: no next
        /// link, a login screen, an error
        /// response, or a cycle. Carries the
        /// error status when there was one, for
        /// the broken-link judgement.
        case failed(
            fetched: Int, walked: Int,
            statusCode: Int?)
    }

    /// Walks from a known page to the episode of
    /// an undetermined reading position, inside
    /// the shared update check (the check side of
    /// one site's 確認→先取り unit; there is no
    /// bulk-only path). The walk starts at the
    /// known page nearest the episode in the base
    /// page's direction and follows next links
    /// with the same parts prefetch walks with —
    /// `candidateNext` decides the next page,
    /// `fetchAndSave` fetches and saves through
    /// the domain gate and the extraction queue.
    /// The walk stops at the reading episode or
    /// at the shared budget, whichever comes
    /// first: newly fetched episodes count
    /// against the occasion's prefetch count,
    /// shared with the prefetch after it. Saved
    /// pages are followed through their records
    /// without fetching and never count, even
    /// past the budget; re-reading the last
    /// saved page to read its next link does not
    /// count either, as in prefetch. The one
    /// exception is a zero count: no walk fetch
    /// runs at all, re-read included. The
    /// contents page and the URL shape never
    /// decide a page. Other limits are the
    /// existing ones: the caller's overall
    /// deadline, the domain wait inside the gate,
    /// and the per-page fetch timeout.
    ///
    /// `mayFetch` is false only for a display
    /// entrance whose fetch condition, interval
    /// or connectivity forbids fetching: the
    /// walk still runs through every known page
    /// and stops before the first fetch — an
    /// unsaved page's fetch, and the last saved
    /// page's re-read — as `needsFetch`. Saved
    /// pages are never refetched either way. A
    /// display entrance passes no budget.
    func resolveUndeterminedReadingURL(
        _ passedItem: LinkItem, episode: Int,
        mode: UpdateMode, deadline: Date,
        mayFetch: Bool,
        budget: NovelEpisodeFetchBudget?,
        saveToken: PageArchiveStore.SaveToken,
        onFetchStarted: (() -> Void)? = nil
    ) async -> UndeterminedReadingResolution {
        let store = NovelStore.shared
        let item = store.registration(for: passedItem.id)
            ?? passedItem
        if let known = store.knownEpisodeURL(
            for: item, episode: episode) {
            return .resolved(
                url: known, fetched: 0, walked: 0)
        }
        guard let host = item.url?.host,
              let start = store.knownEpisodePage(
                for: item, atOrBefore: episode)
        else {
            return .failed(
                fetched: 0, walked: 0,
                statusCode: nil)
        }
        let settings = store.domainSettings(for: item)
        var cursor = start.url
        var cursorEpisode = start.episode
        var fetched = 0
        func walked() -> Int {
            cursorEpisode - start.episode
        }
        // The row's done/total follows the same
        // budget the prefetch after this walk
        // uses, so the count never restarts or
        // double-counts between the two. The
        // prefetch sets it again from the budget
        // when it starts; clearing it here keeps
        // a walk that ends the unit (budget
        // reached, failed, or no prefetch after
        // it) from leaving a stale total behind.
        if let budget {
            setProgress(
                NovelPrefetchProgress(
                    done: budget.done,
                    total: budget.limit),
                for: item.id)
            reportEpisodeProgress(item.id)
        }
        defer {
            if budget != nil {
                finishedProgressDone[item.id] = max(
                    finishedProgressDone[item.id] ?? 0,
                    progress[item.id]?.done ?? 0)
                setProgress(nil, for: item.id)
                reportEpisodeProgress(item.id)
            }
        }
        func recordFetched(statusCode: Int?) {
            // The diagnostic's fetched count and
            // the budget count the same pages: a
            // 304 counts in neither.
            if let budget {
                if budget.recordFetched(
                    statusCode: statusCode) {
                    fetched += 1
                    setProgress(
                        NovelPrefetchProgress(
                            done: budget.done,
                            total: budget.limit),
                        for: item.id)
                    reportEpisodeProgress(item.id)
                }
            } else if statusCode != 304 {
                fetched += 1
            }
        }
        var carriedJudgement: NovelPageJudgement?
        func stopped() -> Bool {
            Task.isCancelled
                || cancelledIDs.contains(item.id)
                || Date() >= deadline
        }
        // The starting page itself is saved first
        // when it is not held, exactly as the
        // prefetch basis refill does, so the pages
        // after it are not saved out of order.
        if !PageArchiveStore.hasSavedPage(
            itemID: item.id, registeredURL: item.url,
            pageURL: cursor) {
            if !mayFetch {
                return .needsFetch(walked: walked())
            }
            if budget?.isExhausted == true {
                return .budgetReached(
                    fetched: fetched, walked: walked())
            }
            if stopped() {
                return .partial(
                    fetched: fetched, walked: walked())
            }
            store.beginEpisodeNumbersBatch(
                itemID: item.id)
            defer {
                store.endEpisodeNumbersBatch(
                    itemID: item.id)
            }
            guard PageProcessingTimeStore.canStart(
                host: host, deadline: deadline) else {
                return .needsFetch(walked: walked())
            }
            onFetchStarted?()
            let result = await fetchAndSave(
                cursor, item: item, host: host,
                settings: settings, mode: mode,
                deadline: deadline,
                saveToken: saveToken)
            guard let loaded = result.loaded else {
                return stopped()
                    ? .partial(
                        fetched: fetched,
                        walked: walked())
                    : .failed(
                        fetched: fetched,
                        walked: walked(),
                        statusCode: result.statusCode)
            }
            let judgement = await NovelLinkDetector
                .judgementOffMain(
                    html: loaded.html,
                    currentURL: loaded.finalURL,
                    item: item, store: store)
            carriedJudgement = judgement
            store.recordEpisodeLinks(
                itemID: item.id,
                current: loaded.finalURL,
                previous: judgement.links.previous,
                next: judgement.links.next)
            cursor = loaded.finalURL
            store.noteRememberedTotal(for: item)
            store.noteSavedPagesChanged(for: item)
            if loaded.statusCode != 304 {
                SiteUpdateEpisodeProgressCenter.shared
                    .noteCompletedEpisode(
                        siteID: item.id,
                        episode: cursorEpisode)
            }
            recordFetched(
                statusCode: loaded.statusCode)
        }
        var visitedKeys: Set<String> = []
        var yieldGate = MainActorYieldGate()
        while cursorEpisode < episode {
            MainStallDiagnostic.note("辿り")
            await yieldGate.yieldIfNeeded()
            store.beginEpisodeNumbersBatch(
                itemID: item.id)
            defer {
                store.endEpisodeNumbersBatch(
                    itemID: item.id)
            }
            if stopped() {
                return .partial(
                    fetched: fetched, walked: walked())
            }
            let cursorKey = PageArchiveStore
                .normalizedPageKey(cursor)
            guard visitedKeys.insert(cursorKey).inserted
            else {
                // A next link led back to a page
                // already stood on: a cycle, and
                // the episode cannot be reached by
                // walking.
                return .failed(
                    fetched: fetched, walked: walked(),
                    statusCode: nil)
            }
            // A zero count runs no walk fetch at
            // all, the last saved page's re-read
            // included; saved records still carry
            // the walk. Past a nonzero count the
            // re-read still runs and does not
            // count, as in prefetch, so a saved
            // chain beyond the budget can still
            // decide the page for free.
            let candidateMayFetch = mayFetch
                && budget?.limit != 0
            let candidate = await candidateNext(
                after: cursor, item: item, host: host,
                settings: settings, mode: mode,
                deadline: deadline,
                saveToken: saveToken,
                carried: carriedJudgement,
                mayFetch: candidateMayFetch,
                onFetchStarted: onFetchStarted)
            guard let next = candidate.next else {
                if candidate.needsFetch {
                    if mayFetch,
                       budget?.limit == 0 {
                        return .budgetReached(
                            fetched: fetched,
                            walked: walked())
                    }
                    return .needsFetch(
                        walked: walked())
                }
                return stopped()
                    ? .partial(
                        fetched: fetched,
                        walked: walked())
                    : .failed(
                        fetched: fetched,
                        walked: walked(),
                        statusCode: candidate.statusCode)
            }
            if PageArchiveStore.hasSavedPage(
                itemID: item.id,
                registeredURL: item.url,
                pageURL: next) {
                store.recordEpisodeRelation(
                    itemID: item.id,
                    from: cursor, to: next)
                cursor = next
                cursorEpisode += 1
                carriedJudgement = nil
                continue
            }
            if !mayFetch {
                return .needsFetch(walked: walked())
            }
            if budget?.isExhausted == true {
                return .budgetReached(
                    fetched: fetched, walked: walked())
            }
            guard PageProcessingTimeStore.canStart(
                host: host, deadline: deadline) else {
                return .needsFetch(walked: walked())
            }
            onFetchStarted?()
            let result = await fetchAndSave(
                next, item: item, host: host,
                settings: settings, mode: mode,
                deadline: deadline,
                saveToken: saveToken)
            guard let loaded = result.loaded else {
                return stopped()
                    ? .partial(
                        fetched: fetched,
                        walked: walked())
                    : .failed(
                        fetched: fetched,
                        walked: walked(),
                        statusCode: result.statusCode)
            }
            store.recordEpisodeRelation(
                itemID: item.id, from: cursor,
                to: loaded.finalURL)
            let judgement = await NovelLinkDetector
                .judgementOffMain(
                    html: loaded.html,
                    currentURL: loaded.finalURL,
                    item: item, store: store)
            carriedJudgement = judgement
            store.recordEpisodeLinks(
                itemID: item.id,
                current: loaded.finalURL,
                previous: judgement.links.previous,
                next: judgement.links.next)
            cursor = loaded.finalURL
            cursorEpisode += 1
            store.noteRememberedTotal(for: item)
            store.noteSavedPagesChanged(for: item)
            if loaded.statusCode != 304 {
                SiteUpdateEpisodeProgressCenter.shared
                    .noteCompletedEpisode(
                        siteID: item.id,
                        episode: cursorEpisode)
            }
            recordFetched(
                statusCode: loaded.statusCode)
        }
        return .resolved(
            url: cursor, fetched: fetched,
            walked: walked())
    }

    /// Next episode URL after `base`, decided by the
    /// base page's own next link only: first the saved
    /// copy's next link, then one load of the base page
    /// itself (a copy, never the page being read) to
    /// read its next link. The contents page, episode
    /// list and URL shape never decide the next page,
    /// and not finding a next link is not recorded as
    /// "no next": it is judged again on the next run.
    ///
    /// Saved pages are followed through their recorded
    /// relations and saved copy only: a saved page
    /// whose next page is saved is skipped. When a
    /// saved copy exists but its next link cannot be
    /// read from it, that page is the last saved page
    /// as far as the records tell, so it alone is
    /// loaded again to read its next link; the load
    /// itself is not saved over the held copy. A
    /// caller that may not fetch (`mayFetch` false,
    /// the display entrance's walk through known
    /// pages) stops before that re-read and hears
    /// `needsFetch` instead of a missing link.
    private func candidateNext(after base: URL, item: LinkItem, host: String,
                               settings: NovelDomainSettings,
                               mode: UpdateMode,
                               deadline: Date,
                               saveToken: PageArchiveStore
                                   .SaveToken,
                               carried: NovelPageJudgement? = nil,
                               mayFetch: Bool = true,
                               onFetchStarted: (() -> Void)? = nil) async -> (next: URL?, statusCode: Int?, needsFetch: Bool) {
        let store = NovelStore.shared
        if store.isContentsURL(base, for: item) {
            return (next: nil, statusCode: nil, needsFetch: false)
        }
        if let recordedNext = store.recordedNovelLinks(
            for: item, pageURL: base)?.nextURL
            ?? store.knownNextEpisodeURL(
                for: item, after: base) {
            store.recordEpisodeRelation(
                itemID: item.id, from: base, to: recordedNext)
            return (next: recordedNext, statusCode: nil, needsFetch: false)
        }
        // The judgement carried from fetching this
        // very page answers without judging its
        // saved copy again, while the settings and
        // contents pages it was judged under still
        // stand. A carried "no next" does not
        // answer: the saved copy and then a fresh
        // load are still asked, as before, in case
        // the next episode was posted since.
        if let carried,
           carried.itemID == item.id,
           NovelLinkDetector.isSamePage(
               carried.currentURL, base),
           (carried.settingsVersion
                .map { $0 == store.settingsVersion }
                ?? (carried.settings
                    == store.settings)),
           carried.contentsURLStrings
               == item.registeredContentsURLStrings,
           let next = carried.links.next {
            store.recordEpisodeRelation(
                itemID: item.id, from: base, to: next)
            return (next: next, statusCode: nil, needsFetch: false)
        }
        // The saved copy is read and judged off
        // the main actor; only the relation
        // record it earns stands on it.
        let savedHTML = await Task.detached(
            priority: .userInitiated
        ) {
            PageArchiveStore.savedHTML(
                itemID: item.id,
                registeredURL: item.url,
                pageURL: base)
        }.value
        if let html = savedHTML {
            let judgement = await NovelLinkDetector
                .judgementOffMain(
                    html: html, currentURL: base,
                    item: item, store: store)
            if let next = judgement.links.next {
                store.recordEpisodeRelation(
                    itemID: item.id, from: base, to: next)
                return (next: next, statusCode: nil, needsFetch: false)
            }
        }
        // Only the re-read of this page itself
        // is left, and it fetches: a walk that
        // may not fetch stops here, before it,
        // instead of reporting no next link.
        guard mayFetch else {
            return (next: nil, statusCode: nil,
                    needsFetch: true)
        }
        // The shared next-page judgement: when
        // the time left does not cover this
        // domain's previous measured page time,
        // the re-read is not started; the caller
        // leaves the page unstarted, not failed.
        guard PageProcessingTimeStore.canStart(
            host: host, deadline: deadline) else {
            return (next: nil, statusCode: nil,
                    needsFetch: true)
        }
        onFetchStarted?()
        let fetched = await fetchPage(
            base, item: item, host: host, settings: settings,
            mode: mode, deadline: deadline,
            saveToken: saveToken, save: false)
        guard let loaded = fetched.loaded
        else {
            return (next: nil,
                    statusCode: fetched.statusCode,
                    needsFetch: false)
        }
        let judgement = await NovelLinkDetector
            .judgementOffMain(
                html: loaded.html, currentURL: base,
                item: item, store: store)
        guard let next = judgement.links.next
        else { return (next: nil, statusCode: nil, needsFetch: false) }
        store.recordEpisodeRelation(
            itemID: item.id, from: base, to: next)
        return (next: next, statusCode: nil, needsFetch: false)
    }

    private func fetchAndSave(_ url: URL, item: LinkItem, host: String,
                              settings: NovelDomainSettings,
                              mode: UpdateMode,
                              deadline: Date,
                              saveToken: PageArchiveStore
                                  .SaveToken) async -> GatedFetchResult {
        await fetchPage(url, item: item, host: host, settings: settings,
                        mode: mode, deadline: deadline,
                        saveToken: saveToken, save: true)
    }

    /// The held saved copy's HTML under any
    /// same-URL registration, for handing a skipped
    /// saved page back without touching the network.
    private func groupSavedHTML(
        for item: LinkItem, url: URL
    ) -> String? {
        for registration in NovelStore.shared
            .sameURLRegistrations(for: item) {
            if let html = PageArchiveStore.savedHTML(
                itemID: registration.id,
                registeredURL: registration.url,
                pageURL: url) {
                return html
            }
        }
        return nil
    }

    /// One gated load's result: the loaded page,
    /// or nil with the error status when the
    /// response had one (for the broken-link
    /// judgement). Prefetch only reads `loaded`;
    /// walking to an undetermined reading
    /// position also reads the status.
    struct GatedFetchResult {
        var loaded: PageSaver.LoadedPage?
        var statusCode: Int? = nil
    }

    /// One gated load through the shared page saver: the page is
    /// opened in a browser and saved exactly like a page the user
    /// opens, images included. A skipped saved page
    /// (see `NovelStore.isSkippedSavedPage`: before
    /// the last saved page while the site setting
    /// ページが保存してある場合は再取得しない is
    /// on) is not touched at all; the held copy is
    /// handed back as unchanged (304), so following
    /// its next link does not consume the prefetch
    /// count. The last saved page is loaded again
    /// setting on or off, to read its next link.
    /// Failures, timeouts and loads that outlive the
    /// domain lease return nil without saving, so the next update
    /// retries the same page. A login-looking result never
    /// replaces the previous saved body, and a save that did
    /// not land is a failure, not a fetched page: both stop
    /// this work and count in the update result as failed.
    private func fetchPage(_ url: URL, item: LinkItem, host: String,
                           settings: NovelDomainSettings,
                           mode: UpdateMode,
                           deadline: Date,
                           saveToken: PageArchiveStore
                               .SaveToken,
                           save: Bool) async -> GatedFetchResult {
        // Skipped saved page: hand back the held copy
        // without taking a domain slot or touching the
        // network at all.
        if NovelStore.shared.isSkippedSavedPage(
            for: item, pageURL: url) {
            let html = groupSavedHTML(
                for: item, url: url) ?? ""
            return GatedFetchResult(
                loaded: PageSaver.LoadedPage(
                    html: html, finalURL: url,
                    statusCode: 304))
        }
        let parameters = TimeoutSettingsStore.parameters(for: mode)
        guard let token = await NovelDomainGate.acquire(
            host: host, settings: settings,
            priority: isPriorityUpdate(item.id)
                ? .priorityUpdate : .prefetch,
            mode: mode, deadline: deadline,
            siteID: item.id, accessKind: .prefetch)
        else { return GatedFetchResult(loaded: nil) }
        defer { NovelDomainGate.release(host: host, token: token) }
        if cancelledIDs.contains(item.id) {
            return GatedFetchResult(loaded: nil)
        }
        let configuredTimeout = TimeInterval(
            parameters.prefetchSeconds)
        guard let timeout = UpdateDeadline.timeout(
            configured: configuredTimeout,
            deadline: deadline)
        else { return GatedFetchResult(loaded: nil) }
        if save {
            let outcome = await AutoPageFetcher.fetchAndSave(
                itemID: item.id, registeredURL: item.url,
                url: url, timeout: timeout, origin: .prefetch,
                token: saveToken,
                deadline: deadline,
                offScreenFetch: true,
                acceptResult: {
                    NovelDomainGate.isLeaseValid(
                        host: host, token: token)
                })
            switch outcome {
            case .saved(let loaded):
                return GatedFetchResult(loaded: loaded)
            case .loginPage, .saveFailed:
                bodyFailureIDs.insert(item.id)
                return GatedFetchResult(loaded: nil)
            case .fetchFailed(let statusCode):
                return GatedFetchResult(
                    loaded: nil, statusCode: statusCode)
            }
        }
        guard let loaded = await PageSaver.load(
            itemID: item.id, registeredURL: item.url,
            url: url, timeout: timeout,
            save: false, origin: .prefetch,
            saveToken: saveToken,
            deadline: deadline,
            offScreenFetch: true,
                acceptResult: {
                NovelDomainGate.isLeaseValid(host: host, token: token)
            }) else { return GatedFetchResult(loaded: nil) }
        // An error response is not a page: its
        // links decide nothing and nothing is
        // saved from it.
        if let statusCode = loaded.statusCode,
           UpdateLinkBrokenJudgement
               .isErrorStatus(statusCode) {
            return GatedFetchResult(
                loaded: nil, statusCode: statusCode)
        }
        let assessment = await Task.detached(
            priority: .userInitiated
        ) {
            NovelLinkDetector.loginAssessment(
                url: loaded.finalURL,
                html: loaded.html)
        }.value
        LoginPageDetector.recordDiagnostic(
            url: loaded.finalURL, assessment: assessment,
            entrance: PageArchiveStore.SaveOrigin.prefetch.rawValue)
        if assessment.isLikelyLoginPage {
            bodyFailureIDs.insert(item.id)
            return GatedFetchResult(loaded: nil)
        }
        return GatedFetchResult(loaded: loaded)
    }
}

/// The one conditional request an unchanged
/// judgement is made with, shared by the screen
/// site update check (`CheckValidatorStore`):
/// HEAD first, a conditional GET when HEAD is
/// refused (405 / 501), `If-None-Match` only when
/// the ETag is included, `If-Modified-Since`
/// whenever a Last-Modified is held. The body is
/// never used; the response alone carries the
/// judgement and any refreshed validators.
/// Prefetch does not use it: a saved page is
/// followed through its records and saved copy,
/// and the last saved page is loaded again to
/// read its next link.
@MainActor
enum ConditionalPageRequest {
    /// The one conditional request for an unchanged
    /// judgement, shared with the site update check
    /// (`CheckValidatorStore`): HEAD first, a
    /// conditional GET when HEAD is refused (405 /
    /// 501), `If-None-Match` only when the ETag is
    /// included, `If-Modified-Since` whenever a
    /// Last-Modified is held. The body is never
    /// used; the response alone carries the judgement
    /// and any refreshed validators.
    static func conditionalResponse(
        url: URL, etag: String?,
        lastModified: String?, includeETag: Bool,
        timeout: TimeInterval, deadline: Date? = nil
    ) async -> HTTPURLResponse? {
        await conditionalOutcome(
            url: url, etag: etag,
            lastModified: lastModified,
            includeETag: includeETag,
            timeout: timeout, deadline: deadline)
            .response
    }

    /// The conditional response, with a cookie
    /// fetch that waited to the whole update's
    /// deadline told apart: no request was made,
    /// so the caller records that site's check
    /// as failed instead of reading a fresh page
    /// into it.
    static func conditionalOutcome(
        url: URL, etag: String?,
        lastModified: String?, includeETag: Bool,
        timeout: TimeInterval, deadline: Date? = nil
    ) async -> (response: HTTPURLResponse?,
                cookieFetchTimedOut: Bool) {
        func request(method: String) -> URLRequest {
            var request = URLRequest(
                url: url, timeoutInterval: timeout)
            request.httpMethod = method
            request.cachePolicy =
                .reloadIgnoringLocalCacheData
            if includeETag, let etag {
                request.setValue(
                    etag,
                    forHTTPHeaderField: "If-None-Match")
            }
            if let lastModified {
                request.setValue(
                    lastModified,
                    forHTTPHeaderField: "If-Modified-Since")
            }
            return request
        }
        var outcome = await response(
            for: request(method: "HEAD"),
            deadline: deadline)
        if outcome.response?.statusCode == 405
            || outcome.response?.statusCode == 501 {
            outcome = await response(
                for: request(method: "GET"),
                deadline: deadline)
        }
        return outcome
    }

    private static func response(
        for request: URLRequest, deadline: Date?
    ) async -> (response: HTTPURLResponse?,
                cookieFetchTimedOut: Bool) {
        do {
            let (_, response) = try await
                BrowserCookieSession.data(
                    for: request, deadline: deadline)
            return (response as? HTTPURLResponse, false)
        } catch BrowserCookieSessionError
            .cookieFetchTimedOut {
            return (nil, true)
        } catch {
            return (nil, false)
        }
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
    /// Settings only: another site's episode
    /// numbers changing during a full update must
    /// not redraw the settings screen.
    @ObservedObject private var settingsObservation =
        NovelStore.shared.settingsObservation
    private var store: NovelStore { .shared }
    @State private var newDomain = ""
    @State private var domainToDelete: String?
    @State private var initialDomainMessage: String?

    var body: some View {
        DisclosureGroup("小説", isExpanded: $isExpanded) {
            Toggle("小説モード", isOn: binding(\.enabled))
            if settingsObservation.settings.enabled {
                Picker("バーの位置", selection: binding(\.barPosition)) {
                    Text("下").tag("bottom")
                    Text("上").tag("top")
                }
                .tint(.primary)
                Picker("自動送りのモード", selection: Binding(
                    get: { settingsObservation.settings.autoMode == "time" ? "time" : "page" },
                    set: { value in store.updateSettings { $0.autoMode = value } }
                )) {
                    Text("自動ページ送り").tag("page")
                    Text("時間送り").tag("time")
                }
                .tint(.primary)
                Picker("小説の文字サイズ", selection: binding(\.fontScale)) {
                    ForEach(
                        NovelSettings.fontScaleOptions,
                        id: \.value
                    ) { option in
                        Text(option.label)
                            .tag(option.value)
                    }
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
                Toggle(
                    "未保存の話へ移る前に確認する",
                    isOn: binding(
                        \.confirmUnsavedEpisodeOnMobile))
                Toggle(
                    "スワイプでページ切替",
                    isOn: binding(
                        \.swipePageSwitchEnabled))
            }
            SettingsExplanationView("小説モード：前へ・目次・次へと続き位置が使えます。登録ドメインのサイトを開くと使えます。自動送りはバーのボタンを押したときだけ始まり、秒数はバーで変えます。次ページの判定はサイトによって当たらないことがあり、文字サイズと背景色を変えるとページの配置が崩れることがあります。未保存の話へ移る前の確認は、モバイル回線を使うかどうかを確認します。取得条件が常時のときとWi-Fiのときは確認しません。Wi-Fi時のみ・キャッシュ利用・手動でモバイル通信のときに、前へ・次へ、目次からの選択、自動送りで未保存の話を取りに行く前に確認します。確認をやめた場合は、取得条件によらず保存待ちへ登録して今の話のままにします。オフのときは確認せずに取得します。自動の最新確認・先読み・更新確認の取得条件は変わりません。スワイプでページ切替がオンのときは、本文を左へスワイプすると次へ、右へスワイプすると前へ移動します（バーの前へ・次へと同じ動きです）。画面の端からのスワイプは戻る・進むのままで、横にスクロールできるページや文字を選択している間は移動しません。")

            if settingsObservation.settings.enabled {
                Text("小説モードにするドメイン")
                    .font(.subheadline.weight(.semibold))
                ForEach(settingsObservation.settings.domains, id: \.self) { domain in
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
                            domainToDelete = domain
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
                Button {
                    let added =
                        store.addMissingInitialDomains()
                    initialDomainMessage = added > 0
                        ? "初期ドメインを\(added)件追加しました"
                        : "足りない初期ドメインはありません"
                } label: {
                    Label("初期ドメインを追加し直す",
                          systemImage: "plus.circle")
                }
                if let initialDomainMessage {
                    Text(initialDomainMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .confirmationDialog(
            "小説ドメインを削除しますか？",
            isPresented: Binding(
                get: { domainToDelete != nil },
                set: { if !$0 { domainToDelete = nil } }),
            titleVisibility: .visible
        ) {
            if let domainToDelete {
                Button(
                    "\(domainToDelete)を削除",
                    role: .destructive
                ) {
                    store.updateSettings {
                        $0.domains.removeAll {
                            $0 == domainToDelete
                        }
                    }
                    self.domainToDelete = nil
                }
            }
            Button("キャンセル", role: .cancel) {
                domainToDelete = nil
            }
        } message: {
            Text("このドメインの小説ドメイン別設定（同時アクセス・待ち時間・先取り・自動更新間隔・前へ文言・次へ文言・目次前へ文言・目次次へ文言・小説ページ正規表現・本文テキスト設定）も消えます。登録サイト・保存ページ・続き位置は消えません。再登録すると初期値から始まり、文言と正規表現は空欄になります。")
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<NovelSettings, Value>) -> Binding<Value> {
        Binding(
            get: { settingsObservation.settings[keyPath: keyPath] },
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
/// One frame of the domain settings screen that
/// carries wording / marker / pattern lists. Every
/// frame offers the same three actions in the same
/// order inside its disclosure (add from another
/// domain, register the initial set, clear), so
/// registering and clearing never change shape
/// between frames.
private enum NovelDomainSettingGroup:
    String, Identifiable {
    case wording
    case contentsWording
    case bodyText
    case regex

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wording: return "前へ・次へ文言"
        case .contentsWording:
            return "目次文言"
        case .bodyText: return "本文テキスト"
        case .regex: return "小説ページ正規表現"
        }
    }
}

struct NovelDomainSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    /// Settings only, as in the settings section.
    @ObservedObject private var settingsObservation =
        NovelStore.shared.settingsObservation
    private var store: NovelStore { .shared }
    let domain: String
    /// Registered sites on this exact host, in list order.
    /// Empty means no confirmation button is shown.
    var registeredSites: [LinkItem] = []
    @State private var confirmationSite: LinkItem?
    @State private var previousWordings: [NovelWording] = []
    @State private var nextWordings: [NovelWording] = []
    @State private var contentsPreviousWordings:
        [NovelWording] = []
    @State private var contentsNextWordings:
        [NovelWording] = []
    @State private var firstEpisodeWordings:
        [NovelWording] = []
    @State private var regexText = ""
    @State private var chapterTitleWordings:
        [NovelWording] = []
    @State private var chapterHeadingWordings:
        [NovelWording] = []
    @State private var bodyStartWordings: [NovelWording] = []
    @State private var bodyEndWordings: [NovelWording] = []
    @State private var wordingLoaded = false
    @State private var addingGroup:
        NovelDomainSettingGroup?
    @State private var confirmingInitialGroup:
        NovelDomainSettingGroup?
    @State private var confirmingClearGroup:
        NovelDomainSettingGroup?
    @State private var wordingExpanded = false
    @State private var contentsWordingExpanded = false
    @State private var regexExpanded = false
    @State private var bodyExpanded = false

    private var settings: NovelDomainSettings {
        settingsObservation.settings
            .domainSettings(forHost: domain)
    }

    /// Registered-line counts shown in the collapsed
    /// headings. Before the editors load, count the
    /// stored values so the heading never flashes 0件.
    private var wordingCount: Int {
        if wordingLoaded {
            return previousWordings.filter { !$0.isEmpty }.count
                + nextWordings.filter { !$0.isEmpty }.count
        }
        return settings.previousWording.filter {
            !$0.isEmpty
        }.count + settings.nextWording.filter {
            !$0.isEmpty
        }.count
    }

    private var contentsWordingCount: Int {
        if wordingLoaded {
            return contentsPreviousWordings
                .filter { !$0.isEmpty }.count
                + contentsNextWordings
                    .filter { !$0.isEmpty }.count
                + firstEpisodeWordings
                    .filter { !$0.isEmpty }.count
        }
        return settings.contentsPreviousWording.filter {
            !$0.isEmpty
        }.count + settings.contentsNextWording.filter {
            !$0.isEmpty
        }.count
            + settings.effectiveFirstEpisodeWording.count
    }

    private var bodyWordingCount: Int {
        if wordingLoaded {
            return chapterTitleWordings
                .filter { !$0.isEmpty }.count
                + chapterHeadingWordings
                    .filter { !$0.isEmpty }.count
                + bodyStartWordings
                    .filter { !$0.isEmpty }.count
                + bodyEndWordings
                    .filter { !$0.isEmpty }.count
        }
        return settings.effectiveChapterTitleWording.count
            + settings.effectiveChapterHeadingWording.count
            + settings.effectiveBodyStartWording.count
            + settings.effectiveBodyEndWording.count
    }

    /// Whether the initial body wait (a site whose
    /// body arrives after load) is still unrecorded,
    /// so the initial-marker button can fill it in
    /// even when every marker list is already filled.
    private var initialBodyWaitUnrecorded: Bool {
        settings.bodyExtractionWaitSeconds == nil
            && (store.initialBodyWording(
                forDomain: domain)?.waitSeconds ?? 0) > 0
    }

    /// Whether the initial discard choice is still
    /// unrecorded, so the initial-marker button can
    /// fill it in even when every marker list is
    /// already filled. A recorded choice (off
    /// included) is never overwritten.
    private var initialBodyDiscardUnrecorded: Bool {
        settings.bodyDiscardPageData == nil
            && initialSettings?.bodyDiscardPageData
                == true
    }

    private var anyBodyWordingListEmpty: Bool {
        let lists = wordingLoaded
            ? [chapterTitleWordings,
               chapterHeadingWordings, bodyStartWordings,
               bodyEndWordings]
            : [settings.effectiveChapterTitleWording,
               settings.effectiveChapterHeadingWording,
               settings.effectiveBodyStartWording,
               settings.effectiveBodyEndWording]
        return lists.contains {
            $0.allSatisfy { $0.isEmpty }
        }
    }

    private var regexCount: Int {
        if wordingLoaded {
            return Self.nonEmptyLineCount(regexText)
        }
        return settings.episodeRegexPatterns.filter {
            !NovelLinkDetector.trimmedWording($0).isEmpty
        }.count
    }

    private static func nonEmptyLineCount(
        _ text: String
    ) -> Int {
        text.split(separator: "\n").filter {
            !NovelLinkDetector
                .trimmedWording(String($0)).isEmpty
        }.count
    }

    /// This domain's initial settings, when it is one
    /// of the initial domains. Nil for other domains:
    /// they have no initial set to register, and fill
    /// their frames from another domain instead.
    private var initialSettings: NovelDomainSettings? {
        NovelSettings.initialDomainSettings.first {
            $0.domain == domain
        }?.settings
    }

    private func groupCount(
        _ group: NovelDomainSettingGroup
    ) -> Int {
        switch group {
        case .wording: return wordingCount
        case .contentsWording:
            return contentsWordingCount
        case .bodyText: return bodyWordingCount
        case .regex: return regexCount
        }
    }

    /// Whether the initial set can still fill
    /// something in this frame: an empty list the
    /// initial set carries entries for (for the body
    /// frame, also an unrecorded initial wait).
    /// Registering fills only the empty lists, so
    /// entries already registered are never
    /// overwritten.
    private func canRegisterInitial(
        _ group: NovelDomainSettingGroup
    ) -> Bool {
        guard let initial = initialSettings else {
            return false
        }
        func fillable(
            _ current: [NovelWording],
            _ initialList: [NovelWording]
        ) -> Bool {
            current.allSatisfy { $0.isEmpty }
                && initialList.contains { !$0.isEmpty }
        }
        switch group {
        case .wording:
            return fillable(
                    previousWordings,
                    initial.previousWording)
                || fillable(
                    nextWordings, initial.nextWording)
        case .contentsWording:
            return fillable(
                    contentsPreviousWordings,
                    initial.contentsPreviousWording)
                || fillable(
                    contentsNextWordings,
                    initial.contentsNextWording)
                || fillable(
                    firstEpisodeWordings,
                    initial.effectiveFirstEpisodeWording)
        case .bodyText:
            return store.initialBodyWording(
                    forDomain: domain) != nil
                && (anyBodyWordingListEmpty
                    || initialBodyWaitUnrecorded
                    || initialBodyDiscardUnrecorded)
        case .regex:
            return regexCount == 0
                && initial.episodeRegexPatterns.contains {
                    !NovelLinkDetector
                        .trimmedWording($0).isEmpty
                }
        }
    }

    /// Entries of `source` that adding to `current`
    /// would actually add: non-empty, not already in
    /// `current`, and not repeated inside `source`.
    /// The same entry means the same wording text
    /// and the same match kind.
    private func addableWordings(
        from source: [NovelWording],
        to current: [NovelWording]
    ) -> [NovelWording] {
        var seen = Set(current.filter { !$0.isEmpty }
            .map { "\($0.trimmedText)\u{1}\($0.matchKind.rawValue)" })
        var result: [NovelWording] = []
        for entry in source where !entry.isEmpty {
            let key = "\(entry.trimmedText)\u{1}\(entry.matchKind.rawValue)"
            if seen.insert(key).inserted {
                result.append(entry)
            }
        }
        return result
    }

    /// `current` with the addable entries of `source`
    /// appended (fresh identities, trimmed text).
    /// Nothing already registered is removed or
    /// replaced; replacing is clearing first, then
    /// adding.
    private func mergedWordings(
        _ current: [NovelWording],
        adding source: [NovelWording]
    ) -> [NovelWording] {
        current.filter { !$0.isEmpty }
            + addableWordings(from: source, to: current)
                .map {
                    NovelWording(
                        text: $0.trimmedText,
                        matchKind: $0.matchKind)
                }
    }

    private func regexLines(_ text: String) -> [String] {
        text.split(separator: "\n").map {
            NovelLinkDetector.trimmedWording(String($0))
        }.filter { !$0.isEmpty }
    }

    private func addableRegexLines(
        from source: [String]
    ) -> [String] {
        var seen = Set(regexLines(regexText))
        var result: [String] = []
        for line in source {
            let trimmed = NovelLinkDetector
                .trimmedWording(line)
            if !trimmed.isEmpty,
               seen.insert(trimmed).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    /// Domains that can be chosen as an addition
    /// source: the registered domains plus the
    /// initial domains, minus this domain itself.
    private var sourceDomains: [String] {
        var domains = settingsObservation.settings.domains
        for initial in NovelSettings.initialDomainSettings
        where !domains.contains(initial.domain) {
            domains.append(initial.domain)
        }
        return domains.filter {
            $0.lowercased() != domain.lowercased()
        }
    }

    /// The settings an addition from `sourceDomain`
    /// copies: its registered settings, with any
    /// list it has not registered yet filled from
    /// its initial set when it is an initial domain,
    /// so a known default is offered even before
    /// that domain registers it.
    private func sourceSettings(
        forDomain sourceDomain: String
    ) -> NovelDomainSettings {
        var result = settingsObservation.settings
            .domainSettings[sourceDomain]
            ?? NovelDomainSettings()
        guard let initial = NovelSettings
            .initialDomainSettings.first(where: {
                $0.domain == sourceDomain
            })?.settings else { return result }
        if result.previousWording
            .allSatisfy({ $0.isEmpty }) {
            result.previousWording =
                initial.previousWording
        }
        if result.nextWording.allSatisfy({ $0.isEmpty }) {
            result.nextWording = initial.nextWording
        }
        if result.contentsPreviousWording
            .allSatisfy({ $0.isEmpty }) {
            result.contentsPreviousWording =
                initial.contentsPreviousWording
        }
        if result.contentsNextWording
            .allSatisfy({ $0.isEmpty }) {
            result.contentsNextWording =
                initial.contentsNextWording
        }
        if result.effectiveFirstEpisodeWording.isEmpty {
            result.firstEpisodeWording =
                initial.effectiveFirstEpisodeWording
        }
        if result.episodeRegexPatterns.allSatisfy({
            NovelLinkDetector.trimmedWording($0).isEmpty
        }) {
            result.episodeRegexPatterns =
                initial.episodeRegexPatterns
        }
        if result.effectiveChapterTitleWording.isEmpty {
            result.chapterTitleWording =
                initial.effectiveChapterTitleWording
        }
        if result.effectiveChapterHeadingWording.isEmpty {
            result.chapterHeadingWording =
                initial.effectiveChapterHeadingWording
        }
        if result.effectiveBodyStartWording.isEmpty {
            result.bodyStartWording =
                initial.effectiveBodyStartWording
        }
        if result.effectiveBodyEndWording.isEmpty {
            result.bodyEndWording =
                initial.effectiveBodyEndWording
        }
        return result
    }

    /// How many entries adding this frame from
    /// `sourceDomain` would add. Zero means the
    /// source has nothing for this frame, or
    /// everything it has is already registered here.
    private func addableCount(
        from sourceDomain: String,
        group: NovelDomainSettingGroup
    ) -> Int {
        let source = sourceSettings(
            forDomain: sourceDomain)
        switch group {
        case .wording:
            return addableWordings(
                    from: source.previousWording,
                    to: previousWordings).count
                + addableWordings(
                    from: source.nextWording,
                    to: nextWordings).count
        case .contentsWording:
            return addableWordings(
                    from: source.contentsPreviousWording,
                    to: contentsPreviousWordings).count
                + addableWordings(
                    from: source.contentsNextWording,
                    to: contentsNextWordings).count
                + addableWordings(
                    from: source
                        .effectiveFirstEpisodeWording,
                    to: firstEpisodeWordings).count
        case .bodyText:
            return addableWordings(
                    from: source
                        .effectiveChapterTitleWording,
                    to: chapterTitleWordings).count
                + addableWordings(
                    from: source
                        .effectiveChapterHeadingWording,
                    to: chapterHeadingWordings).count
                + addableWordings(
                    from: source.effectiveBodyStartWording,
                    to: bodyStartWordings).count
                + addableWordings(
                    from: source.effectiveBodyEndWording,
                    to: bodyEndWordings).count
        case .regex:
            return addableRegexLines(
                from: source.episodeRegexPatterns).count
        }
    }

    /// Adds one frame's entries from another domain
    /// to the editors, duplicates excluded. The
    /// editors save when the screen closes, like
    /// hand-edited rows.
    private func addFromDomain(
        _ sourceDomain: String,
        group: NovelDomainSettingGroup
    ) {
        let source = sourceSettings(
            forDomain: sourceDomain)
        switch group {
        case .wording:
            previousWordings = mergedWordings(
                previousWordings,
                adding: source.previousWording)
            nextWordings = mergedWordings(
                nextWordings, adding: source.nextWording)
        case .contentsWording:
            contentsPreviousWordings = mergedWordings(
                contentsPreviousWordings,
                adding: source.contentsPreviousWording)
            contentsNextWordings = mergedWordings(
                contentsNextWordings,
                adding: source.contentsNextWording)
            firstEpisodeWordings = mergedWordings(
                firstEpisodeWordings,
                adding: source
                    .effectiveFirstEpisodeWording)
        case .bodyText:
            chapterTitleWordings = mergedWordings(
                chapterTitleWordings,
                adding: source
                    .effectiveChapterTitleWording)
            chapterHeadingWordings = mergedWordings(
                chapterHeadingWordings,
                adding: source
                    .effectiveChapterHeadingWording)
            bodyStartWordings = mergedWordings(
                bodyStartWordings,
                adding: source.effectiveBodyStartWording)
            bodyEndWordings = mergedWordings(
                bodyEndWordings,
                adding: source.effectiveBodyEndWording)
        case .regex:
            regexText = (regexLines(regexText)
                + addableRegexLines(
                    from: source.episodeRegexPatterns))
                .joined(separator: "\n")
        }
    }

    /// Registers this domain's initial set into one
    /// frame, filling only the lists that are still
    /// empty. The body frame also records the
    /// initial extraction wait and the initial
    /// discard choice while they are unrecorded;
    /// a value already set (wait 0 and discard off
    /// included) is never overwritten.
    private func registerInitial(
        _ group: NovelDomainSettingGroup
    ) {
        guard let initial = initialSettings else {
            return
        }
        func filled(
            _ current: [NovelWording],
            _ initialList: [NovelWording]
        ) -> [NovelWording] {
            guard current.allSatisfy({ $0.isEmpty })
            else { return current }
            return initialList.filter { !$0.isEmpty }
                .map {
                    NovelWording(
                        text: $0.trimmedText,
                        matchKind: $0.matchKind)
                }
        }
        switch group {
        case .wording:
            previousWordings = filled(
                previousWordings, initial.previousWording)
            nextWordings = filled(
                nextWordings, initial.nextWording)
        case .contentsWording:
            contentsPreviousWordings = filled(
                contentsPreviousWordings,
                initial.contentsPreviousWording)
            contentsNextWordings = filled(
                contentsNextWordings,
                initial.contentsNextWording)
            firstEpisodeWordings = filled(
                firstEpisodeWordings,
                initial.effectiveFirstEpisodeWording)
        case .bodyText:
            chapterTitleWordings = filled(
                chapterTitleWordings,
                initial.effectiveChapterTitleWording)
            chapterHeadingWordings = filled(
                chapterHeadingWordings,
                initial.effectiveChapterHeadingWording)
            bodyStartWordings = filled(
                bodyStartWordings,
                initial.effectiveBodyStartWording)
            bodyEndWordings = filled(
                bodyEndWordings,
                initial.effectiveBodyEndWording)
            if settings.bodyExtractionWaitSeconds == nil
                || settings.bodyDiscardPageData == nil {
                store.updateSettings { all in
                    var next = all.domainSettings[domain]
                        ?? NovelDomainSettings()
                    if next.bodyExtractionWaitSeconds
                        == nil,
                       initial
                        .effectiveBodyExtractionWaitSeconds
                        > 0 {
                        next.bodyExtractionWaitSeconds =
                            initial
                            .effectiveBodyExtractionWaitSeconds
                    }
                    if next.bodyDiscardPageData == nil {
                        next.bodyDiscardPageData =
                            initial.bodyDiscardPageData
                    }
                    all.domainSettings[domain] = next
                }
            }
        case .regex:
            if regexCount == 0 {
                regexText = initial.episodeRegexPatterns
                    .joined(separator: "\n")
            }
        }
    }

    /// Empties one frame's editors. The editors save
    /// when the screen closes, like hand-edited rows.
    private func clearGroup(
        _ group: NovelDomainSettingGroup
    ) {
        switch group {
        case .wording:
            previousWordings = []
            nextWordings = []
        case .contentsWording:
            contentsPreviousWordings = []
            contentsNextWordings = []
            firstEpisodeWordings = []
        case .bodyText:
            chapterTitleWordings = []
            chapterHeadingWordings = []
            bodyStartWordings = []
            bodyEndWordings = []
        case .regex:
            regexText = ""
        }
    }

    /// The three actions every frame carries, in the
    /// same order: add from another domain, register
    /// the initial set (initial domains only, while
    /// it can still fill something), and clear (while
    /// the frame holds anything).
    @ViewBuilder
    private func groupActions(
        _ group: NovelDomainSettingGroup
    ) -> some View {
        Button("他のドメインから追加") {
            addingGroup = group
        }
        if canRegisterInitial(group) {
            Button("初期を登録") {
                confirmingInitialGroup = group
            }
        }
        if groupCount(group) > 0 {
            Button("クリア", role: .destructive) {
                confirmingClearGroup = group
            }
        }
    }

    /// Choosing the domain to add one frame from.
    /// Each row says how many entries adding would
    /// actually add; a domain with nothing to add
    /// for this frame cannot be chosen.
    private func addFromDomainSheet(
        _ group: NovelDomainSettingGroup
    ) -> some View {
        NavigationStack {
            List {
                Section {
                    ForEach(
                        sourceDomains, id: \.self
                    ) { sourceDomain in
                        let addable = addableCount(
                            from: sourceDomain,
                            group: group)
                        Button {
                            addFromDomain(
                                sourceDomain,
                                group: group)
                            addingGroup = nil
                        } label: {
                            HStack(spacing: 8) {
                                Text(sourceDomain)
                                Spacer(minLength: 8)
                                Text(addable > 0
                                    ? "\(addable)件追加できます"
                                    : "追加できる分はありません")
                                    .foregroundStyle(
                                        .secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(addable == 0)
                    }
                } footer: {
                    Text("同じ文言・目印・正規表現は除いて追加します。今ある分は消えません。")
                }
            }
            .navigationTitle(
                "\(group.title)を他のドメインから追加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(
                    placement: .cancellationAction
                ) {
                    Button("閉じる") { addingGroup = nil }
                }
            }
        }
    }

    private func initialConfirmationMessage(
        _ group: NovelDomainSettingGroup
    ) -> String {
        switch group {
        case .wording:
            return "空になっている前へ文言・次へ文言に、このドメインの初期文言を登録します。すでに登録されている文言はそのまま残ります。登録したあとは自由に編集できます。"
        case .contentsWording:
            return "空になっている目次前へ文言・目次次へ文言・目次1話目文言に、このドメインの初期文言を登録します。すでに登録されている文言はそのまま残ります。登録したあとは自由に編集できます。"
        case .bodyText:
            return "空になっている話タイトル目印・章見出し目印・本文開始目印・本文終了目印に、このドメインの初期目印を登録します。「抽出できたらページデータを破棄する」と本文抽出までの待ち時間が未設定なら、初期値（破棄するはオン）も登録します。すでに登録されている目印と設定はそのまま残ります。登録したあとは自由に編集できます。"
        case .regex:
            return "小説ページ正規表現に、このドメインの初期の正規表現を登録します。登録したあとは自由に編集できます。"
        }
    }

    private func clearConfirmationMessage(
        _ group: NovelDomainSettingGroup
    ) -> String {
        switch group {
        case .wording:
            return "このドメインの前へ文言と次へ文言を全部空にします。目次文言、本文目印、小説ページ正規表現は消えません。クリアしたあと、初期を登録したり他のドメインから追加したりできます。"
        case .contentsWording:
            return "このドメインの目次前へ文言と目次次へ文言と目次1話目文言を全部空にします。前へ・次へ文言、本文目印、小説ページ正規表現は消えません。クリアしたあと、初期を登録したり他のドメインから追加したりできます。"
        case .bodyText:
            return "このドメインの話タイトル目印・章見出し目印・本文開始目印・本文終了目印を全部空にします。抽出済みの本文テキストと保存ページは消えません。前へ・次へ文言、目次文言、小説ページ正規表現、ふりがな・画像・ページデータの破棄・待ち時間などの本文テキスト設定も消えません。"
        case .regex:
            return "このドメインの小説ページ正規表現を全部空にします。前へ・次へ文言、目次文言、本文目印は消えません。クリアしたあと、初期を登録したり他のドメインから追加したりできます。"
        }
    }

    /// Collapsed-section heading: the title may wrap at
    /// large text sizes, while the count stays on one
    /// line and is never squeezed out.
    @ViewBuilder
    private func collapsibleHeading(
        _ title: String, count: Int
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text("\(count)件")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    /// One direction's wording rows, shared by the
    /// previous and next lists. The topmost row is
    /// judged first; rows move with the up/down
    /// buttons (and by dragging where the form allows
    /// it). The wording is literal text, so "*" and
    /// "\" need no escaping.
    @ViewBuilder
    private func wordingList(
        title: String,
        entries: Binding<[NovelWording]>
    ) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
        ForEach(entries) { entryBinding in
            let entryID = entryBinding.wrappedValue.id
            let index = entries.wrappedValue.firstIndex {
                $0.id == entryID
            } ?? 0
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    TextField("文言", text: entryBinding.text)
                        .autocorrectionDisabled()
                    Button(role: .destructive) {
                        entries.wrappedValue.removeAll {
                            $0.id == entryID
                        }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(
                        "\(title)の文言を削除")
                }
                HStack(spacing: 6) {
                    Picker(
                        "一致の種類",
                        selection: entryBinding.matchKind
                    ) {
                        ForEach(
                            NovelWordingMatchKind.allCases
                        ) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(.primary)
                    Spacer(minLength: 8)
                    Button {
                        entries.wrappedValue.swapAt(
                            index, index - 1)
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .buttonStyle(.borderless)
                    .disabled(index == 0)
                    .accessibilityLabel(
                        "\(title)の文言を上へ")
                    Button {
                        entries.wrappedValue.swapAt(
                            index, index + 1)
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .buttonStyle(.borderless)
                    .disabled(
                        index
                            == entries.wrappedValue.count - 1)
                    .accessibilityLabel(
                        "\(title)の文言を下へ")
                }
            }
        }
        .onMove { offsets, destination in
            entries.wrappedValue.move(
                fromOffsets: offsets,
                toOffset: destination)
        }
        Button {
            entries.wrappedValue.append(
                NovelWording(text: ""))
        } label: {
            Label("\(title)を追加", systemImage: "plus")
        }
        .buttonStyle(.borderless)
    }

    private var initialDialogTitle: String {
        confirmingInitialGroup.map {
            "\($0.title)の初期を登録しますか？"
        } ?? ""
    }

    private var clearDialogTitle: String {
        confirmingClearGroup.map {
            "\($0.title)をクリアしますか？"
        } ?? ""
    }

    private var clearDialogButtonTitle: String {
        confirmingClearGroup.map {
            "\($0.title)をクリア"
        } ?? "クリア"
    }

    @ViewBuilder
    private var loginSection: some View {
        if !registeredSites.isEmpty {
            Section {
                ForEach(Array(registeredSites.prefix(3))) { site in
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
                SettingsExplanationView("ログイン・確認：登録サイトを開いて進められます。Cookieはアプリのブラウザに保存され、更新確認や先取りでも使われます。ここで開いただけでは保存ページや続き位置は変わらず、閉じても自動更新しません。登録サイトが多い場合は先頭3件だけ表示します。")
            }
        }
    }

    @ViewBuilder
    private var displaySection: some View {
        Section {
            Picker(
                "表示切替",
                selection: openingDisplayBinding
            ) {
                ForEach(
                    NovelOpeningDisplay.allCases
                ) { display in
                    Text(display.label)
                        .tag(display.rawValue)
                }
            }
            .tint(.primary)
        } header: {
            Text("表示")
        } footer: {
            SettingsExplanationView("ドメインの表示切替：サイト設定がなければこの表示を使います。サイトごとに表示切替が決められている場合は、サイトの設定が優先します。テキスト表示は画像あり／画像なしから選べます。抽出できていないページは、テキスト表示が選ばれていてもページ表示になります。")
        }
    }

    @ViewBuilder
    private var fetchSection: some View {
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
            SettingsInfoToggleRow(
                label: NovelDomainSettings
                    .textMaterialOnlyFetchName,
                explanation: "テキスト素材とはHTML・画像・SVGのことです。オンのとき、更新確認・先取り・続き位置を辿る取得・目次取得・保存待ちなど画面外の取得では、HTML・画像・SVGだけを取得し、スクリプト・CSS・フォント・動画・音声・その他の通信・ポップアップ・埋め込みHTMLなど、それ以外は取得しません。ページ内のスクリプトも実行しません。手動表示・再読み込み・HTML再取得・「Webページを見る」は今まで通りです。共通部品がないときと、その日最初の保存のときは今までの取得になります。本文や目次リンクが取れなかったとき、ログイン画面と判定したときは、今までの取得で1回取り直します。",
                isOn: textMaterialOnlyFetchBinding)
            if settings.textMaterialOnlyFetch == nil,
               let initialSettings {
                Button("初期を登録") {
                    store.updateSettings { all in
                        var next = all.domainSettings[domain]
                            ?? NovelDomainSettings()
                        if next.textMaterialOnlyFetch == nil {
                            next.textMaterialOnlyFetch =
                                initialSettings
                                .textMaterialOnlyFetch
                        }
                        all.domainSettings[domain] = next
                    }
                }
            }
            Text("前景の更新、裏の全更新、先取りの全部に効きます。1ページ取って次へ行く前に待ちます。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var autoUpdateSection: some View {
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
    }

    @ViewBuilder
    private func prefetchCountPicker(
        _ title: String,
        context: NovelPrefetchContext
    ) -> some View {
        Picker(
            title,
            selection: prefetchCountBinding(context)
        ) {
            Text("0件").tag(0)
            Text("1件").tag(1)
            Text("5件").tag(5)
            Text("10件").tag(10)
            Text("20件").tag(20)
            Text("30件").tag(30)
        }
        .tint(.primary)
    }

    @ViewBuilder
    private var prefetchSection: some View {
        Section("先取り") {
            prefetchCountPicker(
                "バッチの先取り件数", context: .batch)
            prefetchCountPicker(
                "一括更新の先取り件数", context: .bulk)
            prefetchCountPicker(
                "個別更新の先取り件数",
                context: .individual)
            Picker("先取りの基準", selection: binding(\.prefetchBasis)) {
                Text("現在のページ").tag("current")
                Text("保存済みのページ").tag("loaded")
            }
            .tint(.primary)
            SettingsExplanationView("先取り：更新時に次のページを裏で保存します。件数はバッチ・一括更新・個別更新で別々に決められます。現在のページが基準なら現在から先の分だけを保ち、保存済みのページが基準なら更新のたびに増えていきます。")
        }
    }

    @ViewBuilder
    private var wordingSection: some View {
        Section {
            DisclosureGroup(
                isExpanded: $wordingExpanded
            ) {
                wordingList(
                    title: "次へ文言",
                    entries: $nextWordings)
                wordingList(
                    title: "前へ文言",
                    entries: $previousWordings)
                groupActions(.wording)
            } label: {
                collapsibleHeading(
                    "前へ・次へ文言",
                    count: wordingCount)
            }
        } footer: {
            SettingsExplanationView("前へ・次へ文言：本文リンクの判定に使います。文言は上から順に判定し、最初に一致した文言のリンクを使います。一致の種類は完全一致・前方一致・後方一致・部分一致から選べます。文言はそのままの文字として扱うため、「*」も普通の文字です。登録されていない文言では判定しません（rel=\"prev\"／\"next\"は文言より優先します）。サブドメインにもこの設定が引き継がれます。")
        }
    }

    @ViewBuilder
    private var contentsWordingSection: some View {
        Section {
            DisclosureGroup(
                isExpanded:
                    $contentsWordingExpanded
            ) {
                wordingList(
                    title: "目次次へ文言",
                    entries:
                        $contentsNextWordings)
                wordingList(
                    title: "目次前へ文言",
                    entries:
                        $contentsPreviousWordings)
                wordingList(
                    title: "目次1話目文言",
                    entries: $firstEpisodeWordings)
                groupActions(.contentsWording)
            } label: {
                collapsibleHeading(
                    "目次文言",
                    count: contentsWordingCount)
            }
        } footer: {
            SettingsExplanationView("目次文言：目次前へ・次へ文言は目次のページ送りの判定に使います。本文の文言とは別に判定し、リンク先はページ内のリンクをそのまま使います。目次用のリンクが見つからないときは、登録した目次ページの順番で切り替えます。目次1話目文言は、目次ページから1話目を見つける判定に使います。「1話目から読む」のようなリンクの文言・id・classを登録すると、そのリンク先が目次内の並び順より先に1話目として選ばれます。続きを読む・最新話・前回読んだ話のリンクが話一覧より前に出るサイト用です。登録されていないときは目次内の並び順で最初の話が1話目になります。")
        }
    }

    @ViewBuilder
    private var bodyTextSection: some View {
        Section {
            DisclosureGroup(
                isExpanded: $bodyExpanded
            ) {
                wordingList(
                    title: "話タイトル目印",
                    entries: $chapterTitleWordings)
                wordingList(
                    title: "章見出し目印",
                    entries: $chapterHeadingWordings)
                wordingList(
                    title: "本文開始目印",
                    entries: $bodyStartWordings)
                wordingList(
                    title: "本文終了目印",
                    entries: $bodyEndWordings)
                Toggle(
                    "ふりがなを残す",
                    isOn: bodyToggle(
                        get: { settings.keepsFurigana },
                        set: {
                            $0.bodyKeepFurigana = $1
                        }))
                Toggle(
                    "画像を残す",
                    isOn: bodyToggle(
                        get: {
                            settings.keepsBodyImages
                        },
                        set: {
                            $0.bodyKeepImages = $1
                        }))
                Picker(
                    "本文抽出までの待ち時間",
                    selection: bodyWaitBinding) {
                    ForEach(0...10, id: \.self) {
                        seconds in
                        Text("\(seconds)秒")
                            .tag(seconds)
                    }
                }
                .tint(.primary)
                Toggle(
                    "抽出できたらページデータを破棄する",
                    isOn: bodyToggle(
                        get: {
                            settings
                                .discardsPageDataAfterExtraction
                        },
                        set: {
                            $0.bodyDiscardPageData = $1
                        }))
                groupActions(.bodyText)
            } label: {
                collapsibleHeading(
                    "本文テキスト",
                    count: bodyWordingCount)
            }
        } footer: {
            SettingsExplanationView("本文テキスト抽出：目印の範囲を本文として保存します。取得したページはまずページデータとして保存し、本文テキストの抽出はサイトへのアクセスとは別の順番待ちで1話ずつ行います（取得していない他の保存ページは抽出しません）。話タイトル目印の要素を話タイトルとして別に記録し、本文開始目印の要素から本文終了目印の要素の終わりまでを本文テキストとして抽出します。章見出し目印は、保存済みの話の目次で章の見出しをリンクなしで出すための目印です。目次ページを保存したときと、章の最初のページを保存・抽出したときに記録し、目次はその記録だけを見て作ります。見出しが変わったときだけ目次へ追加し、同じ見出しが続く間は追加しません。作品名など本文の範囲の外にあるものは入りません。話タイトルがないページは本文だけになります。目印は要素のid・class・文言のどれかで指定でき、上から順に判定します。本文開始と本文終了の両方が登録されているときだけ抽出します。目印に合わないページは抽出せず、保存ページをそのまま表示します。「画像を残す」がオンのときは、保存データの中にある本文範囲の画像を抽出結果へ保存します（保存データの中にない画像は本文テキストに入らず、取り直しもされません）。「抽出できたらページデータを破棄する」がオンのときは、保存時の抽出だけでなく、手動の「テキスト抽出」・表示時の抽出・ページ表示で読んでいる間の抽出でも、抽出できた時点でページデータを破棄します（抽出したページデータと同じものだと確認できたときだけ破棄し、新しく取得したページデータは消しません）。設定は抽出する時点の最新の設定を使います。抽出に失敗した話はテキスト目次に「抽出失敗」と出て、設定が同じ間は表示時に再試行しません（設定を変えたとき、手動の「テキスト抽出」、新しく取得したときは再試行します）。初期登録4ドメイン（なろう、カクヨム、ベリーズカフェ、アルファポリス）では初期値はオンで、すでに登録されているドメインの設定は自動では変わりません（未設定のときに「初期を登録」を押すとオンになります）。抽出できなかったページのページデータは残ります。画像データが取れていない画像があっても破棄します。残した画像を表示するかは、表示切替（画像あり／画像なし）で決まります。「本文抽出までの待ち時間」は、ページの読み込みが終わってからページデータを保存する前に待つ秒数で、本文が後から読み込まれるサイト用です（初期値は0秒、アルファポリスだけ3秒）。抽出そのものの順番待ちとは別の待ち時間です。")
        }
    }

    @ViewBuilder
    private var regexSection: some View {
        Section {
            DisclosureGroup(
                isExpanded: $regexExpanded
            ) {
                TextEditor(text: $regexText)
                    .frame(minHeight: 70)
                    .font(.subheadline.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                ForEach(
                    invalidRegexPatterns, id: \.self
                ) { pattern in
                    Text("正規表現「\(pattern)」は使えないため、この1件だけ無効です。他の正規表現はそのまま使われます。")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                groupActions(.regex)
            } label: {
                collapsibleHeading(
                    "小説ページ正規表現（1行に1つ）",
                    count: regexCount)
            }
        } footer: {
            SettingsExplanationView("小説ページ正規表現：リンク先を絞り込む条件です。前へ・次へ文言に一致しても、リンク先（パス＋クエリ、またはドメインを含むURL全体）が登録した正規表現のどれにも当たらない候補は飛ばして次を探します。未登録なら絞り込みません。")
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                loginSection
                displaySection
                fetchSection
                autoUpdateSection
                prefetchSection
                wordingSection
                contentsWordingSection
                bodyTextSection
                regexSection
            }
            .onAppear {
                guard !wordingLoaded else { return }
                wordingLoaded = true
                previousWordings = settings.previousWording
                nextWordings = settings.nextWording
                contentsPreviousWordings =
                    settings.contentsPreviousWording
                contentsNextWordings =
                    settings.contentsNextWording
                firstEpisodeWordings =
                    settings.effectiveFirstEpisodeWording
                regexText = settings.episodeRegexPatterns
                    .joined(separator: "\n")
                chapterTitleWordings =
                    settings.effectiveChapterTitleWording
                chapterHeadingWordings =
                    settings.effectiveChapterHeadingWording
                bodyStartWordings =
                    settings.effectiveBodyStartWording
                bodyEndWordings =
                    settings.effectiveBodyEndWording
            }
            .onDisappear { saveWording() }
            .confirmationDialog(
                initialDialogTitle,
                isPresented: Binding(
                    get: { confirmingInitialGroup != nil },
                    set: {
                        if !$0 {
                            confirmingInitialGroup = nil
                        }
                    }),
                titleVisibility: .visible
            ) {
                Button("初期を登録") {
                    if let group = confirmingInitialGroup {
                        registerInitial(group)
                    }
                    confirmingInitialGroup = nil
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text(confirmingInitialGroup.map {
                    initialConfirmationMessage($0)
                } ?? "")
            }
            .confirmationDialog(
                clearDialogTitle,
                isPresented: Binding(
                    get: { confirmingClearGroup != nil },
                    set: {
                        if !$0 {
                            confirmingClearGroup = nil
                        }
                    }),
                titleVisibility: .visible
            ) {
                Button(
                    clearDialogButtonTitle,
                    role: .destructive
                ) {
                    if let group = confirmingClearGroup {
                        clearGroup(group)
                    }
                    confirmingClearGroup = nil
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text(confirmingClearGroup.map {
                    clearConfirmationMessage($0)
                } ?? "")
            }
            .sheet(item: $addingGroup) { group in
                addFromDomainSheet(group)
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

    private var invalidRegexPatterns: [String] {
        regexText.split(separator: "\n").map(String.init)
            .filter {
                !NovelLinkDetector.trimmedWording($0).isEmpty
                    && (try? NSRegularExpression(
                        pattern: NovelLinkDetector
                            .trimmedWording($0))) == nil
            }
            .map { NovelLinkDetector.trimmedWording($0) }
            .reduce(into: [String]()) { result, pattern in
                if !result.contains(pattern) {
                    result.append(pattern)
                }
            }
    }

    private func saveWording() {
        guard wordingLoaded else { return }
        func lines(_ text: String) -> [String] {
            text.split(separator: "\n").map {
                NovelLinkDetector.trimmedWording(String($0))
            }.filter { !$0.isEmpty }
        }
        /// Edited rows as saved: empty rows dropped,
        /// wording text trimmed, order (the priority
        /// order) and match kinds kept as arranged.
        func cleaned(
            _ entries: [NovelWording]
        ) -> [NovelWording] {
            entries.compactMap { entry in
                var entry = entry
                entry.text = entry.trimmedText
                return entry.isEmpty ? nil : entry
            }
        }
        let previous = cleaned(previousWordings)
        let next = cleaned(nextWordings)
        let contentsPrevious =
            cleaned(contentsPreviousWordings)
        let contentsNext = cleaned(contentsNextWordings)
        let firstEpisode = cleaned(firstEpisodeWordings)
        let patterns = lines(regexText)
        let chapterTitle = cleaned(chapterTitleWordings)
        let chapterHeading =
            cleaned(chapterHeadingWordings)
        let bodyStart = cleaned(bodyStartWordings)
        let bodyEnd = cleaned(bodyEndWordings)
        guard previous != settings.previousWording
                || next != settings.nextWording
                || contentsPrevious
                    != settings.contentsPreviousWording
                || contentsNext
                    != settings.contentsNextWording
                || firstEpisode
                    != settings
                        .effectiveFirstEpisodeWording
                || patterns != settings.episodeRegexPatterns
                || chapterTitle
                    != settings.effectiveChapterTitleWording
                || chapterHeading
                    != settings
                        .effectiveChapterHeadingWording
                || bodyStart
                    != settings.effectiveBodyStartWording
                || bodyEnd
                    != settings.effectiveBodyEndWording
        else { return }
        store.updateSettings { all in
            var updated = all.domainSettings[domain]
                ?? NovelDomainSettings()
            updated.previousWording = previous
            updated.nextWording = next
            updated.contentsPreviousWording =
                contentsPrevious
            updated.contentsNextWording = contentsNext
            updated.firstEpisodeWording = firstEpisode
            updated.episodeRegexPatterns = patterns
            updated.chapterTitleWording = chapterTitle
            updated.chapterHeadingWording = chapterHeading
            updated.bodyStartWording = bodyStart
            updated.bodyEndWording = bodyEnd
            all.domainSettings[domain] = updated
        }
    }

    /// Toggle over one optional body-text setting:
    /// reading shows its effective value, writing
    /// records the choice for this domain.
    private func bodyToggle(
        get: @escaping () -> Bool,
        set: @escaping (
            inout NovelDomainSettings, Bool) -> Void
    ) -> Binding<Bool> {
        Binding(
            get: get,
            set: { value in
                store.updateSettings { all in
                    var next = all.domainSettings[domain]
                        ?? NovelDomainSettings()
                    set(&next, value)
                    all.domainSettings[domain] = next
                }
            })
    }

    /// Picker over the optional body wait: reading
    /// shows its effective value (unrecorded = 0),
    /// writing records the choice for this domain.
    private var bodyWaitBinding: Binding<Int> {
        Binding(
            get: {
                settings.effectiveBodyExtractionWaitSeconds
            },
            set: { value in
                store.updateSettings { all in
                    var next = all.domainSettings[domain]
                        ?? NovelDomainSettings()
                    next.bodyExtractionWaitSeconds = value
                    all.domainSettings[domain] = next
                }
            })
    }

    /// Toggle over the optional
    /// text-material-only fetch choice: reading
    /// shows its effective value
    /// (unrecorded = off), writing records the
    /// choice for this domain.
    private var textMaterialOnlyFetchBinding:
        Binding<Bool> {
        Binding(
            get: { settings.excludesNonTextMaterial },
            set: { value in
                store.updateSettings { all in
                    var next = all.domainSettings[domain]
                        ?? NovelDomainSettings()
                    next.textMaterialOnlyFetch = value
                    all.domainSettings[domain] = next
                }
            })
    }

    /// Picker over the optional display switch:
    /// reading shows its effective value (unrecorded
    /// = page display), writing records the choice
    /// for this domain.
    private var openingDisplayBinding: Binding<String> {
        Binding(
            get: {
                settings.openingDisplayValue.rawValue
            },
            set: { value in
                store.updateSettings { all in
                    var next = all.domainSettings[domain]
                        ?? NovelDomainSettings()
                    next.openingDisplay = value
                    all.domainSettings[domain] = next
                }
            })
    }

    /// Picker over one occasion's prefetch count:
    /// reading shows its effective value (bulk and
    /// individual unrecorded = their initials),
    /// writing records the choice for this domain.
    /// The batch count keeps its original key.
    private func prefetchCountBinding(
        _ context: NovelPrefetchContext
    ) -> Binding<Int> {
        Binding(
            get: { settings.prefetchCount(for: context) },
            set: { value in
                store.updateSettings { all in
                    var next = all.domainSettings[domain]
                        ?? NovelDomainSettings()
                    switch context {
                    case .batch:
                        next.prefetchCount = value
                    case .bulk:
                        next.bulkPrefetchCount = value
                    case .individual:
                        next.individualPrefetchCount = value
                    }
                    all.domainSettings[domain] = next
                }
            })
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

/// "前へ・次へ判定を確認": the chosen previous/next
/// links of the page being shown, with reasons, and
/// the link texts that were not candidates. Choosing a
/// text opens the add sheet (wording text and match
/// kind, exact match by default), then registers it
/// as a previous or next wording for the domain.
struct NovelLinkJudgementView: View {
    let item: LinkItem
    @ObservedObject var controller: NovelBrowserController
    // No store observation: this screen reads
    // only the controller's inspection, and the
    // wording addition below writes through the
    // shared store without observing it, so a
    // full update behind it does not redraw it.
    @State private var wordingToAdd: NovelInspectedLink?
    @State private var wordingText = ""
    @State private var matchKind: NovelWordingMatchKind =
        .exact
    @State private var addedMessage: String?

    private var inspection: NovelLinkInspection {
        controller.linkInspection
    }

    var body: some View {
        List {
            Section("選ばれたリンク") {
                judgementRow(
                    title: "前へ",
                    text: inspection.previousText,
                    url: inspection.previousURL,
                    reason: inspection.previousReason,
                    elementID: inspection.previousElementID,
                    elementClass:
                        inspection.previousElementClass)
                judgementRow(
                    title: "次へ",
                    text: inspection.nextText,
                    url: inspection.nextURL,
                    reason: inspection.nextReason,
                    elementID: inspection.nextElementID,
                    elementClass:
                        inspection.nextElementClass)
            }
            if controller.isBrowsingContents
                || inspection.contentsPreviousURL != nil
                || inspection.contentsNextURL != nil {
                Section("選ばれた目次リンク") {
                    judgementRow(
                        title: "目次前へ",
                        text: inspection
                            .contentsPreviousText,
                        url: inspection
                            .contentsPreviousURL,
                        reason: inspection
                            .contentsPreviousReason,
                        elementID: inspection
                            .contentsPreviousElementID,
                        elementClass: inspection
                            .contentsPreviousElementClass)
                    judgementRow(
                        title: "目次次へ",
                        text: inspection.contentsNextText,
                        url: inspection.contentsNextURL,
                        reason: inspection
                            .contentsNextReason,
                        elementID: inspection
                            .contentsNextElementID,
                        elementClass: inspection
                            .contentsNextElementClass)
                }
            }
            Section {
                ForEach(inspection.nonCandidateLinks) { link in
                    Button {
                        wordingText = [link.text, link.label,
                                       link.elementID,
                                       link.elementClass]
                            .first { !$0.isEmpty } ?? ""
                        matchKind = .exact
                        wordingToAdd = link
                    } label: {
                        VStack(
                            alignment: .leading, spacing: 2
                        ) {
                            Text(link.text.isEmpty
                                 && link.label.isEmpty
                                 ? "（文言なし）"
                                 : link.text.isEmpty
                                     ? link.label : link.text)
                                .foregroundStyle(.primary)
                            if !link.label.isEmpty,
                               link.label != link.text {
                                Text("補助文言：\(link.label)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if !link.elementID.isEmpty {
                                Text("id：\(link.elementID)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if !link.elementClass.isEmpty {
                                Text("class：\(link.elementClass)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(link.decision)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(link.url.absoluteString)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
            } header: {
                Text("候補に当たらなかったリンク")
            } footer: {
                Text("文言をタップすると、本文の前へ・次へ文言、または目次の前へ・次へ文言としてドメイン設定へ追加できます。")
            }
            if let addedMessage {
                Section {
                    Text(addedMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("前へ・次へ判定を確認")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await controller.refreshLinkInspection()
        }
        .sheet(item: $wordingToAdd) { _ in
            NavigationStack {
                Form {
                    Section {
                        TextField("文言", text: $wordingText)
                            .autocorrectionDisabled()
                        Picker(
                            "一致の種類",
                            selection: $matchKind
                        ) {
                            ForEach(
                                NovelWordingMatchKind.allCases
                            ) { kind in
                                Text(kind.label).tag(kind)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(.primary)
                    } footer: {
                        Text("このドメインの文言として登録します。文言はそのままの文字として扱うため、「*」も普通の文字です。次にページを開いたときから判定に使われます。")
                    }
                    Section {
                        Button("次へ文言に追加") {
                            add(isNext: true)
                        }
                        .disabled(
                            NovelLinkDetector
                                .trimmedWording(wordingText)
                                .isEmpty)
                        Button("前へ文言に追加") {
                            add(isNext: false)
                        }
                        .disabled(
                            NovelLinkDetector
                                .trimmedWording(wordingText)
                                .isEmpty)
                        Button("目次次へ文言に追加") {
                            add(isNext: true,
                                isContents: true)
                        }
                        .disabled(
                            NovelLinkDetector
                                .trimmedWording(wordingText)
                                .isEmpty)
                        Button("目次前へ文言に追加") {
                            add(isNext: false,
                                isContents: true)
                        }
                        .disabled(
                            NovelLinkDetector
                                .trimmedWording(wordingText)
                                .isEmpty)
                    }
                }
                .navigationTitle("文言を追加")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(
                        placement: .cancellationAction
                    ) {
                        Button("キャンセル") {
                            wordingToAdd = nil
                        }
                    }
                }
            }
        }
    }

    private func add(
        isNext: Bool, isContents: Bool = false
    ) {
        let wording = NovelLinkDetector
            .trimmedWording(wordingText)
        let host = controller.currentPageURL?.host
            ?? item.url?.host
        if NovelStore.shared.addWording(
            wording, isNext: isNext,
            isContents: isContents,
            matchKind: matchKind, forHost: host) {
            addedMessage = "「\(wording)」を\(isContents ? "目次" : "")\(isNext ? "次へ" : "前へ")文言（\(matchKind.label)）に追加しました。"
        } else {
            addedMessage = "追加できませんでした。小説ドメインに登録されているサイトで開いてください。"
        }
        wordingToAdd = nil
    }

    @ViewBuilder
    private func judgementRow(
        title: String, text: String?, url: URL?,
        reason: String?, elementID: String?,
        elementClass: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            if let url {
                Text(text?.isEmpty == false
                     ? text ?? "" : "（文言なし）")
                Text(reason ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let elementID, !elementID.isEmpty {
                    Text("id：\(elementID)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let elementClass,
                   !elementClass.isEmpty {
                    Text("class：\(elementClass)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(url.absoluteString)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text("見つかりませんでした")
                    .foregroundStyle(.secondary)
            }
        }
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
              ShareSiteStore.isSupportedScheme(url)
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
        let url = navigationAction.request.url
        decisionHandler(
            url.map(ShareSiteStore.isSupportedScheme)
                == true
                || url?.scheme?.lowercased() == "about"
                ? .allow : .cancel)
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
           ShareSiteStore.isSupportedScheme(url) {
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
