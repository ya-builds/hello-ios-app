import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WebKit
import UserNotifications
import Network
import WidgetKit

/// One long explanation on a settings screen:
/// its first line stays visible and a tap expands
/// the whole text, so settings screens stay
/// compact without hiding what the explanation
/// is about behind a bare "説明" row. Every
/// settings screen uses this one component for
/// its long explanations instead of showing them
/// all the time or growing its own open/close
/// row. Short one-to-two-line notes stay as plain
/// text beside their setting.
struct SettingsExplanationView: View {
    let text: String
    @State private var expanded = false

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Button {
            withAnimation { expanded.toggle() }
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(expanded ? nil : 1)
                    .truncationMode(.tail)
                    .fixedSize(
                        horizontal: false,
                        vertical: true)
                Spacer(minLength: 8)
                Image(
                    systemName: expanded
                        ? "chevron.up"
                        : "chevron.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            expanded ? "説明を隠す" : "説明を表示する")
    }
}

struct LinkItem: Identifiable, Codable, Equatable {
    var id: UUID
    var title: String
    var urlString: String
    var isPinned: Bool
    var lastOpenedAt: Date?
    var category: String?
    var tags: [String]?
    var checkTiming: String?
    var lastCheckedAt: Date?
    var pageZoom: Double?
    var memo: String?
    var isLinkBroken: Bool?
    var createdAt: Date?
    var isArchived: Bool?
    var doneAt: Date?
    var skippedAt: Date?
    var isOptional: Bool?
    var isUpdateExcluded: Bool?
    /// Optional daily start time for an individual start/completion
    /// notification chain. Nil means no site-specific notification.
    var startHour: Int?
    var startMinute: Int?
    /// Optional estimate in minutes, counted from the actual start tap.
    var estimateMinutes: Int?
    /// When the user pressed start for the current logical day.
    var startedAt: Date?
    /// Previous actual duration in seconds. Never changes the estimate.
    var lastActualSeconds: Int?
    /// Saved-page deletion scope: nil/never (default), all, read.
    var savedPageDeleteMode: String?
    /// Set only while a deletion can still be undone. The site
    /// is hidden everywhere; after this moment the site, its
    /// novel position / episode list and its saved pages are
    /// removed together. Older backups have no such field.
    var deletionPendingAt: Date? = nil
    /// Logical day the site was finished on, fixed at that
    /// moment so changing the day boundary never reclassifies
    /// the completion (or pays its point again under a new
    /// day key). Optional for older data.
    var doneLogicalDay: Date? = nil
    /// Novel table-of-contents URLs, registered in
    /// addition to `urlString`, in the order the user
    /// added them (目次1・2・3ページ目). `urlString`
    /// itself is the base page URL (the first page at
    /// registration); contents pages are only for
    /// viewing. Nil in older data.
    var contentsURLStrings: [String]? = nil
    /// The first contents URL, kept in step with
    /// `contentsURLStrings` so data written by this
    /// version still carries the single-URL form older
    /// backups and older versions read. Older data has
    /// only this field; it is read as a one-page list.
    var contentsURLString: String? = nil
    /// Which episode the base page (`urlString`) is.
    /// Nil means the first episode / unknown, counted
    /// from the base page. Nil in older data.
    var baseEpisode: Int? = nil
    /// The older per-site 「画像を表示する」
    /// choice. Image visibility now lives in the
    /// opening-display choice (画像あり／画像なし),
    /// so nothing sets this any more; a recorded
    /// off is still read, and keeps images hidden
    /// until the site's opening display is chosen
    /// explicitly, which clears it. Nil means the
    /// older choice never hid images.
    var novelShowImages: Bool? = nil
    /// ページが保存してある場合は再取得しない, for
    /// every site, novel or not. Nil (older data,
    /// older backups, a site never toggled) means on,
    /// the initial value, like `novelShowImages`;
    /// nothing writes the default back into existing
    /// sites. Only an explicit off is stored as false.
    var skipRefetchIfSaved: Bool? = nil
    /// Display this site opens in, as a
    /// NovelOpeningDisplay raw value ("page" /
    /// "text"). Nil (older data, older backups, a
    /// site never set) means follow the domain's
    /// default; nothing writes that state back
    /// into existing sites. A recorded choice wins
    /// over the domain default.
    var novelOpeningDisplay: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, title, urlString, isPinned, lastOpenedAt, category,
             tags, checkTiming, lastCheckedAt, pageZoom, memo,
             isLinkBroken, createdAt, isArchived, doneAt, skippedAt,
             isOptional, isUpdateExcluded, startHour, startMinute,
             estimateMinutes, startedAt, lastActualSeconds,
             savedPageDeleteMode, deletionPendingAt, doneLogicalDay,
             contentsURLStrings, contentsURLString, baseEpisode,
             novelShowImages, skipRefetchIfSaved,
             novelOpeningDisplay
    }

    init(id: UUID = UUID(), title: String, urlString: String, isPinned: Bool = false, lastOpenedAt: Date? = nil, category: String? = "勉強", tags: [String]? = nil, checkTiming: String? = nil, lastCheckedAt: Date? = nil, pageZoom: Double? = nil, memo: String? = nil, isLinkBroken: Bool? = nil, createdAt: Date? = nil, isArchived: Bool? = nil, doneAt: Date? = nil, skippedAt: Date? = nil, isOptional: Bool? = nil, isUpdateExcluded: Bool? = nil, startHour: Int? = nil, startMinute: Int? = nil, estimateMinutes: Int? = nil, startedAt: Date? = nil, lastActualSeconds: Int? = nil, savedPageDeleteMode: String? = nil, deletionPendingAt: Date? = nil, doneLogicalDay: Date? = nil, contentsURLString: String? = nil, baseEpisode: Int? = nil, contentsURLStrings: [String]? = nil, novelShowImages: Bool? = nil, skipRefetchIfSaved: Bool? = nil, novelOpeningDisplay: String? = nil) {
        self.id = id
        self.title = title
        self.urlString = urlString
        self.isPinned = isPinned
        self.lastOpenedAt = lastOpenedAt
        self.category = category
        self.tags = tags
        self.checkTiming = checkTiming
        self.lastCheckedAt = lastCheckedAt
        self.pageZoom = pageZoom
        self.memo = memo
        self.isLinkBroken = isLinkBroken
        self.createdAt = createdAt
        self.isArchived = isArchived
        self.doneAt = doneAt
        self.skippedAt = skippedAt
        self.isOptional = isOptional
        self.isUpdateExcluded = isUpdateExcluded
        self.startHour = startHour.map { min(max($0, 0), 23) }
        self.startMinute = startMinute.map { min(max($0, 0), 59) }
        self.estimateMinutes = estimateMinutes.map { min(max($0, 1), 1440) }
        self.startedAt = startedAt
        self.lastActualSeconds = lastActualSeconds
        self.savedPageDeleteMode = savedPageDeleteMode
        self.deletionPendingAt = deletionPendingAt
        self.doneLogicalDay = doneLogicalDay
        self.contentsURLStrings = contentsURLStrings
        self.contentsURLString = contentsURLString
        self.baseEpisode = baseEpisode
        self.novelShowImages = novelShowImages
        self.skipRefetchIfSaved = skipRefetchIfSaved
        self.novelOpeningDisplay = novelOpeningDisplay
        // Keep the list and the single-URL form in step
        // whichever one the caller supplied.
        setContentsURLStrings(registeredContentsURLStrings)
    }

    var tagNames: [String] {
        let source = tags ?? [category ?? ""]
        var result: [String] = []
        for tag in source {
            let value = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty, !result.contains(value) { result.append(value) }
        }
        return result
    }

    var categoryName: String { tagNames.first ?? "未分類" }
    var isDoneToday: Bool { doneAt.map { DayBoundary.isSameLogicalDay($0, Date()) } ?? false }
    var isSkippedToday: Bool { skippedAt.map { DayBoundary.isSameLogicalDay($0, Date()) } ?? false }
    var isOptionalSite: Bool { isOptional == true }
    var savedPageDeleteScope: String {
        savedPageDeleteMode == "read" || savedPageDeleteMode == "all"
            ? savedPageDeleteMode! : "never"
    }
    var isUpdateExcludedSite: Bool { isUpdateExcluded == true }
    /// ページが保存してある場合は再取得しない:
    /// on unless this site turned it off.
    var skipsRefetchIfSaved: Bool {
        skipRefetchIfSaved ?? true
    }
    /// The site's display-switch choice as the
    /// menu picker shows it: "domain" while the
    /// site follows its domain's default (nothing
    /// recorded, or an unreadable value), otherwise
    /// the recorded display's raw value.
    var novelOpeningDisplayChoice: String {
        novelOpeningDisplay.flatMap {
            NovelOpeningDisplay(rawValue: $0)?.rawValue
        } ?? "domain"
    }
    var hasStartTime: Bool { startHour != nil && startMinute != nil }
    var startTimeText: String? {
        guard let startHour, let startMinute else { return nil }
        return String(format: "%d:%02d", startHour, startMinute)
    }
    /// The scheduled start moment on a logical day, for the
    /// widget snapshot's time display and overdue colour.
    func scheduledStart(on logicalDay: Date,
                        boundary: DayBoundary) -> Date? {
        guard let startHour, let startMinute else { return nil }
        return boundary.notificationStart(
            scheduledDay: logicalDay,
            hour: startHour, minute: startMinute)
    }
    var isStartedToday: Bool {
        startedAt.map { DayBoundary.isSameLogicalDay($0, Date()) } ?? false
    }
    var timingSummaryText: String? {
        var parts: [String] = []
        if let startTimeText { parts.append(startTimeText) }
        if let estimateMinutes { parts.append("目安\(estimateMinutes)分") }
        if let lastActualSeconds { parts.append("前回\(actualDurationText(lastActualSeconds))") }
        if isStartedToday, let startedAt {
            parts.append("開始中 " + startedAt.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
        }
        return parts.isEmpty ? nil : parts.joined(separator: "・")
    }

    var url: URL? { URL(string: urlString) }
    var host: String { url?.host ?? urlString }
    /// Registered contents URLs in order. The list wins
    /// when present; older data with only the single
    /// `contentsURLString` reads as a one-page list.
    /// Blank entries never count.
    var registeredContentsURLStrings: [String] {
        let list = (contentsURLStrings ?? [])
            .map { $0.trimmingCharacters(
                in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !list.isEmpty { return list }
        if contentsURLStrings != nil { return [] }
        if let single = contentsURLString?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !single.isEmpty {
            return [single]
        }
        return []
    }
    var contentsURLs: [URL] {
        registeredContentsURLStrings.compactMap {
            URL(string: $0)
        }
    }
    /// Sets the contents list and the single-URL form
    /// together, so the two never disagree.
    mutating func setContentsURLStrings(
        _ values: [String]
    ) {
        let cleaned = values
            .map { $0.trimmingCharacters(
                in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        contentsURLStrings = cleaned.isEmpty ? nil : cleaned
        contentsURLString = cleaned.first
    }
    var initials: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("IPA") { return "PM" }
        return String(trimmed.prefix(1)).isEmpty ? "?" : String(trimmed.prefix(1))
    }
}

/// Tolerant decode: a missing or mistyped field falls back to
/// its initial value for that field only, so an old backup (or
/// one with a broken entry) still loads everything else. The
/// labels are recorded for the restore preview.
extension LinkItem {
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.tolerant(UUID.self, forKey: .id,
                                default: UUID(), label: "サイトの識別子")
        title = container.tolerant(String.self, forKey: .title,
                                   default: "", label: "サイトの名前")
        urlString = container.tolerant(String.self, forKey: .urlString,
                                       default: "", label: "サイトのURL")
        isPinned = container.tolerant(Bool.self, forKey: .isPinned,
                                      default: false, label: "ピン留め")
        lastOpenedAt = container.tolerantOptional(
            Date.self, forKey: .lastOpenedAt, label: "最後に開いた日時")
        category = container.tolerantOptional(
            String.self, forKey: .category, label: "サイトのタグ")
        tags = container.tolerantOptionalArray(
            String.self, forKey: .tags, label: "サイトのタグ")
        checkTiming = container.tolerantOptional(
            String.self, forKey: .checkTiming,
            label: "サイトごとの" + AppSettings.label(.checkTiming))
        lastCheckedAt = container.tolerantOptional(
            Date.self, forKey: .lastCheckedAt, label: "最後に確認した日時")
        pageZoom = container.tolerantOptional(
            Double.self, forKey: .pageZoom,
            label: "サイトごとのページ拡大率")
        memo = container.tolerantOptional(
            String.self, forKey: .memo, label: "サイトのメモ")
        isLinkBroken = container.tolerantOptional(
            Bool.self, forKey: .isLinkBroken, label: "リンク切れの印")
        createdAt = container.tolerantOptional(
            Date.self, forKey: .createdAt, label: "サイトの登録日時")
        isArchived = container.tolerantOptional(
            Bool.self, forKey: .isArchived, label: "アーカイブ")
        doneAt = container.tolerantOptional(
            Date.self, forKey: .doneAt, label: "済みにした日時")
        skippedAt = container.tolerantOptional(
            Date.self, forKey: .skippedAt,
            label: "今日はやらないにした日時")
        isOptional = container.tolerantOptional(
            Bool.self, forKey: .isOptional, label: "任意サイト")
        isUpdateExcluded = container.tolerantOptional(
            Bool.self, forKey: .isUpdateExcluded, label: "更新対象外")
        startHour = container.tolerantOptionalInt(
            forKey: .startHour,
            label: "サイトの開始時刻（時）", range: 0...23)
        startMinute = container.tolerantOptionalInt(
            forKey: .startMinute,
            label: "サイトの開始時刻（分）", range: 0...59)
        estimateMinutes = container.tolerantOptionalInt(
            forKey: .estimateMinutes, label: "サイトの目安時間",
            range: 1...1440)
        startedAt = container.tolerantOptional(
            Date.self, forKey: .startedAt, label: "サイトの開始日時")
        lastActualSeconds = container.tolerantOptional(
            Int.self, forKey: .lastActualSeconds,
            label: "サイトの前回の実際時間")
        savedPageDeleteMode = container.tolerantOptional(
            String.self, forKey: .savedPageDeleteMode,
            label: "保存ページの消し方")
        deletionPendingAt = container.tolerantOptional(
            Date.self, forKey: .deletionPendingAt,
            label: "サイトの削除待ち日時", recordMissing: false)
        doneLogicalDay = container.tolerantOptional(
            Date.self, forKey: .doneLogicalDay,
            label: "サイトの済んだ日", recordMissing: false)
        contentsURLStrings = container.tolerantOptionalArray(
            String.self, forKey: .contentsURLStrings,
            label: "小説の目次URL一覧", recordMissing: false)
        contentsURLString = container.tolerantOptional(
            String.self, forKey: .contentsURLString,
            label: "小説の目次URL", recordMissing: false)
        baseEpisode = container.tolerantOptional(
            Int.self, forKey: .baseEpisode,
            label: "基準ページが何話目か", recordMissing: false)
        novelShowImages = container.tolerantOptional(
            Bool.self, forKey: .novelShowImages,
            label: "小説本文テキストの画像表示",
            recordMissing: false)
        skipRefetchIfSaved = container.tolerantOptional(
            Bool.self, forKey: .skipRefetchIfSaved,
            label: "ページが保存してある場合は再取得しない",
            recordMissing: false)
        novelOpeningDisplay = container.tolerantOptional(
            String.self, forKey: .novelOpeningDisplay,
            label: "小説の表示切替",
            recordMissing: false)
        if let novelOpeningDisplay,
           NovelOpeningDisplay(
               rawValue: novelOpeningDisplay) == nil {
            decoder.decodeIssues?.recordUnreadable(
                "小説の表示切替")
            self.novelOpeningDisplay = nil
        }
        // An old backup carries only the single URL: it
        // becomes a one-page list. A new backup's list
        // wins and the single form follows its head.
        setContentsURLStrings(registeredContentsURLStrings)
    }
}

func actualDurationText(_ seconds: Int) -> String {
    let value = max(0, seconds)
    if value < 60 { return "\(value)秒" }
    if value % 60 == 0 { return "\(value / 60)分" }
    return "\(value / 60)分\(value % 60)秒"
}

/// 取得条件, for the whole app and per site alike. The
/// choices and their order are defined once in AppSettings;
/// the cases here keep the same order.
enum CheckTiming: String, Codable, CaseIterable, Identifiable {
    case always, wifiOnly, cache, manual
    var id: String { rawValue }
    var label: String {
        AppSettings.choiceLabel(.checkTiming, value: rawValue)
            ?? rawValue
    }
}

/// How a network check is counted in the update result. Only an
/// explicit 304 from a conditional request counts as cache; everything
/// else (200, no stored validator, errors) counts as a fresh fetch.
enum SequenceAction {
    case done, skipped, later, end, paused
}

enum CheckFetchKind {
    case fresh, cache
}

/// Stores each site's last ETag / Last-Modified on-device and asks the
/// server with a small conditional request whether the page changed.
/// WKWebView's own main-frame status always looked like 200 even when
/// the cache was kept, so it is not used for this judgement.
@MainActor
enum CheckValidatorStore {
    private struct Record: Codable {
        var url: String
        var etag: String?
        var lastModified: String?
    }

    private static let key = "pocketLink.checkValidators.v1"
    // Serializes every read-modify-write of the stored validators so
    // simultaneous checks cannot overwrite each other's records.
    private static let lock = NSLock()

    private static func load() -> [String: Record] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    private static func loadLocked() -> [String: Record] {
        StoredJSON.load(
            [String: Record].self, key: key,
            defaults: .standard) ?? [:]
    }

    private static func saveLocked(_ records: [String: Record]) {
        StoredJSON.save(records, key: key, defaults: .standard)
    }

    static func check(itemID: UUID, url: URL, mode: UpdateMode = .screen) async -> CheckFetchKind {
        let timeout = TimeInterval(TimeoutSettingsStore.parameters(for: mode).updateCheckSeconds)
        let stored = load()[itemID.uuidString]
        let validator = (stored?.url == url.absoluteString) ? stored : nil
        guard let http = await conditionalCheck(url: url, validator: validator, includeETag: true, timeout: timeout) else { return .fresh }
        if http.statusCode == 304 {
            // Explicitly unchanged. Refresh the stored validator if the
            // response carries newer header values.
            update(itemID: itemID, url: url, http: http, keepExistingIfNoHeaders: true)
            return .cache
        }
        // Some servers (e.g. GitHub Pages) return an ETag that varies
        // between edge copies, so If-None-Match can miss even when the
        // page is unchanged. Retry once with Last-Modified only.
        if validator?.etag != nil, validator?.lastModified != nil,
           let retry = await conditionalCheck(url: url, validator: validator, includeETag: false, timeout: timeout) {
            if retry.statusCode == 304 {
                update(itemID: itemID, url: url, http: retry, keepExistingIfNoHeaders: true)
                return .cache
            }
            update(itemID: itemID, url: url, http: retry, keepExistingIfNoHeaders: false)
            return .fresh
        }
        update(itemID: itemID, url: url, http: http, keepExistingIfNoHeaders: false)
        return .fresh
    }

    /// The conditional request itself is the shared
    /// one (`NovelUnchangedCheck.conditionalResponse`):
    /// HEAD first, GET when HEAD is refused. Only the
    /// stored-validator bookkeeping above and below is
    /// this store's own.
    private static func conditionalCheck(url: URL, validator: Record?, includeETag: Bool, timeout: TimeInterval) async -> HTTPURLResponse? {
        await NovelUnchangedCheck.conditionalResponse(
            url: url, etag: validator?.etag,
            lastModified: validator?.lastModified,
            includeETag: includeETag, timeout: timeout)
    }

    private static func update(itemID: UUID, url: URL, http: HTTPURLResponse, keepExistingIfNoHeaders: Bool) {
        let etag = http.value(forHTTPHeaderField: "ETag")
        let lastModified = http.value(forHTTPHeaderField: "Last-Modified")
        lock.lock()
        defer { lock.unlock() }
        var records = loadLocked()
        if etag == nil && lastModified == nil {
            if !keepExistingIfNoHeaders {
                records[itemID.uuidString] = nil
                saveLocked(records)
            }
            return
        }
        records[itemID.uuidString] = Record(url: url.absoluteString, etag: etag, lastModified: lastModified)
        saveLocked(records)
    }
}

enum TagColor: String, CaseIterable {
    case blue, green, orange, pink, purple, gray
    var label: String {
        switch self {
        case .blue: return "青"
        case .green: return "緑"
        case .orange: return "オレンジ"
        case .pink: return "ピンク"
        case .purple: return "紫"
        case .gray: return "グレー"
        }
    }
    var color: Color {
        switch self {
        case .blue: return .blue
        case .green: return .green
        case .orange: return .orange
        case .pink: return .pink
        case .purple: return .purple
        case .gray: return .gray
        }
    }
}

struct DayRecord: Codable, Equatable {
    var doneCount: Int
    var targetCount: Int
    var hasSkipped: Bool
    /// The day's one-line note (「今日の一言」). Optional so older
    /// records and backups still decode; missing means no note.
    var memo: String? = nil
    var bonusCount: Int? = nil
    /// File name of the day's one photo in DailyNotePhotoStore, if
    /// any. Optional so older records and backups still decode;
    /// missing means no photo. The photo data itself travels with
    /// a combined backup in `dailyNotePhotoDataByDayKey`.
    var dailyPhotoFileName: String? = nil
    /// Tasks that ended as 期限切れ that day, kept apart from
    /// completed and 「今日はやらない」. Optional so older records
    /// and backups still decode.
    var expiredCount: Int? = nil
    /// 「今日はやらない」 count, so all-finished (stamp /
    /// bonus) can be judged from the record alone. Optional
    /// for older records.
    var skippedCount: Int? = nil

    /// Every target finished (done, skipped or expired),
    /// with at least one target: the stamp / all-done bonus
    /// state, judged by state alone.
    var isAllFinished: Bool {
        targetCount > 0
            && doneCount + (skippedCount ?? 0)
                + (expiredCount ?? 0) >= targetCount
    }

    var hasDailyNote: Bool {
        !(memo ?? "").isEmpty || dailyPhotoFileName != nil
    }

    enum CodingKeys: String, CodingKey {
        case doneCount, targetCount, hasSkipped, memo, bonusCount,
             dailyPhotoFileName, expiredCount, skippedCount
    }
}

/// Tolerant decode, like LinkItem above.
extension DayRecord {
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        doneCount = container.tolerantInt(
            forKey: .doneCount, default: 0, label: "済んだ数",
            range: 0...Int.max)
        targetCount = container.tolerantInt(
            forKey: .targetCount, default: 0, label: "対象の数",
            range: 0...Int.max)
        hasSkipped = container.tolerant(
            Bool.self, forKey: .hasSkipped, default: false,
            label: "今日はやらないにしたかどうか")
        memo = container.tolerantOptional(
            String.self, forKey: .memo, label: "今日の一言")
        bonusCount = container.tolerantOptionalInt(
            forKey: .bonusCount, label: "任意サイトの済んだ数",
            range: 0...Int.max)
        dailyPhotoFileName = container.tolerantOptional(
            String.self, forKey: .dailyPhotoFileName,
            label: "今日の一言の写真")
        expiredCount = container.tolerantOptionalInt(
            forKey: .expiredCount, label: "期限切れの数",
            range: 0...Int.max)
        skippedCount = container.tolerantOptionalInt(
            forKey: .skippedCount, label: "今日はやらないの数",
            range: 0...Int.max)
    }
}

/// The one place that recomputes day records for "today" (and the
/// expired counts of past days). The screen, the manual 全部 export
/// and the automatic backup all go through here, so a backup made
/// in the background carries the same records as one made by hand.
enum DayRecordRefresher {
    static func dayKey(forLogicalDay logicalDay: Date) -> String {
        DayTypeCalendar.dayKey(
            for: Calendar.current.startOfDay(for: logicalDay))
    }

    static func refreshed(
        existing: [String: DayRecord],
        items: [LinkItem],
        taskCards: [TaskCardData],
        occurrences: [TaskOccurrence],
        badgeTags: BadgeTargetScope,
        now: Date = Date()
    ) -> [String: DayRecord] {
        func inScope(_ item: LinkItem) -> Bool {
            badgeTags.includes(tags: item.tagNames)
        }
        let targets = items.filter {
            $0.isArchived != true && !$0.isOptionalSite && inScope($0)
        }
        let optionalTargets = items.filter {
            $0.isArchived != true && $0.isOptionalSite && inScope($0)
        }
        let taskTargets = taskCards.filter {
            badgeTags.includes(tag: $0.effective.tag)
        }
        let logicalToday = DayBoundary.logicalDate(for: now)
        let key = dayKey(forLogicalDay: logicalToday)
        var records = existing
        records[key] = DayRecord(
            doneCount: targets.filter(\.isDoneToday).count
                + taskTargets.filter {
                    $0.isCompleted
                        && $0.occurrence.pausedCompletion != true
                }.count,
            targetCount: targets.count + taskTargets.count,
            hasSkipped: targets.contains(where: \.isSkippedToday)
                || taskTargets.contains(where: \.isSkipped),
            memo: existing[key]?.memo,
            bonusCount: optionalTargets.filter(\.isDoneToday).count,
            dailyPhotoFileName: existing[key]?.dailyPhotoFileName,
            expiredCount: occurrences.filter {
                $0.status == .expired && $0.effectiveDay == logicalToday
            }.count,
            skippedCount: targets.filter(\.isSkippedToday).count
                + taskTargets.filter(\.isSkipped).count
        )
        // Expiry is often only noticed on a later launch, so the
        // expired count of past days is recomputed from the
        // occurrences themselves.
        var expiredByDay: [String: Int] = [:]
        for occurrence in occurrences where occurrence.status == .expired {
            expiredByDay[dayKey(forLogicalDay: occurrence.effectiveDay),
                         default: 0] += 1
        }
        for (dayKey, count) in expiredByDay where dayKey != key {
            if var past = records[dayKey], past.expiredCount != count {
                past.expiredCount = count
                records[dayKey] = past
            }
        }
        return records
    }
}

extension CoreDatabase {
    /// Deleted tag rows, for backup export and for reviving a
    /// tag's presentation when its name is recreated. Nil when
    /// the database cannot be read, so callers never record
    /// "there were none" for a database they could not see;
    /// an empty array is a read database with no deleted tags.
    static func deletedTagsFromSnapshot() -> [CoreTagRecord]? {
        loadDeletedTags()
    }
}

@MainActor
extension NovelStore {
    /// Re-reads reading positions and episode lists from the
    /// database when the in-memory copy may predate it: the
    /// shared store can be created before the database exists
    /// (a background entrance, the startup gate) or while a
    /// contradiction protects the novel unit, and a later
    /// restore / migration then puts novel data in the
    /// database behind its back. Without this, the next
    /// position save would write the stale copy over it.
    /// Skipped while the novel unit is protected (the
    /// in-memory copy is then the only writable one, and the
    /// database copy must not be touched) and when the
    /// novel tables cannot be read, so an unreadable
    /// database is never "synced" as empty. The reload
    /// itself is `NovelStore.reloadFromDatabase()`, which
    /// reads only the novel tables.
    func resyncFromDatabaseIfReadable() {
        guard !StartupGuard.isProtected("novel") else { return }
        reloadFromDatabase()
    }
}

@MainActor
final class LinkStore: ObservableObject {
    /// Centre data (sites, tags, tag colours / visibility and
    /// the tag display order) lives in SQLite through
    /// `CoreDatabase`. Every mutation funnels into `save()`,
    /// which writes the whole link data in one transaction;
    /// multi-step mutations use `performBatch` so they save
    /// once, never half-way.
    @Published var items: [LinkItem] = [] {
        didSet { save() }
    }
    /// Sites the user deleted whose undo moment has not passed
    /// yet. They are hidden everywhere; once the moment passes
    /// `CoreDatabase.finalizeExpiredSiteDeletions` removes the
    /// site, its novel position and its saved pages together.
    /// This survives an app restart, so a deletion is never
    /// forgotten half-way.
    @Published var deletionPendingItems: [LinkItem] = [] {
        didSet { save() }
    }
    @Published var categories: [String] = ["勉強", "ゲーム", "ナレッジ"] {
        didSet { save() }
    }
    @Published var tagColors: [String: String] = [:] {
        didSet { save() }
    }
    /// Tags kept out of the tag selection row at the top of the list.
    /// They still exist everywhere else (tag settings, site/task
    /// editing). Missing from this set means "show", so existing tags
    /// and older backups show by default.
    @Published var hiddenFromTagBarTags: Set<String> = [] {
        didSet { save() }
    }
    /// Tags switched off for 「すべて」: entries carrying one
    /// are left out of the 「すべて」 list (and search, widget
    /// 「すべて」, Watch and Live Activity) but still show
    /// under the tag itself. Missing means included, so
    /// existing tags and older backups are included.
    @Published var excludedFromAllTags: Set<String> = [] {
        didSet { save() }
    }
    /// Tag display order including the pseudo tags すべて / なし,
    /// as stored in the database. Readers reconcile it against
    /// `categories` (missing tags take their default position).
    @Published var displayOrder: [String] = [] {
        didSet { save() }
    }

    /// Presentation of deleted tags, remembered so recreating a
    /// tag with the same name revives its colour and tag-bar
    /// visibility together with the tag row itself.
    private var deletedTagPresentation:
        [String: (color: String?, hidden: Bool,
                  excludedFromAll: Bool)] = [:]
    private var saveSuppressionCount = 0

    init() {
        let data = CoreDatabase.loadLinkData()
        if data.hasData {
            items = data.items
            deletionPendingItems = data.deletionPendingItems
            categories = data.categories
            tagColors = data.tagColors
            hiddenFromTagBarTags = data.hiddenFromTagBarTags
            excludedFromAllTags = data.excludedFromAllTags
            displayOrder = data.displayOrder
            if let deletedTags =
                CoreDatabase.deletedTagsFromSnapshot() {
                for tag in deletedTags {
                    deletedTagPresentation[tag.name] = (
                        color: tag.color,
                        hidden: tag.hiddenFromTagBar,
                        excludedFromAll: !tag.isIncludedInAll)
                }
            }
        }
        // Initial sites are inserted only from the startup
        // confirmation (or 設定 -> データ), never silently here:
        // a missing/unreadable database must not be overwritten
        // with the initial sites, and orphaned saved pages are
        // left for お掃除確認 instead of being pruned at launch.
    }

    nonisolated static let defaults: [LinkItem] = [
        LinkItem(title: "IPA過去問 PM・DB", urlString: "https://ya-builds.github.io/study-sites/ipa/"),
        LinkItem(title: "共通テスト朝トレ 10教科", urlString: "https://ya-builds.github.io/study-sites/kyotsu/"),
        LinkItem(title: "暗記カード", urlString: "https://ya-builds.github.io/study-sites/anki/"),
        LinkItem(title: "英作文練習", urlString: "https://ya-builds.github.io/study-sites/eisakubun/")
    ] + extraDefaults + gameDefaults + knowledgeDefaults + untaggedDefaults

    nonisolated static let extraDefaults: [LinkItem] = [
        LinkItem(title: "時事クイズ", urlString: "https://ya-builds.github.io/study-sites/jiji/", category: "勉強", tags: ["勉強"]),
        LinkItem(title: "毎日雑学", urlString: "https://ya-builds.github.io/study-sites/zatsugaku/", category: "勉強", tags: ["勉強"], isOptional: true),
        LinkItem(title: "ことわざ・四字熟語", urlString: "https://ya-builds.github.io/study-sites/kotowaza/", category: "勉強", tags: ["勉強"], isOptional: true)
    ]

    nonisolated static let gameDefaults: [LinkItem] = [
        LinkItem(title: "お絵かきロジック宝探しハウス2", urlString: "https://ya-builds.github.io/study-sites/reward-house/", category: "ゲーム", tags: ["ゲーム"], isOptional: true),
        LinkItem(title: "カラーお絵かきロジック", urlString: "https://ya-builds.github.io/study-sites/picross/", category: "ゲーム", tags: ["ゲーム"], isOptional: true)
    ]

    nonisolated static let knowledgeDefaults: [LinkItem] = [
        LinkItem(title: "活用術ナレッジ", urlString: "https://ya-builds.github.io/study-sites/knowledge/", category: "ナレッジ", tags: ["ナレッジ"], isOptional: true)
    ]

    /// Optional sites with no tag. Tag-less items are stored the
    /// same way the editor saves them: category nil, tags empty,
    /// which the list shows under 「なし」.
    nonisolated static let untaggedDefaults: [LinkItem] = [
        LinkItem(title: "シンプル家計簿", urlString: "https://ya-builds.github.io/study-sites/kakeibo/", category: nil, tags: [], isOptional: true),
        LinkItem(title: "座りっぱなし3分ストレッチ", urlString: "https://ya-builds.github.io/study-sites/stretch/", category: nil, tags: [], isOptional: true)
    ]

    var sortedItems: [LinkItem] {
        items.enumerated().sorted { lhs, rhs in
            if lhs.element.isPinned != rhs.element.isPinned {
                return lhs.element.isPinned && !rhs.element.isPinned
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    // MARK: Persistence

    func currentLinkData() -> CoreLinkData {
        CoreLinkData(
            items: items,
            deletionPendingItems: deletionPendingItems,
            categories: categories,
            tagColors: tagColors,
            hiddenFromTagBarTags: hiddenFromTagBarTags,
            excludedFromAllTags: excludedFromAllTags,
            displayOrder: displayOrder,
            hasData: true)
    }

    private func save() {
        // Never create the database from a store save: before
        // the startup gate has created / migrated it, saving
        // would leave a half-made database behind. A protected
        // (unreadable) sites unit is likewise left untouched
        // inside `saveLinkData`.
        guard saveSuppressionCount == 0,
              CoreDatabase.databaseExists else { return }
        CoreDatabase.saveLinkData(currentLinkData())
    }

    /// Runs several mutations as one save.
    func performBatch(_ body: @MainActor () -> Void) {
        saveSuppressionCount += 1
        body()
        saveSuppressionCount -= 1
        if saveSuppressionCount == 0 { save() }
    }

    /// Assigns a whole link-data value with one save (undo,
    /// restore). Deleted-tag presentation is refreshed from
    /// the database afterwards by `reloadFromDefaults`.
    /// Carries saved pages across a base-page URL
    /// change for every registration whose URL changed
    /// between the two lists (edit, title popup, read
    /// deletion, moving before the base page, restore).
    /// The one place, so no entrance leaves the pages
    /// behind under the old URL.
    private func transferSavedPagesForBaseChanges(
        from oldItems: [LinkItem], to newItems: [LinkItem]
    ) {
        let oldByID = Dictionary(
            oldItems.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        for newItem in newItems {
            guard let oldItem = oldByID[newItem.id],
                  let oldURL = oldItem.url,
                  let newURL = newItem.url else { continue }
            PageArchiveStore.transferSavedPages(
                itemID: newItem.id,
                fromRegisteredURL: oldURL,
                toRegisteredURL: newURL)
        }
    }

    func applyLinkData(_ data: CoreLinkData) {
        transferSavedPagesForBaseChanges(
            from: allRegistrations,
            to: data.items + data.deletionPendingItems)
        performBatch {
            items = data.items
            deletionPendingItems = data.deletionPendingItems
            categories = data.categories
            tagColors = data.tagColors
            hiddenFromTagBarTags = data.hiddenFromTagBarTags
            excludedFromAllTags = data.excludedFromAllTags
            displayOrder = data.displayOrder
        }
    }

    /// Re-reads the database after another entrance (a
    /// notification action, the background updater, deletion
    /// finalisation) changed it while this store was alive.
    /// The name is kept from the UserDefaults era.
    func reloadFromDefaults() {
        let data = CoreDatabase.loadLinkData()
        guard data.hasData, data != currentLinkData() else { return }
        if let deletedTags =
            CoreDatabase.deletedTagsFromSnapshot() {
            deletedTagPresentation = Dictionary(
                uniqueKeysWithValues: deletedTags.map {
                    ($0.name, (color: $0.color,
                               hidden: $0.hiddenFromTagBar,
                               excludedFromAll:
                                   !$0.isIncludedInAll))
                })
        }
        saveSuppressionCount += 1
        items = data.items
        deletionPendingItems = data.deletionPendingItems
        categories = data.categories
        tagColors = data.tagColors
        hiddenFromTagBarTags = data.hiddenFromTagBarTags
            excludedFromAllTags = data.excludedFromAllTags
        displayOrder = data.displayOrder
        saveSuppressionCount -= 1
    }

    /// Finalises deletion-pending sites whose undo moment has
    /// passed, then re-reads the result. Returns the removed
    /// site IDs. Safe to call on every foreground / minute
    /// tick: with nothing expired it writes nothing.
    @discardableResult
    func finalizeExpiredSiteDeletions(
        now: Date = Date()
    ) -> [UUID] {
        // Callers reload first when another entrance may have
        // changed the pending list, so the in-memory list is
        // the check: with nothing expired this writes and
        // reads nothing, however often it is called.
        guard deletionPendingItems.contains(where: {
            ($0.deletionPendingAt ?? .distantFuture) <= now
        }) else { return [] }
        let finalized = CoreDatabase
            .finalizeExpiredSiteDeletions(now: now)
        // Deleting a site cancels its saved-page pending
        // entries. (Saved pages themselves stay while a
        // same-URL registration remains; that judgement
        // is in the database finalisation.)
        SavedPagePendingStore.removeForSites(Set(finalized))
        // Reload either way: another entrance may already
        // have finalised them in the database.
        reloadFromDefaults()
        return finalized
    }

    /// Every registration, archived and deletion-pending
    /// included, for same-URL shared-page judgements.
    var allRegistrations: [LinkItem] {
        items + deletionPendingItems
    }

    /// Fetch condition for the shared saved pages: the
    /// strictest among same-URL registrations.
    func effectiveTiming(
        for item: LinkItem, global: CheckTiming
    ) -> CheckTiming {
        SameURLSiteGroup.effectiveTiming(
            for: item, in: allRegistrations, global: global)
    }

    /// Batch form for the list rows: the same-URL groups
    /// are built once for all rows instead of scanning
    /// every registration per row.
    func effectiveTimings(
        for items: [LinkItem], global: CheckTiming
    ) -> [UUID: CheckTiming] {
        SameURLSiteGroup.effectiveTimings(
            for: items, in: allRegistrations, global: global)
    }

    /// Saved-page deletion scope for the shared pages:
    /// the hardest to delete among same-URL registrations.
    func effectiveSavedPageDeleteScope(
        for item: LinkItem
    ) -> String {
        SameURLSiteGroup.effectiveDeleteScope(
            for: item, in: allRegistrations)
    }

    // MARK: Tags

    func addCategory(_ name: String) {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value != "すべて", value != "なし",
              !categories.contains(value) else { return }
        performBatch {
            categories.append(value)
            // Recreating a deleted tag revives the same tag
            // row, colour and tag-bar visibility included.
            if let presentation = deletedTagPresentation[value] {
                if let color = presentation.color,
                   tagColors[value] == nil {
                    tagColors[value] = color
                }
                if presentation.hidden {
                    hiddenFromTagBarTags.insert(value)
                }
                if presentation.excludedFromAll {
                    excludedFromAllTags.insert(value)
                }
                deletedTagPresentation[value] = nil
            }
            if !displayOrder.contains(value) {
                if let noneIndex = displayOrder.firstIndex(of: "なし") {
                    displayOrder.insert(value, at: noneIndex)
                } else {
                    displayOrder.append(value)
                }
            }
        }
    }

    /// Deletes a tag: the tag row stays in the database as
    /// deleted (past tasks keep it, recreating the name
    /// revives it) and only the site links are removed.
    /// Tasks and past occurrences are never deleted with it.
    func deleteCategory(_ name: String) {
        performBatch {
            deletedTagPresentation[name] = (
                color: tagColors[name],
                hidden: hiddenFromTagBarTags.contains(name),
                excludedFromAll:
                    excludedFromAllTags.contains(name))
            if CoreDatabase.databaseExists,
               !StartupGuard.isProtected("sites") {
                CoreDatabase.deleteTag(named: name)
            }
            categories.removeAll { $0 == name }
            tagColors.removeValue(forKey: name)
            hiddenFromTagBarTags.remove(name)
            excludedFromAllTags.remove(name)
            displayOrder.removeAll { $0 == name }
            stripTag(name, from: &items)
            stripTag(name, from: &deletionPendingItems)
        }
    }

    private func stripTag(_ name: String, from list: inout [LinkItem]) {
        for index in list.indices {
            let remaining = list[index].tagNames.filter { $0 != name }
            if remaining != list[index].tagNames {
                list[index].tags = remaining
                list[index].category = remaining.first
            }
        }
    }

    /// Renames a tag, or merges it into an existing tag of the
    /// new name. The database rename keeps the same tag ID
    /// for a plain rename; a merge marks the old row deleted
    /// and the site links move to the surviving tag. Frozen
    /// task versions keep the old name snapshot either way.
    func renameCategory(_ old: String, to newName: String) {
        let new = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, new != "すべて", new != "なし",
              old != new else { return }
        performBatch {
            if CoreDatabase.databaseExists,
               !StartupGuard.isProtected("sites") {
                CoreDatabase.renameTag(from: old, to: new)
            }
            let isMerge = categories.contains(new)
            if isMerge {
                categories.removeAll { $0 == old }
                deletedTagPresentation[old] = (
                    color: tagColors[old],
                    hidden: hiddenFromTagBarTags.contains(old),
                    excludedFromAll:
                        excludedFromAllTags.contains(old))
            } else if let index = categories.firstIndex(of: old) {
                categories[index] = new
            } else {
                categories.append(new)
            }
            if tagColors[new] == nil { tagColors[new] = tagColors[old] }
            tagColors.removeValue(forKey: old)
            // A plain rename keeps the tag-bar visibility;
            // merging into an existing tag keeps that tag's
            // own setting.
            if !isMerge, hiddenFromTagBarTags.contains(old) {
                hiddenFromTagBarTags.insert(new)
            }
            hiddenFromTagBarTags.remove(old)
            // Same for 「すべて」 inclusion: a plain rename
            // keeps it, a merge keeps the surviving tag's.
            if !isMerge, excludedFromAllTags.contains(old) {
                excludedFromAllTags.insert(new)
            }
            excludedFromAllTags.remove(old)
            if displayOrder.contains(new) {
                displayOrder.removeAll { $0 == old }
            } else if let index = displayOrder.firstIndex(of: old) {
                displayOrder[index] = new
            } else if let noneIndex = displayOrder.firstIndex(of: "なし") {
                displayOrder.insert(new, at: noneIndex)
            } else {
                displayOrder.append(new)
            }
            renameTagInSites(old, to: new, in: &items)
            renameTagInSites(old, to: new, in: &deletionPendingItems)
        }
    }

    private func renameTagInSites(
        _ old: String, to new: String, in list: inout [LinkItem]
    ) {
        for index in list.indices {
            var tags: [String] = []
            for tag in list[index].tagNames {
                let value = tag == old ? new : tag
                if !tags.contains(value) { tags.append(value) }
            }
            if tags != list[index].tagNames {
                list[index].tags = tags
                list[index].category = tags.first
            }
        }
    }

    /// Removes only the given tags from every site, keeping any
    /// other tags a site has. Used so a site never keeps a task
    /// tag: task tags are for tasks, not sites.
    func removeTagsFromSites(_ tags: Set<String>) {
        guard !tags.isEmpty,
              (items + deletionPendingItems).contains(where: {
                  !tags.isDisjoint(with: Set($0.tagNames))
              }) else { return }
        performBatch {
            for tag in tags {
                stripTag(tag, from: &items)
                stripTag(tag, from: &deletionPendingItems)
            }
        }
    }

    func applyTags(_ tags: Set<String>, to ids: Set<UUID>) {
        performBatch {
            tags.forEach(addCategory)
            for index in items.indices where ids.contains(items[index].id) {
                var merged = items[index].tagNames
                for tag in tags.sorted() where !merged.contains(tag) {
                    merged.append(tag)
                }
                items[index].tags = merged
                items[index].category = merged.first
            }
        }
    }

    /// Stores a new tag display order. The real tags in it
    /// also become the category order, as before.
    func setDisplayOrder(_ order: [String]) {
        performBatch {
            displayOrder = order
            let realTags = order.filter {
                $0 != "すべて" && $0 != "なし"
            }
            if realTags != categories {
                categories = realTags
            }
        }
    }

    /// The initial display order: すべて, the categories in
    /// their current order, then なし.
    func resetDisplayOrder() {
        displayOrder = ["すべて"] + categories + ["なし"]
    }

    func moveCategory(_ name: String, by offset: Int) {
        guard let index = categories.firstIndex(of: name) else { return }
        let destination = index + offset
        guard categories.indices.contains(destination) else { return }
        categories.swapAt(index, destination)
    }

    func moveCategories(fromOffsets: IndexSet, toOffset: Int) {
        categories.move(fromOffsets: fromOffsets, toOffset: toOffset)
    }

    // MARK: Sites

    func duplicate(_ item: LinkItem) {
        var copy = item
        copy.id = UUID()
        copy.title = item.title + "のコピー"
        copy.isPinned = false
        copy.lastOpenedAt = nil
        copy.createdAt = Date()
        copy.isArchived = false
        copy.doneAt = nil
        copy.skippedAt = nil
        copy.startedAt = nil
        copy.lastActualSeconds = nil
        copy.deletionPendingAt = nil
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items.insert(copy, at: index + 1)
        } else {
            items.append(copy)
        }
        // Base page, contents, base episode and known
        // total ride on the copied LinkItem; the reading
        // position, episode list and chains copy too.
        // Saved pages are shared, not duplicated.
        NovelStore.shared.duplicateProgress(
            from: item.id, to: copy.id)
    }

    func setArchived(_ item: LinkItem, _ archived: Bool) {
        guard let index = items.firstIndex(where: { $0.id == item.id }),
              (items[index].isArchived == true) != archived
        else { return }
        items[index].isArchived = archived
    }

    /// Records the actual start tap. The earliest start for the logical
    /// day wins, so a late widget/Watch action cannot move it later.
    func startToday(_ item: LinkItem, at date: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        // A queued start from before a Live Activity completion must
        // not reopen the site when the app later applies it.
        if let doneAt = items[index].doneAt, doneAt >= date,
           DayBoundary.isSameLogicalDay(doneAt, date) { return }
        if let skippedAt = items[index].skippedAt, skippedAt >= date,
           DayBoundary.isSameLogicalDay(skippedAt, date) { return }
        if let existing = items[index].startedAt,
           DayBoundary.isSameLogicalDay(existing, date), existing <= date {
            return
        }
        // One assignment, so one publish and one save
        // (same shape as markChecked).
        var updated = items[index]
        updated.startedAt = date
        updated.doneAt = nil
        updated.skippedAt = nil
        items[index] = updated
        DoneHistoryStore.remove(kind: .site, sourceID: item.id,
                                logicalDay: DayBoundary.operationLogicalDay(at: date))
    }

    func setDoneToday(_ item: LinkItem, _ done: Bool, at date: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        // One assignment, so one publish and one save
        // (same shape as markChecked).
        var updated = items[index]
        if done {
            if let startedAt = updated.startedAt,
               DayBoundary.isSameLogicalDay(startedAt, date), date >= startedAt {
                updated.lastActualSeconds = Int(date.timeIntervalSince(startedAt))
            }
            updated.doneAt = date
            updated.doneLogicalDay =
                DayBoundary.operationLogicalDay(at: date)
            updated.skippedAt = nil
            updated.startedAt = nil
            items[index] = updated
            DoneHistoryStore.record(kind: .site, sourceID: item.id,
                                    name: updated.title, at: date)
        } else {
            updated.doneAt = nil
            updated.doneLogicalDay = nil
            items[index] = updated
            DoneHistoryStore.remove(kind: .site, sourceID: item.id,
                                    logicalDay: DayBoundary.operationLogicalDay(at: date))
        }
    }

    /// Pauses a started site: timing stops and the actual duration is
    /// recorded, but the site stays pending for today (unlike a task,
    /// no remaining entry is created). Starting again begins a new
    /// timing period.
    @discardableResult
    func pauseToday(_ item: LinkItem, at date: Date = Date()) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == item.id }),
              let startedAt = items[index].startedAt,
              DayBoundary.isSameLogicalDay(startedAt, date),
              date >= startedAt else {
            return false
        }
        var updated = items[index]
        updated.lastActualSeconds = Int(date.timeIntervalSince(startedAt))
        updated.startedAt = nil
        items[index] = updated
        return true
    }

    func setSkippedToday(_ item: LinkItem, _ skipped: Bool, at date: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        // One assignment, so one publish and one save
        // (same shape as markChecked).
        var updated = items[index]
        if skipped {
            updated.skippedAt = date
            updated.doneAt = nil
            updated.doneLogicalDay = nil
            updated.startedAt = nil
            items[index] = updated
            DoneHistoryStore.remove(kind: .site, sourceID: item.id,
                                    logicalDay: DayBoundary.operationLogicalDay(at: date))
        } else {
            updated.skippedAt = nil
            items[index] = updated
        }
    }

    /// Applies a start/complete/skip notification action directly to
    /// the stored sites. `action` is "start", "complete" or
    /// "skip"; sites cannot be paused, so "pause" is not
    /// applied and the started entry stays as it is. A
    /// deletion-pending site is not touched.
    nonisolated static func applyTimingNotificationAction(itemID: UUID, action: String, at date: Date = Date()) -> Bool {
        var data = CoreDatabase.loadLinkData()
        guard data.hasData,
              let index = data.items.firstIndex(where: { $0.id == itemID }) else {
            return false
        }
        switch action {
        case "start":
            if let doneAt = data.items[index].doneAt, doneAt >= date,
               DayBoundary.isSameLogicalDay(doneAt, date) { return true }
            if let skippedAt = data.items[index].skippedAt, skippedAt >= date,
               DayBoundary.isSameLogicalDay(skippedAt, date) { return true }
            if let existing = data.items[index].startedAt,
               DayBoundary.isSameLogicalDay(existing, date), existing <= date {
                return true
            }
            data.items[index].startedAt = date
            data.items[index].doneAt = nil
            data.items[index].doneLogicalDay = nil
            data.items[index].skippedAt = nil
            DoneHistoryStore.remove(kind: .site, sourceID: itemID,
                                    logicalDay: DayBoundary.operationLogicalDay(at: date))
        case "complete":
            if let skippedAt = data.items[index].skippedAt,
               DayBoundary.isSameLogicalDay(skippedAt, date) { return false }
            if let startedAt = data.items[index].startedAt,
               DayBoundary.isSameLogicalDay(startedAt, date), date >= startedAt {
                data.items[index].lastActualSeconds = Int(date.timeIntervalSince(startedAt))
            }
            data.items[index].doneAt = date
            data.items[index].doneLogicalDay =
                DayBoundary.operationLogicalDay(at: date)
            data.items[index].skippedAt = nil
            data.items[index].startedAt = nil
            DoneHistoryStore.record(kind: .site, sourceID: itemID,
                                    name: data.items[index].title, at: date)
        case "skip":
            if let doneAt = data.items[index].doneAt,
               DayBoundary.isSameLogicalDay(doneAt, date) { return false }
            data.items[index].skippedAt = date
            data.items[index].doneAt = nil
            data.items[index].doneLogicalDay = nil
            data.items[index].startedAt = nil
            DoneHistoryStore.remove(kind: .site, sourceID: itemID,
                                    logicalDay: DayBoundary.operationLogicalDay(at: date))
        case "pause":
            // Sites cannot be paused (task pause is separate
            // and unchanged): leave the started site showing
            // as started.
            return false
        default:
            return false
        }
        CoreDatabase.saveLinkData(data)
        return true
    }

    func setOptional(_ item: LinkItem, _ optional: Bool) {
        guard let index = items.firstIndex(where: { $0.id == item.id }),
              (items[index].isOptional == true) != optional
        else { return }
        items[index].isOptional = optional
    }

    func setUpdateExcluded(_ item: LinkItem, _ excluded: Bool) {
        guard let index = items.firstIndex(where: { $0.id == item.id }),
              (items[index].isUpdateExcluded == true) != excluded
        else { return }
        items[index].isUpdateExcluded = excluded
    }

    func upsert(_ item: LinkItem) {
        let before = allRegistrations
            .first { $0.id == item.id }
        // Registrations that shared the old base page
        // URL: if this one moves away, their counting
        // context changes too.
        let oldSiblingIDs = before.map { old in
            Set(SameURLSiteGroup.registrations(
                of: old, in: allRegistrations)
                .map(\.id)).subtracting([item.id])
        } ?? []
        transferSavedPagesForBaseChanges(
            from: allRegistrations, to: [item])
        performBatch {
            item.tagNames.forEach(addCategory)
            var item = item
            item.deletionPendingAt = nil
            deletionPendingItems.removeAll { $0.id == item.id }
            if let index = items.firstIndex(where: { $0.id == item.id }) {
                // Changing the base page URL (urlString)
                // deletes nothing: saved pages, reading
                // position, episode list and chains stay.
                // A different work is a new registration;
                // the app does not judge same/different.
                items[index] = item
            } else {
                items.append(item)
            }
        }
        // The base page URL / episode and the contents
        // pages decide how episodes are counted, and
        // the URL decides whether the site is a novel
        // at all: rewrite the held numbers when any of
        // them changed (or the site is new). Other
        // edits leave the numbers as they are.
        if before == nil
            || before?.urlString != item.urlString
            || before?.baseEpisode != item.baseEpisode
            || before?.registeredContentsURLStrings
                != item.registeredContentsURLStrings {
            if !oldSiblingIDs.isEmpty {
                NovelStore.shared
                    .handleSavedPagesChanged(oldSiblingIDs)
            }
            NovelStore.shared
                .refreshEpisodeNumbers(for: item)
        }
    }

    /// Deletes a site the undoable way: it moves to the
    /// deletion-pending list (hidden everywhere, saved pages
    /// kept) until `undoDeadline`, and is removed for good
    /// only once that moment has passed. Undo moves it back.
    func markDeletionPending(_ item: LinkItem, undoDeadline: Date) {
        performBatch {
            guard let index = items.firstIndex(where: { $0.id == item.id })
            else { return }
            var pending = items.remove(at: index)
            pending.deletionPendingAt = undoDeadline
            deletionPendingItems.removeAll { $0.id == item.id }
            deletionPendingItems.append(pending)
        }
    }

    /// Plain deletion entry point: the same deletion-pending
    /// route with the standard five-second undo window, so no
    /// entrance removes a site (or its saved pages) at once.
    func delete(_ item: LinkItem) {
        markDeletionPending(
            item, undoDeadline: Date().addingTimeInterval(5))
    }

    func restoreDeleted(_ item: LinkItem, at index: Int) {
        performBatch {
            deletionPendingItems.removeAll { $0.id == item.id }
            guard !items.contains(where: { $0.id == item.id }) else { return }
            item.tagNames.forEach(addCategory)
            var restored = item
            restored.deletionPendingAt = nil
            items.insert(restored, at: min(max(index, 0), items.count))
        }
    }

    /// Restores the initial registered sites and tags. Day records,
    /// stamps and website records are stored elsewhere and are kept.
    func resetToDefaults() {
        performBatch {
            categories = ["勉強", "ゲーム", "ナレッジ"]
            tagColors = [:]
            hiddenFromTagBarTags = []
            excludedFromAllTags = []
            deletionPendingItems = []
            items = Self.defaults.map { item in
                var copy = item
                copy.id = UUID()
                copy.deletionPendingAt = nil
                return copy
            }
            displayOrder = ["すべて"] + categories + ["なし"]
        }
        NovelStore.shared.refreshAllEpisodeNumbers()
    }

    func setTagColor(_ tag: String, color: TagColor?) {
        if let color { tagColors[tag] = color.rawValue }
        else { tagColors.removeValue(forKey: tag) }
    }

    func isShownInTagBar(_ tag: String) -> Bool {
        tag == "すべて" || tag == "なし" || !hiddenFromTagBarTags.contains(tag)
    }

    func setShownInTagBar(_ tag: String, shown: Bool) {
        guard tag != "すべて", tag != "なし" else { return }
        if shown { hiddenFromTagBarTags.remove(tag) }
        else { hiddenFromTagBarTags.insert(tag) }
    }

    func isIncludedInAll(_ tag: String) -> Bool {
        !excludedFromAllTags.contains(tag)
    }

    func setIncludedInAll(_ tag: String, included: Bool) {
        guard tag != "すべて", tag != "なし" else { return }
        if included { excludedFromAllTags.remove(tag) }
        else { excludedFromAllTags.insert(tag) }
    }

    /// Whether an entry with these tags appears under
    /// 「すべて」: one switched-off tag leaves it out.
    func isShownInAll(tags: [String]) -> Bool {
        tags.allSatisfy { !excludedFromAllTags.contains($0) }
    }

    func togglePin(_ item: LinkItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].isPinned.toggle()
    }

    func markOpened(_ item: LinkItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].lastOpenedAt = Date()
    }

    func markChecked(_ id: UUID, at date: Date) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        // One assignment, so one publish and one save.
        var updated = items[index]
        updated.lastCheckedAt = date
        updated.isLinkBroken = false
        items[index] = updated
    }

    /// Applies a whole link-status sweep at once: one
    /// assignment (and one save) instead of one per site,
    /// so the list and any open settings sheet redraw once
    /// at the end rather than flickering per result.
    func applyLinkBrokenResults(_ results: [UUID: Bool]) {
        var updated = items
        var changed = false
        for index in updated.indices {
            guard let broken = results[updated[index].id],
                  (updated[index].isLinkBroken == true) != broken
            else { continue }
            updated[index].isLinkBroken = broken
            changed = true
        }
        if changed { items = updated }
    }

    func setCheckTiming(_ id: UUID, timing: String?) {
        guard let index = items.firstIndex(where: { $0.id == id }),
              items[index].checkTiming != timing
        else { return }
        items[index].checkTiming = timing
    }

    func setZoom(_ id: UUID, zoom: Double?) {
        guard let index = items.firstIndex(where: { $0.id == id }),
              items[index].pageZoom != zoom
        else { return }
        items[index].pageZoom = zoom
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

    /// Moves one site to just before/after another site in the
    /// manual order, wherever the two sit among hidden sites.
    func move(itemID: UUID, adjacentTo otherID: UUID,
              before: Bool) {
        guard itemID != otherID,
              let from = items.firstIndex(where: { $0.id == itemID })
        else { return }
        let item = items.remove(at: from)
        guard let other = items.firstIndex(
            where: { $0.id == otherID }) else {
            items.insert(item, at: min(from, items.count))
            return
        }
        items.insert(item, at: before ? other : other + 1)
    }

    func decodeImportJSON(_ data: Data) throws -> [LinkItem] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([LinkItem].self, from: data)
    }

    /// Imports sites. A site carrying a deletion-pending
    /// moment (from a backup made inside the undo window)
    /// goes back to the pending list, never to the visible
    /// list. Replacing also replaces the pending list with
    /// whatever the file carries.
    func importItems(_ decoded: [LinkItem], merge: Bool) {
        if !merge {
            transferSavedPagesForBaseChanges(
                from: allRegistrations, to: decoded)
        }
        performBatch {
            decoded.flatMap(\.tagNames).forEach(addCategory)
            if merge {
                var seenURLs = Set(allRegistrations.map {
                    SameURLSiteGroup.key(for: $0) ?? $0.urlString
                })
                for item in decoded
                where !seenURLs.contains(
                    SameURLSiteGroup.key(for: item) ?? item.urlString) {
                    seenURLs.insert(
                        SameURLSiteGroup.key(for: item) ?? item.urlString)
                    if item.deletionPendingAt != nil {
                        if !deletionPendingItems.contains(
                            where: { $0.id == item.id }) {
                            deletionPendingItems.append(item)
                        }
                    } else {
                        items.append(item)
                    }
                }
            } else {
                items = decoded.filter { $0.deletionPendingAt == nil }
                deletionPendingItems = decoded.filter {
                    $0.deletionPendingAt != nil
                }
            }
        }
    }

    func importJSON(_ data: Data, merge: Bool) throws {
        importItems(try decodeImportJSON(data), merge: merge)
    }
}

enum DisplayMode: String, CaseIterable {
    case list
    case card
    case simple

    var label: String {
        // Choice names and order live in AppSettings (表示形式).
        AppSettings.choiceLabel(.displayMode, value: rawValue)
            ?? rawValue
    }
    var icon: String {
        switch self {
        case .list: return "list.bullet"
        case .card: return "square.grid.2x2"
        case .simple: return "list.bullet.rectangle"
        }
    }
    var next: DisplayMode {
        switch self {
        case .list: return .card
        case .card: return .simple
        case .simple: return .list
        }
    }
}

struct AppearanceBackup: Codable {
    var bearName: String
    var themeColor: String
    var bearAccessory: String
    var bearScarfColor: String
    var fontStyle: String
    /// Optional so older backup files still decode; missing
    /// means the in-app font size.
    var fontSizeMode: String? = nil
    /// Unified list font size ("standard" / "large" / "system").
    /// Optional so older backup files still decode; missing means
    /// derive it from fontStyle / fontSizeMode above.
    var listFontSize: String? = nil
    var character: String
    var characterNames: String
    var characterDisplayMode: String
    var roomBackgroundMode: String
    var appearanceMode: String
    var showPhrase: Bool
    var showDoneProgress: Bool
    var showProgressBar: Bool
    /// Optional so older backup files still decode; missing means show.
    var showTodayDecorations: Bool?
    /// Praise bubble when something is marked done. Optional so
    /// older backup files still decode; missing means on.
    var showDonePraise: Bool?
    /// List play/pause icon colour while overdue, separate from
    /// the Dynamic Island 超過の色. Optional so older backup
    /// files still decode; missing means light red.
    var listOverdueColor: String? = nil
    var seenUnlockIDs: String
    var unseenUnlockIDs: String
    var customBackgroundEnabled: Bool
    var customBackgroundMode: String
    var customBackgroundScale: Double
    var customBackgroundOffsetX: Double
    var customBackgroundOffsetY: Double
    /// JPEG data of the custom background image, if one is saved.
    var customBackgroundData: Data?
    /// Empty string means the default icon.
    var alternateIconName: String
    /// Points, seasonal theme and point unlocks. Optional so older
    /// backup files still decode.
    var points: PointsBackupState?
    var widgetDefaults: PhoneWidgetDefaults?
    /// Widget / Live Activity background photos. Optional so older
    /// backup files still decode; like the app background photo,
    /// the image data itself is included.
    var widgetPhoto: SurfacePhotoSettings?
    var widgetPhotoData: Data?
    var liveActivityPhoto: SurfacePhotoSettings?
    var liveActivityPhotoData: Data?

    enum CodingKeys: String, CodingKey {
        case bearName, themeColor, bearAccessory, bearScarfColor,
             fontStyle, fontSizeMode, listFontSize, character,
             characterNames, characterDisplayMode, roomBackgroundMode,
             appearanceMode, showPhrase, showDoneProgress,
             showProgressBar, showTodayDecorations, showDonePraise,
             listOverdueColor, seenUnlockIDs, unseenUnlockIDs,
             customBackgroundEnabled, customBackgroundMode,
             customBackgroundScale, customBackgroundOffsetX,
             customBackgroundOffsetY, customBackgroundData,
             alternateIconName, points, widgetDefaults, widgetPhoto,
             widgetPhotoData, liveActivityPhoto, liveActivityPhotoData
    }
}

struct BehaviorBackup: Codable {
    var siteSettingsSort: String
    var watchScope: String
    var watchIncludeOptional: Bool
    var moveDoneToBottom: Bool
    var hideDoneToday: Bool
    var doneDisplayMode: String
    var wifiPrefetch: Bool
    /// Future-task list repeat preview. Optional so older
    /// backups still decode; missing means off / the shared
    /// default number of days.
    var futureRepeatPreviewEnabled: Bool? = nil
    var futureRepeatPreviewDays: Int? = nil
    /// Pomodoro settings. Optional so older backups still decode.
    var pomodoro: PomodoroSettings? = nil
    /// HealthKit step goal. Optional so older backups still decode;
    /// missing means the integration is off.
    var health: HealthStepsState? = nil
    /// Weather tasks (umbrella). Optional so older backups
    /// still decode; missing means the feature is off.
    var weather: WeatherTaskState? = nil
    /// Timeout table (screen / batch). Optional so older backups
    /// still decode; missing means the initial values.
    var timeouts: TimeoutSettings? = nil
    /// 日替わり時刻 (minutes after midnight). A behaviour
    /// setting, so it travels here; older backups carry it
    /// on the task side instead (see TaskBackup) and that
    /// is still read. Missing in both places keeps the
    /// current value on restore.
    var dayBoundaryMinutes: Int? = nil
    /// 休みの日のカレンダー登録: the event title and the
    /// destination calendar's name travel in the backup.
    /// The calendar identifier never does; the destination
    /// is chosen again on the restore screen. Optional so
    /// older backups still decode; missing means the
    /// initial title and no destination.
    var holidayCalendarEventTitle: String? = nil
    var holidayCalendarName: String? = nil
    /// 過ごし方ごとの通知開始時刻, in its stored form (a JSON
    /// map from 過ごし方 to minutes after midnight; a kind
    /// with no entry is 「いつも通り」). Optional so older
    /// backups still decode; missing means every kind is
    /// 「いつも通り」, unlike 日替わり時刻, whose missing
    /// value keeps the current one.
    var dayKindNotificationStarts: String? = nil

    enum CodingKeys: String, CodingKey {
        case siteSettingsSort, watchScope, watchIncludeOptional,
             moveDoneToBottom, hideDoneToday, doneDisplayMode,
             wifiPrefetch, futureRepeatPreviewEnabled,
             futureRepeatPreviewDays, pomodoro, health, weather,
             timeouts, dayBoundaryMinutes,
             holidayCalendarEventTitle, holidayCalendarName,
             dayKindNotificationStarts
    }
}

struct TaskBackup: Codable {
    var tagKinds: [String: TagKind]
    var definitions: [TaskDefinition]
    var occurrences: [TaskOccurrence]
    /// Legacy location of 日替わり時刻. New backups write it
    /// with the behaviour settings and leave this out; an
    /// older backup's value here is still read on restore.
    var dayBoundaryMinutes: Int? = nil
    /// Compressed task photo data keyed by definition ID. Optional
    /// so older backup files still decode; missing means no photos.
    var photoDataByDefinitionID: [String: Data]? = nil
    /// Saved task templates. Optional so older backup files still
    /// decode; missing means no templates.
    var templates: [TaskTemplate]? = nil
    /// Compressed template photo data keyed by template ID.
    var templatePhotoDataByTemplateID: [String: Data]? = nil
    /// Deleted definitions and frozen versions (表示用コピー),
    /// with the photos they reference, so past occurrences
    /// still resolve after a restore. Optional so older
    /// backup files still decode; missing means the backup
    /// predates deleted definitions / frozen versions.
    var definitionArchive: TaskDefinitionArchiveBackup? = nil

    enum CodingKeys: String, CodingKey {
        case tagKinds, definitions, occurrences, dayBoundaryMinutes,
             photoDataByDefinitionID, templates,
             templatePhotoDataByTemplateID, definitionArchive
    }
}

struct NotificationBackup: Codable {
    /// Single settings are optional so a backup that does
    /// not carry one keeps this device's current value on
    /// restore instead of resetting it. A written value
    /// (including off / empty) is restored as written.
    var masterEnabled: Bool? = nil
    var snoozeMinutes: Int? = nil
    /// Nil means the file carries no rules at all (older
    /// backup); an empty array means there were none.
    var rules: [RemainingNotificationRule]? = nil
    var signingManualExpiry: Date? = nil
    /// Whether the signingManualExpiry key was written at
    /// all: a written null means "no manual expiry" and
    /// clears it, an absent key (older backup) keeps the
    /// current one. Not itself encoded.
    var signingManualExpiryPresent: Bool = true
    /// Backup-export reminder. Optional so older backup files
    /// still decode; missing keeps the current value.
    var backupEnabled: Bool? = nil
    var backupDays: Int? = nil
    var backupHour: Int? = nil
    var backupMinute: Int? = nil
    /// Day-rollover delivered-notification cleanup. Optional so
    /// older backup files still decode; missing keeps the
    /// current value.
    var clearYesterdayDeliveredNotifications: Bool? = nil
    /// Time signals （時報）, memo included. Nil means the
    /// file carries none (older backup) and restore keeps
    /// the current ones; an empty array means there were
    /// none.
    var timeSignals: [TimeSignal]? = nil

    enum CodingKeys: String, CodingKey {
        case masterEnabled, snoozeMinutes, rules, signingManualExpiry,
             backupEnabled, backupDays, backupHour, backupMinute,
             clearYesterdayDeliveredNotifications, timeSignals
    }
}

/// Link / Shortcut task-add permission settings. Exported with the
/// settings, but imported only when the user checks the box on the
/// import screen (default off).
struct TaskAddPermissionBackup: Codable {
    var linkAllowed: Bool
    var linkConfirmation: Bool
    var shortcutAllowed: Bool
    var shortcutConfirmation: Bool

    enum CodingKeys: String, CodingKey {
        case linkAllowed, linkConfirmation, shortcutAllowed,
             shortcutConfirmation
    }
}

struct SettingsBackup: Codable {
    var displayMode: String
    var initialCategory: String
    var globalCheckTiming: String
    var sortMode: String
    var startupMode: String
    /// Nil means the file carries none of these at all
    /// (older backup) and restore keeps the current ones;
    /// a written empty array / value restores as written.
    var reminders: [ReminderItem]? = nil
    var signingEnabled: Bool? = nil
    var signingHour: Int? = nil
    var signingMinute: Int? = nil
    var shortcutName: String? = nil
    var categories: [String]? = nil
    var globalPageZoom: Double?
    var badgeTarget: String?
    var badgeTargetsByWeekday: [String: String]?
    var swipeSwapped: Bool?
    var badgeWeekdaysByTag: [String: [Int]]?
    /// Unified day selection per target tag. Optional so older backup
    /// files still decode; missing means the weekday settings above
    /// are used with their exact legacy meaning.
    var badgeDaySelectionsByTag: [String: DaySelection]? = nil
    /// Registered 通常の日／休みの日 periods. Optional so older backup
    /// files still decode; missing means no registered periods.
    var dayPeriodOverrides: [DayPeriodOverride]? = nil
    /// Every 過ごし方 record, logical deletions included.
    /// Optional so older backup files still decode; missing
    /// means 通常の日 and 休みの日 only. The calendar
    /// destination identifier never travels (the name does,
    /// and the destination is chosen again), the same rule
    /// the 休みの日 destination has always followed.
    var dayStyles: [DayStyle]? = nil
    var badgeCountMode: String?
    var tagDisplayOrder: [String]?
    var tagColors: [String: String]?
    /// Tags hidden from the list tag selection row. Optional so older
    /// backup files still decode; missing means every tag shows.
    var hiddenFromTagBarTags: [String]?
    /// Tags switched off for 「すべて」. Optional so older
    /// backup files still decode; missing means every tag
    /// is included.
    var excludedFromAllTags: [String]? = nil
    /// Hide zero-count tags from the list tag selection row.
    /// Optional so older backup files still decode; missing
    /// leaves the current value alone in both modes.
    var hideEmptyTags: Bool? = nil
    var novelSettings: NovelSettings?
    var novelProgress: [String: NovelProgress]?
    // Optional fields added for full-state backup. Older backup files
    // without them still decode.
    var novelEpisodeLists: [String: [String]]?
    /// Previous/next episode relations (ordered segments)
    /// and the pages known to have no previous / no next.
    /// Optional so older backup files still decode;
    /// missing keeps the current relations on restore.
    var novelEpisodeChains: [String: [[String]]]? = nil
    var novelEpisodeChainStarts: [String: [String]]? = nil
    var novelEpisodeChainEnds: [String: [String]]? = nil
    /// Episode titles and chapter headings recorded
    /// in the database at save / extraction time.
    /// Optional so older backup files still decode;
    /// missing keeps the current records on restore.
    var novelContentsRecords:
        [String: [NovelContentsRecord]]? = nil
    var appearance: AppearanceBackup?
    var behavior: BehaviorBackup?
    var tasks: TaskBackup?
    var notifications: NotificationBackup?
    /// Optional so older backup files still decode.
    var taskAddPermissions: TaskAddPermissionBackup? = nil
    /// Face ID lock settings. Optional so older backup files still
    /// decode; imported only when checked (default off), like the
    /// task-add permissions above.
    var appLock: AppLockConfig? = nil
    /// Share-sheet site-add confirmation screen on/off. Optional
    /// so older backup files still decode; missing means the
    /// initial value (no confirmation screen).
    var shareSiteConfirmation: Bool? = nil
    /// Main backup destination, generations and weekdays.
    /// Optional so older backup files still decode; missing
    /// keeps this device's current values.
    var backupMain: BackupMainSettings? = nil
    /// The old single sync-copy destination. Kept only so
    /// older backup files still decode; it is never written
    /// any more and never restored.
    var backupSync: BackupSyncSettings? = nil
    /// Sync-copy destinations in execution order. Optional
    /// so older backup files still decode; missing keeps
    /// this device's current registrations, while a written
    /// empty list replaces them with none.
    var backupSyncDestinations:
        [BackupSyncDestinationSettings]? = nil
    /// Whether backups include the in-app browser's cookies
    /// (login state). Optional so older backup files still
    /// decode; missing keeps the current value (off unless
    /// the user turned it on here).
    var backupIncludeCookies: Bool? = nil
    /// Whether orphan cleanup runs after a successful backup.
    /// Optional so older backup files still decode; missing
    /// keeps the current value.
    var backupCleanupAfterBackup: Bool? = nil
    /// How long settled point records are kept. Optional so
    /// older backups still decode; missing keeps current.
    var pointsRecordRetentionDays: Int? = nil
    /// Photo cache limit in MB. Optional so older
    /// backup files still decode; missing keeps the
    /// current value.
    var photoCacheLimitMB: Int? = nil
    /// How often backups include every saved page, and the
    /// every-N count. Optional so older backup files still
    /// decode; missing keeps the current values.
    var backupSavedPagesFrequency: String? = nil
    var backupSavedPagesEveryCount: Int? = nil
    /// Tags deleted on the exporting device, kept as deleted
    /// rows so past tasks keep their tag and recreating the
    /// name revives the same tag. Optional so older backup
    /// files still decode; missing means none were recorded.
    var deletedTags: [CoreTagRecord]? = nil
    /// Whether diagnostics are recorded at all (the overall
    /// switch). Optional so older backup files still decode;
    /// missing keeps the current value.
    var diagnosticEnabled: Bool? = nil
    /// Whether background-entrance runs record diagnostics.
    /// Optional so older backup files still decode; missing
    /// keeps the current value.
    var backgroundDiagnosticEnabled: Bool? = nil
    /// Whether recorded diagnostic lines travel in a
    /// backup. Optional so older backup files still
    /// decode; missing keeps the current value.
    var backgroundDiagnosticIncludeInBackup: Bool? = nil
    /// Recorded diagnostic lines, present only when the
    /// exporting device had recording on and inclusion on.
    /// Optional so older backup files still decode;
    /// missing (or empty) keeps this device's lines, and
    /// present lines are merged, never replacing them.
    var backgroundDiagnosticLines: [String]? = nil

    enum CodingKeys: String, CodingKey {
        case displayMode, initialCategory, globalCheckTiming, sortMode,
             startupMode, reminders, signingEnabled, signingHour,
             signingMinute, shortcutName, categories, globalPageZoom,
             badgeTarget, badgeTargetsByWeekday, swipeSwapped,
             badgeWeekdaysByTag, badgeDaySelectionsByTag,
             dayPeriodOverrides, dayStyles, badgeCountMode,
             tagDisplayOrder,
             tagColors, hiddenFromTagBarTags, excludedFromAllTags,
             hideEmptyTags,
             novelSettings,
             novelProgress, novelEpisodeLists,
             novelEpisodeChains, novelEpisodeChainStarts,
             novelEpisodeChainEnds, novelContentsRecords,
             appearance, behavior,
             tasks, notifications, taskAddPermissions, appLock,
             shareSiteConfirmation, backupMain, backupSync,
             backupSyncDestinations,
             backupIncludeCookies,
             backupCleanupAfterBackup, pointsRecordRetentionDays,
             photoCacheLimitMB,
             backupSavedPagesFrequency,
             backupSavedPagesEveryCount, deletedTags,
             diagnosticEnabled, backgroundDiagnosticEnabled,
             backgroundDiagnosticIncludeInBackup,
             backgroundDiagnosticLines
    }
}

/// One cookie from the in-app browser, as stored in a backup
/// when the user opted in. This is login state: anyone with the
/// file can reuse it, which the settings screen warns about.
struct BackupCookie: Codable {
    var name: String
    var value: String
    var domain: String
    var path: String
    /// Nil for a session cookie.
    var expiresAt: Date? = nil
    var isSecure: Bool = false
    var isHTTPOnly: Bool = false

    enum CodingKeys: String, CodingKey {
        case name, value, domain, path, expiresAt, isSecure, isHTTPOnly
    }
}

/// Main backup settings: destination folder (name and
/// security-scoped bookmark), generations and the weekdays
/// the automatic backup runs on. Each field is optional so
/// a backup that does not carry it keeps this device's
/// current value; `folderPresent` tells a written
/// "no folder" (explicit nulls) apart from an older backup
/// that never recorded the folder. It is not itself
/// encoded.
struct BackupMainSettings: Codable {
    var folderName: String? = nil
    var folderBookmark: Data? = nil
    var folderPresent: Bool = true
    var generations: Int? = nil
    var weekdays: [Int]? = nil

    enum CodingKeys: String, CodingKey {
        case folderName, folderBookmark, generations, weekdays
    }
}

/// Backup sync-copy settings: destination folder (name and
/// security-scoped bookmark), generations (0 = same as the main
/// backup) and whether sync copy runs only on Wi-Fi. Fields
/// are optional like BackupMainSettings, with the same
/// written-null folder distinction.
struct BackupSyncSettings: Codable {
    var folderName: String? = nil
    var folderBookmark: Data? = nil
    var folderPresent: Bool = true
    var generations: Int? = nil
    var wifiOnly: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case folderName, folderBookmark, generations, wifiOnly
    }
}

/// One sync-copy destination as written in a backup: name,
/// folder (name and security-scoped bookmark), generations
/// (0 = same as the main backup), Wi-Fi only and the on/off
/// switch. The last sync time and failure stay on the
/// device that recorded them.
struct BackupSyncDestinationSettings: Codable {
    var name: String = ""
    var folderName: String = ""
    var folderBookmark: Data? = nil
    var generations: Int? = nil
    var wifiOnly: Bool? = nil
    var isEnabled: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case name, folderName, folderBookmark, generations,
             wifiOnly, isEnabled
    }
}

struct CombinedBackup: Codable {
    var links: [LinkItem]
    var settings: SettingsBackup
    var dayRecords: [String: DayRecord]?
    /// Compressed daily note photo data keyed by day key
    /// ("yyyy-MM-dd"). Optional so older backup files still
    /// decode; missing means no daily note photos.
    var dailyNotePhotoDataByDayKey: [String: Data]? = nil
    /// Past completions for the record calendar search. Optional
    /// so older backup files still decode; missing means the
    /// backup predates done history.
    var doneHistory: [DoneHistoryEntry]? = nil
    /// Finished Pomodoro steps. Optional so older backup
    /// files still decode; missing means the backup predates
    /// Pomodoro records and restore leaves the current ones
    /// alone. An empty array means recorded, none finished.
    var pomodoroRecords: [PomodoroRecord]? = nil
    /// Held localStorage entries by origin (site records such as
    /// study history). Optional so older backup files still
    /// decode; missing means the backup predates the bridge.
    var siteStorage: [String: [String: String]]? = nil
    /// In-app browser cookies, only when the user opted in on
    /// the exporting device. Optional so older backup files
    /// still decode; missing means no cookies were included
    /// (restore then leaves the current cookies alone). An
    /// empty array means included, but there were none.
    var cookies: [BackupCookie]? = nil
    /// Sites inside their deletion-undo window when the
    /// backup was made. Optional so older backup files still
    /// decode; missing means none were recorded. They restore
    /// back into the pending list, never the visible list.
    var deletionPendingLinks: [LinkItem]? = nil

    enum CodingKeys: String, CodingKey {
        case links, settings, dayRecords, dailyNotePhotoDataByDayKey,
             doneHistory, pomodoroRecords, siteStorage, cookies,
             deletionPendingLinks
    }
}

extension BackupSyncDestinationSettings {
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = container.tolerant(
            String.self, forKey: .name, default: "",
            label: "同期コピー先の名前")
        folderName = container.tolerant(
            String.self, forKey: .folderName, default: "",
            label: "同期コピー先フォルダ")
        folderBookmark = container.tolerantOptional(
            Data.self, forKey: .folderBookmark,
            label: "同期コピー先フォルダ（ブックマーク）")
        generations = container.tolerantOptionalInt(
            forKey: .generations,
            label: "同期コピーの世代数",
            range: 0...100)
        wifiOnly = container.tolerantOptional(
            Bool.self, forKey: .wifiOnly,
            label: "同期コピーはWi-Fi時のみ")
        isEnabled = container.tolerantOptional(
            Bool.self, forKey: .isEnabled,
            label: "同期コピー先のオンオフ")
    }
}

extension CombinedBackup {
    /// Fills the centre-data fields the backup builder may
    /// not have set (deletion-pending sites, deleted tags,
    /// deleted definitions and frozen versions, plus the
    /// photos those definitions and the occurrences'
    /// per-occurrence photo overrides reference) from the
    /// current database snapshot, so every exported backup
    /// carries them whichever entrance built it. The builder
    /// sets them itself; this is only the safety net for a
    /// backup value built elsewhere. Fields already set are
    /// left exactly as they are, and a field filled from a
    /// readable snapshot records the real value, empty array
    /// included, so "none" stays distinct from an older
    /// backup that never recorded the field.
    func fillingCentreDataFromDatabase() -> CombinedBackup {
        var copy = self
        // Every exported backup carries the 過ごし方 list
        // whichever entrance built it. The calendar
        // destination identifier is device-local and never
        // travels; only its name does, so the destination is
        // chosen again after a restore.
        copy.settings.dayStyles =
            (copy.settings.dayStyles
                ?? DayStyleStore.loadAll()).map { style in
                var style = style
                style.calendarDestinationID = ""
                return style
            }
        guard deletionPendingLinks == nil
                || settings.deletedTags == nil
                || settings.tasks?.definitionArchive == nil,
              let snapshot = CoreDatabase.currentSnapshot()
        else { return copy }
        if copy.deletionPendingLinks == nil {
            copy.deletionPendingLinks =
                snapshot.deletionPendingItems
        }
        if copy.settings.deletedTags == nil {
            copy.settings.deletedTags = snapshot.tags.filter {
                $0.deletedAt != nil
            }
        }
        if var tasks = copy.settings.tasks,
           tasks.definitionArchive == nil {
            // Archive photos travel keyed by file name, as
            // `TaskStore.exportDefinitionArchiveBackup`
            // produces them, so a restore does not point at a
            // file that only exists on the exporting device.
            // Per-occurrence override photos travel here too:
            // they belong to no definition, so nothing else
            // in the backup carries them.
            var photoData: [String: Data] = [:]
            let fileNames = Set(
                snapshot.deletedDefinitions
                    .compactMap(\.photoFileName))
                .union(snapshot.versions.compactMap {
                    $0.definition.photoFileName
                })
                .union(snapshot.occurrences.compactMap(
                    \.overridePhotoFileName))
            for fileName in fileNames {
                if let data = TaskPhotoStore.loadData(
                    fileName: fileName) {
                    photoData[fileName] = data
                }
            }
            tasks.definitionArchive = TaskDefinitionArchiveBackup(
                deletedDefinitions: snapshot.deletedDefinitions,
                versions: snapshot.versions,
                photoDataByFileName:
                    photoData.isEmpty ? nil : photoData)
            copy.settings.tasks = tasks
        }
        return copy
    }

    func encode(to encoder: Encoder) throws {
        let filled = fillingCentreDataFromDatabase()
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(filled.links, forKey: .links)
        try container.encode(filled.settings, forKey: .settings)
        try container.encodeIfPresent(
            filled.dayRecords, forKey: .dayRecords)
        try container.encodeIfPresent(
            filled.dailyNotePhotoDataByDayKey,
            forKey: .dailyNotePhotoDataByDayKey)
        try container.encodeIfPresent(
            filled.doneHistory, forKey: .doneHistory)
        try container.encodeIfPresent(
            filled.pomodoroRecords, forKey: .pomodoroRecords)
        try container.encodeIfPresent(
            filled.siteStorage, forKey: .siteStorage)
        try container.encodeIfPresent(
            filled.cookies, forKey: .cookies)
        try container.encodeIfPresent(
            filled.deletionPendingLinks,
            forKey: .deletionPendingLinks)
    }
}


/// Tolerant decode for every backup structure: a field that is
/// missing or mistyped in an old backup falls back to its
/// initial value for that field only (the same values as
/// 設定の初期化 and the AppStorage initial values), and its
/// Japanese label is recorded for the restore preview.
/// Optional fields are legitimately absent in older backups, so
/// their absence is not recorded; a mistyped optional still is.
extension AppearanceBackup {
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bearName = container.tolerant(String.self, forKey: .bearName,
                                      default: AppSettings.defaultString(.bearName),
                                      label: AppSettings.label(.bearName))
        themeColor = container.tolerant(String.self, forKey: .themeColor,
                                        default: AppSettings.defaultString(.themeColor), label: AppSettings.label(.themeColor))
        bearAccessory = container.tolerant(
            String.self, forKey: .bearAccessory, default: AppSettings.defaultString(.bearAccessory),
            label: AppSettings.label(.bearAccessory))
        bearScarfColor = container.tolerant(
            String.self, forKey: .bearScarfColor, default: AppSettings.defaultString(.bearScarfColor),
            label: AppSettings.label(.bearScarfColor))
        fontStyle = container.tolerant(String.self, forKey: .fontStyle,
                                       default: AppSettings.defaultString(.fontStyle), label: AppSettings.label(.fontStyle))
        fontSizeMode = container.tolerantOptional(
            String.self, forKey: .fontSizeMode, label: AppSettings.label(.fontSizeMode))
        listFontSize = container.tolerantOptional(
            String.self, forKey: .listFontSize, label: AppSettings.label(.listFontSize))
        character = container.tolerant(String.self, forKey: .character,
                                       default: AppSettings.defaultString(.character),
                                       label: AppSettings.label(.character))
        characterNames = container.tolerant(
            String.self, forKey: .characterNames, default: AppSettings.defaultString(.characterNames),
            label: AppSettings.label(.characterNames))
        characterDisplayMode = container.tolerant(
            String.self, forKey: .characterDisplayMode, default: AppSettings.defaultString(.characterDisplayMode),
            label: AppSettings.label(.characterDisplayMode))
        roomBackgroundMode = container.tolerant(
            String.self, forKey: .roomBackgroundMode, default: AppSettings.defaultString(.roomBackgroundMode),
            label: AppSettings.label(.roomBackgroundMode))
        appearanceMode = container.tolerant(
            String.self, forKey: .appearanceMode, default: AppSettings.defaultString(.appearanceMode),
            label: AppSettings.label(.appearanceMode))
        showPhrase = container.tolerant(Bool.self, forKey: .showPhrase,
                                        default: AppSettings.defaultBool(.showPhrase), label: AppSettings.label(.showPhrase))
        showDoneProgress = container.tolerant(
            Bool.self, forKey: .showDoneProgress, default: AppSettings.defaultBool(.showDoneProgress),
            label: AppSettings.label(.showDoneProgress))
        showProgressBar = container.tolerant(
            Bool.self, forKey: .showProgressBar, default: AppSettings.defaultBool(.showProgressBar),
            label: AppSettings.label(.showProgressBar))
        showTodayDecorations = container.tolerantOptional(
            Bool.self, forKey: .showTodayDecorations,
            label: AppSettings.label(.showTodayDecorations))
        showDonePraise = container.tolerantOptional(
            Bool.self, forKey: .showDonePraise, label: AppSettings.label(.showDonePraise))
        listOverdueColor = container.tolerantOptional(
            String.self, forKey: .listOverdueColor,
            label: AppSettings.label(.listOverdueColor))
        seenUnlockIDs = container.tolerant(
            String.self, forKey: .seenUnlockIDs, default: AppSettings.defaultString(.seenUnlockIDs),
            label: AppSettings.label(.seenUnlockIDs))
        unseenUnlockIDs = container.tolerant(
            String.self, forKey: .unseenUnlockIDs, default: AppSettings.defaultString(.unseenUnlockIDs),
            label: AppSettings.label(.unseenUnlockIDs))
        customBackgroundEnabled = container.tolerant(
            Bool.self, forKey: .customBackgroundEnabled, default: AppSettings.defaultBool(.customBackgroundEnabled),
            label: AppSettings.label(.customBackgroundEnabled))
        customBackgroundMode = container.tolerant(
            String.self, forKey: .customBackgroundMode, default: AppSettings.defaultString(.customBackgroundMode),
            label: AppSettings.label(.customBackgroundMode))
        customBackgroundScale = container.tolerant(
            Double.self, forKey: .customBackgroundScale, default: AppSettings.defaultDouble(.customBackgroundScale),
            label: AppSettings.label(.customBackgroundScale))
        customBackgroundOffsetX = container.tolerant(
            Double.self, forKey: .customBackgroundOffsetX, default: AppSettings.defaultDouble(.customBackgroundOffsetX),
            label: AppSettings.label(.customBackgroundOffsetX))
        customBackgroundOffsetY = container.tolerant(
            Double.self, forKey: .customBackgroundOffsetY, default: AppSettings.defaultDouble(.customBackgroundOffsetY),
            label: AppSettings.label(.customBackgroundOffsetY))
        customBackgroundData = container.tolerantOptional(
            Data.self, forKey: .customBackgroundData, label: "背景画像")
        alternateIconName = container.tolerant(
            String.self, forKey: .alternateIconName, default: "",
            label: "アプリアイコン")
        points = container.tolerantOptional(
            PointsBackupState.self, forKey: .points,
            label: AppSettings.label(.themeSettings))
        widgetDefaults = container.tolerantOptional(
            PhoneWidgetDefaults.self, forKey: .widgetDefaults,
            label: "ウィジェットの既定値")
        widgetPhoto = container.tolerantOptional(
            SurfacePhotoSettings.self, forKey: .widgetPhoto,
            label: AppSettings.label(.widgetPhotoSettings))
        widgetPhotoData = container.tolerantOptional(
            Data.self, forKey: .widgetPhotoData,
            label: "ウィジェットの背景写真（画像）")
        liveActivityPhoto = container.tolerantOptional(
            SurfacePhotoSettings.self, forKey: .liveActivityPhoto,
            label: AppSettings.label(.liveActivityPhotoSettings))
        liveActivityPhotoData = container.tolerantOptional(
            Data.self, forKey: .liveActivityPhotoData,
            label: "Live Activityの背景写真（画像）")
    }
}

extension BehaviorBackup {
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        siteSettingsSort = container.tolerant(
            String.self, forKey: .siteSettingsSort, default: AppSettings.defaultString(.siteSettingsSort),
            label: AppSettings.label(.siteSettingsSort))
        // Missing in an older backup returns to the new
        // initial value, not the old meaning an existing
        // install reads when nothing is stored.
        watchScope = container.tolerant(
            String.self, forKey: .watchScope, default: AppSettings.resetString(.watchScope),
            label: AppSettings.label(.watchScope))
        watchIncludeOptional = container.tolerant(
            Bool.self, forKey: .watchIncludeOptional, default: AppSettings.resetBool(.watchIncludeOptional),
            label: AppSettings.label(.watchIncludeOptional))
        moveDoneToBottom = container.tolerant(
            Bool.self, forKey: .moveDoneToBottom, default: AppSettings.defaultBool(.moveDoneToBottom),
            label: AppSettings.label(.moveDoneToBottom))
        hideDoneToday = container.tolerant(
            Bool.self, forKey: .hideDoneToday, default: AppSettings.defaultBool(.hideDoneToday),
            label: AppSettings.label(.hideDoneToday))
        doneDisplayMode = container.tolerant(
            String.self, forKey: .doneDisplayMode, default: AppSettings.defaultString(.doneDisplayMode),
            label: AppSettings.label(.doneDisplayMode))
        wifiPrefetch = container.tolerant(
            Bool.self, forKey: .wifiPrefetch, default: AppSettings.defaultBool(.wifiPrefetch),
            label: AppSettings.label(.wifiPrefetch))
        futureRepeatPreviewEnabled = container.tolerantOptional(
            Bool.self, forKey: .futureRepeatPreviewEnabled,
            label: AppSettings.label(.futureRepeatPreviewEnabled))
        futureRepeatPreviewDays = container.tolerantOptional(
            Int.self, forKey: .futureRepeatPreviewDays,
            label: AppSettings.label(.futureRepeatPreviewDays))
        if let days = futureRepeatPreviewDays,
           !FutureRepeatPreviewSettings.choices.contains(days) {
            // Not a choice the setting offers: drop this
            // item alone instead of moving it to a nearby
            // choice, and say so in the restore preview.
            decoder.decodeIssues?.recordUnreadable(
                AppSettings.label(.futureRepeatPreviewDays))
            futureRepeatPreviewDays = nil
        }
        pomodoro = container.tolerantOptional(
            PomodoroSettings.self, forKey: .pomodoro,
            label: AppSettings.label(.pomodoroSettings))
        health = container.tolerantOptional(
            HealthStepsState.self, forKey: .health,
            label: AppSettings.label(.healthSteps))
        weather = container.tolerantOptional(
            WeatherTaskState.self, forKey: .weather,
            label: AppSettings.label(.weatherTasks))
        timeouts = container.tolerantOptional(
            TimeoutSettings.self, forKey: .timeouts,
            label: AppSettings.label(.timeoutSettings))
        dayBoundaryMinutes = container.tolerantOptionalInt(
            forKey: .dayBoundaryMinutes,
            label: AppSettings.label(.dayBoundaryMinutes),
            range: 0...1439)
        holidayCalendarEventTitle = container.tolerantOptional(
            String.self, forKey: .holidayCalendarEventTitle,
            label: AppSettings.label(.holidayCalendarEventTitle))
        holidayCalendarName = container.tolerantOptional(
            String.self, forKey: .holidayCalendarName,
            label: AppSettings.label(.holidayCalendarName))
        dayKindNotificationStarts = container.tolerantOptional(
            String.self, forKey: .dayKindNotificationStarts,
            label: AppSettings.label(
                .dayKindNotificationStarts))
        if let starts = dayKindNotificationStarts,
           DayKindNotificationStartStore.parse(starts) == nil {
            // Not a readable map: drop this item alone
            // (every kind returns to 「いつも通り」) and say
            // so in the restore preview, instead of applying
            // a value nothing can judge.
            decoder.decodeIssues?.recordUnreadable(
                AppSettings.label(.dayKindNotificationStarts))
            dayKindNotificationStarts = nil
        }
    }
}

extension TaskBackup {
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tagKinds = container.tolerantDictionary(
            TagKind.self, forKey: .tagKinds, label: "タグの種類")
        definitions = container.tolerantArray(
            TaskDefinition.self, forKey: .definitions, label: "タスク")
        occurrences = container.tolerantArray(
            TaskOccurrence.self, forKey: .occurrences, label: "タスクの回")
        dayBoundaryMinutes = container.tolerantOptionalInt(
            forKey: .dayBoundaryMinutes,
            label: AppSettings.label(.dayBoundaryMinutes),
            range: 0...1439)
        photoDataByDefinitionID = container.tolerantOptionalDictionary(
            Data.self, forKey: .photoDataByDefinitionID,
            label: "タスクの写真")
        templates = container.tolerantOptionalArray(
            TaskTemplate.self, forKey: .templates,
            label: "タスクテンプレート")
        templatePhotoDataByTemplateID =
            container.tolerantOptionalDictionary(
                Data.self, forKey: .templatePhotoDataByTemplateID,
                label: "タスクテンプレートの写真")
        definitionArchive = container.tolerantOptional(
            TaskDefinitionArchiveBackup.self,
            forKey: .definitionArchive,
            label: "削除済みタスク・表示用コピー")
    }
}

extension NotificationBackup {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(
            masterEnabled, forKey: .masterEnabled)
        try container.encodeIfPresent(
            snoozeMinutes, forKey: .snoozeMinutes)
        try container.encodeIfPresent(rules, forKey: .rules)
        // Written even when nil, so "no manual expiry" stays
        // distinct from an older backup without the key.
        try container.encode(
            signingManualExpiry, forKey: .signingManualExpiry)
        try container.encodeIfPresent(
            backupEnabled, forKey: .backupEnabled)
        try container.encodeIfPresent(
            backupDays, forKey: .backupDays)
        try container.encodeIfPresent(
            backupHour, forKey: .backupHour)
        try container.encodeIfPresent(
            backupMinute, forKey: .backupMinute)
        try container.encodeIfPresent(
            clearYesterdayDeliveredNotifications,
            forKey: .clearYesterdayDeliveredNotifications)
        try container.encodeIfPresent(
            timeSignals, forKey: .timeSignals)
    }

    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        masterEnabled = container.tolerantOptional(
            Bool.self, forKey: .masterEnabled,
            label: AppSettings.label(.notificationMaster))
        snoozeMinutes = container.tolerantOptional(
            Int.self, forKey: .snoozeMinutes,
            label: AppSettings.label(.notificationSnoozeMinutes))
        if let snooze = snoozeMinutes,
           !AppSettings.choices(.notificationSnoozeMinutes)
            .contains(where: { Int($0.value) == snooze }) {
            decoder.decodeIssues?.recordUnreadable(
                AppSettings.label(.notificationSnoozeMinutes))
            snoozeMinutes = nil
        }
        rules = container.tolerantOptionalArray(
            RemainingNotificationRule.self, forKey: .rules,
            label: "未完了通知ルール")
        signingManualExpiryPresent =
            container.contains(.signingManualExpiry)
        signingManualExpiry = container.tolerantOptional(
            Date.self, forKey: .signingManualExpiry,
            label: "署名期限（手動）")
        backupEnabled = container.tolerantOptional(
            Bool.self, forKey: .backupEnabled, label: AppSettings.label(.backupReminderEnabled))
        backupDays = container.tolerantOptionalInt(
            forKey: .backupDays,
            label: AppSettings.label(.backupReminderDays),
            range: 1...365)
        backupHour = container.tolerantOptionalInt(
            forKey: .backupHour,
            label: AppSettings.label(.backupReminderHour),
            range: 0...23)
        backupMinute = container.tolerantOptionalInt(
            forKey: .backupMinute,
            label: AppSettings.label(.backupReminderMinute),
            range: 0...59)
        clearYesterdayDeliveredNotifications =
            container.tolerantOptional(
                Bool.self,
                forKey: .clearYesterdayDeliveredNotifications,
                label: AppSettings.label(.clearYesterdayDeliveredNotifications))
        timeSignals = container.tolerantOptionalArray(
            TimeSignal.self, forKey: .timeSignals,
            label: "時報")
    }
}

extension TaskAddPermissionBackup {
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        linkAllowed = container.tolerant(
            Bool.self, forKey: .linkAllowed, default: AppSettings.defaultBool(.linkTaskAddAllowed),
            label: AppSettings.label(.linkTaskAddAllowed))
        linkConfirmation = container.tolerant(
            Bool.self, forKey: .linkConfirmation, default: AppSettings.defaultBool(.linkTaskAddConfirmation),
            label: AppSettings.label(.linkTaskAddConfirmation))
        shortcutAllowed = container.tolerant(
            Bool.self, forKey: .shortcutAllowed, default: AppSettings.defaultBool(.shortcutTaskAddAllowed),
            label: AppSettings.label(.shortcutTaskAddAllowed))
        shortcutConfirmation = container.tolerant(
            Bool.self, forKey: .shortcutConfirmation, default: AppSettings.defaultBool(.shortcutTaskAddConfirmation),
            label: AppSettings.label(.shortcutTaskAddConfirmation))
    }
}

extension SettingsBackup {
    /// Every setting at its initial value, for a backup file
    /// that carries no settings at all.
    init() {
        self.init(
            displayMode: AppSettings.resetString(.displayMode),
            initialCategory: AppSettings.defaultString(
                .initialCategory),
            globalCheckTiming: AppSettings.resetString(.checkTiming),
            sortMode: AppSettings.defaultString(.sortMode),
            startupMode: AppSettings.defaultString(.startupMode),
            reminders: nil,
            signingEnabled: nil,
            signingHour: nil,
            signingMinute: nil,
            shortcutName: nil,
            categories: nil,
            globalPageZoom: nil,
            badgeTarget: nil,
            badgeTargetsByWeekday: nil,
            swipeSwapped: nil,
            badgeWeekdaysByTag: nil,
            badgeDaySelectionsByTag: nil,
            dayPeriodOverrides: nil,
            dayStyles: nil,
            badgeCountMode: nil,
            tagDisplayOrder: nil,
            tagColors: nil,
            hiddenFromTagBarTags: nil,
            excludedFromAllTags: nil,
            hideEmptyTags: nil,
            novelSettings: nil,
            novelProgress: nil,
            novelEpisodeLists: nil,
            novelEpisodeChains: nil,
            novelEpisodeChainStarts: nil,
            novelEpisodeChainEnds: nil,
            novelContentsRecords: nil,
            appearance: nil,
            behavior: nil,
            tasks: nil,
            notifications: nil,
            taskAddPermissions: nil,
            appLock: nil,
            shareSiteConfirmation: nil,
            backupMain: nil,
            backupSync: nil,
            backupSyncDestinations: nil,
            backupIncludeCookies: nil,
            backupCleanupAfterBackup: nil,
            pointsRecordRetentionDays: nil,
            photoCacheLimitMB: nil,
            backupSavedPagesFrequency: nil,
            backupSavedPagesEveryCount: nil,
            deletedTags: nil,
            diagnosticEnabled: nil,
            backgroundDiagnosticEnabled: nil,
            backgroundDiagnosticIncludeInBackup: nil,
            backgroundDiagnosticLines: nil)
    }

    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Missing in an older backup returns to the new
        // initial value (see BehaviorBackup).
        displayMode = container.tolerant(
            String.self, forKey: .displayMode,
            default: AppSettings.resetString(.displayMode), label: AppSettings.label(.displayMode))
        initialCategory = container.tolerant(
            String.self, forKey: .initialCategory, default: AppSettings.defaultString(.initialCategory),
            label: AppSettings.label(.initialCategory))
        globalCheckTiming = container.tolerant(
            String.self, forKey: .globalCheckTiming,
            default: AppSettings.resetString(.checkTiming),
            label: AppSettings.label(.checkTiming))
        sortMode = container.tolerant(
            String.self, forKey: .sortMode, default: AppSettings.defaultString(.sortMode),
            label: AppSettings.label(.sortMode))
        startupMode = container.tolerant(
            String.self, forKey: .startupMode, default: AppSettings.defaultString(.startupMode),
            label: AppSettings.label(.startupMode))
        reminders = container.tolerantOptionalArray(
            ReminderItem.self, forKey: .reminders,
            label: "リマインダー")
        signingEnabled = container.tolerantOptional(
            Bool.self, forKey: .signingEnabled,
            label: AppSettings.label(.signingEnabled))
        signingHour = container.tolerantOptionalInt(
            forKey: .signingHour,
            label: AppSettings.label(.signingHour),
            range: 0...23)
        signingMinute = container.tolerantOptionalInt(
            forKey: .signingMinute,
            label: AppSettings.label(.signingMinute),
            range: 0...59)
        shortcutName = container.tolerantOptional(
            String.self, forKey: .shortcutName,
            label: AppSettings.label(.signingShortcutName))
        categories = container.tolerantOptionalArray(
            String.self, forKey: .categories, label: "タグ")
        globalPageZoom = container.tolerantOptional(
            Double.self, forKey: .globalPageZoom, label: AppSettings.label(.globalPageZoom))
        badgeTarget = container.tolerantOptional(
            String.self, forKey: .badgeTarget, label: AppSettings.label(.badgeTarget))
        badgeTargetsByWeekday = container.tolerantOptionalDictionary(
            String.self, forKey: .badgeTargetsByWeekday,
            label: AppSettings.label(.badgeTargetsByWeekday))
        swipeSwapped = container.tolerantOptional(
            Bool.self, forKey: .swipeSwapped,
            label: AppSettings.label(.swipeSwapped))
        badgeWeekdaysByTag = container.tolerantOptionalDictionary(
            [Int].self, forKey: .badgeWeekdaysByTag,
            label: AppSettings.label(.badgeWeekdaysByTag))
        if let weekdaysByTag = badgeWeekdaysByTag {
            var cleaned: [String: [Int]] = [:]
            var dropped = false
            for (tag, days) in weekdaysByTag {
                let kept = days.filter { (1...7).contains($0) }
                if kept.count != days.count { dropped = true }
                cleaned[tag] = kept
            }
            if dropped {
                decoder.decodeIssues?.recordUnreadable(
                    AppSettings.label(.badgeWeekdaysByTag))
            }
            badgeWeekdaysByTag = cleaned
        }
        badgeDaySelectionsByTag = container.tolerantOptionalDictionary(
            DaySelection.self, forKey: .badgeDaySelectionsByTag,
            label: AppSettings.label(.badgeDaySelectionsByTag))
        if badgeDaySelectionsByTag?["すべて"]?.kind
            == .linkedToAll {
            // すべて cannot link to itself; that one entry
            // is dropped and reported, the rest restore.
            badgeDaySelectionsByTag?.removeValue(forKey: "すべて")
            decoder.decodeIssues?.recordUnreadable(
                AppSettings.label(.badgeDaySelectionsByTag))
        }
        dayPeriodOverrides = container.tolerantOptionalArray(
            DayPeriodOverride.self, forKey: .dayPeriodOverrides,
            label: AppSettings.label(.dayPeriods))
        dayStyles = container.tolerantOptionalArray(
            DayStyle.self, forKey: .dayStyles,
            label: AppSettings.label(.dayStyles))
        badgeCountMode = container.tolerantOptional(
            String.self, forKey: .badgeCountMode, label: AppSettings.label(.badgeCountMode))
        tagDisplayOrder = container.tolerantOptionalArray(
            String.self, forKey: .tagDisplayOrder, label: "タグの表示順")
        tagColors = container.tolerantOptionalDictionary(
            String.self, forKey: .tagColors, label: "タグの色")
        hiddenFromTagBarTags = container.tolerantOptionalArray(
            String.self, forKey: .hiddenFromTagBarTags,
            label: "タグバーに出さないタグ")
        excludedFromAllTags = container.tolerantOptionalArray(
            String.self, forKey: .excludedFromAllTags,
            label: "「すべて」に出さないタグ")
        hideEmptyTags = container.tolerantOptional(
            Bool.self, forKey: .hideEmptyTags,
            label: AppSettings.label(.hideEmptyTags))
        novelSettings = container.tolerantOptional(
            NovelSettings.self, forKey: .novelSettings,
            label: AppSettings.label(.novelSettings))
        novelProgress = container.tolerantOptionalDictionary(
            NovelProgress.self, forKey: .novelProgress,
            label: "小説の続き位置")
        novelEpisodeLists = container.tolerantOptionalDictionary(
            [String].self, forKey: .novelEpisodeLists,
            label: "小説の話一覧")
        novelEpisodeChains = container.tolerantOptionalDictionary(
            [[String]].self, forKey: .novelEpisodeChains,
            label: "小説の話のつながり")
        novelEpisodeChainStarts =
            container.tolerantOptionalDictionary(
                [String].self,
                forKey: .novelEpisodeChainStarts,
                label: "小説の話のつながり")
        novelEpisodeChainEnds =
            container.tolerantOptionalDictionary(
                [String].self,
                forKey: .novelEpisodeChainEnds,
                label: "小説の話のつながり")
        novelContentsRecords =
            container.tolerantOptionalDictionary(
                [NovelContentsRecord].self,
                forKey: .novelContentsRecords,
                label: "小説の目次記録")
        appearance = container.tolerantOptional(
            AppearanceBackup.self, forKey: .appearance, label: "見た目設定")
        behavior = container.tolerantOptional(
            BehaviorBackup.self, forKey: .behavior, label: "動作設定")
        tasks = container.tolerantOptional(
            TaskBackup.self, forKey: .tasks, label: "タスク")
        notifications = container.tolerantOptional(
            NotificationBackup.self, forKey: .notifications,
            label: "未完了通知設定")
        taskAddPermissions = container.tolerantOptional(
            TaskAddPermissionBackup.self, forKey: .taskAddPermissions,
            label: "タスク追加の許可設定")
        appLock = container.tolerantOptional(
            AppLockConfig.self, forKey: .appLock,
            label: "Face IDロック設定")
        shareSiteConfirmation = container.tolerantOptional(
            Bool.self, forKey: .shareSiteConfirmation,
            label: AppSettings.label(.shareSiteConfirmation))
        backupMain = container.tolerantOptional(
            BackupMainSettings.self, forKey: .backupMain,
            label: "本体バックアップ設定")
        // Read only so an older backup still decodes; the
        // old single destination is never restored.
        backupSync = container.tolerantOptional(
            BackupSyncSettings.self, forKey: .backupSync,
            label: "同期コピー設定")
        backupSyncDestinations = container.tolerantOptionalArray(
            BackupSyncDestinationSettings.self,
            forKey: .backupSyncDestinations,
            label: "同期コピー先")
        backupIncludeCookies = container.tolerantOptional(
            Bool.self, forKey: .backupIncludeCookies,
            label: AppSettings.label(.autoBackupIncludeCookies))
        backupCleanupAfterBackup = container.tolerantOptional(
            Bool.self, forKey: .backupCleanupAfterBackup,
            label: AppSettings.label(.autoBackupCleanupAfterBackup))
        pointsRecordRetentionDays = container.tolerantOptionalInt(
            forKey: .pointsRecordRetentionDays,
            label: AppSettings.label(.pointsRecordRetentionDays),
            range: 0...365)
        photoCacheLimitMB = container.tolerantOptionalInt(
            forKey: .photoCacheLimitMB,
            label: AppSettings.label(.photoCacheLimitMB),
            range: 1...1024)
        backupSavedPagesFrequency = container.tolerantOptional(
            String.self, forKey: .backupSavedPagesFrequency,
            label: AppSettings.label(
                .autoBackupSavedPagesFrequency))
        if let frequency = backupSavedPagesFrequency,
           !AppSettings.choices(.autoBackupSavedPagesFrequency)
            .contains(where: { $0.value == frequency }) {
            decoder.decodeIssues?.recordUnreadable(
                AppSettings.label(
                    .autoBackupSavedPagesFrequency))
            backupSavedPagesFrequency = nil
        }
        backupSavedPagesEveryCount =
            container.tolerantOptionalInt(
                forKey: .backupSavedPagesEveryCount,
                label: AppSettings.label(
                    .autoBackupSavedPagesEveryCount),
                range: 2...99)
        deletedTags = container.tolerantOptionalArray(
            CoreTagRecord.self, forKey: .deletedTags,
            label: "削除済みタグ")
        diagnosticEnabled = container.tolerantOptional(
            Bool.self, forKey: .diagnosticEnabled,
            label: AppSettings.label(.diagnosticEnabled))
        backgroundDiagnosticEnabled = container.tolerantOptional(
            Bool.self, forKey: .backgroundDiagnosticEnabled,
            label: AppSettings.label(.backgroundDiagnosticEnabled))
        backgroundDiagnosticIncludeInBackup =
            container.tolerantOptional(
                Bool.self,
                forKey: .backgroundDiagnosticIncludeInBackup,
                label: AppSettings.label(
                    .backgroundDiagnosticIncludeInBackup))
        backgroundDiagnosticLines =
            container.tolerantOptionalArray(
                String.self, forKey: .backgroundDiagnosticLines,
                label: "裏処理の診断記録")
    }
}

extension BackupCookie {
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = container.tolerant(String.self, forKey: .name, default: "",
                                  label: "Cookieの名前")
        value = container.tolerant(String.self, forKey: .value, default: "",
                                   label: "Cookieの値")
        domain = container.tolerant(String.self, forKey: .domain,
                                    default: "", label: "Cookieのドメイン")
        path = container.tolerant(String.self, forKey: .path, default: "",
                                  label: "Cookieのパス")
        expiresAt = container.tolerantOptional(
            Date.self, forKey: .expiresAt, label: "Cookieの有効期限")
        isSecure = container.tolerant(Bool.self, forKey: .isSecure,
                                      default: false,
                                      label: "CookieのSecure属性")
        isHTTPOnly = container.tolerant(Bool.self, forKey: .isHTTPOnly,
                                        default: false,
                                        label: "CookieのHttpOnly属性")
    }
}

extension BackupMainSettings {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // Written even when nil, so "no folder" stays
        // distinct from an older backup without the keys.
        try container.encode(folderName, forKey: .folderName)
        try container.encode(
            folderBookmark, forKey: .folderBookmark)
        try container.encodeIfPresent(
            generations, forKey: .generations)
        try container.encodeIfPresent(
            weekdays, forKey: .weekdays)
    }

    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        folderPresent = container.contains(.folderName)
            || container.contains(.folderBookmark)
        folderName = container.tolerantOptional(
            String.self, forKey: .folderName,
            label: "バックアップ保存先フォルダ")
        folderBookmark = container.tolerantOptional(
            Data.self, forKey: .folderBookmark,
            label: "バックアップ保存先フォルダ（ブックマーク）")
        generations = container.tolerantOptionalInt(
            forKey: .generations,
            label: AppSettings.label(.autoBackupGenerations),
            range: 1...100)
        weekdays = container.tolerantOptionalIntArray(
            forKey: .weekdays,
            label: AppSettings.label(.autoBackupWeekdays),
            range: 1...7)
    }
}

extension BackupSyncSettings {
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(folderName, forKey: .folderName)
        try container.encode(
            folderBookmark, forKey: .folderBookmark)
        try container.encodeIfPresent(
            generations, forKey: .generations)
        try container.encodeIfPresent(
            wifiOnly, forKey: .wifiOnly)
    }

    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        folderPresent = container.contains(.folderName)
            || container.contains(.folderBookmark)
        folderName = container.tolerantOptional(
            String.self, forKey: .folderName, label: "同期コピー先フォルダ")
        folderBookmark = container.tolerantOptional(
            Data.self, forKey: .folderBookmark,
            label: "同期コピー先フォルダ（ブックマーク）")
        generations = container.tolerantOptionalInt(
            forKey: .generations,
            label: "同期コピーの世代数",
            range: 0...100)
        wifiOnly = container.tolerantOptional(
            Bool.self, forKey: .wifiOnly,
            label: "同期コピーはWi-Fi時のみ")
    }
}

extension CombinedBackup {
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A file carrying only links or only settings still
        // reads: the absent side is empty / initial values.
        links = container.tolerantArray(
            LinkItem.self, forKey: .links, label: "サイト")
        settings = container.tolerant(
            SettingsBackup.self, forKey: .settings,
            default: SettingsBackup(), label: "設定")
        dayRecords = container.tolerantOptionalDictionary(
            DayRecord.self, forKey: .dayRecords, label: "記録・スタンプ")
        dailyNotePhotoDataByDayKey =
            container.tolerantOptionalDictionary(
                Data.self, forKey: .dailyNotePhotoDataByDayKey,
                label: "今日の一言の写真")
        doneHistory = container.tolerantOptionalArray(
            DoneHistoryEntry.self, forKey: .doneHistory, label: "済み履歴")
        pomodoroRecords = container.tolerantOptionalArray(
            PomodoroRecord.self, forKey: .pomodoroRecords,
            label: "ポモドーロ記録")
        siteStorage = container.tolerantOptionalDictionary(
            [String: String].self, forKey: .siteStorage,
            label: "サイトの記録")
        cookies = container.tolerantOptionalArray(
            BackupCookie.self, forKey: .cookies, label: "Cookie")
        deletionPendingLinks = container.tolerantOptionalArray(
            LinkItem.self, forKey: .deletionPendingLinks,
            label: "削除待ちサイト")
    }
}


enum ImportMode: String, CaseIterable, Identifiable {
    case add
    case replace
    case skip
    var id: String { rawValue }
    var label: String {
        switch self {
        case .add: return "追加"
        case .replace: return "置換"
        case .skip: return "読み込まない"
        }
    }
}

enum ImportConflictMode: String, CaseIterable, Identifiable {
    case keepCurrent
    case overwrite
    var id: String { rawValue }
    var label: String {
        switch self {
        case .keepCurrent: return "今あるものを残す"
        case .overwrite: return "読み込むもので上書き"
        }
    }
}

struct ImportOptions {
    var links: ImportMode = .add
    var tasks: ImportMode = .add
    var notifications: ImportMode = .add
    var novel: ImportMode = .add
    var novelConflict: ImportConflictMode = .keepCurrent
    var records: ImportMode = .add
    var recordsConflict: ImportConflictMode = .keepCurrent
    var appearanceAndBehavior: Bool = true
    /// Permission settings are imported only when checked here.
    var taskAddPermissions: Bool = false
    /// Face ID lock settings are imported only when checked here.
    var appLock: Bool = false
    /// Destination calendar chosen on the restore screen for
    /// 休みの日のカレンダー登録. Nil (not chosen) restores
    /// with no destination; the backup carries only the
    /// calendar name, never its identifier.
    var holidayCalendarID: String? = nil
    var holidayCalendarName: String? = nil
}

struct PendingBackup: Identifiable {
    let id = UUID()
    var links: [LinkItem]?
    var settings: SettingsBackup?
    var dayRecords: [String: DayRecord]?
    var dailyNotePhotoDataByDayKey: [String: Data]? = nil
    var doneHistory: [DoneHistoryEntry]? = nil
    var pomodoroRecords: [PomodoroRecord]? = nil
    var siteStorage: [String: [String: String]]? = nil
    var cookies: [BackupCookie]? = nil
    var deletionPendingLinks: [LinkItem]? = nil
    /// Saved-page catalogue from a ZIP backup that includes
    /// saved pages. Nil for a JSON backup and for a ZIP
    /// without saved pages: those restore no saved pages
    /// and leave the current ones alone, even on a replace.
    /// Saved pages are extracted only when the catalogue's
    /// `includesSavedPages` is set; a catalogue by itself
    /// never clears them.
    var savedPagesManifest: SavedPageBackupManifest? = nil
    /// 保存待ち recorded in a ZIP backup's catalogue,
    /// kept apart from the saved pages so a ZIP without
    /// saved-page bodies still restores it. Nil means the
    /// backup never recorded it (a JSON backup, or a ZIP
    /// written before 保存待ち existed): the current
    /// queue is left alone even on a replace. An empty
    /// array means it was recorded and nothing was
    /// waiting, so a replace clears the queue.
    var pendingSavedPages:
        [SavedPageBackupManifest.PendingSavedPage]? = nil
    /// Temporary copy of the chosen ZIP, kept until the
    /// restore is applied or the sheet is dismissed (the
    /// picked file itself is only reachable while picking).
    var savedPagesArchiveURL: URL? = nil
    /// Labels of fields that were not written in the file, and
    /// of fields that were written but could not be read. Both
    /// fell back to their initial values while decoding; the
    /// restore preview shows the ones the chosen options apply.
    var missingLabels: [String] = []
    var unreadableLabels: [String] = []
    /// Labels of items dropped because a later item carried
    /// the same ID as an earlier one (the first is kept).
    var duplicateLabels: [String] = []

    /// Drops later same-ID duplicates and normalises the
    /// novel domains, recording what was dropped so the
    /// restore preview can say so. Runs once when the file
    /// is read, before any counts are shown, so preview and
    /// restore agree.
    mutating func prepareForRestore() {
        var duplicates: [String] = []
        func deduped<T>(
            _ items: [T]?, label: String,
            id: (T) -> UUID, seen: inout Set<UUID>
        ) -> [T]? {
            guard let items else { return nil }
            var kept: [T] = []
            for item in items {
                if seen.insert(id(item)).inserted {
                    kept.append(item)
                } else if !duplicates.contains(label) {
                    duplicates.append(label)
                }
            }
            return kept
        }
        var siteIDs: Set<UUID> = []
        links = deduped(links, label: "サイト",
                        id: \.id, seen: &siteIDs)
        deletionPendingLinks = deduped(
            deletionPendingLinks, label: "削除待ちサイト",
            id: \.id, seen: &siteIDs)
        var historyIDs: Set<UUID> = []
        doneHistory = deduped(doneHistory, label: "済み履歴",
                              id: \.id, seen: &historyIDs)
        var pomodoroRecordIDs: Set<UUID> = []
        pomodoroRecords = deduped(
            pomodoroRecords, label: "ポモドーロ記録",
            id: \.id, seen: &pomodoroRecordIDs)
        if var settings {
            var reminderIDs: Set<UUID> = []
            settings.reminders = deduped(
                settings.reminders, label: "リマインダー",
                id: \.id, seen: &reminderIDs)
            if var notifications = settings.notifications {
                var ruleIDs: Set<UUID> = []
                notifications.rules = deduped(
                    notifications.rules,
                    label: "未完了通知ルール",
                    id: \.id, seen: &ruleIDs)
                var timeSignalIDs: Set<UUID> = []
                notifications.timeSignals = deduped(
                    notifications.timeSignals,
                    label: "時報",
                    id: \.id, seen: &timeSignalIDs)
                settings.notifications = notifications
            }
            if var tasks = settings.tasks {
                var definitionIDs: Set<UUID> = []
                tasks.definitions = deduped(
                    tasks.definitions, label: "タスク",
                    id: \.id, seen: &definitionIDs) ?? []
                var occurrenceIDs: Set<UUID> = []
                tasks.occurrences = deduped(
                    tasks.occurrences, label: "タスクの回",
                    id: \.id, seen: &occurrenceIDs) ?? []
                var templateIDs: Set<UUID> = []
                tasks.templates = deduped(
                    tasks.templates,
                    label: "タスクテンプレート",
                    id: \.id, seen: &templateIDs)
                if var archive = tasks.definitionArchive {
                    archive.deletedDefinitions = deduped(
                        archive.deletedDefinitions,
                        label: "削除したタスク定義",
                        id: \.id, seen: &definitionIDs) ?? []
                    var versionIDs: Set<UUID> = []
                    archive.versions = deduped(
                        archive.versions,
                        label: "タスク定義の表示用コピー",
                        id: \.id, seen: &versionIDs) ?? []
                    tasks.definitionArchive = archive
                }
                settings.tasks = tasks
            }
            var deletedTagIDs: Set<UUID> = []
            settings.deletedTags = deduped(
                settings.deletedTags, label: "削除済みタグ",
                id: \.id, seen: &deletedTagIDs)
            if let deletedTags = settings.deletedTags {
                var names: Set<String> = []
                settings.deletedTags = deletedTags.filter {
                    if names.insert($0.name).inserted {
                        return true
                    }
                    if !duplicates.contains("削除済みタグ") {
                        duplicates.append("削除済みタグ")
                    }
                    return false
                }
            }
            var periodIDs: Set<UUID> = []
            settings.dayPeriodOverrides = deduped(
                settings.dayPeriodOverrides,
                label: AppSettings.label(.dayPeriods),
                id: \.id, seen: &periodIDs)
            if let dayStyles = settings.dayStyles {
                var styleIDs: Set<String> = []
                settings.dayStyles = dayStyles.filter { style in
                    if styleIDs.insert(style.id).inserted {
                        return true
                    }
                    if !duplicates.contains(AppSettings.label(.dayStyles)) {
                        duplicates.append(AppSettings.label(.dayStyles))
                    }
                    return false
                }
            }
            if let categories = settings.categories {
                var seen: Set<String> = []
                settings.categories = categories.filter {
                    if seen.insert($0).inserted { return true }
                    if !duplicates.contains("タグ") {
                        duplicates.append("タグ")
                    }
                    return false
                }
            }
            if let novel = settings.novelSettings {
                let normalized = novel.normalizedForImport()
                settings.novelSettings = normalized.settings
                if !normalized.dropped.isEmpty,
                   !unreadableLabels.contains(
                       "小説ドメイン別設定") {
                    unreadableLabels.append("小説ドメイン別設定")
                }
                if !normalized.colliding.isEmpty,
                   !duplicates.contains("小説ドメイン別設定") {
                    duplicates.append("小説ドメイン別設定")
                }
            }
            self.settings = settings
        }
        duplicateLabels = duplicates
    }
}

extension PendingBackup {
    /// The items that will fall back to their initial values
    /// under the chosen restore options, split into "not
    /// written in the file" and "written but unreadable".
    /// The computed part mirrors finishImport exactly: with
    /// 見た目・動作設定 applied, anything the file does not
    /// carry becomes its initial value instead of keeping this
    /// device's current value, and the same holds for the
    /// replaced link / notification / novel settings. The
    /// labels recorded while decoding (missing required fields
    /// and mistyped fields) are merged in, keeping only the
    /// ones the chosen options actually apply.
    func initialValueLabels(
        options: ImportOptions
    ) -> (missing: [String], unreadable: [String]) {
        var computed: [String] = []
        if options.appearanceAndBehavior, let settings {
            if let appearance = settings.appearance {
                if appearance.points == nil {
                    computed.append(AppSettings.label(.themeSettings))
                }
                if appearance.widgetDefaults == nil {
                    computed.append("ウィジェットの既定値")
                }
                if appearance.widgetPhoto == nil
                    && appearance.widgetPhotoData == nil {
                    computed.append(AppSettings.label(.widgetPhotoSettings))
                }
                if appearance.liveActivityPhoto == nil
                    && appearance.liveActivityPhotoData == nil {
                    computed.append(AppSettings.label(.liveActivityPhotoSettings))
                }
            } else {
                computed.append(contentsOf: [
                    "見た目設定", "ポイント・テーマ",
                    "ウィジェットの既定値", "ウィジェットの背景写真",
                    "Live Activityの背景写真"
                ])
            }
            if let behavior = settings.behavior {
                if behavior.pomodoro == nil {
                    // The phase-end announcement choices
                    // are kept when the file does not carry
                    // them, so they are not initial values.
                    computed.append(
                        "ポモドーロ設定（終了時の知らせを除く）")
                }
                if behavior.health == nil {
                    computed.append(AppSettings.label(.healthSteps))
                }
                if behavior.weather == nil {
                    computed.append(AppSettings.label(.weatherTasks))
                }
                if behavior.timeouts == nil {
                    computed.append(AppSettings.label(.timeoutSettings))
                }
                if behavior.holidayCalendarEventTitle == nil {
                    computed.append(AppSettings.label(
                        .holidayCalendarEventTitle))
                }
                if behavior.dayKindNotificationStarts == nil {
                    // A backup from before this setting
                    // restores every 過ごし方 to 「いつも通り」.
                    computed.append(AppSettings.label(
                        .dayKindNotificationStarts))
                }
            } else {
                computed.append(contentsOf: [
                    "動作設定", "ポモドーロ設定（終了時の知らせを除く）",
                    AppSettings.label(.healthSteps),
                    AppSettings.label(.weatherTasks),
                    AppSettings.label(.timeoutSettings),
                    AppSettings.label(.holidayCalendarEventTitle),
                    AppSettings.label(.dayKindNotificationStarts)
                ])
            }
            if settings.globalPageZoom == nil {
                computed.append(AppSettings.label(.globalPageZoom))
            }
            if settings.badgeTarget == nil {
                computed.append(AppSettings.label(.badgeTarget))
            }
            if settings.badgeTargetsByWeekday == nil {
                computed.append(AppSettings.label(.badgeTargetsByWeekday))
            }
            if settings.badgeCountMode == nil {
                computed.append(AppSettings.label(.badgeCountMode))
            }
            if settings.swipeSwapped == nil {
                computed.append(AppSettings.label(.swipeSwapped))
            }
            if settings.shareSiteConfirmation == nil {
                computed.append(AppSettings.label(.shareSiteConfirmation))
            }
            // Backup destination / generations / weekdays,
            // sync copy, cookie inclusion, cleanup and
            // 日替わり時刻 keep the current values when the
            // file does not carry them, so they never appear
            // here as becoming initial values.
        }
        if options.links == .replace, let settings {
            if settings.dayStyles == nil {
                // An older backup carries no 過ごし方 list:
                // replacing leaves 通常の日 and 休みの日 only.
                computed.append(AppSettings.label(.dayStyles))
            }
            if settings.tagColors == nil {
                computed.append("タグの色")
            }
            if settings.tagDisplayOrder == nil {
                computed.append("タグの表示順")
            }
            if settings.badgeWeekdaysByTag == nil {
                computed.append(AppSettings.label(.badgeWeekdaysByTag))
            }
        }
        // Notification / novel single settings and the
        // addable rules, reminders and domains keep the
        // current values when the file does not carry them,
        // in replace mode too, so nothing is computed here.

        // Which option applies a recorded label. A label whose
        // option is off keeps this device's current value, so
        // it must not be shown as becoming an initial value.
        func isApplied(_ label: String, missing: Bool) -> Bool {
            if missing {
                switch label {
                case "サイト":
                    return options.links == .replace
                case "リマインダー", "未完了通知ルール", "時報":
                    return options.notifications == .replace
                case "タスク", "タスクの回", "タグの種類":
                    return options.tasks == .replace
                default:
                    break
                }
            }
            // Field labels from the task / notification /
            // novel decoders carry their owner's prefix.
            if label.hasPrefix("タスク定義の")
                || label.hasPrefix("タスク回の")
                || label.hasPrefix("テンプレートの") {
                return options.tasks != .skip
            }
            if label.hasPrefix("未完了通知ルールの")
                || label.hasPrefix("時報の") {
                return options.notifications != .skip
            }
            if label.hasPrefix("小説ドメイン別設定（") {
                return options.novel != .skip
            }
            if label.hasPrefix("天気で作成するタスクの開始")
                || label.hasPrefix("ヘルスケア歩数") {
                return options.appearanceAndBehavior
            }
            let linkLabels = [
                "サイト", "サイトの識別子", "サイトの名前", "サイトのURL",
                "ピン留め", "最後に開いた日時", "サイトのタグ",
                "サイトごとの取得条件", "最後に確認した日時",
                "サイトごとのページ拡大率", "サイトのメモ", "リンク切れの印",
                "サイトの登録日時", "アーカイブ", "済みにした日時",
                "今日はやらないにした日時", "任意サイト", "更新対象外",
                "サイトの開始時刻（時）", "サイトの開始時刻（分）",
                "サイトの目安時間", "サイトの開始日時",
                "サイトの前回の実際時間", "保存ページの消し方",
                "タグ", "タグの色", "タグの表示順",
                AppSettings.label(.badgeWeekdaysByTag), AppSettings.label(.badgeDaySelectionsByTag),
                AppSettings.label(.dayPeriods), AppSettings.label(.dayStyles),
                "タグバーに出さないタグ",
                "削除済みタグ", "削除待ちサイト"
            ]
            if linkLabels.contains(label) {
                return options.links != .skip
            }
            if label == AppSettings.label(.hideEmptyTags) {
                // A single setting: only a replace changes it.
                return options.links == .replace
            }
            let taskLabels = [
                "タスク", "タスクの回", "タグの種類", "タスクの写真",
                "タスクテンプレート", "タスクテンプレートの写真",
                "削除済みタスク・表示用コピー", "削除したタスク定義",
                "タスク定義の表示用コピー",
                "削除したタスク・表示用コピーの写真",
                "タスクの識別子", "タスクの名前", "タスクの開始時刻（時）",
                "タスクの開始時刻（分）", "タスクの曜日",
                "タスクの繰り返しの種類", "タスクの繰り返し間隔",
                "タスクの毎月の日", "タスクの毎年の月",
                "タスクの目安時間", "タスクの期限時刻（時）",
                "タスクの期限時刻（分）",
                "タスクの今回分の開始時刻（時）",
                "タスクの今回分の開始時刻（分）",
                "タスクの今回分の目安時間",
                "タスクの今回分の期限時刻（時）",
                "タスクの今回分の期限時刻（分）",
                "タスクテンプレートの開始時刻（時）",
                "タスクテンプレートの開始時刻（分）",
                "タスクテンプレートの曜日",
                "タスクテンプレートの繰り返しの種類",
                "タスクテンプレートの繰り返し間隔",
                "タスクテンプレートの毎月の日",
                "タスクテンプレートの毎年の月",
                "タスクテンプレートの目安時間",
                "タスクテンプレートの期限時刻（時）",
                "タスクテンプレートの期限時刻（分）"
            ]
            if taskLabels.contains(label) {
                return options.tasks != .skip
            }
            if label == AppSettings.label(.dayBoundaryMinutes) {
                // 日替わり時刻 is a behavior setting; a task
                // replace alone never changes it.
                return options.appearanceAndBehavior
            }
            let notificationLabels = [
                "リマインダー", "リマインダーの識別子",
                "リマインダーの文面", "リマインダーの時刻（時）",
                "リマインダーの時刻（分）", "リマインダーの繰り返し",
                "リマインダーの通知", "リマインダーで開くサイト",
                "リマインダーの曜日", "リマインダーの条件",
                "繰り返しの種類", "繰り返しの曜日", "繰り返しの日",
                "繰り返しの間隔", "繰り返しの月",
                "繰り返しの通常の日へのずらし", "繰り返しの開始日",
                "繰り返しの終了日",
                "未完了通知ルール",
                "未完了通知ルールの開始時刻（時）",
                "未完了通知ルールの開始時刻（分）",
                "未完了通知ルールの繰り返し間隔",
                "未完了通知ルールの最大回数",
                "未完了通知ルールの終了時刻",
                "時報", "時報の時刻（時）", "時報の時刻（分）"
            ]
            if notificationLabels.contains(label) {
                return options.notifications != .skip
            }
            // Single notification settings change only on a
            // replace; an add keeps the current values.
            let notificationSingleLabels = [
                AppSettings.label(.signingEnabled),
                AppSettings.label(.signingHour),
                AppSettings.label(.signingMinute),
                AppSettings.label(.signingShortcutName),
                AppSettings.label(.notificationMaster),
                AppSettings.label(.notificationSnoozeMinutes),
                AppSettings.label(.clearYesterdayDeliveredNotifications),
                "未完了通知設定", "署名期限（手動）",
                AppSettings.label(.backupReminderEnabled),
                AppSettings.label(.backupReminderDays),
                AppSettings.label(.backupReminderHour),
                AppSettings.label(.backupReminderMinute)
            ]
            if notificationSingleLabels.contains(label) {
                return options.notifications == .replace
            }
            let novelLabels = [
                AppSettings.label(.novelSettings), "小説の続き位置",
                "小説の話一覧", "小説ドメイン", "小説ドメイン別設定",
                "小説ドメインの同時アクセス数",
                "小説ドメインの待ち時間",
                "小説ドメインの先取り件数",
                "小説ドメイン別設定（先取り件数）",
                "小説ドメイン別設定（一括更新の先取り件数）",
                "小説ドメイン別設定（個別更新の先取り件数）",
                "小説ドメインの先取り基準",
                "小説ドメインの自動更新間隔"
            ]
            if novelLabels.contains(label) {
                return options.novel != .skip
            }
            let novelSingleLabels = [
                "小説モード", "小説モードのバーの位置",
                "小説モードの自動送り", "小説モードの自動送りの秒数",
                "小説モードの文字サイズ", "小説モードの背景色"
            ]
            if novelSingleLabels.contains(label) {
                return options.novel == .replace
            }
            let recordLabels = [
                "記録・スタンプ", "済んだ数", "対象の数",
                "今日はやらないにしたかどうか", "今日の一言",
                "任意サイトの済んだ数", "今日の一言の写真", "期限切れの数",
                "済み履歴", "済み履歴の識別子", "済み履歴の日時",
                "サイトの記録", "Cookie", "Cookieの名前",
                "Cookieの値", "Cookieのドメイン", "Cookieのパス",
                "Cookieの有効期限", "CookieのSecure属性",
                "CookieのHttpOnly属性"
            ]
            if recordLabels.contains(label) {
                return options.records != .skip
            }
            let permissionLabels = [
                "タスク追加の許可設定",
                AppSettings.label(.linkTaskAddAllowed),
                AppSettings.label(.linkTaskAddConfirmation),
                AppSettings.label(.shortcutTaskAddAllowed),
                AppSettings.label(.shortcutTaskAddConfirmation)
            ]
            if permissionLabels.contains(label) {
                return options.taskAddPermissions
            }
            let appLockLabels = [
                "Face IDロック設定",
                AppSettings.label(.appLockEnabled),
                AppSettings.label(.appLockDelayMinutes),
                AppSettings.label(.appLockWidgetDisplay),
                AppSettings.label(.appLockNotificationDisplay),
                AppSettings.label(.appLockWatchHideTitles)
            ]
            if appLockLabels.contains(label) {
                return options.appLock
            }
            let appearanceLabels = [
                "設定",
                AppSettings.label(.displayMode),
                AppSettings.label(.initialCategory),
                AppSettings.label(.checkTiming),
                AppSettings.label(.sortMode),
                AppSettings.label(.startupMode),
                AppSettings.label(.globalPageZoom),
                AppSettings.label(.badgeTarget),
                AppSettings.label(.badgeTargetsByWeekday),
                AppSettings.label(.swipeSwapped),
                AppSettings.label(.badgeCountMode),
                "見た目設定", "動作設定",
                AppSettings.label(.shareSiteConfirmation),
                "同期コピー設定", "同期コピー先",
                "同期コピー先の名前",
                "同期コピー先フォルダ",
                "同期コピー先フォルダ（ブックマーク）",
                "同期コピーの世代数",
                "同期コピーはWi-Fi時のみ",
                "同期コピー先のオンオフ",
                "本体バックアップ設定", "本体バックアップ先フォルダ",
                "本体バックアップ先フォルダ（ブックマーク）",
                AppSettings.label(.autoBackupGenerations),
                AppSettings.label(.autoBackupWeekdays),
                AppSettings.label(.dayBoundaryMinutes),
                "天気で作成するタスクの開始時刻（時）",
                "天気で作成するタスクの開始時刻（分）",
                "ヘルスケア歩数の目標",
                "ヘルスケア歩数の区間目標",
                AppSettings.label(.autoBackupIncludeCookies),
                AppSettings.label(.autoBackupCleanupAfterBackup),
                AppSettings.label(.autoBackupSavedPagesFrequency),
                AppSettings.label(.autoBackupSavedPagesEveryCount),
                AppSettings.label(.bearName),
                AppSettings.label(.themeColor),
                AppSettings.label(.bearAccessory),
                AppSettings.label(.bearScarfColor),
                AppSettings.label(.fontStyle),
                AppSettings.label(.fontSizeMode),
                AppSettings.label(.listFontSize),
                AppSettings.label(.character),
                AppSettings.label(.characterNames),
                AppSettings.label(.characterDisplayMode),
                AppSettings.label(.roomBackgroundMode),
                AppSettings.label(.appearanceMode),
                AppSettings.label(.showPhrase),
                AppSettings.label(.showDoneProgress),
                AppSettings.label(.showProgressBar),
                AppSettings.label(.showTodayDecorations),
                AppSettings.label(.showDonePraise),
                AppSettings.label(.listOverdueColor),
                AppSettings.label(.seenUnlockIDs),
                AppSettings.label(.unseenUnlockIDs),
                AppSettings.label(.customBackgroundEnabled),
                AppSettings.label(.customBackgroundMode),
                AppSettings.label(.customBackgroundScale),
                AppSettings.label(.customBackgroundOffsetX),
                AppSettings.label(.customBackgroundOffsetY),
                "背景画像", "アプリアイコン",
                AppSettings.label(.themeSettings),
                "ウィジェットの既定値",
                AppSettings.label(.widgetFontSize),
                AppSettings.label(.widgetTextColor),
                AppSettings.label(.widgetPhotoSettings),
                "ウィジェットの背景写真（画像）",
                AppSettings.label(.liveActivityPhotoSettings),
                "Live Activityの背景写真（画像）",
                AppSettings.label(.siteSettingsSort),
                AppSettings.label(.watchScope),
                AppSettings.label(.watchIncludeOptional),
                AppSettings.label(.moveDoneToBottom),
                AppSettings.label(.hideDoneToday),
                AppSettings.label(.doneDisplayMode),
                AppSettings.label(.wifiPrefetch),
                AppSettings.label(.futureRepeatPreviewEnabled),
                AppSettings.label(.futureRepeatPreviewDays),
                AppSettings.label(.pomodoroSettings),
                AppSettings.label(.healthSteps),
                AppSettings.label(.weatherTasks),
                AppSettings.label(.timeoutSettings),
                AppSettings.label(.holidayCalendarEventTitle),
                AppSettings.label(.holidayCalendarName),
                AppSettings.label(.dayKindNotificationStarts)
            ]
            if appearanceLabels.contains(label) {
                return options.appearanceAndBehavior
            }
            // A label recorded by a decoder outside this file:
            // warn rather than hide it.
            return true
        }

        var unreadable: [String] = []
        for label in unreadableLabels
        where isApplied(label, missing: false)
            && !unreadable.contains(label) {
            unreadable.append(label)
        }
        var missing: [String] = []
        for label in computed + missingLabels
        where isApplied(label, missing: true)
            && !missing.contains(label)
            && !unreadable.contains(label) {
            missing.append(label)
        }
        return (missing: missing, unreadable: unreadable)
    }
}

struct ImportPreview {
    var linkText: String?
    var taskText: String?
    var notificationText: String?
    var novelText: String?
    var recordText: String?
    var appearanceText: String?
}

/// Frames of visible list/card rows in global coordinates.
struct CardFramesPreferenceKey: PreferenceKey {
    static var defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

/// Character tap area that lets taps through to a list/card row
/// underneath: it only receives the tap where no card is present,
/// so card operations always win over the character speech bubble.
struct CharacterTapArea: UIViewRepresentable {
    var cardFrames: [CGRect]
    var onTap: () -> Void

    final class TapView: UIView {
        var cardFrames: [CGRect] = []
        var onTap: (() -> Void)?

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            let globalPoint = convert(point, to: nil)
            if cardFrames.contains(where: { $0.contains(globalPoint) }) {
                return nil
            }
            return super.hitTest(point, with: event)
        }

        @objc func handleTap() { onTap?() }
    }

    func makeUIView(context: Context) -> TapView {
        let view = TapView()
        view.backgroundColor = .clear
        view.addGestureRecognizer(UITapGestureRecognizer(target: view, action: #selector(TapView.handleTap)))
        return view
    }

    func updateUIView(_ view: TapView, context: Context) {
        view.cardFrames = cardFrames
        view.onTap = onTap
    }
}

struct ContentView: View {
    @StateObject private var store = LinkStore()
    @StateObject private var browserSession = BrowserSession()
    @StateObject private var reminderStore = ReminderStore()
    @StateObject private var notificationStore = RemainingNotificationStore()
    @StateObject private var taskStore = TaskStore()
    @StateObject private var rewardPoints = RewardPointsStore()
    @StateObject private var healthSteps = HealthStepsStore()
    @StateObject private var weatherTasks = WeatherTaskStore()
    @ObservedObject private var appLockGate = AppLockGate.shared
    @State private var pendingLockedURL: URL?
    @State private var linkAddAuthInProgress = false
    @State private var notificationRefreshTask: Task<Void, Never>?
    /// Coalescing state for `refreshNotifications`: calls
    /// arriving in the same run-loop turn (an explicit
    /// call plus the change observers for the same
    /// operation) run the update set once, with the
    /// merged flags and every completion kept.
    @State private var refreshScheduled = false
    @State private var refreshRequestPermission = false
    @State private var refreshFirstLaunch = false
    @State private var refreshReassertPriority = false
    @State private var refreshRebuildLiveActivities = false
    @State private var refreshCompletions: [() -> Void] = []
    @State private var watchPublishScheduled = false
    /// Completions waiting for the notification rebuild;
    /// kept across a superseding refresh so none is lost
    /// when the previous rebuild is cancelled.
    @State private var notificationCompletions: [() -> Void] = []
    @ObservedObject private var novelStore = NovelStore.shared
    @ObservedObject private var novelPrefetch = NovelPrefetchCoordinator.shared
    /// Held like the other settings screens hold them
    /// (`@State`, loaded once): 直近順 reads the near
    /// range / priority from here instead of loading
    /// the settings again on every list calculation.
    /// Refreshed when the app becomes active and when
    /// a sheet that can change them is dismissed.
    @State private var pomodoroSettings =
        PomodoroStore.loadSettings()
    @State private var showingReminders = false
    @State private var showingDayPeriods = false
    @State private var showingAppLockSettings = false
    /// Which behavior-settings heading is open (nil = all closed).
    @State private var expandedBehaviorSection: String?
    @State private var novelEditingDomain: String?
    @State private var pendingHealthSettingsExpansion = false
    @State private var pendingBehaviorSettingsExpansion: String?
    @AppStorage(AppSettings.key(.displayMode)) private var displayModeRaw = AppSettings.defaultString(.displayMode)
    @State private var searchText = ""
    @FocusState private var searchFocused: Bool
    @State private var editingItem: LinkItem?
    @State private var showingAdd = false
    @State private var showingAddTask = false
    @State private var showingPasteLink = false
    @State private var pastedLinkText = ""
    @State private var pastedLinkMessage: String?
    @State private var editingTaskDefinition: TaskDefinition?
    /// Notice for the definition editor when it was opened
    /// from a completed task.
    @State private var definitionEditNotice: String?
    @State private var editingTaskOccurrence: TaskCardData?
    /// Previous/next order captured when the task editor was
    /// opened from the normal or future list.
    @State private var taskEditNavigationItems:
        [TaskEditNavigationItem] = []
    @State private var taskEditNavigationEnabled = false
    /// Repeat whose 「タスクを作成」 creation screen is open.
    @State private var creatingTaskDefinition: TaskDefinition?
    /// Card whose 「新規タスクを作成」 screen is open.
    @State private var creatingFromCard: TaskCardData?
    /// Task whose settings are being saved as a template (name alert).
    @State private var templateSaveDefinition: TaskDefinition?
    @State private var newCategoryKind: TagKind = .normal
    @State private var lastLogicalDay = DayBoundary.logicalDay(for: Date())
    @State private var browsingItem: LinkItem?
    @State private var showingImporter = false
    @State private var message: String?
    @AppStorage(AppSettings.key(.initialCategory)) private var initialCategory = AppSettings.defaultString(.initialCategory)
    @AppStorage(AppSettings.key(.checkTiming)) private var globalCheckTimingRaw = AppSettings.defaultString(.checkTiming)
    @AppStorage(AppSettings.key(.sortMode)) private var sortModeRaw = AppSettings.defaultString(.sortMode)
    @AppStorage(AppSettings.key(.startupMode)) private var startupModeRaw = AppSettings.defaultString(.startupMode)
    @AppStorage(AppSettings.key(.globalPageZoom)) private var globalPageZoom = AppSettings.defaultDouble(.globalPageZoom)
    @AppStorage(AppSettings.key(.badgeTarget)) private var badgeTarget = AppSettings.defaultString(.badgeTarget)
    @AppStorage(AppSettings.key(.badgeTargetsByWeekday)) private var badgeTargetsByWeekdayRaw = AppSettings.defaultString(.badgeTargetsByWeekday)
    // Empty means "not migrated yet": the tag/weekday view is derived from the
    // legacy standard + weekday-override settings until first edited.
    @AppStorage(AppSettings.key(.badgeWeekdaysByTag)) private var badgeWeekdaysByTagRaw = AppSettings.defaultString(.badgeWeekdaysByTag)
    // Empty means no unified day selections yet: they are derived from
    // the weekday settings above until first edited.
    @AppStorage(AppSettings.key(.badgeDaySelectionsByTag)) private var badgeDaySelectionsByTagRaw = AppSettings.defaultString(.badgeDaySelectionsByTag)
    /// Registered 通常の日／休みの日 periods (DayPeriodStore defaults).
    @State private var dayPeriods: [DayPeriodOverride] = DayPeriodStore.load()
    @AppStorage(AppSettings.key(.badgeCountMode)) private var badgeCountModeRaw = AppSettings.defaultString(.badgeCountMode)
    @AppStorage(AppSettings.key(.siteSettingsSort)) private var siteSettingsSortRaw = AppSettings.defaultString(.siteSettingsSort)
    @AppStorage(AppSettings.key(.swipeSwapped)) private var swipeSwapped = AppSettings.defaultBool(.swipeSwapped)
    @AppStorage(AppSettings.key(.linkTaskAddAllowed)) private var linkTaskAddAllowed = AppSettings.defaultBool(.linkTaskAddAllowed)
    @AppStorage(AppSettings.key(.linkTaskAddConfirmation)) private var linkTaskAddConfirmation = AppSettings.defaultBool(.linkTaskAddConfirmation)
    @AppStorage(AppSettings.key(.shortcutTaskAddAllowed)) private var shortcutTaskAddAllowed = AppSettings.defaultBool(.shortcutTaskAddAllowed)
    @AppStorage(AppSettings.key(.shortcutTaskAddConfirmation)) private var shortcutTaskAddConfirmation = AppSettings.defaultBool(.shortcutTaskAddConfirmation)
    @AppStorage(AppSettings.key(.shareSiteConfirmation)) private var shareSiteConfirmation = AppSettings.defaultBool(.shareSiteConfirmation)
    @AppStorage(AppSettings.key(.diagnosticEnabled)) private var diagnosticEnabled = AppSettings.defaultBool(.diagnosticEnabled)
    @AppStorage(AppSettings.key(.backgroundDiagnosticEnabled)) private var backgroundDiagnosticEnabled = AppSettings.defaultBool(.backgroundDiagnosticEnabled)
    @AppStorage(AppSettings.key(.backgroundDiagnosticIncludeInBackup)) private var backgroundDiagnosticIncludeInBackup = AppSettings.defaultBool(.backgroundDiagnosticIncludeInBackup)
    @AppStorage(AppSettings.key(.appLockEnabled)) private var appLockEnabled = AppSettings.defaultBool(.appLockEnabled)
    @AppStorage(AppSettings.key(.appLockDelayMinutes)) private var appLockDelayMinutes = AppSettings.defaultInt(.appLockDelayMinutes)
    @AppStorage(AppSettings.key(.appLockWidgetDisplay)) private var appLockWidgetDisplayRaw = AppSettings.defaultString(.appLockWidgetDisplay)
    @AppStorage(AppSettings.key(.appLockNotificationDisplay)) private var appLockNotificationDisplayRaw = AppSettings.defaultString(.appLockNotificationDisplay)
    @AppStorage(AppSettings.key(.appLockWatchHideTitles)) private var appLockWatchHideTitles = AppSettings.defaultBool(.appLockWatchHideTitles)
    /// Task waiting on the confirmation screen (from a link or a
    /// Shortcut), shown in the ordinary task editor.
    @State private var pendingTaskConfirmation: TaskDefinition?
    @AppStorage(AppSettings.key(.watchScope)) private var watchScopeRaw = AppSettings.defaultString(.watchScope)
    @AppStorage(AppSettings.key(.watchIncludeOptional)) private var watchIncludeOptional = AppSettings.defaultBool(.watchIncludeOptional)
    @AppStorage(AppSettings.key(.widgetTag)) private var widgetTag = AppSettings.defaultString(.widgetTag)
    @AppStorage(AppSettings.key(.widgetScope)) private var widgetScopeRaw = AppSettings.defaultString(.widgetScope)
    @AppStorage(AppSettings.key(.widgetIncludeOptional)) private var widgetIncludeOptional = AppSettings.defaultBool(.widgetIncludeOptional)
    @AppStorage(AppSettings.key(.widgetBackground)) private var widgetBackgroundRaw = AppSettings.defaultString(.widgetBackground)
    @AppStorage(AppSettings.key(.widgetShowCharacter)) private var widgetShowCharacter = AppSettings.defaultBool(.widgetShowCharacter)
    @AppStorage(AppSettings.key(.widgetShowRowBackground)) private var widgetShowRowBackground = AppSettings.defaultBool(.widgetShowRowBackground)
    @AppStorage(AppSettings.key(.widgetHomeActionMode)) private var widgetHomeActionModeRaw = AppSettings.defaultString(.widgetHomeActionMode)
    @AppStorage(AppSettings.key(.widgetLockActionMode)) private var widgetLockActionModeRaw = AppSettings.defaultString(.widgetLockActionMode)
    @AppStorage(AppSettings.key(.widgetFontSize)) private var widgetFontSizeRaw = AppSettings.defaultString(.widgetFontSize)
    @AppStorage(AppSettings.key(.widgetTextColor)) private var widgetTextColorRaw = AppSettings.defaultString(.widgetTextColor)
    @AppStorage(AppSettings.key(.widgetPhotoSettings)) private var widgetPhotoSettingsRaw = AppSettings.defaultString(.widgetPhotoSettings)
    @AppStorage(AppSettings.key(.liveActivityPhotoSettings)) private var liveActivityPhotoSettingsRaw = AppSettings.defaultString(.liveActivityPhotoSettings)
    @AppStorage(AppSettings.key(.moveDoneToBottom)) private var moveDoneToBottom = AppSettings.defaultBool(.moveDoneToBottom)
    @AppStorage(AppSettings.key(.hideDoneToday)) private var hideDoneToday = AppSettings.defaultBool(.hideDoneToday)
    @AppStorage(AppSettings.key(.doneDisplayMode)) private var doneDisplayModeRaw = AppSettings.defaultString(.doneDisplayMode)
    /// How today's finished entries are shown while the
    /// 「今日済みを隠す」 setting is on. The button cycles
    /// mixed (in place) -> finished at the bottom -> hidden
    /// -> mixed ...; it starts hidden each launch.
    private enum FinishedTodayDisplay {
        case hidden, mixed, bottom
        var next: FinishedTodayDisplay {
            switch self {
            case .hidden: return .mixed
            case .mixed: return .bottom
            case .bottom: return .hidden
            }
        }
    }
    @State private var finishedTodayDisplay: FinishedTodayDisplay = .hidden
    @AppStorage(AppSettings.key(.wifiPrefetch)) private var wifiPrefetch = AppSettings.defaultBool(.wifiPrefetch)
    /// Future-task list: show scheduled repeat occurrences as
    /// a preview, and for how many days.
    @AppStorage(AppSettings.key(.futureRepeatPreviewEnabled))
    private var futureRepeatPreviewEnabled = AppSettings.defaultBool(.futureRepeatPreviewEnabled)
    @AppStorage(AppSettings.key(.futureRepeatPreviewDays))
    private var futureRepeatPreviewDays =
        AppSettings.defaultInt(.futureRepeatPreviewDays)
    /// First day of the future repeat preview. Not stored:
    /// reset to the logical tomorrow every time the future
    /// list opens.
    @State private var futureRepeatPreviewStartDay =
        FutureRepeatPreviewSettings.defaultStartDay()
    @AppStorage(AppSettings.key(.bearName)) private var bearName = AppSettings.defaultString(.bearName)
    @AppStorage(AppSettings.key(.themeColor)) private var themeColorRaw = AppSettings.defaultString(.themeColor)
    @AppStorage(AppSettings.key(.bearAccessory)) private var bearAccessory = AppSettings.defaultString(.bearAccessory)
    @AppStorage(AppSettings.key(.bearScarfColor)) private var bearScarfColorRaw = AppSettings.defaultString(.bearScarfColor)
    @AppStorage(AppSettings.key(.fontStyle)) private var fontStyleRaw = AppSettings.defaultString(.fontStyle)
    /// "app" keeps the in-app font size; "system" follows the
    /// iPhone Dynamic Type setting, capped to avoid breaking rows.
    @AppStorage(AppSettings.key(.fontSizeMode)) private var fontSizeModeRaw = AppSettings.defaultString(.fontSizeMode)
    /// Unified list font size. Empty until migrated from the legacy
    /// fontStyle ("large") / fontSizeMode ("system") pair.
    @AppStorage(AppSettings.key(.listFontSize)) private var listFontSizeRaw = AppSettings.defaultString(.listFontSize)
    @AppStorage(AppSettings.key(.character)) private var characterRaw = AppSettings.defaultString(.character)
    @AppStorage(AppSettings.key(.characterNames)) private var characterNamesRaw = AppSettings.defaultString(.characterNames)
    @AppStorage(AppSettings.key(.characterDisplayMode)) private var characterDisplayModeRaw = AppSettings.defaultString(.characterDisplayMode)
    @AppStorage(AppSettings.key(.roomBackgroundMode)) private var roomBackgroundModeRaw = AppSettings.defaultString(.roomBackgroundMode)
    @AppStorage(AppSettings.key(.appearanceMode)) private var appearanceModeRaw = AppSettings.defaultString(.appearanceMode)
    @AppStorage(AppSettings.key(.showPhrase)) private var showPhrase = AppSettings.defaultBool(.showPhrase)
    @AppStorage(AppSettings.key(.showDoneProgress)) private var showDoneProgress = AppSettings.defaultBool(.showDoneProgress)
    @AppStorage(AppSettings.key(.showProgressBar)) private var showProgressBar = AppSettings.defaultBool(.showProgressBar)
    @AppStorage(AppSettings.key(.showTodayDecorations)) private var showTodayDecorations = AppSettings.defaultBool(.showTodayDecorations)
    @AppStorage(AppSettings.key(.showDonePraise)) private var showDonePraise = AppSettings.defaultBool(.showDonePraise)
    /// List-only 超過の色 for the play/pause icons, kept separate
    /// from the Dynamic Island one. Defaults to light red.
    @AppStorage(AppSettings.key(.listOverdueColor))
    private var listOverdueColorRaw = AppSettings.defaultString(.listOverdueColor)
    /// Refreshed by the existing once-a-minute timer so an open
    /// list recolours its play/pause icons when a start time or
    /// deadline passes, without any new polling.
    @State private var listNow = Date()
    @AppStorage(AppSettings.key(.seenUnlockIDs)) private var seenUnlockIDsRaw = AppSettings.defaultString(.seenUnlockIDs)
    @AppStorage(AppSettings.key(.unseenUnlockIDs)) private var unseenUnlockIDsRaw = AppSettings.defaultString(.unseenUnlockIDs)
    @AppStorage(AppSettings.key(.customBackgroundEnabled)) private var customBackgroundEnabled = AppSettings.defaultBool(.customBackgroundEnabled)
    @AppStorage(AppSettings.key(.customBackgroundMode)) private var customBackgroundModeRaw = AppSettings.defaultString(.customBackgroundMode)
    @AppStorage(AppSettings.key(.customBackgroundScale)) private var customBackgroundScale = AppSettings.defaultDouble(.customBackgroundScale)
    @AppStorage(AppSettings.key(.customBackgroundOffsetX)) private var customBackgroundOffsetX = AppSettings.defaultDouble(.customBackgroundOffsetX)
    @AppStorage(AppSettings.key(.customBackgroundOffsetY)) private var customBackgroundOffsetY = AppSettings.defaultDouble(.customBackgroundOffsetY)
    @AppStorage(AppSettings.key(.customBackgroundVersion)) private var customBackgroundVersion = AppSettings.defaultInt(.customBackgroundVersion)
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.dynamicTypeSize) private var systemDynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var pendingIndividualCheckIDs: Set<UUID> = []
    @State private var individualCheckKinds: [UUID: CheckFetchKind] = [:]
    @State private var successfulCheckIDs: Set<UUID> = []
    /// Sites being manually updated; their 手動 saved-page
    /// pending entries are fetched when the update ends.
    @State private var manualCheckSiteIDs: Set<UUID> = []
    /// Sites whose prefetch opened a page but could not
    /// keep it as the saved body (save failed / login
    /// screen); the update result counts them as failed.
    @State private var prefetchBodyFailureIDs: Set<UUID> = []
    @State private var didRestoreStartup = false
    private var globalCheckTiming: CheckTiming { CheckTiming(rawValue: globalCheckTimingRaw) ?? .always }
    @State private var selectedTags: Set<String> = []
    @State private var showUntaggedOnly = false
    @State private var didApplyInitialCategory = false
    @State private var showingAddCategory = false
    @State private var pendingCheckItem: LinkItem?
    @State private var showingCheckAllAccessPrompt = false
    @State private var latestAppVersion: String?
    @State private var latestAppDownloadURL: URL?
    @State private var showingAppUpdate = false
    @State private var appUpdateMessage: String?
    @State private var newCategory = ""
    @State private var pendingTagKindChange: String?
    /// Tag whose edit sheet is open (すべて / なし included).
    @State private var editingCategory: String?
    @State private var editingCategoryNameText = ""
    @State private var editingCategoryError: String?
    @State private var pendingTagDeletion: String?
    @State private var pendingTagRenameOld: String?
    @State private var pendingTagRenameNew: String?
    @State private var pendingRepeatTagSave: TaskDefinition?
    @State private var pendingRepeatTagOld = ""
    @State private var collisionImportBackup: PendingBackup?
    @State private var collisionImportOptions: ImportOptions?
    @State private var tagCollisions: [(name: String, isTask: Bool)] = []
    @State private var tagCollisionNewName = ""
    @State private var showingArchive = false
    @State private var showingRecords = false
    @State private var showingPastTasks = false
    @State private var showingFutureTasks = false
    @State private var showingRepeatingTasks = false
    @State private var dayRecords: [String: DayRecord] = [:]
    @State private var dayRecordsLoaded = false
    @State private var showingCompletionToast = false
    @State private var completionToastToken = UUID()
    @State private var wasAllDone: Bool?
    @State private var lastPrefetchAttempts: [UUID: Date] = [:]
    @State private var pendingBackup: PendingBackup?
    @State private var pendingTaskImport: TaskImportPreviewData?
    @State private var checkAllIDs: Set<UUID> = []
    @State private var checkBatchTargetCount = 0
    @State private var checkBatchSkippedCount = 0
    @State private var checkBatchSuccessIDs: Set<UUID> = []
    @State private var checkBatchFreshIDs: Set<UUID> = []
    @State private var checkBatchCacheIDs: Set<UUID> = []
    @State private var checkResultText: String?
    @State private var checkResultToken = UUID()
    @State private var lastPrefetchSkippedNoticeDay = ""
    @State private var showingBulkTags = false
    private enum SequenceScope { case sites, tasks, both }
    private enum SequenceEntry: Equatable {
        case site(UUID)
        case task(UUID)
    }
    @State private var sequenceQueue: [SequenceEntry] = []
    @State private var sequenceTaskCard: TaskCardData?
    @State private var cardDragOffsets: [UUID: CGFloat] = [:]
    /// One undoable action (delete / complete / skip). The whole
    /// relevant state is snapshotted before the action, so points,
    /// records and history come back together on undo.
    private struct PendingUndo {
        var message: String
        var items: [LinkItem]
        var deletionPendingItems: [LinkItem]
        var categories: [String]
        var tagColors: [String: String]
        var hiddenFromTagBarTags: Set<String>
        var excludedFromAllTags: Set<String>
        var displayOrder: [String]
        var tagKinds: [String: TagKind]
        var definitions: [TaskDefinition]
        var deletedDefinitions: [TaskDefinition]
        var occurrences: [TaskOccurrence]
        var definitionVersions: [TaskDefinitionVersion]
        var templates: [TaskTemplate]
        var doneHistory: [DoneHistoryEntry]
        var points: PointsBackupState
        var dayRecords: [String: DayRecord]
        /// Runs when the undo bar expires (e.g. removing saved
        /// pages of a deleted site only once undo is gone).
        var cleanup: () -> Void
    }
    @State private var pendingUndo: PendingUndo?
    @State private var undoToken = UUID()
    @State private var websiteDataSizeText = "計算中"
    @State private var savedPageSizeText = "計算中"
    @State private var showingWebsiteDataClearConfirm = false
    @State private var showingSavedPageClearConfirm = false
    @State private var showingResetSettingsConfirm = false
    @State private var pageDiagnosticText = ""
    /// The diagnostic section of Settings -> Data starts
    /// closed every time the data tab is opened.
    @State private var diagnosticSectionExpanded = false
    @State private var pomodoroDiagnosticText = ""
    @State private var backgroundDiagnosticText = ""
    @State private var showingBearName = false
    @State private var showingSettings = false
    @State private var settingsTab = 0
    /// Settings tabs built so far in this sheet presentation.
    /// Unvisited tabs are placeholders, so opening settings
    /// does not build all five forms; a visited tab stays
    /// built, keeping its state while switching.
    @State private var visitedSettingsTabs: Set<Int> = []
    /// True while the settings sheet itself is presented.
    /// Pushing a child screen (for example the Live Activity
    /// 未完了 settings) makes the tab view disappear and
    /// reappear; that must not reset the open headings,
    /// visited tabs or scroll positions. Only dismissing
    /// the settings sheet ends the session.
    @State private var settingsSessionActive = false
    /// When the signing shortcut was run from settings, so the settings
    /// sheet can be brought back after returning from the Shortcuts app
    /// (including when this app was relaunched meanwhile).
    @AppStorage("pocketLink.restoreSettingsAfterShortcutAt") private var restoreSettingsAfterShortcutAt = 0.0
    @State private var showingChangelog = false
    @State private var showingPhrasePopup = false
    @State private var siteTimingFilterRaw = "all"
    /// Missing on an existing install means off. A genuine first
    /// launch seeds this on before ContentView is created, and
    /// resetting settings turns it back on.
    @AppStorage(AppSettings.key(.hideEmptyTags))
    private var hideEmptyTags = AppSettings.defaultBool(.hideEmptyTags)
    @AppStorage(AppSettings.key(.pointsRecordRetentionDays))
    private var pointsRecordRetentionDays =
        AppSettings.defaultInt(.pointsRecordRetentionDays)
    @AppStorage(AppSettings.key(.photoCacheLimitMB))
    private var photoCacheLimitMB =
        AppSettings.defaultInt(.photoCacheLimitMB)
    @AppStorage("pocketLink.defaultTaskTagEnsured") private var defaultTaskTagEnsured = false
    @State private var pendingCheckAllIDs: Set<UUID>?
    @State private var showingCharacter = false
    @State private var bearNameText = ""
    @State private var bearBounce = false
    @State private var iconRefreshToken = 0
    @State private var previousDoneCount: Int?
    @State private var previousDoneIDs: Set<UUID>?
    @State private var previousCompletedTaskIDs: Set<UUID>?
    @State private var lastPraisePhrase: String?
    @State private var rewardPhrase: String?
    @State private var rewardDecorationSymbol = "heart.fill"
    @State private var rewardToken = UUID()
    @State private var characterSpeech: String?
    @State private var characterSpeechToken = UUID()
    /// Frames of the visible list/card rows, so the character tap
    /// area can let taps through where a card is underneath.
    @State private var cardFrames: [CGRect] = []
    @State private var savedPageDeleteItem: LinkItem?
    @State private var stopCheckItem: LinkItem?
    @State private var checkBatchItems: [LinkItem] = []
    @State private var checkBatchPrefetchStarted = false
    /// Whether this batch is a manual update (the user
    /// pressed update) rather than the automatic Wi-Fi
    /// update; 手動 saved-page pending entries are fetched
    /// only for manual batches.
    @State private var checkBatchManual = false
    /// Batch targets not started yet (並列数) and the batch's
    /// overall deadline (更新全体の制限).
    @State private var checkBatchQueue: [LinkItem] = []
    @State private var checkBatchDeadline: Date?
    @State private var checkBatchGeneration = 0
    /// Top progress bar sessions: one for the batch
    /// (sites + planned prefetch episodes), one per
    /// individual update. Episode counts are planned
    /// from settings; fewer may actually be fetched.
    @State private var checkBatchProgressID: UUID?
    @State private var checkBatchExpectedEpisodes = 0
    @State private var checkBatchEpisodeDone: [UUID: Int] = [:]
    @State private var checkBatchSiteDonePeak = 0
    @State private var individualProgressIDs: [UUID: UUID] = [:]
    @State private var individualExpectedEpisodes: [UUID: Int] = [:]
    @State private var individualEpisodeDone: [UUID: Int] = [:]
    @State private var stoppedCheckIDs: Set<UUID> = []
    @State private var showingTodayRemainingOnly = false
    @State private var showingPomodoro = false
    @State private var showingTimeouts = false
    @State private var showingAppGroupWarning = false
    @State private var didCheckAppGroup = false
    @State private var dailyNoteEditorTarget: DailyNoteEditorTarget?

    /// The unified list font size, deriving it from the legacy
    /// settings until the migration below has run: following the
    /// iPhone setting wins, then the old "大きめ" font choice.
    private var listFontSize: String {
        if ["standard", "large", "system"].contains(listFontSizeRaw) {
            return listFontSizeRaw
        }
        if fontSizeModeRaw == "system" { return "system" }
        if fontStyleRaw == "large" { return "large" }
        return "standard"
    }

    private var listFontSizeBinding: Binding<String> {
        Binding(
            get: { listFontSize },
            set: { value in
                listFontSizeRaw = value
                // Keep the legacy key in sync so older versions and
                // older backups keep their meaning.
                fontSizeModeRaw = value == "system" ? "system" : "app"
                if fontStyleRaw == "large" { fontStyleRaw = "standard" }
            }
        )
    }

    /// One-time migration into the unified setting. The old
    /// "大きめ" font choice becomes the large list size with the
    /// standard typeface; the size itself is preserved.
    private func migrateListFontSize() {
        let derived = listFontSize
        if listFontSizeRaw != derived { listFontSizeRaw = derived }
        if fontStyleRaw == "large" { fontStyleRaw = "standard" }
        fontSizeModeRaw = derived == "system" ? "system" : "app"
    }

    /// Large keeps the existing one-step-up size. System mode
    /// follows the iPhone setting up to two steps above the
    /// standard size, so rows and buttons stay usable.
    private var effectiveDynamicTypeSize: DynamicTypeSize {
        switch listFontSize {
        case "system":
            return min(systemDynamicTypeSize, .xxxLarge)
        case "large":
            return .xLarge
        default:
            return .large
        }
    }

    private var displayMode: DisplayMode {
        DisplayMode(rawValue: displayModeRaw) ?? .list
    }

    private var visibleItems: [LinkItem] {
        filteredVisibleItems(
            todayTargetIDs: Set(badgeTargetItems.map(\.id)))
    }

    /// `todayTargetIDs` is an autoclosure so the badge
    /// targets are only gathered when 今日の残りだけ is on,
    /// as before; the list snapshot passes the targets it
    /// already gathered for the progress bar.
    private func filteredVisibleItems(
        todayTargetIDs: @autoclosure () -> Set<UUID>
    ) -> [LinkItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = store.sortedItems.filter { item in
            item.isArchived != true &&
            (showUntaggedOnly ? item.tagNames.isEmpty : selectedTags.isSubset(of: Set(item.tagNames))) &&
            // 「すべて」 (no tag selected) leaves out entries
            // carrying a tag switched off for it, search
            // included; selecting that tag shows them again.
            (!selectedTags.isEmpty || showUntaggedOnly
             || store.isShownInAll(tags: item.tagNames)) &&
            (query.isEmpty ||
             item.title.localizedCaseInsensitiveContains(query) || (item.memo?.localizedCaseInsensitiveContains(query) ?? false) ||
             item.urlString.localizedCaseInsensitiveContains(query) ||
             item.tagNames.contains { $0.localizedCaseInsensitiveContains(query) })
        }
        let sorted: [LinkItem]
        switch sortModeRaw {
        case "recent":
            sorted = filtered.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast)
            }
        case "oldestChecked":
            sorted = filtered.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return ($0.lastCheckedAt ?? .distantPast) < ($1.lastCheckedAt ?? .distantPast)
            }
        case "name":
            sorted = filtered.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        case "added":
            sorted = filtered.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast)
            }
        default:
            sorted = filtered
        }
        if showingTodayRemainingOnly {
            let targetIDs = todayTargetIDs()
            return sorted.filter { targetIDs.contains($0.id) && !$0.isDoneToday && !$0.isSkippedToday }
        }
        if hideDoneToday {
            switch finishedTodayDisplay {
            case .hidden:
                return sorted.filter { !$0.isDoneToday && !$0.isSkippedToday }
            case .mixed:
                return sorted
            case .bottom:
                return sorted.filter { !$0.isDoneToday && !$0.isSkippedToday }
                    + sorted.filter { $0.isDoneToday || $0.isSkippedToday }
            }
        }
        guard moveDoneToBottom else { return sorted }
        return sorted.filter { !$0.isDoneToday && !$0.isSkippedToday } + sorted.filter { $0.isDoneToday || $0.isSkippedToday }
    }

    private var visibleTaskCards: [TaskCardData] {
        filteredVisibleTaskCards(
            allCards: taskStore.visibleCards(),
            todayTargetIDs: Set(badgeTargetTaskCards.map(\.id)))
    }

    /// `allCards` is the one card generation for this
    /// render (`visibleCards` and `targetCards` build the
    /// same set); `todayTargetIDs` is only read when
    /// 今日の残りだけ is on, as before.
    private func filteredVisibleTaskCards(
        allCards: [TaskCardData],
        todayTargetIDs: @autoclosure () -> Set<UUID>
    ) -> [TaskCardData] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetIDs = showingTodayRemainingOnly ? todayTargetIDs() : nil
        return allCards.filter { card in
            (targetIDs?.contains(card.id) ?? true) &&
            (!showingTodayRemainingOnly || card.isRemainingToday) &&
            !showUntaggedOnly &&
            selectedTags.isSubset(of: [card.effective.tag]) &&
            (!selectedTags.isEmpty
             || store.isShownInAll(tags: [card.effective.tag])) &&
            (query.isEmpty ||
             card.effective.text.localizedCaseInsensitiveContains(query) ||
             card.effective.memo.localizedCaseInsensitiveContains(query) ||
             card.occurrence.extraMemo.localizedCaseInsensitiveContains(query) ||
             card.effective.tag.localizedCaseInsensitiveContains(query))
        }
    }

    private enum VisibleEntry: Identifiable {
        case site(LinkItem)
        case task(TaskCardData)
        var id: String {
            switch self {
            case .site(let item): return "site-\(item.id.uuidString)"
            case .task(let card): return "task-\(card.id.uuidString)"
            }
        }
        var isDone: Bool {
            switch self {
            case .site(let item): return item.isDoneToday
            case .task(let card): return card.isCompleted
            }
        }
        var isSkipped: Bool {
            switch self {
            case .site(let item): return item.isSkippedToday
            case .task(let card): return card.isSkipped || card.isExpired
            }
        }
        var siteID: UUID? {
            if case .site(let item) = self { return item.id }
            return nil
        }
        /// Started and still unfinished: in 直近順 these come
        /// first, ahead of the near entries.
        var isStarted: Bool {
            switch self {
            case .site(let item):
                return item.isStartedToday
                    && !item.isDoneToday && !item.isSkippedToday
            case .task(let card):
                return card.isRemainingToday
                    && card.occurrence.startedAt != nil
            }
        }
    }

    private var visibleEntries: [VisibleEntry] {
        makeVisibleEntries(
            items: visibleItems, taskCards: visibleTaskCards)
    }

    private func makeVisibleEntries(
        items: [LinkItem], taskCards: [TaskCardData]
    ) -> [VisibleEntry] {
        var entries = taskCards.map(VisibleEntry.task) + items.map(VisibleEntry.site)
        if sortModeRaw == "near" {
            // 直近順 mixes tasks and sites, using the same
            // range/priority rule as the Live Activity and the
            // widget. Started entries come first in their
            // current order; done and skipped entries and sites
            // without a start time are not near candidates and
            // keep their current order behind the near entries
            // (tasks first, then sites).
            let settings = pomodoroSettings
            let boundary = DayBoundary(
                minutes: taskStore.dayBoundaryMinutes)
            let logicalToday = boundary.logicalDate(for: Date())
            func scheduledStartAt(_ entry: VisibleEntry) -> Date? {
                switch entry {
                case .task(let card):
                    return card.effective.scheduledStartDate(
                        effectiveDay: card.occurrence.effectiveDay,
                        boundary: boundary)
                case .site(let item):
                    return item.scheduledStart(
                        on: logicalToday, boundary: boundary)
                }
            }
            func deadlineAt(_ entry: VisibleEntry) -> Date? {
                switch entry {
                case .task(let card):
                    return card.effective.deadlineDate(
                        effectiveDay: card.occurrence.effectiveDay,
                        boundary: boundary)
                case .site:
                    return nil
                }
            }
            let started = entries.filter(\.isStarted)
            let waiting = entries.filter { !$0.isStarted }
            entries = started + NearOrdering.ordered(
                waiting,
                rangeMinutes: settings.remainingNearMinutes,
                priority: settings.remainingNearPriority,
                now: Date(),
                isCandidate: { entry in
                    switch entry {
                    case .task(let card):
                        return card.isRemainingToday
                            && card.occurrence.startedAt == nil
                    case .site(let item):
                        return !item.isDoneToday
                            && !item.isSkippedToday
                            && !item.isStartedToday
                            && item.hasStartTime
                    }
                },
                scheduledStartAt: scheduledStartAt,
                deadlineAt: deadlineAt)
        }
        if hideDoneToday && finishedTodayDisplay == .hidden {
            entries = entries.filter { !$0.isDone && !$0.isSkipped }
        } else if hideDoneToday && finishedTodayDisplay == .mixed {
            // Finished entries stay mixed in place, as now.
        } else if moveDoneToBottom
            || (hideDoneToday && finishedTodayDisplay == .bottom) {
            // Finished entries below the unfinished ones,
            // keeping the current order within each part;
            // no extra heading is added.
            entries = entries.filter { !$0.isDone && !$0.isSkipped } + entries.filter { $0.isDone || $0.isSkipped }
        }
        return entries
    }

    /// Everything one list render needs, gathered once.
    /// The list screen used to recompute the visible
    /// entries, the tag counts, today's targets and each
    /// row's fetch condition separately for the empty
    /// check, the list/card body, the tag bar, the
    /// progress bar, the background character and the
    /// decorations, generating the task cards again each
    /// time. `mainView` builds this once per render and
    /// hands it to those parts; drawing or scrolling
    /// still reads only the held table/memory values.
    private struct ListRenderSnapshot {
        var entries: [VisibleEntry]
        var taskNavigationItems: [TaskEditNavigationItem]
        var tagBarOrder: [String]
        var tagCounts: [String: Int]
        var hiddenTodayCount: Int
        var timingLabels: [UUID: String]
        /// Progress-bar counts: today's badge targets.
        var targetCount: Int
        var doneCount: Int
        var bonusDoneCount: Int
        var decorationCount: Int
        /// 0 = none done, 1 = some, 2 = all (toolbar icon).
        var todayDoneState: Int
        /// Background character: happy / sleeping.
        var badgeAllDone: Bool
        var characterSleeping: Bool
        /// 順番にやる buttons are disabled when both are 0.
        var sequenceSiteCount: Int
        var sequenceTaskCount: Int
        /// Stamps for the room background.
        var roomProgress: Int
    }

    private func makeListRenderSnapshot() -> ListRenderSnapshot {
        // One card generation serves the visible list,
        // today's targets, the tag counts and the hidden
        // count: visibleCards and targetCards build the
        // same set.
        let allCards = taskStore.visibleCards()
        let badgeTags = todayBadgeTags
        let targets = makeBadgeTargetItems(tags: badgeTags)
        let taskTargets = makeBadgeTargetTaskCards(
            allCards: allCards, tags: badgeTags)
        let optionalItems = makeOptionalTargetItems(
            tags: badgeTags)
        let items = filteredVisibleItems(
            todayTargetIDs: Set(targets.map(\.id)))
        let taskCards = filteredVisibleTaskCards(
            allCards: allCards,
            todayTargetIDs: Set(taskTargets.map(\.id)))
        let entries = makeVisibleEntries(
            items: items, taskCards: taskCards)
        let counts = makeTagCounts(allCards: allCards)
        let timings = store.effectiveTimings(
            for: items, global: globalCheckTiming)
        var timingLabels: [UUID: String] = [:]
        for item in items {
            timingLabels[item.id] = item.isUpdateExcludedSite
                ? "更新対象外"
                : (timings[item.id] ?? globalCheckTiming).label
        }
        let doneCount = targets.filter(\.isDoneToday).count
            + taskTargets.filter(\.isCompleted).count
        let targetCount = targets.count + taskTargets.count
        let badgeAllDone = isAllBadgeTargetsDone(
            targets: targets, taskTargets: taskTargets)
        return ListRenderSnapshot(
            entries: entries,
            taskNavigationItems: entries.compactMap { entry in
                if case .task(let card) = entry {
                    return .card(card)
                }
                return nil
            },
            tagBarOrder: makeTagBarOrder(counts: counts),
            tagCounts: counts,
            hiddenTodayCount: hiddenTodayItems.count
                + allCards.filter {
                    $0.isCompleted || $0.isSkipped || $0.isExpired
                }.count,
            timingLabels: timingLabels,
            targetCount: targetCount,
            doneCount: doneCount,
            bonusDoneCount: optionalItems
                .filter(\.isDoneToday).count,
            decorationCount: targets.filter(\.isDoneToday).count
                + optionalItems.filter(\.isDoneToday).count
                + taskTargets.filter(\.isCompleted).count,
            todayDoneState: targetCount == 0 ? 0
                : (doneCount == targetCount ? 2
                    : (doneCount > 0 ? 1 : 0)),
            badgeAllDone: badgeAllDone,
            characterSleeping: badgeAllDone
                || ((!targets.isEmpty || !taskTargets.isEmpty)
                    && targets.allSatisfy(\.isSkippedToday)
                    && taskTargets.allSatisfy(\.isSkipped)),
            sequenceSiteCount: items.filter {
                !$0.isDoneToday && !$0.isSkippedToday
            }.count,
            sequenceTaskCount: taskCards
                .filter(\.isRemainingToday).count,
            roomProgress: headerRoomProgress)
    }

    /// One-line 「今日の一言＋写真」 row at the top of the list, with
    /// the 「再表示 n件」 button for today's hidden items at its right
    /// end when there are any. The day is the logical day, so before
    /// the day-boundary time it still shows (and edits) the previous
    /// calendar date's note.
    private func todayDailyNoteStrip(
        _ snapshot: ListRenderSnapshot
    ) -> some View {
        let logicalToday = DayBoundary.logicalDate(for: Date())
        let record = dayRecords[Self.dayKey(forLogicalDay: logicalToday)]
        let memo = record?.memo ?? ""
        return HStack(spacing: 8) {
            Button {
                dailyNoteEditorTarget = DailyNoteEditorTarget(logicalDay: logicalToday)
            } label: {
                HStack(spacing: 8) {
                    if let fileName = record?.dailyPhotoFileName,
                       DailyNotePhotoStore.hasPhoto(fileName: fileName) {
                        DailyNotePhotoView(fileName: fileName, width: 24, height: 24, cornerRadius: 6)
                    } else {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.caption)
                            .foregroundStyle(themeColor)
                            .frame(width: 24, height: 24)
                            .background(themeColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    }
                    Text(memo.isEmpty ? "今日の一言＋写真を残す" : memo)
                        .font(.subheadline)
                        .foregroundStyle(memo.isEmpty ? themePalette.secondary : themePalette.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    Image(systemName: "pencil")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(themePalette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(memo.isEmpty ? "今日の一言と写真を追加" : "今日の一言：\(memo)。タップで変更")
            if hideDoneToday && snapshot.hiddenTodayCount > 0 {
                Button {
                    finishedTodayDisplay = finishedTodayDisplay.next
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: finishedTodayButtonIcon)
                        Text(finishedTodayButtonText(
                        count: snapshot.hiddenTodayCount))
                    }
                    .font(.caption.weight(.semibold))
                    .fixedSize()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel(finishedTodayButtonAccessibility(
                    count: snapshot.hiddenTodayCount))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
    }

    /// 「1年前の今日」: last year's note for this logical day, shown
    /// small under today's strip only when one exists. Tapping opens
    /// that day's note.
    @ViewBuilder
    private var lastYearDailyNoteStrip: some View {
        let logicalToday = DayBoundary.logicalDate(for: Date())
        if let lastYear = Calendar.current.date(byAdding: .year, value: -1, to: logicalToday),
           let record = dayRecords[Self.dayKey(forLogicalDay: lastYear)],
           record.hasDailyNote {
            Button {
                dailyNoteEditorTarget = DailyNoteEditorTarget(logicalDay: lastYear)
            } label: {
                HStack(spacing: 8) {
                    if let fileName = record.dailyPhotoFileName,
                       DailyNotePhotoStore.hasPhoto(fileName: fileName) {
                        DailyNotePhotoView(fileName: fileName, width: 28, height: 28, cornerRadius: 7)
                    } else {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.caption)
                            .foregroundStyle(themeColor)
                            .frame(width: 28, height: 28)
                            .background(themeColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("1年前の今日")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text((record.memo ?? "").isEmpty ? "写真があります" : (record.memo ?? ""))
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(themePalette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
            .accessibilityLabel("1年前の今日の一言：\(record.memo ?? "写真")。タップで開く")
        }
    }

    private var finishedTodayButtonIcon: String {
        switch finishedTodayDisplay {
        case .hidden: return "eye"
        case .mixed: return "arrow.down.to.line"
        case .bottom: return "eye.slash"
        }
    }

    private func finishedTodayButtonText(count: Int) -> String {
        switch finishedTodayDisplay {
        case .hidden: return "再表示 \(count)件"
        case .mixed: return "下に表示 \(count)件"
        case .bottom: return "隠す \(count)件"
        }
    }

    private func finishedTodayButtonAccessibility(
        count: Int
    ) -> String {
        switch finishedTodayDisplay {
        case .hidden:
            return "今日終わった\(count)件は非表示です。押すと混ざった表示で再表示します"
        case .mixed:
            return "今日終わった\(count)件を混ざった表示で表示中です。押すと終わった分を下に表示します"
        case .bottom:
            return "今日終わった\(count)件を下に表示中です。押すと非表示にします"
        }
    }

    private var hiddenTodayItems: [LinkItem] {
        store.items.filter { $0.isArchived != true && ($0.isDoneToday || $0.isSkippedToday) }
    }

    private func applyDoneDisplayMode(_ value: String) {
        hideDoneToday = value == "hide"
        moveDoneToBottom = value == "bottom"
        if value != "hide" { finishedTodayDisplay = .hidden }
    }

    var body: some View {
        presentations(mainView)
            .environment(\.themePalette, themePalette)
            .dynamicTypeSize(effectiveDynamicTypeSize)
    }

    private var mainView: some View {
        // Gathered once for this render and shared by the
        // background, progress bar, tag bar, list/card
        // body and overlays below.
        let snapshot = makeListRenderSnapshot()
        return NavigationStack {
            ZStack {
                mainBackground(snapshot)
                VStack(spacing: 0) {
                bearProgressBar(snapshot)
                categoryBar(snapshot)
                todayDailyNoteStrip(snapshot)
                lastYearDailyNoteStrip
                if showingTodayRemainingOnly {
                    Button {
                        showingTodayRemainingOnly = false
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "pawprint.fill")
                            Text("今日の残りだけ表示中")
                            Image(systemName: "xmark.circle.fill")
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .padding(.vertical, 2)
                }
                if !checkAllIDs.isEmpty && !browserSession.checkingIDs.isDisjoint(with: checkAllIDs) {
                    Text("確認中 \(checkAllIDs.count - browserSession.checkingIDs.intersection(checkAllIDs).count)/\(checkAllIDs.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                }
                Group {
                if snapshot.entries.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "カードがありません" : "見つかりません",
                        systemImage: "link",
                        description: Text(hideDoneToday && snapshot.hiddenTodayCount > 0 && searchText.isEmpty ? "今日の分は消してあります。上のボタンや記録画面から戻せます。" : (searchText.isEmpty ? "検索バー横の＋から追加できます。" : "検索語を変えてみてください。"))
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .highPriorityGesture(tagSwipeGesture)
                } else if displayMode == .list || displayMode == .simple {
                    listView(snapshot)
                } else {
                    cardView(snapshot)
                }
                }
                }
                mainOverlays(snapshot)
            }
            .onPreferenceChange(CardFramesPreferenceKey.self) { frames in
                if frames != cardFrames { cardFrames = frames }
            }
            .safeAreaInset(edge: .bottom) {
                // The update result, completion toast and undo
                // bar sit directly above the search row, in the
                // same bottom inset, so they never cover the
                // search bar or its icons and follow it above
                // the keyboard while searching.
                VStack(spacing: 0) {
                    bottomOverlay
                    searchRow
                        .background(.regularMaterial)
                }
            }
            .transaction(value: characterDisplayModeRaw) { transaction in
                transaction.animation = nil
            }
            .navigationTitle("毎日ちょっとずつ")
            .navigationBarTitleDisplayMode(.inline)
            .tint(themeColor)
            .fontDesign((fontStyleRaw == "rounded" || fontStyleRaw == "soft") ? .rounded : (fontStyleRaw == "serif" ? .serif : .default))
            .dynamicTypeSize(effectiveDynamicTypeSize)
            .onAppear {
                // Base-page moves (moving before the base
                // page) apply to the registration here,
                // deleting nothing.
                novelStore.onBasePageChangeRequested = { request in
                    guard var target = store.allRegistrations
                        .first(where: { $0.id == request.itemID })
                    else { return }
                    target.urlString =
                        request.newBaseURL.absoluteString
                    target.baseEpisode = request.newBaseEpisode
                    store.upsert(target)
                }
                appLockGate.onUnlock = { processDeferredAfterUnlock() }
                appLockGate.start()
                migrateCharacterBackgroundLinkage()
                migrateListFontSize()
                if doneDisplayModeRaw.isEmpty {
                    doneDisplayModeRaw = hideDoneToday ? "hide" : (moveDoneToBottom ? "bottom" : "stay")
                }
                // Deletion-pending sites whose undo deadline
                // passed while the app was away are removed
                // for good here, saved pages included.
                _ = store.finalizeExpiredSiteDeletions()
                taskStore.reloadFromDefaults()
                // The shared novel store may have been created
                // before the database existed or was migrated;
                // align it with the database before anything
                // can save its stale copy back over it.
                novelStore.resyncFromDatabaseIfReadable()
                ensureDefaultTaskTag()
                stripTaskTagsFromSites()
                SiteCheckMarkStore.pruneStale()
                generateTaskOccurrences()
                lastLogicalDay = DayBoundary.logicalDay(for: Date())
                loadDayRecords()
                seedDoneHistoryIfNeeded()
                saveTodayRecord()
                refreshUnlockNotice()
                previousDoneIDs = Set(store.items.filter(\.isDoneToday).map(\.id))
                previousCompletedTaskIDs = Set(taskStore.occurrences.filter { $0.status == .completed }.map(\.id))
                wasAllDone = isAllBadgeTargetsDone
                if !appLockGate.isLocked {
                    openPendingLinkIfNeeded()
                    if UserDefaults.standard.bool(forKey: "pocketLink.pendingOpenSettings") {
                        openSettingsFromNotification()
                    }
                }
                Task { await prefetchOnWiFi() }
                    processSavedPagePendingOnConnectivity()
                Task { await updateWebsiteDataSize() }
                if !appLockGate.isLocked {
                    cleanDeliveredIndividualNotifications()
                }
                refreshNotifications(firstLaunch: true)
                Task { await checkLinkStatuses() }
            if !didRestoreStartup {
                didRestoreStartup = true
                if startupModeRaw == "list" {
                    browserSession.clearOpened()
                } else if startupModeRaw == "last", let id = browserSession.currentID, let item = store.items.first(where: { $0.id == id }) {
                    browserSession.refreshWiFiJudgement()
                    browsingItem = item
                }
            }
            if !appLockGate.isLocked { restoreSettingsAfterShortcutIfNeeded() }
                if !didApplyInitialCategory {
                    selectTagForEntrance(initialCategory)
                    didApplyInitialCategory = true
                }
                reconcileTagSelectionWithTagBar()
                updateBadge()
                if !appLockGate.isLocked {
                    handlePendingIntentAction()
                    openPendingRemainingListIfNeeded()
                    openPomodoroIfNeeded()
                    applyPendingWatchActions()
                    applyPendingWidgetActions()
                    importShareSiteInbox()
                }
                reconcilePoints()
                checkHealthSteps()
                activateInitialHealthStepsIfNeeded()
                checkWeatherTasks()
                publishWidgetSnapshot()
                if !appLockGate.isLocked { checkAppGroupAtLaunch() }
            }
            .onOpenURL { url in openWidgetURL(url) }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("pocketLink.openPendingLink"))) { _ in if !appLockGate.isLocked { openPendingLinkIfNeeded() } }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("pocketLink.openRemainingList"))) { _ in if !appLockGate.isLocked { openPendingRemainingListIfNeeded() } }
            .onReceive(NotificationCenter.default.publisher(for: WatchSyncManager.actionReceivedNotification)) { _ in if !appLockGate.isLocked { applyPendingWatchActions() } }
            .onReceive(NotificationCenter.default.publisher(for: WatchSyncManager.snapshotRequestedNotification)) { _ in publishWatchSnapshot() }
            .onReceive(NotificationCenter.default.publisher(for: PomodoroStore.changedNotification)) { _ in
                // State/settings saves already reconciled the
                // Pomodoro surfaces through the coordinator;
                // the list screen only republishes its full
                // Watch snapshot (entries included) here.
                // Defer and coalesce it: this notification
                // is posted synchronously (several times)
                // inside the Pomodoro start operation, and
                // building the full snapshot there froze
                // the Pomodoro screen. This full snapshot is
                // the one Watch route for Pomodoro changes.
                guard !watchPublishScheduled else { return }
                watchPublishScheduled = true
                Task { @MainActor in
                    watchPublishScheduled = false
                    publishWatchSnapshot()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("pocketLink.notificationsChanged"))) { _ in
                // Another entrance changed the database (a
                // notification action, cleanup, ...). Reload
                // every live store from it before anything
                // here saves, so a stale in-memory copy cannot
                // write deleted data back.
                notificationStore.reloadFromDefaults()
                store.reloadFromDefaults()
                taskStore.reloadFromDefaults()
                novelStore.resyncFromDatabaseIfReadable()
                reminderStore.reloadFromDefaults()
                updateBadge()
                saveTodayRecord()
                refreshNotifications()
            }
            .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in
                // Recolour overdue play/pause icons in the open
                // list; at most about a minute after the moment.
                listNow = Date()
                _ = store.finalizeExpiredSiteDeletions()
                // Deadline expiry is checked every minute while the
                // app is open; a started task that expires stops the
                // Pomodoro timer (Live Activities reconcile in
                // refreshNotifications).
                if taskStore.expireOverdueTasks() {
                    PomodoroStore.perform(action: "end")
                }
                let day = DayBoundary.logicalDay(for: Date())
                guard day != lastLogicalDay else { return }
                lastLogicalDay = day
                taskStore.generateOccurrences()
                applyPendingWidgetActions()
                reconcilePoints()
                checkHealthSteps()
                checkWeatherTasks()
                updateBadge()
                saveTodayRecord()
                wasAllDone = isAllBadgeTargetsDone
                refreshNotifications()
            }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("pocketLink.pendingIntentAction"))) { _ in if !appLockGate.isLocked { handlePendingIntentAction() } }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("pocketLink.pendingTaskConfirmation"))) { _ in if !appLockGate.isLocked { showPendingTaskConfirmation() } }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("pocketLink.openSettings"))) { _ in if !appLockGate.isLocked { openSettingsFromNotification() } }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("pocketLink.openPomodoro"))) { _ in if !appLockGate.isLocked { openPomodoroIfNeeded() } }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("pocketLink.connectivityRestored"))) { _ in processSavedPagePendingOnConnectivity() }
            .onChange(of: doneDisplayModeRaw) { _, value in
                if !value.isEmpty { applyDoneDisplayMode(value) }
            }
            .onChange(of: showingFutureTasks) { _, showing in
                if showing {
                    futureRepeatPreviewStartDay =
                        FutureRepeatPreviewSettings
                            .defaultStartDay()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    browserSession.captureAllStorage()
                }
                if phase == .active {
                    pomodoroSettings =
                        PomodoroStore.loadSettings()
                    store.reloadFromDefaults()
                    _ = store.finalizeExpiredSiteDeletions()
                    reminderStore.reloadFromDefaults()
                    // Reload already generates once; a second
                    // generation here only repeated the scan.
                    if taskStore.reloadFromDefaults() {
                        PomodoroStore.perform(action: "end")
                    }
                    listNow = Date()
                    lastLogicalDay = DayBoundary.logicalDay(for: Date())
                    updateBadge()
                    saveTodayRecord()
                    if !appLockGate.isLocked {
                        cleanDeliveredIndividualNotifications()
                        showPendingTaskConfirmation()
                        handlePendingIntentAction()
                        openPendingRemainingListIfNeeded()
                        openPomodoroIfNeeded()
                        restoreSettingsAfterShortcutIfNeeded()
                        applyPendingWatchActions()
                        applyPendingWidgetActions()
                        importShareSiteInbox()
                    }
                    reconcilePoints()
                    checkHealthSteps()
                    activateInitialHealthStepsIfNeeded()
                    checkWeatherTasks()
                    refreshNotifications(
                        reassertPriorityOnForeground: true)
                    Task { await prefetchOnWiFi() }
                    processSavedPagePendingOnConnectivity()
                }
            }
            .onChange(of: store.items) { oldItems, newItems in
                // Update checks stamp lastCheckedAt (and the
                // link sweep stamps isLinkBroken, the browser
                // pageZoom) site by site. None of those move
                // points, records, badge or notifications,
                // and the batch already re-notifies once at
                // the end, so metadata-only changes skip the
                // whole side-effect chain instead of
                // rebuilding notifications per site (which
                // also redrew open settings sheets).
                guard !Self.isCheckMetadataOnlyChange(
                    from: oldItems, to: newItems)
                else { return }
                publishShareSiteCatalog()
                reconcilePoints()
                saveTodayRecord()
                checkCompletionToast()
                handleDoneReward(newItems: newItems)
                refreshUnlockNotice()
                cardDidChange()
            }
            .onChange(of: store.categories) { _, _ in
                publishShareSiteCatalog()
                refreshNotifications()
            }
            .onChange(of: snapshot.tagBarOrder) { _, _ in
                reconcileTagSelectionWithTagBar()
            }
            .onChange(of: hideEmptyTags) { _, _ in
                reconcileTagSelectionWithTagBar()
            }
            .onChange(of: shareSiteConfirmation) { _, _ in
                publishShareSiteCatalog()
            }
            .onChange(of: store.tagColors) { _, _ in
                publishWidgetSnapshot()
            }
            .onChange(of: characterRaw) { _, _ in publishWidgetSnapshot(); refreshNotifications() }
            .onChange(of: characterDisplayModeRaw) { _, _ in publishWidgetSnapshot(); refreshNotifications() }
            .onChange(of: themeColorRaw) { _, _ in publishWidgetSnapshot(); refreshNotifications() }
            .onChange(of: bearAccessory) { _, _ in publishWidgetSnapshot(); refreshNotifications() }
            .onChange(of: taskStore.definitions) { _, _ in
                saveTodayRecord()
                checkCompletionToast()
                cardDidChange()
            }
            .onChange(of: taskStore.occurrences) { _, newOccurrences in
                reconcilePoints()
                saveTodayRecord()
                checkCompletionToast()
                handleTaskDoneReward(newOccurrences: newOccurrences)
                cardDidChange()
            }
            .onChange(of: taskStore.dayBoundaryMinutes) { _, _ in
                // Reclassify entered actual dates under the new
                // boundary; the dates themselves do not move.
                generateTaskOccurrences()
                lastLogicalDay = DayBoundary.logicalDay(for: Date())
                checkHealthSteps()
                updateBadge()
                saveTodayRecord()
                wasAllDone = isAllBadgeTargetsDone
                refreshNotifications()
            }
            .onChange(of: snapshot.roomProgress) { _, _ in
                refreshUnlockNotice()
            }
            .onChange(of: settingsTab) { oldTab, newTab in
                if oldTab != newTab {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            }
            .onChange(of: badgeTarget) { _, _ in
                updateBadge()
                saveTodayRecord()
                wasAllDone = isAllBadgeTargetsDone
                refreshNotifications()
            }
            .onChange(of: badgeTargetsByWeekdayRaw) { _, _ in
                updateBadge()
                saveTodayRecord()
                wasAllDone = isAllBadgeTargetsDone
                refreshNotifications()
            }
            .onChange(of: badgeWeekdaysByTagRaw) { _, _ in
                updateBadge()
                saveTodayRecord()
                wasAllDone = isAllBadgeTargetsDone
                refreshNotifications()
            }
            .onChange(of: badgeDaySelectionsByTagRaw) { _, _ in
                updateBadge()
                saveTodayRecord()
                wasAllDone = isAllBadgeTargetsDone
                refreshNotifications()
            }
            .onChange(of: badgeCountModeRaw) { _, _ in
                updateBadge()
            }
            .onChange(of: sortModeRaw) { _, _ in
                publishWatchSnapshot()
                publishWidgetSnapshot()
            }
            .onChange(of: watchScopeRaw) { _, _ in publishWatchSnapshot() }
            .onChange(of: watchIncludeOptional) { _, _ in publishWatchSnapshot() }
            .onChange(of: browserSession.checkingIDs) { oldIDs, newIDs in
                handleCheckingFinished(removed: oldIDs.subtracting(newIDs))
            }
            .toolbar { mainToolbar(snapshot) }
        }
    }



    @ViewBuilder
    private func mainBackground(
        _ snapshot: ListRenderSnapshot
    ) -> some View {
        if customBackgroundEnabled, let customImage = customBackgroundImage {
            CustomBackgroundView(image: customImage, mode: customBackgroundModeRaw, scale: customBackgroundScale, offsetX: customBackgroundOffsetX, offsetY: customBackgroundOffsetY)
                .ignoresSafeArea()
            if showsCharacterBackground {
                RoomBackground(themeColor: themeColor, room: snapshot.roomProgress, fullScreen: true)
                    .opacity(roomBackgroundModeRaw == "light" ? 0.18 : 0.34)
                    .ignoresSafeArea()
            }
            // Seasonal decorations go over the photo, so the photo
            // stays visible with the season on top of it.
            SeasonalDecorationView(theme: rewardPoints.resolvedTheme,
                                   specialBackgroundID: rewardPoints.specialBackgroundID,
                                   showsGradient: false)
                .ignoresSafeArea()
            if showsCharacterBackground {
                backgroundCharacter(snapshot)
            }
        } else if showsCharacterBackground {
            RoomBackground(themeColor: themeColor, room: snapshot.roomProgress, fullScreen: true)
                .ignoresSafeArea()
            if roomBackgroundModeRaw == "light" {
                Color(.systemBackground).opacity(0.38).ignoresSafeArea()
            }
            SeasonalDecorationView(theme: rewardPoints.resolvedTheme,
                                   specialBackgroundID: rewardPoints.specialBackgroundID,
                                   showsGradient: false)
                .ignoresSafeArea()
            backgroundCharacter(snapshot)
        } else {
            SeasonalDecorationView(theme: rewardPoints.resolvedTheme,
                                   specialBackgroundID: rewardPoints.specialBackgroundID,
                                   showsGradient: true)
                .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private func mainOverlays(
        _ snapshot: ListRenderSnapshot
    ) -> some View {
        if showTodayDecorations {
            VStack {
                Spacer()
                HStack(alignment: .bottom) {
                    TodayDecorationsView(count: snapshot.decorationCount)
                    Spacer()
                }
                .padding(.leading, 14)
                .padding(.bottom, 74)
            }
            .allowsHitTesting(false)
        }
        if showsCharacterBackground {
            characterTapAndSpeechOverlay
        }
        if let rewardPhrase {
            RewardBurstView(phrase: rewardPhrase, decorationSymbol: rewardDecorationSymbol)
                .padding(.bottom, 120)
                .allowsHitTesting(false)
                .transition(.scale.combined(with: .opacity))
        }
    }

    @ToolbarContentBuilder
    private func mainToolbar(
        _ snapshot: ListRenderSnapshot
    ) -> some ToolbarContent {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        Text("毎日ちょっとずつ")
                            .font(.headline)
                            .lineLimit(1)
                            .fixedSize()
                        Button {
                            bearNameText = characterName
                            showingCharacter = true
                        } label: {
                            ZStack {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(isDarkAppearance ? Color(red: 0.07, green: 0.14, blue: 0.38) : Color(red: 0.35, green: 0.72, blue: 0.95))
                                Image(systemName: isDarkAppearance ? "moon.fill" : "sun.max.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.yellow)
                                    .offset(x: -5, y: -3)
                                Ellipse()
                                    .fill(Color.white.opacity(isDarkAppearance ? 0.30 : 0.95))
                                    .frame(width: 16, height: 7)
                                    .offset(x: 5, y: 5)
                            }
                            .frame(width: 36, height: 28)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.pink.opacity(0.85), lineWidth: 2))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("キャラクター設定を開く")
                    }
                }
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button { showingRecords = true } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "calendar")
                            Image(systemName: todayRecordIcon(
                                state: snapshot.todayDoneState))
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(todayRecordColor(
                                    state: snapshot.todayDoneState))
                                .background(Circle().fill(Color(.systemBackground)))
                                .offset(x: 5, y: -5)
                        }
                    }
                    .accessibilityLabel("記録（\(todayRecordLabel(state: snapshot.todayDoneState))）")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button { showingReminders = true } label: { Label("通知設定", systemImage: "bell") }
                        Button { showingPomodoro = true } label: { Label("ポモドーロ", systemImage: "timer") }
                        Button { requestCheckAll() } label: { Label("すべて最新確認", systemImage: "arrow.clockwise") }
                            .disabled(!browserSession.checkingIDs.isEmpty)
                        Menu {
                            Picker("表示形式", selection: $displayModeRaw) {
                                ForEach(AppSettings.choices(.displayMode),
                                        id: \.value) { choice in
                                    Text(choice.label).tag(choice.value)
                                }
                            }
                        } label: {
                            Label("表示形式", systemImage: "list.bullet.rectangle")
                        }
                        Menu {
                            Picker("取得条件", selection: $globalCheckTimingRaw) {
                                ForEach(AppSettings.choices(.checkTiming),
                                        id: \.value) { choice in
                                    Text(choice.label).tag(choice.value)
                                }
                            }
                        } label: {
                            Label("取得条件", systemImage: "arrow.down.circle")
                        }
                        Button { browserSession.clearOpened() } label: { Label("開いたサイトを全部閉じる（\(browserSession.openedIDs.count)件）", systemImage: "xmark.circle") }
                            .disabled(browserSession.openedIDs.isEmpty)
                    } label: {
                        Image(systemName: "bolt.circle")
                    }
                    .accessibilityLabel("クイック操作")
                    Button { settingsTab = 0; showingSettings = true } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "gearshape")
                            if !unseenUnlockIDs.isEmpty {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 9, height: 9)
                                    .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1.5))
                                    .offset(x: 5, y: -5)
                            }
                        }
                    }
                    .accessibilityLabel(unseenUnlockIDs.isEmpty ? "設定" : "設定、新しく解放されたものがあります")
                }
                }


    /// Notices shown directly above the search row: the
    /// update result, the completion toast and the undo bar.
    /// One placement for all three, inside the bottom safe
    /// area inset with the search row.
    private var bottomOverlay: some View {
                VStack(spacing: 8) {
                if let checkResultText {
                    Text(checkResultText)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(.regularMaterial, in: Capsule())
                        .shadow(radius: 6)
                }
                if showingCompletionToast {
                    Text("今日の分は終わり。おつかれさま")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(.regularMaterial, in: Capsule())
                        .shadow(radius: 6)
                }
                undoBar(bottomPadding: 0)
                }
                .padding(.bottom, hasBottomNotice ? 8 : 0)
                }

    private var hasBottomNotice: Bool {
        checkResultText != nil || showingCompletionToast
            || pendingUndo != nil
    }

    private func presentations<V: View>(_ content: V) -> some View {
        alertPresentations(sheetPresentations(content))
    }

    /// The repeat-tag confirmation, attached to the screen
    /// that saved the definition (and to the screens that
    /// stay open underneath it, since saving dismisses the
    /// definition editor itself). Cancelling still saves,
    /// keeping the past as it was.
    private func repeatTagSaveConfirmation<V: View>(
        _ content: V
    ) -> some View {
        content.confirmationDialog(
            "過去分は元のタグのままにしますか？",
            isPresented: Binding(
                get: { pendingRepeatTagSave != nil },
                set: { if !$0 { pendingRepeatTagSave = nil } }),
            titleVisibility: .visible) {
            Button("過去分も新しいタグへ直す") {
                if let definition = pendingRepeatTagSave {
                    performSaveTaskDefinition(
                        definition, rewritePast: true,
                        oldTag: pendingRepeatTagOld)
                }
                pendingRepeatTagSave = nil
            }
            Button("過去分は元のタグのまま") {
                if let definition = pendingRepeatTagSave {
                    performSaveTaskDefinition(
                        definition, rewritePast: false,
                        oldTag: pendingRepeatTagOld)
                }
                pendingRepeatTagSave = nil
            }
            Button("キャンセル", role: .cancel) {
                // Cancelling still saves, past unchanged.
                if let definition = pendingRepeatTagSave {
                    performSaveTaskDefinition(
                        definition, rewritePast: false,
                        oldTag: pendingRepeatTagOld)
                }
                pendingRepeatTagSave = nil
            }
        } message: {
            Text("繰り返しのタグを変更しました。終わった回のタグをどうするか選んでください。キャンセルしても保存され、過去分は元のタグのままになります。")
        }
    }

    /// The one definition editor, shared by the normal list,
    /// the occurrence editor and the past/future lists. The
    /// repeat-tag confirmation rides on this screen.
    private func definitionEditorView(
        definition: TaskDefinition,
        notice: String?,
        onCreateTask: ((TaskDefinition) -> Void)?
    ) -> AnyView {
        AnyView(repeatTagSaveConfirmation(
            TaskDefinitionEditView(
                definition: definition,
                taskTags: taskCategories,
                initialTag: definition.tag,
                onSave: { updated in
                    saveTaskDefinition(updated)
                },
                notice: notice,
                onDelete: {
                    deleteTaskDefinitionWithUndo(definition)
                },
                onCreateTask: onCreateTask)
            .preferredColorScheme(appearanceColorScheme)))
    }

    /// 「新規タスクを作成」 from one card, shared by the
    /// normal list menu and the occurrence / past / future
    /// screens.
    private func newTaskCreatorView(
        card: TaskCardData
    ) -> AnyView {
        AnyView(repeatTagSaveConfirmation(
            TaskCreateFromCardView(
                card: card,
                latestDefinition: latestTaskDefinition(for: card),
                taskTags: taskCategories,
                onSaveDefinition: { definition in
                    saveTaskDefinition(definition)
                },
                onCreateOccurrence: { definition, values in
                    createManualTask(definition: definition,
                                     values: values)
                })
            .preferredColorScheme(appearanceColorScheme)))
    }

    /// The one occurrence editor, shared by the root detail
    /// sheet and the past/future lists (which open it inside
    /// their own sheet instead of closing first). Definition
    /// editing, template saving and new-task creation all
    /// open inside it; `fromPast` alone adds reopen/delete.
    private func occurrenceNavigationView(
        card: TaskCardData,
        items: [TaskEditNavigationItem],
        navigationEnabled: Bool,
        fromPast: Bool
    ) -> TaskOccurrenceNavigationView {
        TaskOccurrenceNavigationView(
            items: items.isEmpty ? [.card(card)] : items,
            initialIndex: items.firstIndex {
                if case .card(let itemCard) = $0 {
                    return itemCard.id == card.id
                }
                return false
            } ?? 0,
            navigationEnabled: navigationEnabled,
            taskTags: taskCategories,
            onSaveMemo: { card, memo in
                taskStore.setExtraMemo(memo, for: card)
            }, onPause: { card in
                pauseTask(card)
            }, onPostpone: { card in
                taskStore.postponeToTomorrow(card)
                refreshNotifications()
            }, onEditDefinition: { card in
                // Compatibility only: the definition editor
                // opens inside this screen through
                // `definitionEditor` below. The editor opens
                // on the latest definition, never on the
                // card's frozen copy, so saving does not roll
                // the repeat back or rewrite a completed
                // occurrence.
                guard let latest = editableRepeatDefinition(for: card)
                else { return }
                definitionEditNotice = card.isCompleted
                    ? "今の繰り返し設定を表示しています。完了したタスクには反映されません。"
                    : nil
                editingTaskDefinition = latest
            }, canEditDefinition: { card in
                editableRepeatDefinition(for: card) != nil
            }, onSaveEdit: {
                card, text, tag, hasStartTime, hour, minute,
                estimateMinutes, deadlineKind, deadlineHour,
                deadlineMinute, autoExpire, memo, shortcutName,
                effectiveDay in
                let savedCard = taskStore.applyOccurrenceEdit(
                    cardID: card.id, text: text, tag: tag,
                    hasStartTime: hasStartTime, hour: hour, minute: minute,
                    estimateMinutes: estimateMinutes,
                    deadlineKind: deadlineKind,
                    deadlineHour: deadlineHour,
                    deadlineMinute: deadlineMinute,
                    autoExpire: autoExpire, memo: memo,
                    shortcutName: shortcutName,
                    effectiveDay: effectiveDay)
                // The editor only offers existing task tags,
                // タグなし, or this occurrence's own (possibly
                // deleted) tag, so saving must never register
                // or revive a tag, nor turn a normal tag into
                // a task tag.
                refreshNotifications()
                return savedCard
            }, onResetOverrides: { card in
                taskStore.clearOccurrenceOverrides(cardID: card.id)
                refreshNotifications()
            }, onReopen: fromPast ? { card in
                // No undo bar from the past list: the
                // confirmation in the editor is the guard.
                taskStore.reopen(card)
                refreshNotifications()
                reconcilePoints()
            } : nil,
            onDeleteOccurrence: fromPast ? { card in
                taskStore.deleteOccurrence(card)
                refreshNotifications()
                reconcilePoints()
            } : nil,
            editableDefinition: { card in
                editableRepeatDefinition(for: card)
            },
            definitionEditor: { definition, notice, onCreateTask in
                definitionEditorView(
                    definition: definition, notice: notice,
                    onCreateTask: onCreateTask)
            },
            newTaskCreator: { card in
                newTaskCreatorView(card: card)
            },
            onSaveTemplate: { name, definition in
                taskStore.saveTemplate(from: definition, name: name)
            },
            onCreateOccurrence: { definition, values in
                createManualTask(definition: definition,
                                 values: values)
            })
    }

    private func sheetPresentations<V: View>(_ content: V) -> some View {
        content
        .sheet(isPresented: $showingRecords) {
            RecordCalendarView(records: dayRecords, doneHistory: DoneHistoryStore.load(), themeColor: themeColor, bearName: characterName, accessory: bearAccessory, scarfColor: bearScarfColor, character: characterRaw, characterSymbol: characterSymbol, hiddenTodayItems: hiddenTodayItems, onRestoreToday: { item in
                store.setDoneToday(item, false)
                store.setSkippedToday(item, false)
            }, onSaveDailyNote: { logicalDay, memo, photoData in
                saveDailyNote(logicalDay: logicalDay, memo: memo, photoData: photoData)
            }, onDeleteDailyNote: { logicalDay in
                saveDailyNote(logicalDay: logicalDay, memo: "", photoData: nil)
            })
            .preferredColorScheme(appearanceColorScheme)
        }
        .sheet(item: $dailyNoteEditorTarget) { target in
            let record = dayRecords[Self.dayKey(forLogicalDay: target.logicalDay)]
            DailyNoteEditorView(logicalDay: target.logicalDay,
                                memo: record?.memo,
                                photoData: DailyNotePhotoStore.loadData(fileName: record?.dailyPhotoFileName),
                                onSave: { memo, photoData in
                                    saveDailyNote(logicalDay: target.logicalDay, memo: memo, photoData: photoData)
                                },
                                onDelete: {
                                    saveDailyNote(logicalDay: target.logicalDay, memo: "", photoData: nil)
                                })
            .preferredColorScheme(appearanceColorScheme)
        }
        .sheet(isPresented: $showingSettings, onDismiss: {
            pomodoroSettings = PomodoroStore.loadSettings()
            settingsSessionActive = false
            visitedSettingsTabs = []
            expandedBehaviorSection = nil
            diagnosticSectionExpanded = false
        }) { settingsSheet.preferredColorScheme(appearanceColorScheme) }
        .sheet(isPresented: presentedBinding($showingPomodoro, fromSettings: false), onDismiss: {
            pomodoroSettings = PomodoroStore.loadSettings()
        }) { PomodoroView().preferredColorScheme(appearanceColorScheme) }
        .sheet(isPresented: presentedBinding($showingChangelog, fromSettings: false)) { ChangelogView().preferredColorScheme(appearanceColorScheme) }
        .sheet(isPresented: presentedBinding($showingCharacter, fromSettings: false)) { characterSheet.preferredColorScheme(appearanceColorScheme) }
        .sheet(isPresented: presentedBinding($showingArchive, fromSettings: false)) { archiveSheetView }
        .sheet(isPresented: presentedBinding($showingReminders, fromSettings: false)) { remindersSheetView }
        .sheet(isPresented: presentedBinding($showingBulkTags, fromSettings: false)) { bulkTagsSheetView }
        .sheet(item: presentedItemBinding($pendingBackup, fromSettings: false)) { backup in importBackupSheetView(backup) }
        .sheet(item: presentedItemBinding($pendingTaskImport, fromSettings: false)) { preview in taskImportSheetView(preview) }
        .sheet(isPresented: $showingAdd) {
            LinkEditView(item: nil, categories: normalCategories) { store.upsert($0) }
                .id("add-link")
                .preferredColorScheme(appearanceColorScheme)
        }
        .sheet(item: $editingItem) { item in
            LinkEditView(
                item: item, categories: normalCategories,
                onSave: { store.upsert($0) },
                onCardChanged: { cardDidChange() },
                otherRegistrationsDeleteScope: SameURLSiteGroup
                    .registrations(
                        of: item, in: store.allRegistrations)
                    .filter { $0.id != item.id }
                    .map(\.savedPageDeleteScope)
                    .max {
                        SameURLSiteGroup.deleteHardness(of: $0)
                            < SameURLSiteGroup.deleteHardness(of: $1)
                    } ?? "all",
                groupRegistrationIDs: SameURLSiteGroup
                    .registrations(
                        of: item, in: store.allRegistrations)
                    .map(\.id))
                .id(item.id)
                .preferredColorScheme(appearanceColorScheme)
        }
        .sheet(isPresented: $showingAddTask) {
            TaskDefinitionEditView(
                definition: nil,
                taskTags: taskCategories,
                initialTag: selectedTaskTag,
                templates: taskStore.templates,
                onUpsertTemplate: { template in
                    taskStore.upsertTemplate(template)
                },
                onDeleteTemplate: { templateID in
                    taskStore.deleteTemplate(id: templateID)
                }
            ) { definition in
                saveTaskDefinition(definition)
            }
            .preferredColorScheme(appearanceColorScheme)
        }
        .sheet(isPresented: $showingPasteLink) {
            pasteLinkSheet
                .preferredColorScheme(appearanceColorScheme)
        }
        .sheet(item: $pendingTaskConfirmation) { definition in
            TaskDefinitionEditView(
                definition: definition,
                taskTags: taskCategories,
                initialTag: definition.tag,
                onSave: { updated in
                    saveTaskDefinition(updated)
                },
                isConfirmation: true
            )
            .preferredColorScheme(appearanceColorScheme)
        }
        .sheet(item: $editingTaskDefinition, onDismiss: {
            definitionEditNotice = nil
        }) { definition in
            definitionEditorView(
                definition: definition,
                notice: definitionEditNotice,
                onCreateTask: { saved in
                    creatingTaskDefinition = saved
                })
        }
        .sheet(item: $creatingTaskDefinition) { definition in
            TaskManualCreationView(
                definition: definition,
                taskTags: taskCategories,
                onCreate: { values in
                    let result = createManualTask(
                        definition: definition, values: values)
                    message = result
                    return result
                })
            .preferredColorScheme(appearanceColorScheme)
        }
        .sheet(item: $creatingFromCard) { card in
            newTaskCreatorView(card: card)
        }
        .sheet(item: $editingTaskOccurrence) { card in
            repeatTagSaveConfirmation(
                occurrenceNavigationView(
                    card: card,
                    items: taskEditNavigationItems,
                    navigationEnabled: taskEditNavigationEnabled,
                    fromPast: false))
            .preferredColorScheme(appearanceColorScheme)
        }
        .sheet(isPresented: $showingPastTasks) {
            // The tag confirmation also rides on the list
            // sheet itself: the definition editor opened
            // inside the list dismisses itself on save, so
            // this surviving screen is what presents it.
            repeatTagSaveConfirmation(
            TaskDefinitionListView(
                kind: .past,
                pastCards: taskStore.pastOccurrenceCards(),
                taskTags: taskCategories,
                subtitle: { _ in "" },
                onSaveDefinition: { saveTaskDefinition($0) },
                onDeleteDefinition: { deleteTaskDefinitionWithUndo($0) },
                onSaveTemplate: { name, definition in
                    taskStore.saveTemplate(from: definition, name: name)
                },
                occurrenceEditor: { card, navigationItems in
                    AnyView(repeatTagSaveConfirmation(
                        occurrenceNavigationView(
                            card: card, items: navigationItems,
                            navigationEnabled: true, fromPast: true))
                        .preferredColorScheme(appearanceColorScheme))
                },
                newTaskCreator: { card in
                    newTaskCreatorView(card: card)
                })
            .preferredColorScheme(appearanceColorScheme))
        }
        .sheet(isPresented: $showingFutureTasks) {
            repeatTagSaveConfirmation(
            TaskDefinitionListView(
                kind: .future,
                futureCards: taskStore.futureOccurrenceCards(),
                taskTags: taskCategories,
                subtitle: { _ in "" },
                onSaveDefinition: { saveTaskDefinition($0) },
                onDeleteDefinition: { deleteTaskDefinitionWithUndo($0) },
                onSaveTemplate: { name, definition in
                    taskStore.saveTemplate(from: definition, name: name)
                },
                onCreateTaskOccurrence: { definition, values in
                    createManualTask(definition: definition,
                                     values: values)
                },
                onDeleteOccurrence: { card in
                    deleteTaskOccurrenceWithUndo(card)
                },
                previewEntries: futureRepeatPreviewEnabled
                    ? taskStore.futureRepeatPreview(
                        startDay: futureRepeatPreviewStartDay,
                        days: futureRepeatPreviewDays)
                    : [],
                showPreview: $futureRepeatPreviewEnabled,
                previewDays: $futureRepeatPreviewDays,
                previewStartDay: $futureRepeatPreviewStartDay,
                occurrenceEditor: { card, navigationItems in
                    AnyView(repeatTagSaveConfirmation(
                        occurrenceNavigationView(
                            card: card, items: navigationItems,
                            navigationEnabled: true, fromPast: false))
                        .preferredColorScheme(appearanceColorScheme))
                },
                newTaskCreator: { card in
                    newTaskCreatorView(card: card)
                })
            .preferredColorScheme(appearanceColorScheme))
        }
        .sheet(isPresented: $showingRepeatingTasks) {
            // Same as the past/future lists: the list's own
            // definition editor dismisses itself on save, so
            // the repeat-tag confirmation is presented from
            // this sheet, which stays open underneath.
            repeatTagSaveConfirmation(
            TaskDefinitionListView(
                kind: .repeating,
                definitions: taskStore.repeatingDefinitions(),
                taskTags: taskCategories,
                subtitle: { repeatingTaskSubtitle($0) },
                onSaveDefinition: { saveTaskDefinition($0) },
                onDeleteDefinition: { deleteTaskDefinitionWithUndo($0) },
                onSaveTemplate: { name, definition in
                    taskStore.saveTemplate(from: definition, name: name)
                },
                onSetRepeatEnabled: { definition, enabled in
                    taskStore.setDefinitionEnabled(definition, enabled)
                    refreshNotifications()
                },
                onCreateTaskOccurrence: { definition, values in
                    createManualTask(definition: definition,
                                     values: values)
                })
            .preferredColorScheme(appearanceColorScheme))
        }
        .fullScreenCover(item: $browsingItem) { item in
            BrowserView(item: item, session: browserSession, items: store.items, effectiveTiming: { effectiveTiming(for: $0) }, globalPageZoom: globalPageZoom, sequenceRemaining: sequenceQueue.count, onSequenceAction: sequenceQueue.isEmpty ? nil : { action in sequenceAdvance(action) }, onExitSequence: { sequenceQueue = [] }, onChecked: { id, date, kind in handleChecked(id, at: date, kind: kind) }, onZoomChanged: { id, zoom in store.setZoom(id, zoom: zoom) }, onUpdateItem: { store.upsert($0) }, editCategories: normalCategories, editGroupInfo: { item in
                let group = SameURLSiteGroup.registrations(of: item, in: store.allRegistrations)
                let scope = group.filter { $0.id != item.id }.map(\.savedPageDeleteScope).max {
                    SameURLSiteGroup.deleteHardness(of: $0) < SameURLSiteGroup.deleteHardness(of: $1)
                } ?? "all"
                return (scope, group.map(\.id))
            }, onCardChanged: { cardDidChange() })
                .preferredColorScheme(appearanceColorScheme)
        }
        .fullScreenCover(item: $sequenceTaskCard) { card in
            SequenceTaskView(card: card, remaining: sequenceQueue.count,
                             onStart: {
                                 startTask(card)
                                 sequenceTaskCard = taskStore.visibleCards().first { $0.id == card.id } ?? card
                             },
                             onAction: { action in sequenceAdvance(action) })
                .interactiveDismissDisabled(true)
                .preferredColorScheme(appearanceColorScheme)
        }
    }

    private func alertPresentations<V: View>(_ content: V) -> some View {
        content
        .alert("タグ名がぶつかっています", isPresented: Binding(
            get: { !tagCollisions.isEmpty },
            set: { _ in })) {
            TextField("読み込む側の新しいタグ名",
                      text: $tagCollisionNewName)
            Button("キャンセル", role: .cancel) {
                resolveTagCollision(newName: nil)
            }
            Button("この名前で読み込む") {
                resolveTagCollision(
                    newName: tagCollisionNewName)
            }
        } message: {
            if let collision = tagCollisions.first {
                Text(collision.isTask
                     ? "読み込むタスクタグ「\(collision.name)」と同じ名前の通常タグが今あります。読み込む側の新しい名前を入力してください。キャンセルすると、そのタグのタスクはタグなしで読み込みます。"
                     : "読み込む通常タグ「\(collision.name)」と同じ名前のタスクタグが今あります。読み込む側の新しい名前を入力してください。キャンセルすると、そのタグのサイトはタグなしで読み込みます。")
            }
        }
        .alert("タグを追加", isPresented: presentedBinding($showingAddCategory, fromSettings: false)) {
            TextField("タグ名", text: $newCategory)
            Picker("種類", selection: $newCategoryKind) {
                Text("通常タグ").tag(TagKind.normal)
                Text("タスクタグ").tag(TagKind.task)
            }
            Button("キャンセル", role: .cancel) { newCategory = "" }
            Button("追加") { addCategoryFromAlert() }
        }
        .alert("アクセスしますか？", isPresented: Binding(
            get: { pendingCheckItem != nil },
            set: { if !$0 { pendingCheckItem = nil } }
        )) {
            Button("やめる", role: .cancel) { pendingCheckItem = nil }
            Button("アクセスする") {
                if let item = pendingCheckItem { performCheck(item) }
                pendingCheckItem = nil
            }
        } message: {
            Text("Wi-Fi時のみ確認する設定です。モバイル通信で最新確認しますか？")
        }
        .alert("アクセスしますか？", isPresented: presentedBinding($showingCheckAllAccessPrompt, fromSettings: false)) {
            Button("やめる", role: .cancel) {}
            Button("Wi-Fi対象を除いて更新") { performCheckAll(includeWiFiOnly: false) }
            Button("すべてアクセスする") { performCheckAll(includeWiFiOnly: true) }
        } message: {
            Text("Wi-Fi時のみ確認するサイトがあります。モバイル通信でどうしますか？")
        }
        // While settings is open, these alerts are shown from inside the
        // settings sheet instead. Presenting them from this underlying
        // view would dismiss the settings sheet.
        .alert("アプリ更新", isPresented: Binding(
            get: { showingAppUpdate && !showingSettings },
            set: { if !$0 { showingAppUpdate = false } }
        )) {
            Button("閉じる", role: .cancel) {}
        } message: {
            Text(appUpdateMessage ?? "")
        }
        .fileImporter(isPresented: presentedBinding($showingImporter, fromSettings: false), allowedContentTypes: [.json, .zip]) { result in
            importFile(result)
        }
        .alert("キャラクターの名前", isPresented: $showingBearName) {
            TextField("名前", text: $bearNameText)
            Button("キャンセル", role: .cancel) {}
            Button("保存") {
                let name = bearNameText.trimmingCharacters(in: .whitespacesAndNewlines)
                setCharacterName(name.isEmpty ? defaultCharacterName : name)
            }
        }
        .alert("保存ページを削除しますか？", isPresented: Binding(
            get: { savedPageDeleteItem != nil },
            set: { if !$0 { savedPageDeleteItem = nil } }
        )) {
            Button("キャンセル", role: .cancel) { savedPageDeleteItem = nil }
            Button("削除", role: .destructive) {
                if let item = savedPageDeleteItem {
                    message = deleteSavedPages(item)
                }
                savedPageDeleteItem = nil
                Task { await updateWebsiteDataSize() }
            }
        } message: {
            Text(savedPageDeleteItem.map { store.effectiveSavedPageDeleteScope(for: $0) } == "read"
                 ? "現在のページより前の既読分の保存ページだけを削除し、基準ページURLを現在のページへ移します。別の登録が必要とする分は消しません。総数は減りません。"
                 : "このサイトの保存ページを全部削除し、保存待ちも取り消します。続き位置と総数は残ります。")
        }
        .confirmationDialog("更新を止めますか？", isPresented: Binding(
            get: { stopCheckItem != nil },
            set: { if !$0 { stopCheckItem = nil } }
        ), titleVisibility: .visible) {
            Button("このサイトだけ止める") {
                if let item = stopCheckItem { stopChecking(item) }
                stopCheckItem = nil
            }
            Button("全部止める", role: .destructive) {
                stopAllChecking()
                stopCheckItem = nil
            }
            Button("キャンセル", role: .cancel) { stopCheckItem = nil }
        }
        .taskTemplateSaveAlert(
            definition: $templateSaveDefinition,
            onSave: { name, definition in
                taskStore.saveTemplate(from: definition, name: name)
                message = "テンプレート「\(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? definition.text : name)」を保存しました。タスク追加画面の上から選べます。"
            })
        .alert("共有不可", isPresented: $showingAppGroupWarning) {
            Button("OK", role: .cancel) {}
            Button("設定で確認") {
                settingsTab = 1
                pendingBehaviorSettingsExpansion = "widget"
                showingSettings = true
            }
        } message: {
            Text("署名プロファイルにApp Groupが含まれていない可能性があります。ウィジェットやポモドーロ、共有シートからの追加が連動しません。")
        }
        .alert("毎日ちょっとずつ", isPresented: Binding(
            get: { message != nil && !showingSettings },
            set: { if !$0 { message = nil } }
        )) {
            Button("OK", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
        .preferredColorScheme(appearanceColorScheme)
    }


    private var defaultCharacterName: String {
        CharacterCatalog.name(for: characterRaw)
    }
    private var characterName: String {
        if let dict = StoredJSON.loadStringEncoded(
               [String: String].self, raw: characterNamesRaw),
           let name = dict[characterRaw], !name.isEmpty { return name }
        return characterRaw == "bear" ? bearName : defaultCharacterName
    }
    private func setCharacterName(_ name: String) {
        var dict = StoredJSON.loadStringEncoded(
            [String: String].self, raw: characterNamesRaw) ?? [:]
        dict[characterRaw] = name
        if characterRaw == "bear" { bearName = name }
        if let text = StoredJSON.stringEncoded(dict) {
            characterNamesRaw = text
        }
    }
    private var characterSymbol: String {
        switch characterRaw {
        case "bird": return "bird.fill"
        case "penguin", "snowflake": return "snowflake"
        case "frog", "leaf": return "leaf.fill"
        case "sheep", "cloud": return "cloud.fill"
        case "sakura", "cosmos", "hydrangea", "lavender", "dandelion": return "camera.macro"
        case "sunflower", "sun": return "sun.max.fill"
        case "star": return "star.fill"
        case "moon": return "moon.fill"
        case "raindrop": return "drop.fill"
        case "rainbow": return "rainbow"
        case "carrot", "daikon", "pumpkin", "corn", "broccoli", "eggplant": return "carrot.fill"
        case "shokupan", "croissant", "melonpan", "anpan", "koppepan", "donut": return "birthday.cake.fill"
        case "goldfish", "octopus", "squid", "jellyfish", "whale", "whaleShark": return "fish.fill"
        case "policeCar", "fireTruck", "bus", "taxi", "truck": return "car.fill"
        case "train": return "tram.fill"
        case "pencil", "crayon", "ruler": return "pencil"
        case "scissors": return "scissors"
        case "eraser": return "eraser.fill"
        case "notebook", "book": return "book.fill"
        case "pencilCase": return "pencilcase.fill"
        case "apple", "strawberry", "mikan", "peach", "grapes", "watermelon", "cherry", "lemon": return "apple.logo"
        default: return "pawprint.fill"
        }
    }

    private func setAlternateIcon(_ name: String?) {
        guard UIApplication.shared.supportsAlternateIcons else {
            message = "この環境ではアイコンを変更できません。"
            return
        }
        UIApplication.shared.setAlternateIconName(name) { error in
            DispatchQueue.main.async {
                iconRefreshToken += 1
                if error != nil { message = "アイコンを変更できませんでした。" }
            }
        }
    }

    private var themeColor: Color { themeColor(for: themeColorRaw) }

    private var themePalette: ThemePalette {
        rewardPoints.resolvedTheme.palette(darkAppearance: isDarkAppearance)
    }

    private func themeColor(for raw: String) -> Color {
        switch raw {
        case "pink": return .pink
        case "orange": return .orange
        case "purple": return .purple
        case "blue": return .blue
        case "green": return .green
        case "pastelPink": return Color(red: 0.96, green: 0.62, blue: 0.75)
        case "mint": return Color(red: 0.45, green: 0.85, blue: 0.70)
        case "lavender": return Color(red: 0.70, green: 0.62, blue: 0.95)
        case "pastelYellow": return Color(red: 0.95, green: 0.80, blue: 0.35)
        case "strawberry": return Color(red: 0.94, green: 0.38, blue: 0.52)
        case "skySoda": return Color(red: 0.30, green: 0.72, blue: 0.92)
        case "cocoa": return Color(red: 0.55, green: 0.36, blue: 0.24)
        case "grapeSoda": return Color(red: 0.58, green: 0.42, blue: 0.88)
        default: return .teal
        }
    }

    /// nil follows the system appearance (the previous behaviour).
    private var appearanceColorScheme: ColorScheme? {
        switch appearanceModeRaw {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    private var isDarkAppearance: Bool {
        appearanceColorScheme == .dark || (appearanceColorScheme == nil && systemColorScheme == .dark)
    }

    /// Background room and character are linked: both shown or both hidden.
    private var showsCharacterBackground: Bool {
        characterDisplayModeRaw != "hidden" && roomBackgroundModeRaw != "none"
    }

    /// One-time migration to the linked behaviour, preserving whichever of
    /// the character / background the user had visible.
    private func migrateCharacterBackgroundLinkage() {
        let characterHidden = characterDisplayModeRaw == "hidden"
        let backgroundHidden = roomBackgroundModeRaw == "none"
        if characterHidden && !backgroundHidden {
            characterDisplayModeRaw = "large"
        } else if !characterHidden && backgroundHidden {
            roomBackgroundModeRaw = "strong"
        }
    }

    private var characterDisplayBinding: Binding<String> {
        Binding(get: { characterDisplayModeRaw }, set: { value in
            characterDisplayModeRaw = value
            if value == "hidden" {
                roomBackgroundModeRaw = "none"
            } else if roomBackgroundModeRaw == "none" {
                roomBackgroundModeRaw = "strong"
            }
        })
    }

    private var roomBackgroundBinding: Binding<String> {
        Binding(get: { roomBackgroundModeRaw }, set: { value in
            roomBackgroundModeRaw = value
            if value == "none" {
                characterDisplayModeRaw = "hidden"
            } else if characterDisplayModeRaw == "hidden" {
                characterDisplayModeRaw = "large"
            }
        })
    }

    /// Display order for the tag bar and tag settings, including the
    /// pseudo tags すべて / なし. Missing tags are inserted in their
    /// previous default positions; deleted tags drop out.
    private var tagDisplayOrder: [String] {
        let valid = Set(["すべて", "なし"] + store.categories)
        var order: [String] = []
        for tag in store.displayOrder
        where valid.contains(tag) && !order.contains(tag) {
            order.append(tag)
        }
        if !order.contains("すべて") { order.insert("すべて", at: 0) }
        for tag in store.categories where !order.contains(tag) {
            if let noneIndex = order.firstIndex(of: "なし") {
                order.insert(tag, at: noneIndex)
            } else {
                order.append(tag)
            }
        }
        if !order.contains("なし") { order.append("なし") }
        return order
    }

    /// Tags actually shown in the list tag selection row. Tags
    /// hidden by the eye button, and zero-count tags when that
    /// setting is on, stay in `tagDisplayOrder` (tag settings,
    /// editing choices) and only drop out here. すべて always
    /// shows; なし follows the zero-count rule like a real tag.
    /// Counts come from `makeTagCounts`, so search text never changes which
    /// tags are shown and sites that can be re-shown keep their
    /// tag visible.
    private var tagBarOrder: [String] {
        makeTagBarOrder(
            counts: makeTagCounts(
                allCards: taskStore.visibleCards()))
    }

    private func makeTagBarOrder(
        counts: [String: Int]
    ) -> [String] {
        tagDisplayOrder.filter { category in
            store.isShownInTagBar(category)
                && (!hideEmptyTags
                    || category == "すべて"
                    || (counts[category] ?? 0) > 0)
        }
    }

    /// Every tag's count in one pass over the sites and
    /// the already-generated task cards. The counts are
    /// the same as the old per-tag `tagCount`: すべて is
    /// only what すべて actually shows, なし is untagged
    /// sites only, and a real tag counts its sites plus
    /// its task cards. Search text never affects them.
    private func makeTagCounts(
        allCards: [TaskCardData]
    ) -> [String: Int] {
        var counts: [String: Int] = [:]
        for item in store.items where item.isArchived != true {
            if store.isShownInAll(tags: item.tagNames) {
                counts["すべて", default: 0] += 1
            }
            if item.tagNames.isEmpty {
                counts["なし", default: 0] += 1
            }
            for tag in item.tagNames {
                counts[tag, default: 0] += 1
            }
        }
        for card in allCards {
            if store.isShownInAll(tags: [card.effective.tag]) {
                counts["すべて", default: 0] += 1
            }
            counts[card.effective.tag, default: 0] += 1
        }
        return counts
    }

    /// Selects a tag arriving from an entrance outside the tag
    /// bar (initial tag, link, notification, Shortcut). A tag
    /// that is not currently in the bar falls back to すべて
    /// without rewriting the stored initial-tag setting.
    private func selectTagForEntrance(_ tag: String) {
        if tag == "なし", tagBarOrder.contains(tag) {
            selectedTags = []
            showUntaggedOnly = true
        } else if tag != "すべて", tagBarOrder.contains(tag) {
            selectedTags = [tag]
            showUntaggedOnly = false
        } else {
            selectedTags = []
            showUntaggedOnly = false
        }
    }

    /// If the selected tag (or any tag in an AND selection, or
    /// なし) has left the tag bar, return to すべて. Called when
    /// the bar contents change, so data changes, day rollover,
    /// turning the setting on and restoring all funnel here.
    private func reconcileTagSelectionWithTagBar() {
        let visible = Set(tagBarOrder)
        if showUntaggedOnly {
            if !visible.contains("なし") {
                selectedTags = []
                showUntaggedOnly = false
            }
        } else if selectedTags.contains(where: { !visible.contains($0) }) {
            selectedTags = []
            showUntaggedOnly = false
        }
    }

    private func saveTagDisplayOrder(_ order: [String]) {
        store.setDisplayOrder(order)
    }

    private func renameTagDisplayOrder(_ old: String, to new: String) {
        var order = tagDisplayOrder
        if order.contains(new) {
            order.removeAll { $0 == old }
        } else if let index = order.firstIndex(of: old) {
            order[index] = new
        }
        saveTagDisplayOrder(order)
    }

    private var bearScarfColor: Color {
        switch bearScarfColorRaw {
        case "red": return .red
        case "pink": return .pink
        case "blue": return .blue
        case "yellow": return .yellow
        case "lavender": return Color(red: 0.72, green: 0.62, blue: 0.95)
        case "mint": return Color(red: 0.45, green: 0.85, blue: 0.70)
        case "strawberry": return Color(red: 0.98, green: 0.62, blue: 0.72)
        default: return themeColor
        }
    }


    /// The state itself is gathered once in the list
    /// snapshot (0 = none done, 1 = some, 2 = all).
    private func todayRecordIcon(state: Int) -> String {
        switch state {
        case 2: return "checkmark.circle.fill"
        case 1: return "circle.lefthalf.filled"
        default: return "circle"
        }
    }
    private func todayRecordColor(state: Int) -> Color {
        switch state {
        case 2: return .green
        case 1: return .orange
        default: return .secondary
        }
    }
    private func todayRecordLabel(state: Int) -> String {
        switch state {
        case 2: return "全部済み"
        case 1: return "一部済み"
        default: return "未済み"
        }
    }

    private var appVersionText: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }


    // MARK: - Apple Watch sync

    /// Remaining sites/tasks for the Watch, in the same order as the
    /// iPhone list (tasks first, then sites in the current sort mode;
    /// 直近順 mixes tasks and sites), limited to the Apple Watch
    /// settings scope.
    private var watchSnapshot: WatchSnapshot {
        let todayOnly = watchScopeRaw == "today"
        let sitePool: [LinkItem]
        if todayOnly {
            sitePool = badgeTargetItems + (watchIncludeOptional ? optionalTargetItems : [])
        } else {
            sitePool = store.items.filter { item in
                item.isArchived != true && (watchIncludeOptional || !item.isOptionalSite)
            }
        }
        let taskPool = (todayOnly ? badgeTargetTaskCards
            : taskStore.visibleCards()).filter {
                store.isShownInAll(tags: [$0.effective.tag])
            }
        let entries = WatchEntryBuilder.entries(
            sitePool: sitePool,
            taskPool: taskPool,
            sortMode: sortModeRaw,
            linkStore: store,
            dayBoundaryMinutes: taskStore.dayBoundaryMinutes)
        return WatchSnapshot(generatedAt: Date(),
                             scope: todayOnly ? "today" : "all",
                             includeOptional: watchIncludeOptional,
                             entries: entries,
                             pomodoro: WatchPomodoroSnapshot(
                                 state: PomodoroStore.loadEffectiveState(),
                                 settings: PomodoroStore.loadSettings()),
                             healthSteps: healthSteps.displaySnapshot(
                                 boundary: DayBoundary(minutes: taskStore.dayBoundaryMinutes)),
                             dayBoundaryMinutes: taskStore.dayBoundaryMinutes,
                             dailyNote: watchDailyNoteSnapshot,
                             hideTitles: AppLockStore.currentConfig().hidesWatchTitles)
    }

    /// Today's note for the Watch, with a small photo copy inline
    /// (the Watch complication has no shared file to read).
    private var watchDailyNoteSnapshot: DailyNoteDisplaySnapshot {
        let logicalToday = DayBoundary.logicalDate(for: Date())
        var note = dailyNoteDisplaySnapshot(logicalToday: logicalToday)
        if let fileName = note.photoFileName {
            // Resized once per photo, then reused while
            // the photo is unchanged.
            note.photoData = DailyNotePhotoStore.resizedJPEGData(
                fileName: fileName, maxSide: 240,
                compressionQuality: 0.7)
        }
        return note
    }

    private func publishWatchSnapshot() {
        guard !StartupGuard.blocksDerivedRebuild else { return }
        loadDayRecords()
        WatchSyncManager.shared.publish(watchSnapshot)
    }

    /// Applies done/skip actions sent from the Watch. Actions that
    /// arrived while the app was in the background were queued by
    /// WatchSyncManager and are drained here.
    private func applyPendingWatchActions() {
        // Applying itself is the shared PendingActionApplier;
        // the screen adds badge, today's record, the
        // completion toast and the notification rebuild.
        guard PendingActionApplier.applyWatchActions(
            WatchSyncManager.shared.drainPendingActions(),
            linkStore: store, taskStore: taskStore,
            mode: .foreground) else { return }
        updateBadge()
        saveTodayRecord()
        checkCompletionToast()
        refreshNotifications()
    }


    // MARK: - iPhone widget sync and points

    private var widgetPhotoSettings: SurfacePhotoSettings {
        get {
            StoredJSON.loadStringEncoded(
                SurfacePhotoSettings.self,
                raw: widgetPhotoSettingsRaw)?.normalized
                ?? SurfacePhotoSettings()
        }
        nonmutating set {
            if let text = StoredJSON.stringEncoded(
                newValue.normalized) {
                widgetPhotoSettingsRaw = text
            }
        }
    }

    private var liveActivityPhotoSettings: SurfacePhotoSettings {
        get {
            StoredJSON.loadStringEncoded(
                SurfacePhotoSettings.self,
                raw: liveActivityPhotoSettingsRaw)?.normalized
                ?? SurfacePhotoSettings()
        }
        nonmutating set {
            if let text = StoredJSON.stringEncoded(
                newValue.normalized) {
                liveActivityPhotoSettingsRaw = text
            }
        }
    }

    private var widgetPhotoBinding: Binding<SurfacePhotoSettings> {
        Binding(get: { widgetPhotoSettings }, set: { widgetPhotoSettings = $0 })
    }

    private var liveActivityPhotoBinding: Binding<SurfacePhotoSettings> {
        Binding(get: { liveActivityPhotoSettings }, set: { liveActivityPhotoSettings = $0 })
    }

    private var widgetDefaults: PhoneWidgetDefaults {
        var defaults = PhoneWidgetDefaults(
            tag: widgetTag, scope: widgetScopeRaw,
            includeOptional: widgetIncludeOptional,
            background: widgetBackgroundRaw,
            showCharacter: widgetShowCharacter,
            showRowBackground: widgetShowRowBackground,
            homeActionMode: widgetHomeActionModeRaw,
            lockActionMode: widgetLockActionModeRaw,
            widgetPhoto: widgetPhotoSettings,
            liveActivityPhoto: liveActivityPhotoSettings)
        defaults.fontSize = widgetFontSizeRaw
        defaults.textColor = widgetTextColorRaw
        return defaults
    }

    private func widgetSortedSites(_ pool: [LinkItem]) -> [LinkItem] {
        switch sortModeRaw {
        case "recent":
            return pool.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast)
            }
        case "oldestChecked":
            return pool.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return ($0.lastCheckedAt ?? .distantPast) < ($1.lastCheckedAt ?? .distantPast)
            }
        case "name":
            return pool.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        case "added":
            return pool.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast)
            }
        default:
            let order = Dictionary(uniqueKeysWithValues: store.sortedItems.enumerated().map { ($1.id, $0) })
            return pool.sorted { (order[$0.id] ?? 0) < (order[$1.id] ?? 0) }
        }
    }

    /// Snapshot for the iPhone widget: today plus the next seven
    /// logical days, so the widget switches at the rollover time
    /// without the app being opened. Future days assume sites reset
    /// and tasks follow their schedule; unfinished tasks carry over.
    /// Today's finished count and target total for the
    /// fixed-text %6 / %7 values, from the same day-record
    /// calculation as the calendar and stamps.
    private var todayFormatCounts: (done: Int, target: Int) {
        let logicalToday = DayBoundary.logicalDate(for: Date())
        let record = DayRecordRefresher.refreshed(
            existing: dayRecords,
            items: store.items,
            taskCards: taskStore.targetCards(),
            occurrences: taskStore.occurrences,
            badgeTags: todayBadgeTags
        )[DayRecordRefresher.dayKey(forLogicalDay: logicalToday)]
        return (done: record?.doneCount ?? 0,
                target: record?.targetCount ?? 0)
    }

    private var phoneWidgetSnapshot: PhoneWidgetSnapshot {
        let boundary = DayBoundary(minutes: taskStore.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: Date())
        let calendar = Calendar.current
        // Judged once for all eight days instead of per day:
        // visible cards, today's counts, badge selections,
        // existing scheduled occurrences and pending repeats.
        let pendingCards = taskStore.visibleCards()
            .filter(\.isPending)
        let enrichEntries = taskStore.widgetEntryEnricher()
        let formatCounts = todayFormatCounts
        let badgeSelections = badgeDaySelectionsByTag
        var existingByDefinitionDay: [String: TaskOccurrence] = [:]
        for occurrence in taskStore.occurrences
        where !occurrence.manuallyCreated {
            let key = occurrence.definitionID.uuidString + "|"
                + String(calendar.startOfDay(
                    for: occurrence.scheduledDay)
                    .timeIntervalSince1970)
            if existingByDefinitionDay[key] == nil {
                existingByDefinitionDay[key] = occurrence
            }
        }
        let definitionsByID = Dictionary(
            (taskStore.definitions + taskStore.deletedDefinitions)
                .map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        let pendingRepeatOriginIDs = Set(
            taskStore.occurrences
                .filter { $0.status == .pending }
                .compactMap {
                    definitionsByID[$0.definitionID]?.repeatOriginID
                })
        var days: [PhoneWidgetDay] = []
        for offset in 0...7 {
            guard let logicalDay = calendar.date(byAdding: .day, value: offset, to: logicalToday) else { continue }
            let badgeTags = badgeSelections.targetScope(
                on: logicalDay, overrides: dayPeriods)
            func inScope(_ item: LinkItem) -> Bool {
                badgeTags.includes(tags: item.tagNames)
            }

            var entries: [PhoneWidgetEntry] = []

            // Tasks first, matching the iPhone list.
            if offset == 0 {
                for card in pendingCards.filter(\.isRemainingToday) {
                    entries.append(PhoneWidgetEntry(
                        id: "task-\(card.id.uuidString)", kind: "task",
                        title: card.effective.text, memo: card.effective.memo,
                        tags: [card.effective.tag], isOptional: false,
                        isTodayTarget: badgeTags.includes(tag: card.effective.tag),
                        isOptionalTodayScope: false, sortIndex: entries.count,
                        startedAt: card.occurrence.startedAt,
                        estimateMinutes: card.effective.estimateMinutes,
                        startTimeText: card.effective.hasStartTime ? card.effective.timeText : nil))
                }
            } else {
                // Unfinished occurrences carry over to future days,
                // except auto-expire tasks past their deadline.
                for card in pendingCards.filter({ card in
                    if card.effective.autoExpires,
                       let deadline = card.effective.deadlineDate(
                           effectiveDay: card.occurrence.effectiveDay,
                           boundary: boundary),
                       deadline <= boundary.actualStart(ofLogicalDay: logicalDay) {
                        return false
                    }
                    return true
                }) {
                    entries.append(PhoneWidgetEntry(
                        id: "task-\(card.id.uuidString)", kind: "task",
                        title: card.effective.text, memo: card.effective.memo,
                        tags: [card.effective.tag], isOptional: false,
                        isTodayTarget: badgeTags.includes(tag: card.effective.tag),
                        isOptionalTodayScope: false, sortIndex: entries.count,
                        startedAt: card.occurrence.startedAt,
                        estimateMinutes: card.effective.estimateMinutes,
                        startTimeText: card.effective.hasStartTime ? card.effective.timeText : nil))
                }
                // Occurrences postponed to this day. A real
                // occurrence is shown with its display
                // definition, so one left behind by a deleted
                // definition (frozen at deletion) still appears
                // on its future day instead of dropping out.
                var entryIDs = Set(entries.map(\.id))
                for occurrence in taskStore.occurrences
                where occurrence.status == .pending
                    && occurrence.effectiveDay == logicalDay
                    && !entryIDs.contains("task-\(occurrence.id.uuidString)") {
                    guard let definition = taskStore
                        .displayDefinition(for: occurrence)
                    else { continue }
                    let effective = EffectiveTaskValues(
                        definition: definition, occurrence: occurrence)
                    guard effective.hasScheduledDate else { continue }
                    entries.append(PhoneWidgetEntry(
                        id: "task-\(occurrence.id.uuidString)", kind: "task",
                        title: effective.text, memo: effective.memo,
                        tags: [effective.tag], isOptional: false,
                        isTodayTarget: badgeTags.includes(tag: effective.tag),
                        isOptionalTodayScope: false, sortIndex: entries.count,
                        startedAt: occurrence.startedAt,
                        estimateMinutes: effective.estimateMinutes,
                        startTimeText: effective.hasStartTime ? effective.timeText : nil))
                    entryIDs.insert("task-\(occurrence.id.uuidString)")
                }
                // Scheduled repeat occurrences only: a one-off
                // task and a manually created occurrence are
                // real occurrences already added above, and a
                // manual occurrence does not stand in for the
                // scheduled one (with skipping while pending
                // off, both appear; with it on, the pending
                // manual occurrence blocks the scheduled one).
                for definition in taskStore.definitions where definition.generatesOccurrences
                    && definition.repeatKind != .once
                    && TaskStore.isScheduled(
                        definition.repeatSchedule, on: logicalDay,
                        overrides: dayPeriods) {
                    let existing = existingByDefinitionDay[
                        definition.id.uuidString + "|"
                            + String(logicalDay.timeIntervalSince1970)]
                    if let existing {
                        guard existing.status == .pending,
                              !entryIDs.contains(
                                  "task-\(existing.id.uuidString)")
                        else { continue }
                        // The assumed-future pass below follows
                        // the current definition only; a real
                        // occurrence already here is shown with
                        // its display definition.
                        let effective = EffectiveTaskValues(
                            definition: taskStore.displayDefinition(
                                for: existing) ?? definition,
                            occurrence: existing)
                        entries.append(PhoneWidgetEntry(
                            id: "task-\(existing.id.uuidString)", kind: "task",
                            title: effective.text, memo: effective.memo,
                            tags: [effective.tag], isOptional: false,
                            isTodayTarget: badgeTags.includes(tag: effective.tag),
                            isOptionalTodayScope: false, sortIndex: entries.count,
                            startedAt: existing.startedAt,
                            estimateMinutes: effective.estimateMinutes,
                            startTimeText: effective.hasStartTime ? effective.timeText : nil))
                    } else if (definition.skippedScheduledDays ?? []).contains(where: {
                                  Calendar.current.startOfDay(for: $0) == logicalDay
                              }) {
                        continue
                    } else if definition.skipsNextIfPendingExists,
                              pendingRepeatOriginIDs.contains(definition.id) {
                        // A pending occurrence remains, so this scheduled
                        // day will be skipped instead of created.
                        continue
                    } else {
                        entries.append(PhoneWidgetEntry(
                            id: "task-future-\(definition.id.uuidString)-\(Int(logicalDay.timeIntervalSince1970))",
                            kind: "task",
                            title: definition.text, memo: definition.memo,
                            tags: [definition.tag], isOptional: false,
                            isTodayTarget: badgeTags.includes(tag: definition.tag),
                            isOptionalTodayScope: false, sortIndex: entries.count,
                            estimateMinutes: definition.estimateMinutes,
                            startTimeText: definition.hasStartTimeValue ? definition.timeText : nil))
                    }
                }
            }

            let sitePool = store.items.filter { item in
                item.isArchived != true
                    && (offset > 0 || (!item.isDoneToday && !item.isSkippedToday))
            }
            for item in widgetSortedSites(sitePool) {
                entries.append(PhoneWidgetEntry(
                    id: "site-\(item.id.uuidString)", kind: "site",
                    title: item.title, memo: item.memo ?? "",
                    tags: item.tagNames, isOptional: item.isOptionalSite,
                    isTodayTarget: !item.isOptionalSite && inScope(item),
                    isOptionalTodayScope: item.isOptionalSite && inScope(item),
                    sortIndex: entries.count,
                    startedAt: offset == 0 && item.isStartedToday ? item.startedAt : nil,
                    estimateMinutes: item.estimateMinutes,
                    startTimeText: item.startTimeText,
                    scheduledStartAt: item.scheduledStart(
                        on: logicalDay, boundary: boundary)))
            }

            days.append(PhoneWidgetDay(
                logicalDay: logicalDay,
                validFrom: boundary.actualStart(ofLogicalDay: logicalDay),
                entries: enrichEntries(entries, logicalDay, boundary),
                doneCount: offset == 0 ? formatCounts.done : nil,
                targetCount: offset == 0
                    ? formatCounts.target : nil))
        }
        for index in days.indices {
            days[index].entries = days[index].entries.map { entry in
                var entry = entry
                entry.isIncludedInAll =
                    store.isShownInAll(tags: entry.tags)
                return entry
            }
        }
        var snapshot = PhoneWidgetSnapshot(
            generatedAt: Date(),
            dayBoundaryMinutes: taskStore.dayBoundaryMinutes,
            tags: store.categories.map {
                PhoneWidgetTag(name: $0, colorRaw: store.tagColors[$0] ?? "",
                               kind: taskStore.isTaskTag($0) ? "task" : "normal")
            },
            days: days,
            defaults: widgetDefaults,
            themeID: rewardPoints.resolvedThemeID(),
            themeMode: rewardPoints.themeMode,
            selectedThemeID: rewardPoints.selectedThemeID,
            initialFreeThemeID: rewardPoints.initialFreeThemeID,
            unlockedThemeIDs: rewardPoints.unlockedIDs.filter { $0.hasPrefix("theme:") }.sorted(),
            specialBackgroundID: rewardPoints.specialBackgroundID,
            characterID: characterRaw,
            accessoryID: bearAccessory,
            themeColorRaw: themeColorRaw,
            pointsBalance: rewardPoints.balance,
            characterDisplayModeRaw: characterDisplayModeRaw,
            healthSteps: healthSteps.displaySnapshot(boundary: boundary),
            dailyNote: dailyNoteDisplaySnapshot(logicalToday: logicalToday),
            appLockDisplayRaw: AppLockStore.currentConfig()
                .effectiveWidgetDisplay.rawValue
        )
        snapshot.scarfColor = bearScarfColorRaw
        return snapshot
    }

    /// Today's note for the daily-note widget. The logical day is
    /// carried along so the widget can stop showing it at rollover.
    private func dailyNoteDisplaySnapshot(logicalToday: Date) -> DailyNoteDisplaySnapshot {
        let record = dayRecords[Self.dayKey(forLogicalDay: logicalToday)]
        return DailyNoteDisplaySnapshot(
            logicalDay: logicalToday,
            memo: record?.memo ?? "",
            photoFileName: record?.dailyPhotoFileName)
    }

    /// Mirrors a small copy of today's daily-note photo into the App
    /// Group for its widget. Skipped when the shared copy already
    /// matches today's photo, so frequent publishes stay cheap. The
    /// app-local photo (and the photo library original) is untouched.
    private func syncDailyNoteWidgetPhoto(_ note: DailyNoteDisplaySnapshot) {
        let existing = PhoneWidgetStore.loadSnapshot()?.dailyNote
        if existing?.logicalDay == note.logicalDay,
           existing?.photoFileName == note.photoFileName,
           note.photoFileName == nil || DailyNoteWidgetPhotoStore.hasImageData() {
            return
        }
        guard let fileName = note.photoFileName,
              let image = DailyNotePhotoStore.loadImage(fileName: fileName) else {
            DailyNoteWidgetPhotoStore.saveImageData(nil)
            return
        }
        let maxSide: CGFloat = 600
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let target = CGSize(width: max(1, image.size.width * scale),
                            height: max(1, image.size.height * scale))
        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        DailyNoteWidgetPhotoStore.saveImageData(
            resized.jpegData(compressionQuality: 0.75))
    }

    /// Publishes what the share extension needs: registered URLs
    /// for its duplicate check, tag names for its confirmation
    /// screen, and the confirmation on/off setting.
    private func publishShareSiteCatalog() {
        ShareSiteImporter.publishCatalog(
            linkStore: store, confirmation: shareSiteConfirmation,
            lockEnabled: appLockEnabled)
    }

    /// Imports sites added through the share sheet. The inbox in
    /// the App Group is the source of truth; this runs on launch
    /// and whenever the app comes to the foreground.
    private func importShareSiteInbox() {
        ShareSiteImporter.importInbox(
            linkStore: store, confirmation: shareSiteConfirmation,
            lockEnabled: appLockEnabled)
    }

    private func publishWidgetSnapshot() {
        guard !StartupGuard.blocksDerivedRebuild else { return }
        loadDayRecords()
        // Mirror the surface photos into the App Group first, so a
        // snapshot that enables them never points at a missing file.
        // If sharing was unavailable when the photo was chosen, this
        // is also the retry that eventually shares it.
        SurfacePhotoLocalStore.syncToAppGroup(
            widget: widgetPhotoSettings,
            liveActivity: liveActivityPhotoSettings
        )
        let snapshot = phoneWidgetSnapshot
        if let note = snapshot.dailyNote {
            syncDailyNoteWidgetPhoto(note)
        }
        PhoneWidgetSync.publish(snapshot)
    }

    private var widgetPreviewEntries: [PhoneWidgetEntry] {
        let snapshot = phoneWidgetSnapshot
        guard let day = snapshot.days.first else { return [] }
        return day.entries.filter { entry in
            let tagMatches = widgetTag == "すべて"
                ? (entry.isIncludedInAll ?? true)
                : (widgetTag == "なし" ? entry.tags.isEmpty : entry.tags.contains(widgetTag))
            guard tagMatches else { return false }
            if widgetScopeRaw == "today" {
                return entry.isTodayTarget || (widgetIncludeOptional && entry.isOptionalTodayScope)
            }
            return widgetIncludeOptional || !entry.isOptional
        }
    }

    /// Applies done/skip actions taken in the widget. A site action
    /// from a previous logical day earns its point but does not mark
    /// today done; a task action always applies to its occurrence.
    /// Applying itself is the shared PendingActionApplier; the
    /// screen supplies the point hooks and the after-effects.
    private func applyPendingWidgetActions() {
        let actions = PhoneWidgetSync.drainPendingActions()
        guard !actions.isEmpty else { return }
        taskStore.generateOccurrences()
        let hooks = PendingActionApplier.PointHooks(
            isAwardable: { action, actionDay, logicalToday in
                action.action == "done"
                    && action.createdAt >= rewardPoints.activatedAt
                    && actionDay <= logicalToday
            },
            awardSiteDone: { siteID, actionDay in
                rewardPoints.award(
                    key: "\(Self.dayKey(forLogicalDay: actionDay))|site-\(siteID.uuidString)|done",
                    points: 1)
            },
            revokeSiteDone: { siteID, actionDay in
                rewardPoints.revoke(
                    key: "\(Self.dayKey(forLogicalDay: actionDay))|site-\(siteID.uuidString)|done",
                    points: 1)
            },
            awardTaskDone: { occurrenceID in
                // Occurrence-scoped key: the same occurrence can
                // only be completed once, whenever the app
                // applies the action.
                rewardPoints.award(
                    key: "task-\(occurrenceID.uuidString)|done",
                    points: 1)
            },
            revokeTaskDone: { occurrenceID in
                rewardPoints.revoke(
                    key: "task-\(occurrenceID.uuidString)|done",
                    points: 1)
            })
        PendingActionApplier.applyWidgetActions(
            actions, linkStore: store, taskStore: taskStore,
            mode: .foreground, hooks: hooks)
        // Undoing a done can also take back today's all-done bonus.
        if actions.contains(where: { $0.action == "undoDone" }),
           !isAllBadgeTargetsDone {
            rewardPoints.revoke(key: "\(Self.dayKey(for: Date()))|allDone", points: 2)
        }
        updateBadge()
        saveTodayRecord()
        checkCompletionToast()
        refreshNotifications()
    }

    /// Awards points for completions observed in the app (and any the
    /// widget/notification paths already applied). Keys make every
    /// award once-only: per logical day and site, per task occurrence,
    /// and once per day for finishing all of today's targets.
    private func reconcilePoints() {
        let activatedAt = rewardPoints.activatedAt
        let boundary = DayBoundary(
            minutes: taskStore.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: Date())
        let calendar = Calendar.current
        // Settled records are pruned after the retention
        // setting, so reconciliation only (re)judges
        // completions inside that window; a late widget /
        // Watch action is settled by its apply hooks at
        // whatever age, then pruned from its settled date.
        let retention = AppSettings.int(
            .pointsRecordRetentionDays)
        let windowStart = retention > 0
            ? calendar.date(byAdding: .day, value: -retention,
                            to: logicalToday) ?? logicalToday
            : Date.distantPast
        var awards: [(key: String, points: Int)] = []
        var revocations: [(key: String, points: Int)] = []
        for item in store.items {
            guard let doneAt = item.doneAt,
                  doneAt >= activatedAt else { continue }
            let day = item.doneLogicalDay
                ?? boundary.logicalDate(for: doneAt)
            guard day > windowStart, day <= logicalToday
            else { continue }
            awards.append((
                key: "\(Self.dayKey(forLogicalDay: day))|site-\(item.id.uuidString)|done",
                points: 1))
        }
        for occurrence in taskStore.occurrences
        where occurrence.status == .completed
            && occurrence.pausedCompletion != true {
            guard let completedAt = occurrence.completedAt,
                  completedAt >= activatedAt else { continue }
            let day = occurrence.finishedLogicalDay
                ?? boundary.logicalDate(for: completedAt)
            guard day > windowStart, day <= logicalToday
            else { continue }
            awards.append((
                key: "task-\(occurrence.id.uuidString)|done",
                points: 1))
        }
        // All-done bonus by state, today and yesterday: a
        // day finished entirely from the widget / Watch is
        // settled on the next open, once, from its state.
        for offset in [0, -1] {
            guard let day = calendar.date(
                byAdding: .day, value: offset,
                to: logicalToday) else { continue }
            let finishedAfterActivation: Bool
            let allFinished: Bool
            if offset == 0 {
                allFinished = isAllBadgeTargetsDone
                finishedAfterActivation =
                    badgeTargetItems.contains {
                        ($0.doneAt ?? $0.skippedAt
                         ?? .distantPast) >= activatedAt
                    } || badgeTargetTaskCards.contains {
                        ($0.occurrence.operatedAt
                         ?? .distantPast) >= activatedAt
                    }
            } else {
                let scope = badgeDaySelectionsByTag.targetScope(
                    on: day, overrides: dayPeriods)
                let siteTargets = store.items.filter {
                    $0.isArchived != true && !$0.isOptionalSite
                        && scope.includes(tags: $0.tagNames)
                }
                let displayDefinitions =
                    taskStore.displayDefinitionsByOccurrenceID()
                let taskTargets = taskStore.occurrences.filter {
                    occurrence in
                    guard occurrence.status != .deleted,
                          let definition =
                            displayDefinitions[occurrence.id]
                    else { return false }
                    let effective = EffectiveTaskValues(
                        definition: definition,
                        occurrence: occurrence)
                    // A dateless task belongs to yesterday
                    // when it was finished or taken out for
                    // that day; its anchor day says nothing.
                    let belongs = effective.hasScheduledDate
                        ? occurrence.effectiveDay == day
                        : [occurrence.completedAt,
                           occurrence.skippedAt]
                            .compactMap { $0 }
                            .contains {
                                boundary.logicalDate(for: $0) == day
                            }
                    guard belongs else { return false }
                    return scope.includes(tag: effective.tag)
                }
                func siteFinished(_ item: LinkItem) -> Bool {
                    [item.doneAt, item.skippedAt]
                        .compactMap { $0 }
                        .contains {
                            boundary.logicalDate(for: $0) == day
                        }
                }
                allFinished = (!siteTargets.isEmpty
                               || !taskTargets.isEmpty)
                    && siteTargets.allSatisfy(siteFinished)
                    && taskTargets.allSatisfy { occurrence in
                        (occurrence.status == .completed
                         && occurrence.pausedCompletion != true)
                            || occurrence.status == .skipped
                            || occurrence.status == .expired
                            || (occurrence.status == .pending
                                && occurrence.skippedAt.map {
                                    boundary.logicalDate(for: $0)
                                        == day
                                } ?? false)
                    }
                finishedAfterActivation =
                    siteTargets.contains {
                        ($0.doneAt ?? $0.skippedAt
                         ?? .distantPast) >= activatedAt
                    } || taskTargets.contains {
                        ($0.operatedAt ?? .distantPast)
                            >= activatedAt
                    }
            }
            if allFinished, finishedAfterActivation {
                awards.append((
                    key: "\(Self.dayKey(forLogicalDay: day))|allDone",
                    points: 2))
            } else if offset == 0 {
                // State no longer all-finished (reopened,
                // un-done): the bonus goes back, and redoing
                // it pays again.
                revocations.append((
                    key: "\(Self.dayKey(forLogicalDay: day))|allDone",
                    points: 2))
            }
        }
        rewardPoints.awardAll(awards)
        // Reopened / un-done completions give their point
        // back through the same ledger, whenever it happens
        // (not only inside the undo window). Collected and
        // revoked in one batch, like the awards above, so
        // the ledger is re-read once instead of once per
        // unfinished task / site.
        for occurrence in taskStore.occurrences
        where occurrence.status != .completed
            && occurrence.status != .deleted {
            revocations.append((
                key: "task-\(occurrence.id.uuidString)|done",
                points: 1))
        }
        for item in store.items where !item.isDoneToday {
            revocations.append((
                key: "\(Self.dayKey(forLogicalDay: logicalToday))|site-\(item.id.uuidString)|done",
                points: 1))
        }
        rewardPoints.revokeAll(revocations)
    }

    private func openWidgetURL(_ url: URL) {
        guard url.scheme == "mainichi-chotto" else { return }
        if appLockGate.isLocked, url.host != "add-task" {
            pendingLockedURL = url
            return
        }
        if url.host == "add-task" {
            handleAddTaskLink(url)
            return
        }
        if url.host == "add-task-confirm" {
            showPendingTaskConfirmation()
            return
        }
        if url.host == "pomodoro" {
            // Directly to the Pomodoro screen, wherever the app
            // was left (list, settings, a site, records).
            browsingItem = nil
            showingSettings = false
            showingRecords = false
            showingPomodoro = true
            return
        }
        if url.host == "task" {
            // Directly to that task's screen (the occurrence
            // view). If it no longer exists, fall back to the
            // list instead of opening nothing.
            browsingItem = nil
            showingSettings = false
            showingRecords = false
            showingPomodoro = false
            let idText = url.pathComponents.dropFirst().first ?? ""
            if let occurrenceID = UUID(uuidString: idText),
               let card = taskStore.visibleCards()
                   .first(where: { $0.id == occurrenceID }) {
                openTaskOccurrence(card)
            }
            applyPendingWidgetActions()
            return
        }
        if url.host == "daily-note" {
            // From the daily-note widget: open today's note editor.
            loadDayRecords()
            showingSettings = false
            showingRecords = false
            browsingItem = nil
            dailyNoteEditorTarget = DailyNoteEditorTarget(
                logicalDay: DayBoundary.logicalDate(for: Date()))
            return
        }
        if url.host == "steps" {
            // Opening from the steps widget is also a morning check:
            // yesterday / last week is judged before settings show.
            checkHealthSteps()
            settingsTab = 1
            pendingHealthSettingsExpansion = true
            showingSettings = true
            return
        }
        guard url.host == "tag" else { return }
        let tag = url.pathComponents.dropFirst().first?
            .removingPercentEncoding ?? "すべて"
        browsingItem = nil
        searchText = ""
        selectTagForEntrance(tag)
        applyPendingWidgetActions()
    }

    /// Paste a `mainichi-chotto://add-task?...` link copied from
    /// elsewhere (for example the morning digest) and run it
    /// through the same addition as a tapped link.
    private var pasteLinkSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("mainichi-chotto://add-task?…",
                              text: $pastedLinkText, axis: .vertical)
                        .lineLimit(2...4)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button {
                        pastedLinkText = UIPasteboard.general.string ?? ""
                        pastedLinkMessage = nil
                    } label: {
                        Label("貼り付け", systemImage: "doc.on.clipboard")
                    }
                }
                if let pastedLinkMessage {
                    Section {
                        Text(pastedLinkMessage)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle("リンクを貼って追加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { showingPasteLink = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("実行") { runPastedLink() }
                        .disabled(pastedLinkText
                            .trimmingCharacters(
                                in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func runPastedLink() {
        let text = pastedLinkText
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text),
              TaskAddParameters(url: url) != nil else {
            pastedLinkMessage =
                "タスク追加リンクの形になっていません。"
            return
        }
        showingPasteLink = false
        handleAddTaskLink(url, fromPaste: true)
    }

    /// A `mainichi-chotto://add-task?title=...` link. Adding from a
    /// link is permission-controlled in settings (default off);
    /// with the confirmation screen on, the ordinary task editor
    /// opens with the parameters filled in, otherwise the task is
    /// added right away through the same addition as manual entry.
    private func handleAddTaskLink(_ url: URL, fromPaste: Bool = false) {
        guard let parameters = TaskAddParameters(url: url) else { return }
        // Permission off: ignore silently. Showing a warning each
        // time would let a page that repeatedly opens the link
        // stack warnings and interrupt whatever the user is doing.
        // A link pasted by hand inside the app is the user's own
        // action, so the external-link permission does not apply.
        guard fromPaste || linkTaskAddAllowed else { return }
        // While a confirmation screen is open, further links are
        // not accepted, so confirmations cannot pile up.
        guard pendingTaskConfirmation == nil else { return }
        // Face ID lock on: authenticate before adding, and ignore
        // further links while that prompt is up so prompts and
        // additions cannot pile up.
        guard !linkAddAuthInProgress else { return }
        linkAddAuthInProgress = true
        Task {
            let authenticated = await appLockGate
                .authenticateForExternalAdd(
                    reason: "リンクからタスクを追加します")
            linkAddAuthInProgress = false
            guard authenticated else { return }
            if !linkTaskAddConfirmation, !fromPaste {
                // At most 3 link additions per minute; further
                // links are ignored silently.
                guard TaskAddPermission.claimRateLimitSlot(source: "link")
                else { return }
            }
            let definition = parameters.makeDefinition(
                taskTagsInOrder: taskCategories)
            browsingItem = nil
            showingSettings = false
            if linkTaskAddConfirmation {
                pendingTaskConfirmation = definition
            } else {
                saveTaskDefinition(definition)
                message = "「\(definition.text)」を追加しました。"
            }
        }
    }

    /// External actions that arrived while the Face ID lock was on
    /// wait here; their pending flags/queues are untouched until
    /// the app unlocks.
    /// Once per launch: if the signing profile did not grant the
    /// App Group, say so instead of letting the widget, Pomodoro
    /// and share-sheet additions silently stop linking up.
    private func checkAppGroupAtLaunch() {
        guard !didCheckAppGroup else { return }
        didCheckAppGroup = true
        if !PhoneWidgetAppGroup.isAvailable {
            showingAppGroupWarning = true
        }
    }

    /// Queued saved pages due on connectivity (常時, and
    /// Wi-Fi時のみ on Wi-Fi). Called on launch, foreground
    /// return, connectivity return and unlock, so an entry
    /// queued offline is fetched once reachable even if
    /// the app was killed in between.
    private func processSavedPagePendingOnConnectivity() {
        guard !appLockGate.isLocked else { return }
        browserSession.refreshWiFiJudgement()
        guard browserSession.isOnline else { return }
        let isWiFi = browserSession.isWiFi
        Task {
            await SavedPagePendingProcessor.process(
                opportunity: .connectivity(isWiFi: isWiFi))
        }
    }

    private func processDeferredAfterUnlock() {
        cleanDeliveredIndividualNotifications()
        processSavedPagePendingOnConnectivity()
        checkAppGroupAtLaunch()
        openPendingLinkIfNeeded()
        if UserDefaults.standard.bool(forKey: "pocketLink.pendingOpenSettings") {
            openSettingsFromNotification()
        }
        handlePendingIntentAction()
        openPendingRemainingListIfNeeded()
        openPomodoroIfNeeded()
        restoreSettingsAfterShortcutIfNeeded()
        applyPendingWatchActions()
        applyPendingWidgetActions()
        importShareSiteInbox()
        showPendingTaskConfirmation()
        if let url = pendingLockedURL {
            pendingLockedURL = nil
            openWidgetURL(url)
        }
    }

    // MARK: - Face ID lock settings

    private var appLockConfigFromSettings: AppLockConfig {
        AppLockConfig(
            enabled: appLockEnabled,
            delayMinutes: appLockDelayMinutes,
            widgetDisplay: AppLockWidgetDisplay(
                rawValue: appLockWidgetDisplayRaw) ?? .show,
            notificationDisplay: AppLockNotificationDisplay(
                rawValue: appLockNotificationDisplayRaw) ?? .show,
            watchHideTitles: appLockWatchHideTitles
        ).normalized
    }

    /// Publishes lock settings to every surface (widget, Live
    /// Activity, notifications, Watch, share extension).
    private func refreshAppLockSurfaces() {
        AppLockStore.saveConfig(appLockConfigFromSettings)
        appLockGate.refreshConfig()
        publishShareSiteCatalog()
        refreshNotifications()
    }

    private func setAppLockEnabled(_ on: Bool) async {
        guard on != appLockEnabled else { return }
        if on, !AppLockStore.canAuthenticate {
            message = "このiPhoneではFace IDもパスコードも使えないため、ロックをオンにできません。"
            return
        }
        let authenticated = await appLockGate.authenticateForSettings(
            reason: on ? "Face IDロックをオンにします"
                       : "Face IDロックをオフにします")
        guard authenticated else {
            message = on ? "認証できなかったため、ロックはオフのままです。"
                         : "認証できなかったため、ロックはオンのままです。"
            return
        }
        appLockEnabled = on
        refreshAppLockSurfaces()
        if on { appLockGate.markUnlocked() }
    }

    /// Shows a task handed over by a Shortcut for confirmation, if
    /// one is waiting.
    private func showPendingTaskConfirmation() {
        guard let draft = TaskAddPermission.takePendingConfirmation() else {
            return
        }
        browsingItem = nil
        showingSettings = false
        pendingTaskConfirmation = draft
    }

    /// Replenishes all local notifications within iOS's 64 pending-request
    /// limit. Existing reminders/signing notifications are estimated first,
    /// remaining notifications use the rest, and the existing scheduler is
    /// then capped to whatever capacity remains.
    /// Removes the one delivered notification whose tap just
    /// opened its screen. Future reservations and repeats
    /// are pending requests, never touched here.
    private func removeTappedDeliveredNotification() {
        guard let identifier = UserDefaults.standard.string(
            forKey: "pocketLink.pendingTappedNotificationID")
        else { return }
        UserDefaults.standard.removeObject(
            forKey: "pocketLink.pendingTappedNotificationID")
        UNUserNotificationCenter.current()
            .removeDeliveredNotifications(
                withIdentifiers: [identifier])
    }

    /// The tapped destination no longer exists: keep the
    /// delivered notification, forget the tap.
    private func forgetTappedNotification() {
        UserDefaults.standard.removeObject(
            forKey: "pocketLink.pendingTappedNotificationID")
    }

    /// Delivered individual (task / site) notifications are
    /// cleared when the app opens, finished or not, so they
    /// do not pile up in Notification Center. Only
    /// delivered notifications of those two kinds are
    /// removed: pending reservations, aggregate (まとめ)
    /// notifications, reminders, signing-expiry and backup
    /// notifications are never touched. Callers gate on
    /// the app lock, so nothing is cleared before Face ID
    /// unlock succeeds.
    private func cleanDeliveredIndividualNotifications() {
        Task {
            let center = UNUserNotificationCenter.current()
            let delivered = await center.deliveredNotifications()
            let remove = delivered.filter {
                let kind = $0.request.content.userInfo["kind"]
                    as? String
                return kind == "task" || kind == "siteTiming"
            }.map(\.request.identifier)
            if !remove.isEmpty {
                center.removeDeliveredNotifications(
                    withIdentifiers: remove)
            }
        }
    }

    /// Delivered individual notifications for tasks that
    /// have finished, and aggregate notifications whose
    /// targets have all finished, are removed. Remaining
    /// (未完了) notifications without finished targets,
    /// future reservations, reminders, signing-expiry and
    /// backup notifications are never removed here.
    /// Called from refreshNotifications, which runs when a
    /// task is finished and when the screen opens.
    private func cleanDeliveredFinishedNotifications() {
        let finishedTaskIDs = Set(taskStore.occurrences.filter {
            $0.status == .completed || $0.status == .skipped
                || $0.status == .expired || $0.status == .deleted
        }.map(\.id))
        let finishedByDefinitionDay: Set<String> = Set(
            taskStore.occurrences.filter {
                finishedTaskIDs.contains($0.id)
            }.map {
                "\($0.definitionID.uuidString)|\(Int(Calendar.current.startOfDay(for: $0.scheduledDay).timeIntervalSince1970))"
            })
        let doneSiteIDs = Set(store.items.filter {
            $0.isDoneToday || $0.isSkippedToday
        }.map(\.id))
        let allTargetsDone = isAllBadgeTargetsDone
        let targetItems = badgeTargetItems
        let targetCards = badgeTargetTaskCards
        Task {
            let center = UNUserNotificationCenter.current()
            let delivered = await center.deliveredNotifications()
            var remove: [String] = []
            for notification in delivered {
                let info = notification.request.content.userInfo
                let kind = info["kind"] as? String
                if kind == "task" {
                    if let text = info["occurrenceID"] as? String,
                       let id = UUID(uuidString: text),
                       finishedTaskIDs.contains(id) {
                        remove.append(notification.request.identifier)
                    } else if let definitionID = info["definitionID"] as? String,
                              let dayText = info["scheduledDay"] as? String,
                              let day = Double(dayText),
                              finishedByDefinitionDay.contains(
                                "\(definitionID)|\(Int(Calendar.current.startOfDay(for: Date(timeIntervalSince1970: day)).timeIntervalSince1970))") {
                        remove.append(notification.request.identifier)
                    }
                } else if kind == "aggregate",
                          let text = info["entryIDs"] as? String,
                          !text.isEmpty {
                    let entryIDs = text.split(separator: ",").map(String.init)
                    let allFinished = entryIDs.allSatisfy { entryID in
                        if entryID.hasPrefix("task-"),
                           let id = UUID(uuidString: String(entryID.dropFirst(5))) {
                            return finishedTaskIDs.contains(id)
                        }
                        if entryID.hasPrefix("site-"),
                           let id = UUID(uuidString: String(entryID.dropFirst(5))) {
                            return doneSiteIDs.contains(id)
                                || !store.items.contains { $0.id == id }
                        }
                        return false
                    }
                    if allFinished {
                        remove.append(notification.request.identifier)
                    }
                } else if kind == "remaining" {
                    // まとめ通知: only when every target of
                    // its tag has finished.
                    let tag = info["tag"] as? String ?? "すべて"
                    let items = tag == "すべて"
                        ? targetItems
                        : targetItems.filter { $0.tagNames.contains(tag) }
                    let cards = tag == "すべて"
                        ? targetCards
                        : targetCards.filter { $0.effective.tag == tag }
                    let tagAllDone = tag == "すべて"
                        ? allTargetsDone
                        : (!items.isEmpty || !cards.isEmpty)
                            && items.allSatisfy {
                                $0.isDoneToday || $0.isSkippedToday
                            }
                            && cards.allSatisfy {
                                ($0.isCompleted
                                 && $0.occurrence.pausedCompletion != true)
                                    || $0.isSkipped || $0.isExpired
                            }
                    if tagAllDone {
                        remove.append(notification.request.identifier)
                    }
                }
            }
            if !remove.isEmpty {
                center.removeDeliveredNotifications(
                    withIdentifiers: remove)
            }
        }
    }

    /// Entry point for the whole update set (Watch and
    /// widget snapshots, Live Activities, notification
    /// rebuild). Several entrances fire for one operation
    /// (the button, then the change observers); calls in
    /// the same turn are merged and run once on the next
    /// run-loop pass, so the synchronous half does not run
    /// two or three times behind one tap. Permission
    /// requests and completions are merged, never dropped.
    private func refreshNotifications(requestPermission: Bool = false, firstLaunch: Bool = false, reassertPriorityOnForeground: Bool = false, rebuildLiveActivities: Bool = false, completion: (() -> Void)? = nil) {
        refreshRequestPermission =
            refreshRequestPermission || requestPermission
        refreshFirstLaunch = refreshFirstLaunch || firstLaunch
        refreshReassertPriority =
            refreshReassertPriority
            || reassertPriorityOnForeground
        refreshRebuildLiveActivities =
            refreshRebuildLiveActivities
            || rebuildLiveActivities
        if let completion {
            refreshCompletions.append(completion)
        }
        guard !refreshScheduled else { return }
        refreshScheduled = true
        Task { @MainActor in
            refreshScheduled = false
            let requestPermission = refreshRequestPermission
            let firstLaunch = refreshFirstLaunch
            let reassertPriority = refreshReassertPriority
            let rebuildLiveActivities =
                refreshRebuildLiveActivities
            let completions = refreshCompletions
            refreshRequestPermission = false
            refreshFirstLaunch = false
            refreshReassertPriority = false
            refreshRebuildLiveActivities = false
            refreshCompletions = []
            performRefreshNotifications(
                requestPermission: requestPermission,
                firstLaunch: firstLaunch,
                reassertPriorityOnForeground: reassertPriority,
                rebuildLiveActivities: rebuildLiveActivities,
                completions: completions)
        }
    }

    private func performRefreshNotifications(
        requestPermission: Bool, firstLaunch: Bool,
        reassertPriorityOnForeground: Bool = false,
        rebuildLiveActivities: Bool = false,
        completions: [() -> Void]
    ) {
        if StartupGuard.blocksDerivedRebuild {
            // Centre data is unreadable/protected: keep the
            // existing notifications, widgets, Live
            // Activities and badge instead of rebuilding
            // them from the empty-looking state.
            completions.forEach { $0() }
            return
        }
        cleanDeliveredFinishedNotifications()
        // One visible-cards calculation for the Live
        // Activity summaries and the notification context
        // below, instead of one per consumer.
        let cards = taskStore.visibleCards()
        publishWatchSnapshot()
        publishWidgetSnapshot()
        // Reconcile Live Activities with the current started entries
        // and Pomodoro state. This runs on launch, foreground return,
        // start/complete/pause/skip and widget/Watch action applying;
        // unchanged activities are not updated again.
        let liveActivityContext = PomodoroLiveActivityDisplayContext(
            characterID: characterRaw,
            showsCharacter: widgetShowCharacter && characterDisplayModeRaw != "hidden",
            themeSymbol: rewardPoints.resolvedTheme.symbol,
            accentHex: PomodoroLiveActivityDisplayContext.themeColorHex(for: themeColorRaw)
                ?? rewardPoints.resolvedTheme.accentHex,
            inkHex: rewardPoints.resolvedTheme.inkHex,
            backgroundHex: rewardPoints.resolvedTheme.backgroundHex,
            photo: liveActivityPhotoSettings,
            appLockDisplayRaw: AppLockStore.currentConfig()
                .effectiveWidgetDisplay.rawValue
        )
        let remaining = StartedEntryLiveActivityActionHandler.remainingSummary(
            linkStore: store,
            taskStore: taskStore,
            visibleCards: cards
        )
        let startedItems = StartedEntryLiveActivityActionHandler.startedItems(
            linkStore: store,
            taskStore: taskStore,
            visibleCards: cards
        )
        let startedEnabled = PomodoroStore.loadSettings()
            .effectiveStartedEntryLiveActivityEnabled
        // Stale at the next logical day, or sooner when a
        // task enters the near range / passes its start or
        // deadline; the next existing sync recomputes.
        let remainingStaleDate = [DayBoundary(
            minutes: taskStore.dayBoundaryMinutes
        ).nextBoundary(after: Date()),
        remaining.nextChangeAt].compactMap { $0 }.min()
        if reassertPriorityOnForeground || rebuildLiveActivities {
            // Foreground return (and the manual Live Activity
            // rebuild from Settings -> Data -> 診断, which
            // reuses this same sequence): sync Pomodoro, started
            // entries and remaining tasks in that order while
            // holding the gate, deferring every intermediate
            // priority re-assertion, then re-assert Dynamic
            // Island priority exactly once at the end. This
            // covers remaining content that changed as well as
            // content that did not: iOS may have dropped the
            // activity from the Dynamic Island either way while
            // it stayed on the Lock Screen. Ordinary syncs
            // below keep their previous behaviour and do not
            // re-send priority on every content update.
            let remainingCount = remaining.count
            let remainingNextTitle = remaining.nextTitle
            let remainingNextTitles = remaining.nextTitles
            let remainingNextTasks = remaining.nextTasks
            let remainingNextTag = remaining.nextTag
            let remainingNearCount = remaining.nearCount
            let remainingMode = remaining.mode
            let remainingNextTask = remaining.nextTask
            let formatDoneCount = remaining.formatDoneCount
            let formatTargetCount = remaining.formatTargetCount
            let remainingEnabled = remaining.showsLiveActivity
            let liveActivityCompletions = rebuildLiveActivities
                ? completions : []
            Task {
                await LiveActivitySyncGate.shared.acquire()
                if rebuildLiveActivities {
                    // Manual rebuild only: end all three kinds
                    // while holding the gate, then let the
                    // ordinary syncs below recreate whichever
                    // kinds are enabled and non-empty, in the
                    // foreground, through the same managers and
                    // last-applied records as a foreground
                    // return. Disabled / empty / unauthorised
                    // kinds stay ended and record their reason.
                    LiveActivityDynamicIslandPriority
                        .isManualRebuildInProgress = true
                    PomodoroDiagnostic.record(
                        "LA作り直し開始"
                        + " 回数=\(PomodoroDiagnostic.nextCount(key: "liveActivityManualRebuild"))"
                        + " 実前面=\(LiveActivityDynamicIslandPriority.foregroundSummary)"
                        + " 許可=\(LiveActivityDynamicIslandPriority.activitiesEnabledSummary)"
                        + " 前=[\(LiveActivityDynamicIslandPriority.snapshotSummary())]")
                    await LiveActivityReconciler.endAll(
                        PomodoroLiveActivityAttributes.self,
                        diagnosticLabel: "ポモドーロ",
                        deferPriorityRefresh: true,
                        onCleared: {
                            LiveActivityLastAppliedContent
                                .pomodoro = nil
                        })
                    await LiveActivityReconciler.endAll(
                        StartedEntryLiveActivityAttributes.self,
                        diagnosticLabel: "開始中",
                        deferPriorityRefresh: true,
                        onCleared: {
                            LiveActivityLastAppliedContent
                                .startedByEntryID = [:]
                        })
                    await LiveActivityReconciler.endAll(
                        RemainingLiveActivityAttributes.self,
                        diagnosticLabel: "未完了",
                        deferPriorityRefresh: true,
                        onCleared: {
                            LiveActivityLastAppliedContent
                                .remaining = nil
                        })
                    PomodoroDiagnostic.record(
                        "LA作り直し終了後"
                        + " [\(LiveActivityDynamicIslandPriority.snapshotSummary())]")
                }
                // One coordinator for the Pomodoro side: current
                // phase saved, next-phase notification, ambient,
                // Live Activity with this screen's appearance,
                // and widget timelines force-reloaded when the
                // phase rolled over while the app was away (the
                // snapshot publish above cannot see that change).
                // The full Watch snapshot was just published, so
                // the coordinator does not publish it again.
                await PomodoroSyncCoordinator
                    .reconcileAndWaitWhileLocked(
                        source: rebuildLiveActivities
                            ? "作り直し" : "前面復帰",
                        displayContext: liveActivityContext,
                        publishWatch: false,
                        deferPriorityRefresh: true)
                await StartedEntryLiveActivityManager
                    .syncAndWaitWhileLocked(
                        items: startedItems,
                        totalCount: remainingCount,
                        formatDoneCount: formatDoneCount,
                        formatTargetCount: formatTargetCount,
                        enabled: startedEnabled,
                        displayContext: liveActivityContext,
                        deferPriorityRefresh: true)
                await RemainingLiveActivityManager
                    .syncAndWaitWhileLocked(
                        remainingCount: remainingCount,
                        nextTitle: remainingNextTitle,
                        nextTitles: remainingNextTitles,
                        nextTasks: remainingNextTasks,
                        nextTag: remainingNextTag,
                        nearCount: remainingNearCount,
                        selectionMode: remainingMode,
                        nextTask: remainingNextTask,
                        formatDoneCount: formatDoneCount,
                        formatTargetCount: formatTargetCount,
                        enabled: remainingEnabled,
                        staleDate: remainingStaleDate,
                        displayContext: liveActivityContext,
                        deferPriorityRefresh: true)
                await LiveActivityDynamicIslandPriority
                    .refreshAllWhileLocked(
                        foregroundReassert: true,
                        manualRebuild: rebuildLiveActivities)
                if rebuildLiveActivities {
                    PomodoroDiagnostic.record(
                        "LA作り直し後"
                        + " 実前面=\(LiveActivityDynamicIslandPriority.foregroundSummary)"
                        + " [\(LiveActivityDynamicIslandPriority.snapshotSummary())]")
                    LiveActivityDynamicIslandPriority
                        .isManualRebuildInProgress = false
                }
                await LiveActivitySyncGate.shared.release()
                if !liveActivityCompletions.isEmpty {
                    await MainActor.run {
                        for completion in liveActivityCompletions {
                            completion()
                        }
                    }
                }
            }
        } else {
            // One coordinator for the Pomodoro side, as above.
            PomodoroSyncCoordinator.reconcile(
                source: "前面復帰",
                displayContext: liveActivityContext,
                publishWatch: false)
            StartedEntryLiveActivityManager.sync(
                items: startedItems,
                totalCount: remaining.count,
                formatDoneCount: remaining.formatDoneCount,
                formatTargetCount: remaining.formatTargetCount,
                enabled: startedEnabled,
                displayContext: liveActivityContext
            )
            RemainingLiveActivityManager.sync(
                remainingCount: remaining.count,
                nextTitle: remaining.nextTitle,
                nextTitles: remaining.nextTitles,
                nextTasks: remaining.nextTasks,
                nextTag: remaining.nextTag,
                nearCount: remaining.nearCount,
                selectionMode: remaining.mode,
                nextTask: remaining.nextTask,
                formatDoneCount: remaining.formatDoneCount,
                formatTargetCount: remaining.formatTargetCount,
                enabled: remaining.showsLiveActivity,
                staleDate: remainingStaleDate,
                displayContext: liveActivityContext
            )
        }
        // A manual rebuild's completions run after the Live
        // Activity sequence above, not after the notification
        // rebuild, so the diagnostic text can be re-read then.
        if !rebuildLiveActivities {
            notificationCompletions += completions
        }
        notificationRefreshTask?.cancel()
        let context = RemainingNotificationContext(
            items: store.items,
            badgeWeekdaysByTag: badgeWeekdaysByTag,
            badgeDaySelectionsByTag: badgeDaySelectionsByTag,
            dayPeriodOverrides: dayPeriods,
            taskCards: cards,
            taskDefinitions: taskStore.definitions,
            displayDefinitionsByOccurrenceID:
                taskStore.displayDefinitionsByOccurrenceID(),
            definitionsIncludingDeleted:
                taskStore.definitionsIncludingDeleted,
            taskOccurrences: taskStore.occurrences,
            taskTags: Set(taskCategories),
            tagOrder: tagDisplayOrder,
            dayBoundaryMinutes: taskStore.dayBoundaryMinutes
        )
        notificationRefreshTask = Task {
            if firstLaunch {
                await notificationStore.requestAuthorizationIfNeeded(firstLaunch: true)
            }
            guard !Task.isCancelled else { return }
            let completed = await NotificationRebuilder.rebuild(
                notificationStore: notificationStore,
                reminderStore: reminderStore,
                context: context,
                requestPermission: requestPermission,
                shouldContinue: { !Task.isCancelled })
            guard completed else { return }
            await notificationStore.refreshAuthorization()
            await MainActor.run {
                let waiting = notificationCompletions
                notificationCompletions = []
                for completion in waiting { completion() }
            }
        }
    }

    /// Manual clear from the notification settings screen: removes every
    /// pending and delivered notification of this app except the
    /// Pomodoro phase-end one (so a running timer still rings), but
    /// keeps all notification settings so they can be recreated
    /// afterwards.
    private func clearAllNotifications(completion: @escaping (Int, Int) -> Void) {
        notificationRefreshTask?.cancel()
        Task {
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests()
                .filter { !$0.identifier.hasPrefix(PomodoroStore.phaseEndNotificationID) }
            let delivered = await center.deliveredNotifications()
                .filter { !$0.request.identifier.hasPrefix(PomodoroStore.phaseEndNotificationID) }
            center.removePendingNotificationRequests(
                withIdentifiers: pending.map(\.identifier))
            center.removeDeliveredNotifications(
                withIdentifiers: delivered.map { $0.request.identifier })
            await MainActor.run { completion(pending.count, delivered.count) }
        }
    }

    /// Manual recreate from the notification settings screen: rebuilds
    /// every notification from the current settings and remaining items,
    /// then reports how many are pending.
    private func recreateAllNotifications(completion: @escaping (Int) -> Void) {
        refreshNotifications {
            Task {
                let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
                await MainActor.run { completion(pending.count) }
            }
        }
    }

    private var normalCategories: [String] {
        store.categories.filter { !taskStore.isTaskTag($0) }
    }

    private var taskCategories: [String] {
        store.categories.filter { taskStore.isTaskTag($0) }
    }

    private var selectedTaskTag: String? {
        selectedTags.first { taskStore.isTaskTag($0) }
    }

    /// Generates occurrences (expiring overdue auto-expire tasks
    /// first); a started task that expired stops the Pomodoro
    /// timer, and Live Activities reconcile via refreshNotifications.
    private func generateTaskOccurrences() {
        taskStore.generateOccurrencesEndingPomodoroIfNeeded()
    }

    private func openTaskOccurrence(
        _ card: TaskCardData,
        navigationItems: [TaskEditNavigationItem]? = nil) {
        taskEditNavigationItems = navigationItems ?? [.card(card)]
        taskEditNavigationEnabled = navigationItems != nil
        editingTaskOccurrence = card
    }

    /// The latest definition behind a card, when it still
    /// exists. A card shown with a frozen version carries
    /// that version's values, so opening the definition
    /// editor from the card itself would roll the latest
    /// definition back to the frozen one on save.
    private func latestTaskDefinition(
        for card: TaskCardData
    ) -> TaskDefinition? {
        taskStore.definitions.first {
            $0.id == card.definition.id
        }
    }

    /// The latest repeat definition that may be edited from
    /// this card, if any. This is the one place deciding
    /// 「繰り返し設定を編集」 availability: a pending or
    /// completed occurrence whose latest definition still
    /// exists and is repeating. A deleted definition and a
    /// one-off task return nil. The editor always opens on
    /// this latest definition, never the card's frozen copy.
    private func editableRepeatDefinition(
        for card: TaskCardData
    ) -> TaskDefinition? {
        guard card.isPending || card.isCompleted,
              let latest = latestTaskDefinition(for: card),
              latest.repeatKind != .once
        else { return nil }
        return latest
    }

    /// Whether the long-press menu may offer 編集 /
    /// 繰り返し設定を編集 for this card: repeat settings via
    /// `editableRepeatDefinition`, and a one-off task's own
    /// editor while its definition is the current one.
    private func canEditTaskDefinition(
        from card: TaskCardData
    ) -> Bool {
        if editableRepeatDefinition(for: card) != nil { return true }
        return card.definition.repeatKind == .once
            && !card.usesFrozenDefinition
            && latestTaskDefinition(for: card) != nil
    }

    private func saveTaskDefinition(_ definition: TaskDefinition) {
        // A deleted definition is never resurrected by an
        // edit, and the failure must not be silent (the
        // editor is not offered for one, but it can be
        // deleted while the editor is open).
        guard !taskStore.deletedDefinitions.contains(where: {
            $0.id == definition.id
        }) else {
            message = "削除済みのタスクのため保存できませんでした。"
            return
        }
        // Changing a repeat's tag always asks what happens
        // to its finished occurrences, whether any exist
        // or not. Cancelling the question still saves,
        // keeping the past as it was.
        if let old = taskStore.definitions.first(where: {
            $0.id == definition.id
        }), old.repeatKind != .once || definition.repeatKind != .once,
           old.tag != definition.tag.trimmingCharacters(
               in: .whitespacesAndNewlines) {
            pendingRepeatTagOld = old.tag
            pendingRepeatTagSave = definition
            return
        }
        performSaveTaskDefinition(definition, rewritePast: false,
                                  oldTag: nil)
    }

    private func performSaveTaskDefinition(
        _ definition: TaskDefinition,
        rewritePast: Bool, oldTag: String?
    ) {
        // A tag that already exists as a normal tag is never
        // silently turned into a task tag here; the editor
        // only offers task tags or a brand-new name, and a
        // brand-new name colliding with a normal tag keeps
        // the task tagless rather than converting it.
        var definition = definition
        let tag = definition.tag.trimmingCharacters(
            in: .whitespacesAndNewlines)
        if !tag.isEmpty, store.categories.contains(tag),
           !taskStore.isTaskTag(tag) {
            definition.tag = ""
            message = "「\(tag)」は通常タグのため、タスクタグにはできませんでした。タグなしで保存しました。"
        } else if !tag.isEmpty {
            store.addCategory(tag)
            taskStore.setKind(.task, for: tag)
        }
        taskStore.upsertDefinition(definition)
        if rewritePast, let oldTag {
            taskStore.rewriteFinishedTag(
                definitionID: definition.id,
                from: oldTag, to: definition.tag)
        }
        updateBadge()
        saveTodayRecord()
        refreshNotifications(requestPermission: true)
    }

    /// 「タスクを作成」 from a repeat, shared by the repeating
    /// list's long-press menu, the repeat editor opened from
    /// that list, and the repeat editor opened from a task in
    /// the normal list. Returns the message saying which list
    /// the created task went into.
    private func createManualTask(
        definition: TaskDefinition,
        values: TaskOccurrenceEditValues
    ) -> String {
        guard let created = taskStore.createManualOccurrence(
            definitionID: definition.id, values: values) else {
            return "「\(values.text)」を作れませんでした。"
        }
        let trimmedTag = values.tag.trimmingCharacters(
            in: .whitespacesAndNewlines)
        if !trimmedTag.isEmpty, !store.categories.contains(trimmedTag) {
            store.addCategory(trimmedTag)
            taskStore.setKind(.task, for: trimmedTag)
        }
        updateBadge()
        refreshNotifications(requestPermission: true)
        let logicalToday = DayBoundary.current.logicalDate(for: Date())
        let destination = created.effective.hasScheduledDate
            && created.occurrence.effectiveDay > logicalToday
            ? "未来のタスク一覧" : "通常の一覧"
        return "「\(created.effective.text)」を\(destination)に作りました。"
    }

    private func openPendingRemainingListIfNeeded() {
        let defaults = UserDefaults.standard
        guard let tag = defaults.string(forKey: "pocketLink.pendingRemainingTag") else { return }
        defaults.removeObject(forKey: "pocketLink.pendingRemainingTag")
        let pendingSiteID = defaults.string(
            forKey: "pocketLink.pendingNotificationSiteID")
        let pendingTaskOccurrenceID = defaults.string(
            forKey: "pocketLink.pendingNotificationTaskOccurrenceID")
        let pendingTaskDefinitionID = defaults.string(
            forKey: "pocketLink.pendingNotificationTaskDefinitionID")
        let pendingTaskScheduledDay = defaults.string(
            forKey: "pocketLink.pendingNotificationTaskScheduledDay")
        defaults.removeObject(
            forKey: "pocketLink.pendingNotificationSiteID")
        defaults.removeObject(
            forKey: "pocketLink.pendingNotificationTaskOccurrenceID")
        defaults.removeObject(
            forKey: "pocketLink.pendingNotificationTaskDefinitionID")
        defaults.removeObject(
            forKey: "pocketLink.pendingNotificationTaskScheduledDay")
        showingSettings = false
        showingReminders = false
        searchText = ""
        selectTagForEntrance(tag)
        // An individual notification opens its own target.
        // Only when the target is gone does the tag list
        // stay showing. Either way a screen opened, so the
        // tapped notification is removed. This runs only
        // when unlocked (callers gate on the lock, and the
        // deferred path runs after unlock), so a failed
        // Face ID attempt keeps the notification.
        if let pendingSiteID,
           let siteID = UUID(uuidString: pendingSiteID),
           let item = store.items.first(where: { $0.id == siteID }) {
            open(item)
            removeTappedDeliveredNotification()
            return
        }
        if pendingTaskOccurrenceID != nil
            || pendingTaskDefinitionID != nil {
            generateTaskOccurrences()
            let cards = taskStore.visibleCards()
            var card = pendingTaskOccurrenceID
                .flatMap { UUID(uuidString: $0) }
                .flatMap { id in cards.first { $0.id == id } }
            if card == nil,
               let definitionID = pendingTaskDefinitionID
                   .flatMap({ UUID(uuidString: $0) }),
               let scheduledDayEpoch = pendingTaskScheduledDay
                   .flatMap({ Double($0) }) {
                let scheduledDay = Calendar.current.startOfDay(
                    for: Date(timeIntervalSince1970: scheduledDayEpoch))
                card = cards.first {
                    $0.definition.id == definitionID
                        && !$0.occurrence.manuallyCreated
                        && Calendar.current.startOfDay(
                            for: $0.occurrence.scheduledDay)
                            == scheduledDay
                }
            }
            browsingItem = nil
            if let card {
                openTaskOccurrence(card)
            }
            removeTappedDeliveredNotification()
            return
        }
        browsingItem = nil
        removeTappedDeliveredNotification()
    }

    private func openPomodoroIfNeeded() {
        guard UserDefaults.standard.bool(forKey: "pocketLink.pendingOpenPomodoro") else { return }
        UserDefaults.standard.removeObject(forKey: "pocketLink.pendingOpenPomodoro")
        browsingItem = nil
        showingSettings = false
        showingReminders = false
        showingPomodoro = true
        removeTappedDeliveredNotification()
    }

    private func openSettingsFromNotification() {
        let wasPending = UserDefaults.standard.bool(
            forKey: "pocketLink.pendingOpenSettings")
        UserDefaults.standard.removeObject(forKey: "pocketLink.pendingOpenSettings")
        settingsTab = 4
        showingSettings = true
        if wasPending { removeTappedDeliveredNotification() }
    }

    /// Brings the settings sheet back after returning from the signing
    /// shortcut, if it is no longer showing. Only within 30 minutes of
    /// running the shortcut, so a stale flag never reopens settings on
    /// an unrelated later launch.
    private func restoreSettingsAfterShortcutIfNeeded() {
        guard restoreSettingsAfterShortcutAt > 0 else { return }
        let age = Date().timeIntervalSince1970 - restoreSettingsAfterShortcutAt
        restoreSettingsAfterShortcutAt = 0
        guard age >= 0, age < 30 * 60, !showingSettings, browsingItem == nil else { return }
        settingsTab = 4
        showingSettings = true
    }

    /// Sheets/alerts that can be opened both from the main view and from
    /// inside settings are attached in both places, gated by whether
    /// settings is showing. Presenting them only from the underlying view
    /// would dismiss the settings sheet first.
    private func presentedBinding(_ isPresented: Binding<Bool>, fromSettings: Bool) -> Binding<Bool> {
        Binding(
            get: { isPresented.wrappedValue && showingSettings == fromSettings },
            set: { if !$0 { isPresented.wrappedValue = false } }
        )
    }

    private func presentedItemBinding<T>(_ item: Binding<T?>, fromSettings: Bool) -> Binding<T?> {
        Binding(
            get: { showingSettings == fromSettings ? item.wrappedValue : nil },
            set: { if $0 == nil { item.wrappedValue = nil } }
        )
    }

    private var remindersSheetView: some View {
        ReminderListView(
            store: reminderStore,
            notificationStore: notificationStore,
            links: store.items.filter { $0.isArchived != true },
            categories: store.categories,
            taskTags: Set(taskCategories),
            onNotificationsChanged: { requestPermission in
                refreshNotifications(requestPermission: requestPermission)
            },
            onClearNotifications: { completion in
                clearAllNotifications(completion: completion)
            },
            onRecreateNotifications: { completion in
                recreateAllNotifications(completion: completion)
            }
        )
        .equatable()
        .preferredColorScheme(appearanceColorScheme)
    }

    private var archiveSheetView: some View {
        ArchiveListView(items: store.items.filter { $0.isArchived == true }, onRestore: { store.setArchived($0, false) }, onDelete: { item in
            // From settings, keep the archive (and settings) open; the
            // undo bar is shown inside settings instead.
            if !showingSettings { showingArchive = false }
            deleteWithUndo(item)
        })
        .preferredColorScheme(appearanceColorScheme)
    }

    private var bulkTagsSheetView: some View {
        BulkTagView(items: store.items.filter { $0.isArchived != true }, categories: normalCategories) { ids, tags in store.applyTags(tags, to: ids) }
            .preferredColorScheme(appearanceColorScheme)
    }

    private func importBackupSheetView(_ backup: PendingBackup) -> some View {
        ImportBackupView(backup: backup, preview: importPreview(for: backup)) { options in
            beginImport(backup, options: options)
        }
        .preferredColorScheme(appearanceColorScheme)
        .onDisappear {
            // While tag-collision questions are pending the
            // restore has not run yet, so the staged ZIP must
            // survive until finishImport removes it.
            if collisionImportBackup == nil,
               let url = backup.savedPagesArchiveURL {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private func taskImportSheetView(
        _ preview: TaskImportPreviewData
    ) -> some View {
        TaskImportPreviewView(preview: preview) { items in
            finishTaskImport(items)
        }
        .preferredColorScheme(appearanceColorScheme)
    }

    /// Adds the entries chosen in the task import preview.
    /// Append only, through the same tag registration and
    /// refresh steps as saving one task by hand.
    private func finishTaskImport(_ items: [TaskImportItem]) {
        guard !items.isEmpty else { return }
        for tag in Set(items.map(\.tag)) where !tag.isEmpty {
            store.addCategory(tag)
            taskStore.setKind(.task, for: tag)
        }
        taskStore.addImportedItems(items)
        stripTaskTagsFromSites()
        updateBadge()
        saveTodayRecord()
        refreshNotifications(requestPermission: true)
        message = "タスクを\(items.count)件追加しました。"
    }

    /// A site must not carry a task tag. Removes only task tags
    /// from sites, keeping their other tags. Runs on launch (for
    /// data saved before this rule), after a tag kind change and
    /// after an import.
    private func stripTaskTagsFromSites() {
        store.removeTagsFromSites(Set(taskCategories))
    }

    /// Gives new users a task tag from the start, and adds one once for
    /// existing users who have none. If the user later deletes it, the
    /// flag keeps it from coming back. An existing normal tag named
    /// 「タスク」 is never converted behind the user's back; a numbered
    /// task tag (「タスク2」 and so on) is added instead.
    private func ensureDefaultTaskTag() {
        guard !defaultTaskTagEnsured else { return }
        defaultTaskTagEnsured = true
        guard taskCategories.isEmpty else { return }
        var name = "タスク"
        var suffix = 2
        while store.categories.contains(name) {
            name = "タスク\(suffix)"
            suffix += 1
        }
        store.addCategory(name)
        taskStore.setKind(.task, for: name)
        // Put the default task tag right after 「すべて」.
        var order = tagDisplayOrder
        order.removeAll { $0 == name }
        let insertIndex = (order.firstIndex(of: "すべて") ?? -1) + 1
        order.insert(name, at: min(insertIndex, order.count))
        saveTagDisplayOrder(order)
    }

    private func addCategoryFromAlert() {
        let name = newCategory.trimmingCharacters(in: .whitespacesAndNewlines)
        let existed = store.categories.contains(name)
        store.addCategory(name)
        if !existed && store.categories.contains(name) {
            taskStore.setKind(newCategoryKind, for: name)
        }
        selectTagForEntrance(name)
        newCategory = ""
        newCategoryKind = .normal
    }

    private var displaySettingsForm: some View {
    Form {
        if !unseenUnlockIDs.isEmpty {
            Section {
                UnlockNoticeView(unseenIDs: unseenUnlockIDs) { confirmUnlockNotice() }
            }
        }
        displayBasicSection
        appearanceCategorySection
    }
    }

    /// Appearance choices grouped by kind. Each kind folds away, and
    /// point unlocking happens inside the kind it belongs to.
    private var appearanceCategorySection: some View {
        Section {
            HStack {
                Label("ポイント", systemImage: "star.circle.fill")
                    .foregroundStyle(.orange)
                Spacer()
                Text("\(rewardPoints.balance)")
                    .font(.headline)
                Text("済み1件で1、全部済みで追加2")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SeasonalThemeSettingsSection(points: rewardPoints, stampProgress: headerRoomProgress) { publishWidgetSnapshot(); refreshNotifications() }
                .seasonalDisclosure
            SeasonalThemeSettingsSection(points: rewardPoints, stampProgress: headerRoomProgress) { publishWidgetSnapshot(); refreshNotifications() }
                .specialBackgroundDisclosure
            DisclosureGroup("アイコン") { iconMenuRow }
            DisclosureGroup("テーマカラー") { themeColorMenuRow }
            DisclosureGroup("フォント") { fontMenuRow }
            Button {
                bearNameText = characterName
                showingCharacter = true
            } label: {
                HStack {
                    Text("キャラクター")
                    Spacer()
                    Text(Self.characterOptions.first { $0.id == characterRaw }?.name ?? characterName)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
        } header: {
            Text("テーマ・アイコン・キャラクター")
        } footer: {
            SettingsExplanationView("テーマ解放：自動は季節・イベントで変わります。スタンプで解放されるものは今までどおりで、ポイントを使うと欲しいものから先に解放できます。")
        }
    }

    private var displayBasicSection: some View {
        Section("表示") {
            Picker("明るさ", selection: $appearanceModeRaw) {
                ForEach(AppSettings.choices(.appearanceMode),
                        id: \.value) { choice in
                    Text(choice.label).tag(choice.value)
                }
            }
            .tint(.primary)
            Picker("表示形式", selection: $displayModeRaw) {
                ForEach(AppSettings.choices(.displayMode),
                        id: \.value) { choice in
                    Text(choice.label).tag(choice.value)
                }
            }
            .tint(.primary)
            Picker("並び替え", selection: $sortModeRaw) {
                ForEach(AppSettings.choices(.sortMode),
                        id: \.value) { choice in
                    Text(choice.label).tag(choice.value)
                }
            }
            .tint(.primary)
            Picker("サイトの文字サイズ", selection: $globalPageZoom) {
                ForEach(AppSettings.choices(.globalPageZoom),
                        id: \.value) { choice in
                    Text(choice.label).tag(Double(choice.value) ?? 0)
                }
            }
            .tint(.primary)
            .pickerStyle(.menu)
            Picker(AppSettings.label(.listFontSize), selection: listFontSizeBinding) {
                ForEach(AppSettings.choices(.listFontSize),
                        id: \.value) { choice in
                    Text(choice.label).tag(choice.value)
                }
            }
            .tint(.primary)
            .pickerStyle(.menu)
            OverdueColorPicker(selection: listOverdueColorBinding)
            SettingsExplanationView("一覧の超過色：開始・期限を過ぎたアイコンの色です。ロック画面・Dynamic Island・ウィジェットの超過の色とは別に設定できます。")
            Toggle("一言を表示", isOn: $showPhrase)
            Toggle("済みの進捗を表示", isOn: $showDoneProgress)
            Toggle("バーを表示", isOn: $showProgressBar)
            Toggle("今日の飾りを表示", isOn: $showTodayDecorations)
            Toggle("済みにしたらほめる", isOn: $showDonePraise)
        }
    }

    private func shortOptionTitle(_ title: String) -> String {
        title.components(separatedBy: "：").last ?? title
    }

    private var themeColorMenuRow: some View {
        Menu {
            ForEach(Self.themeColorOptions, id: \.id) { option in
                let unlocked = option.isFree
                    || headerRoomProgress >= StampPrices.themeColor
                    || rewardPoints.isPointUnlocked("themeColor:\(option.id)")
                    || themeColorRaw == option.id
                Button {
                    if unlocked { themeColorRaw = option.id }
                    else if rewardPoints.buy(id: "themeColor:\(option.id)", price: PointPrices.themeColor) {
                        themeColorRaw = option.id
                    }
                } label: {
                    Label(unlocked ? shortOptionTitle(option.title) : "\(shortOptionTitle(option.title))（\(PointPrices.themeColor)ポイント／スタンプ\(StampPrices.themeColor)個で解放）",
                          systemImage: themeColorRaw == option.id ? "checkmark" : (unlocked ? "circle.fill" : "lock.fill"))
                }
                .disabled(!unlocked && rewardPoints.balance < PointPrices.themeColor)
                .tint(themeColor(for: option.id))
            }
        } label: {
            HStack(spacing: 8) {
                Spacer()
                Circle().fill(themeColor).frame(width: 16, height: 16)
                Text(shortOptionTitle(Self.themeColorOptions.first { $0.id == themeColorRaw }?.title ?? "ティール"))
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
        }
        .tint(.primary)
    }

    private var fontMenuRow: some View {
        Menu {
            ForEach(Self.fontOptions, id: \.id) { option in
                let unlocked = option.isFree
                    || headerRoomProgress >= StampPrices.smallItem
                    || rewardPoints.isPointUnlocked("font:\(option.id)")
                    || fontStyleRaw == option.id
                Button {
                    if unlocked { fontStyleRaw = option.id }
                    else if rewardPoints.buy(id: "font:\(option.id)", price: PointPrices.smallItem) {
                        fontStyleRaw = option.id
                    }
                } label: {
                    Label(unlocked ? shortOptionTitle(option.title) : "\(shortOptionTitle(option.title))（\(PointPrices.smallItem)ポイント／スタンプ\(StampPrices.smallItem)個で解放）",
                          systemImage: fontStyleRaw == option.id ? "checkmark" : (unlocked ? "textformat" : "lock.fill"))
                }
                .disabled(!unlocked && rewardPoints.balance < PointPrices.smallItem)
            }
        } label: {
            HStack(spacing: 8) {
                Spacer()
                Text(shortOptionTitle(Self.fontOptions.first { $0.id == fontStyleRaw }?.title ?? "標準"))
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
        }
        .tint(.primary)
    }

    private var iconMenuRow: some View {
        let current = Self.iconOptions.first { $0.iconName == UIApplication.shared.alternateIconName } ?? Self.iconOptions[0]
        return Menu {
            ForEach(Self.iconOptions, id: \.title) { option in
                let isSelected = UIApplication.shared.alternateIconName == option.iconName
                let unlocked = option.isFree
                    || headerRoomProgress >= StampPrices.icon
                    || (option.iconName.map { rewardPoints.isPointUnlocked("icon:\($0)") } ?? true)
                    || isSelected
                Button {
                    if unlocked { setAlternateIcon(option.iconName) }
                    else if let iconName = option.iconName,
                            rewardPoints.buy(id: "icon:\(iconName)", price: PointPrices.icon) {
                        setAlternateIcon(iconName)
                    }
                } label: {
                    HStack(spacing: 8) {
                        IconPreviewView(iconName: option.iconName, size: 24, locked: !unlocked)
                        Text(unlocked ? option.title : "\(option.title)（\(PointPrices.icon)ポイント／スタンプ\(StampPrices.icon)個で解放）")
                        if isSelected { Image(systemName: "checkmark") }
                        else if !unlocked { Image(systemName: "lock.fill") }
                    }
                }
                .disabled(!unlocked && rewardPoints.balance < PointPrices.icon)
            }
        } label: {
            HStack(spacing: 8) {
                Spacer()
                IconPreviewView(iconName: current.iconName, size: 28, locked: false)
                Text(current.title).foregroundStyle(.secondary)
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
            }
        }
        .tint(.primary)
        .id(iconRefreshToken)
    }

    /// One behavior-settings heading open at a time; tapping the open
    /// heading closes it again.
    private func behaviorExpansion(_ key: String) -> Binding<Bool> {
        Binding(
            get: { expandedBehaviorSection == key },
            set: { expandedBehaviorSection = $0 ? key : nil }
        )
    }

    private var behaviorSettingsForm: some View {
    Form {
        Section {
            basicBehaviorGroup
            permissionBehaviorGroups
            PhoneWidgetSettingsSection(
                isExpanded: behaviorExpansion("widget"),
                liveActivityExpanded: behaviorExpansion("liveActivity"),
                tags: store.categories,
                tag: $widgetTag, scope: $widgetScopeRaw,
                includeOptional: $widgetIncludeOptional,
                background: $widgetBackgroundRaw,
                showCharacter: $widgetShowCharacter,
                showRowBackground: $widgetShowRowBackground,
                homeActionMode: $widgetHomeActionModeRaw,
                lockActionMode: $widgetLockActionModeRaw,
                fontSize: $widgetFontSizeRaw,
                textColor: $widgetTextColorRaw,
                theme: rewardPoints.resolvedTheme,
                specialBackgroundID: rewardPoints.specialBackgroundID,
                characterID: characterRaw,
                characterHidden: characterDisplayModeRaw == "hidden",
                tagColorRaw: store.tagColors[widgetTag] ?? "",
                themeColorRaw: themeColorRaw,
                accessoryID: bearAccessory,
                scarfColor: bearScarfColor,
                previewEntries: widgetPreviewEntries,
                widgetPhoto: widgetPhotoBinding,
                liveActivityPhoto: liveActivityPhotoBinding
            ) { publishWidgetSnapshot() } onPhotoChange: { refreshNotifications() }
            DisclosureGroup("Apple Watch", isExpanded: behaviorExpansion("watch")) {
                Picker("表示範囲", selection: $watchScopeRaw) {
                    ForEach(AppSettings.choices(.watchScope),
                            id: \.value) { choice in
                        Text(choice.label).tag(choice.value)
                    }
                }
                .tint(.primary)
                Toggle("任意サイトを含める", isOn: $watchIncludeOptional)
                Toggle("ロック中はタイトルを隠す", isOn: $appLockWatchHideTitles)
                    .onChange(of: appLockWatchHideTitles) { _, _ in
                        refreshAppLockSurfaces()
                    }
                Text("Face IDロックがオンのとき、Apple Watchではタイトルを隠して件数だけ出します。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HealthStepsSettingsSection(
                store: healthSteps,
                isExpanded: behaviorExpansion("health"),
                onToggle: { on in
                    applyHealthStepsEnabled(on)
                },
                onModeChange: { mode in
                    healthSteps.updateConfig(
                        mode: mode, goal: healthSteps.goal,
                        boundary: DayBoundary(minutes: taskStore.dayBoundaryMinutes))
                    checkHealthSteps()
                },
                onGoalChange: { goal in
                    healthSteps.updateConfig(
                        mode: healthSteps.mode, goal: goal,
                        boundary: DayBoundary(minutes: taskStore.dayBoundaryMinutes))
                    checkHealthSteps()
                },
                onRefresh: { checkHealthSteps() },
                onPermission: {
                    requestHealthStepsPermission()
                }
            )
            WeatherTaskSettingsSection(
                store: weatherTasks,
                taskTags: taskCategories,
                isExpanded: behaviorExpansion("weather"),
                onToggle: { on in
                    weatherTasks.setEnabled(on)
                    if on {
                        // Permission is asked only at this moment,
                        // when the user turns the feature on, and only
                        // when the current location is in the list.
                        checkWeatherTasks(
                            force: true,
                            askLocationPermission: weatherTasks.includesCurrentLocation)
                    }
                },
                onPlacesChange: {
                    if weatherTasks.enabled {
                        // Adding the current location asks for
                        // permission at that moment; other place
                        // changes only prompt when it is in the list
                        // and permission was never decided.
                        checkWeatherTasks(
                            force: true,
                            askLocationPermission: weatherTasks.includesCurrentLocation)
                    }
                },
                onCheckNow: { checkWeatherTasks(force: true) },
                onPermission: {
                    checkWeatherTasks(force: true, askLocationPermission: true)
                }
            )
            NovelSettingsSection(
                isExpanded: behaviorExpansion("novel"),
                editingDomain: $novelEditingDomain)
        }
    }
    }

    private var basicBehaviorGroup: some View {
            DisclosureGroup("基本動作", isExpanded: behaviorExpansion("basic")) {
                Picker("起動時", selection: $startupModeRaw) {
                    ForEach(AppSettings.choices(.startupMode),
                            id: \.value) { choice in
                        Text(choice.label).tag(choice.value)
                    }
                }
                .tint(.primary)
                Toggle("スワイプ左右を入れ替え", isOn: $swipeSwapped)
                Picker("済み・やらないの表示", selection: $doneDisplayModeRaw) {
                    ForEach(AppSettings.choices(.doneDisplayMode),
                            id: \.value) { choice in
                        Text(choice.label).tag(choice.value)
                    }
                }
                .tint(.primary)
                Picker("取得条件", selection: $globalCheckTimingRaw) {
                    ForEach(AppSettings.choices(.checkTiming),
                            id: \.value) { choice in
                        Text(choice.label).tag(choice.value)
                    }
                }
                .tint(.primary)
                Toggle("自動更新・保存", isOn: $wifiPrefetch)
                DatePicker("日替わり時刻", selection: Binding(
                    get: {
                        Calendar.current.date(bySettingHour: taskStore.dayBoundaryMinutes / 60, minute: taskStore.dayBoundaryMinutes % 60, second: 0, of: Date()) ?? Date()
                    },
                    set: { date in
                        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                        taskStore.setDayBoundaryMinutes((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
                    }
                ), displayedComponents: .hourAndMinute)
                Button { showingDayPeriods = true } label: { Label("過ごし方", systemImage: "calendar.badge.clock") }
                Button { showingAppLockSettings = true } label: { Label("Face IDロック", systemImage: "faceid") }
                Button { showingReminders = true } label: { Label("通知設定", systemImage: "bell") }
                Button { showingPomodoro = true } label: { Label { Text("ポモドーロ") } icon: { TomatoIcon(size: 20) } }
                Button { showingTimeouts = true } label: { Label("タイムアウト", systemImage: "timer") }
            }
    }

    private var permissionBehaviorGroups: some View {
        Group {
            DisclosureGroup("タスク追加の許可", isExpanded: behaviorExpansion("taskAdd")) {
                Toggle("リンクからタスクを追加", isOn: $linkTaskAddAllowed)
                if linkTaskAddAllowed {
                    Picker("リンク追加の確認画面", selection: $linkTaskAddConfirmation) {
                        ForEach(AppSettings.choices(.linkTaskAddConfirmation),
                                id: \.value) { choice in
                            Text(choice.label).tag(choice.value == "true")
                        }
                    }
                    .tint(.primary)
                    Text(linkTaskAddConfirmation
                         ? "リンクをタップすると、内容を確認・編集してから追加できます。"
                         : "確認画面なしにすると、リンクをタップしただけでタスクが追加されます。知らないリンクでも追加されることがあります。")
                        .font(.caption)
                        .foregroundStyle(linkTaskAddConfirmation ? Color.secondary : Color.orange)
                }
                Toggle("ショートカットからタスクを追加", isOn: $shortcutTaskAddAllowed)
                if shortcutTaskAddAllowed {
                    Picker("ショートカット追加の確認画面", selection: $shortcutTaskAddConfirmation) {
                        ForEach(AppSettings.choices(.shortcutTaskAddConfirmation),
                                id: \.value) { choice in
                            Text(choice.label).tag(choice.value == "true")
                        }
                    }
                    .tint(.primary)
                    Text(shortcutTaskAddConfirmation
                         ? "ショートカットを実行すると、内容を確認・編集してから追加できます。"
                         : "確認画面なしにすると、ショートカットを実行しただけでタスクが追加されます。")
                        .font(.caption)
                        .foregroundStyle(shortcutTaskAddConfirmation ? Color.secondary : Color.orange)
                }
                SettingsExplanationView("外部からのタスク追加：許可した入口だけ、最初はオフです。リンクとショートカットは別々に許可します。確認画面は最初は「あり」です（共有シートからのサイト追加は最初は「なし」で、意図して違います）。追加はどちらも1分間に3件までで、確認画面を開いている間は次のリンクを受け付けません。")
            }
            DisclosureGroup("共有シート", isExpanded: behaviorExpansion("shareSite")) {
                Picker("共有シート追加の確認画面", selection: $shareSiteConfirmation) {
                    ForEach(AppSettings.choices(.shareSiteConfirmation),
                            id: \.value) { choice in
                        Text(choice.label).tag(choice.value == "true")
                    }
                }
                .tint(.primary)
                Text((shareSiteConfirmation
                     ? "Safariなどで共有してこのアプリを選ぶと、タイトルとタグを確認してからサイトを追加できます。"
                     : "Safariなどで共有してこのアプリを選ぶと、そのままサイトとして追加されます。")
                     + "確認画面は最初は「なし」です（リンク・ショートカットからのタスク追加は最初は「あり」で、意図して違います）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            DisclosureGroup("バッジ", isExpanded: behaviorExpansion("badge")) {
                Picker("標準のバッジ対象", selection: $badgeTarget) {
                    Text("すべて").tag("すべて")
                    ForEach(store.categories, id: \.self) { tag in Text(tag).tag(tag) }
                    Text("なし").tag("なし")
                }
                .tint(.primary)
                .pickerStyle(.menu)
                Picker("バッジの数", selection: $badgeCountModeRaw) {
                    ForEach(AppSettings.choices(.badgeCountMode),
                            id: \.value) { choice in
                        Text(choice.label).tag(choice.value)
                    }
                }
                .tint(.primary)
                .pickerStyle(.menu)
                Text(storedBadgeWeekdaysByTag == nil && storedBadgeDaySelectionsByTag == nil
                     ? "バッジ件数と「今日は済み」の対象です。任意サイトは入りません。過ごし方はタグタブで設定できます。"
                     : "タグタブで過ごし方を設定しているため、そちらが優先されます。標準に戻すにはタグタブで過ごし方の設定をやめてください。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Surfaces after a 通常の日／休みの日 change: badge,
    /// today's record and notifications follow the new
    /// periods. Task creation itself is not generated here;
    /// only today's reflection, chosen on the management
    /// screen, creates or deletes today's tasks.
    private func refreshAfterDayPeriodChange() {
        updateBadge()
        saveTodayRecord()
        wasAllDone = isAllBadgeTargetsDone
        refreshNotifications()
    }

    /// Styles a task targets today, for the 過ごし方
    /// screen's deletion guard: a style named by a repeat
    /// (過ごし方 / 過ごし方の○日目 / 過ごし方の最後の日) of a
    /// task that has an occurrence today.
    private var todayTargetDayKinds: Set<DayKind> {
        let today = DayBoundary.logicalDate(for: Date())
        let definitionIDs = Set(taskStore.occurrences.filter {
            $0.status != .deleted
                && Calendar.current.isDate(
                    $0.effectiveDay, inSameDayAs: today)
        }.map(\.definitionID))
        var kinds: Set<DayKind> = []
        for definition in taskStore.definitions
        where definitionIDs.contains(definition.id) {
            let schedule = definition.repeatSchedule
            if schedule.kind.isDayStyleKind,
               let styleID = schedule.styleID {
                kinds.insert(DayKind(styleID: styleID))
            }
        }
        return kinds
    }

    /// Keeps 休みの日's own calendar destination and event
    /// title in step with the older single-destination
    /// settings, which the behaviour restore and the
    /// settings reset still write. Without this the style
    /// and the legacy fallback would disagree.
    private func syncRestDayStyleWithLegacyHolidaySettings() {
        var styles = DayStyleStore.loadAll()
        guard let index = styles.firstIndex(
            where: { $0.id == "rest" }) else { return }
        styles[index].calendarDestinationID =
            HolidayCalendarSettings.destinationID
        styles[index].calendarDestinationName =
            HolidayCalendarSettings.destinationName
        styles[index].eventTitle =
            HolidayCalendarSettings.eventTitle
        DayStyleStore.saveAll(styles)
    }

    private var dayPeriodSheetView: some View {
        DayPeriodManagementView(
            periods: $dayPeriods, themeColor: themeColor,
            onChange: { oldPeriods, newPeriods in
                DayPeriodStore.save(dayPeriods)
                let plan = taskStore.prepareDayPeriodChange(
                    oldPeriods: oldPeriods, newPeriods: newPeriods)
                refreshAfterDayPeriodChange()
                return plan
            },
            onReflectTasks: { plan in
                taskStore.applyDayPeriodTaskReflection(plan)
                refreshAfterDayPeriodChange()
            },
            onNotificationStartChange: {
                refreshNotifications()
            },
            todayTargetKinds: todayTargetDayKinds)
        .preferredColorScheme(appearanceColorScheme)
    }

    private var appLockSettingsSheetView: some View {
        NavigationStack {
            Form {
                Section {
                Toggle("Face IDロック", isOn: Binding(
                    get: { appLockEnabled },
                    set: { on in Task { await setAppLockEnabled(on) } }
                ))
                SettingsExplanationView("Face IDロック：開くときと追加時に確認します。Face IDが使えないときはパスコードで確認し、共有シートやショートカットから追加するときも確認します。最初はオフです。")
                if appLockEnabled {
                    Picker("ロックするタイミング", selection: $appLockDelayMinutes) {
                        ForEach(AppSettings.choices(.appLockDelayMinutes),
                                id: \.value) { choice in
                            Text(choice.label).tag(Int(choice.value) ?? 0)
                        }
                    }
                    .tint(.primary)
                    .onChange(of: appLockDelayMinutes) { _, _ in
                        refreshAppLockSurfaces()
                    }
                    Picker("ロック中のウィジェット", selection: $appLockWidgetDisplayRaw) {
                        ForEach(AppSettings.choices(.appLockWidgetDisplay),
                                id: \.value) { choice in
                            Text(choice.label).tag(choice.value)
                        }
                    }
                    .tint(.primary)
                    .onChange(of: appLockWidgetDisplayRaw) { _, _ in
                        refreshAppLockSurfaces()
                    }
                    Text("Live Activityも同じ表示になります。件数だけ表示・内容を隠すときは、ウィジェットから操作できません。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("ロック中の通知", selection: $appLockNotificationDisplayRaw) {
                        ForEach(AppSettings.choices(.appLockNotificationDisplay),
                                id: \.value) { choice in
                            Text(choice.label).tag(choice.value)
                        }
                    }
                    .tint(.primary)
                    .onChange(of: appLockNotificationDisplayRaw) { _, _ in
                        refreshAppLockSurfaces()
                    }
                }
                }
            }
            .navigationTitle("Face IDロック")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { showingAppLockSettings = false }
                }
            }
        }
        .preferredColorScheme(appearanceColorScheme)
    }

    private var tagSettingsForm: some View {
    // Counts and order gathered once for this form;
    // each row used to recount every tag's tasks.
    let counts = makeTagCounts(
        allCards: taskStore.visibleCards())
    let order = tagDisplayOrder
    return Form {
        Section {
            Toggle("対象がないタグを隠す", isOn: $hideEmptyTags)
        } footer: {
            SettingsExplanationView("空タグを隠す：対象がないタグだけ隠します。オンにすると、通常一覧のタグ選択で対象のサイトもタスクもないタグを隠します。「なし」も対象で、「すべて」は常に出ます。選択中のタグがなくなったら「すべて」に戻ります。")
        }
        Section {
            ForEach(order, id: \.self) { category in
                tagSettingsRow(
                    category, count: counts[category] ?? 0)
            }
            .onMove { offsets, destination in
                var moved = order
                moved.move(
                    fromOffsets: offsets, toOffset: destination)
                saveTagDisplayOrder(moved)
            }
            Button { showingAddCategory = true } label: { Label("タグを追加", systemImage: "plus") }
            if storedBadgeWeekdaysByTag != nil || storedBadgeDaySelectionsByTag != nil {
                Button(role: .destructive) {
                    badgeWeekdaysByTagRaw = ""
                    badgeDaySelectionsByTagRaw = ""
                } label: {
                    Label("過ごし方の設定をやめて標準に戻す", systemImage: "arrow.uturn.backward")
                }
            }
        } header: {
            Text("タグとバッジ対象")
        } footer: {
            SettingsExplanationView("タグとバッジ対象：並び・過ごし方・優先順位の設定です。行を押すとタグ編集が開き、ドラッグで並び替えられます。順番はタグバーに反映され、各タグの下に「今日は済み」の対象が出ます。「すべてと連動」のタグは「すべて」の過ごし方をそのまま使います。過ごし方は土日・祝日と、設定→動作→基本動作で登録した期間で決まり、平日・土日は曜日のみです。ここで設定すると、標準のバッジ対象よりこの設定が優先されます。任意サイトは入りません。")
        }
    }
    .environment(\.editMode, .constant(.active))
    }

    private func toggleTagBarVisibility(_ category: String) {
        let shown = !store.isShownInTagBar(category)
        store.setShownInTagBar(category, shown: shown)
        if !shown {
            // The selected tag just left the tag bar: clear the
            // selection back to すべて.
            if selectedTags.contains(category) {
                selectedTags = []
                showUntaggedOnly = false
            }
            if initialCategory == category { initialCategory = "すべて" }
        }
    }

    /// One tag in the list: name, kind, count and the
    /// 今日は済み target summary, with a chevron into the
    /// edit sheet. Editing itself lives only in that sheet.
    @ViewBuilder
    private func tagSettingsRow(
        _ category: String, count: Int
    ) -> some View {
        let isPseudo = category == "すべて" || category == "なし"
        Button {
            editingCategory = category
            editingCategoryNameText = category
            editingCategoryError = nil
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Circle().fill(tagTint(category, selected: true)).frame(width: 12, height: 12)
                    Text(category)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                    if !isPseudo {
                        Text(taskStore.isTaskTag(category) ? "タスク" : "通常")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                            .fixedSize()
                    }
                    if initialCategory == category {
                        Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption)
                    }
                    if !isPseudo, !store.isShownInTagBar(category) {
                        Image(systemName: "eye.slash")
                            .foregroundStyle(Color.orange)
                            .font(.caption)
                    }
                    Spacer(minLength: 4)
                    Text("\(count)件")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 4) {
                    Image(systemName: "calendar")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(badgeSelectionDisplayText(for: category))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(category)を編集、\(badgeSelectionDisplayText(for: category))")
    }

    /// "今日は済みの対象：毎日". While switched off the kept
    /// target days stay visible: "今日は済みの対象：対象なし（毎日）".
    private func badgeSelectionDisplayText(for category: String) -> String {
        let selection = badgeSelection(for: category)
        if isBadgeTargetEnabled(for: category) {
            return "今日は済みの対象：\(selection.label)"
        }
        return "今日は済みの対象：対象なし（\(selection.label)）"
    }

    /// The tag edit sheet: every per-tag setting in one place.
    /// すべて / なし cannot be renamed, recoloured or deleted,
    /// so they show only 最初に表示する and the target settings.
    @ViewBuilder
    private func tagEditSheetView(_ category: String) -> some View {
        let isPseudo = category == "すべて" || category == "なし"
        let selection = badgeSelection(for: category)
        // User-added 過ごし方 join the choices by name.
        // 通常の日 / 休みの日 keep their own choices above
        // (通常の日 / 休みの日), so they are not listed twice.
        let customDayStyles =
            DayStyleStore.activeAddedStyles()
        // A selection naming a style that is no longer an
        // active custom style (deleted, or 通常の日 /
        // 休みの日 from a backup) stays visible as the
        // current choice instead of showing blank.
        let currentDayStyle = selection.kind == .dayStyle
            ? selection.styleID.flatMap {
                DayStyleStore.style(id: $0)
            } : nil
        let showsCurrentDayStyle = currentDayStyle.map {
            style in
            !customDayStyles.contains { $0.id == style.id }
        } ?? false
        NavigationStack {
            Form {
                if !isPseudo {
                    Section {
                        HStack(spacing: 8) {
                            TextField("タグ名", text: $editingCategoryNameText)
                                .lineLimit(1)
                            Button("変更") { renameEditingCategory() }
                                .disabled(editingCategoryNameText
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                                    .isEmpty
                                    || editingCategoryNameText
                                        .trimmingCharacters(in: .whitespacesAndNewlines)
                                        == category
                                    || ["すべて", "なし"].contains(
                                        editingCategoryNameText
                                            .trimmingCharacters(in: .whitespacesAndNewlines)))
                        }
                        if let editingCategoryError {
                            Text(editingCategoryError)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    } header: {
                        Text("タグ名")
                    } footer: {
                        Text("既にあるタグ名にすると統合されます。")
                    }
                    Section {
                        Picker("種類", selection: Binding(
                            get: { taskStore.isTaskTag(category)
                                ? TagKind.task : TagKind.normal },
                            set: { newKind in
                                let current: TagKind = taskStore.isTaskTag(category)
                                    ? .task : .normal
                                guard newKind != current else { return }
                                let hasCards = store.items.contains {
                                    $0.tagNames.contains(category)
                                } || taskStore.definitions.contains {
                                    $0.tag == category
                                }
                                if hasCards {
                                    pendingTagKindChange = category
                                } else {
                                    taskStore.setKind(newKind, for: category)
                                    stripTaskTagsFromSites()
                                    refreshNotifications()
                                }
                            })) {
                            Text("通常").tag(TagKind.normal)
                            Text("タスク").tag(TagKind.task)
                        }
                        .tint(.primary)
                        Picker("色", selection: Binding(
                            get: { store.tagColors[category] ?? "" },
                            set: { raw in
                                store.setTagColor(
                                    category,
                                    color: TagColor(rawValue: raw))
                            })) {
                            Text("標準").tag("")
                            ForEach(TagColor.allCases, id: \.rawValue) { color in
                                Label(color.label, systemImage: "circle.fill")
                                    .tint(color.color)
                                    .tag(color.rawValue)
                            }
                        }
                        .tint(.primary)
                        Toggle("一覧のタグ選択に出す", isOn: Binding(
                            get: { store.isShownInTagBar(category) },
                            set: { shown in
                                if shown {
                                    store.setShownInTagBar(category, shown: true)
                                } else if store.isShownInTagBar(category) {
                                    toggleTagBarVisibility(category)
                                }
                            }))
                        Toggle("「すべて」に含める", isOn: Binding(
                            get: { store.isIncludedInAll(category) },
                            set: { included in
                                store.setIncludedInAll(
                                    category, included: included)
                                publishWidgetSnapshot()
                                publishWatchSnapshot()
                            }))
                        SettingsExplanationView("「すべて」に含める：オフのタグは「すべて」に出ません。このタグ自体を選んだときは出ます。バッジ・通知・記録は変わりません。")
                    }
                }
                Section {
                    Toggle("最初に表示する", isOn: Binding(
                        get: { initialCategory == category },
                        set: { on in
                            if on {
                                store.setShownInTagBar(category, shown: true)
                                initialCategory = category
                                selectTagForEntrance(category)
                            } else if initialCategory == category {
                                initialCategory = "すべて"
                                selectTagForEntrance("すべて")
                            }
                        }))
                    if category == "すべて",
                       initialCategory == "すべて" {
                        Text("最初に表示するタグは1つ必要です。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    Toggle("対象にする", isOn: Binding(
                        get: { selection.isTargetEnabled },
                        set: { setBadgeTargetEnabled(tag: category, on: $0) }))
                    Picker("過ごし方", selection: Binding(
                        get: {
                            selection.kind == .dayStyle
                                ? "style:\(selection.styleID ?? "")"
                                : "kind:\(selection.kind.rawValue)"
                        },
                        set: { choice in
                            if choice.hasPrefix("style:") {
                                setBadgeDayStyle(
                                    tag: category,
                                    styleID: String(
                                        choice.dropFirst(6)))
                            } else if let kind = DaySelectionKind(
                                rawValue: String(
                                    choice.dropFirst(5))) {
                                setBadgeSelectionKind(
                                    tag: category, kind: kind)
                            }
                        })) {
                        ForEach(DaySelectionKind.allCases.filter {
                            $0 != .dayStyle
                                && (category != "すべて"
                                    || $0 != .linkedToAll)
                        }) { kind in
                            Text(kind.label)
                                .tag("kind:\(kind.rawValue)")
                        }
                        ForEach(customDayStyles) { style in
                            Text(style.name)
                                .tag("style:\(style.id)")
                        }
                        if showsCurrentDayStyle,
                           let currentDayStyle {
                            Text(currentDayStyle.isDeleted
                                ? "\(currentDayStyle.name)（削除済み）"
                                : currentDayStyle.name)
                                .tag("style:\(currentDayStyle.id)")
                        }
                    }
                    .tint(.primary)
                    if selection.kind == .weekly {
                        WeekdayToggleRowView(
                            tag: category,
                            weekdays: Set(selection.weekdays),
                            tint: tagTint(category, selected: true),
                            onToggle: { weekday in
                                toggleBadgeWeekday(tag: category, weekday: weekday)
                            })
                    }
                    if selection.kind == .linkedToAll,
                       badgeDaySelectionsByTag["すべて"]?
                           .isTargetEnabled != true {
                        Text("「すべて」が対象になっていないため、このタグも対象になりません。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if selection.isTargetEnabled,
                              selection.kind == .weekly,
                              selection.weekdays.isEmpty {
                        Text("曜日を選んでください。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("バッジ・今日は済み")
                } footer: {
                    Text("対象をオフにしても過ごし方の設定は残ります。")
                }
                if !isPseudo {
                    Section {
                        Button(role: .destructive) {
                            pendingTagDeletion = category
                        } label: {
                            Label("タグを削除", systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle(category)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { editingCategory = nil }
                }
            }
            .alert("種類を変更", isPresented: Binding(
                get: { pendingTagKindChange != nil },
                set: { if !$0 { pendingTagKindChange = nil } })) {
                Button("キャンセル", role: .cancel) {
                    pendingTagKindChange = nil
                }
                Button("変更する") {
                    if let category = pendingTagKindChange {
                        taskStore.setKind(
                            taskStore.isTaskTag(category) ? .normal : .task,
                            for: category)
                        stripTaskTagsFromSites()
                        refreshNotifications()
                    }
                    pendingTagKindChange = nil
                }
            } message: {
                if let category = pendingTagKindChange {
                    let siteCount = store.items.filter {
                        $0.tagNames.contains(category)
                    }.count
                    let taskCount = taskStore.definitions.filter {
                        $0.tag == category
                    }.count
                    Text(taskStore.isTaskTag(category)
                         ? "「\(category)」を通常タグにします。登録済みのサイト\(siteCount)件とタスク\(taskCount)件は消えず、そのまま残ります。これから追加するカードの種類が変わります。"
                         : "「\(category)」をタスクタグにします。サイト\(siteCount)件からはこのタグだけ外れます（他のタグは残ります）。タスク\(taskCount)件はそのまま残ります。これから追加するカードの種類が変わります。")
                }
            }
            .alert("タグを削除", isPresented: Binding(
                get: { pendingTagDeletion != nil },
                set: { if !$0 { pendingTagDeletion = nil } })) {
                Button("キャンセル", role: .cancel) {
                    pendingTagDeletion = nil
                }
                Button("削除する", role: .destructive) {
                    if let category = pendingTagDeletion {
                        deleteTag(category)
                    }
                    pendingTagDeletion = nil
                }
            } message: {
                if let category = pendingTagDeletion {
                    Text("「\(category)」を削除します。サイトからはこのタグだけ外れます。タスクと過去分は残ります。")
                }
            }
            .confirmationDialog(
                "過去のタスクも新しいタグ名に直しますか？",
                isPresented: Binding(
                    get: { pendingTagRenameOld != nil },
                    set: { if !$0 {
                        pendingTagRenameOld = nil
                        pendingTagRenameNew = nil
                    } }),
                titleVisibility: .visible) {
                Button("過去分も直す") {
                    performRenameEditingCategory(includeFinished: true)
                }
                Button("未完了分だけ直す") {
                    performRenameEditingCategory(includeFinished: false)
                }
                Button("キャンセル", role: .cancel) {
                    pendingTagRenameOld = nil
                    pendingTagRenameNew = nil
                }
            } message: {
                Text("今日終わった分も、終わった分として元のタグ名のままにできます。")
            }
        }
        .preferredColorScheme(appearanceColorScheme)
    }

    /// Renames the tag open in the edit sheet, or merges it
    /// into an existing tag of the new name. A merge closes
    /// the sheet; a plain rename keeps editing under the new
    /// name, so the sheet never points at the old name.
    private func renameEditingCategory() {
        guard let old = editingCategory else { return }
        let new = editingCategoryNameText
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, new != "すべて", new != "なし",
              new != old else { return }
        if store.categories.contains(new),
           taskStore.kind(for: old) != taskStore.kind(for: new) {
            editingCategoryError = "通常タグとタスクタグは統合できません。"
            return
        }
        pendingTagRenameOld = old
        pendingTagRenameNew = new
    }

    private func performRenameEditingCategory(
        includeFinished: Bool
    ) {
        guard let old = pendingTagRenameOld,
              let new = pendingTagRenameNew else { return }
        pendingTagRenameOld = nil
        pendingTagRenameNew = nil
        let isMerge = store.categories.contains(new)
        store.renameCategory(old, to: new)
        taskStore.renameTag(old, to: new,
                            includeFinished: includeFinished)
        // Deleted definitions follow the rename like active
        // ones; frozen versions keep the old name snapshot.
        if taskStore.deletedDefinitions.contains(where: { $0.tag == old }) {
            for index in taskStore.deletedDefinitions.indices
            where taskStore.deletedDefinitions[index].tag == old {
                taskStore.deletedDefinitions[index].tag = new
            }
            taskStore.restoreSnapshot(
                tagKinds: taskStore.tagKinds,
                definitions: taskStore.definitions,
                deletedDefinitions: taskStore.deletedDefinitions,
                occurrences: taskStore.occurrences,
                definitionVersions: taskStore.definitionVersions,
                templates: taskStore.templates)
        }
        renameTagDisplayOrder(old, to: new)
        if selectedTags.contains(old) {
            selectedTags.remove(old)
            selectedTags.insert(new)
        }
        if initialCategory == old { initialCategory = new }
        if badgeTarget == old { badgeTarget = new }
        renameWeekdayTarget(old, to: new)
        renameBadgeWeekdayTag(old, to: new)
        notificationStore.renameTag(old, to: new)
        reconcileTagSelectionWithTagBar()
        editingCategoryError = nil
        if isMerge {
            editingCategory = nil
        } else {
            editingCategory = new
            editingCategoryNameText = new
        }
    }

    /// Deletes a tag from the edit sheet and closes it. The
    /// tag row stays in the database as deleted (past tasks
    /// keep it); only the site links come off.
    private func deleteTag(_ category: String) {
        store.deleteCategory(category)
        // Tag-specific notification rules go with the tag;
        // tasks, past occurrences, repeats and templates
        // stay. Templates keep existing, tagless, with no
        // trace of the deleted name.
        notificationStore.deleteTag(category)
        taskStore.clearTemplateTag(category)
        selectedTags.remove(category)
        if initialCategory == category { initialCategory = "すべて" }
        if badgeTarget == category { badgeTarget = "すべて" }
        removeBadgeWeekdayTag(category)
        if editingCategory == category { editingCategory = nil }
        updateBadge()
        refreshNotifications()
        publishWidgetSnapshot()
    }

    private var siteSettingsItems: [LinkItem] {
        let base = store.items.filter { item in
            item.isArchived != true &&
            (siteTimingFilterRaw == "all" ||
             (siteTimingFilterRaw == "excluded" ? item.isUpdateExcludedSite :
              (!item.isUpdateExcludedSite && store.effectiveTiming(for: item, global: globalCheckTiming).rawValue == siteTimingFilterRaw)))
        }
        switch siteSettingsSortRaw {
        case "added":
            return base.sorted {
                if ($0.createdAt ?? .distantPast) != ($1.createdAt ?? .distantPast) {
                    return ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast)
                }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        case "oldestChecked":
            return base.sorted {
                if ($0.lastCheckedAt ?? .distantPast) != ($1.lastCheckedAt ?? .distantPast) {
                    return ($0.lastCheckedAt ?? .distantPast) < ($1.lastCheckedAt ?? .distantPast)
                }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        case "newestChecked":
            return base.sorted {
                if ($0.lastCheckedAt ?? .distantPast) != ($1.lastCheckedAt ?? .distantPast) {
                    return ($0.lastCheckedAt ?? .distantPast) > ($1.lastCheckedAt ?? .distantPast)
                }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        case "tag":
            return base.sorted {
                let lhsTag = $0.tagNames.first ?? "￿"
                let rhsTag = $1.tagNames.first ?? "￿"
                if lhsTag != rhsTag { return lhsTag.localizedStandardCompare(rhsTag) == .orderedAscending }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        case "pinned":
            return base.sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        default:
            return base.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    private var uncheckedTodayItems: [LinkItem] {
        store.items.filter {
            $0.isArchived != true && !$0.isUpdateExcludedSite &&
            !($0.lastCheckedAt.map {
                DayBoundary.isSameLogicalDay($0, Date())
            } ?? false)
        }
    }

    private var siteSettingsForm: some View {
    Form {
        Section {
            Button { showingArchive = true } label: { Label("アーカイブ", systemImage: "archivebox") }
            Button { showingBulkTags = true } label: { Label("一括タグ付け", systemImage: "tag") }
            Button { requestCheckUncheckedToday() } label: {
                Label("今日未確認をまとめて最新確認（\(uncheckedTodayItems.count)件）", systemImage: "arrow.clockwise")
            }
            .disabled(uncheckedTodayItems.isEmpty || !browserSession.checkingIDs.isEmpty)
        }
        Section {
            if siteSettingsItems.isEmpty {
                Text(siteTimingFilterRaw == "all" ? "サイトはありません。" : "この取得条件のサイトはありません。")
                    .foregroundStyle(.secondary)
            }
            ForEach(siteSettingsItems) { item in
                SiteSettingsRowView(
                    item: item,
                    globalTimingLabel: globalCheckTiming.label,
                    onTiming: { store.setCheckTiming(item.id, timing: $0) },
                    onZoom: { store.setZoom(item.id, zoom: $0) },
                    onOptional: { store.setOptional(item, $0) },
                    onUpdateExcluded: { store.setUpdateExcluded(item, $0) }
                )
            }
        } header: {
            HStack(spacing: 8) {
                Text("サイト")
                Spacer()
                Menu {
                    Picker("並び替え", selection: $siteSettingsSortRaw) {
                        ForEach(AppSettings.choices(.siteSettingsSort),
                                id: \.value) { choice in
                            Text(choice.label).tag(choice.value)
                        }
                    }
                    .tint(.primary)
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .frame(width: 30, height: 30)
                        .background(Color.secondary.opacity(0.20), in: Circle())
                }
                .tint(.primary)
                .accessibilityLabel("サイトの並び替え")
                Menu {
                    Picker("取得条件", selection: $siteTimingFilterRaw) {
                        Text("すべて").tag("all")
                        ForEach(CheckTiming.allCases) { timing in Text(timing.label).tag(timing.rawValue) }
                        Text("更新対象外").tag("excluded")
                    }
                    .tint(.primary)
                } label: {
                    Image(systemName: "clock")
                        .frame(width: 30, height: 30)
                        .background((siteTimingFilterRaw == "all" ? Color.secondary.opacity(0.20) : themeColor.opacity(0.35)), in: Circle())
                }
                .tint(.primary)
                .accessibilityLabel("取得条件で絞り込む")
            }
            .textCase(nil)
        }
    }
    }

    private var dataSettingsForm: some View {
    Form {
        Section("アプリ") {
            HStack {
                Label("現在のバージョン", systemImage: "info.circle")
                Spacer()
                Text(appVersionText).foregroundStyle(.secondary)
            }
            Button { Task { await checkAppUpdate(showResult: true) } } label: {
                Label(latestAppVersion == nil ? "更新確認" : "更新あり \(latestAppVersion!)", systemImage: "arrow.down.circle")
            }
            Button { showingChangelog = true } label: { Label("更新内容", systemImage: "list.bullet.rectangle") }
            Link(destination: URL(string: "https://github.com/ya-builds/hello-ios-app")!) {
                Label("マニュアル", systemImage: "book")
            }
        }
        BackupSettingsSection(
            onRestore: { showingImporter = true },
            onImportTasks: { showingImporter = true },
            onCleanupFinished: {
                // Cleanup deletes unused frozen versions (and
                // orphan files) directly in the database.
                // Reload the live task store when leaving the
                // cleanup screen so its next save cannot write
                // a deleted frozen version back. The cleanup
                // screen also posts notificationsChanged at
                // deletion time, which reloads the same way;
                // this covers leaving without that delivery
                // having run yet.
                taskStore.reloadFromDefaults()
                novelStore.resyncFromDatabaseIfReadable()
                updateBadge()
                saveTodayRecord()
            })
        BackgroundShortcutGuideSection()
        Section("その他") {
            NavigationLink {
                StorageBreakdownView()
            } label: {
                Label("保存内容の内訳", systemImage: "chart.pie")
            }
            Button { browserSession.clearOpened() } label: { Label("開いたサイトを全部閉じる（\(browserSession.openedIDs.count)件）", systemImage: "xmark.circle") }
                .disabled(browserSession.openedIDs.isEmpty)
            Button(role: .destructive) { showingWebsiteDataClearConfirm = true } label: { Label("サイトの記録とログイン 約\(websiteDataSizeText)", systemImage: "internaldrive") }
            Button(role: .destructive) { showingSavedPageClearConfirm = true } label: { Label("保存したページ 約\(savedPageSizeText)", systemImage: "doc.richtext") }
            Button(role: .destructive) { clearWebCache() } label: { Label("キャッシュ掃除", systemImage: "trash") }
            Picker(AppSettings.label(.photoCacheLimitMB),
                   selection: $photoCacheLimitMB) {
                ForEach(AppSettings.choices(.photoCacheLimitMB),
                        id: \.value) { choice in
                    Text(choice.label)
                        .tag(Int(choice.value) ?? 16)
                }
            }
            .tint(.primary)
            SettingsExplanationView("写真キャッシュ上限：メモリにためる量で、写真は消えません。タスクの写真と今日の一言の写真を、それぞれこの上限までためます。超えた分は古いものから手放し、必要になったら写真ファイルから読み直します。上の「キャッシュ掃除」はサイト側の記録（Webキャッシュ）の掃除で、こちらとは別です。")
        }
        DataDiagnosticResetSectionsView(
            diagnosticExpanded: $diagnosticSectionExpanded,
            pageDiagnosticText: pageDiagnosticText,
            pomodoroDiagnosticText: pomodoroDiagnosticText,
            backgroundDiagnosticText: backgroundDiagnosticText,
            diagnosticEnabled: $diagnosticEnabled,
            backgroundDiagnosticEnabled: $backgroundDiagnosticEnabled,
            backgroundDiagnosticIncludeInBackup:
                $backgroundDiagnosticIncludeInBackup,
            onClearDiagnostics: {
                PageDiagnostic.clear()
                PomodoroDiagnostic.clear()
                BackgroundDiagnostic.clear()
                pageDiagnosticText = PageDiagnostic.text
                pomodoroDiagnosticText = PomodoroDiagnostic.text
                backgroundDiagnosticText = BackgroundDiagnostic.text
            },
            onRebuildLiveActivities: { done in
                refreshNotifications(
                    rebuildLiveActivities: true
                ) {
                    pageDiagnosticText = PageDiagnostic.text
                    pomodoroDiagnosticText = PomodoroDiagnostic.text
                    backgroundDiagnosticText =
                        BackgroundDiagnostic.text
                    done()
                }
            },
            onAddInitialSites: { addMissingInitialSites() },
            onAddInitialNotificationRules: {
                addMissingInitialNotificationRules()
            },
            onResetSettings: { showingResetSettingsConfirm = true }
        )
    }
    .alert("サイトの記録とログインを消しますか？", isPresented: $showingWebsiteDataClearConfirm) {
        Button("やめる", role: .cancel) {}
        Button("消す", role: .destructive) { clearWebsiteData() }
    } message: {
        Text("サイト内の記録やログイン状態も消える可能性があります。保存したページは消えません。")
    }
    .alert("保存したページを消しますか？", isPresented: $showingSavedPageClearConfirm) {
        Button("やめる", role: .cancel) {}
        Button("消す", role: .destructive) { clearSavedPages() }
    } message: {
        Text("保存したページを全部消します。「消さない」設定のサイトや、同じアドレスの登録で共有している分も消えます。保存待ちも取り消します。小説の続き位置と総数は残ります。")
    }
    .alert("設定を初期に戻しますか？", isPresented: $showingResetSettingsConfirm) {
        Button("やめる", role: .cancel) {}
        Button("初期に戻す", role: .destructive) {
            // Resetting turns the Face ID lock off, so it needs the
            // same authentication as turning the lock off.
            Task {
                if appLockEnabled {
                    let authenticated = await appLockGate
                        .authenticateForSettings(
                            reason: "設定を初期に戻します")
                    guard authenticated else {
                        message = "認証できなかったため、設定はそのままです。"
                        return
                    }
                }
                resetSettingsToDefaults()
            }
        }
    } message: {
        Text("次の設定が初期値に戻ります。表示・動作（表示形式、最初に表示するタグ、取得条件、並び替え、起動時、アプリの文字サイズ、サイトの文字サイズ、標準のバッジ対象とタグごとの過ごし方、過ごし方の期間、過ごし方ごとの通知開始時刻、休みの日の予定名と登録先カレンダー（カレンダー側に入れた予定は消えません）、スワイプ左右を入れ替え、済み・やらないの表示、自動更新・保存、繰り返しの作成予定を表示、サイト設定の並び替えと絞り込み）、キャラクター・テーマ色・テーマ選択と特別背景・背景画像（写真も削除されます）・アプリアイコン、ウィジェット／Live Activity／Dynamic Island（ウィジェットの文字サイズ・色を含む新しいウィジェットの初期値、背景写真も削除されます）、Apple Watch、ポモドーロ（プリセットも消えます）、ヘルスケア、天気、未完了通知ルール、時報（全部消えます）、日替わり処理で昨日分の通知を消す設定、リマインダー（全部消えます）、署名通知とバックアップ通知、自動バックアップ（保存先・世代・曜日、保存ページを含める頻度・回数、Cookieを含めるかどうか、バックアップ後に自動お掃除）と同期コピー先、診断の記録（全体と裏処理、バックアップに含めるかどうか）、タイムアウト、タグ色・タグバー非表示・タグ表示順、日替わり時刻、小説モードの文字サイズと小説ドメイン設定を含む小説モード設定、タスク追加許可、共有シート追加の確認画面、Face IDロック。\n消えないもの: 過ごし方（名前・色・印と、増やした過ごし方の登録先カレンダー・予定名）、登録サイト、タスク、済み記録・スタンプ、ポイント・解放、各サイトの記録（保存ページや小説の続き位置も消えません）、長押しで個別に変えたウィジェット設定（初期化とバックアップの対象外です）、ダウンロード済みのポモドーロ環境音。")
    }
    .onAppear {
        pageDiagnosticText = PageDiagnostic.text
        pomodoroDiagnosticText = PomodoroDiagnostic.text
        backgroundDiagnosticText = BackgroundDiagnostic.text
        Task { await updateWebsiteDataSize() }
    }
    }

    private var settingsTabTitle: String {
        switch settingsTab {
        case 1: return "動作"
        case 2: return "タグ"
        case 3: return "サイト"
        case 4: return "データ"
        default: return "表示"
        }
    }

    private var settingsSheet: some View {
        settingsPresentations(settingsTabs)
    }

    private var settingsTabs: some View {
        NavigationStack {
            TabView(selection: $settingsTab) {
                Group {
                    if visitedSettingsTabs.contains(0)
                        || settingsTab == 0 {
                        displaySettingsForm
                    } else {
                        Color.clear
                    }
                }
                .tabItem { Label("表示", systemImage: "rectangle.grid.1x2") }
                .tag(0)

                Group {
                    if visitedSettingsTabs.contains(1)
                        || settingsTab == 1 {
                        behaviorSettingsForm
                    } else {
                        Color.clear
                    }
                }
                .tabItem { Label("動作", systemImage: "slider.horizontal.3") }
                .tag(1)

                Group {
                    if visitedSettingsTabs.contains(2)
                        || settingsTab == 2 {
                        tagSettingsForm
                    } else {
                        Color.clear
                    }
                }
                .tabItem { Label("タグ", systemImage: "tag") }
                .tag(2)

                Group {
                    if visitedSettingsTabs.contains(3)
                        || settingsTab == 3 {
                        siteSettingsForm
                    } else {
                        Color.clear
                    }
                }
                .tabItem { Label("サイト", systemImage: "globe") }
                .tag(3)

                Group {
                    if visitedSettingsTabs.contains(4)
                        || settingsTab == 4 {
                        dataSettingsForm
                    } else {
                        Color.clear
                    }
                }
                .tabItem { Label("データ", systemImage: "externaldrive") }
                .tag(4)
            }
            .navigationTitle(settingsTabTitle)
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: settingsTab) { _, newTab in
                visitedSettingsTabs.insert(newTab)
                // Opening the data tab (again) starts with
                // the diagnostic section closed.
                diagnosticSectionExpanded = false
            }
            .onAppear {
                visitedSettingsTabs.insert(settingsTab)
                // A child screen pushed over the tabs (or a
                // sheet over settings) also makes this view
                // reappear. Keep the open heading and the
                // visited tabs then, so returning restores
                // the list as it was, scroll included. A
                // pending entrance (widget / health) still
                // wins whenever it is set.
                if pendingHealthSettingsExpansion
                    || pendingBehaviorSettingsExpansion != nil {
                    expandedBehaviorSection =
                        pendingHealthSettingsExpansion
                        ? "health" : pendingBehaviorSettingsExpansion
                } else if !settingsSessionActive {
                    expandedBehaviorSection = nil
                }
                pendingHealthSettingsExpansion = false
                pendingBehaviorSettingsExpansion = nil
                settingsSessionActive = true
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { showingSettings = false } } }
        }
    }

    private func settingsPresentations<V: View>(_ content: V) -> some View {
        content
        // Completion messages (cache clearing etc.) are presented from
        // inside settings so the sheet is not dismissed by an alert
        // attached to the underlying view.
        .alert("毎日ちょっとずつ", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button("OK", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
        .alert("アプリ更新", isPresented: $showingAppUpdate) {
            Button("閉じる", role: .cancel) {}
        } message: {
            Text(appUpdateMessage ?? "")
        }
        .sheet(isPresented: presentedBinding($showingReminders, fromSettings: true)) { remindersSheetView }
        .sheet(isPresented: presentedBinding($showingDayPeriods, fromSettings: true)) { dayPeriodSheetView }
        .sheet(isPresented: presentedBinding($showingAppLockSettings, fromSettings: true)) { appLockSettingsSheetView }
        .sheet(isPresented: presentedBinding($showingPomodoro, fromSettings: true)) { PomodoroView().preferredColorScheme(appearanceColorScheme) }
        .sheet(isPresented: $showingTimeouts) { TimeoutSettingsView().preferredColorScheme(appearanceColorScheme) }
        .sheet(isPresented: presentedBinding($showingCharacter, fromSettings: true)) { characterSheet.preferredColorScheme(appearanceColorScheme) }
        .sheet(isPresented: presentedBinding($showingChangelog, fromSettings: true)) { ChangelogView().preferredColorScheme(appearanceColorScheme) }
        .sheet(isPresented: presentedBinding($showingArchive, fromSettings: true)) { archiveSheetView }
        .sheet(isPresented: presentedBinding($showingBulkTags, fromSettings: true)) { bulkTagsSheetView }
        .sheet(isPresented: Binding(
            get: { editingCategory != nil && showingSettings },
            set: { if !$0 { editingCategory = nil } })) {
            if let category = editingCategory {
                tagEditSheetView(category)
            }
        }
        .sheet(item: presentedItemBinding($pendingBackup, fromSettings: true)) { backup in importBackupSheetView(backup) }
        .sheet(item: presentedItemBinding($pendingTaskImport, fromSettings: true)) { preview in taskImportSheetView(preview) }
        .sheet(item: Binding<NovelDomainSheetItem?>(
            get: { novelEditingDomain.map {
                NovelDomainSheetItem(domain: $0) } },
            set: { novelEditingDomain = $0?.domain }
        )) { item in
            NovelDomainSettingsView(
                domain: item.domain,
                registeredSites: store.items.filter {
                    $0.url?.host?.lowercased()
                        == item.domain.lowercased()
                })
        }
        .fileImporter(isPresented: presentedBinding($showingImporter, fromSettings: true), allowedContentTypes: [.json, .zip]) { result in
            importFile(result)
        }
        .alert("タグを追加", isPresented: presentedBinding($showingAddCategory, fromSettings: true)) {
            TextField("タグ名", text: $newCategory)
            Picker("種類", selection: $newCategoryKind) {
                Text("通常タグ").tag(TagKind.normal)
                Text("タスクタグ").tag(TagKind.task)
            }
            Button("キャンセル", role: .cancel) { newCategory = "" }
            Button("追加") { addCategoryFromAlert() }
        }
        .alert("アクセスしますか？", isPresented: presentedBinding($showingCheckAllAccessPrompt, fromSettings: true)) {
            Button("やめる", role: .cancel) {}
            Button("Wi-Fi対象を除いて更新") { performCheckAll(includeWiFiOnly: false) }
            Button("すべてアクセスする") { performCheckAll(includeWiFiOnly: true) }
        } message: {
            Text("Wi-Fi時のみ確認するサイトがあります。モバイル通信でどうしますか？")
        }
        .overlay(alignment: .bottom) { undoBar() }
    }

    private var characterSheet: some View {
        NavigationStack {
            Form {
                Section("プレビュー") {
                    ZStack(alignment: .bottomLeading) {
                        if showsCharacterBackground {
                            RoomBackground(themeColor: themeColor, room: headerRoomProgress)
                            SeasonalDecorationView(theme: rewardPoints.resolvedTheme,
                                                   specialBackgroundID: rewardPoints.specialBackgroundID,
                                                   showsGradient: false)
                        } else {
                            RoundedRectangle(cornerRadius: 20)
                                .fill(Color.secondary.opacity(0.12))
                        }
                        if !showsCharacterBackground {
                            HStack(spacing: 8) {
                                Image(systemName: "eye.slash")
                                Text("背景とキャラクターは表示されません")
                                    .font(.subheadline.weight(.semibold))
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(isDarkAppearance ? Color(red: 0.96, green: 0.90, blue: 0.80) : Color(red: 0.30, green: 0.20, blue: 0.12))
                            .padding(10)
                            .background((isDarkAppearance ? Color.black.opacity(0.62) : Color.white.opacity(0.88)), in: RoundedRectangle(cornerRadius: 12))
                            .padding(12)
                        } else {
                            HStack(alignment: .bottom, spacing: 12) {
                                CharacterPortrait(themeColor: themeColor, happy: true, accessory: bearAccessory, scarfColor: bearScarfColor, sleeping: false, character: characterRaw, size: characterDisplayModeRaw == "small" ? 72 : 118)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(characterName).font(.headline).foregroundStyle(isDarkAppearance ? Color(red: 0.96, green: 0.90, blue: 0.80) : Color(red: 0.30, green: 0.20, blue: 0.12))
                                    Text(bearDailyPhrase).font(.caption).foregroundStyle(isDarkAppearance ? Color(red: 0.88, green: 0.80, blue: 0.68) : Color(red: 0.38, green: 0.28, blue: 0.18))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(8)
                                .background((isDarkAppearance ? Color.black.opacity(0.62) : Color.white.opacity(0.88)), in: RoundedRectangle(cornerRadius: 12))
                                Spacer(minLength: 0)
                            }
                            .padding(12)
                        }
                    }
                    .frame(height: !showsCharacterBackground ? 72 : (characterDisplayModeRaw == "small" ? 112 : 168))
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    Picker("背景での表示", selection: characterDisplayBinding) {
                        ForEach(AppSettings.choices(.characterDisplayMode),
                                id: \.value) { choice in
                            Text(choice.label).tag(choice.value)
                        }
                    }
                    .pickerStyle(.segmented)
                    Picker("部屋の背景", selection: roomBackgroundBinding) {
                        ForEach(AppSettings.choices(.roomBackgroundMode),
                                id: \.value) { choice in
                            Text(choice.label).tag(choice.value)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                if !unseenUnlockIDs.isEmpty {
                    Section {
                        UnlockNoticeView(unseenIDs: unseenUnlockIDs) { confirmUnlockNotice() }
                    }
                }
                Section {
                    DisclosureGroup {
                        CustomBackgroundSettingsView(
                        enabled: $customBackgroundEnabled,
                        mode: $customBackgroundModeRaw,
                        scale: $customBackgroundScale,
                        offsetX: $customBackgroundOffsetX,
                        offsetY: $customBackgroundOffsetY,
                            version: $customBackgroundVersion
                        )
                    } label: {
                        HStack {
                            Text("背景画像")
                            Spacer()
                            Text(customBackgroundEnabled ? "表示する" : "表示しない").foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    DisclosureGroup {
                    HStack(spacing: 8) {
                        TextField("名前", text: $bearNameText)
                        Button("名前を保存") {
                            let name = bearNameText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !name.isEmpty { setCharacterName(name) }
                        }
                    }
                    SettingsExplanationView("キャラクター解放：解放前も姿が見えます。解放はどれも\(PointPrices.character)ポイント／スタンプ\(StampPrices.character)個で、系統ごとに1体は最初から選べます（今\(rewardPoints.balance)ポイント）。")
                    ForEach(CharacterCatalog.groups) { group in
                        Text(group.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 10) {
                            ForEach(group.entries) { option in
                                characterCell(option)
                            }
                        }
                    }
                    } label: {
                        HStack {
                            Text("キャラクター")
                            Spacer()
                            Text(Self.characterOptions.first { $0.id == characterRaw }?.name ?? characterName).foregroundStyle(.secondary)
                        }
                    }
                    DisclosureGroup {
                        ForEach(Self.accessoryOptions, id: \.id) { option in
                            unlockRow(id: "accessory:\(option.id)", title: shortOptionTitle(option.title), isFree: option.isFree, isSelected: bearAccessory == option.id, previewSymbol: accessorySymbol(option.id)) {
                                bearAccessory = option.id
                            }
                        }
                    } label: {
                        HStack {
                            Text("小物")
                            Spacer()
                            Text(shortOptionTitle(Self.accessoryOptions.first { $0.id == bearAccessory }?.title ?? "")).foregroundStyle(.secondary)
                        }
                    }
                    DisclosureGroup {
                        ForEach(Self.scarfColorOptions, id: \.id) { option in
                            unlockRow(id: "scarf:\(option.id)", title: shortOptionTitle(option.title), isFree: option.isFree, isSelected: bearScarfColorRaw == option.id, previewColor: scarfColor(for: option.id)) {
                                bearScarfColorRaw = option.id
                            }
                        }
                    } label: {
                        HStack {
                            Text("マフラー色")
                            Spacer()
                            Text(shortOptionTitle(Self.scarfColorOptions.first { $0.id == bearScarfColorRaw }?.title ?? "")).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("キャラクター")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { showingCharacter = false } } }
        }
    }

    /// One character in the grouped grid. Locked characters are
    /// shown in full colour so the choice is visible before
    /// unlocking; only selecting (or buying) is gated.
    private func characterCell(_ option: CharacterCatalog.Entry) -> some View {
        let unlocked = option.isFree
            || headerRoomProgress >= StampPrices.character
            || rewardPoints.isPointUnlocked("character:\(option.id)")
            || characterRaw == option.id
        return Button {
            if unlocked {
                characterRaw = option.id
                bearNameText = characterName
            } else if rewardPoints.buy(id: "character:\(option.id)", price: PointPrices.character) {
                characterRaw = option.id
                bearNameText = characterName
            }
            publishWidgetSnapshot()
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    CharacterPortrait(themeColor: themeColor, happy: true, accessory: "none", character: option.id, size: 54)
                    if characterRaw == option.id {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(themeColor)
                    } else if !unlocked {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(option.name).font(.caption).foregroundStyle(.primary).lineLimit(1)
                Text(characterRaw == option.id ? "選択中"
                     : unlocked ? (option.isFree ? "最初から選べます" : "解放済み")
                     : "\(PointPrices.character)ポイント")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(Color.secondary.opacity(characterRaw == option.id ? 0.16 : 0.06),
                        in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(!unlocked && rewardPoints.balance < PointPrices.character)
        .accessibilityLabel(unlocked ? option.name
                            : "\(option.name)、未解放、\(PointPrices.character)ポイント／スタンプ\(StampPrices.character)個で解放")
    }

    private func accessorySymbol(_ id: String) -> String {
        switch id {
        case "flower": return "camera.macro"
        case "hat": return "graduationcap.fill"
        case "ribbon": return "bowtie"
        case "scarf": return "wind"
        case "starPin": return "star.fill"
        case "glasses": return "eyeglasses"
        case "bag": return "handbag.fill"
        case "flowerCrown": return "crown.fill"
        case "none": return "slash.circle"
        default: return "leaf.fill"
        }
    }

    private func scarfColor(for id: String) -> Color {
        switch id {
        case "red": return .red
        case "pink": return .pink
        case "blue": return .blue
        case "yellow": return .yellow
        case "lavender": return Color(red: 0.72, green: 0.62, blue: 0.95)
        case "mint": return Color(red: 0.45, green: 0.85, blue: 0.70)
        case "strawberry": return Color(red: 0.98, green: 0.62, blue: 0.72)
        default: return themeColor
        }
    }

    /// Cosmetic options unlock at the shared price for their kind.
    /// The currently selected option always stays usable.
    private func unlockRow(id: String, title: String, isFree: Bool, isSelected: Bool,
                           previewSymbol: String? = nil, previewColor: Color? = nil,
                           action: @escaping () -> Void) -> some View {
        UnlockRowView(title: title, requiredStamps: StampPrices.smallItem, currentStamps: headerRoomProgress,
                      isSelected: isSelected, themeColor: themeColor,
                      pointPrice: PointPrices.smallItem, pointBalance: rewardPoints.balance,
                      isPointUnlocked: isFree || rewardPoints.isPointUnlocked(id),
                      previewSymbol: previewSymbol, previewColor: previewColor,
                      action: action,
                      onBuy: {
                          if rewardPoints.buy(id: id, price: PointPrices.smallItem) {
                              action()
                              publishWidgetSnapshot()
                          }
                      })
    }

    // Unlock prices live in PointPrices / StampPrices, shared by
    // every item in a kind; these lists only say which options
    // are free from the start.
    static let accessoryOptions: [(id: String, title: String, isFree: Bool)] = [
        ("season", "小物：季節に合わせる", true),
        ("flower", "小物：花", false),
        ("hat", "小物：帽子", false),
        ("ribbon", "小物：リボン", false),
        ("scarf", "小物：マフラー", false),
        ("starPin", "小物：ほしピン", false),
        ("glasses", "小物：まるメガネ", false),
        ("bag", "小物：ミニバッグ", false),
        ("flowerCrown", "小物：花かんむり", false),
        ("none", "小物：なし", true)
    ]
    static let scarfColorOptions: [(id: String, title: String, isFree: Bool)] = [
        ("theme", "マフラー色：テーマカラー", true),
        ("red", "マフラー色：赤", true),
        ("pink", "マフラー色：ピンク", false),
        ("blue", "マフラー色：青", false),
        ("yellow", "マフラー色：黄色", false),
        ("lavender", "マフラー色：ラベンダー", false),
        ("mint", "マフラー色：ミント", false),
        ("strawberry", "マフラー色：いちごミルク", false)
    ]
    static let themeColorOptions: [(id: String, title: String, isFree: Bool)] = [
        ("teal", "テーマカラー：ティール", true),
        ("pink", "テーマカラー：ピンク", false),
        ("orange", "テーマカラー：オレンジ", false),
        ("blue", "テーマカラー：ブルー", false),
        ("green", "テーマカラー：グリーン", false),
        ("purple", "テーマカラー：パープル", false),
        ("pastelPink", "テーマカラー：パステルピンク", false),
        ("mint", "テーマカラー：ミント", false),
        ("lavender", "テーマカラー：ラベンダー", false),
        ("pastelYellow", "テーマカラー：パステルイエロー", false),
        ("strawberry", "テーマカラー：いちご", false),
        ("skySoda", "テーマカラー：そらソーダ", false),
        ("cocoa", "テーマカラー：ココア", false),
        ("grapeSoda", "テーマカラー：ぶどうソーダ", false)
    ]
    static let iconOptions: [(iconName: String?, title: String, isFree: Bool)] = [
        (nil, "ちゃくま", true),
        ("CalendarBookmarkIcon", "カレンダー、しおり、チェック", true),
        ("WideBookmarkCheckIcon", "横幅いっぱいのしおりとチェック", true),
        ("PawIcon", "足跡だけ", false),
        ("ProgressCheckIcon", "進み具合の輪とチェック", false),
        ("ProgressCheckWhiteNavyIcon", "進み具合の輪とチェック（白・紺）", false),
        ("ProgressCheckWhiteBlueGrayIcon", "進み具合の輪とチェック（白・青みグレー）", false),
        ("ProgressCheckWhiteTealIcon", "進み具合の輪とチェック（白・深緑）", false),
        ("BookStarIcon", "本と星", false),
        ("CheckIcon", "チェックマーク", false),
        ("WhiteBear", "しろくま", false),
        ("FlatCalendarBookmarkIcon", "平らなカレンダー、しおり、チェック", false),
        ("MaiIcon", "「毎」の文字", false),
        ("HeartPawIcon", "ハート肉球", false),
        ("GreenCalendarBookmarkIcon", "深緑のカレンダーとオレンジのしおり", false),
        ("RibbonStarIcon", "リボン星", false),
        ("PuddingIcon", "プリン", false)
    ]
    static let fontOptions: [(id: String, title: String, isFree: Bool)] = [
        ("standard", "フォント：標準", true),
        ("rounded", "フォント：丸ゴシック風", false),
        ("serif", "フォント：明朝風", false),
        ("soft", "フォント：やさしい丸文字", false)
    ]

    static var characterOptions: [CharacterCatalog.Entry] { CharacterCatalog.all }

    private var bearDailyPhrase: String {
        let phrases = ["今日もちょっとずつ。", "一歩で十分だよ。", "焦らなくて大丈夫。", "始めたら半分進んだ気分。", "休む日も大事だよ。", "昨日の自分より少しだけ。", "できるところからいこう。"]
        let day = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1
        let hour = Calendar.current.component(.hour, from: Date())
        let greeting = (5...10).contains(hour) ? "おはよう。" : ((11...16).contains(hour) ? "こんにちは。" : "こんばんは。")
        return greeting + phrases[(day - 1) % phrases.count]
    }

    private var headerRoomProgress: Int {
        let stamps = dayRecords.values.filter { $0.isAllFinished }.count
        let bonus = dayRecords.values.reduce(0) { $0 + ($1.bonusCount ?? 0) }
        return stamps + bonus
    }


    private var customBackgroundImage: UIImage? {
        _ = customBackgroundVersion
        return CustomBackgroundStore.loadImage()
    }

    private func decodeUnlockIDs(_ raw: String) -> [String] {
        StoredJSON.loadStringEncoded([String].self, raw: raw) ?? []
    }

    private func encodeUnlockIDs(_ ids: [String]) -> String {
        StoredJSON.stringEncoded(ids) ?? "[]"
    }

    private var unseenUnlockIDs: [String] {
        decodeUnlockIDs(unseenUnlockIDsRaw)
    }

    /// Pre-6.93 stamp thresholds, kept only so items that were
    /// already open under them are recorded as unlocked when the
    /// prices were unified. New unlocks use StampPrices.
    private static let legacyStampThresholds: [(id: String, stamps: Int)] = [
        ("character:cat", 3), ("character:rabbit", 7), ("character:penguin", 14),
        ("character:bird", 21), ("character:panda", 28), ("character:hamster", 35),
        ("character:sheep", 42), ("character:frog", 49),
        ("accessory:flower", 3), ("accessory:hat", 7), ("accessory:ribbon", 10),
        ("accessory:scarf", 14), ("accessory:starPin", 17), ("accessory:glasses", 24),
        ("accessory:bag", 31), ("accessory:flowerCrown", 38),
        ("scarf:pink", 3), ("scarf:blue", 7), ("scarf:yellow", 14),
        ("scarf:lavender", 21), ("scarf:mint", 28), ("scarf:strawberry", 35),
        ("themeColor:pink", 3), ("themeColor:orange", 5), ("themeColor:blue", 7),
        ("themeColor:green", 10), ("themeColor:purple", 14), ("themeColor:pastelPink", 14),
        ("themeColor:mint", 17), ("themeColor:lavender", 21), ("themeColor:pastelYellow", 21),
        ("themeColor:strawberry", 24), ("themeColor:skySoda", 28), ("themeColor:cocoa", 35),
        ("themeColor:grapeSoda", 42),
        ("font:rounded", 7), ("font:serif", 14), ("font:soft", 24),
        ("icon:PawIcon", 3), ("icon:ProgressCheckIcon", 5),
        ("icon:ProgressCheckWhiteNavyIcon", 5), ("icon:ProgressCheckWhiteBlueGrayIcon", 5),
        ("icon:ProgressCheckWhiteTealIcon", 5), ("icon:BookStarIcon", 7),
        ("icon:CheckIcon", 10), ("icon:WhiteBear", 10),
        ("icon:FlatCalendarBookmarkIcon", 12), ("icon:MaiIcon", 14),
        ("icon:HeartPawIcon", 17), ("icon:GreenCalendarBookmarkIcon", 21),
        ("icon:RibbonStarIcon", 24), ("icon:PuddingIcon", 35)
    ]

    private func migrateLegacyStampUnlocks() {
        guard rewardPoints.unlockPriceVersion < 1 else { return }
        var ids = Self.legacyStampThresholds
            .filter { headerRoomProgress >= $0.stamps }
            .map(\.id)
        // Whatever is currently selected stays selectable.
        ids.append("character:\(characterRaw)")
        ids.append("accessory:\(bearAccessory)")
        ids.append("scarf:\(bearScarfColorRaw)")
        ids.append("themeColor:\(themeColorRaw)")
        ids.append("font:\(fontStyleRaw)")
        if let iconName = UIApplication.shared.alternateIconName {
            ids.append("icon:\(iconName)")
        }
        rewardPoints.recordLegacyStampUnlocks(ids)
    }

    private func refreshUnlockNotice() {
        migrateLegacyStampUnlocks()
        let unlocked = UnlockCatalog.items.filter { headerRoomProgress >= $0.requiredStamps }
        if seenUnlockIDsRaw.isEmpty {
            // Existing rewards are treated as already seen on first launch after
            // this update; rewards newly added in this version still get a dot
            // when the user has already passed their threshold.
            let seen = unlocked.filter { !$0.isNewInThisVersion }.map(\.id)
            let unseen = unlocked.filter { $0.isNewInThisVersion }.map(\.id)
            seenUnlockIDsRaw = encodeUnlockIDs(seen)
            unseenUnlockIDsRaw = encodeUnlockIDs(unseen)
            return
        }
        var seen = decodeUnlockIDs(seenUnlockIDsRaw)
        var unseen = decodeUnlockIDs(unseenUnlockIDsRaw)
        for item in unlocked where !seen.contains(item.id) && !unseen.contains(item.id) {
            unseen.append(item.id)
        }
        // Keep the stored lists tidy if thresholds/catalog ever change.
        seen = seen.filter { id in UnlockCatalog.items.contains { $0.id == id } }
        unseen = unseen.filter { id in unlocked.contains { $0.id == id } }
        let encodedSeen = encodeUnlockIDs(seen)
        let encodedUnseen = encodeUnlockIDs(unseen)
        if encodedSeen != seenUnlockIDsRaw { seenUnlockIDsRaw = encodedSeen }
        if encodedUnseen != unseenUnlockIDsRaw { unseenUnlockIDsRaw = encodedUnseen }
    }

    private func confirmUnlockNotice() {
        var seen = decodeUnlockIDs(seenUnlockIDsRaw)
        for id in unseenUnlockIDs where !seen.contains(id) { seen.append(id) }
        seenUnlockIDsRaw = encodeUnlockIDs(seen)
        unseenUnlockIDsRaw = encodeUnlockIDs([])
    }

    private func handleDoneReward(newItems: [LinkItem]) {
        let doneIDs = Set(newItems.filter(\.isDoneToday).map(\.id))
        defer { previousDoneIDs = doneIDs }
        guard let previousDoneIDs, !doneIDs.subtracting(previousDoneIDs).isEmpty else { return }
        showDonePraiseBubble()
    }

    private func handleTaskDoneReward(newOccurrences: [TaskOccurrence]) {
        let completedIDs = Set(newOccurrences.filter { $0.status == .completed }.map(\.id))
        defer { previousCompletedTaskIDs = completedIDs }
        guard let previousCompletedTaskIDs else { return }
        let newlyCompleted = newOccurrences.filter {
            $0.status == .completed && !previousCompletedTaskIDs.contains($0.id)
        }
        // Pausing also completes the current occurrence and creates a
        // remaining task; that is not a "done", so it gets no praise.
        let doneCount = newlyCompleted.filter { occurrence in
            !taskStore.definitionsIncludingDeleted
                .contains { definition in
                    definition.originDefinitionID
                        == occurrence.definitionID
                        && definition.createdAt
                            >= (occurrence.completedAt
                                ?? .distantPast)
                                .addingTimeInterval(-2)
                }
        }.count
        guard doneCount > 0 else { return }
        showDonePraiseBubble()
    }

    /// Small praise bubble shown for a few seconds when a site or
    /// task is marked done. Never repeats the previous phrase, and
    /// stays hidden when the setting is off or the character is
    /// hidden.
    private func showDonePraiseBubble() {
        guard showDonePraise, showsCharacterBackground else { return }
        let phrases = ["やったね！", "できたね！", "いい調子だよ。", "一歩進んだね。",
                       "すごい、済んだね！", "今日もちょっとずつ。", "えらい！",
                       "その調子、その調子。", "ひとつ終わったね。", "よくできました！"]
        let symbols = ["heart.fill", "star.fill", "camera.macro", "leaf.fill", "moon.fill", "sun.max.fill", "sparkles", "pawprint.fill"]
        let phrase = phrases.filter { $0 != lastPraisePhrase }.randomElement() ?? "やったね！"
        lastPraisePhrase = phrase
        withAnimation(.spring(response: 0.35, dampingFraction: 0.65)) {
            rewardPhrase = phrase
        }
        rewardDecorationSymbol = symbols.randomElement() ?? "heart.fill"
        bearBounce = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { bearBounce = false }
        let token = UUID()
        rewardToken = token
        Task {
            try? await Task.sleep(for: .seconds(2.6))
            if rewardToken == token {
                withAnimation(.easeOut(duration: 0.25)) { rewardPhrase = nil }
            }
        }
    }

    private func characterTapPhrase() -> String {
        let hour = Calendar.current.component(.hour, from: Date())
        let timePhrases: [String]
        switch hour {
        case 5...10: timePhrases = ["おはよう。今日もちょっとずつ。", "朝のひとつ、やってみる？", "いい朝だね。"]
        case 11...16: timePhrases = ["こんにちは。休憩も大事だよ。", "午後もゆるっといこう。", "ひとつ終わると気持ちいいね。"]
        default: timePhrases = ["こんばんは。今日もおつかれさま。", "夜は無理しないでね。", "そろそろごろごろしたいね。"]
        }
        let randomPhrases = ["応援してるよ。", "できるところからで大丈夫。", "スタンプ、集まってきたね。", "今日の分、見つけた？", "ちょっとずつが一番だよ。"]
        return (timePhrases + randomPhrases + [bearDailyPhrase]).randomElement() ?? bearDailyPhrase
    }

    private func showCharacterSpeech() {
        characterSpeech = characterTapPhrase()
        bearBounce = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { bearBounce = false }
        let token = UUID()
        characterSpeechToken = token
        Task {
            try? await Task.sleep(for: .seconds(3))
            if characterSpeechToken == token {
                withAnimation(.easeOut(duration: 0.25)) { characterSpeech = nil }
            }
        }
    }

    private var cardFrameReporter: some View {
        GeometryReader { proxy in
            Color.clear.preference(key: CardFramesPreferenceKey.self, value: [proxy.frame(in: .global)])
        }
    }

    private var characterTapAndSpeechOverlay: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    if let characterSpeech {
                        SpeechBubbleView(text: characterSpeech)
                            .padding(.trailing, 18)
                            .transition(.scale.combined(with: .opacity))
                            .allowsHitTesting(false)
                    }
                    // Cards underneath win: this area only receives
                    // taps where no list/card row is present.
                    CharacterTapArea(cardFrames: cardFrames) { showCharacterSpeech() }
                        .frame(width: 170, height: 190)
                        .accessibilityElement()
                        .accessibilityLabel("キャラクター")
                        .accessibilityHint("タップすると一言を言います")
                        .accessibilityAddTraits(.isButton)
                }
            }
            .padding(.bottom, 58)
        }
        .ignoresSafeArea(edges: .bottom)
        .animation(.spring(response: 0.35, dampingFraction: 0.65), value: characterSpeech)
    }

    @ViewBuilder
    private func sequenceScopeMenu(shuffled: Bool) -> some View {
        Button { startSequence(shuffled: shuffled, scope: .sites) } label: {
            Label("サイトだけ", systemImage: "globe")
        }
        Button { startSequence(shuffled: shuffled, scope: .tasks) } label: {
            Label("タスクだけ", systemImage: "checklist")
        }
        Button { startSequence(shuffled: shuffled, scope: .both) } label: {
            Label("サイトとタスク両方", systemImage: "square.grid.2x2")
        }
    }

    private func sequenceButtons(
        _ snapshot: ListRenderSnapshot
    ) -> some View {
        HStack(spacing: 6) {
            Button { startSequence(shuffled: false) } label: {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: "play.fill").font(.system(size: 13, weight: .bold))
                    Image(systemName: "pawprint.fill").font(.system(size: 7)).offset(x: 3, y: 3)
                }
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Color.pink.opacity(0.85), in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(isDarkAppearance ? 0.35 : 0.9), lineWidth: 2))
            }
            .buttonStyle(.plain)
            .contextMenu { sequenceScopeMenu(shuffled: false) }
            .disabled(snapshot.sequenceSiteCount == 0 && snapshot.sequenceTaskCount == 0)
            .opacity(snapshot.sequenceSiteCount == 0 && snapshot.sequenceTaskCount == 0 ? 0.4 : 1)
            .accessibilityLabel("順番にやる")
            .accessibilityHint("長押しでサイトだけ、タスクだけ、両方を選べます")
            Button { startSequence(shuffled: true) } label: {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: "shuffle").font(.system(size: 13, weight: .bold))
                    Image(systemName: "pawprint.fill").font(.system(size: 7)).offset(x: 3, y: 3)
                }
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(themeColor.opacity(0.9), in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(isDarkAppearance ? 0.35 : 0.9), lineWidth: 2))
            }
            .buttonStyle(.plain)
            .contextMenu { sequenceScopeMenu(shuffled: true) }
            .disabled(snapshot.sequenceSiteCount == 0 && snapshot.sequenceTaskCount == 0)
            .opacity(snapshot.sequenceSiteCount == 0 && snapshot.sequenceTaskCount == 0 ? 0.4 : 1)
            .accessibilityLabel("シャッフルで順番にやる")
            .accessibilityHint("長押しでサイトだけ、タスクだけ、両方を選べます")
        }
    }

    /// Large character in the room background (not in the top header).
    private func backgroundCharacter(
        _ snapshot: ListRenderSnapshot
    ) -> some View {
        let allDone = snapshot.badgeAllDone
        let sleeping = snapshot.characterSleeping
        // Pin the placement to the bottom-trailing corner with an
        // explicit full-size frame. A Spacer-based stack inside the
        // background ZStack takes its size from its siblings, so a
        // sibling layout change (refresh, theme, decorations) could
        // shrink the stack and drag the character across the screen,
        // with the sway/bounce animations amplifying the move.
        return CharacterPortrait(themeColor: themeColor, happy: allDone, accessory: bearAccessory, scarfColor: bearScarfColor, sleeping: sleeping, character: characterRaw, size: characterDisplayModeRaw == "small" ? 180 : 280)
            .offset(y: bearBounce ? -10 : 0)
            .animation(.spring(response: 0.28, dampingFraction: 0.45), value: bearBounce)
            .opacity(roomBackgroundModeRaw == "light" ? 0.92 : 1)
            .padding(.trailing, 28)
            .padding(.bottom, 64)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .transaction(value: sleeping) { transaction in
                transaction.animation = nil
            }
            .transaction(value: characterDisplayModeRaw) { transaction in
                transaction.animation = nil
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func bearProgressBar(
        _ snapshot: ListRenderSnapshot
    ) -> some View {
        let targetCount = snapshot.targetCount
        let done = snapshot.doneCount
        let bonusDone = snapshot.bonusDoneCount
        let progress = targetCount == 0 ? 0 : Double(done) / Double(targetCount)
        let allDone = targetCount > 0 && done == targetCount
        let ink = isDarkAppearance ? Color(red: 0.96, green: 0.90, blue: 0.80) : Color(red: 0.30, green: 0.20, blue: 0.12)
        let bubble = isDarkAppearance ? Color.black.opacity(0.62) : Color.white.opacity(0.97)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 8) {
                if showPhrase {
                    Text(allDone ? (characterDisplayModeRaw == "hidden" ? "今日の分は終わり" : "やったね！") : bearDailyPhrase)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(bubble, in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                        .onTapGesture { showingPhrasePopup = true }
                        .popover(isPresented: $showingPhrasePopup) {
                            Text(allDone ? (characterDisplayModeRaw == "hidden" ? "今日の分は終わり" : "やったね！") : bearDailyPhrase)
                                .font(.body)
                                .padding(16)
                                .frame(maxWidth: 300)
                                .fixedSize(horizontal: false, vertical: true)
                                .presentationCompactAdaptation(.popover)
                                .task {
                                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                                    showingPhrasePopup = false
                                }
                        }
                        .accessibilityHint("タップで全文表示")
                }
                Spacer(minLength: 0)
                if showDoneProgress {
                Text(targetCount == 0 ? "今日の対象なし" : "\(done)/\(targetCount) 済み")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(ink)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(isDarkAppearance ? Color.black.opacity(0.62) : Color.white.opacity(0.96), in: Capsule())
                if bonusDone > 0 {
                    Text("ボーナス\(bonusDone)")
                        .font(.caption2.weight(.bold)).foregroundStyle(Color(red: 0.30, green: 0.20, blue: 0.12))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.yellow.opacity(0.75), in: Capsule())
                }
                }
                sequenceButtons(snapshot)
                if showDoneProgress && allDone {
                    Label("済", systemImage: characterDisplayModeRaw == "hidden" ? "checkmark.circle.fill" : "pawprint.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.red.opacity(0.85))
                        .rotationEffect(.degrees(-8))
                }
            }
            if showProgressBar {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(isDarkAppearance ? Color.white.opacity(0.30) : Color.white.opacity(0.92)).frame(height: 9)
                    Capsule().fill(themeColor).frame(width: max(9, geo.size.width * progress), height: 9)
                    ForEach(0..<4, id: \.self) { i in
                        Image(systemName: characterDisplayModeRaw == "hidden" ? "circle.fill" : characterSymbol)
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(progress >= Double(i + 1) / 4 ? themeColor : (isDarkAppearance ? Color.white.opacity(0.35) : Color.brown.opacity(0.35)))
                            .offset(x: geo.size.width * Double(i + 1) / 4 - 5, y: i.isMultiple(of: 2) ? 10 : -10)
                    }
                }
                .frame(height: 24)
            }
            .frame(height: 24)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 2)
        .onChange(of: done) { old, new in
            if let previousDoneCount, new > previousDoneCount {
                bearBounce = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { bearBounce = false }
            }
            previousDoneCount = new
        }
        .onChange(of: bonusDone) { old, new in
            if new > old {
                bearBounce = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { bearBounce = false }
            }
        }
        .onAppear { previousDoneCount = done }
    }

    private var searchRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("検索", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($searchFocused)
                    .onSubmit { searchFocused = false }
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("検索を消す")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.secondary.opacity(0.20), in: Capsule())
            if searchFocused {
                Button {
                    searchText = ""
                    searchFocused = false
                } label: {
                    Text("キャンセル")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .background(Color.secondary.opacity(0.20), in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
            } else {
            Button { showingPastTasks = true } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .frame(width: 34, height: 34)
                    .background(Color.secondary.opacity(0.20), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("過去のタスク一覧")
            Button { showingFutureTasks = true } label: {
                Image(systemName: "calendar.badge.clock")
                    .frame(width: 34, height: 34)
                    .background(Color.secondary.opacity(0.20), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("未来のタスク一覧")
            Button { showingRepeatingTasks = true } label: {
                Image(systemName: "repeat")
                    .frame(width: 34, height: 34)
                    .background(Color.secondary.opacity(0.20), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("繰り返しタスク一覧")
            Menu {
                Picker("並び替え", selection: $sortModeRaw) {
                    ForEach(AppSettings.choices(.sortMode),
                            id: \.value) { choice in
                        Text(choice.label).tag(choice.value)
                    }
                }
                .tint(.primary)
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .frame(width: 34, height: 34)
                    .background(Color.secondary.opacity(0.20), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("並び替え")
            Menu {
                Button { showingAdd = true } label: { Label("サイトを追加", systemImage: "link") }
                Button { showingAddTask = true } label: { Label("タスクを追加", systemImage: "checklist") }
                Button {
                    pastedLinkText = ""
                    pastedLinkMessage = nil
                    showingPasteLink = true
                } label: { Label("リンクを貼って追加", systemImage: "doc.on.clipboard") }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(themeColor.opacity(0.28), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("追加")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 4)
        .animation(.easeInOut(duration: 0.25), value: searchFocused)
    }

    private func moveTagSelection(by offset: Int) {
        let order = tagBarOrder
        guard !order.isEmpty else { return }
        let current: String
        if showUntaggedOnly {
            current = "なし"
        } else if selectedTags.isEmpty {
            current = "すべて"
        } else {
            current = order.first { selectedTags.contains($0) } ?? "すべて"
        }
        let currentIndex = order.firstIndex(of: current) ?? 0
        let nextIndex = (currentIndex + offset + order.count) % order.count
        let next = order[nextIndex]
        if next == "すべて" {
            selectedTags = []
            showUntaggedOnly = false
        } else if next == "なし" {
            selectedTags = []
            showUntaggedOnly = true
        } else {
            selectedTags = [next]
            showUntaggedOnly = false
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private var tagSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 30)
            .onEnded { value in
                guard abs(value.translation.width) > 45,
                      abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                moveTagSelection(by: value.translation.width < 0 ? 1 : -1)
            }
    }

    private func currentTagForScroll(
        order: [String]
    ) -> String {
        if showUntaggedOnly { return "なし" }
        if selectedTags.isEmpty { return "すべて" }
        return order.first { selectedTags.contains($0) } ?? "すべて"
    }

    private func categoryBar(
        _ snapshot: ListRenderSnapshot
    ) -> some View {
        HStack(spacing: 8) {
        ScrollViewReader { proxy in
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(snapshot.tagBarOrder, id: \.self) { category in
                    let count = snapshot.tagCounts[category] ?? 0
                    let isSelected = category == "なし"
                        ? showUntaggedOnly
                        : (!showUntaggedOnly && (category == "すべて" ? selectedTags.isEmpty : selectedTags.contains(category)))
                    Text((isSelected ? "✓ " : "") + (initialCategory == category ? "★ " : "") + category + " " + String(count))
                        .fontWeight(isSelected ? .semibold : .regular)
                        .foregroundStyle(isSelected ? Color.white : themePalette.text)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(isSelected ? tagTint(category, selected: true)
                                               : themePalette.card.opacity(0.94),
                                    in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .stroke(tagTint(category, selected: true).opacity(isSelected ? 0 : 0.55),
                                    lineWidth: 1))
                        .contentShape(Rectangle())
                        .gesture(
                            LongPressGesture(minimumDuration: 0.45)
                                .exclusively(before: TapGesture())
                                .onEnded { value in
                                    switch value {
                                    case .first:
                                        if category == "すべて" {
                                            selectedTags = []
                                            showUntaggedOnly = false
                                        } else if category == "なし" {
                                            selectedTags = []
                                            showUntaggedOnly = true
                                        } else {
                                            showUntaggedOnly = false
                                            selectedTags.insert(category)
                                        }
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    case .second:
                                        if category == "すべて" {
                                            selectedTags = []
                                            showUntaggedOnly = false
                                        } else if category == "なし" {
                                            selectedTags = []
                                            showUntaggedOnly.toggle()
                                        } else if !showUntaggedOnly && selectedTags == [category] {
                                            selectedTags = []
                                        } else {
                                            showUntaggedOnly = false
                                            selectedTags = [category]
                                        }
                                    }
                                }
                        )
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel(category == "なし" ? "タグなしのサイトだけ表示" : category)
                        .accessibilityHint(category == "すべて" ? "タップですべて表示" : (category == "なし" ? "タップでタグなしのサイトだけ表示" : "タップでこのタグだけ表示、長押しでAND検索に追加"))
                        .id(category)
                }
            }
            .padding(.leading)
            .padding(.vertical, 4)
        }
        .onChange(of: currentTagForScroll(
            order: snapshot.tagBarOrder)) { _, tag in
            withAnimation(.easeInOut(duration: 0.3)) {
                proxy.scrollTo(tag, anchor: .center)
            }
        }
        }
        Button { showingAddCategory = true } label: {
            Image(systemName: "plus")
                .frame(width: 34, height: 34)
                .foregroundStyle(themePalette.text)
                .background(themePalette.card.opacity(0.94), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("タグを追加")
        }
        .padding(.trailing)
    }

    /// The held episode numbers for a row: one
    /// dictionary lookup in memory. Drawing or
    /// scrolling the list never counts episodes and
    /// never reads saved-page files or the database;
    /// the numbers are written when a page is saved
    /// or deleted, when the reader moves, and when
    /// the base page or novel domains change.
    private func heldNovelNumbers(
        for item: LinkItem
    ) -> NovelEpisodeNumbersRecord? {
        guard novelStore.isNovel(item) else { return nil }
        return novelStore.heldEpisodeNumbers(for: item)
    }

    private func listView(
        _ snapshot: ListRenderSnapshot
    ) -> some View {
        List {
            ForEach(snapshot.entries) { entry in
                Group {
                    switch entry {
                    case .site(let item):
                        Button {
                            open(item)
                        } label: {
                            let heldNumbers = heldNovelNumbers(for: item)
                            LinkRow(item: item, isChecking: browserSession.checkingIDs.contains(item.id), isSimple: displayMode == .simple, timingLabel: snapshot.timingLabels[item.id] ?? timingLabel(for: item), tagColors: store.tagColors, novelDifference: heldNumbers?.difference ?? 0, novelProgressText: heldNumbers?.progressText, overdueIconColor: overdueIconColor(isOverdue: siteIsOverdue(item)), onStart: startAction(for: item), onComplete: completeAction(for: item), prefetchProgressText: prefetchProgressText(for: item), onStopChecking: { stopCheckItem = item }) { requestCheck(item) }
                        }
                        .contextMenu { itemMenu(item) }
                    case .task(let card):
                        Button {
                            openTaskOccurrence(
                                card,
                                navigationItems:
                                    snapshot.taskNavigationItems)
                        } label: {
                            TaskRow(card: card, isSimple: displayMode == .simple, tagColors: store.tagColors, overdueIconColor: overdueIconColor(isOverdue: taskIsOverdue(card)), onStart: { startTask(card) }, onComplete: { undoableTaskComplete(card) }, onPause: { pauseTask(card) })
                        }
                        .contextMenu {
                            taskMenu(
                                card,
                                navigationItems:
                                    snapshot.taskNavigationItems)
                        }
                    }
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    switch entry {
                    case .site(let item): swipeButton(item, rightward: true)
                    case .task(let card): taskSwipeButton(card, rightward: true)
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    switch entry {
                    case .site(let item): swipeButton(item, rightward: false)
                    case .task(let card): taskSwipeButton(card, rightward: false)
                    }
                }
                .background(cardFrameReporter)
                .listRowBackground(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(themePalette.card.opacity(0.96))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                )
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 3, leading: 14, bottom: 3, trailing: 14))
            }
            .onMove { offsets, destination in
                guard searchText.isEmpty else { return }
                // Dragging only makes sense in manual order; in
                // any other order it would silently change the
                // manual order behind the displayed order.
                guard sortModeRaw == "manual" else {
                    message = "手動順のときだけ並び替えできます。"
                    return
                }
                // Pinned items are displayed first, so direct moving is only
                // unambiguous when nothing is pinned.
                guard !store.items.contains(where: \.isPinned) else {
                    message = "固定中のリンクがあるため、長押しメニューの「上へ」「下へ」で並び替えてください。"
                    return
                }
                // Tasks may be mixed into the list: the moved
                // site lands just before/after the nearest
                // displayed site to the drop position, so tag
                // filtering jumps over hidden sites the same way.
                let entries = snapshot.entries
                let movedIDs = offsets.compactMap {
                    entries.indices.contains($0)
                        ? entries[$0].siteID : nil
                }
                guard movedIDs.count == offsets.count,
                      let movedID = movedIDs.first else {
                    message = "タスクは並び替えできません。"
                    return
                }
                var remaining = entries
                for offset in offsets.sorted(by: >)
                where remaining.indices.contains(offset) {
                    remaining.remove(at: offset)
                }
                let insertion = destination
                    - offsets.filter { $0 < destination }.count
                if let nextSiteID = remaining
                    .dropFirst(max(0, insertion))
                    .compactMap(\.siteID).first {
                    store.move(itemID: movedID,
                               adjacentTo: nextSiteID, before: true)
                } else if let previousSiteID = remaining
                    .prefix(max(0, insertion))
                    .compactMap(\.siteID).last {
                    store.move(itemID: movedID,
                               adjacentTo: previousSiteID,
                               before: false)
                }
                // Several sites dragged at once keep their
                // relative order behind the first one.
                var anchorID = movedID
                for id in movedIDs.dropFirst() {
                    store.move(itemID: id, adjacentTo: anchorID,
                               before: false)
                    anchorID = id
                }
            }
            Color.clear
                .frame(height: 420)
                .contentShape(Rectangle())
                .highPriorityGesture(tagSwipeGesture)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets())
                .accessibilityHidden(true)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 0, for: .scrollContent)
        .refreshable { await pullToRefresh() }
    }

    private func cardView(
        _ snapshot: ListRenderSnapshot
    ) -> some View {
        ScrollView {
            VStack(spacing: 0) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(snapshot.entries) { entry in
                    Group {
                        switch entry {
                        case .site(let item):
                            Button {
                                open(item)
                            } label: {
                                let heldNumbers = heldNovelNumbers(for: item)
                                LinkCard(item: item, isChecking: browserSession.checkingIDs.contains(item.id), isSimple: false, timingLabel: snapshot.timingLabels[item.id] ?? timingLabel(for: item), tagColors: store.tagColors, novelDifference: heldNumbers?.difference ?? 0, novelProgressText: heldNumbers?.progressText, overdueIconColor: overdueIconColor(isOverdue: siteIsOverdue(item)), onStart: startAction(for: item), onComplete: completeAction(for: item), prefetchProgressText: prefetchProgressText(for: item), onStopChecking: { stopCheckItem = item }) { requestCheck(item) }
                            }
                            .offset(x: cardDragOffsets[item.id] ?? 0)
                            .simultaneousGesture(
                                DragGesture(minimumDistance: 40)
                                    .onChanged { value in
                                        if abs(value.translation.width) > abs(value.translation.height) {
                                            cardDragOffsets[item.id] = max(-90, min(90, value.translation.width))
                                        }
                                    }
                                    .onEnded { value in
                                        cardDragOffsets[item.id] = nil
                                        guard abs(value.translation.width) > 70,
                                              abs(value.translation.width) > abs(value.translation.height) else { return }
                                        performSwipe(item, rightward: value.translation.width > 0)
                                    }
                            )
                            .contextMenu { itemMenu(item) }
                        case .task(let card):
                            Button {
                                openTaskOccurrence(
                                    card,
                                    navigationItems:
                                        snapshot.taskNavigationItems)
                            } label: {
                                TaskCard(card: card, tagColors: store.tagColors, overdueIconColor: overdueIconColor(isOverdue: taskIsOverdue(card)), onStart: { startTask(card) }, onComplete: { undoableTaskComplete(card) }, onPause: { pauseTask(card) })
                            }
                            .offset(x: cardDragOffsets[card.id] ?? 0)
                            .simultaneousGesture(
                                DragGesture(minimumDistance: 40)
                                    .onChanged { value in
                                        if abs(value.translation.width) > abs(value.translation.height) {
                                            cardDragOffsets[card.id] = max(-90, min(90, value.translation.width))
                                        }
                                    }
                                    .onEnded { value in
                                        cardDragOffsets[card.id] = nil
                                        guard abs(value.translation.width) > 70,
                                              abs(value.translation.width) > abs(value.translation.height) else { return }
                                        performTaskSwipe(card, rightward: value.translation.width > 0)
                                    }
                            )
                            .contextMenu {
                            taskMenu(
                                card,
                                navigationItems:
                                    snapshot.taskNavigationItems)
                        }
                        }
                    }
                    .buttonStyle(.plain)
                    .background(cardFrameReporter)
                }
            }
            .padding(.horizontal)
            .padding(.top, 4)
            .padding(.bottom)
            Color.clear
                .frame(height: 420)
                .contentShape(Rectangle())
                .highPriorityGesture(tagSwipeGesture)
                .accessibilityHidden(true)
            }
        }
        .refreshable { await pullToRefresh() }
    }

    private var listOverdueColor: RemainingOverdueColor {
        RemainingOverdueColor(rawValue: listOverdueColorRaw) ?? .lightRed
    }

    private var listOverdueColorBinding: Binding<RemainingOverdueColor> {
        Binding(
            get: { listOverdueColor },
            set: { listOverdueColorRaw = $0.rawValue }
        )
    }

    /// Colour for a list play/pause icon, or nil to keep the
    /// usual colour (not overdue, or 色なし chosen). Only the
    /// play/pause icons take this; paw/footprint icons and the
    /// completion check keep their colours.
    private func overdueIconColor(isOverdue: Bool) -> Color? {
        guard isOverdue, let hex = listOverdueColor.hex else {
            return nil
        }
        return Color(hex: hex)
    }

    /// Same 超過 judgement as the remaining-task Live Activity:
    /// past the scheduled start or the deadline. A started task
    /// is judged by its deadline only, so starting early does
    /// not turn the pause icon red when the start time arrives.
    private func taskIsOverdue(_ card: TaskCardData) -> Bool {
        guard card.isRemainingToday,
              card.effective.hasScheduledDate else { return false }
        let boundary = DayBoundary(minutes: taskStore.dayBoundaryMinutes)
        let deadlineAt = card.effective.deadlineDate(
            effectiveDay: card.occurrence.effectiveDay,
            boundary: boundary)
        if card.occurrence.startedAt != nil {
            return RemainingLiveActivityTask.isOverdue(
                scheduledStartAt: nil,
                deadlineAt: deadlineAt,
                now: listNow)
        }
        return RemainingLiveActivityTask.isOverdue(
            scheduledStartAt: card.effective.scheduledStartDate(
                effectiveDay: card.occurrence.effectiveDay,
                boundary: boundary),
            deadlineAt: deadlineAt,
            now: listNow)
    }

    /// A site is overdue once today's start time has passed and
    /// it is still waiting to be started. Sites have no deadline.
    private func siteIsOverdue(_ item: LinkItem) -> Bool {
        guard canStart(item),
              let startHour = item.startHour,
              let startMinute = item.startMinute else {
            return false
        }
        let boundary = DayBoundary(minutes: taskStore.dayBoundaryMinutes)
        let startAt = boundary.notificationStart(
            scheduledDay: boundary.logicalDate(for: listNow),
            hour: startHour,
            minute: startMinute)
        return RemainingLiveActivityTask.isOverdue(
            scheduledStartAt: startAt,
            deadlineAt: nil,
            now: listNow)
    }

    private func canStart(_ item: LinkItem) -> Bool {
        (item.hasStartTime || item.estimateMinutes != nil)
            && !item.isDoneToday && !item.isSkippedToday && !item.isStartedToday
    }

    private func startAction(for item: LinkItem) -> (() -> Void)? {
        guard canStart(item) else { return nil }
        return { startSite(item) }
    }

    private func startSite(_ item: LinkItem) {
        store.startToday(item)
        refreshNotifications(requestPermission: true)
    }

    private func completeAction(for item: LinkItem) -> (() -> Void)? {
        guard item.isStartedToday, !item.isDoneToday, !item.isSkippedToday else { return nil }
        return { undoableSiteDone(item, true) }
    }

    private func startTask(_ card: TaskCardData) {
        taskStore.start(card)
        refreshNotifications(requestPermission: true)
    }

    private func pauseTask(_ card: TaskCardData) {
        taskStore.pause(card)
        refreshNotifications()
    }

    private func repeatingTaskSubtitle(_ definition: TaskDefinition) -> String {
        var parts = [definition.summaryText]
        if !definition.tag.isEmpty { parts.append("#\(definition.tag)") }
        return parts.joined(separator: "・")
    }

    @ViewBuilder
    private func swipeButton(_ item: LinkItem, rightward: Bool) -> some View {
        let isDoneAction = rightward != swipeSwapped
        Button {
            performSwipe(item, rightward: rightward)
        } label: {
            if isDoneAction {
                Label(item.isDoneToday ? "済み解除" : "今日は済み", systemImage: item.isDoneToday ? "arrow.uturn.backward" : "checkmark.circle")
            } else {
                Label(item.isSkippedToday ? "やらない解除" : "今日はやらない", systemImage: item.isSkippedToday ? "arrow.uturn.backward" : "moon.fill")
            }
        }
        .tint(isDoneAction ? (item.isDoneToday ? .gray : .green) : .indigo)
    }

    private func performSwipe(_ item: LinkItem, rightward: Bool) {
        if rightward != swipeSwapped {
            undoableSiteDone(item, !item.isDoneToday)
        } else {
            undoableSiteSkip(item, !item.isSkippedToday)
        }
    }

    /// Deletion label for a task row: one-off tasks just say
    /// 「削除」 like everything else; repeating tasks say
    /// 「この回を削除」 because only this occurrence goes away.
    private func taskDeleteLabel(_ card: TaskCardData) -> String {
        card.definition.repeatKind == .once ? "削除" : "この回を削除"
    }

    /// Task-row swipe actions. A short swipe reveals two buttons;
    /// a long (full) swipe runs the first one. Done side:
    /// 「完了／明日にする」. Skip side: 「今日はやらない／この回を削除」
    /// (deletion runs on tap only, with no confirmation or undo).
    /// The buttons follow the swipe-swap setting.
    @ViewBuilder
    private func taskSwipeButton(_ card: TaskCardData, rightward: Bool) -> some View {
        let isDoneAction = rightward != swipeSwapped
        if isDoneAction {
            Button {
                performTaskSwipe(card, rightward: rightward)
            } label: {
                if card.isCompleted {
                    Label("完了解除", systemImage: "arrow.uturn.backward")
                } else if card.isExpired {
                    Label("期限切れ解除", systemImage: "arrow.uturn.backward")
                } else {
                    Label("完了", systemImage: "checkmark.circle")
                }
            }
            .tint(card.isCompleted || card.isExpired ? .gray : .green)
            if card.isPending, card.effective.hasScheduledDate {
                Button {
                    taskStore.postponeToTomorrow(card)
                    refreshNotifications()
                } label: {
                    Label("明日にする", systemImage: "calendar.badge.plus")
                }
                .tint(.orange)
            }
        } else {
            Button {
                performTaskSwipe(card, rightward: rightward)
            } label: {
                Label(card.isSkipped ? "やらない解除" : "今日はやらない", systemImage: card.isSkipped ? "arrow.uturn.backward" : "moon.fill")
            }
            .tint(.indigo)
            Button(role: .destructive) {
                deleteTaskOccurrenceWithUndo(card)
            } label: {
                Label(taskDeleteLabel(card), systemImage: "trash")
            }
        }
    }

    private func performTaskSwipe(_ card: TaskCardData, rightward: Bool) {
        if rightward != swipeSwapped {
            if card.isCompleted || card.isExpired {
                undoableTaskReopen(card)
            } else {
                undoableTaskComplete(card)
            }
        } else {
            if card.isSkipped { undoableTaskReopen(card) } else { undoableTaskSkip(card) }
        }
    }

    /// Text shared from a task row: the task name, then its memo
    /// (including this occurrence's extra memo) when there is one.
    private func taskShareText(_ card: TaskCardData) -> String {
        let memo = card.effective.memo
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return memo.isEmpty ? card.effective.text
            : "\(card.effective.text)\n\(memo)"
    }

    @ViewBuilder
    private func taskMenu(
        _ card: TaskCardData,
        navigationItems: [TaskEditNavigationItem]
    ) -> some View {
        if card.isPending, card.occurrence.startedAt == nil {
            Button { startTask(card) } label: {
                Label("開始", systemImage: "play.circle")
            }
        }
        if card.isPending, card.occurrence.startedAt != nil {
            Button { pauseTask(card) } label: {
                Label("一時停止", systemImage: "pause.circle")
            }
        }
        Button {
            if card.isCompleted || card.isExpired {
                undoableTaskReopen(card)
            } else {
                undoableTaskComplete(card)
            }
        } label: {
            Label(card.isCompleted ? "完了解除"
                  : (card.isExpired ? "期限切れ解除" : "完了"),
                  systemImage: card.isCompleted || card.isExpired
                      ? "arrow.uturn.backward" : "checkmark.circle")
        }
        Button {
            if card.isSkipped { undoableTaskReopen(card) } else { undoableTaskSkip(card) }
        } label: {
            Label(card.isSkipped ? "やらない解除" : "今日はやらない", systemImage: card.isSkipped ? "arrow.uturn.backward" : "moon.fill")
        }
        if card.isPending, card.effective.hasScheduledDate {
            Button {
                taskStore.postponeToTomorrow(card)
                refreshNotifications()
            } label: {
                Label("明日にする", systemImage: "calendar.badge.plus")
            }
        }
        Button {
            openTaskOccurrence(
                card, navigationItems: navigationItems)
        } label: {
            Label("今回分を編集", systemImage: "note.text")
        }
        if canEditTaskDefinition(from: card) {
            Button {
                definitionEditNotice = card.isCompleted
                    ? "今の繰り返し設定を表示しています。完了したタスクには反映されません。"
                    : nil
                editingTaskDefinition =
                    editableRepeatDefinition(for: card)
                    ?? latestTaskDefinition(for: card)
                    ?? card.definition
            } label: {
                // A one-off task has no repeat to set; the same
                // editor is where its start time changes, so call
                // it 編集 instead of 繰り返し設定を編集.
                if card.definition.repeatKind == .once {
                    Label("編集", systemImage: "pencil")
                } else {
                    Label("繰り返し設定を編集", systemImage: "repeat")
                }
            }
        }
        if let shortcutName = card.effective.shortcutName {
            Button {
                TaskShortcutLauncher.run(shortcutName)
            } label: {
                Label("ショートカットを実行", systemImage: "bolt.circle")
            }
        }
        Button {
            creatingFromCard = card
        } label: {
            Label("新規タスクを作成", systemImage: "plus.circle")
        }
        Button {
            // The template keeps this occurrence's effective
            // values; its name starts from the effective text.
            templateSaveDefinition = card
                .definitionWithEffectiveValues(
                    validTags: taskCategories)
        } label: {
            Label("テンプレートに保存", systemImage: "doc.on.doc")
        }
        ShareLink(item: taskShareText(card)) {
            Label("共有", systemImage: "square.and.arrow.up")
        }
        Button(role: .destructive) {
            deleteTaskOccurrenceWithUndo(card)
        } label: {
            Label(taskDeleteLabel(card), systemImage: "trash")
        }
    }

    @ViewBuilder
    private func itemMenu(_ item: LinkItem) -> some View {
        if canStart(item) {
            Button { startSite(item) } label: {
                Label("開始", systemImage: "play.circle")
            }
        }
        Button {
            undoableSiteDone(item, !item.isDoneToday)
        } label: {
            Label(item.isDoneToday ? "済み解除" : "今日は済み", systemImage: item.isDoneToday ? "arrow.uturn.backward" : "checkmark.circle")
        }
        Button {
            undoableSiteSkip(item, !item.isSkippedToday)
        } label: {
            Label(item.isSkippedToday ? "やらない解除" : "今日はやらない", systemImage: item.isSkippedToday ? "arrow.uturn.backward" : "moon.fill")
        }
        Button {
            store.setOptional(item, !item.isOptionalSite)
        } label: {
            Label(SiteIndividualSettings.optionalMenuTitle(isOptional: item.isOptionalSite), systemImage: item.isOptionalSite ? "star.slash" : "star")
        }
        Button {
            store.setUpdateExcluded(item, !item.isUpdateExcludedSite)
        } label: {
            Label(SiteIndividualSettings.updateExcludedMenuTitle(isExcluded: item.isUpdateExcludedSite), systemImage: item.isUpdateExcludedSite ? "arrow.clockwise" : "bell.slash")
        }
        Button {
            requestCheck(item)
        } label: {
            Label("最新確認", systemImage: "arrow.clockwise")
        }
        Button {
            store.togglePin(item)
        } label: {
            Label(SiteIndividualSettings.pinnedMenuTitle(isPinned: item.isPinned), systemImage: item.isPinned ? "pin.slash" : "pin")
        }
        Button {
            editingItem = item
        } label: {
            Label("編集", systemImage: "pencil")
        }
        Button {
            store.duplicate(item)
        } label: {
            Label("複製", systemImage: "plus.square.on.square")
        }
        if let url = item.url {
            ShareLink(item: url) {
                Label("共有", systemImage: "square.and.arrow.up")
            }
        }
        Button(role: .destructive) {
            savedPageDeleteItem = item
        } label: {
            Label(store.effectiveSavedPageDeleteScope(for: item) == "never"
                  ? "保存ページを削除（消さない設定）"
                  : store.effectiveSavedPageDeleteScope(for: item) == "read"
                  ? "既読の保存ページを削除" : "保存ページを削除",
                  systemImage: "trash.slash")
        }
        .disabled(store.effectiveSavedPageDeleteScope(for: item) == "never")
        Button {
            browserSession.close(item.id)
            store.setArchived(item, true)
        } label: { Label("アーカイブする", systemImage: "archivebox") }
        Button(role: .destructive) {
            deleteWithUndo(item)
        } label: {
            Label("削除", systemImage: "trash")
        }
    }

    private func tagTint(_ category: String, selected: Bool) -> Color {
        guard let raw = store.tagColors[category], let color = TagColor(rawValue: raw) else {
            return selected ? .teal : .gray
        }
        return selected ? color.color : color.color.opacity(0.45)
    }

    @ViewBuilder
    private func undoBar(bottomPadding: CGFloat = 12) -> some View {
        if pendingUndo == nil,
           !store.deletionPendingItems.isEmpty {
            // Deletion-pending sites keep a way back even
            // after the undo bar was replaced by another
            // action, until their deadline finalises them.
            HStack(spacing: 16) {
                Text("削除待ちのサイトが\(store.deletionPendingItems.count)件あります").lineLimit(1)
                Button("戻す") {
                    for item in store.deletionPendingItems {
                        store.restoreDeleted(item, at: store.items.count)
                    }
                    cardDidChange()
                }
                .fontWeight(.semibold)
            }
            .font(.subheadline)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: Capsule())
            .shadow(radius: 6)
            .padding(.horizontal)
            .padding(.bottom, bottomPadding)
        } else if let pendingUndo {
            HStack(spacing: 16) {
                Text(pendingUndo.message).lineLimit(1)
                Button("取り消す") { performUndo() }
                    .fontWeight(.semibold)
            }
            .font(.subheadline)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: Capsule())
            .shadow(radius: 6)
            .padding(.horizontal)
            .padding(.bottom, bottomPadding)
        }
    }

    /// Runs an action that can be undone for a few seconds. Only
    /// one undo is kept: a new action expires the previous one.
    private func performUndoable(message: String,
                                 cleanup: @escaping () -> Void = {},
                                 action: () -> Void) {
        expirePendingUndo()
        loadDayRecords()
        let snapshot = PendingUndo(
            message: message,
            items: store.items,
            deletionPendingItems: store.deletionPendingItems,
            categories: store.categories,
            tagColors: store.tagColors,
            hiddenFromTagBarTags: store.hiddenFromTagBarTags,
            excludedFromAllTags: store.excludedFromAllTags,
            displayOrder: store.displayOrder,
            tagKinds: taskStore.tagKinds,
            definitions: taskStore.definitions,
            deletedDefinitions: taskStore.deletedDefinitions,
            occurrences: taskStore.occurrences,
            definitionVersions: taskStore.definitionVersions,
            templates: taskStore.templates,
            doneHistory: DoneHistoryStore.load(),
            points: rewardPoints.exportState(),
            dayRecords: dayRecords,
            cleanup: cleanup)
        // Keep task photos alive until the undo bar expires.
        TaskPhotoStore.protect(fileNames: Set(
            taskStore.definitions.compactMap(\.photoFileName)
                + taskStore.deletedDefinitions
                    .compactMap(\.photoFileName)
                + taskStore.definitionVersions
                    .compactMap(\.definition.photoFileName)
                + taskStore.occurrences
                    .compactMap(\.overridePhotoFileName)
                + taskStore.templates.compactMap(\.photoFileName)))
        // The action's centre-data writes (site / task,
        // done history, points) commit together.
        CoreDatabase.beginRestoreTransaction()
        action()
        CoreDatabase.endRestoreTransaction()
        let changed = snapshot.items != store.items
            || snapshot.deletionPendingItems
                != store.deletionPendingItems
            || snapshot.categories != store.categories
            || snapshot.definitions != taskStore.definitions
            || snapshot.deletedDefinitions
                != taskStore.deletedDefinitions
            || snapshot.occurrences != taskStore.occurrences
            || snapshot.definitionVersions
                != taskStore.definitionVersions
            || snapshot.templates != taskStore.templates
        guard changed else { return }
        pendingUndo = snapshot
        let token = UUID()
        undoToken = token
        Task {
            try? await Task.sleep(for: .seconds(5))
            if undoToken == token { expirePendingUndo() }
        }
    }

    private func expirePendingUndo() {
        guard let pendingUndo else { return }
        self.pendingUndo = nil
        pendingUndo.cleanup()
        // A site deletion whose undo window just closed is
        // finalised now (site, novel position and saved
        // pages together). One expired early by a newer
        // action keeps its original deadline and is finalised
        // by the minute tick / next launch.
        _ = store.finalizeExpiredSiteDeletions()
        taskStore.prunePhotoFilesNow()
        // The delayed cleanup can remove the last cleanup
        // target, so reminder conditions are judged again.
        refreshNotifications()
    }

    private func performUndo() {
        guard let snapshot = pendingUndo else { return }
        pendingUndo = nil
        undoToken = UUID()
        CoreDatabase.beginRestoreTransaction()
        defer { CoreDatabase.endRestoreTransaction() }
        rewardPoints.importState(snapshot.points)
        DoneHistoryStore.replaceAll(snapshot.doneHistory)
        // One batched write: a revived tag, its colour /
        // visibility and the site links come back together.
        // A deletion-pending site whose deadline passed and
        // was finalised while this undo was showing stays
        // deleted: only pending sites still pending now, or
        // restored into the visible list, come back.
        let restoredIDs = Set(snapshot.items.map(\.id))
        let stillPending = store.deletionPendingItems.filter {
            !restoredIDs.contains($0.id)
        }
        store.applyLinkData(CoreLinkData(
            items: snapshot.items,
            deletionPendingItems: stillPending,
            categories: snapshot.categories,
            tagColors: snapshot.tagColors,
            hiddenFromTagBarTags: snapshot.hiddenFromTagBarTags,
            excludedFromAllTags: snapshot.excludedFromAllTags,
            displayOrder: snapshot.displayOrder,
            hasData: true))
        taskStore.restoreSnapshot(
            tagKinds: snapshot.tagKinds,
            definitions: snapshot.definitions,
            deletedDefinitions: snapshot.deletedDefinitions,
            occurrences: snapshot.occurrences,
            definitionVersions: snapshot.definitionVersions,
            templates: snapshot.templates)
        dayRecords = snapshot.dayRecords
        persistDayRecords()
        // Keep praise/toast observers from treating the restore as
        // a fresh completion.
        previousDoneIDs = Set(store.items.filter(\.isDoneToday).map(\.id))
        previousCompletedTaskIDs = Set(taskStore.occurrences
            .filter { $0.status == .completed }.map(\.id))
        wasAllDone = isAllBadgeTargetsDone
        updateBadge()
        saveTodayRecord()
        refreshNotifications()
    }

    private func undoableSiteDone(_ item: LinkItem, _ done: Bool) {
        performUndoable(message: done ? "「\(item.title)」を済みにしました"
                                      : "「\(item.title)」の済みを解除しました") {
            store.setDoneToday(item, done)
        }
    }

    private func undoableSiteSkip(_ item: LinkItem, _ skipped: Bool) {
        performUndoable(message: skipped ? "「\(item.title)」を今日はやらないにしました"
                                         : "「\(item.title)」のやらないを解除しました") {
            store.setSkippedToday(item, skipped)
        }
    }

    private func undoableTaskComplete(_ card: TaskCardData) {
        performUndoable(message: "「\(card.effective.text)」を完了しました") {
            taskStore.complete(card)
        }
    }

    private func undoableTaskSkip(_ card: TaskCardData) {
        performUndoable(message: "「\(card.effective.text)」を今日はやらないにしました") {
            taskStore.skip(card)
        }
    }

    private func undoableTaskReopen(_ card: TaskCardData) {
        performUndoable(message: "「\(card.effective.text)」を未完了に戻しました") {
            taskStore.reopen(card)
        }
    }

    private func deleteWithUndo(_ item: LinkItem) {
        // The site moves to the deletion-pending list until
        // the undo deadline; saved pages and the novel
        // position are removed only when that moment passes,
        // so undo brings the site back whole. If the app ends
        // first, the pending deletion is finalised on the
        // next launch instead of being forgotten.
        let deadline = Date().addingTimeInterval(5)
        performUndoable(
            message: "「\(item.title)」を削除しました") {
            browserSession.close(item.id)
            store.markDeletionPending(item, undoDeadline: deadline)
        }
    }

    private func deleteTaskDefinitionWithUndo(_ definition: TaskDefinition) {
        performUndoable(message: "「\(definition.text)」を削除しました") {
            taskStore.deleteDefinition(definition)
            refreshNotifications()
        }
    }

    private func deleteTaskOccurrenceWithUndo(_ card: TaskCardData) {
        performUndoable(message: card.definition.repeatKind == .once
                        ? "「\(card.effective.text)」を削除しました"
                        : "「\(card.effective.text)」のこの回を削除しました") {
            taskStore.deleteOccurrence(card)
            refreshNotifications()
        }
    }

    private static func formatByteCount(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 KB" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func updateWebsiteDataSize() async {
        let bytes = await Task.detached(priority: .utility) { () -> Int64 in
            let fileManager = FileManager.default
            var total: Int64 = 0
            var roots: [URL] = []
            if let library = fileManager.urls(for: .libraryDirectory, in: .userDomainMask).first {
                roots.append(library.appendingPathComponent("WebKit", isDirectory: true))
                roots.append(library.appendingPathComponent("Caches", isDirectory: true))
            }
            for root in roots {
                guard let enumerator = fileManager.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { continue }
                for case let url as URL in enumerator {
                    if let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true {
                        total += Int64(values.fileSize ?? 0)
                    }
                }
            }
            return total
        }.value
        websiteDataSizeText = Self.formatByteCount(bytes)
        let savedBytes = await Task.detached(priority: .utility) { PageArchiveStore.totalBytes() }.value
        savedPageSizeText = Self.formatByteCount(savedBytes)
    }

    /// Deletes only the pages saved by the app. Website records
    /// (localStorage etc.) and WebKit's cache are left untouched.
    /// Deletes all website data (cache, local storage, cookies, etc.)
    /// after the warning confirmation. Saved pages are kept.
    private func clearWebsiteData() {
        // The bridge's held localStorage copies are site records
        // too; without dropping them they would be seeded back.
        SavedPageStorageStore.removeAll()
        WKWebsiteDataStore.default().removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast
        ) {
            Task { @MainActor in
                message = "サイトの記録とログインを消しました。保存したページは消していません。"
                Task { await updateWebsiteDataSize() }
            }
        }
    }

    /// Adds back whichever of the initial sites are missing,
    /// matched by exact URL. Nothing is deleted or replaced:
    /// current sites and tasks stay as they are, and a missing
    /// category is added with its site.
    private func addMissingInitialSites() {
        var existingURLs = Set(store.items.map(\.urlString))
        var addedCount = 0
        for item in LinkStore.defaults
        where !existingURLs.contains(item.urlString) {
            existingURLs.insert(item.urlString)
            var copy = item
            copy.id = UUID()
            store.upsert(copy)
            addedCount += 1
        }
        if addedCount > 0 {
            cardDidChange()
            message = "初期サイトを\(addedCount)件追加しました"
        } else {
            message = "足りない初期サイトはありません"
        }
    }

    /// Adds back whichever of the default remaining-notification
    /// rules are missing. Nothing is deleted, reordered or
    /// overwritten, so it runs without a confirmation, like
    /// adding the initial sites back.
    private func addMissingInitialNotificationRules() {
        let addedCount = notificationStore.addMissingDefaultRules()
        if addedCount > 0 {
            refreshNotifications(requestPermission: true)
            message = "初期未完了通知を\(addedCount)件追加しました"
        } else {
            message = "足りない初期未完了通知はありません"
        }
    }

    /// Restores every setting to its initial value: display,
    /// behavior, character, theme, widget/Live Activity, Watch,
    /// Pomodoro, health, weather, novel, notifications,
    /// reminders, signing/backup notices, automatic backup,
    /// permissions and Face ID lock. Records are kept:
    /// registered sites and tasks, day records, done history,
    /// stamps, points and unlocks, website records, and the
    /// last export/backup times.
    private func resetSettingsToDefaults() {
        // The centre-data parts of the reset (tag display
        // order / colours / visibility, reminders, day
        // periods) write in one transaction. A protected
        // (unreadable) unit is still left untouched by the
        // database saves themselves.
        CoreDatabase.beginRestoreTransaction()
        defer { CoreDatabase.endRestoreTransaction() }
        pendingUndo = nil
        undoToken = UUID()
        displayModeRaw = AppSettings.resetString(.displayMode)
        initialCategory = AppSettings.resetString(.initialCategory)
        globalCheckTimingRaw = AppSettings.resetString(.checkTiming)
        sortModeRaw = AppSettings.resetString(.sortMode)
        startupModeRaw = AppSettings.resetString(.startupMode)
        globalPageZoom = AppSettings.resetDouble(.globalPageZoom)
        badgeTarget = AppSettings.resetString(.badgeTarget)
        badgeTargetsByWeekdayRaw = AppSettings.resetString(.badgeTargetsByWeekday)
        badgeWeekdaysByTagRaw = AppSettings.resetString(.badgeWeekdaysByTag)
        badgeDaySelectionsByTagRaw = AppSettings.resetString(.badgeDaySelectionsByTag)
        dayPeriods = []
        DayPeriodStore.save(dayPeriods)
        // 休みの日のカレンダー登録 returns to the initial
        // title and no destination. Events already in the
        // calendar are left as they are.
        AppSettings.set(
            .string(AppSettings.resetString(
                .holidayCalendarEventTitle)),
            for: .holidayCalendarEventTitle)
        HolidayCalendarSettings.clearDestination()
        // The 過ごし方 themselves (names, colours, marks, and
        // a user-added style's calendar destination and
        // event title) are not deleted by the reset; only
        // 休みの日's destination and title return to their
        // initial values with the legacy settings above.
        syncRestDayStyleWithLegacyHolidaySettings()
        // 過ごし方ごとの通知開始時刻 returns to 「いつも通り」
        // for every kind.
        DayKindNotificationStartStore.reset()
        badgeCountModeRaw = AppSettings.resetString(.badgeCountMode)
        siteSettingsSortRaw = AppSettings.resetString(.siteSettingsSort)
        siteTimingFilterRaw = "all"
        swipeSwapped = AppSettings.resetBool(.swipeSwapped)
        linkTaskAddAllowed = AppSettings.resetBool(.linkTaskAddAllowed)
        linkTaskAddConfirmation = AppSettings.resetBool(.linkTaskAddConfirmation)
        shortcutTaskAddAllowed = AppSettings.resetBool(.shortcutTaskAddAllowed)
        shortcutTaskAddConfirmation = AppSettings.resetBool(.shortcutTaskAddConfirmation)
        shareSiteConfirmation = AppSettings.resetBool(.shareSiteConfirmation)
        diagnosticEnabled =
            AppSettings.resetBool(.diagnosticEnabled)
        DiagnosticRecordingStore.mirrorCurrentValue()
        backgroundDiagnosticEnabled =
            AppSettings.resetBool(.backgroundDiagnosticEnabled)
        backgroundDiagnosticIncludeInBackup =
            AppSettings.resetBool(
                .backgroundDiagnosticIncludeInBackup)
        appLockEnabled = AppSettings.resetBool(.appLockEnabled)
        appLockDelayMinutes = AppSettings.resetInt(.appLockDelayMinutes)
        appLockWidgetDisplayRaw = AppSettings.resetString(.appLockWidgetDisplay)
        appLockNotificationDisplayRaw = AppSettings.resetString(.appLockNotificationDisplay)
        appLockWatchHideTitles = AppSettings.resetBool(.appLockWatchHideTitles)
        moveDoneToBottom = AppSettings.resetBool(.moveDoneToBottom)
        hideDoneToday = AppSettings.resetBool(.hideDoneToday)
        doneDisplayModeRaw = AppSettings.resetString(.doneDisplayMode)
        wifiPrefetch = AppSettings.resetBool(.wifiPrefetch)
        futureRepeatPreviewEnabled = AppSettings.resetBool(.futureRepeatPreviewEnabled)
        futureRepeatPreviewDays =
            AppSettings.resetInt(.futureRepeatPreviewDays)
        bearName = AppSettings.resetString(.bearName)
        themeColorRaw = AppSettings.resetString(.themeColor)
        bearAccessory = AppSettings.resetString(.bearAccessory)
        bearScarfColorRaw = AppSettings.resetString(.bearScarfColor)
        fontStyleRaw = AppSettings.resetString(.fontStyle)
        fontSizeModeRaw = AppSettings.resetString(.fontSizeMode)
        listFontSizeRaw = AppSettings.resetString(.listFontSize)
        characterRaw = AppSettings.resetString(.character)
        characterNamesRaw = AppSettings.resetString(.characterNames)
        characterDisplayModeRaw = AppSettings.resetString(.characterDisplayMode)
        roomBackgroundModeRaw = AppSettings.resetString(.roomBackgroundMode)
        appearanceModeRaw = AppSettings.resetString(.appearanceMode)
        showPhrase = AppSettings.resetBool(.showPhrase)
        showDoneProgress = AppSettings.resetBool(.showDoneProgress)
        showProgressBar = AppSettings.resetBool(.showProgressBar)
        showTodayDecorations = AppSettings.resetBool(.showTodayDecorations)
        showDonePraise = AppSettings.resetBool(.showDonePraise)
        listOverdueColorRaw = AppSettings.resetString(.listOverdueColor)
        customBackgroundEnabled = AppSettings.resetBool(.customBackgroundEnabled)
        customBackgroundModeRaw = AppSettings.resetString(.customBackgroundMode)
        customBackgroundScale = AppSettings.resetDouble(.customBackgroundScale)
        customBackgroundOffsetX = AppSettings.resetDouble(.customBackgroundOffsetX)
        customBackgroundOffsetY = AppSettings.resetDouble(.customBackgroundOffsetY)
        // The background photo itself goes too, so turning the
        // setting back on cannot bring the old photo back.
        CustomBackgroundStore.remove()
        customBackgroundVersion += 1
        store.resetDisplayOrder()
        hideEmptyTags = AppSettings.resetBool(.hideEmptyTags)
        pointsRecordRetentionDays =
            AppSettings.resetInt(.pointsRecordRetentionDays)
        photoCacheLimitMB =
            AppSettings.resetInt(.photoCacheLimitMB)
        watchScopeRaw = AppSettings.resetString(.watchScope)
        watchIncludeOptional = AppSettings.resetBool(.watchIncludeOptional)
        widgetTag = AppSettings.resetString(.widgetTag)
        widgetScopeRaw = AppSettings.resetString(.widgetScope)
        widgetIncludeOptional = AppSettings.resetBool(.widgetIncludeOptional)
        widgetBackgroundRaw = AppSettings.resetString(.widgetBackground)
        widgetShowCharacter = AppSettings.resetBool(.widgetShowCharacter)
        widgetShowRowBackground = AppSettings.resetBool(.widgetShowRowBackground)
        widgetHomeActionModeRaw = AppSettings.resetString(.widgetHomeActionMode)
        widgetLockActionModeRaw = AppSettings.resetString(.widgetLockActionMode)
        widgetFontSizeRaw = AppSettings.resetString(.widgetFontSize)
        widgetTextColorRaw = AppSettings.resetString(.widgetTextColor)
        // Widget / Live Activity photos go too, placement and
        // image alike (the App Group copy is cleared by the
        // snapshot publish below).
        var resetWidgetPhoto = SurfacePhotoSettings()
        resetWidgetPhoto.version = widgetPhotoSettings.version + 1
        widgetPhotoSettings = resetWidgetPhoto
        SurfacePhotoLocalStore.remove(.widget)
        var resetLiveActivityPhoto = SurfacePhotoSettings()
        resetLiveActivityPhoto.version = liveActivityPhotoSettings.version + 1
        liveActivityPhotoSettings = resetLiveActivityPhoto
        SurfacePhotoLocalStore.remove(.liveActivity)
        healthSteps.resetSettings()
        weatherTasks.resetSettings()
        // Pomodoro, Live Activity and Dynamic Island settings all
        // live in PomodoroSettings. A running session is not a
        // setting, so it keeps running.
        PomodoroStore.saveSettings(PomodoroSettings.initial)
        rewardPoints.resetThemeSettings()
        notificationStore.resetSettings()
        reminderStore.resetSettings()
        BackupSettingsStore.shared.resetSettings()
        TimeoutSettingsStore.reset()
        store.performBatch {
            store.tagColors = [:]
            store.hiddenFromTagBarTags = []
            store.excludedFromAllTags = []
        }
        novelStore.updateSettings { $0 = NovelSettings() }
        taskStore.setDayBoundaryMinutes(
            AppSettings.resetInt(.dayBoundaryMinutes))
        refreshAppLockSurfaces()
        publishWidgetSnapshot()
        publishWatchSnapshot()
        if UIApplication.shared.supportsAlternateIcons, UIApplication.shared.alternateIconName != nil {
            setAlternateIcon(nil)
        }
        reconcileTagSelectionWithTagBar()
        updateBadge()
        refreshNotifications()
        message = "設定を初期値に戻しました。登録サイト、タスク、済み記録やスタンプ、ポイント・解放、各サイトの記録は消していません。"
        // Health returns to on: ask for permission here,
        // through the same entrance as the toggle.
        applyHealthStepsEnabled(true)
    }

    /// Card-unit sync: a card (site/task) changed, so every
    /// surface re-syncs from current state. Start, complete,
    /// skip, delete and saved-page deletion all funnel here
    /// (store changes reach it through the onChange observers),
    /// instead of each entrance adding its own re-sync.
    private func cardDidChange() {
        updateBadge()
        refreshNotifications()
    }

    /// Whether two site lists differ only in check
    /// metadata (last check time, link-broken mark, page
    /// zoom). Order and identity must be unchanged.
    private static func isCheckMetadataOnlyChange(
        from oldItems: [LinkItem], to newItems: [LinkItem]
    ) -> Bool {
        guard oldItems.count == newItems.count else {
            return false
        }
        for (old, new) in zip(oldItems, newItems) {
            guard old.id == new.id else { return false }
            var strippedOld = old
            var strippedNew = new
            strippedOld.lastCheckedAt = nil
            strippedNew.lastCheckedAt = nil
            strippedOld.isLinkBroken = nil
            strippedNew.isLinkBroken = nil
            strippedOld.pageZoom = nil
            strippedNew.pageZoom = nil
            guard strippedOld == strippedNew else {
                return false
            }
        }
        return true
    }

    private func clearSavedPages() {
        // The settings clear deletes every saved page,
        // shared same-URL pages included. A site's
        // 「消さない」 setting governs only the usual
        // per-site deletion menu, never this clear.
        PageArchiveStore.removeAll(caller: "保存ページ全削除")
        SavedPagePendingStore.removeForSites(
            Set(store.allRegistrations.map(\.id)))
        // Reading positions and known totals stay.
        cardDidChange()
        message = "保存したページを全部消しました。各サイトの記録は消していません。"
        Task { await updateWebsiteDataSize() }
    }

    private func checkAppUpdate(showResult: Bool) async {
        struct Source: Decodable {
            struct App: Decodable {
                let version: String
                let buildVersion: String
                let downloadURL: URL
            }
            let apps: [App]
        }
        let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let currentBuild = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0
        do {
            var components = URLComponents(string: "https://raw.githubusercontent.com/ya-builds/hello-ios-app/main/source.json")!
            components.queryItems = [URLQueryItem(name: "t", value: String(Int(Date().timeIntervalSince1970)))]
            var request = URLRequest(url: components.url!)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, _) = try await NetworkActivityCenter.shared.data(for: request)
            guard let app = try JSONDecoder().decode(Source.self, from: data).apps.first else { return }
            let latestBuild = Int(app.buildVersion) ?? 0
            if latestBuild > currentBuild {
                latestAppVersion = app.version
                latestAppDownloadURL = app.downloadURL
                appUpdateMessage = "新しい版 \(app.version) があります。今は \(currentVersion) です。VPNをオンにしてSideStoreで更新してください。"
                if showResult { showingAppUpdate = true }
            } else {
                latestAppVersion = nil
                latestAppDownloadURL = nil
                if showResult {
                    appUpdateMessage = "最新版 \(currentVersion) です。"
                    showingAppUpdate = true
                }
            }
        } catch {
            if showResult {
                appUpdateMessage = "更新情報を確認できませんでした。"
                showingAppUpdate = true
            }
        }
    }

    /// Deletes saved pages in the shared scope: the
    /// hardest-to-delete setting among same-URL
    /// registrations. Read scope keeps the TOP and the
    /// frontmost current page onward. Never called
    /// automatically.
    @discardableResult
    private func deleteSavedPages(_ item: LinkItem) -> String {
        switch store.effectiveSavedPageDeleteScope(for: item) {
        case "never":
            return "「\(item.title)」は「消さない」設定のため、保存ページを削除しませんでした。"
        case "read":
            let result = novelStore.deleteReadSavedPages(for: item)
            if let newBaseURL = result.newBaseURL {
                var updated = item
                updated.urlString = newBaseURL.absoluteString
                updated.baseEpisode = result.newBaseEpisode
                store.upsert(updated)
            }
            cardDidChange()
            return result.message
        default:
            // Delete-all judgement, once: shared bodies
            // and pending entries go too. (Detaching one
            // registration is the other scope.)
            PageArchiveStore.remove(
                itemID: item.id, registeredURL: item.url,
                scope: .deleteForAllRegistrations,
                caller: "保存ページ削除")
            novelStore.noteSavedPagesChanged(for: item)
            cardDidChange()
            return "「\(item.title)」の保存ページを削除しました。続き位置と総数は残っています。"
        }
    }

    private func prefetchProgressText(for item: LinkItem) -> String? {
        guard let progress = novelPrefetch.progress[item.id] else { return nil }
        return "\(progress.done)/\(progress.total)"
    }

    private func stopChecking(_ item: LinkItem) {
        stoppedCheckIDs.insert(item.id)
        novelPrefetch.cancel(item.id)
        browserSession.cancelCheck(item.id)
    }

    private func stopAllChecking() {
        stoppedCheckIDs.formUnion(browserSession.checkingIDs)
        novelPrefetch.cancelAll()
        for id in Array(browserSession.checkingIDs) {
            browserSession.cancelCheck(id)
        }
    }

    private func prefetchEligible(
        _ item: LinkItem,
        context: NovelPrefetchContext
    ) -> Bool {
        guard novelStore.isNovel(item),
              novelStore.domainSettings(for: item)
                .prefetchCount(for: context) > 0
        else { return false }
        let timing = store.effectiveTiming(for: item, global: globalCheckTiming)
        switch timing {
        case .always: return true
        case .wifiOnly: return browserSession.isWiFi
        case .cache, .manual: return false
        }
    }

    private func timingLabel(for item: LinkItem) -> String {
        if item.isUpdateExcludedSite { return "更新対象外" }
        return store.effectiveTiming(for: item, global: globalCheckTiming).label
    }

    private func pullToRefresh() async {
        requestCheckAll()
        // Keep the pull indicator until the access prompt is answered and
        // checks finish. Ending while the prompt is up can leave the
        // indicator spinning when there turns out to be nothing to check.
        // Time spent waiting for the prompt does not count toward the cap.
        var waited = 0
        while showingCheckAllAccessPrompt || !browserSession.checkingIDs.isEmpty {
            if !showingCheckAllAccessPrompt {
                waited += 1
                if waited > 200 { break }
            }
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                break
            }
        }
    }

    private func requestCheckAll() {
        browserSession.refreshWiFiJudgement()
        pendingCheckAllIDs = nil
        let candidates = visibleItems
        let timings = store.effectiveTimings(
            for: candidates, global: globalCheckTiming)
        let hasWiFiOnly = candidates.contains {
            !$0.isUpdateExcludedSite && timings[$0.id] == .wifiOnly
        }
        if hasWiFiOnly && !browserSession.isWiFi {
            showingCheckAllAccessPrompt = true
        } else {
            performCheckAll(includeWiFiOnly: true)
        }
    }

    private func requestCheckUncheckedToday() {
        browserSession.refreshWiFiJudgement()
        let targets = uncheckedTodayItems
        guard !targets.isEmpty else { return }
        pendingCheckAllIDs = Set(targets.map(\.id))
        let timings = store.effectiveTimings(
            for: targets, global: globalCheckTiming)
        let hasWiFiOnly = targets.contains {
            timings[$0.id] == .wifiOnly
        }
        if hasWiFiOnly && !browserSession.isWiFi {
            showingCheckAllAccessPrompt = true
        } else {
            performCheckAll(includeWiFiOnly: true)
        }
    }

    private func performCheckAll(includeWiFiOnly: Bool) {
        guard checkAllIDs.isEmpty else { return }
        let baseItems = pendingCheckAllIDs.map { ids in store.items.filter { ids.contains($0.id) } } ?? visibleItems
        pendingCheckAllIDs = nil
        let eligible = baseItems.filter { !$0.isUpdateExcludedSite }
        let timings = store.effectiveTimings(
            for: eligible, global: globalCheckTiming)
        let targets = eligible.filter { item in
            includeWiFiOnly || timings[item.id] != .wifiOnly
        }
        let skipped = eligible.count - targets.count
        beginCheckBatch(
            targets: targets, skippedCount: skipped, manual: true)
    }

    private func expectedPrefetchEpisodes(
        _ items: [LinkItem],
        context: NovelPrefetchContext
    ) -> Int {
        items.filter {
            prefetchEligible($0, context: context)
        }.reduce(0) {
            $0 + max(0, novelStore.domainSettings(for: $1)
                .prefetchCount(for: context))
        }
    }

    private func refreshCheckBatchProgress() {
        guard let progressID = checkBatchProgressID else { return }
        let siteDone: Int
        if checkBatchPrefetchStarted {
            siteDone = checkBatchItems.count
        } else {
            let checking = browserSession.checkingIDs
                .intersection(checkAllIDs).count
            siteDone = max(
                checkBatchSiteDonePeak,
                checkBatchItems.count
                    - checkBatchQueue.count - checking)
        }
        checkBatchSiteDonePeak = max(
            checkBatchSiteDonePeak, siteDone)
        UpdateProgressCenter.shared.update(
            progressID,
            completed: siteDone
                + checkBatchEpisodeDone.values.reduce(0, +),
            total: checkBatchItems.count
                + checkBatchExpectedEpisodes)
    }

    private func refreshIndividualProgress(_ itemID: UUID) {
        guard let progressID = individualProgressIDs[itemID]
        else { return }
        UpdateProgressCenter.shared.update(
            progressID,
            completed: individualEpisodeDone[itemID] ?? 0,
            total: 1 + (individualExpectedEpisodes[itemID] ?? 0))
    }

    /// One update = site checks, then prefetch, then one
    /// re-notification at the very end (finishCheckBatch).
    /// Screen parameters cap how many checks run at once and
    /// how long the whole update may take.
    private func beginCheckBatch(
        targets: [LinkItem], skippedCount: Int, manual: Bool
    ) {
        let parameters = TimeoutSettingsStore.parameters(for: .screen)
        checkBatchGeneration += 1
        let generation = checkBatchGeneration
        checkBatchItems = targets
        checkBatchQueue = targets
        checkBatchDeadline = Date().addingTimeInterval(
            TimeInterval(parameters.overallSeconds))
        checkBatchPrefetchStarted = false
        checkBatchManual = manual
        prefetchBodyFailureIDs.subtract(targets.map(\.id))
        checkAllIDs = Set(targets.map(\.id))
        checkBatchTargetCount = targets.count + skippedCount
        checkBatchSkippedCount = skippedCount
        checkBatchSuccessIDs = []
        checkBatchFreshIDs = []
        checkBatchCacheIDs = []
        successfulCheckIDs.subtract(checkAllIDs)
        checkBatchExpectedEpisodes =
            expectedPrefetchEpisodes(
                targets, context: .bulk)
        checkBatchEpisodeDone = [:]
        checkBatchSiteDonePeak = 0
        checkBatchProgressID = targets.isEmpty ? nil
            : UpdateProgressCenter.shared.begin(
                total: targets.count
                    + checkBatchExpectedEpisodes)
        PageDiagnostic.record(
            "一括開始 種別=サイト更新 機会=\(manual ? "手動" : "自動")"
                + " 対象=\(targets.count) 見送り=\(skippedCount)")
        if targets.isEmpty {
            finishCheckBatch()
            return
        }
        startQueuedChecks()
        Task { @MainActor in
            try? await Task.sleep(
                for: .seconds(parameters.overallSeconds))
            guard checkBatchGeneration == generation,
                  !checkAllIDs.isEmpty else { return }
            // Overall limit reached: drop what has not started
            // and stop the rest; the next update retries them.
            checkBatchSkippedCount += checkBatchQueue.count
            checkBatchQueue = []
            for id in Array(browserSession.checkingIDs
                .intersection(checkAllIDs)) {
                stoppedCheckIDs.insert(id)
                novelPrefetch.cancel(id)
                browserSession.cancelCheck(id)
            }
            refreshCheckBatchProgress()
            if browserSession.checkingIDs.isDisjoint(with: checkAllIDs) {
                finishCheckBatch()
            }
        }
    }

    private func startQueuedChecks() {
        let parameters = TimeoutSettingsStore.parameters(for: .screen)
        if let checkBatchDeadline, Date() >= checkBatchDeadline {
            checkBatchSkippedCount += checkBatchQueue.count
            checkBatchQueue = []
            return
        }
        while !checkBatchQueue.isEmpty,
              browserSession.checkingIDs.intersection(checkAllIDs).count
                < max(1, parameters.parallelCount) {
            let item = checkBatchQueue.removeFirst()
            performCheck(
                item, individual: false, manual: checkBatchManual)
        }
        refreshCheckBatchProgress()
    }

    private func finishCheckBatch() {
        // A site whose prefetch opened a page but could
        // not keep it as the saved body (save failed /
        // login screen) counts as failed, not as fetched.
        let bodyFailed = prefetchBodyFailureIDs
            .intersection(checkAllIDs)
        let fresh = checkBatchFreshIDs
            .intersection(checkAllIDs)
            .subtracting(bodyFailed).count
        let cache = checkBatchCacheIDs
            .intersection(checkAllIDs)
            .subtracting(bodyFailed).count
        let failed = max(0, checkAllIDs.count - fresh - cache)
        prefetchBodyFailureIDs.subtract(checkAllIDs)
        if checkBatchTargetCount > 0 {
            PageDiagnostic.record(
                "一括終了 種別=サイト更新 機会=\(checkBatchManual ? "手動" : "自動")"
                    + " 対象=\(checkBatchTargetCount) 新規=\(fresh)"
                    + " キャッシュ=\(cache) 失敗=\(failed)"
                    + " 見送り=\(checkBatchSkippedCount)")
            showCheckResult("更新 対象\(checkBatchTargetCount)・新規取得\(fresh)・キャッシュ\(cache)・失敗\(failed)・見送り\(checkBatchSkippedCount)")
        }
        successfulCheckIDs.subtract(checkAllIDs)
        if let progressID = checkBatchProgressID {
            UpdateProgressCenter.shared.finish(progressID)
        }
        checkBatchProgressID = nil
        checkBatchExpectedEpisodes = 0
        checkBatchEpisodeDone = [:]
        checkBatchSiteDonePeak = 0
        checkAllIDs = []
        checkBatchItems = []
        checkBatchQueue = []
        checkBatchDeadline = nil
        checkBatchPrefetchStarted = false
        checkBatchTargetCount = 0
        checkBatchSkippedCount = 0
        checkBatchSuccessIDs = []
        checkBatchFreshIDs = []
        checkBatchCacheIDs = []
        Task { await updateWebsiteDataSize() }
        // The update (site checks + prefetch) is over: one
        // re-notification for everything it changed.
        cardDidChange()
    }

    /// The one entrance for turning health steps on or
    /// off: the settings toggle, the initial state after
    /// a new install / settings reset, and a restore whose
    /// file carries no health settings. Turning on asks
    /// for permission inside `setEnabled`, which also
    /// fills in the activation day and segments; a denied
    /// read stays on with 取得できません, and a signing
    /// without the entitlement stays off with its reason.
    private func applyHealthStepsEnabled(_ on: Bool) {
        Task {
            let messages = await healthSteps.setEnabled(
                on, points: rewardPoints,
                boundary: DayBoundary(
                    minutes: taskStore.dayBoundaryMinutes))
            publishWidgetSnapshot()
            publishWatchSnapshot()
            if !messages.isEmpty {
                showCheckResult(messages.joined(separator: " "))
            }
        }
    }

    private func requestHealthStepsPermission() {
        Task {
            let messages =
                await healthSteps.requestPermissionAndCheck(
                    points: rewardPoints,
                    boundary: DayBoundary(
                        minutes: taskStore.dayBoundaryMinutes))
            publishWidgetSnapshot()
            publishWatchSnapshot()
            if !messages.isEmpty {
                showCheckResult(messages.joined(separator: " "))
            }
        }
    }

    /// First-screen activation of the new-install initial
    /// state, once. While the restore entrance is still
    /// open (settings showing, or the pending settings
    /// open from the startup screen) it waits: a backup
    /// carrying health settings must not ask, and one
    /// without them activates after the restore instead.
    private func activateInitialHealthStepsIfNeeded() {
        guard HealthStepsStore.isInitialActivationPending,
              !showingSettings,
              !appLockGate.isLocked,
              !UserDefaults.standard.bool(
                forKey: "pocketLink.pendingOpenSettings")
        else { return }
        HealthStepsStore.clearInitialActivationPending()
        applyHealthStepsEnabled(true)
    }

    private func checkHealthSteps() {
        // Off means no check and nothing new to share; the
        // foreground refresh already publishes the surfaces.
        guard healthSteps.state.enabled else { return }
        Task {
            let messages = await healthSteps.check(
                points: rewardPoints,
                boundary: DayBoundary(minutes: taskStore.dayBoundaryMinutes))
            // Share the checked result with the steps widget and
            // Watch complication. This is the only refresh path:
            // HealthKit is never monitored continuously.
            publishWidgetSnapshot()
            publishWatchSnapshot()
            if !messages.isEmpty { showCheckResult(messages.joined(separator: " ")) }
        }
    }

    private func checkWeatherTasks(force: Bool = false, askLocationPermission: Bool = false) {
        Task {
            let messages = await weatherTasks.check(
                boundary: DayBoundary(minutes: taskStore.dayBoundaryMinutes),
                force: force,
                askLocationPermission: askLocationPermission
            ) { kind, logicalDay, memo, title in
                createWeatherTask(kind: kind, logicalDay: logicalDay, memo: memo, title: title)
            }
            if !messages.isEmpty {
                updateBadge()
                refreshNotifications()
                publishWidgetSnapshot()
                publishWatchSnapshot()
                showCheckResult(messages.joined(separator: " "))
            }
        }
    }

    /// Creates today's one-off weather task through the shared
    /// creator, so the foreground and day-rollover checks make
    /// exactly the same task.
    private func createWeatherTask(kind: WeatherTaskKind, logicalDay: Date, memo: String, title: String) -> Bool {
        WeatherTaskCreator.create(
            kind: kind, logicalDay: logicalDay, memo: memo, title: title,
            linkStore: store, taskStore: taskStore, weather: weatherTasks)
    }

    private func showCheckResult(_ text: String) {
        checkResultText = text
        let token = UUID()
        checkResultToken = token
        Task {
            try? await Task.sleep(for: .seconds(5))
            if checkResultToken == token { checkResultText = nil }
        }
    }

    private func openPendingLinkIfNeeded() {
        guard let string = UserDefaults.standard.string(forKey: "pocketLink.pendingOpenLinkID") else { return }
        guard let id = UUID(uuidString: string),
              let item = store.items.first(where: { $0.id == id }) else {
            // Destination gone: keep the notification.
            forgetTappedNotification()
            return
        }
        UserDefaults.standard.removeObject(forKey: "pocketLink.pendingOpenLinkID")
        open(item)
        removeTappedDeliveredNotification()
    }

    private func exactReminderDuplicate(_ imported: ReminderItem, backupLinks: [LinkItem]?) -> Bool {
        func linkedURL(_ item: ReminderItem, links: [LinkItem]?) -> String? {
            guard let linkID = item.linkID else { return nil }
            if let url = links?.first(where: { $0.id == linkID })?.urlString { return url }
            return store.items.first(where: { $0.id == linkID })?.urlString
        }
        return reminderStore.items.contains { existing in
            existing.message == imported.message
                && existing.hour == imported.hour
                && existing.minute == imported.minute
                && existing.schedule == imported.schedule
                && existing.condition == imported.condition
                && existing.isEnabled == imported.isEnabled
                && linkedURL(existing, links: nil) == linkedURL(imported, links: backupLinks)
        }
    }

    private func importPreview(for backup: PendingBackup) -> ImportPreview {
        var preview = ImportPreview()
        if let links = backup.links {
            var seen = Set(store.allRegistrations.map {
                SameURLSiteGroup.key(for: $0) ?? $0.urlString
            })
            var additions = 0
            for item in links
            where !seen.contains(
                SameURLSiteGroup.key(for: item) ?? item.urlString) {
                seen.insert(
                    SameURLSiteGroup.key(for: item) ?? item.urlString)
                additions += 1
            }
            let duplicates = links.count - additions
            var replaceSeen = Set<String>()
            var replaceCount = 0
            for item in links
            where !replaceSeen.contains(
                SameURLSiteGroup.key(for: item) ?? item.urlString) {
                replaceSeen.insert(
                    SameURLSiteGroup.key(for: item) ?? item.urlString)
                replaceCount += 1
            }
            preview.linkText = "ファイル内 \(links.count)件・追加 \(additions)件・重複 \(duplicates)件・追加後 \(store.items.count + additions)件／置換後 \(replaceCount)件"
            if let pending = backup.deletionPendingLinks,
               !pending.isEmpty {
                let expired = pending.filter {
                    ($0.deletionPendingAt ?? .distantFuture) <= Date()
                }.count
                preview.linkText! += "・削除待ち \(pending.count)件"
                if expired > 0 {
                    preview.linkText! += "（期限切れの削除保留 \(expired)件は、リストア直後に削除が確定します）"
                }
            }
            if let deletedTags = backup.settings?.deletedTags,
               !deletedTags.isEmpty {
                preview.linkText! += "・削除済みタグ \(deletedTags.count)件"
            }
            if let manifest = backup.savedPagesManifest,
               manifest.includesSavedPages {
                preview.linkText! += "・保存ページ \(manifest.pages.count)件"
            }
            if let pending = backup.pendingSavedPages {
                preview.linkText! += "・保存待ち \(pending.count)件"
            }
        } else if backup.settings != nil {
            preview.linkText = "タグ \(backup.settings?.categories?.count ?? 0)件（リンクは含まれていません）"
            if let pending = backup.pendingSavedPages {
                preview.linkText! += "・保存待ち \(pending.count)件"
            }
        } else if let pending = backup.pendingSavedPages {
            preview.linkText = "保存待ち \(pending.count)件"
        }
        if let tasks = backup.settings?.tasks {
            preview.taskText = "タスク \(tasks.definitions.count)件・回 \(tasks.occurrences.count)件・テンプレート \(tasks.templates?.count ?? 0)件・追加後 \(taskStore.definitions.count + tasks.definitions.count)件／置換後 \(tasks.definitions.count)件"
            if let deleted = tasks.definitionArchive?
                .deletedDefinitions, !deleted.isEmpty {
                preview.taskText! += "・削除済み \(deleted.count)件"
            }
            if let versions = tasks.definitionArchive?.versions,
               !versions.isEmpty {
                preview.taskText! += "・表示用コピー \(versions.count)件"
            }
        }
        if let settings = backup.settings {
            let rules = settings.notifications?.rules ?? []
            let ruleDuplicates = rules.filter { imported in
                notificationStore.rules.contains { existing in
                    var a = existing
                    var b = imported
                    a.id = b.id
                    return a == b
                }
            }.count
            let reminders = settings.reminders ?? []
            let reminderDuplicates = reminders.filter {
                exactReminderDuplicate($0, backupLinks: backup.links)
            }.count
            let timeSignals = settings.notifications?.timeSignals
            let timeSignalDuplicates = (timeSignals ?? []).filter {
                imported in
                notificationStore.timeSignals.contains { existing in
                    var a = existing
                    a.id = imported.id
                    return a == imported
                }
            }.count
            let timeSignalText = timeSignals.map {
                "時報 \($0.count)件（重複 \(timeSignalDuplicates)件）"
            } ?? "時報は含まれていません（今の時報を残します）"
            if settings.notifications?.rules == nil {
                preview.notificationText = "リマインダー \(reminders.count)件（重複 \(reminderDuplicates)件）・\(timeSignalText)・未完了通知ルールは含まれていません"
            } else {
                preview.notificationText = "未完了通知 \(rules.count)件（重複 \(ruleDuplicates)件）・リマインダー \(reminders.count)件（重複 \(reminderDuplicates)件）・\(timeSignalText)・置換後 未完了通知 \(rules.count)件／リマインダー \(reminders.count)件"
                    + (timeSignals.map {
                        "／時報 \($0.count)件"
                    } ?? "")
            }
            let progress = settings.novelProgress ?? [:]
            let episodes = settings.novelEpisodeLists ?? [:]
            let currentByURL = Dictionary(store.items.map { ($0.urlString, $0.id.uuidString) }, uniquingKeysWith: { first, _ in first })
            let backupByID = Dictionary((backup.links ?? []).map { ($0.id.uuidString, $0.urlString) }, uniquingKeysWith: { first, _ in first })
            let conflicts = progress.keys.filter { key in
                let mapped = backupByID[key].flatMap { currentByURL[$0] } ?? key
                return novelStore.progressByItem[mapped] != nil
            }.count
            preview.novelText = "続き位置 \(progress.count)件（同じサイト \(conflicts)件）・話一覧 \(episodes.count)件"
            if settings.appearance != nil || settings.behavior != nil {
                preview.appearanceText = "見た目・キャラクター・背景画像・アイコン・動作設定を含みます"
            } else {
                preview.appearanceText = "見た目・動作設定はファイルに無いため、今のものを残します（ポイント・解放も初期状態にしません）"
            }
        }
        if backup.dayRecords != nil || backup.doneHistory != nil
            || backup.pomodoroRecords != nil
            || backup.siteStorage != nil || backup.cookies != nil {
            let records = backup.dayRecords ?? [:]
            let conflicts = records.keys.filter { dayRecords[$0] != nil }.count
            let noteCount = records.values.filter(\.hasDailyNote).count
            let photoCount = backup.dailyNotePhotoDataByDayKey?.count ?? 0
            let cookieText = backup.cookies.map {
                "・Cookie \($0.count)件（ログイン状態）"
            } ?? ""
            preview.recordText = "記録 \(records.count)日分（同じ日 \(conflicts)日）・一言 \(noteCount)日分・写真 \(photoCount)枚・済み履歴 \(backup.doneHistory?.count ?? 0)件・ポモドーロ記録 \(backup.pomodoroRecords?.count ?? 0)件・サイト記録 \(backup.siteStorage?.count ?? 0)サイト分\(cookieText)・統合後 \(Set(dayRecords.keys).union(records.keys).count)日分／置換後 \(records.count)日分"
        }
        return preview
    }

    /// Points and theme at their initial state: no balance, no
    /// unlocks, automatic theme. A fresh install starts with
    /// the current season as its free theme.
    private func resetPointsForImport() {
        let seasonID = SeasonalThemeCatalog.seasonID(for: Date())
        rewardPoints.importState(PointsBackupState(
            balance: 0,
            unlockedIDs: [],
            awardedKeys: [],
            activatedAt: Date(),
            themeMode: "auto",
            selectedThemeID: seasonID,
            initialFreeThemeID: seasonID,
            specialBackgroundID: "standard",
            unlockPriceVersion: 1))
    }

    private func resetWidgetDefaultsForImport() {
        let defaults = PhoneWidgetDefaults.initial
        widgetTag = defaults.tag
        widgetScopeRaw = defaults.scope
        widgetIncludeOptional = defaults.includeOptional
        widgetBackgroundRaw = defaults.background
        widgetShowCharacter = defaults.showCharacter
        widgetShowRowBackground = defaults.showRowBackground
            ?? AppSettings.defaultBool(.widgetShowRowBackground)
        widgetHomeActionModeRaw = defaults.homeActionMode
        widgetLockActionModeRaw = defaults.lockActionMode
        widgetFontSizeRaw = defaults.fontSize
        widgetTextColorRaw = defaults.textColor
    }

    private func resetWidgetPhotoForImport() {
        var settings = SurfacePhotoSettings()
        settings.version = widgetPhotoSettings.version + 1
        widgetPhotoSettings = settings
        SurfacePhotoLocalStore.remove(.widget)
    }

    private func resetLiveActivityPhotoForImport() {
        var settings = SurfacePhotoSettings()
        settings.version = liveActivityPhotoSettings.version + 1
        liveActivityPhotoSettings = settings
        SurfacePhotoLocalStore.remove(.liveActivity)
    }

    /// Add-mode restore: a backup tag whose name already
    /// exists here as the other kind (通常 / タスク) is
    /// never silently converted. Each collision asks for
    /// the imported side's new name, one at a time;
    /// cancelling imports that side tagless.
    private func beginImport(_ backup: PendingBackup,
                             options: ImportOptions) {
        guard options.links == .add || options.tasks == .add,
              let settings = backup.settings else {
            finishImport(backup, options: options)
            return
        }
        let currentTaskTags = Set(store.categories.filter {
            taskStore.isTaskTag($0)
        })
        let currentNormalTags = Set(store.categories).subtracting(
            currentTaskTags)
        var backupTaskTags = Set(
            (settings.tasks?.tagKinds ?? [:])
                .filter { $0.value == .task }.keys)
        backupTaskTags.formUnion(
            (settings.tasks?.definitions ?? []).map(\.tag))
        backupTaskTags.formUnion(
            (settings.tasks?.templates ?? []).map(\.tag))
        backupTaskTags.formUnion(
            (settings.deletedTags ?? [])
                .filter { $0.kind == .task }.map(\.name))
        var backupNormalTags = Set(settings.categories ?? [])
            .subtracting(backupTaskTags)
        backupNormalTags.formUnion(
            (backup.links ?? []).flatMap(\.tagNames))
        backupNormalTags.formUnion(
            (backup.deletionPendingLinks ?? []).flatMap(\.tagNames))
        backupNormalTags.formUnion(
            (settings.deletedTags ?? [])
                .filter { $0.kind == .normal }.map(\.name))
        var collisions: [(name: String, isTask: Bool)] = []
        if options.tasks == .add {
            for name in backupTaskTags.sorted()
            where currentNormalTags.contains(name) {
                collisions.append((name, true))
            }
        }
        if options.links == .add {
            for name in backupNormalTags.sorted()
            where currentTaskTags.contains(name) {
                collisions.append((name, false))
            }
        }
        var backup = backup
        applyDeletedTagPendingRule(&backup, options: options)
        guard !collisions.isEmpty else {
            finishImport(backup, options: options)
            return
        }
        collisionImportBackup = backup
        collisionImportOptions = options
        tagCollisions = collisions
        tagCollisionNewName = ""
    }

    /// Add mode, backup carries a tag as deleted while the
    /// same name is active here: the current tag stays,
    /// past occurrences keep the name they had, and
    /// unfinished occurrences from today on import
    /// tagless instead of joining the current tag.
    private func applyDeletedTagPendingRule(
        _ backup: inout PendingBackup, options: ImportOptions
    ) {
        guard options.tasks == .add,
              var settings = backup.settings,
              var tasks = settings.tasks else { return }
        let names = Set((settings.deletedTags ?? []).map(\.name))
            .intersection(Set(store.categories))
        guard !names.isEmpty else { return }
        let logicalToday = DayBoundary.current.logicalDate(for: Date())
        let frozenTagByVersion = Dictionary(
            uniqueKeysWithValues:
                (tasks.definitionArchive?.versions ?? [])
                    .map { ($0.id, $0.tagName) })
        tasks.definitions = tasks.definitions.map {
            var definition = $0
            if names.contains(definition.tag) {
                definition.tag = ""
            }
            return definition
        }
        tasks.templates = tasks.templates?.map {
            var template = $0
            if names.contains(template.tag) { template.tag = "" }
            return template
        }
        tasks.occurrences = tasks.occurrences.map {
            var occurrence = $0
            guard occurrence.status == .pending,
                  occurrence.effectiveDay >= logicalToday
            else { return occurrence }
            if let override = occurrence.overrideTag,
               names.contains(override) {
                occurrence.overrideTag = ""
            } else if occurrence.overrideTag == nil,
                      let versionID = occurrence.frozenVersionID,
                      let frozenTag = frozenTagByVersion[versionID],
                      names.contains(frozenTag) {
                occurrence.overrideTag = ""
            }
            return occurrence
        }
        settings.tasks = tasks
        backup.settings = settings
    }

    private func resolveTagCollision(newName: String?) {
        guard var backup = collisionImportBackup,
              let options = collisionImportOptions,
              let collision = tagCollisions.first else { return }
        let trimmed = newName?.trimmingCharacters(
            in: .whitespacesAndNewlines) ?? ""
        if newName != nil {
            guard !trimmed.isEmpty, trimmed != "すべて",
                  trimmed != "なし",
                  !store.categories.contains(trimmed),
                  !tagCollisions.dropFirst().contains(
                      where: { $0.name == trimmed }) else {
                message = "「\(trimmed)」は使えません。別の名前を入力してください。"
                tagCollisionNewName = ""
                // Re-present the same question.
                let queue = tagCollisions
                tagCollisions = []
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + 0.35) {
                    tagCollisions = queue
                }
                return
            }
        }
        applyImportedTagRename(
            &backup, old: collision.name,
            new: newName == nil ? "" : trimmed,
            isTask: collision.isTask)
        collisionImportBackup = backup
        tagCollisions.removeFirst()
        tagCollisionNewName = ""
        if tagCollisions.isEmpty {
            collisionImportBackup = nil
            collisionImportOptions = nil
            DispatchQueue.main.asyncAfter(
                deadline: .now() + 0.35) {
                finishImport(backup, options: options)
            }
        }
    }

    /// Renames one imported tag everywhere it appears in
    /// the backup copy, on its own side only. An empty new
    /// name makes that side tagless. The current tag of
    /// the other kind is never touched.
    private func applyImportedTagRename(
        _ backup: inout PendingBackup,
        old: String, new: String, isTask: Bool
    ) {
        func renamed(_ value: String) -> String {
            value == old ? new : value
        }
        func renameKeys<V>(_ dict: [String: V]?) -> [String: V]? {
            guard let dict else { return nil }
            var result: [String: V] = [:]
            for (key, value) in dict {
                let key = renamed(key)
                if !key.isEmpty { result[key] = value }
            }
            return result
        }
        if !isTask {
            func renameLinks(_ links: [LinkItem]?) -> [LinkItem]? {
                links?.map { item in
                    var item = item
                    var tags: [String] = []
                    for tag in item.tagNames {
                        let value = renamed(tag)
                        if !value.isEmpty, !tags.contains(value) {
                            tags.append(value)
                        }
                    }
                    item.tags = tags
                    item.category = tags.first
                    return item
                }
            }
            backup.links = renameLinks(backup.links)
            backup.deletionPendingLinks = renameLinks(
                backup.deletionPendingLinks)
        }
        guard var settings = backup.settings else { return }
        settings.categories = settings.categories.flatMap {
            categories -> [String]? in
            var result: [String] = []
            for category in categories {
                let value = renamed(category)
                if !value.isEmpty, !result.contains(value) {
                    result.append(value)
                }
            }
            return result
        }
        settings.tagColors = renameKeys(settings.tagColors)
        settings.hiddenFromTagBarTags =
            settings.hiddenFromTagBarTags.map {
                Array(Set($0.map(renamed).filter { !$0.isEmpty }))
            }
        settings.excludedFromAllTags =
            settings.excludedFromAllTags.map {
                Array(Set($0.map(renamed).filter { !$0.isEmpty }))
            }
        settings.tagDisplayOrder = settings.tagDisplayOrder.map {
            $0.map(renamed).filter { !$0.isEmpty }
        }
        settings.badgeWeekdaysByTag =
            renameKeys(settings.badgeWeekdaysByTag)
        settings.badgeDaySelectionsByTag =
            renameKeys(settings.badgeDaySelectionsByTag)
        if settings.initialCategory == old {
            settings.initialCategory = new.isEmpty ? "すべて" : new
        }
        if settings.badgeTarget == old {
            settings.badgeTarget = new.isEmpty ? "すべて" : new
        }
        settings.badgeTargetsByWeekday =
            settings.badgeTargetsByWeekday.map {
                $0.mapValues(renamed)
            }
        if var notifications = settings.notifications {
            notifications.rules = notifications.rules?.map { rule in
                var rule = rule
                if rule.tag == old {
                    rule.tag = new.isEmpty ? nil : new
                }
                return rule
            }
            settings.notifications = notifications
        }
        settings.deletedTags = settings.deletedTags?.compactMap {
            tag in
            guard tag.name == old,
                  (tag.kind == .task) == isTask else { return tag }
            if new.isEmpty { return nil }
            var tag = tag
            tag.name = new
            return tag
        }
        if isTask, var tasks = settings.tasks {
            tasks.tagKinds = renameKeys(tasks.tagKinds) ?? [:]
            tasks.definitions = tasks.definitions.map {
                var definition = $0
                definition.tag = renamed(definition.tag)
                return definition
            }
            tasks.occurrences = tasks.occurrences.map {
                var occurrence = $0
                if occurrence.overrideTag == old {
                    occurrence.overrideTag =
                        new.isEmpty ? "" : new
                }
                return occurrence
            }
            tasks.templates = tasks.templates?.map {
                var template = $0
                template.tag = renamed(template.tag)
                return template
            }
            if var archive = tasks.definitionArchive {
                archive.deletedDefinitions =
                    archive.deletedDefinitions.map {
                        var definition = $0
                        definition.tag = renamed(definition.tag)
                        return definition
                    }
                archive.versions = archive.versions.map {
                    var version = $0
                    version.tagName = renamed(version.tagName)
                    version.definition.tag =
                        renamed(version.definition.tag)
                    return version
                }
                tasks.definitionArchive = archive
            }
            settings.tasks = tasks
        }
        backup.settings = settings
    }

    private func finishImport(_ backup: PendingBackup, options: ImportOptions) {
        // Saved pages follow the links choice: 置換 swaps
        // the held pages for the backup's, 追加 adds only
        // pages the destination site does not have yet, and
        // 読み込まない leaves them alone. They are extracted
        // and verified (catalogue, sizes, CRCs) before
        // anything is changed, so a broken ZIP abandons the
        // whole restore with current data untouched. A
        // backup without saved pages (JSON, or a ZIP whose
        // catalogue says none) never touches them: pages
        // are extracted only when the catalogue's
        // `includesSavedPages` is set, so a catalogue
        // carrying only 保存待ち cannot clear them.
        // 保存待ち itself follows the links choice too
        // (applied below, after the links): 置換 takes the
        // recorded list as written and keeps the current
        // queue when none was recorded, 追加 adds only
        // what is missing, 読み込まない leaves it alone.
        var stagedSavedPages: [(
            page: SavedPageBackupManifest.Page,
            staged: BackupArchiveFile.StagedSavedPage)]?
        var savedPagesStagingDirectory: URL?
        defer {
            if let savedPagesStagingDirectory {
                try? FileManager.default.removeItem(
                    at: savedPagesStagingDirectory)
            }
            if let url = backup.savedPagesArchiveURL {
                try? FileManager.default.removeItem(at: url)
            }
        }
        if let manifest = backup.savedPagesManifest,
           manifest.includesSavedPages,
           backup.links != nil, options.links != .skip {
            guard let archiveURL = backup.savedPagesArchiveURL
            else {
                message = "リストアできませんでした。バックアップのZIP／JSONファイルを選んでください。"
                return
            }
            let staging = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "saved-pages-restore-\(UUID().uuidString)",
                    isDirectory: true)
            do {
                let staged = try BackupArchiveFile
                    .extractSavedPages(
                        zipURL: archiveURL, manifest: manifest,
                        to: staging)
                stagedSavedPages = Array(
                    zip(manifest.pages, staged))
                savedPagesStagingDirectory = staging
            } catch {
                try? FileManager.default.removeItem(at: staging)
                message = "リストアできませんでした。バックアップのZIP／JSONファイルを選んでください。"
                return
            }
        }
        let settings = backup.settings
        // Notices shown with the completion message (a
        // restored backup folder that could not be opened).
        var restoreNotices: [String] = []
        // Cookies to restore, held until the completion
        // message is set below: the import is asynchronous,
        // and its result notice is added to that message,
        // so it must not race the synchronous assignment.
        var cookieRestore: (cookies: [BackupCookie],
                            replace: Bool)?
        // Weather / health states the backup carries as on:
        // checked once after the restore, without asking
        // for any permission.
        var checkWeatherAfterRestore = false
        var checkHealthAfterRestore = false
        // No health settings in the file: the initial
        // state was imported, and it is turned on (asking
        // for permission) after the restore. A file that
        // carries health settings never asks by itself.
        var activateHealthAfterRestore = false
        // The user confirmed this restore, so it replaces
        // centre data even where the startup check had
        // protected an unreadable unit, and the whole centre
        // data write runs in one transaction: a failed write
        // does not leave sites, tasks and records half
        // replaced. Settings in UserDefaults keep their
        // existing behaviour outside the transaction.
        pendingUndo = nil
        undoToken = UUID()
        StartupGuard.clearProtectedUnits()
        CoreDatabase.beginRestoreTransaction()
        defer { CoreDatabase.endRestoreTransaction() }
        // Tags the backup carries as deleted must not be
        // revived by the "ensure this tag exists" steps
        // below (task definitions under a deleted tag keep
        // the tag name without making the tag active again).
        let deletedTagNames: Set<String> =
            options.links == .skip
            ? []
            : Set((settings?.deletedTags ?? []).map(\.name))
        // Tags that already exist before this restore: adding
        // never overwrites their target days or on/off switch,
        // including a tag with no entry of its own (off, or
        // counting through すべて).
        let existingTagNames = Set(store.categories + ["すべて", "なし"])
        loadDayRecords()
        // Imported done items are not new completions: no praise.
        previousDoneIDs = nil
        previousCompletedTaskIDs = nil

        // Map backup link IDs to current link IDs by URL, for novel
        // progress and reminder link references after a merge.
        var linkIDMap: [String: String] = [:]
        if let links = backup.links {
            let currentByURL = Dictionary(
                store.allRegistrations.map {
                    (SameURLSiteGroup.key(for: $0) ?? $0.urlString,
                     $0.id.uuidString)
                }, uniquingKeysWith: { first, _ in first })
            var firstIDByURL: [String: String] = [:]
            for item in links {
                let key = SameURLSiteGroup.key(for: item)
                    ?? item.urlString
                if options.links == .replace {
                    if let firstID = firstIDByURL[key] {
                        linkIDMap[item.id.uuidString] = firstID
                    } else {
                        firstIDByURL[key] = item.id.uuidString
                        linkIDMap[item.id.uuidString] = item.id.uuidString
                    }
                } else if let currentID = currentByURL[key] {
                    linkIDMap[item.id.uuidString] = currentID
                } else {
                    linkIDMap[item.id.uuidString] = item.id.uuidString
                }
            }
        }

        // Links and tags.
        if options.links != .skip {
            if let links = backup.links {
                if options.links == .replace {
                    var seenURLs = Set<String>()
                    let uniqueLinks = links.filter { seenURLs.insert(SameURLSiteGroup.key(for: $0) ?? $0.urlString).inserted }
                    // Saved pages follow the same-URL site
                    // across the replace, even when its ID
                    // changes.
                    let previousIDByURL = Dictionary(
                        store.items.map { ($0.urlString, $0.id) },
                        uniquingKeysWith: { first, _ in first })
                    store.importItems(uniqueLinks, merge: false)
                    // Only a backup that actually carries
                    // saved pages replaces them below; a
                    // catalogue without them (保存待ち
                    // only) keeps the current pages, handed
                    // to the same-URL site as here.
                    if backup.savedPagesManifest?
                        .includesSavedPages != true {
                        for item in uniqueLinks {
                            if let previousID = previousIDByURL[item.urlString],
                               previousID != item.id {
                                PageArchiveStore.transferSavedPages(
                                    from: previousID, to: item.id)
                            }
                        }
                    }
                } else {
                    store.importItems(links, merge: true)
                }
            }
            if let settings {
                if options.links == .replace {
                    // Tags not written in the file keep the
                    // current ones; a written list (empty
                    // included) replaces them as written. The
                    // link / task tags added below still join.
                    if let categories = settings.categories {
                        store.categories = categories
                    }
                    store.tagColors = settings.tagColors ?? [:]
                    store.hiddenFromTagBarTags = Set((settings.hiddenFromTagBarTags ?? [])
                        .filter { store.categories.contains($0) })
                    store.excludedFromAllTags = Set(
                        (settings.excludedFromAllTags ?? [])
                            .filter {
                                store.categories.contains($0)
                            })
                    // A single setting: missing keeps the
                    // current value, a written value applies.
                    if let hideEmpty = settings.hideEmptyTags {
                        hideEmptyTags = hideEmpty
                    }
                    if let order = settings.tagDisplayOrder {
                        saveTagDisplayOrder(order)
                    } else {
                        store.resetDisplayOrder()
                    }
                    if let weekdays = settings.badgeWeekdaysByTag {
                        badgeWeekdaysByTag = Dictionary(uniqueKeysWithValues: weekdays.map { ($0.key, Set($0.value)) })
                    } else {
                        badgeWeekdaysByTagRaw = ""
                    }
                    if let selections = settings.badgeDaySelectionsByTag {
                        badgeDaySelectionsByTag = selections
                    } else {
                        // Older backup: weekday settings keep their
                        // exact legacy meaning via derivation.
                        badgeDaySelectionsByTagRaw = ""
                    }
                    // Older backup: no registered periods,
                    // and 通常の日 / 休みの日 only. The
                    // destination identifier never travels,
                    // so a restored style starts with no
                    // destination (休みの日 takes the one
                    // chosen on the restore screen, applied
                    // with the behaviour settings below).
                    DayStyleStore.saveAll(
                        (settings.dayStyles ?? []).map { style in
                            var style = style
                            style.calendarDestinationID = ""
                            if style.id == "rest",
                               !options.appearanceAndBehavior {
                                // Behaviour settings are not
                                // applied, so 休みの日 keeps
                                // this device's destination and
                                // title instead of the file's.
                                style.calendarDestinationID =
                                    HolidayCalendarSettings
                                        .destinationID
                                style.calendarDestinationName =
                                    HolidayCalendarSettings
                                        .destinationName
                                style.eventTitle =
                                    HolidayCalendarSettings
                                        .eventTitle
                            }
                            return style
                        })
                    dayPeriods = settings.dayPeriodOverrides ?? []
                    DayPeriodStore.save(dayPeriods)
                    if let kinds = settings.tasks?.tagKinds {
                        for category in store.categories {
                            taskStore.setKind(kinds[category] ?? .normal, for: category)
                        }
                    }
                } else {
                    settings.categories?.forEach { store.addCategory($0) }
                    if let colors = settings.tagColors {
                        for (tag, color) in colors where store.tagColors[tag] == nil {
                            store.tagColors[tag] = color
                        }
                    }
                    if let hidden = settings.hiddenFromTagBarTags {
                        store.hiddenFromTagBarTags.formUnion(
                            hidden.filter { store.categories.contains($0) })
                    }
                    // 「すべて」 inclusion: adding never
                    // overwrites a tag that is already here;
                    // only tags newly added by this restore
                    // take the backup's value.
                    if let excluded = settings.excludedFromAllTags {
                        store.excludedFromAllTags.formUnion(
                            excluded.filter {
                                store.categories.contains($0)
                                    && !existingTagNames
                                        .contains($0)
                            })
                    }
                    // 対象がないタグを隠す is a single
                    // setting: adding never changes it.
                    if let order = settings.tagDisplayOrder {
                        var merged = tagDisplayOrder
                        for tag in order where !merged.contains(tag) { merged.append(tag) }
                        saveTagDisplayOrder(merged)
                    }
                    if let selections = settings.badgeDaySelectionsByTag {
                        var merged = badgeDaySelectionsByTag
                        for (tag, selection) in selections
                        where merged[tag] == nil
                            && !existingTagNames.contains(tag) {
                            merged[tag] = selection
                        }
                        // A new tag carried only in the legacy
                        // weekday form still joins with that
                        // meaning (no weekdays reads as off).
                        if let weekdays = settings.badgeWeekdaysByTag {
                            for (tag, days) in weekdays
                            where merged[tag] == nil
                                && !existingTagNames.contains(tag) {
                                merged[tag] = DaySelection(
                                    legacyWeekdays: Set(days))
                            }
                        }
                        badgeDaySelectionsByTag = merged
                    } else if let weekdays = settings.badgeWeekdaysByTag {
                        var merged = badgeWeekdaysByTag
                        for (tag, days) in weekdays
                        where merged[tag] == nil
                            && !existingTagNames.contains(tag) {
                            merged[tag] = Set(days)
                        }
                        badgeWeekdaysByTag = merged
                    }
                    // Adding never overwrites a style that
                    // is already here (a deleted one stays
                    // deleted); only styles the file adds
                    // join, with no calendar destination.
                    if let importedStyles = settings.dayStyles {
                        var mergedStyles = DayStyleStore.loadAll()
                        for style in importedStyles
                        where !mergedStyles.contains(
                            where: { $0.id == style.id }) {
                            var style = style
                            style.calendarDestinationID = ""
                            mergedStyles.append(style)
                        }
                        DayStyleStore.saveAll(mergedStyles)
                    }
                    if let importedPeriods = settings.dayPeriodOverrides {
                        for period in importedPeriods
                        where !dayPeriods.contains(where: { $0.id == period.id || $0.overlaps(period) }) {
                            dayPeriods.append(period)
                        }
                        dayPeriods.sort { $0.startDayKey < $1.startDayKey }
                        DayPeriodStore.save(dayPeriods)
                    }
                    if let kinds = settings.tasks?.tagKinds {
                        for (tag, kind) in kinds where kind == .task {
                            store.addCategory(tag)
                            taskStore.setKind(.task, for: tag)
                        }
                    }
                }
            }
            // No settings in the file: single settings such as
            // 対象がないタグを隠す keep their current values.
            // Ensure every imported link tag exists as a category.
            store.items.flatMap(\.tagNames).forEach { store.addCategory($0) }
            // Deletion-pending sites from the backup go back
            // to the pending list, never the visible list.
            // Replacing replaces the pending list too; adding
            // skips sites already present by URL or ID. An
            // older backup without the field leaves the
            // current pending list alone when adding, and
            // clears it when replacing links.
            if options.links == .replace {
                // Pending sites carried inside `links` itself
                // (already split out by importItems) and the
                // dedicated field both count.
                var pending = store.deletionPendingItems
                var seenURLs = Set(
                    (store.items + pending).map(\.urlString))
                var seenIDs = Set(
                    (store.items + pending).map(\.id))
                for var item in backup.deletionPendingLinks ?? []
                where !seenURLs.contains(item.urlString)
                    && !seenIDs.contains(item.id) {
                    seenURLs.insert(item.urlString)
                    seenIDs.insert(item.id)
                    if item.deletionPendingAt == nil {
                        item.deletionPendingAt =
                            Date().addingTimeInterval(5)
                    }
                    pending.append(item)
                }
                store.deletionPendingItems = pending
            } else if let importedPending =
                        backup.deletionPendingLinks {
                var seenURLs = Set(
                    (store.items + store.deletionPendingItems)
                        .map(\.urlString))
                var seenIDs = Set(
                    (store.items + store.deletionPendingItems)
                        .map(\.id))
                for var item in importedPending
                where !seenURLs.contains(item.urlString)
                    && !seenIDs.contains(item.id) {
                    seenURLs.insert(item.urlString)
                    seenIDs.insert(item.id)
                    if item.deletionPendingAt == nil {
                        item.deletionPendingAt =
                            Date().addingTimeInterval(5)
                    }
                    store.deletionPendingItems.append(item)
                }
            }
            store.deletionPendingItems.flatMap(\.tagNames)
                .forEach { store.addCategory($0) }
            // Deleted tags restore as deleted rows: past tasks
            // keep the tag, site links come off, and
            // recreating the name revives it. In add mode a
            // tag that is active here stays active.
            if let deletedTags = settings?.deletedTags {
                for tag in deletedTags {
                    let name = tag.name.trimmingCharacters(
                        in: .whitespacesAndNewlines)
                    guard !name.isEmpty, name != "すべて",
                          name != "なし" else { continue }
                    if options.links == .add,
                       store.categories.contains(name) {
                        continue
                    }
                    store.addCategory(name)
                    if let color = tag.color {
                        store.tagColors[name] = color
                    }
                    if tag.hiddenFromTagBar {
                        store.hiddenFromTagBarTags.insert(name)
                    }
                    if !tag.isIncludedInAll {
                        store.excludedFromAllTags.insert(name)
                    }
                    taskStore.setKind(tag.kind, for: name)
                    store.deleteCategory(name)
                }
            }
        }

        // Tasks.
        if options.tasks != .skip, let tasks = settings?.tasks {
            tasks.tagKinds.keys
                .filter { !deletedTagNames.contains($0) }
                .forEach { store.addCategory($0) }
            tasks.definitions
                .filter { !deletedTagNames.contains($0.tag) }
                .forEach { store.addCategory($0.tag) }
            taskStore.importBackup(
                tasks, archive: tasks.definitionArchive,
                replace: options.tasks == .replace)
            tasks.definitions
                .filter { !deletedTagNames.contains($0.tag) }
                .forEach { store.addCategory($0.tag) }
        }

        // Notifications: remaining rules, reminders and
        // signing notice. Single settings (master switch,
        // snooze, day-rollover cleanup, signing notice,
        // manual expiry, shortcut name, backup reminder)
        // change only on a replace, and only when the file
        // actually carries them; adding only adds rules and
        // reminders that are not here yet.
        if options.notifications != .skip, let settings {
            func mappedReminder(_ item: ReminderItem) -> ReminderItem {
                var copy = item
                if let linkID = item.linkID {
                    if let mapped = linkIDMap[linkID.uuidString],
                       let uuid = UUID(uuidString: mapped) {
                        copy.linkID = uuid
                    } else if !store.items.contains(
                        where: { $0.id == linkID }) {
                        copy.linkID = nil
                    }
                }
                return copy
            }
            if options.notifications == .replace {
                if let notifications = settings.notifications {
                    notificationStore.replaceSettingsFromBackup(
                        RemainingNotificationSettings(
                            masterEnabled:
                                notifications.masterEnabled,
                            snoozeMinutes:
                                notifications.snoozeMinutes
                                ?? notificationStore.snoozeMinutes,
                            rules: notifications.rules
                                ?? notificationStore.rules,
                            stoppedChains: [:],
                            stoppedRuleIDs: [],
                            didRequestFirstLaunchPermission: false,
                            chainStates: nil,
                            clearYesterdayDeliveredNotifications:
                                notifications
                                    .clearYesterdayDeliveredNotifications
                                ?? notificationStore
                                    .clearsYesterdayDeliveredNotifications,
                            // Nil (older backup) keeps the
                            // current time signals in
                            // replaceSettingsFromBackup; an
                            // empty array replaces with none.
                            storedTimeSignals:
                                notifications.timeSignals
                        ))
                    if notifications.signingManualExpiryPresent {
                        reminderStore.manualExpiry =
                            notifications.signingManualExpiry
                    }
                    if notifications.backupEnabled != nil
                        || notifications.backupDays != nil
                        || notifications.backupHour != nil
                        || notifications.backupMinute != nil {
                        reminderStore.applyBackupReminder(
                            enabled: notifications.backupEnabled
                                ?? reminderStore.backupEnabled,
                            days: notifications.backupDays
                                ?? reminderStore.backupDays,
                            hour: notifications.backupHour
                                ?? reminderStore.backupHour,
                            minute: notifications.backupMinute
                                ?? reminderStore.backupMinute)
                    }
                }
                // No notification settings in the file: the
                // current single settings and rules stay.
                if let reminders = settings.reminders {
                    reminderStore.items = reminders.map(
                        mappedReminder)
                }
                if let value = settings.signingEnabled {
                    reminderStore.signingEnabled = value
                }
                if let value = settings.signingHour {
                    reminderStore.signingHour = value
                }
                if let value = settings.signingMinute {
                    reminderStore.signingMinute = value
                }
                if let value = settings.shortcutName {
                    reminderStore.shortcutName = value
                }
            } else {
                if let rules = settings.notifications?.rules {
                    notificationStore.appendImportedRules(rules)
                }
                if let timeSignals =
                    settings.notifications?.timeSignals {
                    notificationStore.appendImportedTimeSignals(
                        timeSignals)
                }
                for item in settings.reminders ?? []
                where !exactReminderDuplicate(
                    item, backupLinks: backup.links) {
                    var copy = mappedReminder(item)
                    copy.id = UUID()
                    reminderStore.items.append(copy)
                }
            }
        }

        // Novel mode.
        if options.novel != .skip, let settings {
            novelStore.importBackup(
                // No novel settings in the file keeps the
                // current ones, in replace mode too; adding
                // keeps the single settings and only adds
                // missing domains (see NovelStore).
                settings: settings.novelSettings,
                progress: settings.novelProgress,
                episodeLists: settings.novelEpisodeLists,
                episodeChains: settings.novelEpisodeChains,
                episodeChainStarts:
                    settings.novelEpisodeChainStarts,
                episodeChainEnds:
                    settings.novelEpisodeChainEnds,
                contentsRecords:
                    settings.novelContentsRecords,
                replace: options.novel == .replace,
                overwriteConflicts: options.novelConflict == .overwrite,
                idMap: linkIDMap
            )
        }

        // Records: day records and stamps, done history,
        // held site records (localStorage) and cookies.
        // Each part follows the records choice on its own,
        // so a file without day records still restores the
        // history / site records / cookies it carries, and
        // 読み込まない changes none of them. A part the file
        // does not carry keeps the current one; a written
        // empty part restores as empty under 上書き / 置換.
        if options.records != .skip {
            let overwriteRecords =
                options.records == .replace
                || options.recordsConflict == .overwrite
            if let records = backup.dayRecords {
                var importedRecords: [String: DayRecord] = [:]
                for (key, var record) in records {
                    if let data = backup
                        .dailyNotePhotoDataByDayKey?[key],
                       let fileName = DailyNotePhotoStore
                        .save(data: data) {
                        record.dailyPhotoFileName = fileName
                    } else {
                        record.dailyPhotoFileName = nil
                    }
                    importedRecords[key] = record
                }
                if options.records == .replace {
                    dayRecords = importedRecords
                } else {
                    for (key, record) in importedRecords {
                        if dayRecords[key] == nil
                            || options.recordsConflict
                                == .overwrite {
                            dayRecords[key] = record
                        }
                    }
                }
                persistDayRecords()
                pruneDailyNotePhotos()
            }
            // Done history follows the records choice. An
            // older backup has no history: with day records
            // it is rebuilt from the imported sites' latest
            // done dates and completed task occurrences, as
            // before; without them the current history stays.
            if let history = backup.doneHistory {
                if options.records == .replace {
                    DoneHistoryStore.replaceAll(history)
                } else {
                    DoneHistoryStore.merge(
                        history,
                        overwriteConflicts:
                            options.recordsConflict == .overwrite)
                }
            } else if backup.dayRecords != nil {
                if options.records == .replace {
                    DoneHistoryStore.replaceAll(
                        currentDoneHistorySeedEntries())
                } else {
                    DoneHistoryStore.merge(
                        currentDoneHistorySeedEntries(),
                        overwriteConflicts: false)
                }
            }
            // Pomodoro records follow the records choice.
            // A backup without the field predates them, so
            // the current records stay; a written empty
            // list clears them under 置換.
            if let pomodoroRecords = backup.pomodoroRecords {
                if options.records == .replace {
                    PomodoroStore.replaceRecords(pomodoroRecords)
                } else {
                    PomodoroStore.mergeRecords(
                        pomodoroRecords,
                        overwriteConflicts:
                            options.recordsConflict == .overwrite)
                }
            }
            // Held site records follow the records choice:
            // 今ある記録を残す keeps the current entries and
            // adds only missing ones, 上書き / 置換 swaps in
            // the backup's (empty included).
            if let siteStorage = backup.siteStorage {
                SavedPageStorageStore.importAll(
                    siteStorage,
                    mode: overwriteRecords
                        ? .replaceAll : .addMissingOnly)
            }
            // Cookies (login state) likewise. No cookie
            // field keeps the current cookies; a written
            // empty list clears them under 上書き / 置換 and
            // leaves them under 今ある記録を残す. The
            // import itself runs after the completion
            // message is set (see `cookieRestore`).
            if let cookies = backup.cookies {
                cookieRestore = (cookies, overwriteRecords)
            }
        }

        // Appearance and behaviour settings.
        if options.appearanceAndBehavior, let settings {
            displayModeRaw = settings.displayMode
            initialCategory = settings.initialCategory
            globalCheckTimingRaw = settings.globalCheckTiming
            sortModeRaw = settings.sortMode
            startupModeRaw = settings.startupMode
            // Not written in the file means the initial value,
            // not this device's current value.
            globalPageZoom = settings.globalPageZoom
                ?? AppSettings.defaultDouble(.globalPageZoom)
            badgeTarget = settings.badgeTarget
                ?? AppSettings.defaultString(.badgeTarget)
            badgeTargetsByWeekday = settings.badgeTargetsByWeekday ?? [:]
            badgeCountModeRaw = settings.badgeCountMode
                ?? AppSettings.resetString(.badgeCountMode)
            swipeSwapped = settings.swipeSwapped
                ?? AppSettings.defaultBool(.swipeSwapped)
            // Missing in an older backup means the initial value
            // (no confirmation screen).
            shareSiteConfirmation = settings.shareSiteConfirmation
                ?? AppSettings.defaultBool(.shareSiteConfirmation)
            // Missing in an older backup keeps the current
            // value; a written value restores as written.
            if let enabled = settings.diagnosticEnabled {
                diagnosticEnabled = enabled
                DiagnosticRecordingStore.mirrorCurrentValue()
            }
            if let enabled = settings.backgroundDiagnosticEnabled {
                backgroundDiagnosticEnabled = enabled
            }
            if let include =
                settings.backgroundDiagnosticIncludeInBackup {
                backgroundDiagnosticIncludeInBackup = include
            }
            // Lines merge with what is already recorded;
            // a backup without lines deletes nothing.
            if let lines = settings.backgroundDiagnosticLines {
                BackgroundDiagnostic.mergeRestoredLines(lines)
                backgroundDiagnosticText =
                    BackgroundDiagnostic.text
            }
            // Backup destination / generations / weekdays
            // and the sync copy travel with the settings;
            // fields the file does not carry keep the
            // current values, and a folder that cannot be
            // opened returns to unset with a notice.
            restoreNotices += BackupSettingsStore.shared
                .importMainSettings(settings.backupMain)
            restoreNotices += BackupSettingsStore.shared
                .importSyncDestinations(
                    settings.backupSyncDestinations)
            // Missing in an older backup keeps the current
            // value (cookie inclusion stays off unless it
            // was turned on here).
            BackupSettingsStore.shared.importIncludeCookies(
                settings.backupIncludeCookies)
            BackupSettingsStore.shared.importCleanupAfterBackup(
                settings.backupCleanupAfterBackup)
            if let days = settings.pointsRecordRetentionDays,
               [0, 7, 14, 30].contains(days) {
                pointsRecordRetentionDays = days
            }
            if let megabytes = settings.photoCacheLimitMB,
               BoundedPhotoCache.limitChoicesMB
                   .contains(megabytes) {
                photoCacheLimitMB = megabytes
            }
            BackupSettingsStore.shared.importSavedPagesFrequency(
                frequency: settings.backupSavedPagesFrequency,
                everyCount: settings.backupSavedPagesEveryCount)
            // 日替わり時刻 is a behaviour setting: it
            // changes only when 見た目・動作設定 is applied,
            // reading the new location first and an older
            // backup's task-side value second. A task
            // replace alone never changes it, and a file
            // carrying neither keeps the current value.
            if let minutes = settings.behavior?
                .dayBoundaryMinutes
                ?? settings.tasks?.dayBoundaryMinutes {
                taskStore.setDayBoundaryMinutes(minutes)
            }
            if let behavior = settings.behavior {
                siteSettingsSortRaw = behavior.siteSettingsSort
                watchScopeRaw = behavior.watchScope
                watchIncludeOptional = behavior.watchIncludeOptional
                moveDoneToBottom = behavior.moveDoneToBottom
                hideDoneToday = behavior.hideDoneToday
                doneDisplayModeRaw = behavior.doneDisplayMode
                wifiPrefetch = behavior.wifiPrefetch
                futureRepeatPreviewEnabled =
                    behavior.futureRepeatPreviewEnabled
                    ?? AppSettings.defaultBool(
                        .futureRepeatPreviewEnabled)
                futureRepeatPreviewDays =
                    FutureRepeatPreviewSettings.normalized(
                        behavior.futureRepeatPreviewDays)
                // Saving reconciles Live Activity, widgets
                // and Watch through the coordinator. A
                // backup made before the phase-end
                // announcement setting existed keeps the
                // current choices for it.
                // Ambient sound files are not in the
                // backup, but the selection is kept as
                // restored, the same as a preset choice: it
                // stays silent until downloaded, and the
                // settings screen shows the guidance.
                PomodoroStore.saveSettings(
                    PomodoroSettings.restored(
                        from: behavior.pomodoro,
                        keepingEndAlertsFrom:
                            PomodoroStore.loadSettings()))
                // Missing in an older backup returns to the
                // initial state and activates after the
                // restore. A state carried as on is checked
                // once after the restore (no permission is
                // requested).
                checkHealthAfterRestore =
                    behavior.health?.enabled == true
                activateHealthAfterRestore =
                    behavior.health == nil
                checkWeatherAfterRestore =
                    behavior.weather?.enabled == true
                healthSteps.importState(behavior.health)
                weatherTasks.importState(behavior.weather)
                // Missing in an older backup means initial values.
                TimeoutSettingsStore.save(behavior.timeouts ?? TimeoutSettings())
                AppSettings.set(
                    .string(HolidayCalendarSettings.normalizedTitle(
                        behavior.holidayCalendarEventTitle ?? "")),
                    for: .holidayCalendarEventTitle)
                // The backup carries only the calendar name:
                // the destination is whatever was chosen on
                // the restore screen, or unselected.
                if let calendarID = options.holidayCalendarID,
                   let calendarName = options.holidayCalendarName {
                    HolidayCalendarSettings.setDestination(
                        id: calendarID, name: calendarName)
                } else {
                    HolidayCalendarSettings.clearDestination()
                }
                syncRestDayStyleWithLegacyHolidaySettings()
                // Missing in an older backup means every
                // 過ごし方 is 「いつも通り」; a written value
                // is restored as written.
                DayKindNotificationStartStore.restore(
                    raw: behavior.dayKindNotificationStarts)
            } else {
                // No behaviour settings in the file: every
                // behaviour item returns to its initial value.
                siteSettingsSortRaw = AppSettings.resetString(
                    .siteSettingsSort)
                watchScopeRaw = AppSettings.resetString(.watchScope)
                watchIncludeOptional = AppSettings.resetBool(
                    .watchIncludeOptional)
                moveDoneToBottom = AppSettings.resetBool(
                    .moveDoneToBottom)
                hideDoneToday = AppSettings.resetBool(.hideDoneToday)
                doneDisplayModeRaw = AppSettings.resetString(
                    .doneDisplayMode)
                wifiPrefetch = AppSettings.resetBool(.wifiPrefetch)
                futureRepeatPreviewEnabled = AppSettings.resetBool(
                    .futureRepeatPreviewEnabled)
                futureRepeatPreviewDays =
                    FutureRepeatPreviewSettings.defaultDays
                // No behaviour settings in the file returns
                // Pomodoro to its initial values, except
                // the phase-end announcement choices,
                // which a file that does not carry them
                // leaves as they are.
                PomodoroStore.saveSettings(
                    PomodoroSettings.restored(
                        from: nil,
                        keepingEndAlertsFrom:
                            PomodoroStore.loadSettings()))
                activateHealthAfterRestore = true
                healthSteps.importState(nil)
                weatherTasks.importState(nil)
                TimeoutSettingsStore.reset()
                AppSettings.set(
                    .string(AppSettings.resetString(
                        .holidayCalendarEventTitle)),
                    for: .holidayCalendarEventTitle)
                HolidayCalendarSettings.clearDestination()
                syncRestDayStyleWithLegacyHolidaySettings()
                DayKindNotificationStartStore.reset()
            }
            if initialCategory != "すべて", initialCategory != "なし",
               !deletedTagNames.contains(initialCategory) {
                store.addCategory(initialCategory)
            }
            if badgeTarget != "すべて", badgeTarget != "なし",
               !deletedTagNames.contains(badgeTarget) {
                store.addCategory(badgeTarget)
            }
            if let appearance = settings.appearance {
                bearName = appearance.bearName
                themeColorRaw = appearance.themeColor
                bearAccessory = appearance.bearAccessory
                bearScarfColorRaw = appearance.bearScarfColor
                // Unified list size: prefer the new field, and
                // derive it from the legacy pair in older backups
                // (following the iPhone setting wins, then the old
                // "大きめ" font choice).
                let importedListFontSize: String
                if let value = appearance.listFontSize,
                   ["standard", "large", "system"].contains(value) {
                    importedListFontSize = value
                } else if appearance.fontSizeMode == "system" {
                    importedListFontSize = "system"
                } else if appearance.fontStyle == "large" {
                    importedListFontSize = "large"
                } else {
                    importedListFontSize = "standard"
                }
                listFontSizeRaw = importedListFontSize
                fontStyleRaw = appearance.fontStyle == "large"
                    ? "standard" : appearance.fontStyle
                fontSizeModeRaw = importedListFontSize == "system"
                    ? "system" : "app"
                characterRaw = appearance.character
                characterNamesRaw = appearance.characterNames
                characterDisplayModeRaw = appearance.characterDisplayMode
                roomBackgroundModeRaw = appearance.roomBackgroundMode
                appearanceModeRaw = appearance.appearanceMode
                showPhrase = appearance.showPhrase
                showDoneProgress = appearance.showDoneProgress
                showProgressBar = appearance.showProgressBar
                showTodayDecorations = appearance.showTodayDecorations
                    ?? AppSettings.defaultBool(.showTodayDecorations)
                showDonePraise = appearance.showDonePraise
                    ?? AppSettings.defaultBool(.showDonePraise)
                // Missing in an older backup means light red.
                listOverdueColorRaw =
                    appearance.listOverdueColor
                        .flatMap(RemainingOverdueColor.init(rawValue:))?
                        .rawValue
                    ?? AppSettings.defaultString(.listOverdueColor)
                seenUnlockIDsRaw = appearance.seenUnlockIDs
                unseenUnlockIDsRaw = appearance.unseenUnlockIDs
                customBackgroundModeRaw = appearance.customBackgroundMode
                customBackgroundScale = appearance.customBackgroundScale
                customBackgroundOffsetX = appearance.customBackgroundOffsetX
                customBackgroundOffsetY = appearance.customBackgroundOffsetY
                if let data = appearance.customBackgroundData {
                    if CustomBackgroundStore.saveData(data) {
                        customBackgroundVersion += 1
                        customBackgroundEnabled = appearance.customBackgroundEnabled
                    } else {
                        customBackgroundEnabled = false
                    }
                } else {
                    CustomBackgroundStore.remove()
                    customBackgroundVersion += 1
                    customBackgroundEnabled = false
                }
                if let points = appearance.points {
                    rewardPoints.importState(points)
                } else {
                    resetPointsForImport()
                }
                if let defaults = appearance.widgetDefaults {
                    widgetTag = defaults.tag
                    widgetScopeRaw = defaults.scope
                    widgetIncludeOptional = defaults.includeOptional
                    widgetBackgroundRaw = defaults.background
                    widgetShowCharacter = defaults.showCharacter
                    widgetShowRowBackground = defaults.showRowBackground
                        ?? AppSettings.defaultBool(
                            .widgetShowRowBackground)
                    widgetHomeActionModeRaw = defaults.homeActionMode
                    widgetLockActionModeRaw = defaults.lockActionMode
                    widgetFontSizeRaw = defaults.fontSize
                    widgetTextColorRaw = defaults.textColor
                } else {
                    resetWidgetDefaultsForImport()
                }
                if appearance.widgetPhoto != nil || appearance.widgetPhotoData != nil {
                    var settings = appearance.widgetPhoto ?? SurfacePhotoSettings()
                    if let data = appearance.widgetPhotoData,
                       SurfacePhotoLocalStore.saveData(data, for: .widget) {
                        settings.version += 1
                    } else {
                        SurfacePhotoLocalStore.remove(.widget)
                        settings.enabled = false
                        settings.version += 1
                    }
                    widgetPhotoSettings = settings
                } else {
                    resetWidgetPhotoForImport()
                }
                if appearance.liveActivityPhoto != nil || appearance.liveActivityPhotoData != nil {
                    var settings = appearance.liveActivityPhoto ?? SurfacePhotoSettings()
                    if let data = appearance.liveActivityPhotoData,
                       SurfacePhotoLocalStore.saveData(data, for: .liveActivity) {
                        settings.version += 1
                    } else {
                        SurfacePhotoLocalStore.remove(.liveActivity)
                        settings.enabled = false
                        settings.version += 1
                    }
                    liveActivityPhotoSettings = settings
                } else {
                    resetLiveActivityPhotoForImport()
                }
                // Respect the backed-up icon selection even if the stamp
                // threshold has not been reached on this device.
                let iconName = appearance.alternateIconName.isEmpty ? nil : appearance.alternateIconName
                if iconName == nil || Self.iconOptions.contains(where: { $0.iconName == iconName }) {
                    if UIApplication.shared.alternateIconName != iconName {
                        setAlternateIcon(iconName)
                    }
                }
            }
            // No appearance settings in the file: keep the
            // current appearance, points and unlocks.
            // Missing items are never reset to initial
            // values by a restore.
        }

        // Task-add permission settings travel with the backup but
        // are applied only when the user checked them on the import
        // screen (default off).
        if options.taskAddPermissions,
           let permissions = settings?.taskAddPermissions {
            linkTaskAddAllowed = permissions.linkAllowed
            linkTaskAddConfirmation = permissions.linkConfirmation
            shortcutTaskAddAllowed = permissions.shortcutAllowed
            shortcutTaskAddConfirmation = permissions.shortcutConfirmation
        }

        // Face ID lock settings likewise: applied only when checked
        // on the import screen (default off). The import itself
        // happens inside the already-open app, so this session
        // counts as unlocked either way.
        if options.appLock, let lock = settings?.appLock {
            let config = lock.normalized
            appLockEnabled = config.enabled
            appLockDelayMinutes = config.delayMinutes
            appLockWidgetDisplayRaw = config.widgetDisplay.rawValue
            appLockNotificationDisplayRaw = config.notificationDisplay.rawValue
            appLockWatchHideTitles = config.watchHideTitles
            refreshAppLockSurfaces()
            appLockGate.markUnlocked()
        }

        // Centre data is committed before the surfaces are
        // reconciled, and a restored deletion-pending site
        // whose deadline already passed is finalised now.
        CoreDatabase.endRestoreTransaction()
        if let stagedSavedPages {
            // Map each page to its restored site by ID
            // first, then by registered URL, so a site
            // whose ID changed still gets its pages. On a
            // replace, a page whose site is not in the
            // restored list keeps its original site ID (an
            // orphan, exactly as it was in the backup); on
            // an add it is skipped, since there is no site
            // to attach it to.
            let destinations = store.items
                + store.deletionPendingItems
            let destinationByID = Dictionary(
                destinations.map { ($0.id, $0.id) },
                uniquingKeysWith: { first, _ in first })
            let destinationByURL = Dictionary(
                destinations.map { ($0.urlString, $0.id) },
                uniquingKeysWith: { first, _ in first })
            var restoredPages: [PageArchiveStore
                .RestoredSavedPage] = []
            for staged in stagedSavedPages {
                let page = staged.page
                let mapped = destinationByID[page.siteID]
                    ?? page.siteURLString.flatMap {
                        destinationByURL[$0]
                    }
                let destinationID = options.links == .replace
                    ? (mapped ?? page.siteID) : mapped
                guard let destinationID,
                      let pageURL = URL(
                        string: page.pageURLString)
                else { continue }
                restoredPages.append(.init(
                    destinationID: destinationID,
                    pageURL: pageURL,
                    stagedArchiveURL: staged.staged.archiveURL,
                    stagedNovelTextURL:
                        staged.staged.novelTextURL,
                    stagedNovelImages:
                        staged.staged.novelImageURLs,
                    novelTitle: page.novelTitle,
                    novelChapterHeading:
                        page.novelChapterHeading,
                    novelPreviousURL:
                        page.novelPreviousURLString,
                    novelNextURL: page.novelNextURLString,
                    savedAt: page.savedAt,
                    firstSavedAt: page.firstSavedAt,
                    etag: page.etag,
                    lastModified: page.lastModified,
                    byteCount: page.byteCount,
                    extractedByteCount:
                        (page.novelTextByteCount ?? 0)
                        + (page.novelImages ?? []).reduce(
                            Int64(0)) {
                            $0 + $1.byteCount
                        },
                    sourceURL: page.sourceURLString
                        .flatMap { URL(string: $0) }))
            }
            do {
                if options.links == .replace {
                    try PageArchiveStore
                        .replaceAllSavedPages(
                            with: restoredPages)
                } else {
                    try PageArchiveStore
                        .addMissingSavedPages(restoredPages)
                }
            } catch {
                restoreNotices.append(
                    "保存ページを最後まで戻せませんでした。")
            }
        }
        // 保存待ち follows the links choice, against the
        // sites as restored (deletion-pending included,
        // so an entry for such a site pauses with it and
        // is cancelled if its deletion is finalised
        // below). No recorded 保存待ち (nil) leaves the
        // current queue alone even on a replace; a
        // recorded empty list clears it on a replace.
        if options.links != .skip,
           let pendingSavedPages = backup.pendingSavedPages {
            let destinations = store.items
                + store.deletionPendingItems
            if options.links == .replace {
                SavedPagePendingStore.replaceWithRestored(
                    pendingSavedPages, sites: destinations)
            } else {
                SavedPagePendingStore.addMissingRestored(
                    pendingSavedPages, sites: destinations)
            }
        }
        _ = store.finalizeExpiredSiteDeletions()
        // Novel data the restore did not touch (小説を
        // リストアしない, or a file without it) stays in the
        // database; if the shared novel store predates that
        // database, its stale copy must not overwrite it on
        // the next position save.
        novelStore.resyncFromDatabaseIfReadable()
        // Sites may have been replaced while the novel
        // part was skipped: recount the held numbers
        // once so no row from before the restore stands
        // for a restored site.
        novelStore.refreshAllEpisodeNumbers()

        // Imported sites must not end up carrying a task tag,
        // whatever the backup's tag kinds say.
        stripTaskTagsFromSites()
        selectedTags = selectedTags.filter { store.categories.contains($0) }
        if !store.isShownInTagBar(initialCategory) { initialCategory = "すべて" }
        previousDoneIDs = Set(store.items.filter(\.isDoneToday).map(\.id))
        previousCompletedTaskIDs = Set(taskStore.occurrences.filter { $0.status == .completed }.map(\.id))
        taskStore.generateOccurrences()
        reconcileTagSelectionWithTagBar()
        updateBadge()
        refreshUnlockNotice()
        refreshNotifications()
        let completionMessage =
            (["リストアしました。"] + restoreNotices)
                .joined(separator: "\n")
        message = completionMessage
        if let cookieRestore {
            // Started only now, so the notice below is
            // added to the completion message instead of
            // racing its assignment. If that message has
            // already been dismissed, the notice is shown
            // on its own; if another message replaced it,
            // the notice joins that one rather than being
            // lost or overwriting it.
            Task { @MainActor in
                let result = await BackupCookieStore
                    .importCookies(
                        cookieRestore.cookies,
                        replace: cookieRestore.replace)
                guard let notice = result.noticeText
                else { return }
                if let current = message {
                    message = current + "\n" + notice
                } else {
                    message = notice
                }
            }
        }
        // One check each for the weather / health states
        // the backup carried as on. Neither asks for a
        // permission; results use the usual small message.
        if checkWeatherAfterRestore {
            checkWeatherTasks(force: true,
                              askLocationPermission: false)
        }
        if checkHealthAfterRestore {
            checkHealthSteps()
        }
        if activateHealthAfterRestore {
            applyHealthStepsEnabled(true)
        }
    }

    private func checkLinkStatuses() async {
        browserSession.refreshWiFiJudgement()
        guard browserSession.isWiFi else { return }
        // Collect first, apply once at the end: applying
        // per site redraws the list (and any open settings
        // sheet) for every result.
        var results: [UUID: Bool] = [:]
        for item in store.items {
            guard !item.isUpdateExcludedSite, let url = item.url else { continue }
            // Same saved-page rule as the update check:
            // a saved page before the last is not asked
            // again while the site setting is on; the
            // last page is asked setting on or off.
            guard !novelStore.skipsAutomaticSavedCheck(
                for: item, targetURL: url) else { continue }
            var request = URLRequest(url: url, timeoutInterval: TimeInterval(TimeoutSettingsStore.parameters(for: .screen).updateCheckSeconds))
            request.httpMethod = "HEAD"
            do {
                let (_, response) = try await BrowserCookieSession.data(for: request)
                if let http = response as? HTTPURLResponse {
                    results[item.id] = http.statusCode >= 400 && http.statusCode != 401 && http.statusCode != 403 && http.statusCode != 405
                }
            } catch {
                results[item.id] = true
            }
        }
        store.applyLinkBrokenResults(results)
    }

    private func requestCheck(_ item: LinkItem) {
        browserSession.refreshWiFiJudgement()
        let timing = store.effectiveTiming(for: item, global: globalCheckTiming)
        if timing == .wifiOnly && !browserSession.isWiFi {
            pendingCheckItem = item
        } else {
            performCheck(item)
        }
    }

    private func performCheck(
        _ item: LinkItem, individual: Bool = true,
        manual: Bool = true
    ) {
        stoppedCheckIDs.remove(item.id)
        // Shared with background checks: never check the same site
        // twice at once. A stale mark (60s+) is ignored.
        guard SiteCheckMarkStore.claim(item.id) else {
            if !individual {
                checkAllIDs.remove(item.id)
                checkBatchSkippedCount += 1
                startQueuedChecks()
                if checkBatchQueue.isEmpty,
                   browserSession.checkingIDs.isDisjoint(with: checkAllIDs) {
                    finishCheckBatch()
                }
            }
            return
        }
        if individual {
            pendingIndividualCheckIDs.insert(item.id)
            individualCheckKinds[item.id] = nil
            successfulCheckIDs.remove(item.id)
            prefetchBodyFailureIDs.remove(item.id)
            let expected = expectedPrefetchEpisodes(
                [item], context: .individual)
            individualExpectedEpisodes[item.id] = expected
            individualEpisodeDone[item.id] = 0
            individualProgressIDs[item.id] =
                UpdateProgressCenter.shared.begin(
                    total: 1 + expected)
        }
        if manual {
            manualCheckSiteIDs.insert(item.id)
        }
        let isNovel = novelStore.isNovel(item)
        if isNovel {
            // Keep the spinner going until the next-episode check ends.
            browserSession.retainChecking(item.id)
        }
        browserSession.check(
            item,
            timing: store.effectiveTiming(
                for: item, global: globalCheckTiming)
        ) { id, date, kind in
            handleChecked(id, at: date, kind: kind)
        }
        if isNovel {
            Task {
                await novelStore.checkNextEpisode(item)
                // Individual update: prefetch right after this
                // site's update is settled. Batch updates prefetch
                // only after every update check has settled.
                if individual, !stoppedCheckIDs.contains(item.id),
                   prefetchEligible(
                       item, context: .individual) {
                    let failed = await novelPrefetch.run(
                        items: [item], mode: .screen,
                        context: .individual
                    ) { itemID, done, _ in
                        individualEpisodeDone[itemID] = done
                        refreshIndividualProgress(itemID)
                    }
                    prefetchBodyFailureIDs.formUnion(failed)
                }
                browserSession.releaseChecking(item.id)
            }
        }
    }

    private func handleChecked(_ id: UUID, at date: Date, kind: CheckFetchKind) {
        store.markChecked(id, at: date)
        if pendingIndividualCheckIDs.contains(id) || checkAllIDs.contains(id) {
            successfulCheckIDs.insert(id)
        }
        if pendingIndividualCheckIDs.contains(id) {
            individualCheckKinds[id] = kind
        }
        if checkAllIDs.contains(id) {
            checkBatchSuccessIDs.insert(id)
            switch kind {
            case .fresh: checkBatchFreshIDs.insert(id)
            case .cache: checkBatchCacheIDs.insert(id)
            }
        }
    }

    private func handleCheckingFinished(removed: Set<UUID>) {
        for id in removed { SiteCheckMarkStore.release(id) }
        guard !removed.isEmpty else { return }
        var shouldHaptic = false
        let finishedIndividualIDs = removed.filter { pendingIndividualCheckIDs.contains($0) && !checkAllIDs.contains($0) }
        for id in removed where pendingIndividualCheckIDs.contains(id) {
            if successfulCheckIDs.contains(id) { shouldHaptic = true }
            pendingIndividualCheckIDs.remove(id)
            successfulCheckIDs.remove(id)
        }
        for id in finishedIndividualIDs {
            if let progressID = individualProgressIDs[id] {
                if stoppedCheckIDs.contains(id) {
                    UpdateProgressCenter.shared.cancel(progressID)
                } else {
                    UpdateProgressCenter.shared.finish(progressID)
                }
            }
            individualProgressIDs[id] = nil
            individualExpectedEpisodes[id] = nil
            individualEpisodeDone[id] = nil
        }
        if !finishedIndividualIDs.isEmpty {
            // Prefetch that opened a page but could not
            // keep it as the saved body counts as failed.
            let bodyFailed = prefetchBodyFailureIDs
                .intersection(finishedIndividualIDs)
            let fresh = finishedIndividualIDs.filter {
                individualCheckKinds[$0] == .fresh
                    && !bodyFailed.contains($0)
            }.count
            let cache = finishedIndividualIDs.filter {
                individualCheckKinds[$0] == .cache
                    && !bodyFailed.contains($0)
            }.count
            let failed = max(0, finishedIndividualIDs.count - fresh - cache)
            prefetchBodyFailureIDs.subtract(finishedIndividualIDs)
            showCheckResult("更新 対象\(finishedIndividualIDs.count)・新規取得\(fresh)・キャッシュ\(cache)・失敗\(failed)・見送り0")
            Task { await updateWebsiteDataSize() }
            // Individual update (check + prefetch) ended.
            cardDidChange()
        }
        for id in removed { individualCheckKinds[id] = nil }
        // A manual update of a site is the opportunity for
        // its 手動 saved-page pending entries (and any
        // other condition's, as explicit access). A check
        // the user stopped does not count.
        let manualFinishedIDs = removed.filter {
            manualCheckSiteIDs.contains($0)
                && !stoppedCheckIDs.contains($0)
        }
        manualCheckSiteIDs.subtract(removed)
        if !manualFinishedIDs.isEmpty {
            let isOnline = browserSession.isOnline
            let isWiFi = browserSession.isWiFi
            Task {
                for id in manualFinishedIDs {
                    await SavedPagePendingProcessor.process(
                        opportunity: .manualUpdate(
                            siteID: id, isOnline: isOnline,
                            isWiFi: isWiFi))
                }
            }
        }
        if !checkAllIDs.isEmpty {
            startQueuedChecks()
        }
        if !checkAllIDs.isEmpty && checkBatchQueue.isEmpty
            && browserSession.checkingIDs.isDisjoint(with: checkAllIDs) {
            // Every update prefetches (per settings), even when
            // a site's own check failed: the prefetch is also
            // what refills cleared saved pages.
            let prefetchItems = checkBatchItems.filter {
                !stoppedCheckIDs.contains($0.id)
                    && prefetchEligible($0, context: .bulk)
            }
            if !checkBatchPrefetchStarted, !prefetchItems.isEmpty {
                checkBatchPrefetchStarted = true
                refreshCheckBatchProgress()
                for item in prefetchItems {
                    browserSession.retainChecking(item.id)
                }
                let deadline = checkBatchDeadline
                Task {
                    // Each site's spinner ends when
                    // its own prefetch ends, not when
                    // every site's does. The set is
                    // the one release ledger: the
                    // per-item callback removes its
                    // site, and whatever is left after
                    // the run (a site the run never
                    // reached) is released once here,
                    // so no site is released twice or
                    // left spinning.
                    var heldIDs = Set(
                        prefetchItems.map(\.id))
                    let releaseHeld: (UUID) -> Void = {
                        id in
                        if heldIDs.remove(id) != nil {
                            browserSession
                                .releaseChecking(id)
                        }
                    }
                    let failed = await novelPrefetch.run(
                        items: prefetchItems, mode: .screen,
                        context: .bulk,
                        deadline: deadline,
                        onItemFinished: releaseHeld,
                        onProgress: { itemID, done, _ in
                            checkBatchEpisodeDone[itemID] = done
                            refreshCheckBatchProgress()
                        })
                    prefetchBodyFailureIDs.formUnion(failed)
                    for id in heldIDs {
                        browserSession.releaseChecking(id)
                    }
                }
            } else {
                if !checkBatchSuccessIDs.intersection(checkAllIDs).isEmpty { shouldHaptic = true }
                finishCheckBatch()
            }
        }
        refreshCheckBatchProgress()
        if shouldHaptic {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    private var badgeTargetsByWeekday: [String: String] {
        get {
            StoredJSON.loadStringEncoded(
                [String: String].self,
                raw: badgeTargetsByWeekdayRaw) ?? [:]
        }
        nonmutating set {
            if let text = StoredJSON.stringEncoded(newValue) {
                badgeTargetsByWeekdayRaw = text
            }
        }
    }

    private func renameWeekdayTarget(_ old: String, to new: String) {
        var dict = badgeTargetsByWeekday
        for key in dict.keys where dict[key] == old { dict[key] = new }
        badgeTargetsByWeekday = dict
    }

    /// Stored tag -> weekdays (1=Sun ... 7=Sat). Nil until the user first
    /// edits the tag/weekday settings; until then the effective legacy
    /// standard/weekday-override settings are derived without changing them.
    private var storedBadgeWeekdaysByTag: [String: [Int]]? {
        StoredJSON.loadStringEncoded(
            [String: [Int]].self, raw: badgeWeekdaysByTagRaw)
    }

    private var badgeWeekdaysByTag: [String: Set<Int>] {
        get {
            // Same derivation background runs use; the stored
            // values above are already in UserDefaults.
            BackgroundBadgeTargets.weekdaysByTag()
        }
        nonmutating set {
            let stored = newValue.mapValues { $0.sorted() }
            if let text = StoredJSON.stringEncoded(stored) {
                badgeWeekdaysByTagRaw = text
            }
        }
    }

    /// Stored unified day selections. Nil until the user first edits
    /// a target tag's day selection; until then selections are derived
    /// from the weekday settings with their exact legacy meaning
    /// (Mon-Fri stays 平日 including holidays, and so on).
    private var storedBadgeDaySelectionsByTag: [String: DaySelection]? {
        StoredJSON.loadStringEncoded(
            [String: DaySelection].self,
            raw: badgeDaySelectionsByTagRaw)
    }

    private var badgeDaySelectionsByTag: [String: DaySelection] {
        get {
            BackgroundBadgeTargets.selections(
                emptyStoredSelectionsMeanNone: true)
        }
        nonmutating set {
            if let text = StoredJSON.stringEncoded(newValue) {
                badgeDaySelectionsByTagRaw = text
            }
            // Keep the legacy weekday view in step so older backups
            // and readers still see approximately the same targets,
            // switched-off tags included as covering no weekdays.
            // A linked tag resolves to the すべて selection here;
            // the stored selection itself stays linked.
            badgeWeekdaysByTag = newValue.legacyWeekdaysByTag(
                knownTags: Set(tagDisplayOrder))
        }
    }

    /// The selection shown and edited for a tag. A tag with no
    /// entry of its own still counts through an enabled すべて,
    /// so it is shown as すべてと連動; without that it is off,
    /// with no target days chosen yet.
    private func badgeSelection(for tag: String) -> DaySelection {
        let selections = badgeDaySelectionsByTag
        if let selection = selections[tag] { return selection }
        if tag != "すべて",
           let all = selections["すべて"], all.isTargetEnabled {
            return DaySelection(kind: .linkedToAll,
                                weekdays: all.weekdays,
                                isTargetEnabled: true)
        }
        return DaySelection(kind: .weekly, weekdays: [],
                            isTargetEnabled: false)
    }

    /// Whether the tag counts as a target at all: its own
    /// switch, and for a linked tag the すべて switch too.
    private func isBadgeTargetEnabled(for tag: String) -> Bool {
        let selection = badgeSelection(for: tag)
        guard selection.isTargetEnabled else { return false }
        if selection.kind == .linkedToAll {
            return badgeDaySelectionsByTag["すべて"]?
                .isTargetEnabled == true
        }
        return true
    }

    /// Changes a tag's target days without touching its
    /// on/off switch. Switching to 曜日指定 keeps the weekdays
    /// the previous selection covered (or Mon-Fri), so it never
    /// lands on an empty weekday set by accident.
    private func setBadgeSelectionKind(tag: String, kind: DaySelectionKind) {
        // すべて cannot link to itself.
        guard !(tag == "すべて" && kind == .linkedToAll) else {
            return
        }
        var selection = badgeSelection(for: tag)
        if kind == .weekly,
           selection.weekdays.isEmpty
            || selection.kind == .linkedToAll {
            let selections = badgeDaySelectionsByTag
            let covered = selections
                .effectiveSelection(for: tag)?.legacyWeekdays
                ?? (selection.kind == .linkedToAll
                    ? selections["すべて"]?.legacyWeekdays
                    : selection.legacyWeekdays)
                ?? []
            selection.weekdays = covered.isEmpty
                ? [2, 3, 4, 5, 6] : Array(covered).sorted()
        }
        selection.kind = kind
        setBadgeSelection(tag: tag, selection: selection)
    }

    /// Chooses one user-added 過ごし方 as a tag's target
    /// days. The weekdays and the on/off switch stay as
    /// they are, like every other kind change.
    private func setBadgeDayStyle(tag: String, styleID: String) {
        var selection = badgeSelection(for: tag)
        selection.kind = .dayStyle
        selection.styleID = styleID
        setBadgeSelection(tag: tag, selection: selection)
    }

    /// The 対象にする switch, separate from the target days:
    /// switching off keeps the chosen days, switching back on
    /// reuses them. The one kept state with no target day at
    /// all (曜日指定 with no weekday, from before the switch
    /// existed) becomes 毎日 when switched on, so the row
    /// never shows "on, but no day counts".
    private func setBadgeTargetEnabled(tag: String, on: Bool) {
        var selection = badgeSelection(for: tag)
        selection.isTargetEnabled = on
        if on, selection.kind == .weekly,
           selection.weekdays.isEmpty {
            selection.kind = .daily
        }
        setBadgeSelection(tag: tag, selection: selection)
    }

    private func setBadgeSelection(tag: String, selection: DaySelection) {
        var dict = badgeDaySelectionsByTag
        dict[tag] = selection
        badgeDaySelectionsByTag = dict
    }

    /// Toggling a weekday keeps the on/off switch as it is:
    /// editing the days while off does not switch the tag
    /// back into a target.
    private func toggleBadgeWeekday(tag: String, weekday: Int) {
        var selection = badgeSelection(for: tag)
        var days = Set(selection.weekdays)
        if selection.kind != .weekly {
            let selections = badgeDaySelectionsByTag
            days = selections
                .effectiveSelection(for: tag)?.legacyWeekdays
                ?? (selection.kind == .linkedToAll
                    ? selections["すべて"]?.legacyWeekdays
                    : selection.legacyWeekdays)
                ?? []
        }
        if days.contains(weekday) { days.remove(weekday) } else { days.insert(weekday) }
        selection.kind = .weekly
        selection.weekdays = Array(days).sorted()
        setBadgeSelection(tag: tag, selection: selection)
    }

    /// The target scope for `day` under the unified day
    /// selections and registered periods.
    private func badgeTags(on day: Date) -> BadgeTargetScope {
        badgeDaySelectionsByTag.targetScope(
            on: day, overrides: dayPeriods)
    }

    private func renameBadgeWeekdayTag(_ old: String, to new: String) {
        if storedBadgeDaySelectionsByTag != nil {
            var selections = badgeDaySelectionsByTag
            if let selection = selections.removeValue(forKey: old), selections[new] == nil {
                selections[new] = selection
            }
            badgeDaySelectionsByTag = selections
            return
        }
        guard storedBadgeWeekdaysByTag != nil else { return }
        var dict = badgeWeekdaysByTag
        if let days = dict.removeValue(forKey: old) {
            dict[new] = (dict[new] ?? []).union(days)
        }
        badgeWeekdaysByTag = dict
    }

    private func removeBadgeWeekdayTag(_ tag: String) {
        var legacy = badgeTargetsByWeekday
        legacy = legacy.filter { $0.value != tag }
        badgeTargetsByWeekday = legacy
        if storedBadgeDaySelectionsByTag != nil {
            var selections = badgeDaySelectionsByTag
            selections.removeValue(forKey: tag)
            badgeDaySelectionsByTag = selections
            return
        }
        guard storedBadgeWeekdaysByTag != nil else { return }
        var dict = badgeWeekdaysByTag
        dict.removeValue(forKey: tag)
        badgeWeekdaysByTag = dict
    }

    private var todayBadgeTags: BadgeTargetScope {
        badgeTags(on: DayBoundary.logicalDate(for: Date()))
    }

    /// `tags` is passed in so a whole-list judgement decodes
    /// the badge settings once, not once per site.
    private func isInTodayBadgeScope(
        _ item: LinkItem, tags: BadgeTargetScope
    ) -> Bool {
        tags.includes(tags: item.tagNames)
    }

    private var badgeTargetItems: [LinkItem] {
        makeBadgeTargetItems(tags: todayBadgeTags)
    }

    private func makeBadgeTargetItems(
        tags: BadgeTargetScope
    ) -> [LinkItem] {
        store.items.filter { item in
            item.isArchived != true && !item.isOptionalSite
                && isInTodayBadgeScope(item, tags: tags)
        }
    }

    /// Optional sites in today's target scope: excluded from badge/completion/record
    /// targets, but finishing one counts as a bonus.
    private var badgeTargetTaskCards: [TaskCardData] {
        makeBadgeTargetTaskCards(
            allCards: taskStore.targetCards(),
            tags: todayBadgeTags)
    }

    private func makeBadgeTargetTaskCards(
        allCards: [TaskCardData], tags: BadgeTargetScope
    ) -> [TaskCardData] {
        allCards.filter { card in
            tags.includes(tag: card.effective.tag)
        }
    }

    private var optionalTargetItems: [LinkItem] {
        makeOptionalTargetItems(tags: todayBadgeTags)
    }

    private func makeOptionalTargetItems(
        tags: BadgeTargetScope
    ) -> [LinkItem] {
        store.items.filter { item in
            item.isArchived != true && item.isOptionalSite
                && isInTodayBadgeScope(item, tags: tags)
        }
    }

    /// All of today's targets finished, judged by state
    /// alone: done, 今日はやらない and 期限切れ all count
    /// as finished, archived and optional entries are not
    /// targets, and a paused completion does not finish its
    /// target (the remaining task does). At least one
    /// target must exist.
    private var isAllBadgeTargetsDone: Bool {
        isAllBadgeTargetsDone(
            targets: badgeTargetItems,
            taskTargets: badgeTargetTaskCards)
    }

    private func isAllBadgeTargetsDone(
        targets: [LinkItem], taskTargets: [TaskCardData]
    ) -> Bool {
        return (!targets.isEmpty || !taskTargets.isEmpty)
            && targets.allSatisfy {
                $0.isDoneToday || $0.isSkippedToday
            }
            && taskTargets.allSatisfy {
                ($0.isCompleted
                 && $0.occurrence.pausedCompletion != true)
                    || $0.isSkipped || $0.isExpired
            }
    }

    private func checkCompletionToast() {
        let allDone = isAllBadgeTargetsDone
        defer { wasAllDone = allDone }
        guard wasAllDone == false, allDone else { return }
        showingCompletionToast = true
        let token = UUID()
        completionToastToken = token
        Task {
            try? await Task.sleep(for: .seconds(3))
            if completionToastToken == token { showingCompletionToast = false }
        }
    }

    private static func dayKey(for date: Date) -> String {
        dayKey(forLogicalDay: DayBoundary.logicalDate(for: date))
    }

    /// Key for a date that is already the calendar date of a
    /// logical day (e.g. a day picked in the record calendar).
    /// Unlike `dayKey(for:)`, the day boundary is not applied
    /// again, so picking a day always edits that day's record.
    private static func dayKey(forLogicalDay logicalDay: Date) -> String {
        DayRecordRefresher.dayKey(forLogicalDay: logicalDay)
    }

    private func persistDayRecords() {
        if !dayRecordsLoaded { dayRecordsLoaded = true }
        // Day records are centre data in SQLite. Never create
        // the database from here (the startup gate owns that),
        // and a protected records unit is left untouched
        // inside `saveDayRecords`.
        guard CoreDatabase.databaseExists else { return }
        CoreDatabase.saveDayRecords(dayRecords)
    }

    private func pruneDailyNotePhotos() {
        DailyNotePhotoStore.pruneUnreferenced(
            referenced: Set(dayRecords.values.compactMap(\.dailyPhotoFileName)))
    }

    /// Saves one day's note (「今日の一言＋写真」). An empty memo
    /// with no photo deletes the note; the day's done/target
    /// record itself is kept. `photoData` is the editor's current
    /// compressed photo (nil = no photo); an unchanged photo keeps
    /// its existing file.
    private func saveDailyNote(logicalDay: Date, memo: String, photoData: Data?) {
        loadDayRecords()
        let key = Self.dayKey(forLogicalDay: logicalDay)
        var record = dayRecords[key] ?? DayRecord(doneCount: 0, targetCount: 0, hasSkipped: false)
        let trimmed = memo.trimmingCharacters(in: .whitespacesAndNewlines)
        record.memo = trimmed.isEmpty ? nil : trimmed
        if let photoData {
            let existingData = DailyNotePhotoStore.loadData(fileName: record.dailyPhotoFileName)
            if existingData != photoData {
                record.dailyPhotoFileName = DailyNotePhotoStore.save(data: photoData)
            }
        } else {
            record.dailyPhotoFileName = nil
        }
        dayRecords[key] = record
        persistDayRecords()
        pruneDailyNotePhotos()
        publishWidgetSnapshot()
        publishWatchSnapshot()
    }

    /// Pausing completes the current occurrence and creates a
    /// remaining task; that is not a "done", so it stays out of
    /// the done history seed.
    private func isPausedOccurrence(_ occurrence: TaskOccurrence) -> Bool {
        // Origin lookup: the remaining task counts even if it
        // has itself been deleted since the pause.
        taskStore.definitionsIncludingDeleted.contains { definition in
            definition.originDefinitionID == occurrence.definitionID
                && definition.createdAt >= (occurrence.completedAt ?? .distantPast).addingTimeInterval(-2)
        }
    }

    /// Entries recoverable from current data: each site's latest
    /// done date and every completed task occurrence.
    private func currentDoneHistorySeedEntries() -> [DoneHistoryEntry] {
        var entries: [DoneHistoryEntry] = []
        for item in store.items {
            guard let doneAt = item.doneAt else { continue }
            entries.append(DoneHistoryEntry(
                kind: .site, sourceID: item.id, name: item.title,
                logicalDay: DayBoundary.operationLogicalDay(at: doneAt),
                completedAt: doneAt))
        }
        // A completed occurrence is named by its frozen
        // version, and one whose definition was deleted
        // still counts in the record.
        let displayDefinitions =
            taskStore.displayDefinitionsByOccurrenceID()
        for occurrence in taskStore.occurrences
        where occurrence.status == .completed && !isPausedOccurrence(occurrence) {
            guard let definition = displayDefinitions[occurrence.id] else { continue }
            entries.append(DoneHistoryEntry(
                kind: .task, sourceID: occurrence.id,
                name: EffectiveTaskValues(
                    definition: definition, occurrence: occurrence).text,
                logicalDay: EffectiveTaskValues(
                    definition: definition,
                    occurrence: occurrence).hasScheduledDate
                    ? occurrence.scheduledDay
                    : (occurrence.finishedLogicalDay
                       ?? occurrence.scheduledDay),
                completedAt: occurrence.completedAt ?? occurrence.scheduledDay,
                completedAtKnown: occurrence.completedAt != nil))
        }
        return entries
    }

    private func seedDoneHistoryIfNeeded() {
        let displayDefinitions =
            taskStore.displayDefinitionsByOccurrenceID()
        DoneHistoryStore.seedIfNeeded(
            sites: store.items.map { (id: $0.id, name: $0.title, doneAt: $0.doneAt) },
            tasks: taskStore.occurrences
                .filter { $0.status == .completed && !isPausedOccurrence($0) }
                .compactMap { occurrence in
                    displayDefinitions[occurrence.id].map { definition in
                        (occurrenceID: occurrence.id,
                         name: EffectiveTaskValues(
                            definition: definition,
                            occurrence: occurrence).text,
                         scheduledDay: occurrence.scheduledDay,
                         completedAt: occurrence.completedAt)
                    }
                })
    }

    private func loadDayRecords() {
        guard !dayRecordsLoaded, dayRecords.isEmpty else {
            if !dayRecordsLoaded { dayRecordsLoaded = true }
            return
        }
        dayRecords = CoreDatabase.loadDayRecords()
        dayRecordsLoaded = true
    }

    private func saveTodayRecord() {
        loadDayRecords()
        let refreshed = DayRecordRefresher.refreshed(
            existing: dayRecords,
            items: store.items,
            taskCards: taskStore.targetCards(),
            occurrences: taskStore.occurrences,
            badgeTags: todayBadgeTags)
        if refreshed != dayRecords {
            dayRecords = refreshed
            persistDayRecords()
        }
    }

    private func prefetchOnWiFi() async {
        guard wifiPrefetch, checkAllIDs.isEmpty else { return }
        // Let the path monitor settle, then read its current paths
        // instead of trusting a judgement cached before foregrounding.
        try? await Task.sleep(for: .seconds(1))
        guard wifiPrefetch, checkAllIDs.isEmpty else { return }
        browserSession.refreshWiFiJudgement()
        let eligible = store.items.filter { item in
            guard item.isArchived != true, !item.isUpdateExcludedSite
            else { return false }
            if novelStore.isNovel(item) {
                // Novel domains use their own interval from the
                // last check, even if already checked today.
                let interval = novelStore.domainSettings(for: item)
                    .autoUpdateIntervalMinutes
                guard interval > 0 else { return false }
                if let last = item.lastCheckedAt,
                   Date().timeIntervalSince(last)
                       < TimeInterval(interval * 60) {
                    return false
                }
            } else if item.lastCheckedAt.map({
                DayBoundary.isSameLogicalDay($0, Date())
            }) ?? false {
                return false
            }
            let timing = store.effectiveTiming(for: item, global: globalCheckTiming)
            return timing == .always || timing == .wifiOnly
        }
        guard !eligible.isEmpty else { return }
        guard browserSession.isWiFi else {
            // Report a skipped prefetch once a day so a wrong Wi-Fi
            // judgement is visible without nagging on every foreground.
            let day = Self.dayKey(for: Date())
            if lastPrefetchSkippedNoticeDay != day {
                lastPrefetchSkippedNoticeDay = day
                beginCheckBatch(targets: [], skippedCount: eligible.count, manual: false)
            }
            return
        }
        let now = Date()
        let targets = eligible.filter { item in
            guard !browserSession.checkingIDs.contains(item.id) else { return false }
            return true
        }
        guard !targets.isEmpty else { return }
        for item in targets { lastPrefetchAttempts[item.id] = now }
        beginCheckBatch(targets: targets, skippedCount: 0, manual: false)
    }

    private func updateBadge() {
        guard !StartupGuard.blocksDerivedRebuild else { return }
        // Judge the targets once; the count and the entry
        // list are the same judgement.
        let countedSites = badgeCountModeRaw == "none" ? []
            : badgeTargetItems.filter { item in
                guard !item.isDoneToday && !item.isSkippedToday else { return false }
                if badgeCountModeRaw == "incomplete" { return true }
                return !(item.lastOpenedAt.map { DayBoundary.isSameLogicalDay($0, Date()) } ?? false)
            }
        let countedTasks = badgeCountModeRaw == "none" ? []
            : badgeTargetTaskCards.filter(\.isRemainingToday)
        let count = countedSites.count + countedTasks.count
        SurfaceActionReconciler.recordBadge(
            count: count,
            entryIDs: countedSites.map { "site-\($0.id.uuidString)" }
                + countedTasks.map { "task-\($0.id.uuidString)" }
        )
        Task {
            // Permission is requested on a fresh install's first launch or
            // when the user enables a notification feature. Existing users
            // are guided from Notification Settings instead of being
            // prompted here for badge-only access.
            try? await UNUserNotificationCenter.current().setBadgeCount(count)
        }
    }

    private func handlePendingIntentAction() {
        let defaults = UserDefaults.standard
        guard let action = defaults.string(forKey: "pocketLink.pendingIntentAction") else { return }
        let value = defaults.string(forKey: "pocketLink.pendingIntentValue") ?? ""
        defaults.removeObject(forKey: "pocketLink.pendingIntentAction")
        defaults.removeObject(forKey: "pocketLink.pendingIntentValue")
        switch action {
        case "openSite":
            if let id = UUID(uuidString: value), let item = store.items.first(where: { $0.id == id && $0.isArchived != true }) {
                open(item)
            }
        case "openTag":
            browsingItem = nil
            searchText = ""
            selectTagForEntrance(value)
        case "refresh", "refreshAll":
            browsingItem = nil
            searchText = ""
            selectTagForEntrance(value)
            showingTodayRemainingOnly = false
            requestCheckAll()
        case "todayRemaining":
            browsingItem = nil
            searchText = ""
            selectedTags = []
            showUntaggedOnly = false
            showingTodayRemainingOnly = true
        case "addTask":
            browsingItem = nil
            showingAddTask = true
        case "addSite":
            browsingItem = nil
            showingAdd = true
        default:
            break
        }
        updateBadge()
    }

    /// Fetch condition for a site's shared saved pages:
    /// the strictest among same-URL registrations.
    private func effectiveTiming(for item: LinkItem) -> CheckTiming {
        store.effectiveTiming(for: item, global: globalCheckTiming)
    }

    private func open(_ item: LinkItem) {
        store.markOpened(item)
        browserSession.open(
            item, timing: effectiveTiming(for: item)
        ) { id, date, kind in handleChecked(id, at: date, kind: kind) }
        browsingItem = item
    }

    /// Sequence mode targets the currently displayed tag/search condition.
    /// A tap keeps the old site-only behaviour; long-press chooses scope.
    private var sequenceTargets: [LinkItem] {
        visibleItems.filter { !$0.isDoneToday && !$0.isSkippedToday }
    }

    private var sequenceTaskTargets: [TaskCardData] {
        visibleTaskCards.filter(\.isRemainingToday)
    }

    private func startSequence(shuffled: Bool, scope: SequenceScope = .sites) {
        var entries: [SequenceEntry]
        switch scope {
        case .sites:
            entries = sequenceTargets.map { .site($0.id) }
        case .tasks:
            entries = sequenceTaskTargets.map { .task($0.id) }
        case .both:
            entries = visibleEntries.compactMap { entry in
                switch entry {
                case .site(let item):
                    return (!item.isDoneToday && !item.isSkippedToday) ? .site(item.id) : nil
                case .task(let card):
                    return card.isRemainingToday ? .task(card.id) : nil
                }
            }
        }
        guard !entries.isEmpty else {
            message = scope == .tasks ? "順番にやる対象のタスクはありません。" : (scope == .sites ? "順番にやる対象のサイトはありません。タスクは長押しで選べます。" : "順番にやる対象はありません。")
            return
        }
        if shuffled { entries.shuffle() }
        sequenceQueue = entries
        presentSequenceEntry()
    }

    private func presentSequenceEntry() {
        while let entry = sequenceQueue.first {
            switch entry {
            case .site(let id):
                guard let item = store.items.first(where: { $0.id == id }),
                      item.isArchived != true, !item.isDoneToday, !item.isSkippedToday else {
                    sequenceQueue.removeFirst()
                    continue
                }
                if sequenceTaskCard != nil {
                    sequenceTaskCard = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        guard sequenceQueue.first == entry, sequenceTaskCard == nil else { return }
                        open(item)
                    }
                } else if browsingItem != nil {
                    store.markOpened(item)
                    browserSession.open(
                        item, timing: effectiveTiming(for: item)
                    ) { id, date, kind in
                        handleChecked(id, at: date, kind: kind)
                    }
                } else {
                    open(item)
                }
                return
            case .task(let id):
                guard let card = taskStore.visibleCards().first(where: { $0.id == id }),
                      card.isRemainingToday else {
                    sequenceQueue.removeFirst()
                    continue
                }
                if browsingItem != nil {
                    browsingItem = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        guard sequenceQueue.first == entry, browsingItem == nil else { return }
                        sequenceTaskCard = card
                    }
                } else {
                    sequenceTaskCard = card
                }
                return
            }
        }
        sequenceTaskCard = nil
        browsingItem = nil
        showingCompletionToast = true
        let token = UUID()
        completionToastToken = token
        Task {
            try? await Task.sleep(for: .seconds(3))
            if completionToastToken == token { showingCompletionToast = false }
        }
    }

    private func sequenceAdvance(_ action: SequenceAction) {
        guard let entry = sequenceQueue.first else {
            sequenceTaskCard = nil
            browsingItem = nil
            return
        }
        switch action {
        case .end:
            sequenceQueue = []
            sequenceTaskCard = nil
            browsingItem = nil
            return
        case .later:
            guard sequenceQueue.count > 1 else { return }
            sequenceQueue.removeFirst()
            sequenceQueue.append(entry)
        case .done, .skipped, .paused:
            switch entry {
            case .site(let id):
                if let item = store.items.first(where: { $0.id == id }) {
                    if action == .done { undoableSiteDone(item, true) }
                    else if action == .skipped { undoableSiteSkip(item, true) }
                }
            case .task(let id):
                if let card = taskStore.visibleCards().first(where: { $0.id == id }) {
                    if action == .done { undoableTaskComplete(card) }
                    else if action == .skipped { undoableTaskSkip(card) }
                    else if action == .paused { pauseTask(card) }
                }
            }
            sequenceQueue.removeFirst()
        }
        presentSequenceEntry()
    }

    private func clearWebCache() {
        // Saved pages are kept: only WebKit's cache is cleared.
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
                Task { await updateWebsiteDataSize() }
            }
        }
    }

    private func importFile(_ result: Result<URL, Error>) {
        // Temporary copy of a chosen ZIP that includes
        // saved pages, kept for the restore; removed here
        // when the file turns out not to be a backup.
        var keptArchiveURL: URL?
        do {
            let url = try result.get()
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            // ZIP or JSON is decided by the contents, never
            // by the file name: a renamed backup still
            // restores, and whether saved pages are included
            // is decided by the catalogue inside the ZIP.
            let head = (try? FileHandle(forReadingFrom: url))
                .map { handle -> Data in
                    defer { try? handle.close() }
                    return handle.readData(ofLength: 4)
                } ?? Data()
            let isZip = head.count == 4
                && head[0] == 0x50 && head[1] == 0x4B
                && ((head[2] == 0x03 && head[3] == 0x04)
                    || (head[2] == 0x05 && head[3] == 0x06)
                    || (head[2] == 0x07 && head[3] == 0x08))
            let data: Data
            var savedPagesManifest: SavedPageBackupManifest?
            var pendingSavedPages:
                [SavedPageBackupManifest.PendingSavedPage]?
            if isZip {
                // An empty ZIP, one without the catalogue,
                // a broken one, or an unrelated ZIP is
                // rejected here, before anything is shown.
                let read = try BackupArchiveFile.read(at: url)
                data = read.backupJSON
                // 保存待ち is recorded in the catalogue
                // whether or not saved-page bodies are
                // included, so it is kept either way; the
                // catalogue itself (and the ZIP copy) is
                // kept only for a saved-page restore.
                pendingSavedPages =
                    read.manifest.pendingSavedPages
                if read.manifest.includesSavedPages {
                    savedPagesManifest = read.manifest
                    let copy = FileManager.default
                        .temporaryDirectory
                        .appendingPathComponent(
                            "backup-restore-\(UUID().uuidString).zip")
                    try FileManager.default.copyItem(
                        at: url, to: copy)
                    keptArchiveURL = copy
                }
            } else {
                data = try Data(contentsOf: url)
                // A generic task import file declares its format
                // name; route it to the add-only preview instead of
                // the backup restore. The whole file is checked
                // before anything is shown or added.
                if TaskImportParser.isImportFile(data) {
                    let result = TaskImportParser.parse(data)
                    if let preview = result.preview {
                        pendingTaskImport = preview
                    } else {
                        message = result.error
                            ?? "取り込みファイルを読み取れませんでした。"
                    }
                    return
                }
            }
            // New backups use ISO-8601 dates; older settings backups used
            // the default numeric date encoding, so try both. The
            // recorded labels come from whichever attempt
            // succeeded, never from a failed one.
            func decode<T: Decodable>(
                _ type: T.Type
            ) -> (value: T, missing: [String], unreadable: [String])? {
                let isoCollector = DecodeIssueCollector()
                let isoDecoder = JSONDecoder()
                isoDecoder.dateDecodingStrategy = .iso8601
                isoDecoder.userInfo[.decodeIssues] = isoCollector
                isoDecoder.userInfo[
                    .backupRestoreInitialValues] = true
                if let decoded = try? isoDecoder.decode(type, from: data) {
                    return (decoded, isoCollector.missing,
                            isoCollector.unreadable)
                }
                let numericCollector = DecodeIssueCollector()
                let numericDecoder = JSONDecoder()
                numericDecoder.userInfo[.decodeIssues] = numericCollector
                numericDecoder.userInfo[
                    .backupRestoreInitialValues] = true
                guard let decoded = try? numericDecoder.decode(
                    type, from: data) else {
                    return nil
                }
                return (decoded, numericCollector.missing,
                        numericCollector.unreadable)
            }
            loadDayRecords()
            // An empty file, unrelated JSON, or an empty
            // link list alone is not a backup: it must not
            // be accepted as an all-initial-values backup
            // (which a replace could turn into zero sites).
            // A genuine backup whose written items are
            // empty arrays still reads, because its known
            // keys are present.
            guard !data.isEmpty,
                  let raw = try? JSONSerialization
                    .jsonObject(with: data) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let combinedKeys: Set<String> = [
                "links", "settings", "dayRecords",
                "dailyNotePhotoDataByDayKey", "doneHistory",
                "pomodoroRecords", "siteStorage", "cookies",
                "deletionPendingLinks"
            ]
            let settingsKeys: Set<String> = [
                "displayMode", "initialCategory",
                "globalCheckTiming", "sortMode", "startupMode",
                "reminders", "signingEnabled", "signingHour",
                "signingMinute", "shortcutName", "categories",
                "globalPageZoom", "badgeTarget",
                "badgeTargetsByWeekday", "swipeSwapped",
                "badgeWeekdaysByTag", "badgeDaySelectionsByTag",
                "dayPeriodOverrides", "dayStyles",
                "badgeCountMode",
                "tagDisplayOrder", "tagColors",
                "hiddenFromTagBarTags", "excludedFromAllTags",
                "hideEmptyTags",
                "novelSettings", "novelProgress",
                "novelEpisodeLists", "novelEpisodeChains",
                "novelEpisodeChainStarts",
                "novelEpisodeChainEnds",
                "novelContentsRecords",
                "appearance", "behavior",
                "tasks", "notifications", "taskAddPermissions",
                "appLock", "shareSiteConfirmation",
                "backupMain", "backupSync",
                "backupSyncDestinations",
                "backupIncludeCookies",
                "backupCleanupAfterBackup",
                "pointsRecordRetentionDays",
                "photoCacheLimitMB",
                "backupSavedPagesFrequency",
                "backupSavedPagesEveryCount", "deletedTags",
                "diagnosticEnabled",
                "backgroundDiagnosticEnabled",
                "backgroundDiagnosticIncludeInBackup",
                "backgroundDiagnosticLines"
            ]
            var pending: PendingBackup?
            if let object = raw as? [String: Any] {
                let keys = Set(object.keys)
                if !keys.isDisjoint(with: combinedKeys) {
                    // Only the sides actually written are
                    // carried: a records-only file has no
                    // links / settings side to replace with
                    // initial values.
                    let linksWritten = object["links"] is [Any]
                    let settingsWritten =
                        (object["settings"] as? [String: Any])?
                            .isEmpty == false
                    let recordsWritten = !keys.isDisjoint(
                        with: ["dayRecords", "doneHistory",
                               "pomodoroRecords",
                               "siteStorage", "cookies",
                               "dailyNotePhotoDataByDayKey"])
                    let pendingWritten =
                        object["deletionPendingLinks"] is [Any]
                    let emptyLinksOnly = linksWritten
                        && (object["links"] as? [Any])?.isEmpty
                            == true
                        && !settingsWritten && !recordsWritten
                        && !pendingWritten
                    if !emptyLinksOnly,
                       linksWritten || settingsWritten
                        || recordsWritten || pendingWritten,
                       let result = decode(CombinedBackup.self) {
                        let combined = result.value
                        pending = PendingBackup(
                            links: linksWritten
                                ? combined.links : nil,
                            settings: settingsWritten
                                ? combined.settings : nil,
                            dayRecords: combined.dayRecords,
                            dailyNotePhotoDataByDayKey:
                                combined
                                    .dailyNotePhotoDataByDayKey,
                            doneHistory: combined.doneHistory,
                            pomodoroRecords:
                                combined.pomodoroRecords,
                            siteStorage: combined.siteStorage,
                            cookies: combined.cookies,
                            deletionPendingLinks:
                                combined.deletionPendingLinks,
                            missingLabels: result.missing,
                            unreadableLabels: result.unreadable)
                    }
                } else if !keys.isDisjoint(with: settingsKeys),
                          let result = decode(SettingsBackup.self) {
                    pending = PendingBackup(
                        links: nil, settings: result.value,
                        dayRecords: nil,
                        missingLabels: result.missing,
                        unreadableLabels: result.unreadable)
                }
            } else if let array = raw as? [Any], !array.isEmpty,
                      array.allSatisfy({
                          ($0 as? [String: Any])?["urlString"]
                              is String
                      }),
                      let result = decode([LinkItem].self),
                      !result.value.isEmpty {
                pending = PendingBackup(
                    links: result.value, settings: nil,
                    dayRecords: nil,
                    missingLabels: result.missing,
                    unreadableLabels: result.unreadable)
            }
            guard var pending else {
                throw CocoaError(.fileReadCorruptFile)
            }
            pending.savedPagesManifest = savedPagesManifest
            pending.pendingSavedPages = pendingSavedPages
            pending.savedPagesArchiveURL = keptArchiveURL
            pending.prepareForRestore()
            pendingBackup = pending
        } catch {
            if let keptArchiveURL {
                try? FileManager.default.removeItem(
                    at: keptArchiveURL)
            }
            message = "リストアできませんでした。バックアップのZIP／JSONファイルを選んでください。"
        }
    }
}


struct ImportBackupView: View {
    @Environment(\.dismiss) private var dismiss
    let backup: PendingBackup
    let preview: ImportPreview
    let onApply: (ImportOptions) -> Void
    @State private var options = ImportOptions()
    @State private var showingHolidayCalendarPicker = false
    @State private var showingHolidayCalendarPermission = false

    /// Destination calendar name written in the backup, when
    /// the file carries one. The identifier never travels,
    /// so the destination is chosen again here.
    private var backupHolidayCalendarName: String {
        backup.settings?.behavior?.holidayCalendarName ?? ""
    }

    private var hasLinksOrTags: Bool {
        // 保存待ち follows the links choice, so its
        // section (and the count in the preview) shows
        // even when the file carries no links or settings.
        backup.links != nil || backup.settings != nil
            || backup.pendingSavedPages != nil
    }
    private var hasTasks: Bool { backup.settings?.tasks != nil }
    private var hasNotifications: Bool { backup.settings != nil }
    private var hasNovel: Bool {
        backup.settings?.novelSettings != nil
            || backup.settings?.novelProgress != nil
            || backup.settings?.novelEpisodeLists != nil
            || backup.settings?.novelEpisodeChains != nil
            || backup.settings?.novelContentsRecords != nil
    }
    private var hasRecords: Bool {
        backup.dayRecords != nil || backup.doneHistory != nil
            || backup.pomodoroRecords != nil
            || backup.siteStorage != nil
            || backup.cookies != nil
    }
    private var hasAppearance: Bool { backup.settings != nil }

    var body: some View {
        NavigationStack {
            Form {
                if hasLinksOrTags {
                    Section("リンク・タグ") {
                        if let text = preview.linkText {
                            Text(text).font(.caption).foregroundStyle(.secondary)
                        }
                        modePicker(selection: $options.links)
                    }
                }
                if hasTasks {
                    Section("タスク") {
                        if let text = preview.taskText {
                            Text(text).font(.caption).foregroundStyle(.secondary)
                        }
                        modePicker(selection: $options.tasks)
                    }
                }
                if hasNotifications {
                    Section("通知") {
                        if let text = preview.notificationText {
                            Text(text).font(.caption).foregroundStyle(.secondary)
                        }
                        modePicker(selection: $options.notifications)
                    }
                }
                if hasNovel {
                    Section("小説") {
                        if let text = preview.novelText {
                            Text(text).font(.caption).foregroundStyle(.secondary)
                        }
                        modePicker(selection: $options.novel)
                        if options.novel == .add {
                            Picker("同じサイトの続き位置", selection: $options.novelConflict) {
                                ForEach(ImportConflictMode.allCases) { mode in
                                    Text(mode.label).tag(mode)
                                }
                            }
                            .tint(.primary)
                        }
                    }
                }
                if hasRecords {
                    Section("記録・スタンプ") {
                        if let text = preview.recordText {
                            Text(text).font(.caption).foregroundStyle(.secondary)
                        }
                        Picker("リストアのしかた", selection: $options.records) {
                            Text("統合").tag(ImportMode.add)
                            Text("置換").tag(ImportMode.replace)
                            Text("リストアしない").tag(ImportMode.skip)
                        }
                        .pickerStyle(.segmented)
                        if options.records == .add {
                            Picker("同じ記録", selection: $options.recordsConflict) {
                                ForEach(ImportConflictMode.allCases) { mode in
                                    Text(mode.label).tag(mode)
                                }
                            }
                            .tint(.primary)
                        }
                    }
                }
                if backup.settings?.taskAddPermissions != nil {
                    Section("タスク追加の許可") {
                        Toggle("許可設定もリストアする", isOn: $options.taskAddPermissions)
                        Text("リンクやショートカットからタスクを追加できる許可の設定です。チェックしたときだけリストアします。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if backup.settings?.appLock != nil {
                    Section("Face IDロック") {
                        Toggle("ロック設定もリストアする", isOn: $options.appLock)
                        Text("Face IDロックのオン・オフや、ロック中のウィジェット・通知・Apple Watchの表示の設定です。チェックしたときだけリストアします。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if hasAppearance {
                    Section("見た目・動作設定") {
                        if let text = preview.appearanceText {
                            Text(text).font(.caption).foregroundStyle(.secondary)
                        }
                        Toggle("適用する", isOn: $options.appearanceAndBehavior)
                        if options.appearanceAndBehavior,
                           !backupHolidayCalendarName.isEmpty {
                            Button {
                                Task {
                                    if await HolidayCalendarService
                                        .shared.requestFullAccess() {
                                        showingHolidayCalendarPicker = true
                                    } else {
                                        showingHolidayCalendarPermission = true
                                    }
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Text("休暇の登録先カレンダー")
                                        .foregroundStyle(.primary)
                                    Spacer(minLength: 8)
                                    Text(options.holidayCalendarName
                                         ?? "未選択")
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Text("バックアップでは登録先は「\(backupHolidayCalendarName)」でした。同じ名前のカレンダーを候補として出します。選ばなければ未選択になります。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false,
                                           vertical: true)
                        }
                        issueTexts
                    }
                }
                if !hasAppearance {
                    let labels = backup.initialValueLabels(
                        options: options)
                    if !labels.missing.isEmpty
                        || !labels.unreadable.isEmpty
                        || !backup.duplicateLabels.isEmpty {
                        Section("読み込みについて") {
                            issueTexts
                        }
                    }
                }
            }
            .navigationTitle("リストア")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("リストアする") {
                        onApply(options)
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showingHolidayCalendarPicker) {
                HolidayCalendarPickerView(
                    hintName: backupHolidayCalendarName,
                    selectedID: options.holidayCalendarID ?? ""
                ) { choice in
                    options.holidayCalendarID = choice?.id
                    options.holidayCalendarName = choice?.title
                }
            }
            .holidayCalendarPermissionAlert(
                isPresented: $showingHolidayCalendarPermission)
        }
    }

    @ViewBuilder
    private var issueTexts: some View {
        let labels = backup.initialValueLabels(options: options)
        if !labels.missing.isEmpty {
            Text("書かれていないため初期値になります: "
                 + labels.missing.joined(separator: "、"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if !labels.unreadable.isEmpty {
            Text("読めなかったため、その項目は読み込みません: "
                 + labels.unreadable.joined(separator: "、"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if !backup.duplicateLabels.isEmpty {
            Text("同じIDが重複していたため、後の分は読み込みません: "
                 + backup.duplicateLabels
                    .joined(separator: "、"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func modePicker(selection: Binding<ImportMode>) -> some View {
        Picker("リストアのしかた", selection: selection) {
            ForEach(ImportMode.allCases) { mode in
                Text(mode.label).tag(mode)
            }
        }
        .pickerStyle(.segmented)
    }
}

struct BulkTagView: View {
    @Environment(\.dismiss) private var dismiss
    let items: [LinkItem]
    let categories: [String]
    let onApply: (Set<UUID>, Set<String>) -> Void
    @State private var selectedIDs: Set<UUID> = []
    @State private var selectedTags: Set<String> = []
    var body: some View {
        NavigationStack {
            List {
                Section("タグ") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(categories, id: \.self) { tag in
                                Button { if selectedTags.contains(tag) { selectedTags.remove(tag) } else { selectedTags.insert(tag) } } label: {
                                    HStack(spacing: 4) { if selectedTags.contains(tag) { Image(systemName: "checkmark") }; Text(tag) }
                                }.buttonStyle(.bordered).tint(selectedTags.contains(tag) ? .teal : .gray)
                            }
                        }.padding(.vertical, 2)
                    }
                }
                Section("サイト") {
                    ForEach(items) { item in
                        Button { if selectedIDs.contains(item.id) { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) } } label: {
                            HStack { Image(systemName: selectedIDs.contains(item.id) ? "checkmark.circle.fill" : "circle"); Text(item.title).foregroundStyle(.primary); Spacer() }
                        }
                    }
                }
            }
            .navigationTitle("一括タグ付け")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("適用") { onApply(selectedIDs, selectedTags); dismiss() }
                        .disabled(selectedIDs.isEmpty || selectedTags.isEmpty)
                }
            }
        }
    }
}

extension URL: @retroactive Identifiable { public var id: String { absoluteString } }





/// Room backdrop that is always visible (no setting needed), in light and dark mode.
struct ChangelogView: View {
    @Environment(\.dismiss) private var dismiss
    private let entries: [(version: String, items: [String])] = [
        ("7.109", ["小説の目次と表示切替を見直しました。", "先取り件数を更新の種類ごとに決められるようにしました。", "開いているページを登録できるようにしました。"]),
        ("7.108", ["設定画面の説明を見直しました。"]),
        ("7.107", ["過ごし方の期間変更と編集を見直しました。", "過ごし方の全体確認カレンダーを追加しました。"]),
        ("7.106", ["同期コピー先を複数登録できるようにしました。", "小説画面の表示切替と、ちらちらする問題を見直しました。", "設定画面の説明を見直しました。"]),
        ("7.105", ["一覧画面のスクロールを見直しました。", "小説の話数をテーブルに持ち、保存したページごとに一覧の数字が変わるようにしました。", "設定に「写真キャッシュの上限」を追加しました。", "背景写真の読み直しを見直しました。"]),
        ("7.104", ["小説画面の右上メニューがちらちらする問題を直しました。", "一覧から更新したときに本文テキストを抽出するようにしました。", "タスクの編集画面からタスク追加リンクを送れるようにしました。", "小説の開くときの表示をドメインとサイトの両方で設定できるようにしました。", "既定がない小説ドメインへ、他のドメインの設定を選んで追加できるようにしました。"]),
        ("7.103", ["テキスト表示の動きを見直しました。"]),
        ("7.102", ["診断画面のスイッチを上にまとめ、記録はタップするまで隠すようにしました。"]),
        ("7.101", ["保存ページが保存できない問題を直しました。"]),
        ("7.100", ["あとで知らせる通知と、診断の記録を見直しました。"]),
        ("7.99", ["過ごし方を増やせるようにしました。"]),
        ("7.98", ["過ごし方ごとに、未完了通知を始める時刻を設定できるようにしました。サイト更新が時間切れになる問題を直しました。"]),
        ("7.97", ["小説画面を見直しました。"]),
        ("7.96", [
            "小説画面の話数表示をすっきりさせました。ポモドーロの環境音は、実録音をダウンロードして使う形にしました。ダウンロードしていない環境音は選択できず、選択中の環境音が未ダウンロードのときは鳴らないだけで、ダウンロードすれば鳴るようになります。",
        ]),
        ("7.95", [
            "新規インストールと設定初期化時の初期値を見直しました。署名通知とバックアップ通知、ヘルスケア（週ごと・1日2,000歩）を最初からオンにし、表示形式、取得条件、日替わり時刻、バッジ、ウィジェットとApple Watchの表示範囲、ロック画面の操作、Dynamic Islandの表示する文字数（4文字）と件数の書き方（数字のみ）を変更しました。天気の場所は最初から入れず、データ画面の診断は閉じた状態で開きます。設定の「天気タスク」を「天気」に、「天気でタスクを出す」を「天気でタスクを作成する」に変更しました。未来一覧の繰り返しの作成予定に開始日を追加し、日数の選択肢に120日と180日を追加しました。",
        ]),
        ("7.94", [
            "新規インストールと設定初期化時の初期値を見直しました。署名通知とバックアップ通知、ヘルスケア（週ごと・1日2,000歩）を最初からオンにし、表示形式、取得条件、日替わり時刻、バッジ、ウィジェットとApple Watchの表示範囲、ロック画面の操作を変更しました。天気の場所は最初から入れず、データ画面の診断は閉じた状態で開きます。設定の「天気タスク」を「天気」に、「天気でタスクを出す」を「天気でタスクを作成する」に変更しました。",
        ]),
        ("7.93", [
            "アルファポリスを小説の初期ドメインに追加しました。",
        ]),
        ("7.92", [
            "小説ページ正規表現に、ドメインを含むURL全体も書けるようにしました。",
            "ベリーズカフェを小説の初期ドメインに追加しました。",
            "小説設定で、足りない初期ドメインを追加し直せるようにしました。",
        ]),
        ("7.91", [
            "iloaderでIPAを直接入れた場合でも、ウィジェットやポモドーロ、共有シートからの追加が連動するようにしました。",
        ]),
        ("7.90", [
            "iloaderでIPAを直接入れた場合でも、ウィジェットやポモドーロ、共有シートからの追加が連動するようにしました。",
        ]),
        ("7.89", [
            "iloaderでIPAを直接入れた場合でも、ウィジェットやポモドーロ、共有シートからの追加が連動するようにしました。",
        ]),
        ("7.88", ["ポモドーロの終了音と時報の音に「なし」を追加しました。通知は出ますが音は鳴りません。"]),
        ("7.87", ["小説ドメイン設定で、「初期文言を登録」と「本文・目次の文言をクリア」を本文・目次の枠の外へ移しました。", "一覧で更新して基準ページを読み込んだ小説サイトは、開いていなくても話数を表示するようにしました。", "サイト表示の右上メニューに「編集」を追加しました。"]),
        ("7.86", ["時報を削除するときの確認をなくしました。", "長いチャイムの後半を、学校チャイムの「ソ・レ・ミ・ド」に直しました。", "時報とポモドーロ終了音で選べる音に「ピピッ」を追加しました。"]),
        ("7.85", ["通知設定で、時報をリマインダーの下へ移動しました。", "時報とポモドーロ終了音で選べる音に、長いチャイム・鳩時計・木琴・ピアノ・電子音・柱時計・オルゴール・小鳥を追加しました。", "小説の目次前へ・次へ文言を設定できるようにし、目次を表示している間のページ送りに使うようにしました。"]),
        ("7.84", ["小説画面でサイトメニューがチラチラし、「このサイトを閉じる」が反応しにくくなる問題を直しました。", "前へ・次へ判定でidとclassも使えるようにし、カクヨムと小説家になろうの前へ・次へリンクを初期文言へ追加しました。"]),
        ("7.83", ["前へ・次へ文言ごとに完全一致・前方一致・後方一致・部分一致を選べるようにし、優先順位の並び替えと文言のクリアもできるようにしました。"]),
        ("7.82", ["ポモドーロの集中終了・休憩終了ごとに、知らせ方と音を選べるようにしました。", "通知設定に時報を追加し、時刻ごとに対象の日・鳴らし方・音・メモを設定できるようにしました。", "タスク用タグの未完了通知ルールが、一覧で通常ルールのように表示される問題を直しました。", "小説サイトの追加・編集画面を本文と目次に分け、基準ページURLと目次URLが分かるようにしました。", "小説ドメイン設定の前へ・次へ文言と小説ページ正規表現を、閉じられるようにしました。"]),
        ("7.81", ["小説サイトの基準ページURLと目次URLを分け、目次ページを複数登録して本文と目次を切り替えられるようにしました。", "小説の話数表示を「10/60(40)」のようにし、総数と保存できている一番先が分かるようにしました。", "保存ページの削除とお掃除確認を見直し、共有している保存ページを全部消すときに本文が残る問題を直しました。", "前へ・次へ判定をドメイン設定で確認・追加できるようにしました。"]),
        ("7.80", ["Dynamic Islandでくまが灰色の四角になる問題を直し、未完了の展開表示で件数が切れないようにし、設定名を『トマトを表示』に変えました。"]),
        ("7.79", ["未完了のロック画面でトマトボタンを表示しない設定を追加し、キャラクターも表示しないときは一番下の行を詰めるようにしました。"]),
        ("7.78", ["バックアップの世代数に60世代と90世代を追加し、裏処理の診断記録を追加しました。"]),
        ("7.77", ["未完了通知ルールで通常の日と休みの日を分けられるようにし、通知ルールを複製できるようにしました。"]),
        ("7.76", ["0件のときの固定テキストの既定値を「完了」にしました。", "ロック画面の0件表示で、トマト・キャラクター・文言を同じ行に表示するようにしました。"]),
        ("7.75", ["再起動直後に保存データを読めない場合、読み直せるようにしました。", "データ確認画面のボタンを大きく離しました。", "使われていない表示用コピーを自動で整理するようにしました。", "横に並んだボタンが一緒に動く問題を直しました。", "ロック画面の0件表示とDynamic Islandの表示を見直しました。"]),
        ("7.74", ["ロック画面の0件表示で、文言とキャラクターを縦中央に表示するようにしました。", "診断からLive Activityを作り直せるようにしました。", "診断を消せるようにし、表示を見直しました。"]),
        ("7.73", ["アプリを前面に戻したときに、Dynamic Islandへ表示が戻るように見直しました。"]),
        ("7.72", ["直近0件・未完0件のロック画面と表示例で、文言とキャラクターを縦中央に表示するようにしました。", "アプリを前面に戻したときに、未完了表示がDynamic Islandへ戻るように見直しました。", "中サイズとスタンバイのポモドーロウィジェットで、トマトと段階名の表示を見直しました。"]),
        ("7.71", ["小さいポモドーロウィジェットの段階名と残り時間が重なる表示を直しました。"]),
        ("7.70", ["ポモドーロと開始中の残り時間・経過時間とボタンの表示、未完了表示の表示例とキャラクターの位置、ポモドーロ記録一覧とテンプレート欄を見直しました。"]),
        ("7.69", ["ポモドーロの残り時間とボタンの表示、未完了表示の右の数字と表示例、記録一覧の検索条件を見直し、操作が止まりにくくなるよう直しました。"]),
        ("7.68", ["Dynamic Islandとポモドーロの表示を見直しました。"]),
        ("7.67", ["ポモドーロの集中・休憩時間の記録と、通信中表示・Dynamic Island展開表示を見直しました。"]),
        ("7.66", ["ポモドーロの自動開始後の同期と、ウィジェット・Live Activity・通信中表示を見直しました。"]),
        ("7.65", ["長いタイトルの表示、Dynamic Islandの0件表示、ポモドーロのプリセット名と環境音を見直しました。"]),
        ("7.64", ["ポモドーロのプリセットと環境音、ウィジェットの操作とアイコン、日付なしタスク、大きい文字表示、タイトルの省略表示を見直しました。"]),
        ("7.63", ["通信中表示と進捗バーの幅と位置を直しました。"]),
        ("7.62", ["通信中表示と進捗バーの位置を直しました。"]),
        ("7.61", ["通信中表示と進捗バーを追加し、画面のチラチラと設定画面の開閉状態を直しました。"]),
        ("7.60", ["起動時に画面が黒くなる問題を直しました。"]),
        ("7.59", ["ポモドーロのプリセット・自動開始・環境音と、通信中表示を追加しました。"]),
        ("7.58", ["過去のタスク一覧と、タスクから新規作成・テンプレート保存できる入口を見直しました。"]),
        ("7.57", ["休みの日のカレンダー登録と、当日の区分変更時のタスク反映を直しました。"]),
        ("7.56", ["直近がないときのDynamic Island表示を直し、0件のときの表示を設定できるようにしました。"]),
        ("7.55", ["休みの日を選んだカレンダーへ登録できるようにしました。"]),
        ("7.54", ["保存ページが目録だけ残る問題の診断と、保存成功の確認を見直しました。"]),
        ("7.53", ["ウィジェットの日替わり表示と操作を見直し、小物・マフラーと文字サイズ・色の設定を見本とそろえました。"]),
        ("7.52", ["設定→データに保存内容の内訳を追加し、保存ページをサイト別・話ページ単位で確認できるようにしました。"]),
        ("7.51", ["小説の先取りを作品トップから始めるとき、目次の1話目から取得するようにし、取得できないまま止まる問題を直しました。登録URLを変更するときは、保存ページと続き位置が削除されることを確認するようにしました。"]),
        ("7.50", ["シンプル一覧で、やらないにしたタスクの行だけ高くなる問題を直しました。"]),
        ("7.49", ["小説の先取りが途中で止まる問題と、取得直後に一覧へ話数が出ない問題を直し、先取りで読んでいる位置が進まないようにしました。"]),
        ("7.48", ["小説の先取り基準『保存済みのページ』で、保存ページを消したあとは1ページ目から取り直すようにしました。直近のタスクの通知が作られないことがある問題を直し、通知は署名を先に、残りは近い順に入れるようにしました。"]),
        ("7.47", ["個別通知からタスクとサイトを直接開けるようにし、保存ページを全部消したときに最大話数も消すようにしました。"]),
        ("7.46", ["小説の話数を前後のつながりで数えるようにし、位置が分からないときは『?』と表示します。未保存のページでは別の保存ページを表示しないようにしました。"]),
        ("7.45", ["保存ページを同じURLで共有し、オフラインで開けなかったページを保存待ちに入れるようにしました。ログイン画面で前の保存を残し、保存ページの記録も離れる前に回収します。"]),
        ("7.44", ["更新直後にデータを読めない画面が出る不具合を直しました。"]),
        ("7.43", ["過去のタスク一覧と、タグを『すべて』に含めるかどうかを設定できるようにしました。ポイントの二重付与を防ぎ、通知を開けたあとに消えるようにし、終わったデータの再表示を3段階にしました。"]),
        ("7.42", ["設定とバックアップの仕組みを整理し、保存ページも含めたZIPバックアップを作れるようにしました。タグ編集画面を追加し、対象にする／しないと対象の日を分けて設定できるようにしました。"]),
        ("7.41", ["アプリの動作を軽くし、小説の先取り基準『保存済みのページ』が一番先の保存済み話の次から取るように直しました。先取り件数の初期値は1件です。"]),
        ("7.40", ["サイトやタスクなどの保存方法をSQLiteに変え、タグや繰り返し設定を消しても過去分が残るようにしました。対象がないタグを隠す設定も追加しました。"]),
        ("7.39", ["再生・シャッフルと、一覧下の並び替え・追加ボタンの外側の背景を消し、丸いボタンだけが見えるようにしました。"]),
        ("7.38", ["小説ドメイン設定から登録済みサイトを開いて、ログインや確認画面を進められるようにしました。更新確認でも同じCookieを使うようにし、タスク編集の前後切り替えと未来一覧からのタスク作成を直しました。"]),
        ("7.37", ["タスク編集画面で前後のタスクへ切り替えられるようにし、未来のタスク一覧に日付の区切りを付けました。繰り返し設定のタイトルをそろえ、作成予定の日数の初期値を7日にしました。"]),
        ("7.36", ["タスクの期限まわりのよく使う組み合わせをプリセットで選べるようにし、今回分だけショートカットを設定できるようにしました。"]),
        ("7.35", ["日替わり処理で前日分の通知を消すかどうかを設定できるようにしました。"]),
        ("7.34", ["リマインダーの繰り返しをタスクと同じにして条件を付け、未完了通知の初期ルールを見直しました。初期未完了通知を登録し直し、未完了通知の順番を変えられるようにしました。"]),
        ("7.33", ["通知ルールにメモを付け、個別通知に使われる全体ルールが分かるようにしました。"]),
        ("7.32", ["通知ルールで、まとめ通知と個別通知を別々にオン・オフできるようにしました。"]),
        ("7.31", ["繰り返しタスクの一覧を、種類と間隔ごとに分けて見やすくしました。"]),
        ("7.30", ["未来のタスクと繰り返しタスクの一覧を見やすくし、繰り返しの作成予定も見られるようにしました。"]),
        ("7.29", ["起動時にデータの連動を確認し、お掃除確認を追加しました。", "Dynamic Islandのキャラクター表示を設定の「キャラクター」だけにし、開始中の切り替え位置を移しました。"]),
        ("7.28", ["繰り返しの種類と、タスクの取り込みを追加しました。"]),
        ("7.27", ["Dynamic Islandの展開表示の件数をキャラクターの右に出し、表示が続かないことがある問題を直しました。", "未来のタスク一覧を独立したタスクだけにし、繰り返しから日付を選んでタスクを作れるようにしました。", "更新結果などの表示を検索バーの上に出すようにしました。", "予定日と開始時刻を日替わり時刻で判定するよう直しました。", "初期サイトに座りっぱなし3分ストレッチを追加しました。"]),
        ("7.26", ["繰り返しタスクと未来のタスクの一覧を追加し、今回分の日付を変更できるようにしました。"]),
        ("7.25", ["Dynamic Islandの展開表示で、件数を右上に出すようにしました。"]),
        ("7.24", ["Dynamic Islandの展開表示の左上に、キャラクターと件数を出すようにしました。"]),
        ("7.23", ["固定テキストの編集画面が閉じてしまう不具合を直しました。"]),
        ("7.22", ["一覧の表示と並び替え、ショートカットの起動、保存ページの取り直しを見直しました。"]),
        ("7.21", ["Dynamic Islandの表示を自由に書けるようにしました。"]),
        ("7.20", ["キャラクターを追加しました。"]),
        ("7.19", ["Dynamic Islandの小さい表示に、固定テキストを表示できるようにしました。"]),
        ("7.18", ["古いバックアップでも設定を読み込めるようにし、初期値になる設定を復元前に表示するようにしました。", "初期サイトを追加し直せるようにしました。", "繰り返しタスクを今回分だけ編集できるようにしました。"]),
        ("7.17", ["表示例とDynamic Islandの表示を見直しました。"]),
        ("7.16", ["更新と同期の仕組みを見直しました。"]),
        ("7.15", ["小説の先取りと保存ページの消し方を見直しました。"]),
        ("7.14", ["Live Activityと一覧の表示を見直しました。"]),
        ("7.13", ["Live ActivityとDynamic Islandの設定を見直しました。"]),
        ("7.12", ["一覧とLive Activityの表示を見直しました。"]),
        ("7.11", ["Dynamic Islandの表示と設定を見直しました。"]),
        ("7.10", ["Live Activityと通知の表示を見直しました。"]),
        ("7.09", ["Live Activityと通知の表示を見直しました。"]),
        ("7.08", ["Live Activityの設定とタスクの操作を見直しました。"]),
        ("7.07", ["キャラクターの表示を見直しました。"]),
        ("7.06", ["背景キャラクターとDynamic Islandの表示を見直しました。"]),
        ("7.05", ["通知とLive Activityの表示を見直しました。"]),
        ("7.04", ["Live ActivityとDynamic Islandの表示を見直しました。"]),
        ("7.03", ["Live ActivityとDynamic Islandの設定を見直しました。"]),
        ("7.02", ["Live Activityの表示を見直しました。"]),
        ("7.01", ["Live Activityとバックアップを見直しました。"]),
        ("7.00", ["ウィジェットの表示を見直しました。"]),
        ("6.99", ["タスクの表示を見直しました。"]),
        ("6.98", ["ショートカットの作り方を見直しました。"]),
        ("6.97", ["日替わり処理とタスクの設定を見直しました。"]),
        ("6.96", ["バックアップをiCloudへ同期コピーできるようにしました。"]),
        ("6.95", ["設定画面を見直しました。"]),
        ("6.94", ["ウィジェットの表示を見直しました。"]),
        ("6.93", ["キャラクターを追加しました。"]),
        ("6.92", ["テーマの表示を見直しました。"]),
        ("6.91", ["設定画面を見直しました。"]),
        ("6.90", ["ウィジェットの文字サイズを設定できるようにしました。"]),
        ("6.89", ["カレンダーの操作を見直しました。"]),
        ("6.88", ["初期サイトを追加しました。"]),
        ("6.87", ["ポモドーロの表示を見直しました。"]),
        ("6.86", ["ウィジェットの表示を見直しました。"]),
        ("6.85", ["ウィジェットの表示を見直しました。"]),
        ("6.84", ["設定画面と一覧の表示を見直しました。"]),
        ("6.83", ["初期サイトのリンクを見直しました。"]),
        ("6.82", ["共有メニューを見直しました。"]),
        ("6.81", ["アーカイブの共有を見直しました。"]),
        ("6.80", ["バックアップとリストアを見直しました。"]),
        ("6.79", ["バックアップ設定を見直しました。"]),
        ("6.78", ["設定画面を見直しました。"]),
        ("6.77", ["設定画面を見直しました。"]),
        ("6.76", ["設定画面を見直しました。"]),
        ("6.75", ["天気タスクとヘルスケア連携を見直しました。"]),
        ("6.74", ["更新できない問題を直しました。"]),
        ("6.73", ["作業の記録方法を見直しました。"]),
        ("6.72", ["スタンバイ表示とポモドーロのショートカットを追加しました。"]),
        ("6.71", ["Face IDロックを追加しました。"]),
        ("6.70", ["取り消しと文字サイズの設定を追加しました。"]),
        ("6.69", ["共有シートからサイトを追加できるようにしました。"]),
        ("6.68", ["バックエンドで動くショートカットを追加しました。"]),
        ("6.67", ["タスクに期限を追加しました。"]),
        ("6.66", ["通常の日と休みの日を設定できるようにしました。"]),
        ("6.65", ["今日の一言を追加しました。"]),
        ("6.64", ["Apple Watchとヘルスケア連携を見直しました。"]),
        ("6.63", ["設定画面を見直しました。"]),
        ("6.62", ["タスクの初期値を見直しました。"]),
        ("6.61", ["今日の飾りを表示するかどうか選べるようにしました。"]),
        ("6.60", ["通知の間隔に加算式を追加しました。"]),
        ("6.59", ["ウィジェットの表示を見直しました。"]),
        ("6.58", ["ウィジェットの表示を見直しました。"]),
        ("6.57", ["ウィジェットの表示を見直しました。"]),
        ("6.56", ["ウィジェットの表示を見直しました。"]),
        ("6.55", ["ウィジェットの表示を見直しました。"]),
        ("6.54", ["ウィジェットとDynamic Islandの文字とボタンを大きくしました。"]),
        ("6.53", ["Dynamic Islandの表示を設定できるようにしました。"]),
        ("6.52", ["ウィジェットとLive Activityを見直しました。"]),
        ("6.51", ["設定画面を見直しました。"]),
        ("6.50", ["テーマを追加しました。"]),
        ("6.49", ["ウィジェットを見直しました。"]),
        ("6.48", ["共有を見直しました。"]),
        ("6.47", ["設定画面を見直しました。"]),
        ("6.46", ["ポモドーロと共有を見直しました。"]),
        ("6.45", ["設定画面を見直しました。"]),
        ("6.44", ["背景写真を設定できるようにしました。"]),
        ("6.43", ["ロック画面表示を追加しました。"]),
        ("6.42", ["表示とウィジェットを見直しました。"]),
        ("6.41", ["タスクの一時停止を追加しました。"]),
        ("6.40", ["一覧と再生を見直しました。"]),
        ("6.39", ["インストール方法を見直しました。"]),
        ("6.38", ["インストール方法を見直しました。"]),
        ("6.37", ["通知の名前を見直しました。"]),
        ("6.36", ["ウィジェットの表示を見直しました。"]),
        ("6.35", ["開始ボタンとポモドーロタイマーを追加しました。"]),
        ("6.34", ["長押しメニューを追加しました。"]),
        ("6.33", ["ウィジェットと季節テーマを追加しました。"]),
        ("6.32", ["設定の書き出しファイル名を見直しました。"]),
        ("6.31", ["週の報告と書き出し・読み込みを見直しました。"]),
        ("6.30", ["アプリアイコンを追加しました。"]),
        ("6.29", ["Apple Watchに対応しました。"]),
        ("6.28", ["タスクを追加できるようにしました。"]),
        ("6.27", ["通知設定を追加しました。"]),
        ("6.26", ["通信判定と保存ページ表示を見直しました。"]),
        ("6.25", ["未読表示を見直しました。"]),
        ("6.24", ["話数指定を見直しました。"]),
        ("6.23", ["カードの表示内容を見直しました。"]),
        ("6.22", ["保存処理を見直しました。"]),
        ("6.21", ["一覧の表示を短くしました。"]),
        ("6.20", ["登録サイトと設定を、別々に初期状態に戻せるようにしました。"]),
        ("6.19", ["保存がうまくいかないのを調整しました。"]),
        ("6.18", ["通信できないときに、保存したページが表示されないのを直しました。"]),
        ("6.17", ["更新対象がないときに、ぐるぐるが消えないのを直しました。"]),
        ("6.16", ["更新が失敗になることがあるのを直し、設定の容量表示とキャッシュ削除の動きを直しました。"]),
        ("6.15", ["設定画面が勝手に閉じないようにしました。"]),
        ("6.14", ["ページの保存が正しく動いていなかったのを修正しました。"]),
        ("6.13", ["更新結果のキャッシュ判定を元に戻しました。個別更新でも結果を表示します。"]),
        ("6.12", ["更新結果のキャッシュ判定をさらに直し、個別更新でも結果を表示するようにしました。"]),
        ("6.11", ["更新結果のキャッシュ判定をさらに直しました。変わっていないことが確認できた場合だけ、キャッシュとして表示します。"]),
        ("6.10", ["更新結果のキャッシュ判定をさらに直しました。変わっていないことが確認できた場合だけ、キャッシュとして表示します。"]),
        ("6.9", ["更新結果のキャッシュ判定を直しました。変わっていないことが確認できた場合だけ、キャッシュとして表示します。"]),
        ("6.8", ["更新結果で、新しく取得した数とキャッシュのままだった数を分けて表示するようにしました。"]),
        ("6.7", ["タグ移動の不具合を直し、小説モードのTOP・戻る、話数表示、自動送りモード変更を改善しました。VPN使用時のWi-Fi判定と、更新結果の表示も直しました。"]),
        ("6.6", ["小説モードの自動送りとTOP移動、ページ位置の復元を直しました。更新のお知らせからSideStoreを直接開くボタンはなくしました。"]),
        ("6.5", ["小説モードで目次や続き位置の不具合を直し、自動送りの切り替え、秒数変更、話数表示と話数指定に対応しました。文字サイズは変更しないを既定にしました。"]),
        ("6.3", ["小説モードを追加しました。続き位置、前へ・次へ、自動送り、文字サイズと背景色、未読の印に対応しました。"]),
        ("6.2", ["設定から署名更新ショートカットを実行できるようにしました。"]),
        ("6.1", ["勉強サイトのリンクを新しい住所へ移し、登録済みのリンクも自動で差し替えるようにしました。"]),
        ("6.0", ["かわいいキャラクター・アイテム・アイコンを増やし、解放されたら設定アイコンに赤いポッチが出るようにしました。済みにした瞬間の演出、背景画像、下に引っ張って更新、更新対象から外す設定も追加しました。挨拶の時間帯やタグ欄の動きなども直しました。"]),
        ("5.31", ["バッジをなしにできるようにしました。"]),
        ("5.30", ["バッジの数を選べるようにしました。"]),
        ("5.29", ["毎日雑学とことわざ・四字熟語のタグを勉強にしました。"]),
        ("5.28", ["キャラクターの表示を直しました。"]),
        ("5.27", ["マニュアルへのリンクを追加しました。"]),
        ("5.26", ["キャラクターとプルダウンを見やすくしました。"]),
        ("5.25", ["タグ画面のメニューを見やすくしました。"]),
        ("5.24", ["タグ画面の「毎日」と「なし」をメニューにまとめました。"]),
        ("5.23", ["一言と進捗の表示を切り替えられるようにしました。"]),
        ("5.22", ["一言をタップで全文表示できるようにしました。"]),
        ("5.21", ["サイト一覧の任意表示を見やすくしました。"]),
        ("5.20", ["サイト一覧の表示を詰めました。"]),
        ("5.19", ["更新内容の記載を整えました。"]),
        ("5.18", ["最終確認日時を見やすくしました。"]),
        ("5.17", ["サイト一覧の表示をすっきりさせました。"]),
        ("5.16", ["タグ追加を右端に固定し、空きエリアのスワイプでタグを移動できるようにしました。"]),
        ("5.15", ["タグ画面の「毎日」と「なし」を見やすくしました。"]),
        ("5.14", ["背景のキャラクターを大きくしました。"]),
        ("5.13", ["タグ画面を1つにまとめ、背景にキャラクターを大きく出せるようにしました。プルダウンも見やすくしました。"]),
        ("5.12", ["『朝刊の活用術ナレッジ』の名前を『活用術ナレッジ』に短くしました。"]),
        ("5.11", ["タグの切り替えをしやすくしました。長押しでAND検索に追加できます。"]),
        ("5.10", ["設定画面をさらに整理しました。バッジ対象はタグごとに曜日を選べるようにし、サイトタブを追加しました。テーマカラーなどもプルダウンで選べるようにしました。"]),
        ("5.9", ["記録画面でもキャラクター非表示設定を反映し、部屋のタイトル表示をなくしました。"]),
        ("5.8", ["部屋のタイトル表示をなくしました。"]),
        ("5.7", ["設定画面を整理しました。表示・動作・対象・タグ・データに分け、クイック操作は上部のアイコンにまとめました。"]),
        ("5.6", ["設定画面の上の表示を、タブに合わせて変えるようにしました。"]),
        ("5.5", ["上部のメニューをなくして、設定にまとめました。"]),
        ("5.4", ["既定サイトに『朝刊の活用術ナレッジ』を追加しました。"]),
        ("5.3", ["更新内容の記載を整えました。"]),
        ("5.2", ["キャラクター非表示でも再生・シャッフルがタグ行に残るようにしました。タイトル右の画像からキャラクター設定を開けるようにし、検索まわりの表示とキャンセルの押しやすさも直しました。"]),
        ("5.1", ["編集画面の「確認タイミング」を「更新タイミング」に名前を変えました。"]),
        ("5.0", ["暗めテーマ、今日は消す表示、タグなし絞り込み、アイコン6種、キャラクターやお着替えの段階解放、毎週リマインダーを追加しました。設定から更新内容も見られるようにしました。"]),
        ("4.0", ["3.2からの差分として、画面まわりを整理しました。設定はタブ形式に、キャラクター設定はキャラクターをタップして開く形に、記録は左上から開けるようにしました。検索欄も短くして、並び替えと追加を横に置きました。"]),
        ("3.2", ["アプリ名を「毎日ちょっとずつ」に変えて、機能を更新しました。"])
    ]
    var body: some View {
        NavigationStack {
            List {
                ForEach(entries, id: \.version) { entry in
                    Section("バージョン \(entry.version)") {
                        ForEach(entry.items, id: \.self) { item in
                            Text(item).font(.subheadline)
                        }
                    }
                }
            }
            .navigationTitle("更新内容")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } } }
        }
    }
}

struct IconPreviewView: View {
    let iconName: String?
    let size: CGFloat
    let locked: Bool

    private var previewImage: UIImage? {
        if let iconName {
            return UIImage(named: "\(iconName)60x60") ?? UIImage(named: iconName)
        }
        return BearPortraitImage.image
    }

    var body: some View {
        Group {
            if let previewImage {
                Image(uiImage: previewImage).resizable().scaledToFill()
            } else {
                Image(systemName: "app.fill").resizable().scaledToFit().foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .background(Color(red: 0.73, green: 0.90, blue: 0.86))
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
        // Locked icons stay in full colour so the preview shows
        // what would be unlocked; the lock mark says the rest.
    }
}

struct WeekdayToggleRowView: View {
    let tag: String
    let weekdays: Set<Int>
    let tint: Color
    let onToggle: (Int) -> Void

    private let labels = ["日", "月", "火", "水", "木", "金", "土"]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...7, id: \.self) { weekday in
                let isOn = weekdays.contains(weekday)
                Button { onToggle(weekday) } label: {
                    Text(labels[weekday - 1])
                        .font(.caption.weight(.bold))
                        .foregroundStyle(isOn ? Color.white : Color.secondary)
                        .frame(width: 32, height: 32)
                        .background(isOn ? tint : Color.secondary.opacity(0.18), in: Circle())
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(tag)を\(labels[weekday - 1])曜の対象\(isOn ? "から外す" : "にする")")
            }
        }
    }
}

/// The one place defining a site's individual settings (取得条件,
/// サイトの文字サイズ, 任意サイト, もう更新対象にしない, 上に固定): option
/// lists and labels shared by the edit screen, 設定→サイト, the list
/// long-press menu and the site screen's … menu, so the entrances
/// cannot drift apart. Entrances and visible behaviour stay as-is.
enum SiteIndividualSettings {
    static let zoomOptions: [(value: Double, label: String)] = [
        (0.85, "小"), (1.0, "標準"), (1.15, "大"), (1.3, "特大")
    ]
    static func zoomLabel(_ zoom: Double?) -> String {
        guard let zoom else { return "全体" }
        if let option = zoomOptions.first(where: { $0.value == zoom }) {
            return option.label
        }
        return "\(Int((zoom * 100).rounded()))%"
    }
    static let pinnedTitle = "上に固定"
    static let optionalTitle = "任意サイト"
    static let updateExcludedTitle = "もう更新対象にしない"
    static let skipRefetchIfSavedTitle =
        "ページが保存してある場合は再取得しない"
    static func optionalMenuTitle(isOptional: Bool) -> String {
        isOptional ? "任意を外す" : "任意サイトにする"
    }
    static func updateExcludedMenuTitle(isExcluded: Bool) -> String {
        isExcluded ? "更新対象に戻す" : updateExcludedTitle
    }
    static func pinnedMenuTitle(isPinned: Bool) -> String {
        isPinned ? "固定を外す" : pinnedTitle
    }
}

struct SiteSettingsRowView: View {
    let item: LinkItem
    let globalTimingLabel: String
    let onTiming: (String?) -> Void
    let onZoom: (Double?) -> Void
    let onOptional: (Bool) -> Void
    var onUpdateExcluded: (Bool) -> Void = { _ in }
    @State private var showFullTitle = false

    private var lastCheckedLabel: String {
        guard let date = item.lastCheckedAt else { return "未確認" }
        return date.formatted(.dateTime.year(.twoDigits).month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    private var timingLabel: String {
        if item.isUpdateExcludedSite { return "更新対象外" }
        guard let raw = item.checkTiming, let timing = CheckTiming(rawValue: raw) else {
            return "全体（\(globalTimingLabel)）"
        }
        return timing.label
    }

    private var zoomLabel: String {
        SiteIndividualSettings.zoomLabel(item.pageZoom)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .top, spacing: 4) {
                        if item.isPinned {
                            Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.orange)
                        }
                        Text(item.title)
                            .lineLimit(showFullTitle ? nil : 1)
                            .truncationMode(.tail)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentShape(Rectangle())
                            .onTapGesture { showFullTitle.toggle() }
                            .accessibilityLabel(item.title)
                            .accessibilityHint(showFullTitle ? "タップで短く表示" : "タップで全文表示")
                    }
                    Text(item.tagNames.isEmpty ? "タグなし" : item.tagNames.joined(separator: "・"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                Text(lastCheckedLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel("更新 \(lastCheckedLabel)")
            }
            HStack(spacing: 8) {
                Menu {
                    Button { onTiming(nil) } label: {
                        Label("全体設定に従う", systemImage: item.checkTiming == nil ? "checkmark" : "circle")
                    }
                    ForEach(CheckTiming.allCases) { timing in
                        Button { onTiming(timing.rawValue) } label: {
                            Label(timing.label, systemImage: item.checkTiming == timing.rawValue ? "checkmark" : "circle")
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise")
                        Text(timingLabel).lineLimit(1)
                    }
                    .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(.primary)
                .controlSize(.small)
                .accessibilityLabel("取得条件：\(timingLabel)")
                Menu {
                    Button { onZoom(nil) } label: {
                        Label("全体設定に従う", systemImage: item.pageZoom == nil ? "checkmark" : "circle")
                    }
                    ForEach(SiteIndividualSettings.zoomOptions, id: \.value) { value, label in
                        Button { onZoom(value) } label: {
                            Label(label, systemImage: item.pageZoom == value ? "checkmark" : "circle")
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "textformat.size")
                        Text(zoomLabel).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    }
                    .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(.primary)
                .controlSize(.small)
                .accessibilityLabel("サイトの文字サイズ：\(zoomLabel)")
                Spacer(minLength: 0)
                Button { onUpdateExcluded(!item.isUpdateExcludedSite) } label: {
                    ZStack(alignment: item.isUpdateExcludedSite ? .leading : .trailing) {
                        Capsule().fill(item.isUpdateExcludedSite ? Color.indigo : Color.secondary.opacity(0.35))
                        Text("更新外")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                        Circle().fill(.white).frame(width: 25, height: 25).padding(3)
                            .frame(maxWidth: .infinity, alignment: item.isUpdateExcludedSite ? .trailing : .leading)
                    }
                    .frame(width: 68, height: 31)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(SiteIndividualSettings.updateExcludedTitle)
                .accessibilityValue(item.isUpdateExcludedSite ? "オン" : "オフ")
                Button { onOptional(!item.isOptionalSite) } label: {
                    ZStack(alignment: item.isOptionalSite ? .leading : .trailing) {
                        Capsule().fill(item.isOptionalSite ? Color.green : Color.secondary.opacity(0.35))
                        Text("任意")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                        Circle().fill(.white).frame(width: 25, height: 25).padding(3)
                            .frame(maxWidth: .infinity, alignment: item.isOptionalSite ? .trailing : .leading)
                    }
                    .frame(width: 62, height: 31)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(SiteIndividualSettings.optionalTitle)
                .accessibilityValue(item.isOptionalSite ? "オン" : "オフ")
            }
        }
        .padding(.vertical, 2)
    }
}

struct IconOptionRow: View {
    let title: String
    let iconName: String?
    let requiredStamps: Int
    let currentStamps: Int
    let isSelected: Bool
    let themeColor: Color
    let action: () -> Void

    private var unlocked: Bool { currentStamps >= requiredStamps || isSelected }
    private var previewImage: UIImage? {
        if let iconName {
            return UIImage(named: "\(iconName)60x60") ?? UIImage(named: iconName)
        }
        return BearPortraitImage.image
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Group {
                    if let previewImage {
                        Image(uiImage: previewImage).resizable().scaledToFill()
                    } else {
                        Image(systemName: "app.fill").resizable().scaledToFit().foregroundStyle(.secondary)
                    }
                }
                .frame(width: 48, height: 48)
                .background(Color(red: 0.73, green: 0.90, blue: 0.86))
                .clipShape(RoundedRectangle(cornerRadius: 11))
                // Locked previews stay in full colour.
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(unlocked ? Color.primary : Color.secondary)
                    if !unlocked {
                        Text("スタンプ\(requiredStamps)個で解放（今\(currentStamps)個）")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if isSelected {
                    Text("選択中").font(.caption).foregroundStyle(.secondary)
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(themeColor)
                } else if !unlocked {
                    Image(systemName: "lock.fill").foregroundStyle(.secondary)
                }
            }
        }
        .disabled(!unlocked)
    }
}

struct UnlockRowView: View {
    let title: String
    let requiredStamps: Int
    let currentStamps: Int
    let isSelected: Bool
    let themeColor: Color
    var pointPrice: Int = PointPrices.smallItem
    var pointBalance: Int = 0
    var isPointUnlocked: Bool = false
    var previewSymbol: String? = nil
    var previewColor: Color? = nil
    let action: () -> Void
    var onBuy: () -> Void = {}

    private var unlocked: Bool { currentStamps >= requiredStamps || isPointUnlocked || isSelected }

    var body: some View {
        Button(action: unlocked ? action : onBuy) {
            HStack(spacing: 8) {
                // The preview stays in full colour while locked, so
                // what would be unlocked is visible before buying.
                if let previewColor {
                    Circle().fill(previewColor).frame(width: 18, height: 18)
                        .overlay(Circle().stroke(Color.secondary.opacity(0.4), lineWidth: 1))
                } else if let previewSymbol {
                    Image(systemName: previewSymbol).foregroundStyle(themeColor).frame(width: 22)
                }
                Text(title).foregroundStyle(unlocked ? Color.primary : Color.secondary)
                Spacer()
                if isSelected {
                    Text("選択中").font(.caption).foregroundStyle(.secondary)
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(themeColor)
                } else if unlocked {
                    Image(systemName: "circle").foregroundStyle(.secondary)
                } else {
                    Text("\(pointPrice)ポイント／スタンプ\(requiredStamps)個で解放（今\(pointBalance)ポイント）")
                        .font(.caption).foregroundStyle(.secondary)
                    Image(systemName: "lock.fill").foregroundStyle(.secondary)
                }
            }
        }
        .disabled(!unlocked && pointBalance < pointPrice)
    }
}

struct RoomBackground: View {
    let themeColor: Color
    var room: Int = 0
    var fullScreen: Bool = false
    @Environment(\.colorScheme) private var colorScheme
    private var dark: Bool { colorScheme == .dark }
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                // wall
                LinearGradient(colors: dark ? [Color(red: 0.11, green: 0.11, blue: 0.22), Color(red: 0.24, green: 0.16, blue: 0.14)] : [Color(red: 0.99, green: 0.86, blue: 0.63), Color(red: 0.97, green: 0.75, blue: 0.50)], startPoint: .top, endPoint: .bottom)
                // wallpaper dots
                ForEach(0..<7, id: \.self) { row in
                    ForEach(0..<10, id: \.self) { col in
                        Circle().fill(themeColor.opacity(dark ? 0.22 : 0.18))
                            .frame(width: 5, height: 5)
                            .position(x: CGFloat(col) * w / 9 + (row.isMultiple(of: 2) ? 8 : 22), y: CGFloat(row) * h / 8 + 12)
                    }
                }
                // garland
                ForEach(0..<7, id: \.self) { i in
                    Image(systemName: "triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle([Color.pink, .orange, .yellow, .green, .teal, .blue, .purple][i].opacity(dark ? 0.75 : 0.95))
                        .rotationEffect(.degrees(180))
                        .position(x: w * CGFloat(i + 1) / 8, y: 12 + (i.isMultiple(of: 2) ? 0 : 5))
                }
                // window with curtains
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(dark ? Color(red: 0.07, green: 0.14, blue: 0.38) : Color(red: 0.35, green: 0.72, blue: 0.95))
                    if dark {
                        Image(systemName: "moon.fill").font(.system(size: 16)).foregroundStyle(Color.yellow.opacity(0.9)).offset(x: -16, y: -14)
                        Circle().fill(Color.white.opacity(0.85)).frame(width: 3, height: 3).offset(x: 14, y: -16)
                        Circle().fill(Color.white.opacity(0.7)).frame(width: 2.5, height: 2.5).offset(x: 24, y: -4)
                        Circle().fill(Color.white.opacity(0.6)).frame(width: 2, height: 2).offset(x: -2, y: -20)
                    } else {
                        Circle().fill(Color.yellow.opacity(0.95)).frame(width: 20, height: 20).offset(x: -16, y: -14)
                    }
                    Ellipse().fill(Color.white.opacity(dark ? 0.25 : 0.98)).frame(width: 34, height: 14).offset(x: 12, y: 8)
                    Ellipse().fill(Color.white.opacity(dark ? 0.14 : 0.9)).frame(width: 24, height: 11).offset(x: -14, y: 16)
                    Rectangle().fill(dark ? Color(red: 0.35, green: 0.26, blue: 0.20) : Color.white).frame(width: 3)
                    Rectangle().fill(dark ? Color(red: 0.35, green: 0.26, blue: 0.20) : Color.white).frame(height: 3)
                    HStack {
                        Rectangle().fill(Color.pink.opacity(dark ? 0.65 : 0.95)).frame(width: 12)
                        Spacer()
                        Rectangle().fill(Color.pink.opacity(dark ? 0.65 : 0.95)).frame(width: 12)
                    }
                }
                .frame(width: 82, height: 68)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(dark ? Color(red: 0.35, green: 0.26, blue: 0.20) : Color(red: 0.55, green: 0.36, blue: 0.20), lineWidth: 4))
                .position(x: w - 58, y: fullScreen ? 118 : 52)
                // floor
                VStack(spacing: 0) {
                    Spacer()
                    Rectangle().fill(dark ? Color(red: 0.38, green: 0.28, blue: 0.20) : Color(red: 0.94, green: 0.78, blue: 0.55)).frame(height: 5)
                    ZStack {
                        LinearGradient(colors: dark ? [Color(red: 0.36, green: 0.25, blue: 0.17), Color(red: 0.25, green: 0.17, blue: 0.12)] : [Color(red: 0.76, green: 0.52, blue: 0.30), Color(red: 0.60, green: 0.38, blue: 0.21)], startPoint: .top, endPoint: .bottom)
                        VStack(spacing: 0) {
                            ForEach(0..<3, id: \.self) { _ in
                                Spacer()
                                Rectangle().fill(Color.brown.opacity(dark ? 0.5 : 0.35)).frame(height: 1.5)
                            }
                        }
                    }
                    .frame(height: max(34, h * 0.27))
                }
                // rug
                Ellipse().fill(themeColor.opacity(dark ? 0.38 : 0.55))
                    .frame(width: w * 0.55, height: 30)
                    .overlay(Ellipse().stroke(Color.white.opacity(dark ? 0.35 : 0.85), lineWidth: 3))
                    .position(x: w * 0.42, y: fullScreen ? h * 0.90 : h - 20)
                // bookshelf (always visible)
                VStack(spacing: 2) {
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(0..<6, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill([Color.red, .orange, .yellow, .green, .teal, .purple][i].opacity(dark ? 0.85 : 1.0))
                                .frame(width: 7, height: CGFloat(24 + (i % 3) * 6))
                        }
                    }
                    Rectangle().fill(dark ? Color(red: 0.28, green: 0.19, blue: 0.12) : Color(red: 0.45, green: 0.28, blue: 0.15)).frame(width: 62, height: 5)
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(0..<5, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill([Color.blue, .pink, .green, .orange, .teal][i].opacity(dark ? 0.85 : 1.0))
                                .frame(width: 7, height: CGFloat(20 + (i % 2) * 7))
                        }
                    }
                    Rectangle().fill(dark ? Color(red: 0.28, green: 0.19, blue: 0.12) : Color(red: 0.45, green: 0.28, blue: 0.15)).frame(width: 62, height: 5)
                }
                .padding(5)
                .background((dark ? Color(red: 0.38, green: 0.26, blue: 0.17) : Color(red: 0.55, green: 0.35, blue: 0.18)).opacity(0.98), in: RoundedRectangle(cornerRadius: 6))
                .position(x: w - 42, y: fullScreen ? h * 0.62 : h - 52)
                // plant (always) and growing decorations
                Image(systemName: "leaf.fill").font(.system(size: 22)).foregroundStyle(dark ? Color.green.opacity(0.85) : Color.green)
                    .position(x: 24, y: fullScreen ? h * 0.48 : h - 42)
                if room >= 3 {
                    Image(systemName: "sofa.fill").font(.system(size: 26)).foregroundStyle(dark ? Color(red: 0.62, green: 0.38, blue: 0.30) : Color(red: 0.75, green: 0.42, blue: 0.30))
                        .position(x: w - 104, y: fullScreen ? h * 0.82 : h - 30)
                }
                if room >= 5 {
                    Image(systemName: "camera.macro").font(.system(size: 20)).foregroundStyle(.pink)
                        .position(x: 34, y: fullScreen ? h * 0.30 : 92)
                }
                if room >= 10 {
                    Image(systemName: "lamp.desk.fill").font(.system(size: 24)).foregroundStyle(.orange)
                        .position(x: 30, y: fullScreen ? h * 0.72 : 52)
                }
                if room >= 20 {
                    Image(systemName: "star.fill").font(.system(size: 22)).foregroundStyle(.yellow)
                        .position(x: w * 0.5, y: fullScreen ? h * 0.40 : 34)
                }
                if room >= 28 {
                    Image(systemName: "heart.fill").font(.system(size: 20)).foregroundStyle(.pink)
                        .position(x: w * 0.30, y: fullScreen ? h * 0.34 : 44)
                }
                if room >= 42 {
                    Image(systemName: "sparkles").font(.system(size: 24)).foregroundStyle(.purple)
                        .position(x: w * 0.68, y: fullScreen ? h * 0.52 : 66)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: fullScreen ? 0 : 20))
        .overlay {
            if !fullScreen {
                RoundedRectangle(cornerRadius: 20).stroke((dark ? Color(red: 0.45, green: 0.36, blue: 0.28) : Color(red: 0.55, green: 0.36, blue: 0.20)).opacity(0.45), lineWidth: 2)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Large cute character portrait. The bear uses the app-icon artwork;
/// other characters use the drawn figure at a large size.
struct CharacterPortrait: View {
    let themeColor: Color
    let happy: Bool
    var accessory: String = "season"
    var scarfColor: Color = .teal
    var sleeping: Bool = false
    var character: String = "bear"
    var size: CGFloat = 118
    private var month: Int { Calendar.current.component(.month, from: Date()) }
    @Environment(\.colorScheme) private var colorScheme
    private var dark: Bool { colorScheme == .dark }
    var body: some View {
        ZStack(alignment: .topTrailing) {
            // cushion / rug the character lounges on when gorogoro
            if sleeping {
                Ellipse().fill(Color.pink.opacity(0.55))
                    .frame(width: size * 1.15, height: size * 0.34)
                    .overlay(Ellipse().stroke(Color.white.opacity(dark ? 0.3 : 0.8), lineWidth: 3))
                    .offset(x: -size * 0.08, y: size * 0.72)
                Image(systemName: "moon.fill").font(.system(size: 20)).foregroundStyle(.yellow)
                    .offset(x: -size * 0.72, y: -2)
            }
            Group {
            if character == "bear", let image = BearPortraitImage.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size * 0.86, height: size)
            } else {
                BearFigure(themeColor: themeColor, happy: happy, accessory: accessory, scarfColor: scarfColor, sleeping: sleeping, character: character, size: size * 0.92)
                    .frame(width: size, height: size)
                    .shadow(color: Color.brown.opacity(0.25), radius: 5, y: 3)
            }
            }
            .scaleEffect(x: sleeping ? 1.08 : 1, y: sleeping ? 0.86 : 1, anchor: .bottom)
            .offset(y: sleeping ? size * 0.10 : 0)
            // Sway only the rotation (±2 degrees, 1.6s each way, as
            // before). A repeatForever .animation modifier on the
            // whole portrait also animates later layout changes
            // (position/size from the parent), which made the
            // character fly across the screen on refreshes.
            // phaseAnimator animates just the angle in this closure;
            // sleeping pose changes apply without animation.
            .phaseAnimator([-2.0, 2.0]) { content, angle in
                content.rotationEffect(.degrees(sleeping ? -20 : angle), anchor: .bottom)
            } animation: { _ in
                .easeInOut(duration: 1.6)
            }
            accessoryBadge
            if happy {
                Image(systemName: "heart.fill").font(.system(size: 18)).foregroundStyle(.pink)
                    .offset(x: 4, y: -4)
            }
            if sleeping {
                Text("Zzz").font(.system(size: 20, weight: .bold)).foregroundStyle(dark ? Color(red: 0.75, green: 0.72, blue: 0.95) : Color(red: 0.35, green: 0.30, blue: 0.55))
                    .offset(x: 8, y: -10)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
    @ViewBuilder private var accessoryBadge: some View {
        // Reflect dress-up choices on the portrait too, so preview changes are visible.
        switch accessory {
        case "hat":
            Image(systemName: "graduationcap.fill").font(.system(size: 24)).foregroundStyle(themeColor).offset(x: -size * 0.55, y: -4)
        case "flower":
            Image(systemName: "camera.macro").font(.system(size: 22)).foregroundStyle(.pink).offset(x: 2, y: 6)
        case "scarf":
            Capsule().fill(scarfColor).frame(width: size * 0.38, height: max(10, size * 0.07))
                .overlay(Capsule().stroke(Color.white.opacity(0.7), lineWidth: 2))
                .offset(x: -size * 0.31, y: size * 0.56)
        case "ribbon":
            Image(systemName: "bowtie").font(.system(size: 30, weight: .bold)).foregroundStyle(.pink).offset(x: -size * 0.18, y: -8)
        case "starPin":
            Image(systemName: "star.fill").font(.system(size: 26, weight: .bold)).foregroundStyle(.yellow).offset(x: 2, y: 2)
        case "glasses":
            HStack(spacing: size * 0.10) {
                Circle().stroke(Color.brown, lineWidth: 4).frame(width: size * 0.24, height: size * 0.24)
                Circle().stroke(Color.brown, lineWidth: 4).frame(width: size * 0.24, height: size * 0.24)
            }
            .offset(x: -size * 0.36, y: size * 0.34)
        case "bag":
            Image(systemName: "handbag.fill").font(.system(size: 34)).foregroundStyle(.purple).offset(x: -size * 0.08, y: size * 0.58)
        case "flowerCrown":
            HStack(spacing: 2) {
                ForEach(0..<5, id: \.self) { _ in
                    Image(systemName: "camera.macro").font(.system(size: 18)).foregroundStyle(.pink)
                }
            }
            .offset(x: -size * 0.48, y: -10)
        case "none":
            EmptyView()
        default:
            switch month {
            case 12, 1, 2:
                Capsule().fill(scarfColor).frame(width: size * 0.38, height: max(10, size * 0.07))
                    .overlay(Capsule().stroke(Color.white.opacity(0.7), lineWidth: 2))
                    .offset(x: -size * 0.31, y: size * 0.56)
            case 3, 4, 5:
                Image(systemName: "camera.macro").font(.system(size: 20)).foregroundStyle(.pink).offset(x: 2, y: 6)
            case 6, 7, 8:
                Image(systemName: "leaf.fill").font(.system(size: 20)).foregroundStyle(.green).offset(x: 2, y: 6)
            default:
                Image(systemName: "leaf.fill").font(.system(size: 20)).foregroundStyle(.orange).offset(x: 2, y: 6)
            }
        }
    }
}

struct BearFigure: View {
    let themeColor: Color
    let happy: Bool
    var accessory: String = "season"
    var scarfColor: Color = .teal
    var sleeping: Bool = false
    var character: String = "bear"
    var size: CGFloat = 34
    @State private var eyesOpen = true
    private var month: Int { Calendar.current.component(.month, from: Date()) }
    private var u: CGFloat { size / 100 }
    var body: some View {
        ZStack {
            CharacterFigureView(character: character, size: size,
                                happy: happy, sleeping: sleeping, eyesOpen: eyesOpen)
            seasonalAccessory
        }
        .frame(width: size, height: size * 1.1)
        .rotationEffect(.degrees(sleeping ? 14 : 0))
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Double.random(in: 2.5...5.5)))
                eyesOpen = false
                try? await Task.sleep(for: .milliseconds(140))
                eyesOpen = true
            }
        }
        .accessibilityHidden(true)
    }
    @ViewBuilder private var seasonalAccessory: some View {
        switch accessory {
        case "hat":
            Image(systemName: "graduationcap.fill").font(.system(size: 34 * u)).foregroundStyle(themeColor).offset(y: -40 * u)
        case "flower":
            Image(systemName: "camera.macro").font(.system(size: 27 * u)).foregroundStyle(.pink).offset(x: 34 * u, y: -34 * u)
        case "scarf":
            Capsule().fill(scarfColor).frame(width: 46 * u, height: 13 * u).offset(y: 32 * u)
        case "ribbon":
            Image(systemName: "bowtie").font(.system(size: 36 * u, weight: .bold)).foregroundStyle(.pink).offset(x: 26 * u, y: -38 * u)
        case "starPin":
            Image(systemName: "star.fill").font(.system(size: 27 * u, weight: .bold)).foregroundStyle(.yellow).offset(x: 34 * u, y: -28 * u)
        case "glasses":
            HStack(spacing: 8 * u) {
                Circle().stroke(Color.brown, lineWidth: 4 * u).frame(width: 27 * u, height: 27 * u)
                Circle().stroke(Color.brown, lineWidth: 4 * u).frame(width: 27 * u, height: 27 * u)
            }
            .offset(y: -8 * u)
        case "bag":
            Image(systemName: "handbag.fill").font(.system(size: 34 * u)).foregroundStyle(.purple).offset(x: 42 * u, y: 42 * u)
        case "flowerCrown":
            HStack(spacing: 0) {
                ForEach(0..<5, id: \.self) { _ in
                    Image(systemName: "camera.macro").font(.system(size: 20 * u)).foregroundStyle(.pink)
                }
            }
            .offset(y: -42 * u)
        case "none":
            EmptyView()
        default:
            switch month {
            case 12, 1, 2:
                Capsule().fill(scarfColor).frame(width: 46 * u, height: 13 * u).offset(y: 32 * u)
            case 3, 4, 5:
                Image(systemName: "camera.macro").font(.system(size: 25 * u)).foregroundStyle(.pink).offset(x: 34 * u, y: -34 * u)
            case 6, 7, 8:
                Image(systemName: "leaf.fill").font(.system(size: 25 * u)).foregroundStyle(.green).offset(x: 34 * u, y: -34 * u)
            default:
                Image(systemName: "leaf.fill").font(.system(size: 25 * u)).foregroundStyle(.orange).offset(x: 34 * u, y: -34 * u)
            }
        }
    }
}

struct RecordCalendarView: View {
    @AppStorage(AppSettings.key(.characterDisplayMode)) private var characterDisplayModeRaw = AppSettings.defaultString(.characterDisplayMode)
    @AppStorage(AppSettings.key(.roomBackgroundMode)) private var roomBackgroundModeRaw = AppSettings.defaultString(.roomBackgroundMode)
    private var showsCharacterBackground: Bool {
        characterDisplayModeRaw != "hidden" && roomBackgroundModeRaw != "none"
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    let records: [String: DayRecord]
    var doneHistory: [DoneHistoryEntry] = []
    var themeColor: Color = .teal
    var bearName: String = "くま"
    var accessory: String = "season"
    var scarfColor: Color = .teal
    var character: String = "bear"
    var characterSymbol: String = "pawprint.fill"
    var hiddenTodayItems: [LinkItem] = []
    var onRestoreToday: (LinkItem) -> Void = { _ in }
    /// Saves the selected day's note: logical day, memo, and the
    /// current compressed photo data (nil = no photo).
    var onSaveDailyNote: (Date, String, Data?) -> Void = { _, _, _ in }
    var onDeleteDailyNote: (Date) -> Void = { _ in }
    @State private var displayedMonth: Date = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: DayBoundary.logicalDate(for: Date()))) ?? Date()
    @State private var selectedDate: Date = DayBoundary.logicalDate(for: Date())
    @State private var weekOffset = 0
    @State private var dailyNoteEditorTarget: DailyNoteEditorTarget?
    @State private var doneSearchText = ""

    private var calendar: Calendar { Calendar.current }

    private var daysInMonth: [Date?] {
        guard let range = calendar.range(of: .day, in: .month, for: displayedMonth),
              let first = calendar.date(from: calendar.dateComponents([.year, .month], from: displayedMonth)) else { return [] }
        let leadingBlanks = calendar.component(.weekday, from: first) - 1
        var days: [Date?] = Array(repeating: nil, count: leadingBlanks)
        for day in range {
            days.append(calendar.date(byAdding: .day, value: day - 1, to: first))
        }
        while days.count % 7 != 0 { days.append(nil) }
        return days
    }

    private func record(for date: Date) -> DayRecord? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return records[formatter.string(from: date)]
    }

    private func dotColor(for record: DayRecord?) -> Color? {
        guard let record, record.targetCount > 0 else { return nil }
        if record.hasSkipped { return .gray }
        if record.doneCount >= record.targetCount { return themeColor }
        if record.doneCount > 0 { return themeColor.opacity(0.4) }
        return nil
    }

    private var logicalToday: Date { DayBoundary.logicalDate(for: Date()) }

    private var selectedRecord: DayRecord? { record(for: selectedDate) }

    private func doneEntries(on day: Date) -> [DoneHistoryEntry] {
        doneHistory
            .filter { calendar.isDate($0.logicalDay, inSameDayAs: day) }
            .sorted { $0.completedAt > $1.completedAt }
    }

    private var doneSearchResults: [DoneHistoryEntry] {
        let query = doneSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return doneHistory
            .filter { $0.name.localizedCaseInsensitiveContains(query) }
            .sorted { $0.completedAt > $1.completedAt }
    }

    /// 「14:05」 when the completion time is known; nil for old
    /// records whose time was never kept.
    private func doneTimeText(_ entry: DoneHistoryEntry) -> String? {
        guard entry.hasKnownCompletedTime else { return nil }
        let hour = calendar.component(.hour, from: entry.completedAt)
        let minute = calendar.component(.minute, from: entry.completedAt)
        return String(format: "%d:%02d", hour, minute)
    }

    private func doneDateText(_ entry: DoneHistoryEntry) -> String {
        let year = calendar.component(.year, from: entry.logicalDay)
        let month = calendar.component(.month, from: entry.logicalDay)
        let day = calendar.component(.day, from: entry.logicalDay)
        let weekday = ["日", "月", "火", "水", "木", "金", "土"][calendar.component(.weekday, from: entry.logicalDay) - 1]
        if year == calendar.component(.year, from: logicalToday) {
            return "\(month)/\(day)（\(weekday)）"
        }
        return "\(year)/\(month)/\(day)（\(weekday)）"
    }

    /// Search over past completions by site/task name, newest
    /// first. Tapping a result jumps the calendar to that day.
    private var doneHistorySearch: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("済み履歴を名前で検索", text: $doneSearchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !doneSearchText.isEmpty {
                    Button { doneSearchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("検索を消す")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            if !doneSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if doneSearchResults.isEmpty {
                    Text("見つかりませんでした。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(doneSearchResults.prefix(50)) { entry in
                        Button {
                            selectedDate = calendar.startOfDay(for: entry.logicalDay)
                            displayedMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: entry.logicalDay)) ?? entry.logicalDay
                            doneSearchText = ""
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: entry.kind == .task ? "checkmark.square.fill" : "link.circle.fill")
                                    .foregroundStyle(themeColor)
                                Text(entry.name)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 0)
                                Text(doneDateText(entry) + (doneTimeText(entry).map { " \($0)" } ?? ""))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(entry.name)、\(doneDateText(entry))\(doneTimeText(entry).map { " \($0)" } ?? "")に済み。その日の記録を見る")
                    }
                    if doneSearchResults.count > 50 {
                        Text("新しい50件を表示しています（全\(doneSearchResults.count)件）。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The selected day's note, shown large under the calendar.
    private var selectedDailyNote: some View {
        let record = selectedRecord
        let memo = record?.memo ?? ""
        let hasPhoto = record?.dailyPhotoFileName != nil
            && DailyNotePhotoStore.hasPhoto(fileName: record?.dailyPhotoFileName)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("この日の一言＋写真", systemImage: "photo.on.rectangle.angled")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    dailyNoteEditorTarget = DailyNoteEditorTarget(logicalDay: selectedDate)
                } label: {
                    Label(record?.hasDailyNote == true ? "変更" : "追加", systemImage: "pencil")
                        .font(.caption.weight(.semibold))
                }
            }
            if hasPhoto {
                Button {
                    dailyNoteEditorTarget = DailyNoteEditorTarget(logicalDay: selectedDate)
                } label: {
                    DailyNotePhotoView(fileName: record?.dailyPhotoFileName,
                                       width: nil, height: 200, cornerRadius: 14)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("その日の写真。タップで変更")
            }
            if !memo.isEmpty {
                Text(memo)
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !hasPhoto && memo.isEmpty {
                Text("まだありません。一言だけ、写真だけでも残せます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            let entries = doneEntries(on: selectedDate)
            if !entries.isEmpty {
                Divider()
                Text("この日に済みにしたもの（\(entries.count)件）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(entries) { entry in
                    HStack(spacing: 6) {
                        Image(systemName: entry.kind == .task ? "checkmark.square.fill" : "link.circle.fill")
                            .font(.caption)
                            .foregroundStyle(themeColor)
                        Text(entry.name)
                            .font(.subheadline)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if let timeText = doneTimeText(entry) {
                            Spacer(minLength: 0)
                            Text(timeText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var monthTitle: String {
        let year = calendar.component(.year, from: displayedMonth)
        let month = calendar.component(.month, from: displayedMonth)
        return "\(year)年\(month)月"
    }

    private var selectedText: String {
        let month = calendar.component(.month, from: selectedDate)
        let day = calendar.component(.day, from: selectedDate)
        let weekday = ["日", "月", "火", "水", "木", "金", "土"][calendar.component(.weekday, from: selectedDate) - 1]
        let dateText = "\(month)月\(day)日（\(weekday)）"
        guard let record = record(for: selectedDate), record.targetCount > 0 || (record.bonusCount ?? 0) > 0 || (record.expiredCount ?? 0) > 0 else {
            return "\(dateText)：記録なし"
        }
        var text = record.targetCount > 0 ? "\(dateText)：\(record.targetCount)件中\(record.doneCount)件済み" : "\(dateText)：対象なし"
        if record.hasSkipped { text += "・今日はやらないあり" }
        if (record.expiredCount ?? 0) > 0 { text += "・期限切れ\(record.expiredCount ?? 0)件" }
        if (record.bonusCount ?? 0) > 0 { text += "・任意ボーナス\(record.bonusCount ?? 0)件" }
        return text
    }


    private var seasonalBackground: Color {
        switch Calendar.current.component(.month, from: displayedMonth) {
        case 12, 1, 2: return Color.blue.opacity(0.07)
        case 3, 4, 5: return Color.pink.opacity(0.08)
        case 6, 7, 8: return Color.green.opacity(0.08)
        default: return Color.orange.opacity(0.08)
        }
    }

    private var stampCount: Int {
        records.values.filter { $0.isAllFinished }.count
    }

    private var bonusCount: Int {
        records.values.reduce(0) { $0 + ($1.bonusCount ?? 0) }
    }

    /// Room decorations and collection cards advance with stamps plus optional bonuses.
    private var roomProgress: Int { stampCount + bonusCount }

    private var bearRoom: some View {
        ZStack(alignment: .bottomLeading) {
            if showsCharacterBackground {
                RoomBackground(themeColor: themeColor, room: roomProgress)
            } else {
                RoundedRectangle(cornerRadius: 20)
                    .fill(Color.secondary.opacity(0.12))
            }
            HStack(alignment: .bottom, spacing: 12) {
                if showsCharacterBackground {
                    CharacterPortrait(themeColor: themeColor, happy: roomProgress > 0, accessory: accessory, scarfColor: scarfColor, sleeping: roomProgress == 0, character: character, size: 104)
                }
                VStack(alignment: .leading, spacing: 4) {
                     Text("スタンプ \(stampCount)こ" + (bonusCount > 0 ? "・ボーナス \(bonusCount)こ" : "") + "／飾りが少しずつ増えるよ")
                        .font(.caption).foregroundStyle(colorScheme == .dark ? Color(red: 0.88, green: 0.80, blue: 0.68) : Color(red: 0.38, green: 0.28, blue: 0.18))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .background((colorScheme == .dark ? Color.black.opacity(0.62) : Color.white.opacity(0.88)), in: RoundedRectangle(cornerRadius: 12))
                Spacer(minLength: 0)
            }
            .padding(12)
        }
        // With the character background off there is no room scene to
        // show, so shrink to just the stamp line instead of leaving
        // a 148pt empty box above it.
        .frame(height: showsCharacterBackground ? 148 : nil)
        .shadow(color: Color.brown.opacity(0.18), radius: 6, y: 2)
    }

    private var collectionCards: some View {
        let symbols = ["pawprint.fill", "book.fill", "camera.macro", "leaf.fill", "star.fill", "heart.fill", "moon.fill", "sun.max.fill"]
        return VStack(alignment: .leading, spacing: 6) {
            Text("コレクションカード").font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(0..<max(1, min(roomProgress, 24)), id: \.self) { i in
                        VStack(spacing: 3) {
                            Image(systemName: symbols[i % symbols.count]).foregroundStyle(themeColor)
                            Text("\(i + 1)").font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(width: 42, height: 52)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        .opacity(roomProgress == 0 ? 0.35 : 1)
                    }
                }
            }
        }
    }


    private var displayedWeekStart: Date {
        let logicalToday = DayBoundary.logicalDate(for: Date())
        let weekday = calendar.component(.weekday, from: logicalToday)
        let daysSinceMonday = (weekday + 5) % 7
        let monday = calendar.date(byAdding: .day, value: -daysSinceMonday, to: logicalToday) ?? logicalToday
        return calendar.date(byAdding: .day, value: weekOffset * 7, to: monday) ?? monday
    }

    private var displayedWeekDays: [Date] {
        (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: displayedWeekStart) }
    }

    private var displayedWeekRecords: [DayRecord?] {
        displayedWeekDays.map { record(for: $0) }
    }

    private var weeklyStampCount: Int {
        displayedWeekRecords.compactMap { $0 }.filter {
            $0.isAllFinished
        }.count
    }

    private var weeklyDoneCount: Int {
        displayedWeekRecords.compactMap { $0 }.reduce(0) { $0 + $1.doneCount }
    }

    private var weeklyTargetCount: Int {
        displayedWeekRecords.compactMap { $0 }.reduce(0) { $0 + $1.targetCount }
    }

    private var weeklyBonusCount: Int {
        displayedWeekRecords.compactMap { $0 }.reduce(0) { $0 + ($1.bonusCount ?? 0) }
    }

    private var weeklyExpiredCount: Int {
        displayedWeekRecords.compactMap { $0 }.reduce(0) { $0 + ($1.expiredCount ?? 0) }
    }

    private var weeklyPhrase: String {
        if weeklyStampCount >= 5 { return "今週はたくさん進んだね。" }
        if weeklyStampCount >= 1 { return "今週もちょっとずつ進んだね。" }
        if weeklyDoneCount > 0 { return "できた分だけ、ちゃんと進んでるよ。" }
        return "休む週があっても大丈夫だよ。"
    }

    private var weeklyReport: some View {
        let start = displayedWeekStart
        let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
        let startText = "\(calendar.component(.month, from: start))/\(calendar.component(.day, from: start))"
        let endText = "\(calendar.component(.month, from: end))/\(calendar.component(.day, from: end))"
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    weekOffset -= 1
                } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("前の週")
                Spacer()
                Text("週の報告 \(startText)〜\(endText)")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    weekOffset += 1
                } label: { Image(systemName: "chevron.right") }
                .disabled(weekOffset >= 0)
                .accessibilityLabel("次の週")
            }
            HStack(spacing: 12) {
                Label("スタンプ \(weeklyStampCount)こ", systemImage: "pawprint.fill")
                Text("済み \(weeklyDoneCount)/\(weeklyTargetCount)件")
                if weeklyExpiredCount > 0 {
                    Text("期限切れ \(weeklyExpiredCount)件")
                }
                if weeklyBonusCount > 0 {
                    Text("任意ボーナス \(weeklyBonusCount)件")
                }
            }
            .font(.caption)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(Array(displayedWeekDays.enumerated()), id: \.offset) { index, day in
                    let record = record(for: day)
                    let ratio = record.flatMap { $0.targetCount > 0 ? min(1, Double($0.doneCount) / Double($0.targetCount)) : nil } ?? 0
                    VStack(spacing: 3) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color.secondary.opacity(0.15))
                                .frame(width: 18, height: 36)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(themeColor.opacity(record == nil || record?.targetCount == 0 ? 0.25 : 0.85))
                                .frame(width: 18, height: max(3, 36 * ratio))
                        }
                        Text(["月", "火", "水", "木", "金", "土", "日"][index])
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("\(["月", "火", "水", "木", "金", "土", "日"][index])曜日 \(record?.doneCount ?? 0)/\(record?.targetCount ?? 0)件")
                }
            }
            Text(characterDisplayModeRaw == "hidden" ? weeklyPhrase : "\(bearName)：\(weeklyPhrase)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
            VStack(spacing: 16) {
                bearRoom
                weeklyReport
                doneHistorySearch
                VStack(spacing: 16) {
                HStack {
                    Button {
                        if let prev = calendar.date(byAdding: .month, value: -1, to: displayedMonth) { displayedMonth = prev }
                    } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("前の月")
                    Spacer()
                    Text(monthTitle)
                        .font(.headline)
                    Spacer()
                    Button {
                        if let next = calendar.date(byAdding: .month, value: 1, to: displayedMonth) { displayedMonth = next }
                    } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("次の月")
                }
                HStack(spacing: 10) {
                    ForEach(Array(["日", "月", "火", "水", "木", "金", "土"].enumerated()), id: \.offset) { index, label in
                        Text(label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(index == 0 ? Color.red.opacity(0.8) : (index == 6 ? Color.blue.opacity(0.8) : Color.secondary))
                            .frame(maxWidth: .infinity)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 10) {
                    ForEach(Array(daysInMonth.enumerated()), id: \.offset) { _, day in
                        if let day {
                            let dayRecord = record(for: day)
                            Button { selectedDate = day } label: {
                                VStack(spacing: 3) {
                                    Text("\(calendar.component(.day, from: day))")
                                        .font(.body)
                                        .fontWeight(calendar.isDate(day, inSameDayAs: selectedDate) ? .bold : .regular)
                                        .foregroundStyle(calendar.isDate(day, inSameDayAs: logicalToday) ? themeColor : .primary)
                                    ZStack(alignment: .bottomTrailing) {
                                        if let fileName = dayRecord?.dailyPhotoFileName,
                                           DailyNotePhotoStore.hasPhoto(fileName: fileName) {
                                            DailyNotePhotoView(fileName: fileName, width: 34, height: 34, cornerRadius: 7)
                                        } else if let record = dayRecord, record.isAllFinished {
                                            ZStack {
                                                Circle().stroke(Color.red.opacity(0.7), lineWidth: 1.5)
                                                Image(systemName: characterDisplayModeRaw == "hidden" ? "checkmark" : characterSymbol)
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(Color.red.opacity(0.75))
                                            }
                                            .frame(width: 34, height: 34)
                                            .rotationEffect(.degrees(-10))
                                        } else {
                                            Image(systemName: characterDisplayModeRaw == "hidden" ? "circle.fill" : characterSymbol)
                                                .font(.system(size: 9))
                                                .foregroundStyle(dotColor(for: dayRecord) ?? .clear)
                                                .frame(width: 34, height: 34)
                                        }
                                        if !(dayRecord?.memo ?? "").isEmpty {
                                            Image(systemName: "text.bubble.fill")
                                                .font(.system(size: 11))
                                                .foregroundStyle(themeColor)
                                                .background(Circle().fill(Color(.systemBackground)))
                                                .offset(x: 4, y: 4)
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: 58)
                                .background(calendar.isDate(day, inSameDayAs: selectedDate) ? themeColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(calendar.component(.month, from: day))月\(calendar.component(.day, from: day))日\(dayRecord?.dailyPhotoFileName != nil ? "、写真あり" : "")\(!(dayRecord?.memo ?? "").isEmpty ? "、一言あり" : "")")
                        } else {
                            Color.clear.frame(minHeight: 58)
                        }
                    }
                }
                }
                .calendarMonthSwipe { delta in
                    if let moved = calendar.date(byAdding: .month, value: delta, to: displayedMonth) {
                        displayedMonth = moved
                    }
                }
                Text(selectedText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                selectedDailyNote
                collectionCards
                if !hiddenTodayItems.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("今日済み・やらない（\(hiddenTodayItems.count)件）").font(.caption).foregroundStyle(.secondary)
                        ForEach(hiddenTodayItems) { item in
                            HStack(spacing: 8) {
                                Image(systemName: item.isDoneToday ? "checkmark.circle.fill" : "moon.fill")
                                    .foregroundStyle(item.isDoneToday ? .green : .indigo)
                                Text(item.title).lineLimit(1)
                                Spacer()
                                Button("戻す") { onRestoreToday(item) }
                                    .font(.caption.weight(.semibold))
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        }
                        Text("「今日は消す」で消えた分も、ここから戻せます。翌日には自動で戻ります。")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 0)
            }
            .padding()
            }
            .background(seasonalBackground)
            .sheet(item: $dailyNoteEditorTarget) { target in
                let record = record(for: target.logicalDay)
                DailyNoteEditorView(logicalDay: target.logicalDay,
                                    memo: record?.memo,
                                    photoData: DailyNotePhotoStore.loadData(fileName: record?.dailyPhotoFileName),
                                    onSave: { memo, photoData in
                                        onSaveDailyNote(target.logicalDay, memo, photoData)
                                    },
                                    onDelete: {
                                        onDeleteDailyNote(target.logicalDay)
                                    })
            }
            .navigationTitle("記録")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } } }
        }
    }
}

struct ArchiveListView: View {
    @Environment(\.dismiss) private var dismiss
    let items: [LinkItem]
    let onRestore: (LinkItem) -> Void
    let onDelete: (LinkItem) -> Void
    var body: some View {
        NavigationStack {
            List {
                if items.isEmpty { Text("アーカイブはありません。").foregroundStyle(.secondary) }
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                        Text(item.host).font(.caption).foregroundStyle(.secondary)
                    }
                    .contextMenu {
                        Button { onRestore(item) } label: { Label("一覧に戻す", systemImage: "tray.and.arrow.up") }
                        if let url = item.url {
                            ShareLink(item: url) {
                                Label("共有", systemImage: "square.and.arrow.up")
                            }
                        }
                        Button(role: .destructive) { onDelete(item) } label: { Label("削除", systemImage: "trash") }
                    }
                    .swipeActions {
                        Button { onRestore(item) } label: { Label("戻す", systemImage: "tray.and.arrow.up") }
                        Button(role: .destructive) { onDelete(item) } label: { Label("削除", systemImage: "trash") }
                    }
                }
            }
            .navigationTitle("アーカイブ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } } }
        }
    }
}

struct TagNamesText: View {
    @Environment(\.themePalette) private var palette
    let tags: [String]
    let tagColors: [String: String]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(tags, id: \.self) { tag in
                Text("#" + tag)
                    .foregroundStyle(tagColor(tag))
            }
        }
        .font(.caption)
        .lineLimit(1)
    }

    private func tagColor(_ tag: String) -> Color {
        let color = TagColor(rawValue: tagColors[tag] ?? "")
        // Grey tags disappear on dark cards; lighten only those.
        if palette.isDark, color == .gray { return Color(hex: "D1D1D6") }
        return color?.color ?? .teal
    }
}

/// Blue dot on the update mark, shared by the row
/// and card layouts: unread episodes ahead, or
/// episodes up to the known total not saved yet.
struct NovelUpdateDot: View {
    let difference: Int

    var body: some View {
        if difference >= 1 {
            Circle()
                .fill(Color.blue)
                .frame(width: 8, height: 8)
                .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1))
                .offset(x: 3, y: -3)
                .allowsHitTesting(false)
                .accessibilityLabel(
                    "未読または未保存が\(difference)話あります")
        }
    }
}

struct LinkRow: View {
    @Environment(\.themePalette) private var palette
    let item: LinkItem
    let isChecking: Bool
    let isSimple: Bool
    let timingLabel: String
    let tagColors: [String: String]
    var novelDifference: Int = 0
    var novelProgressText: String? = nil
    /// Play icon colour while past the start time; nil keeps teal.
    var overdueIconColor: Color? = nil
    var onStart: (() -> Void)? = nil
    var onComplete: (() -> Void)? = nil
    var prefetchProgressText: String? = nil
    var onStopChecking: (() -> Void)? = nil
    let onCheck: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if !isSimple {
                LinkIcon(item: item, size: 42)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text((item.isLinkBroken == true ? "⚠️ " : "") + item.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(palette.text)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if item.isDoneToday {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                    if item.isSkippedToday {
                        Image(systemName: "moon.fill")
                            .font(.caption)
                            .foregroundStyle(.indigo)
                    }
                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption)
                            .foregroundStyle(palette.secondary)
                    }
                    if item.isOptionalSite {
                        Text("任意")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.15), in: Capsule())
                    }
                }
                if !item.tagNames.isEmpty { TagNamesText(tags: item.tagNames, tagColors: tagColors) }
                if !isSimple {
                    Text("確認: " + timingLabel).font(.caption2).foregroundStyle(palette.secondary)
                }
            if let memo = item.memo, !memo.isEmpty {
                    Text(memo)
                        .font(.caption)
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                }
                if let timing = item.timingSummaryText {
                    Text(timing)
                        .font(.caption2)
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                }
                SiteCardBottomLine(
                    item: item,
                    timingLabel: isSimple ? timingLabel : nil,
                    novelProgressText: novelProgressText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            if let onStart {
                Button { onStart() } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(overdueIconColor ?? .teal)
                }
                .buttonStyle(.borderless)
                .fixedSize()
                .accessibilityLabel("\(item.title)を開始")
            } else if let onComplete {
                Button { onComplete() } label: {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.green)
                }
                .buttonStyle(.borderless)
                .fixedSize()
                .accessibilityLabel("\(item.title)を済みにする")
            }
            Button {
                onCheck()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .fixedSize()
            .overlay(alignment: .topTrailing) {
                NovelUpdateDot(difference: novelDifference)
            }
            .accessibilityLabel("最新確認")
            Image(systemName: "chevron.right")
                .fixedSize()
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.secondary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, isSimple ? 1 : 3)
        .opacity(isChecking ? 0.55 : ((item.isDoneToday || item.isSkippedToday) ? 0.5 : 1))
        .overlay {
            if isChecking {
                VStack(spacing: 2) {
                    ProgressView()
                    if let prefetchProgressText {
                        Text(prefetchProgressText)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded {
                    onStopChecking?()
                })
                .accessibilityLabel("更新中。タップで止める")
            }
        }
    }
}

struct LinkCard: View {
    @Environment(\.themePalette) private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Card minimum height, growing with the text size so
    /// larger text gets a taller card instead of more
    /// truncation. At the standard size these are 92 / 132,
    /// as before.
    @ScaledMetric(relativeTo: .headline)
    private var simpleCardMinHeight: CGFloat = 92
    @ScaledMetric(relativeTo: .headline)
    private var cardMinHeight: CGFloat = 132
    private var isLargerText: Bool {
        dynamicTypeSize.isLargerThanStandard
    }
    let item: LinkItem
    let isChecking: Bool
    let isSimple: Bool
    let timingLabel: String
    let tagColors: [String: String]
    var novelDifference: Int = 0
    var novelProgressText: String? = nil
    /// Play icon colour while past the start time; nil keeps teal.
    var overdueIconColor: Color? = nil
    var onStart: (() -> Void)? = nil
    var onComplete: (() -> Void)? = nil
    var prefetchProgressText: String? = nil
    var onStopChecking: (() -> Void)? = nil
    let onCheck: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if !isSimple {
                    LinkIcon(item: item, size: 44)
                }
                Spacer()
                if let onStart {
                    Button { onStart() } label: {
                        Image(systemName: "play.circle.fill")
                            .foregroundStyle(overdueIconColor ?? .teal)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(item.title)を開始")
                } else if let onComplete {
                    Button { onComplete() } label: {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(item.title)を済みにする")
                }
                Button {
                    onCheck()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .overlay(alignment: .topTrailing) {
                    NovelUpdateDot(difference: novelDifference)
                }
                .accessibilityLabel("最新確認")
                if item.isDoneToday {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                if item.isSkippedToday {
                    Image(systemName: "moon.fill")
                        .foregroundStyle(.indigo)
                }
                if item.isPinned {
                    Image(systemName: "pin.fill")
                        .foregroundStyle(palette.secondary)
                }
                if item.isOptionalSite {
                    Text("任意")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.orange.opacity(0.15), in: Capsule())
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondary)
            }
            Text((item.isLinkBroken == true ? "⚠️ " : "") + item.title)
                .font(.headline)
                .foregroundStyle(palette.text)
                .multilineTextAlignment(.leading)
                .lineLimit(isLargerText ? nil : 3)
            Spacer(minLength: 0)
            if !item.tagNames.isEmpty { TagNamesText(tags: item.tagNames, tagColors: tagColors) }
            if let memo = item.memo, !memo.isEmpty {
                Text(memo)
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
                    .lineLimit(isLargerText ? nil : 1)
            }
            if let timing = item.timingSummaryText {
                Text(timing)
                    .font(.caption2)
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
            }
            SiteCardBottomLine(
                item: item,
                timingLabel: nil,
                novelProgressText: novelProgressText)
        }
        .frame(maxWidth: .infinity,
               minHeight: isSimple ? simpleCardMinHeight : cardMinHeight,
               alignment: .leading)
        .padding(14)
        .background(palette.card.opacity(0.96), in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: Color.brown.opacity(0.15), radius: 4, y: 2)
        .opacity(isChecking ? 0.55 : ((item.isDoneToday || item.isSkippedToday) ? 0.5 : 1))
        .overlay {
            if isChecking {
                VStack(spacing: 2) {
                    ProgressView()
                    if let prefetchProgressText {
                        Text(prefetchProgressText)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded {
                    onStopChecking?()
                })
                .accessibilityLabel("更新中。タップで止める")
            }
        }
    }
}

/// Bottom line of a site row/card, shared by both layouts. One
/// combined text (novel progress included, following the text
/// instead of right-aligned) so it can use the full width to
/// the right edge; only the update date/time segment takes the
/// orange stale colour.
struct SiteCardBottomLine: View {
    @Environment(\.themePalette) private var palette
    let item: LinkItem
    var timingLabel: String? = nil
    var novelProgressText: String? = nil

    var body: some View {
        combinedText
            .font(.caption)
            .foregroundStyle(palette.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(accessibilityText)
    }

    private var combinedText: Text {
        var text = Text(lastOpenedText(item.lastOpenedAt) + "・")
            + Text(lastCheckedText(item.lastCheckedAt))
                .foregroundColor(
                    isStale(item.lastCheckedAt)
                        ? .orange : palette.secondary)
        // The episode numbers come before the timing
        // label: this line is truncated to one line, and
        // with the numbers last they were cut off
        // entirely on narrow rows (the bar showed
        // 38/44 while the list showed nothing).
        if let novelProgressText {
            text = text + Text(" " + novelProgressText)
                .font(.caption.weight(.semibold).monospacedDigit())
        }
        if let timingLabel {
            text = text + Text("・" + timingLabel)
        }
        return text
    }

    private var accessibilityText: String {
        var parts = [
            lastOpenedText(item.lastOpenedAt),
            lastCheckedText(item.lastCheckedAt)
        ]
        if let timingLabel { parts.append(timingLabel) }
        if let novelProgressText {
            parts.append("ページ数 \(novelProgressText)")
        }
        return parts.joined(separator: "、")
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

func isStale(_ date: Date?) -> Bool {
    guard let date else { return true }
    return !DayBoundary.isSameLogicalDay(date, Date())
}

func lastCheckedText(_ date: Date?) -> String {
    guard let date else { return "更新 未確認" }
    let calendar = Calendar.current
    if calendar.component(.year, from: date) == calendar.component(.year, from: Date()) {
        return "更新 " + date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
    return "更新 " + date.formatted(.dateTime.year(.twoDigits).month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
}

func lastOpenedText(_ date: Date?) -> String {
    guard let date else { return "未開封" }
    let calendar = Calendar.current
    let logicalDay = DayBoundary.logicalDate(for: date)
    let logicalToday = DayBoundary.logicalDate(for: Date())
    let days = calendar.dateComponents(
        [.day], from: logicalDay, to: logicalToday).day ?? 0
    if days == 0 { return "今日開いた" }
    if days == 1 { return "昨日開いた" }
    if days > 0 && days < 30 { return "\(days)日前に開いた" }
    return date.formatted(date: .abbreviated, time: .omitted) + "に開いた"
}

/// Draft state for the edit sheet, held in a reference type so parent
/// re-renders (e.g. after fetching a title) cannot re-initialise the
/// fields and resurrect cleared text.
@MainActor
final class LinkEditDraft: ObservableObject {
    @Published var title: String
    @Published var memo: String
    @Published var urlString: String
    @Published var contentsURLStrings: [String]
    @Published var newContentsURLString = ""
    @Published var baseEpisodeText: String
    @Published var isPinned: Bool
    @Published var isOptional: Bool
    @Published var isUpdateExcluded: Bool
    @Published var selectedTags: Set<String>
    @Published var checkTimingRaw: String
    @Published var hasStartTime: Bool
    @Published var startTime: Date
    @Published var hasEstimate: Bool
    @Published var estimateText: String
    @Published var newTag = ""
    @Published var isFetchingTitle = false
    @Published var errorMessage: String?
    @Published var novelCacheCleared = false
    @Published var savedPageDeleteMode: String
    @Published var skipRefetchIfSaved: Bool
    /// 表示切替 for this site: "domain" follows the
    /// domain's choice, otherwise a
    /// NovelOpeningDisplay raw value. The same
    /// recorded choice the reading menu switches.
    @Published var novelDisplayChoice: String

    init(item: LinkItem?, categories: [String],
         initialTitle: String = "",
         initialURLString: String = "") {
        title = item?.title ?? initialTitle
        memo = item?.memo ?? ""
        urlString = item?.urlString ?? initialURLString
        contentsURLStrings =
            item?.registeredContentsURLStrings ?? []
        baseEpisodeText = item?.baseEpisode.map(String.init) ?? ""
        isPinned = item?.isPinned ?? false
        isOptional = item?.isOptionalSite ?? false
        isUpdateExcluded = item?.isUpdateExcludedSite ?? false
        selectedTags = Set(item?.tagNames ?? [categories.first ?? "勉強"])
        checkTimingRaw = item?.checkTiming ?? "inherit"
        hasStartTime = item?.hasStartTime ?? false
        startTime = Calendar.current.date(
            bySettingHour: item?.startHour ?? 9,
            minute: item?.startMinute ?? 0,
            second: 0,
            of: Date()) ?? Date()
        hasEstimate = item?.estimateMinutes != nil
        estimateText = String(item?.estimateMinutes ?? 10)
        savedPageDeleteMode = item?.savedPageDeleteScope ?? "never"
        skipRefetchIfSaved = item?.skipsRefetchIfSaved ?? true
        novelDisplayChoice =
            item?.novelOpeningDisplayChoice ?? "domain"
    }
}

struct LinkEditView: View {
    @Environment(\.dismiss) private var dismiss
    let original: LinkItem?
    let categories: [String]
    let onSave: (LinkItem) -> Void
    var onCardChanged: () -> Void = {}
    /// Hardest saved-page deletion scope among the other
    /// same-URL registrations, and the group's IDs: the
    /// shared pages follow the hardest setting, so the
    /// clear button here must too.
    var otherRegistrationsDeleteScope: String = "all"
    var groupRegistrationIDs: [UUID] = []

    @StateObject private var draft: LinkEditDraft
    /// Shown when the registered URL is about to change
    /// while saved pages exist: the pages live under the
    /// old URL, so changing without deleting them would
    /// leave them invisible to this registration.
    @State private var showingURLChangeConfirmation = false
    @State private var showingSavedPageDeleteConfirmation = false
    @State private var savedPageDeleteResult: String?
    init(item: LinkItem?, categories: [String], initialTitle: String = "", initialURLString: String = "", onSave: @escaping (LinkItem) -> Void, onCardChanged: @escaping () -> Void = {}, otherRegistrationsDeleteScope: String = "all", groupRegistrationIDs: [UUID] = []) {
        original = item
        self.categories = categories
        self.onSave = onSave
        self.onCardChanged = onCardChanged
        self.otherRegistrationsDeleteScope =
            otherRegistrationsDeleteScope
        self.groupRegistrationIDs = groupRegistrationIDs
        _draft = StateObject(wrappedValue: LinkEditDraft(item: item, categories: categories, initialTitle: initialTitle, initialURLString: initialURLString))
    }

    private var effectiveDeleteScope: String {
        SameURLSiteGroup.harderScope(
            draft.savedPageDeleteMode,
            otherRegistrationsDeleteScope)
    }

    var body: some View {
        NavigationStack {
            Form {
                editLinkSection
                Section("タグ") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(Set(categories).union(draft.selectedTags)).sorted(), id: \.self) { value in
                                Button {
                                    if draft.selectedTags.contains(value) { draft.selectedTags.remove(value) } else { draft.selectedTags.insert(value) }
                                } label: {
                                    HStack(spacing: 4) {
                                        if draft.selectedTags.contains(value) {
                                            Image(systemName: "checkmark")
                                        }
                                        Text(value)
                                    }
                                }
                                .buttonStyle(.bordered)
                                .tint(draft.selectedTags.contains(value) ? .teal : .gray)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    HStack {
                        TextField("新しいタグ", text: $draft.newTag)
                        Button("追加") {
                            let value = draft.newTag.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !value.isEmpty, value != "すべて" { draft.selectedTags.insert(value) }
                            draft.newTag = ""
                        }
                        .disabled(draft.newTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                Section {
                    Toggle(SiteIndividualSettings.pinnedTitle, isOn: $draft.isPinned)
                    Toggle(SiteIndividualSettings.optionalTitle, isOn: $draft.isOptional)
                    Text("任意サイトはバッジ・完了判定・記録の対象に入りません。済みにするとボーナスになります。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle(SiteIndividualSettings.updateExcludedTitle, isOn: $draft.isUpdateExcluded)
                    Text("すべて最新確認・先読み・更新確認の対象から外れます。サイトを開くことや、手動の最新確認はできます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("開始・目安") {
                    Toggle("開始時刻を設定", isOn: $draft.hasStartTime)
                    if draft.hasStartTime {
                        DatePicker("開始時刻", selection: $draft.startTime,
                                   displayedComponents: .hourAndMinute)
                    }
                    Toggle("目安時間を設定", isOn: $draft.hasEstimate)
                    if draft.hasEstimate {
                        HStack {
                            Text("目安時間")
                            Spacer()
                            TextField("分", text: $draft.estimateText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 80)
                            Text("分").foregroundStyle(.secondary)
                        }
                    }
                    if let lastActual = original?.lastActualSeconds {
                        LabeledContent("前回の実際時間", value: actualDurationText(lastActual))
                    }
                }
                editTimingSection
                Section("保存ページ") {
                    Toggle(
                        SiteIndividualSettings
                            .skipRefetchIfSavedTitle,
                        isOn: $draft.skipRefetchIfSaved)
                    SettingsExplanationView("保存ページ再取得：オンでは保存済みを取り直しません。開くときも更新確認でも取り直しませんが、更新確認では最後のページだけ、次へを見つけるために確認します。まだ保存していないページの取得と、手動の再取得はします。オフでは、保存してあるかどうかに関係なく取得して変更がないか確認します。")
                    Picker("保存ページの消し方", selection: $draft.savedPageDeleteMode) {
                        Text("全部消せる").tag("all")
                        Text("既読は消せる").tag("read")
                        Text("消さない").tag("never")
                    }
                    .tint(.primary)
                    .pickerStyle(.menu)
                    SettingsExplanationView("保存ページの消し方：自動では消えず、選んだ範囲だけ消せます。「既読は消せる」は現在のページより前だけを消します。「消さない」は通常の保存ページ削除メニューで消せないための設定で、サイト削除が確定したときや設定の全削除では保存ページも消えます。")
                }
                if NovelStore.shared.isNovelURLString(draft.urlString) {
                    Section("小説モード") {
                        Picker(
                            "表示切替",
                            selection: $draft
                                .novelDisplayChoice
                        ) {
                            Text("ドメインの設定に従う")
                                .tag("domain")
                            ForEach(
                                NovelOpeningDisplay
                                    .allCases
                            ) { display in
                                Text(display.label)
                                    .tag(display.rawValue)
                            }
                        }
                        .tint(.primary)
                        SettingsExplanationView("サイトの表示切替：サイト設定が優先し、右上メニューと連動します。「ドメインの設定に従う」のときはドメインの表示を使います。テキスト表示は画像あり／画像なしから選べます。抽出できていないページは、テキスト表示が選ばれていてもページ表示になります。")
                        if original != nil {
                        Button(role: .destructive) {
                            showingSavedPageDeleteConfirmation = true
                        } label: {
                            Label(effectiveDeleteScope == "read" ? "既読分の保存ページを削除" : "保存ページを全部削除", systemImage: "trash")
                        }
                        .disabled(effectiveDeleteScope == "never")
                        if let savedPageDeleteResult {
                            Text(savedPageDeleteResult)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        }
                    }
                }
                if let errorMessage = draft.errorMessage {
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
            .alert("URLの変更",
                   isPresented: $showingURLChangeConfirmation) {
                Button("キャンセル", role: .cancel) {}
                Button("変更する") {
                    save(confirmedURLChange: true)
                }
            } message: {
                Text("基準ページURLを変更します。保存ページ、続き位置、話一覧、前後のつながりは消えません。別の作品の場合は、新しく小説サイトを登録し直してください。よろしいですか？")
            }
            .alert("保存ページを削除しますか？",
                   isPresented: $showingSavedPageDeleteConfirmation) {
                Button("キャンセル", role: .cancel) {}
                Button("削除", role: .destructive) {
                    guard let original else { return }
                    var target = original
                    target.savedPageDeleteMode = draft.savedPageDeleteMode
                    if effectiveDeleteScope == "read" {
                        let result = NovelStore.shared
                            .deleteReadSavedPages(for: target)
                        if let newBaseURL = result.newBaseURL,
                           let newBaseEpisode = result.newBaseEpisode {
                            NovelStore.shared.requestBasePageChange(
                                item: target,
                                newBaseURL: newBaseURL,
                                newBaseEpisode: newBaseEpisode,
                                reason: .readDeletion)
                            draft.urlString = newBaseURL.absoluteString
                            draft.baseEpisodeText = String(newBaseEpisode)
                        }
                        savedPageDeleteResult = result.message
                    } else if effectiveDeleteScope != "never" {
                        PageArchiveStore.remove(
                            itemID: target.id,
                            registeredURL: target.url,
                            scope: .deleteForAllRegistrations,
                            caller: "保存ページ削除")
                        NovelStore.shared.noteSavedPagesChanged(for: target)
                        savedPageDeleteResult = "保存ページを削除しました。続き位置と総数は残っています。"
                    }
                    onCardChanged()
                }
            } message: {
                Text(effectiveDeleteScope == "read"
                     ? "現在のページより前の既読分の保存ページだけを削除し、基準ページURLを現在のページへ移します。別の登録が必要とする分は消しません。総数は減りません。"
                     : "このサイトの保存ページを全部削除し、保存待ちも取り消します。続き位置と総数は残ります。")
            }
        }
    }

    /// A field whose heading stays visible after text is
    /// entered. The heading sits above the field, so a
    /// long URL or a large text size cannot push the
    /// heading off the row or truncate it.
    @ViewBuilder
    private func labeledLinkField(
        _ title: String,
        placeholder: String,
        text: Binding<String>,
        isURL: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .keyboardType(isURL ? .URL : .default)
                .textInputAutocapitalization(
                    isURL ? .never : .sentences)
                .autocorrectionDisabled(isURL)
        }
    }

    @ViewBuilder
    private var editLinkSection: some View {
        let isNovel = NovelStore.shared
            .isNovelURLString(draft.urlString)
        Section("リンク") {
            labeledLinkField(
                "名前", placeholder: "名前を入力",
                text: $draft.title)
            labeledLinkField(
                "メモ", placeholder: "メモを入力",
                text: $draft.memo)
            if !isNovel {
                labeledLinkField(
                    "URL", placeholder: "URLを入力",
                    text: $draft.urlString, isURL: true)
                Button("コピーしたURLを貼る") {
                    if let copied = UIPasteboard.general.string {
                        draft.urlString = copied
                            .trimmingCharacters(
                                in: .whitespacesAndNewlines)
                    }
                }
                .buttonStyle(.borderless)
                Button(
                    draft.isFetchingTitle
                        ? "取得中…" : "名前を取得"
                ) {
                    Task {
                        await fetchTitle(from: normalizedURL)
                    }
                }
                .buttonStyle(.borderless)
                .disabled(
                    draft.isFetchingTitle
                        || normalizedURL == nil)
            }
        }
        if isNovel {
            Section("本文") {
                labeledLinkField(
                    "基準ページURL",
                    placeholder: "基準ページURLを入力",
                    text: $draft.urlString, isURL: true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("基準ページが何話目か")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField(
                        "空欄は1話目から数える",
                        text: $draft.baseEpisodeText)
                        .keyboardType(.numberPad)
                }
                Button("コピーしたURLを貼る") {
                    if let copied = UIPasteboard.general.string {
                        draft.urlString = copied
                            .trimmingCharacters(
                                in: .whitespacesAndNewlines)
                    }
                }
                .buttonStyle(.borderless)
                Button(
                    draft.isFetchingTitle
                        ? "取得中…" : "本文から名前を取得"
                ) {
                    Task {
                        await fetchTitle(from: normalizedURL)
                    }
                }
                .buttonStyle(.borderless)
                .disabled(
                    draft.isFetchingTitle
                        || normalizedURL == nil)
            }
            Section("目次") {
                // Contents pages in registration order:
                // the order added is 目次1・2・3ページ目.
                // Each row can be edited, moved or removed.
                ForEach(
                    Array(draft.contentsURLStrings.enumerated()),
                    id: \.offset
                ) { index, _ in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text("目次\(index + 1) URL")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                draft.contentsURLStrings.swapAt(
                                    index, index - 1)
                            } label: {
                                Image(systemName: "chevron.up")
                            }
                            .buttonStyle(.borderless)
                            .disabled(index == 0)
                            .accessibilityLabel(
                                "目次\(index + 1)を上へ")
                            Button {
                                draft.contentsURLStrings.swapAt(
                                    index, index + 1)
                            } label: {
                                Image(systemName: "chevron.down")
                            }
                            .buttonStyle(.borderless)
                            .disabled(
                                index
                                    == draft.contentsURLStrings
                                        .count - 1)
                            .accessibilityLabel(
                                "目次\(index + 1)を下へ")
                            Button(role: .destructive) {
                                draft.contentsURLStrings.remove(
                                    at: index)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(
                                "目次\(index + 1)を削除")
                        }
                        TextField(
                            "目次\(index + 1) URLを入力",
                            text: $draft
                                .contentsURLStrings[index])
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("目次URLを追加")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        TextField(
                            "目次URLを入力（任意）",
                            text: $draft.newContentsURLString)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("追加") {
                            let value = draft
                                .newContentsURLString
                                .trimmingCharacters(
                                    in: .whitespacesAndNewlines)
                            if !value.isEmpty {
                                draft.contentsURLStrings
                                    .append(value)
                                draft.newContentsURLString = ""
                            }
                        }
                        .buttonStyle(.borderless)
                        .disabled(
                            draft.newContentsURLString
                                .trimmingCharacters(
                                    in: .whitespacesAndNewlines)
                                .isEmpty)
                    }
                }
                Button(
                    draft.isFetchingTitle
                        ? "取得中…" : "目次から名前を取得"
                ) {
                    Task {
                        await fetchTitle(
                            from: normalizedContentsURLs.first)
                    }
                }
                .buttonStyle(.borderless)
                .disabled(
                    draft.isFetchingTitle
                        || normalizedContentsURLs.isEmpty)
            }
        }
    }

    @ViewBuilder
    private var editTimingSection: some View {
        Section("取得条件") {
            Picker("取得条件", selection: $draft.checkTimingRaw) {
                Text("全体設定に従う").tag("inherit")
                Text("常時").tag("always")
                Text("Wi-Fi時のみ").tag("wifiOnly")
                Text("キャッシュ利用").tag("cache")
                Text("手動").tag("manual")
            }
            .tint(.primary)
            .pickerStyle(.menu)
        }
    }

    private var normalizedURL: URL? {
        var text = draft.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") {
            text = "https://" + text
        }
        guard let url = URL(string: text),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil else { return nil }
        return url
    }

    /// Whether saving would change the registered URL
    /// while saved pages exist under the old one. The
    /// pages are stored per registered URL, so they
    /// would become invisible to this registration
    /// (the episode count showed 「不明」); the change
    /// therefore asks first and deletes them on OK.
    /// No saved pages, no dialog.
    private var urlChangeNeedsConfirmation: Bool {
        guard let original, let url = normalizedURL
        else { return false }
        let changed: Bool
        if let originalURL = original.url {
            changed = PageArchiveStore.normalizedURLKey(
                originalURL)
                != PageArchiveStore.normalizedURLKey(url)
        } else {
            changed = original.urlString
                .trimmingCharacters(
                    in: .whitespacesAndNewlines)
                != url.absoluteString
        }
        return changed
    }

    private func save(confirmedURLChange: Bool = false) {
        guard let url = normalizedURL else {
            draft.errorMessage = "URLを確認してください。"
            return
        }
        var estimateMinutes: Int?
        if draft.hasEstimate {
            guard let estimate = Int(draft.estimateText.trimmingCharacters(in: .whitespacesAndNewlines)),
                  (1...1440).contains(estimate) else {
                draft.errorMessage = "目安時間は1分から1440分で入力してください。"
                return
            }
            estimateMinutes = estimate
        }
        if !confirmedURLChange,
           urlChangeNeedsConfirmation {
            showingURLChangeConfirmation = true
            return
        }
        let contentsValues = draft.contentsURLStrings
            + [draft.newContentsURLString]
        let contentsURLs = normalizedContentsURLs(
            from: contentsValues)
        if contentsValues.contains(where: {
            !$0.trimmingCharacters(
                in: .whitespacesAndNewlines).isEmpty
        }), contentsURLs.count != contentsValues.filter({
            !$0.trimmingCharacters(
                in: .whitespacesAndNewlines).isEmpty
        }).count {
            draft.errorMessage =
                "目次URLを確認してください。同じ目次URLは重複して登録できません。"
            return
        }
        let startParts = Calendar.current.dateComponents([.hour, .minute], from: draft.startTime)
        let finalTitle = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave(LinkItem(
            id: original?.id ?? UUID(),
            title: finalTitle.isEmpty ? (url.host ?? "リンク") : finalTitle,
            urlString: url.absoluteString,
            isPinned: draft.isPinned,
            lastOpenedAt: original?.lastOpenedAt,
            category: draft.selectedTags.sorted().first,
            tags: draft.selectedTags.sorted(),
            checkTiming: draft.checkTimingRaw == "inherit" ? nil : draft.checkTimingRaw,
            lastCheckedAt: original?.lastCheckedAt,
                pageZoom: original?.pageZoom,
                memo: draft.memo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : draft.memo.trimmingCharacters(in: .whitespacesAndNewlines),
                isLinkBroken: original?.isLinkBroken,
                createdAt: original?.createdAt ?? Date(),
                isArchived: original?.isArchived,
                doneAt: original?.doneAt,
                skippedAt: original?.skippedAt,
                isOptional: draft.isOptional,
                isUpdateExcluded: draft.isUpdateExcluded,
                startHour: draft.hasStartTime ? startParts.hour : nil,
                startMinute: draft.hasStartTime ? startParts.minute : nil,
                estimateMinutes: estimateMinutes,
                startedAt: original?.startedAt,
                lastActualSeconds: original?.lastActualSeconds,
                savedPageDeleteMode: draft.savedPageDeleteMode,
                deletionPendingAt: original?.deletionPendingAt,
                doneLogicalDay: original?.doneLogicalDay,
                contentsURLString:
                    contentsURLs.first?.absoluteString,
                baseEpisode: Int(draft.baseEpisodeText.trimmingCharacters(in: .whitespacesAndNewlines)),
                contentsURLStrings:
                    contentsURLs.map(\.absoluteString),
                novelShowImages:
                    draft.novelDisplayChoice == "domain"
                    ? original?.novelShowImages : nil,
                skipRefetchIfSaved: draft.skipRefetchIfSaved,
                novelOpeningDisplay:
                    draft.novelDisplayChoice == "domain"
                    ? nil : draft.novelDisplayChoice
        ))
        dismiss()
    }

    /// Contents URLs as entered, normalised and
    /// de-duplicated by the one URL identity, keeping
    /// registration order. Invalid entries are dropped
    /// here; `save` compares counts and refuses instead
    /// of silently dropping one.
    private var normalizedContentsURLs: [URL] {
        normalizedContentsURLs(
            from: draft.contentsURLStrings)
    }

    private func normalizedContentsURLs(
        from values: [String]
    ) -> [URL] {
        var seen: Set<String> = []
        var result: [URL] = []
        for value in values {
            var text = value.trimmingCharacters(
                in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if !text.contains("://") {
                text = "https://" + text
            }
            guard let url = URL(string: text),
                  ["http", "https"].contains(
                      url.scheme?.lowercased() ?? ""),
                  url.host != nil else { continue }
            let key = PageArchiveStore
                .normalizedURLKey(url)
            if seen.insert(key).inserted {
                result.append(url)
            }
        }
        return result
    }

    private func fetchTitle(from url: URL?) async {
        guard let url else { return }
        draft.isFetchingTitle = true
        defer { draft.isFetchingTitle = false }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = TimeInterval(TimeoutSettingsStore.parameters(for: .screen).updateCheckSeconds)
            let (data, _) = try await NetworkActivityCenter.shared.data(for: request)
            let html = String(decoding: data.prefix(200_000), as: UTF8.self)
            if let fetched = Self.extractTitle(from: html), !fetched.isEmpty {
                draft.title = fetched
                draft.errorMessage = nil
            } else {
                draft.errorMessage = "名前を取得できませんでした。手で入力してください。"
            }
        } catch {
            draft.errorMessage = "名前を取得できませんでした。手で入力してください。"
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


/// The old reminder repeat, kept only to read reminders and
/// backups saved before reminders shared the task repeat.
enum ReminderRepeat: String, Codable {
    case daily, weekdays, weekends, weekly, once
}

/// The one condition a reminder can carry. The reminder is
/// reserved only while the condition holds at a rebuild
/// (app open, state change, day rollover); future state is
/// never predicted.
enum ReminderCondition: String, Codable, CaseIterable, Identifiable {
    case none
    case nonIndividualRemaining
    case cleanupTarget

    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: return "条件なし"
        case .nonIndividualRemaining:
            return "個別通知以外の未完了がある"
        case .cleanupTarget:
            return "お掃除対象のデータがある"
        }
    }
}

struct ReminderItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var message: String
    var hour: Int
    var minute: Int
    /// The same repeat settings as a task (kind, parameters,
    /// interval, start day, optional end day, normal-day shift).
    var schedule: RepeatSchedule
    var condition: ReminderCondition = .none
    var isEnabled: Bool = true
    var linkID: UUID?

    var timeText: String { String(format: "%d:%02d", hour, minute) }
    var repeatLabel: String { schedule.repeatText }

    /// One line for the list: repeat, time, and the condition
    /// when one is set.
    var summaryText: String {
        var parts = ["\(repeatLabel) \(timeText)"]
        if condition != .none { parts.append(condition.label) }
        return parts.joined(separator: "・")
    }

    /// The next moment this reminder should fire, or nil when
    /// the schedule has none left. Only this one moment is
    /// ever reserved.
    func nextFireDate(boundary: DayBoundary,
                      after: Date = Date()) -> Date? {
        TaskStore.nextFireDate(
            schedule: schedule, hour: hour, minute: minute,
            boundary: boundary, after: after)
    }

    /// Whether a one-off reminder's moment has passed. Such a
    /// reminder is turned off automatically and left in the
    /// list, whether or not its condition let it notify.
    func isPastOneTime(boundary: DayBoundary,
                       now: Date = Date()) -> Bool {
        guard schedule.kind == .once else { return false }
        return boundary.notificationStart(
            scheduledDay: schedule.startDay,
            hour: hour, minute: minute) <= now
    }

    enum CodingKeys: String, CodingKey {
        case id, message, hour, minute, schedule, condition,
             isEnabled, linkID
        // Read-only legacy keys, converted in `init(from:)`.
        case repeatRule, weekdays
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(message, forKey: .message)
        try container.encode(hour, forKey: .hour)
        try container.encode(minute, forKey: .minute)
        try container.encode(schedule, forKey: .schedule)
        try container.encode(condition, forKey: .condition)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encodeIfPresent(linkID, forKey: .linkID)
    }
}

/// Tolerant decode, like the backup structures above. Reminders
/// saved before the shared repeat carry `repeatRule` (and
/// `weekdays` for 毎週) instead of `schedule`; they convert to
/// the same meaning with no condition. An old one-off takes
/// the next coming date of its time as its start day, so its
/// next notification is preserved instead of becoming past.
extension ReminderItem {
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.tolerant(UUID.self, forKey: .id, default: UUID(),
                                label: "リマインダーの識別子")
        message = container.tolerant(String.self, forKey: .message,
                                     default: "",
                                     label: "リマインダーの文面")
        hour = container.tolerantInt(
            forKey: .hour, default: 20,
            label: "リマインダーの時刻（時）", range: 0...23)
        minute = container.tolerantInt(
            forKey: .minute, default: 0,
            label: "リマインダーの時刻（分）", range: 0...59)
        condition = container.tolerantOptional(
            ReminderCondition.self, forKey: .condition,
            label: "リマインダーの条件", recordMissing: false) ?? .none
        isEnabled = container.tolerant(Bool.self, forKey: .isEnabled,
                                       default: true,
                                       label: "リマインダーの通知")
        linkID = container.tolerantOptional(
            UUID.self, forKey: .linkID,
            label: "リマインダーで開くサイト")
        if let decodedSchedule = container.tolerantOptional(
            RepeatSchedule.self, forKey: .schedule,
            label: "リマインダーの繰り返し", recordMissing: false) {
            schedule = decodedSchedule
        } else {
            let legacyRule = container.tolerantOptional(
                ReminderRepeat.self, forKey: .repeatRule,
                label: "リマインダーの繰り返し", recordMissing: false)
            if legacyRule == nil {
                decoder.decodeIssues?.recordMissing(
                    "リマインダーの繰り返し")
            }
            let legacyWeekdays = container.tolerantOptionalIntArray(
                forKey: .weekdays,
                label: "リマインダーの曜日", range: 1...7) ?? []
            let boundary = DayBoundary.current
            let now = Date()
            let logicalToday = boundary.logicalDate(for: now)
            switch legacyRule ?? .daily {
            case .daily:
                schedule = RepeatSchedule(
                    kind: .daily, startDay: logicalToday)
            case .weekdays:
                schedule = RepeatSchedule(
                    kind: .weekdays, startDay: logicalToday)
            case .weekends:
                schedule = RepeatSchedule(
                    kind: .weekends, startDay: logicalToday)
            case .weekly:
                // An old 毎週 with no weekday chosen fired every
                // day, so it converts to 毎日 to keep its meaning.
                schedule = legacyWeekdays.isEmpty
                    ? RepeatSchedule(kind: .daily,
                                     startDay: logicalToday)
                    : RepeatSchedule(kind: .weekly,
                                     weekdays: legacyWeekdays,
                                     startDay: logicalToday)
            case .once:
                let candidate = boundary.notificationStart(
                    scheduledDay: logicalToday,
                    hour: hour, minute: minute)
                let startDay = candidate > now
                    ? logicalToday
                    : Calendar.current.date(
                        byAdding: .day, value: 1, to: logicalToday)
                        ?? logicalToday
                schedule = RepeatSchedule(
                    kind: .once, startDay: startDay)
            }
        }
    }
}

@MainActor
final class ReminderStore: ObservableObject {
    @Published var items: [ReminderItem] = [] { didSet { save() } }
    // Keys and initial values are defined once in AppSettings.
    @Published var signingEnabled: Bool { didSet { AppSettings.set(.bool(signingEnabled), for: .signingEnabled) } }
    @Published var signingHour: Int { didSet { AppSettings.set(.int(signingHour), for: .signingHour) } }
    @Published var signingMinute: Int { didSet { AppSettings.set(.int(signingMinute), for: .signingMinute) } }
    @Published var manualExpiry: Date? { didSet { UserDefaults.standard.set(manualExpiry?.timeIntervalSince1970, forKey: "pocketLink.signingReminder.manualExpiry") } }
    @Published var shortcutName: String { didSet { AppSettings.set(.string(shortcutName), for: .signingShortcutName) } }
    /// Backup-export reminder, like the signing reminder: on
    /// for a new install and after a settings reset (an
    /// existing install that never stored it stays off),
    /// fires once when the chosen number of days has
    /// passed since the last export (or since it was turned on,
    /// if nothing has been exported yet) at the chosen time.
    @Published var backupEnabled: Bool { didSet { AppSettings.set(.bool(backupEnabled), for: .backupReminderEnabled) } }
    @Published var backupDays: Int { didSet { AppSettings.set(.int(backupDays), for: .backupReminderDays) } }
    @Published var backupHour: Int { didSet { AppSettings.set(.int(backupHour), for: .backupReminderHour) } }
    @Published var backupMinute: Int { didSet { AppSettings.set(.int(backupMinute), for: .backupReminderMinute) } }
    /// When the reminder was turned on; the countdown base while
    /// nothing has ever been exported.
    @Published var backupEnabledAt: Date? { didSet { UserDefaults.standard.set(backupEnabledAt?.timeIntervalSince1970, forKey: "pocketLink.backupReminder.enabledAt") } }

    /// Suppresses the save while reloading from the database.
    private var isReloading = false
    /// The one notification master switch, the same value
    /// remaining-item notifications and Pomodoro read.
    /// Existing reminders/signing notifications keep their own
    /// settings, but are not reserved while notifications as
    /// a whole are off. Never set yet counts as on, as before.
    var notificationsEnabled: Bool {
        RemainingNotificationSettings.migrateMasterEnabledIfNeeded()
        return NotificationMasterStore.currentValue() ?? true
    }
    /// Capacity left for existing reminders/signing notifications after
    /// remaining notifications have been allocated within iOS's limit.
    var pendingLimit = 64
    private var scheduleGeneration = 0
    /// The latest condition judgments, computed by the caller
    /// that rebuilt notifications (foreground refresh,
    /// background home update, day rollover) from the same
    /// context, so every path judges conditions the same way.
    /// A condition with no judgment yet does not reserve.
    private var conditionResults: [ReminderCondition: Bool] = [:]

    /// Judges each condition an enabled reminder actually uses,
    /// reusing the remaining-notification judgment and the
    /// cleanup scan instead of duplicating either.
    func updateConditionResults(
        context: RemainingNotificationContext,
        notificationStore: RemainingNotificationStore
    ) {
        var results: [ReminderCondition: Bool] = [.none: true]
        if items.contains(where: {
            $0.isEnabled && $0.condition == .nonIndividualRemaining
        }) {
            results[.nonIndividualRemaining] =
                notificationStore.hasNonIndividualRemaining(
                    context: context)
        }
        if items.contains(where: {
            $0.isEnabled && $0.condition == .cleanupTarget
        }) {
            // Includes saved-page pending entries that
            // failed three or more times.
            results[.cleanupTarget] =
                OrphanCleanup.hasCleanupTarget()
        }
        conditionResults = results
    }

    private func conditionIsMet(_ condition: ReminderCondition) -> Bool {
        condition == .none || conditionResults[condition] == true
    }

    /// Turns off one-off reminders whose moment has passed,
    /// leaving them in the list. Runs on every reservation
    /// rebuild, whether or not the condition let the reminder
    /// notify and whether or not notifications are on.
    func disablePastOneTimeReminders(now: Date = Date()) {
        let boundary = DayBoundary.current
        var updated = items
        var changed = false
        for index in updated.indices
        where updated[index].isEnabled
            && updated[index].isPastOneTime(boundary: boundary, now: now) {
            updated[index].isEnabled = false
            changed = true
        }
        if changed { items = updated }
    }

    var estimatedPendingCount: Int {
        guard notificationsEnabled else { return 0 }
        let boundary = DayBoundary.current
        let now = Date()
        var count = items.filter {
            $0.isEnabled && conditionIsMet($0.condition)
                && $0.nextFireDate(boundary: boundary, after: now) != nil
        }.count
        if signingEnabled, let expiry = signingExpiry {
            for daysBefore in [2, 1, 0] {
                guard let day = Calendar.current.date(byAdding: .day, value: -daysBefore, to: expiry) else { continue }
                var components = Calendar.current.dateComponents([.year, .month, .day], from: day)
                components.hour = signingHour
                components.minute = signingMinute
                if let fireDate = Calendar.current.date(from: components), fireDate > Date() {
                    count += 1
                }
            }
        }
        if backupEnabled, backupFireDate() != nil {
            count += 1
        }
        return count
    }

    /// Last backup time: the automatic/manual backup success, or
    /// a legacy manual export from before exports were removed.
    var lastExportDate: Date? {
        let value = max(
            UserDefaults.standard.double(forKey: "pocketLink.lastExportAt"),
            UserDefaults.standard.double(forKey: "pocketLink.autoBackup.lastSuccessAt"))
        return value > 0 ? Date(timeIntervalSince1970: value) : nil
    }

    /// Countdown base: the last export, or the day the reminder
    /// was turned on when nothing has been exported yet.
    var backupBaseDate: Date? { lastExportDate ?? backupEnabledAt }

    /// When the backup reminder should fire: `backupDays` days
    /// after the base date, at the chosen time. If that moment
    /// has already passed, the next occurrence of the chosen
    /// time (today if still ahead, otherwise tomorrow).
    func backupFireDate(now: Date = Date()) -> Date? {
        guard backupEnabled, let base = backupBaseDate else { return nil }
        let calendar = Calendar.current
        guard let dueDay = calendar.date(byAdding: .day, value: backupDays,
                                         to: calendar.startOfDay(for: base)),
              let due = calendar.date(bySettingHour: backupHour, minute: backupMinute,
                                      second: 0, of: dueDay) else { return nil }
        if due > now { return due }
        return calendar.nextDate(after: now,
                                 matching: DateComponents(hour: backupHour, minute: backupMinute),
                                 matchingPolicy: .nextTime)
    }

    func setBackupEnabled(_ enabled: Bool) {
        if enabled, lastExportDate == nil {
            backupEnabledAt = Date()
        }
        backupEnabled = enabled
    }

    /// Applies backup-reminder settings from a backup file.
    func applyBackupReminder(enabled: Bool, days: Int, hour: Int, minute: Int) {
        backupDays = min(365, max(1, days))
        backupHour = min(23, max(0, hour))
        backupMinute = min(59, max(0, minute))
        if enabled, lastExportDate == nil {
            backupEnabledAt = Date()
        }
        backupEnabled = enabled
    }

    func resetBackupReminder() {
        backupEnabled = AppSettings.resetBool(.backupReminderEnabled)
        backupDays = AppSettings.resetInt(.backupReminderDays)
        backupHour = AppSettings.resetInt(.backupReminderHour)
        backupMinute = AppSettings.resetInt(.backupReminderMinute)
        // On from the reset, counting from the reset day
        // while nothing has been backed up yet; with a
        // backup already there, the last backup is the base.
        backupEnabledAt = backupEnabled && lastExportDate == nil
            ? Date() : nil
    }

    /// Settings reset: reminders, the signing notice and the
    /// backup reminder return to their initial values.
    func resetSettings() {
        items = []
        signingEnabled = AppSettings.resetBool(.signingEnabled)
        signingHour = AppSettings.resetInt(.signingHour)
        signingMinute = AppSettings.resetInt(.signingMinute)
        manualExpiry = nil
        shortcutName = AppSettings.resetString(.signingShortcutName)
        resetBackupReminder()
    }

    init() {
        shortcutName = AppSettings.string(.signingShortcutName)
        signingEnabled = AppSettings.bool(.signingEnabled)
        signingHour = AppSettings.int(.signingHour)
        signingMinute = AppSettings.int(.signingMinute)
        if let value = UserDefaults.standard.object(forKey: "pocketLink.signingReminder.manualExpiry") as? Double, value > 0 {
            manualExpiry = Date(timeIntervalSince1970: value)
        } else { manualExpiry = nil }
        backupEnabled = AppSettings.bool(.backupReminderEnabled)
        backupDays = min(365, max(1, AppSettings.int(.backupReminderDays)))
        backupHour = AppSettings.int(.backupReminderHour)
        backupMinute = AppSettings.int(.backupReminderMinute)
        if let value = UserDefaults.standard.object(forKey: "pocketLink.backupReminder.enabledAt") as? Double, value > 0 {
            backupEnabledAt = Date(timeIntervalSince1970: value)
        } else { backupEnabledAt = nil }
        // Reminders are centre data in SQLite; the signing /
        // backup reminder settings above stay in UserDefaults.
        items = CoreDatabase.loadReminders()
    }

    var profileExpiry: Date? { Self.readProfileExpiry() }
    var signingExpiry: Date? { profileExpiry ?? manualExpiry }

    /// Reloads reminders stored by a background rebuild (for
    /// example a one-off turned off at day rollover), so the
    /// foreground copy does not overwrite it later. The name
    /// is kept from the UserDefaults era.
    func reloadFromDefaults() {
        let loaded = CoreDatabase.loadReminders()
        guard loaded != items else { return }
        isReloading = true
        items = loaded
        isReloading = false
    }

    func upsert(_ item: ReminderItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item } else { items.append(item) }
        Task { await scheduleAll(requestPermission: item.isEnabled) }
    }
    func delete(_ item: ReminderItem) { items.removeAll { $0.id == item.id }; Task { await scheduleAll(requestPermission: false) } }
    func setEnabled(_ item: ReminderItem, _ enabled: Bool) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].isEnabled = enabled
        Task { await scheduleAll(requestPermission: enabled) }
    }
    func runShortcut() {
        TaskShortcutLauncher.run(shortcutName)
    }
    func markRefreshedToday() {
        manualExpiry = Calendar.current.date(byAdding: .day, value: 7, to: Date())
        Task { await scheduleAll(requestPermission: signingEnabled) }
    }

    func scheduleAll(requestPermission: Bool) async {
        disablePastOneTimeReminders()
        scheduleGeneration += 1
        let generation = scheduleGeneration
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        guard generation == scheduleGeneration, !Task.isCancelled else { return }
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix("reminder.") || $0.hasPrefix("signing.") || $0.hasPrefix("backup.") })
        let remainingPendingCount = pending.filter { $0.identifier.hasPrefix("remaining.") }.count
        let pomodoroPendingCount = pending.filter {
            $0.identifier.hasPrefix(PomodoroStore.phaseEndNotificationID)
        }.count
        let effectivePendingLimit = min(
            pendingLimit,
            max(0, 64 - remainingPendingCount - pomodoroPendingCount))
        guard notificationsEnabled, effectivePendingLimit > 0 else { return }
        let needsPermission = signingEnabled || backupEnabled || items.contains(where: \.isEnabled)
        guard needsPermission else { return }
        if requestPermission {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            guard generation == scheduleGeneration, !Task.isCancelled else { return }
        }

        var scheduled = 0
        // Signing notifications are time-critical, so reserve them before
        // ordinary reminders when capacity is tight.
        if signingEnabled, let expiry = signingExpiry {
            for daysBefore in [2, 1, 0] where scheduled < effectivePendingLimit {
                guard generation == scheduleGeneration, !Task.isCancelled else { return }
                guard let day = Calendar.current.date(byAdding: .day, value: -daysBefore, to: expiry) else { continue }
                var components = Calendar.current.dateComponents([.year, .month, .day], from: day)
                components.hour = signingHour; components.minute = signingMinute
                guard let fireDate = Calendar.current.date(from: components), fireDate > Date() else { continue }
                let content = UNMutableNotificationContent()
                if AppLockStore.currentConfig().hidesNotificationContent {
                    content.title = "毎日ちょっとずつ"
                    content.body = "お知らせがあります"
                } else {
                    content.title = "署名を更新してください"
                    content.body = daysBefore == 0 ? "今日が署名期限です。SideStoreでRefreshしてね。" : "署名期限まであと\(daysBefore)日です。SideStoreでRefreshしてね。"
                }
                content.sound = .default
                let name = shortcutName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { content.userInfo = ["shortcutName": name] }
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                if await NotificationBudget.add(UNNotificationRequest(identifier: "signing.\(daysBefore)", content: content, trigger: trigger)) {
                    scheduled += 1
                }
            }
        }
        // After the signing notice, the backup reminder and
        // ordinary reminders compete by fire date, soonest
        // first, instead of list order. Ordinary reminders
        // reserve only their next one occurrence, and only
        // while their condition holds; reservations are rebuilt
        // when the app opens, state changes, and at day
        // rollover, which is what moves the next occurrence
        // forward.
        let boundary = DayBoundary.current
        let now = Date()
        var pooled: [(date: Date, request: UNNotificationRequest)] = []
        if let request = backupReminderRequest() {
            pooled.append((NotificationBudget.fireDate(of: request), request))
        }
        for item in items where item.isEnabled
            && conditionIsMet(item.condition) {
            guard let fireDate = item.nextFireDate(
                boundary: boundary, after: now) else { continue }
            let content = UNMutableNotificationContent()
            content.title = "毎日ちょっとずつ"
            content.body = AppLockStore.currentConfig().hidesNotificationContent
                ? "お知らせがあります" : item.message
            content.sound = .default
            if let linkID = item.linkID { content.userInfo = ["linkID": linkID.uuidString] }
            let components = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: fireDate)
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: components, repeats: false)
            pooled.append((fireDate, UNNotificationRequest(
                identifier: "reminder.\(item.id.uuidString)",
                content: content, trigger: trigger)))
        }
        for entry in pooled.sorted(by: {
            $0.date != $1.date
                ? $0.date < $1.date
                : $0.request.identifier < $1.request.identifier
        }) {
            guard scheduled < effectivePendingLimit else { break }
            guard generation == scheduleGeneration, !Task.isCancelled else { return }
            if await NotificationBudget.add(entry.request) {
                scheduled += 1
            }
        }
    }

    /// The backup-reminder request counted from the last backup,
    /// or nil when the reminder is off or has no future fire date.
    private func backupReminderRequest() -> UNNotificationRequest? {
        guard backupEnabled,
              let fireDate = backupFireDate(), fireDate > Date()
        else { return nil }
        let content = UNMutableNotificationContent()
        if AppLockStore.currentConfig().hidesNotificationContent {
            content.title = "毎日ちょっとずつ"
            content.body = "お知らせがあります"
        } else {
            content.title = "バックアップしてください"
            if lastExportDate == nil {
                content.body = "まだバックアップしていません。バックアップしておきませんか？"
            } else {
                content.body = "最後のバックアップから\(backupDays)日以上たっています。バックアップしておきませんか？"
            }
        }
        content.sound = .default
        content.userInfo = ["kind": "backup"]
        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: components, repeats: false)
        return UNNotificationRequest(
            identifier: "backup.reminder", content: content,
            trigger: trigger)
    }

    /// Rebuilds only the backup reminder, counted from the last
    /// backup. Called right after a backup succeeds (manual button
    /// and background Shortcut alike) so the old schedule does not
    /// fire before the app is opened again. Other notification
    /// kinds are left untouched; when notifications as a whole or
    /// the backup reminder itself are off, nothing is scheduled.
    func rescheduleBackupReminder() async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(
            withIdentifiers: ["backup.reminder"])
        guard notificationsEnabled,
              let request = backupReminderRequest() else { return }
        await NotificationBudget.add(request)
    }

    private func save() {
        // Never create the database from a store save; the
        // startup gate owns creation / migration.
        guard !isReloading, CoreDatabase.databaseExists else { return }
        CoreDatabase.saveReminders(items)
    }

    private static func readProfileExpiry() -> Date? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .isoLatin1),
              let keyRange = text.range(of: "<key>ExpirationDate</key>"),
              let dateStart = text.range(of: "<date>", range: keyRange.upperBound..<text.endIndex),
              let dateEnd = text.range(of: "</date>", range: dateStart.upperBound..<text.endIndex) else { return nil }
        return ISO8601DateFormatter().date(from: String(text[dateStart.upperBound..<dateEnd.lowerBound]))
    }
}

struct ReminderListView: View, Equatable {
    /// The parent redraws for every update-check stamp and
    /// spinner change; without this the notification
    /// settings list rebuilt (and flickered) with it. Only
    /// what the list actually shows decides equality: the
    /// two stores by identity (their own published changes
    /// still redraw), link id/title pairs, categories and
    /// task tags. Closures are actions, not display state.
    static func == (
        lhs: ReminderListView, rhs: ReminderListView
    ) -> Bool {
        lhs.store === rhs.store
            && lhs.notificationStore === rhs.notificationStore
            && lhs.links.map { "\($0.id.uuidString)|\($0.title)" }
                == rhs.links.map {
                    "\($0.id.uuidString)|\($0.title)"
                }
            && lhs.categories == rhs.categories
            && lhs.taskTags == rhs.taskTags
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: ReminderStore
    @ObservedObject var notificationStore: RemainingNotificationStore
    let links: [LinkItem]
    let categories: [String]
    var taskTags: Set<String> = []
    let onNotificationsChanged: (Bool) -> Void
    var onClearNotifications: (@escaping (Int, Int) -> Void) -> Void = { _ in }
    var onRecreateNotifications: (@escaping (Int) -> Void) -> Void = { _ in }
    @State private var maintenanceResult: String?
    @State private var maintenanceWorking = false
    @State private var showingClearConfirm = false
    @State private var showingNotificationList = false
    @State private var editingItem: ReminderItem?
    @State private var showingAdd = false
    @State private var editingRule: RemainingNotificationRule?
    @State private var showingAddRule = false
    @State private var editingTimeSignal: TimeSignal?
    @State private var showingAddTimeSignal = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("通知", isOn: Binding(
                        get: { notificationStore.masterEnabled },
                        set: { value in
                            notificationStore.setMasterEnabled(value)
                            onNotificationsChanged(value)
                        }
                    ))
                }

                Section {
                    ForEach(notificationStore.rules) { rule in
                        RemainingNotificationRuleRow(
                            rule: rule,
                            individualOverallLabel: notificationStore
                                .individualOverallLabel(for: rule),
                            onEdit: {
                                editingRule = rule
                            },
                            onEnabledChanged: { enabled in
                                notificationStore.setRuleEnabled(
                                    rule, enabled: enabled)
                                onNotificationsChanged(enabled)
                            },
                            taskTags: taskTags)
                        // Leading swipe duplicates the rule
                        // (off, directly below). No full swipe
                        // and no long-press menu, so it cannot
                        // fight the long-press drag reorder,
                        // the row tap, the toggle, or the
                        // trailing swipe delete.
                        .swipeActions(edge: .leading,
                                      allowsFullSwipe: false) {
                            Button {
                                notificationStore.duplicateRule(rule)
                                onNotificationsChanged(false)
                            } label: {
                                Label("複製",
                                      systemImage: "plus.square.on.square")
                            }
                            .tint(.blue)
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { notificationStore.rules[$0] }.forEach(notificationStore.deleteRule)
                        onNotificationsChanged(false)
                    }
                    .onMove { offsets, destination in
                        notificationStore.moveRules(
                            fromOffsets: offsets, toOffset: destination)
                        onNotificationsChanged(false)
                    }
                    Button { showingAddRule = true } label: {
                        Label("未完了通知を追加", systemImage: "plus")
                    }
                    Picker("あとで知らせる", selection: Binding(
                        get: { notificationStore.snoozeMinutes },
                        set: { value in
                            notificationStore.setSnoozeMinutes(value)
                            onNotificationsChanged(false)
                        }
                    )) {
                        ForEach(AppSettings.choices(
                                    .notificationSnoozeMinutes),
                                id: \.value) { choice in
                            Text(choice.label)
                                .tag(Int(choice.value) ?? 0)
                        }
                    }
                    .tint(.primary)
                } header: {
                    Text("未完了通知")
                } footer: {
                    SettingsExplanationView("未完了通知：回数が尽きると止まります。あとから追加した場合、今日の通知タイミングが残っていればその時刻に、残っていなければ追加した時点で通知します。ルールを右へスワイプすると複製でき、複製はオフで元の真下に入ります。")
                }

                Section("署名更新") {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("署名を更新してください")
                            Text(expiryText).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(get: { store.signingEnabled }, set: { value in
                            store.signingEnabled = value
                            onNotificationsChanged(value)
                        })).labelsHidden()
                    }
                    DatePicker("通知時刻", selection: signingTime, displayedComponents: .hourAndMinute)
                    HStack {
                        TextField("ショートカット名・URL", text: $store.shortcutName)
                        Button("実行") { store.runShortcut() }
                            .disabled(store.shortcutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if store.profileExpiry == nil {
                        Button("今日更新した") {
                            store.markRefreshedToday()
                            onNotificationsChanged(false)
                        }
                    }
                }

                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("バックアップしてください")
                            Text(backupStatusText).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(get: { store.backupEnabled }, set: { value in
                            store.setBackupEnabled(value)
                            onNotificationsChanged(value)
                        })).labelsHidden()
                    }
                    Stepper("最後のバックアップから\(store.backupDays)日たったら", value: Binding(
                        get: { store.backupDays },
                        set: { value in
                            store.backupDays = value
                            onNotificationsChanged(false)
                        }), in: 1...365)
                    DatePicker("通知時刻", selection: backupTime, displayedComponents: .hourAndMinute)
                } header: {
                    Text("バックアップ")
                } footer: {
                    SettingsExplanationView("バックアップ通知：最後のバックアップから数えます。バックアップすると数え直し、まだバックアップしていない場合はオンにした日から数えます。通知をタップすると、データ画面のバックアップ欄が開きます。")
                }

                Section("リマインダー") {
                    if store.items.isEmpty {
                        Text("下のボタンから追加できます。").foregroundStyle(.secondary)
                    }
                    ForEach(store.items) { item in
                        HStack {
                            Button { editingItem = item } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.message).foregroundStyle(.primary)
                                    Text(item.summaryText + (links.first(where: { $0.id == item.linkID }).map { "・" + $0.title } ?? "")).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Toggle("", isOn: Binding(get: { item.isEnabled }, set: { value in
                                store.setEnabled(item, value)
                                onNotificationsChanged(value)
                            })).labelsHidden()
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { store.items[$0] }.forEach(store.delete)
                        onNotificationsChanged(false)
                    }
                    Button { showingAdd = true } label: {
                        Label("リマインダーを追加", systemImage: "plus")
                    }
                }

                Section {
                    if notificationStore.timeSignals.isEmpty {
                        Text("下のボタンから追加できます。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(TimeSignal.sorted(
                        notificationStore.timeSignals)) { signal in
                        TimeSignalRow(signal: signal) {
                            editingTimeSignal = signal
                        } onToggle: { enabled in
                            notificationStore.setTimeSignalEnabled(
                                id: signal.id, enabled: enabled)
                            onNotificationsChanged(enabled)
                        }
                        // Leading swipe duplicates, the same
                        // operation as a remaining-notification
                        // rule: every setting copied, the copy
                        // off and directly below the original.
                        .swipeActions(edge: .leading,
                                      allowsFullSwipe: false) {
                            Button {
                                notificationStore
                                    .duplicateTimeSignal(id: signal.id)
                                onNotificationsChanged(false)
                            } label: {
                                Label("複製",
                                      systemImage: "plus.square.on.square")
                            }
                            .tint(.blue)
                        }
                        .swipeActions(edge: .trailing,
                                      allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                notificationStore
                                    .deleteTimeSignal(
                                        id: signal.id)
                                onNotificationsChanged(false)
                            } label: {
                                Label("削除", systemImage: "trash")
                            }
                        }
                    }
                    Button { showingAddTimeSignal = true } label: {
                        Label("時報を追加", systemImage: "plus")
                    }
                } header: {
                    Text("時報")
                } footer: {
                    SettingsExplanationView("時報：決めた時刻に音で知らせます。同じ時刻の時報を複数登録でき、時刻順（同じ時刻では過ごし方順）に並びます。右へスワイプすると複製でき、複製はオフで元の真下に入ります。「音だけ鳴らす」と通常通知は通知全体スイッチに従い、音だけはアプリが止められていると鳴らないことがあります。「マナーモードでも音源を鳴らす」は通知全体がオフでも鳴り、アラーム表示と停止ボタンが出て、止めるまで繰り返されることがあります。日替わり時刻より前の時報は、前日分の過ごし方で判定します。")
                }

                Section {
                    Toggle(isOn: Binding(
                        get: {
                            notificationStore
                                .clearsYesterdayDeliveredNotifications
                        },
                        set: { value in
                            notificationStore
                                .setClearsYesterdayDeliveredNotifications(
                                    value)
                        }
                    )) {
                        Text("日替わり処理で昨日分の通知を消す")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button { showingNotificationList = true } label: {
                        Label("通知を確認", systemImage: "list.bullet")
                    }
                    HStack {
                        Button(role: .destructive) { showingClearConfirm = true } label: {
                            Label("通知をクリア", systemImage: "bell.slash")
                        }
                        .buttonStyle(.borderless)
                        .disabled(maintenanceWorking)
                        Spacer()
                        Button {
                            maintenanceWorking = true
                            maintenanceResult = nil
                            onRecreateNotifications { pendingCount in
                                maintenanceWorking = false
                                maintenanceResult = "通知を再作成しました（予約\(pendingCount)件）"
                            }
                        } label: {
                            Label("通知を再作成", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .disabled(maintenanceWorking)
                    }
                    if maintenanceWorking {
                        Text("処理中…").foregroundStyle(.secondary)
                    } else if let maintenanceResult {
                        Text(maintenanceResult).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("通知の整理")
                } footer: {
                    SettingsExplanationView("通知の整理：昨日までの古い通知を日替わりで消します。オンにすると、昨日までの未完了通知・リマインダー・時報・ポモドーロ終了通知を消します。今日分、署名期限、バックアップ通知は消えません。「通知をクリア」しても通知設定は消えず、「通知を再作成」で今の設定から作り直せます。手動クリアでは、ポモドーロの通知と時報のアラームは消えません。")
                }

                Section("通知許可") {
                    Text(notificationStore.authorizationText)
                        .foregroundStyle(.secondary)
                    Button("iPhoneの設定を開く") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
            }
            .navigationTitle("通知設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
            }
            .sheet(isPresented: $showingAdd) {
                ReminderEditView(item: nil, links: links) { item in
                    store.upsert(item)
                    onNotificationsChanged(item.isEnabled)
                }
            }
            .sheet(item: $editingItem) { item in
                ReminderEditView(item: item, links: links) { updated in
                    store.upsert(updated)
                    onNotificationsChanged(updated.isEnabled)
                }
            }
            .sheet(isPresented: $showingAddRule) {
                RemainingNotificationRuleEditView(rule: nil, categories: categories, taskTags: taskTags) { rule in
                    notificationStore.upsertRule(rule)
                    onNotificationsChanged(rule.isEnabled)
                }
            }
            .sheet(item: $editingRule) { rule in
                RemainingNotificationRuleEditView(rule: rule, categories: categories, taskTags: taskTags, onSave: { updated in
                    notificationStore.upsertRule(updated)
                    onNotificationsChanged(updated.isEnabled)
                }, onDelete: {
                    notificationStore.deleteRule(rule)
                    onNotificationsChanged(false)
                })
            }
            .sheet(isPresented: $showingAddTimeSignal) {
                TimeSignalEditView(
                    signal: TimeSignal(), isNew: true
                ) { signal in
                    notificationStore.saveTimeSignal(signal)
                    onNotificationsChanged(signal.isEnabled)
                }
            }
            .sheet(item: $editingTimeSignal) { signal in
                TimeSignalEditView(
                    signal: signal, isNew: false,
                    onSave: { updated in
                        notificationStore.saveTimeSignal(updated)
                        onNotificationsChanged(updated.isEnabled)
                    },
                    onDelete: {
                        notificationStore.deleteTimeSignal(
                            id: signal.id)
                        onNotificationsChanged(false)
                    })
            }
            .onAppear {
                Task { await notificationStore.refreshAuthorization() }
            }
            .sheet(isPresented: $showingNotificationList) {
                NotificationListView()
            }
            .alert("予約中の通知と表示済みの通知をすべて消しますか？", isPresented: $showingClearConfirm) {
                Button("通知をクリア", role: .destructive) {
                    maintenanceWorking = true
                    maintenanceResult = nil
                    onClearNotifications { pendingCount, deliveredCount in
                        maintenanceWorking = false
                        maintenanceResult = "通知をクリアしました（予約\(pendingCount)件・表示済み\(deliveredCount)件）"
                    }
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("通知設定は消えません。あとで「通知を再作成」で作り直せます。ポモドーロの通知と時報のアラームは消えません。")
            }
        }
    }

    private var expiryText: String {
        guard let expiry = store.signingExpiry else { return "期限不明。更新したら「今日更新した」を押してね" }
        return "期限 " + expiry.formatted(.dateTime.year(.twoDigits).month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
    private var backupStatusText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yy/MM/dd"
        var text: String
        if let lastExport = store.lastExportDate {
            text = "最後のバックアップ \(formatter.string(from: lastExport))"
        } else {
            text = "まだバックアップしていません"
        }
        if store.backupEnabled, let fireDate = store.backupFireDate() {
            let fireFormatter = DateFormatter()
            fireFormatter.dateFormat = "yy/MM/dd HH:mm"
            text += "・次回 \(fireFormatter.string(from: fireDate))"
        }
        return text
    }
    private var backupTime: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: store.backupHour, minute: store.backupMinute, second: 0, of: Date()) ?? Date() },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                store.backupHour = parts.hour ?? 20; store.backupMinute = parts.minute ?? 0
                onNotificationsChanged(false)
            }
        )
    }
    private var signingTime: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: store.signingHour, minute: store.signingMinute, second: 0, of: Date()) ?? Date() },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                store.signingHour = parts.hour ?? 20; store.signingMinute = parts.minute ?? 0
                onNotificationsChanged(false)
            }
        )
    }
}

struct ReminderEditView: View {
    @Environment(\.dismiss) private var dismiss
    let original: ReminderItem?
    let links: [LinkItem]
    let onSave: (ReminderItem) -> Void
    @State private var message: String
    @State private var time: Date
    @State private var schedule: RepeatSchedule
    @State private var condition: ReminderCondition
    @State private var isEnabled: Bool
    @State private var linkID: UUID?

    init(item: ReminderItem?, links: [LinkItem], onSave: @escaping (ReminderItem) -> Void) {
        original = item; self.links = links; self.onSave = onSave
        _message = State(initialValue: item?.message ?? "")
        _time = State(initialValue: Calendar.current.date(bySettingHour: item?.hour ?? 20, minute: item?.minute ?? 0, second: 0, of: Date()) ?? Date())
        if let item {
            _schedule = State(initialValue: item.schedule)
        } else {
            let logicalToday = DayBoundary.current.logicalDate(for: Date())
            _schedule = State(initialValue: RepeatSchedule(
                kind: .daily,
                weekdays: [Calendar.current.component(
                    .weekday, from: logicalToday)],
                monthDay: Calendar.current.component(
                    .day, from: logicalToday),
                yearMonth: Calendar.current.component(
                    .month, from: logicalToday),
                startDay: logicalToday))
        }
        _condition = State(initialValue: item?.condition ?? .none)
        _isEnabled = State(initialValue: item?.isEnabled ?? true)
        _linkID = State(initialValue: item?.linkID)
    }

    private var validationMessage: String? {
        if let scheduleMessage = schedule.validationMessage {
            return scheduleMessage
        }
        if isEnabled, schedule.kind == .once {
            let parts = Calendar.current.dateComponents(
                [.hour, .minute], from: time)
            let fire = DayBoundary.current.notificationStart(
                scheduledDay: schedule.startDay,
                hour: parts.hour ?? 20, minute: parts.minute ?? 0)
            if fire <= Date() {
                return "予定日と時刻は未来にしてください。"
            }
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("メッセージ", text: $message)
                    DatePicker("時刻", selection: $time, displayedComponents: .hourAndMinute)
                }
                Section {
                    RepeatScheduleEditorView(schedule: $schedule)
                }
                Section {
                    Picker("条件", selection: $condition) {
                        ForEach(ReminderCondition.allCases) { condition in
                            Text(condition.label).tag(condition)
                        }
                    }
                    .tint(.primary)
                    if condition != .none {
                        Text("条件を満たしているときだけ予約します。アプリを開いたとき、状態が変わったとき、日替わり処理で作り直します。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    Picker("開くサイト", selection: $linkID) {
                        Text("なし").tag(UUID?.none)
                        ForEach(links) { link in Text(link.title).tag(UUID?.some(link.id)) }
                    }
                    .tint(.primary)
                    Toggle("通知する", isOn: $isEnabled)
                }
                if let validationMessage {
                    Section {
                        Text(validationMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(original == nil ? "リマインダーを追加" : "リマインダーを編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
                        let normalizedSchedule = RepeatSchedule(
                            kind: schedule.kind,
                            weekdays: schedule.weekdays,
                            monthDay: schedule.monthDay,
                            intervalValue: schedule.intervalValue,
                            yearMonth: schedule.yearMonth,
                            styleID: schedule.styleID,
                            normalDayShift: schedule.normalDayShift,
                            startDay: schedule.startDay,
                            endDay: schedule.kind == .once
                                ? nil : schedule.endDay)
                        onSave(ReminderItem(
                            id: original?.id ?? UUID(),
                            message: message.trimmingCharacters(in: .whitespacesAndNewlines),
                            hour: parts.hour ?? 20,
                            minute: parts.minute ?? 0,
                            schedule: normalizedSchedule,
                            condition: condition,
                            isEnabled: isEnabled,
                            linkID: linkID))
                        dismiss()
                    }.disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || validationMessage != nil)
                }
            }
        }
    }
}

/// Diagnostic + reset sections of Settings -> Data, split out of
/// ContentView to keep type checking fast.
struct DataDiagnosticResetSectionsView: View {
    @Binding var diagnosticExpanded: Bool
    let pageDiagnosticText: String
    let pomodoroDiagnosticText: String
    let backgroundDiagnosticText: String
    @Binding var diagnosticEnabled: Bool
    @Binding var backgroundDiagnosticEnabled: Bool
    @Binding var backgroundDiagnosticIncludeInBackup: Bool
    let onClearDiagnostics: () -> Void
    /// Manual Live Activity rebuild; the completion runs
    /// after the rebuild so the diagnostic can be re-read.
    let onRebuildLiveActivities: (@escaping () -> Void) -> Void
    let onAddInitialSites: () -> Void
    let onAddInitialNotificationRules: () -> Void
    let onResetSettings: () -> Void
    @State private var diagnosticCopied = false
    @State private var diagnosticCopyToken = UUID()
    @State private var showingClearConfirm = false
    @State private var rebuildingLiveActivities = false

    /// Whole diagnostic for copying, in the same combined
    /// shape as before so a pasted log reads the same way.
    private var wholeDiagnosticText: String {
        pageDiagnosticText + "\n--- ポモドーロ ---\n"
            + pomodoroDiagnosticText
            + "\n--- 裏処理 ---\n"
            + backgroundDiagnosticText
            + "\n--- 版 ---\n"
            + WidgetExtensionRunDiagnostic.summaryText
    }

    private var hasDiagnostic: Bool {
        pageDiagnosticText != "まだありません。"
            || pomodoroDiagnosticText != "まだありません。"
            || backgroundDiagnosticText != "まだありません。"
    }

    var body: some View {
        Section {
            DisclosureGroup("診断", isExpanded: $diagnosticExpanded) {
                // The switches together at the top and
                // the copy/delete row right under them:
                // the diagnostic is mostly sent as it
                // is, so sending it never means scrolling
                // through the records. Each record kind
                // below stays hidden until tapped.
                Toggle(
                    AppSettings.label(.diagnosticEnabled),
                    isOn: $diagnosticEnabled)
                    .onChange(of: diagnosticEnabled) { _, _ in
                        DiagnosticRecordingStore
                            .mirrorCurrentValue()
                    }
                // The background switch only means
                // anything while the overall switch
                // is on, so it is hidden with it off,
                // like the backup switch below.
                if diagnosticEnabled {
                    Toggle(
                        AppSettings.label(
                            .backgroundDiagnosticEnabled),
                        isOn: $backgroundDiagnosticEnabled)
                }
                if diagnosticEnabled
                    && backgroundDiagnosticEnabled {
                    Toggle(
                        AppSettings.label(
                            .backgroundDiagnosticIncludeInBackup),
                        isOn: $backgroundDiagnosticIncludeInBackup)
                }
                HStack(spacing: 12) {
                    Button {
                        UIPasteboard.general.string = wholeDiagnosticText
                        diagnosticCopied = true
                        let token = UUID()
                        diagnosticCopyToken = token
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            if diagnosticCopyToken == token {
                                diagnosticCopied = false
                            }
                        }
                    } label: {
                        Label("全体をコピー", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    Spacer()
                    Button(role: .destructive) {
                        showingClearConfirm = true
                    } label: {
                        Label("診断を消す", systemImage: "trash")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!hasDiagnostic)
                }
                if diagnosticCopied {
                    Label("全体をコピーしました",
                          systemImage: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
                DiagnosticLinesView(
                    title: "サイト・保存ページ",
                    text: pageDiagnosticText)
                DiagnosticLinesView(
                    title: "ポモドーロ・Live Activity",
                    text: pomodoroDiagnosticText)
                DiagnosticLinesView(
                    title: "裏処理",
                    text: backgroundDiagnosticText)
                DiagnosticLinesView(
                    title: "版",
                    text: WidgetExtensionRunDiagnostic.summaryText,
                    newestFirst: false)
                Button {
                    rebuildingLiveActivities = true
                    onRebuildLiveActivities {
                        rebuildingLiveActivities = false
                    }
                } label: {
                    Label("Live Activityを作り直す",
                          systemImage: "arrow.clockwise")
                }
                .disabled(rebuildingLiveActivities)
                Text("ロック画面表示が一度消えて戻ることがあります。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .alert("診断を消しますか？", isPresented: $showingClearConfirm) {
            Button("やめる", role: .cancel) {}
            Button("消す", role: .destructive) { onClearDiagnostics() }
        } message: {
            Text("サイト・保存ページとポモドーロ・Live Activityと裏処理の診断を消します。タスクや保存ページは消えません。消した診断は戻せません。")
        }
        Section("初期化") {
            // Adding the missing initial sites back deletes
            // nothing, so it runs without a confirmation.
            Button { onAddInitialSites() } label: { Label("初期サイトを追加し直す", systemImage: "plus.circle") }
            Button { onAddInitialNotificationRules() } label: { Label("初期未完了通知を登録し直す", systemImage: "plus.circle") }
            Button(role: .destructive) { onResetSettings() } label: { Label("設定を初期に戻す", systemImage: "arrow.counterclockwise") }
        }
    }
}

/// One diagnostic kind, hidden until its title is
/// tapped: the diagnostic is mostly copied and sent
/// as it is, so opening Settings -> Data -> 診断
/// shows the switches and the copy row, not pages
/// of records. Tapping shows every line, newest
/// first (the version block keeps its own order).
private struct DiagnosticLinesView: View {
    let title: String
    let text: String
    var newestFirst = true
    @State private var expanded = false

    private var lines: [String] {
        if text.isEmpty || text == "まだありません。" { return [] }
        let split = text.split(separator: "\n").map(String.init)
        return newestFirst ? split.reversed() : split
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if newestFirst {
                        Text("\(lines.count)件")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Image(
                        systemName: expanded
                            ? "chevron.up" : "chevron.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                if lines.isEmpty {
                    Text("まだありません。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(
                        Array(lines.enumerated()),
                        id: \.offset
                    ) { _, line in
                        Text(line)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(
                                maxWidth: .infinity,
                                alignment: .leading)
                    }
                }
            }
        }
    }
}

/// Last page-load diagnostic, kept on-device only so a blank saved
/// page can be explained from Settings -> Data. Newest last.
enum PageDiagnostic {
    private static let lock = NSLock()
    private static let key = "pocketLink.lastPageDiagnostic"
    static var text: String {
        UserDefaults.standard.string(forKey: key) ?? "まだありません。"
    }
    /// Manual clear from Settings -> Data. Only the
    /// diagnostic log itself is removed.
    static func clear() {
        lock.lock()
        defer { lock.unlock() }
        UserDefaults.standard.removeObject(forKey: key)
    }
    static func record(_ line: String) {
        guard DiagnosticRecordingStore.isEnabled else { return }
        lock.lock()
        defer { lock.unlock() }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        var lines = (UserDefaults.standard.string(forKey: key) ?? "")
            .split(separator: "\n").map(String.init)
        lines.append("\(formatter.string(from: Date())) \(line)")
        if lines.count > 20 { lines.removeFirst(lines.count - 20) }
        UserDefaults.standard.set(lines.joined(separator: "\n"), forKey: key)
    }
}

@MainActor
final class BrowserSession: ObservableObject {
    @Published private(set) var openedIDs: [UUID] = [] { didSet { saveOpened() } }
    @Published var currentID: UUID? { didSet { saveOpened() } }
    @Published private(set) var checkingIDs: Set<UUID> = []
    /// Extra work (e.g. novel next-episode check) that keeps the
    /// checking spinner going until it finishes.
    private var checkRetainCounts: [UUID: Int] = [:]
    private var pages: [UUID: WebPage] = [:]
    private var checkingPages: [UUID: WebPage] = [:]
    /// Generation per item so a previous check's timeout cannot end a
    /// newer check for the same item.
    private var checkGenerations: [UUID: Int] = [:]
    private var checkGateLeases: [UUID: (host: String, token: String)] = [:]
    private let maxOpened = 5
    private let pathMonitor = NWPathMonitor()
    private let wifiPathMonitor = NWPathMonitor(requiredInterfaceType: .wifi)
    @Published private(set) var isWiFi = false
    /// Whether any network path is usable. Saved-page
    /// pending entries due on connectivity return are
    /// fetched when this turns true (or Wi-Fi appears).
    @Published private(set) var isOnline = false
    private var defaultPathUsesWiFi = false
    private var wifiPathSatisfied = false
    private var pathSatisfied = false

    init() {
        if let ids = StoredJSON.load(
            [UUID].self, key: "pocketLink.openedIDs",
            defaults: .standard) {
            openedIDs = ids
        }
        if let string = UserDefaults.standard.string(forKey: "pocketLink.currentID") {
            currentID = UUID(uuidString: string)
        }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            // With a VPN (e.g. an ad-blocker) the default path uses the
            // tunnel interface even on Wi-Fi, so also watch a path
            // constrained to the Wi-Fi interface itself. That path is
            // only satisfied when Wi-Fi is actually usable, so mobile
            // data + VPN is not mistaken for Wi-Fi.
            let usesWiFi = path.usesInterfaceType(.wifi)
            let satisfied = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                self.applyConnectivity(
                    pathSatisfied: satisfied,
                    defaultPathUsesWiFi: usesWiFi,
                    wifiPathSatisfied: self.wifiPathSatisfied)
            }
        }
        wifiPathMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                self.applyConnectivity(
                    pathSatisfied: self.pathSatisfied,
                    defaultPathUsesWiFi: self.defaultPathUsesWiFi,
                    wifiPathSatisfied: satisfied)
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "pocketLink.pathMonitor"))
        wifiPathMonitor.start(queue: DispatchQueue(label: "pocketLink.wifiPathMonitor"))
    }

    private func applyConnectivity(
        pathSatisfied: Bool, defaultPathUsesWiFi: Bool,
        wifiPathSatisfied: Bool
    ) {
        let wasOnline = isOnline
        let wasWiFi = isWiFi
        self.pathSatisfied = pathSatisfied
        let newOnline = pathSatisfied || wifiPathSatisfied
        if isOnline != newOnline { isOnline = newOnline }
        let changed = self.defaultPathUsesWiFi != defaultPathUsesWiFi
            || self.wifiPathSatisfied != wifiPathSatisfied
        self.defaultPathUsesWiFi = defaultPathUsesWiFi
        self.wifiPathSatisfied = wifiPathSatisfied
        let newWiFi = defaultPathUsesWiFi || wifiPathSatisfied
        if isWiFi != newWiFi { isWiFi = newWiFi }
        // Connectivity returning (or Wi-Fi appearing) is
        // the opportunity for queued saved pages.
        if (!wasOnline && isOnline) || (!wasWiFi && isWiFi) {
            NotificationCenter.default.post(
                name: Notification.Name(
                    "pocketLink.connectivityRestored"),
                object: nil,
                userInfo: ["isWiFi": isWiFi])
        }
        if changed {
            PageDiagnostic.record(
                "Wi-Fi判定変化 通常経路Wi-Fi=" + String(defaultPathUsesWiFi)
                    + " Wi-Fi専用経路=" + String(wifiPathSatisfied)
                    + " 判定=" + String(isWiFi)
            )
        }
    }

    /// Re-read both monitors' current paths before a decision that
    /// depends on Wi-Fi. The cached judgement can be stale when a
    /// path update was delayed or arrived out of order.
    @discardableResult
    func refreshWiFiJudgement() -> Bool {
        applyConnectivity(
            pathSatisfied: pathMonitor.currentPath.status == .satisfied,
            defaultPathUsesWiFi: pathMonitor.currentPath.usesInterfaceType(.wifi),
            wifiPathSatisfied: wifiPathMonitor.currentPath.status == .satisfied
        )
        return isWiFi
    }

    private func saveOpened() {
        StoredJSON.save(
            openedIDs, key: "pocketLink.openedIDs",
            defaults: .standard)
        UserDefaults.standard.set(currentID?.uuidString, forKey: "pocketLink.currentID")
    }

    func clearOpened() {
        // Closing every site leaves each page: collect
        // records and re-save late content first. Pages
        // stay alive in the task until that finishes.
        let leaving = Array(pages.values)
        openedIDs = []
        currentID = nil
        pages.removeAll()
        Task { @MainActor in
            for page in leaving {
                await page.leaveCurrentPage()
            }
        }
    }

    /// Leaves the currently shown page (back to the list):
    /// records are collected and late content re-saved.
    /// The page stays retained for reopening.
    func leaveCurrentPage() {
        guard let currentID, let page = pages[currentID]
        else { return }
        Task { @MainActor in
            await page.leaveCurrentPage()
        }
    }

    /// Pulls every open page's localStorage into the app's held
    /// copy, e.g. before the app goes to the background, so a
    /// write inside the capture debounce window still survives.
    func captureAllStorage() {
        for page in pages.values {
            page.captureStorageNow(onlyIfChanged: true)
        }
    }

    /// `timing` is the site's effective fetch condition
    /// (strictest among same-URL registrations), resolved
    /// by the caller that owns the site list.
    func open(_ item: LinkItem, timing: CheckTiming, onChecked: @escaping (UUID, Date, CheckFetchKind) -> Void) {
        refreshWiFiJudgement()
        // Opening another site leaves the current page.
        if let currentID, currentID != item.id,
           let leaving = pages[currentID] {
            Task { @MainActor in
                await leaving.leaveCurrentPage()
            }
        }
        if let existing = pages[item.id], existing.url == item.url {
            if existing.loadFailed || existing.needsAccessPrompt {
                pages[item.id] = nil
                PageDiagnostic.record("失敗した保持ページを破棄 host=" + (item.url?.host ?? "-") + " Wi-Fi判定=" + String(isWiFi) + " 実効タイミング=" + timing.label)
            } else {
                PageDiagnostic.record("保持ページ再利用 host=" + (item.url?.host ?? "-") + " Wi-Fi判定=" + String(isWiFi) + " 実効タイミング=" + timing.label)
            }
        }
        if !openedIDs.contains(item.id) {
            openedIDs.append(item.id)
        }
        currentID = item.id
        _ = page(for: item, timing: timing, onChecked: onChecked)
        while openedIDs.count > maxOpened {
            guard let oldest = openedIDs.first(where: { $0 != currentID }) else { break }
            close(oldest)
        }
        // Opening the site is the opportunity for its
        // キャッシュ利用 saved-page pending entries (and
        // 常時 / Wi-Fi時のみ ones while reachable).
        let isOnline = self.isOnline
        let isWiFi = self.isWiFi
        Task { @MainActor in
            await SavedPagePendingProcessor.process(
                opportunity: .siteOpened(
                    siteID: item.id, isOnline: isOnline,
                    isWiFi: isWiFi))
        }
    }

    func retainChecking(_ id: UUID) {
        checkRetainCounts[id, default: 0] += 1
        checkingIDs.insert(id)
    }

    func releaseChecking(_ id: UUID) {
        let remaining = (checkRetainCounts[id] ?? 0) - 1
        if remaining > 0 {
            checkRetainCounts[id] = remaining
        } else {
            checkRetainCounts[id] = nil
            checkingIDs.remove(id)
        }
    }

    private func finishChecking(_ id: UUID) {
        if let lease = checkGateLeases.removeValue(forKey: id) {
            NovelDomainGate.release(host: lease.host, token: lease.token)
        }
        if (checkRetainCounts[id] ?? 0) <= 0 {
            checkingIDs.remove(id)
        }
    }

    /// Stops a check / prefetch spinner for one site.
    func cancelCheck(_ id: UUID) {
        checkGenerations[id] = (checkGenerations[id] ?? 0) + 1
        checkingPages[id]?.webView.stopLoading()
        checkingPages[id] = nil
        pages[id]?.webView.stopLoading()
        checkRetainCounts[id] = nil
        if let lease = checkGateLeases.removeValue(forKey: id) {
            NovelDomainGate.release(host: lease.host, token: lease.token)
        }
        checkingIDs.remove(id)
    }

    func check(_ item: LinkItem, timing: CheckTiming, onChecked: @escaping (UUID, Date, CheckFetchKind) -> Void) {
        refreshWiFiJudgement()
        checkingIDs.insert(item.id)
        let generation = (checkGenerations[item.id] ?? 0) + 1
        checkGenerations[item.id] = generation
        // Saved pages are not checked again. One rule
        // for every site: a site that is not a novel
        // holds one page, which is its last page, and
        // a novel's saved pages before the last are
        // skipped while the last saved page is
        // confirmed by the next-episode check instead
        // of by reloading the registered page here.
        // The last-page rule wins over the site
        // setting ページが保存してある場合は再取得しない:
        // the last page is checked setting on or off.
        // Manual opening and manual re-fetch never
        // come through here.
        let targetURL = pages[item.id]?.webView.url ?? item.url
        let skipsSavedCheck = NovelStore.shared
            .skipsAutomaticSavedCheck(
                for: item, targetURL: targetURL)
        if skipsSavedCheck {
            onChecked(item.id, Date(), .cache)
            finishChecking(item.id)
            return
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(
                TimeoutSettingsStore.parameters(for: .screen)
                    .updateCheckSeconds))
            guard let self, self.checkGenerations[item.id] == generation else { return }
            self.finishChecking(item.id)
            self.checkingPages[item.id] = nil
        }
        if let page = pages[item.id] {
            // Reloading a page the user has open for an update check
            // is not a page they opened, so it must not overwrite
            // the saved copy (novel episode saving included).
            startGatedCheckLoad(item: item, generation: generation) {
                page.loadFromNetwork(saveArchive: false)
            }
            return
        }
        // Checking pages load only once, directly from the network:
        // the initial load is deferred so there is no first load to
        // cancel (its cancellation used to end the second load).
        let page = WebPage(item: item, timing: timing, isWiFi: isWiFi, initialURL: item.url, allowArchive: true, deferInitialLoad: true, onChecked: { [weak self] id, date, kind in
            onChecked(id, date, kind)
            guard self?.checkGenerations[id] == generation else { return }
            self?.finishChecking(id)
            self?.checkingPages[id] = nil
        }, onCheckEnded: { [weak self] id in
            guard self?.checkGenerations[id] == generation else { return }
            self?.finishChecking(id)
            self?.checkingPages[id] = nil
        })
        checkingPages[item.id] = page
        startGatedCheckLoad(item: item, generation: generation) {
            page.loadFromNetwork()
        }
    }

    /// Novel update checks take a domain slot before loading, so
    /// foreground checks share the limit with background checks
    /// and prefetch. Other sites load immediately as before.
    private func startGatedCheckLoad(item: LinkItem, generation: Int,
                                     load: @escaping () -> Void) {
        guard NovelStore.shared.isNovel(item), let host = item.url?.host else {
            load()
            return
        }
        let settings = NovelStore.shared.domainSettings(forHost: host)
        Task { @MainActor [weak self] in
            let token = await NovelDomainGate.acquire(
                host: host, settings: settings, priority: .update)
            guard let self, let token,
                  self.checkGenerations[item.id] == generation else {
                if let token {
                    NovelDomainGate.release(host: host, token: token)
                }
                return
            }
            self.checkGateLeases[item.id] = (host, token)
            load()
        }
    }

    func close(_ id: UUID) {
        // Closing a site leaves its page: collect records
        // and re-save late content before dropping it.
        if let leaving = pages[id] {
            Task { @MainActor in
                await leaving.leaveCurrentPage()
            }
        }
        openedIDs.removeAll { $0 == id }
        pages[id] = nil
        if currentID == id { currentID = openedIDs.last }
    }

    func move(by offset: Int) {
        guard let currentID, let index = openedIDs.firstIndex(of: currentID), !openedIDs.isEmpty else { return }
        refreshWiFiJudgement()
        let next = (index + offset + openedIDs.count) % openedIDs.count
        let nextID = openedIDs[next]
        // Switching sites leaves the current page and
        // opens the next one.
        if nextID != currentID, let leaving = pages[currentID] {
            Task { @MainActor in
                await leaving.leaveCurrentPage()
            }
        }
        if let existing = pages[nextID], existing.loadFailed || existing.needsAccessPrompt {
            pages[nextID] = nil
            PageDiagnostic.record("失敗した保持ページを破棄 host=" + (existing.url?.host ?? "-") + " Wi-Fi判定=" + String(isWiFi))
        }
        self.currentID = nextID
        if nextID != currentID {
            let isOnline = self.isOnline
            let isWiFi = self.isWiFi
            Task { @MainActor in
                await SavedPagePendingProcessor.process(
                    opportunity: .siteOpened(
                        siteID: nextID, isOnline: isOnline,
                        isWiFi: isWiFi))
            }
        }
    }

    func page(for item: LinkItem, timing: CheckTiming, globalPageZoom: Double = 1, onChecked: @escaping (UUID, Date, CheckFetchKind) -> Void) -> WebPage {
        if let page = pages[item.id], page.url == item.url, page.timing == timing {
            let zoom = item.pageZoom ?? globalPageZoom
            if page.webView.pageZoom != zoom {
                page.webView.pageZoom = zoom
            }
            return page
        }
        let page = WebPage(item: item, timing: timing, isWiFi: isWiFi, globalPageZoom: globalPageZoom, initialURL: NovelStore.shared.resumeURL(for: item) ?? item.url, allowArchive: true, novelGateHost: NovelStore.shared.isNovel(item) ? item.url?.host : nil, onChecked: { [weak self] id, date, kind in
            onChecked(id, date, kind)
            self?.finishChecking(id)
        }, onCheckEnded: { [weak self] id in
            self?.finishChecking(id)
        })
        pages[item.id] = page
        return page
    }
}

@MainActor
final class WebPage: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let url: URL?
    let timing: CheckTiming
    @Published var isLoading = true
    @Published var needsAccessPrompt = false
    @Published var loadFailed = false
    @Published var savedPageFallbackMessage: String?
    @Published var canGoBack = false
    @Published var canGoForward = false
    let webView: WKWebView
    private let itemID: UUID
    private let allowArchive: Bool
    private let onChecked: (UUID, Date, CheckFetchKind) -> Void
    private let onCheckEnded: (UUID) -> Void
    private var pendingNetworkCheck: Bool
    private var loadedFromArchive = false
    /// Stays on while a saved page is shown offline, including after
    /// it finishes loading, so later http/https navigations cannot
    /// replace it with a network failure. loadFromNetwork() clears it.
    private var offlineArchiveMode = false
    /// True while a saved page is shown offline. The novel bar uses
    /// this to avoid starting a navigation that cannot be served.
    var isOfflineArchiveMode: Bool { offlineArchiveMode }
    /// Extracted novel body text is being shown
    /// instead of the page itself. The text view is
    /// never saved as the page, and leaving it does
    /// not re-save anything.
    private(set) var showingNovelText = false
    /// The saved archive kept only so its main-resource HTML can be
    /// shown if the archive load itself fails without connectivity.
    private var archiveFallback: (data: Data, pageURL: URL)?
    private var archivePageURL: URL?
    private var archiveFallbackAttempted = false
    /// Allows the one local navigation that delivers the saved page
    /// (archive load, then possibly the HTML fallback) while offline
    /// archive mode blocks every other http/https navigation.
    private var allowNextLocalArchiveNavigation = false
    /// Returning from body text to a saved page in
    /// an online session loads the archive under
    /// offline-archive protection, then restores
    /// the online session once it is shown, so the
    /// next explicit move can still fetch under
    /// the site's fetch condition. A session that
    /// was already offline stays offline.
    private var restoreOnlineAfterArchiveDisplay = false
    /// Guards the asynchronous storage capture
    /// before a display load: a newer display
    /// choice supersedes a load still capturing.
    private var displayLoadGeneration = 0
    /// Set when a check reloads an already-open novel page: that
    /// reload is not a page the user opened, so it is not saved.
    private var suppressNextArchiveSave = false
    /// Set while an update check reloads the open page:
    /// the novel controller must not record the reading
    /// position from that reload, because updating must
    /// never move the reader's place. Consumed by the
    /// controller's scan of the reloaded page.
    private(set) var autoCheckReloadInFlight = false

    func consumeAutoCheckReload() -> Bool {
        defer { autoCheckReloadInFlight = false }
        return autoCheckReloadInFlight
    }

    /// Counts this page's network load for the indicator.
    /// Saved-page (local) display and waiting for a novel
    /// domain slot never start it: `isLoading` covers
    /// both, so the count follows the navigation itself.
    private var networkToken: NetworkActivityToken?

    private func beginNetworkActivity() {
        guard !loadedFromArchive, !offlineArchiveMode,
              networkToken == nil else { return }
        networkToken = NetworkActivityToken()
    }

    private func endNetworkActivity() {
        networkToken?.invalidate()
        networkToken = nil
    }
    private var mainFrameStatusCode: Int?
    /// Checking-only pages must report a failed check as failed;
    /// only a page shown to the user falls back to its saved copy.
    private let allowsSavedPageFallback: Bool
    private var lastNetworkURL: URL?
    private var savedPageFallbackAttempted = false
    private var savedPageFallbackMessageToken = UUID()
    private var savedPageMessageIsPersistent = false
    /// The resume page was not saved and the TOP is
    /// being shown instead; the not-saved message is
    /// shown again once the TOP actually appears.
    private var unsavedResumeMessagePending = false
    /// Novel host whose manual online loads take a domain slot
    /// with priority over prefetch. Nil for other sites and for
    /// checking-only pages (gated by BrowserSession instead).
    private let novelGateHost: String?
    private var manualGateToken: String?
    private var manualGateBypass = false
    private var manualPauseActive = false
    private let itemTitle: String
    /// How the page on screen was reached. Only a page
    /// the user opened themselves is saved as-is (login
    /// screen included) and re-saved when leaving it; an
    /// automatic check must not overwrite the previous
    /// body with a login screen.
    private enum PageOrigin { case manual, autoCheck, archive }
    private var pageOrigin: PageOrigin = .manual
    private var lastFinishedURL: URL?
    private var lastNavigationType: WKNavigationType = .other
    private var leaveTask: Task<Void, Never>?

    init(item: LinkItem, timing: CheckTiming, isWiFi: Bool, globalPageZoom: Double = 1, initialURL: URL? = nil, allowArchive: Bool = true, deferInitialLoad: Bool = false, novelGateHost: String? = nil, onChecked: @escaping (UUID, Date, CheckFetchKind) -> Void, onCheckEnded: @escaping (UUID) -> Void = { _ in }) {
        itemID = item.id
        itemTitle = item.title
        self.allowArchive = allowArchive
        self.novelGateHost = novelGateHost
        allowsSavedPageFallback = !deferInitialLoad
        self.onChecked = onChecked
        self.onCheckEnded = onCheckEnded
        pendingNetworkCheck = !deferInitialLoad && (timing == .always || (timing == .wifiOnly && isWiFi))
        url = item.url
        self.timing = timing
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        // Saved-page localStorage bridge: captures writes from both
        // the live page and the saved page into the app's copy.
        configuration.userContentController.add(
            SavedPageStorageMessageHandler(),
            name: SavedPageStorageBridge.messageHandlerName
        )
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.pageZoom = item.pageZoom ?? globalPageZoom
        if deferInitialLoad {
            // Checking page: loadFromNetwork() performs the single load.
            isLoading = false
        } else if let loadURL = initialURL ?? url {
            // Opening follows the same saved-page rule
            // as the update check: while the site
            // setting ページが保存してある場合は再取得しない
            // is on, a saved page (or its extracted
            // text) is shown from the app's own
            // storage and nothing is fetched, whatever
            // the fetch condition — manual included.
            // The fetch condition still decides what
            // happens around that display: a condition
            // that may fetch (常時, Wi-Fi時のみ on
            // Wi-Fi) gets its online session back once
            // the saved page is shown, so a later
            // explicit move to an unsaved page fetches
            // as before; a condition that may not
            // (キャッシュ利用, Wi-Fi時のみ on mobile,
            // 手動) stays in offline saved-page
            // display. With the setting off, opening
            // is as before: saved display only under
            // a condition that may not fetch, and the
            // latest check otherwise. WebKit's
            // automatic cache alone was not reliable,
            // so the saved display always uses the
            // app's archive.
            let offline = timing == .cache || (timing == .wifiOnly && !isWiFi)
            let mayFetchOnOpen = timing == .always
                || (timing == .wifiOnly && isWiFi)
            let showsSavedOnOpen = allowArchive
                && (offline || item.skipsRefetchIfSaved)
            var savedPage = showsSavedOnOpen
                ? groupSavedPage(expectedURL: loadURL) : nil
            // Opening display is body text and a
            // record is held: show the text from
            // the start instead of showing the
            // saved page first and switching after
            // judgement. Without a record the page
            // shows as before, setting untouched.
            let openingIsText = NovelStore.shared
                .openingDisplay(for: item).isText
            var savedNovelText = showsSavedOnOpen
                ? groupSavedNovelText(expectedURL: loadURL)
                : nil
            if openingIsText, savedNovelText != nil {
                savedPage = nil
            }
            var effectiveLoadURL = loadURL
            var unsavedResumeURL: URL?
            // The resume page is not saved and opening
            // may not fetch it: under a condition that
            // may not fetch, or manual with the
            // saved-page setting on. (常時 / Wi-Fi
            // opening fetches the unsaved resume page
            // itself, setting on or off: the rule only
            // spares pages already saved.)
            if !mayFetchOnOpen, showsSavedOnOpen,
               savedPage == nil,
               savedNovelText == nil,
               let registeredURL = url,
               PageArchiveStore.normalizedPageKey(loadURL)
                   != PageArchiveStore.normalizedPageKey(
                       registeredURL) {
                // The resume page is not saved (for example
                // saved pages were deleted, or this episode
                // was never saved). Opening must not end on
                // a blank failure: queue the resume page
                // for saving, say it is not saved, and show
                // the registered TOP instead — its saved
                // copy when there is one. The resume
                // position itself is left untouched, so
                // once the page is fetched the reader
                // returns to it.
                unsavedResumeURL = loadURL
                savedPage = groupSavedPage(
                    expectedURL: registeredURL)
                savedNovelText = groupSavedNovelText(
                    expectedURL: registeredURL)
                if openingIsText,
                   savedNovelText != nil {
                    savedPage = nil
                }
                effectiveLoadURL = registeredURL
            }
            let archiveState: String
            if savedPage != nil || savedNovelText != nil {
                archiveState = "読み込み開始"
            }
            else if showsSavedOnOpen { archiveState = "なし" }
            else if offline { archiveState = "対象外" }
            else { archiveState = "通常読み込み" }
            PageDiagnostic.record("新規ページ host=" + (loadURL.host ?? "-") + " Wi-Fi判定=" + String(isWiFi) + " 実効タイミング=" + timing.label + " 保存ページ=" + archiveState)
            if let unsavedResumeURL {
                registerSavedPagePending(url: unsavedResumeURL)
                unsavedResumeMessagePending = true
            }
            if let saved = savedPage {
                pageOrigin = .archive
                loadedFromArchive = true
                offlineArchiveMode = true
                // Shown without fetching under a
                // condition that may fetch: the
                // online session returns once the
                // saved page is shown (see
                // didFinish), as with a display
                // switch back from body text.
                restoreOnlineAfterArchiveDisplay =
                    mayFetchOnOpen
                archiveFallback = saved
                archivePageURL = saved.pageURL
                allowNextLocalArchiveNavigation = true
                pendingNetworkCheck = false
                installStorageBridge(for: saved.pageURL)
                webView.load(saved.data, mimeType: "application/x-webarchive", characterEncodingName: "utf-8", baseURL: saved.pageURL)
            } else if let novelText = savedNovelText {
                // Text-only saved page: the extracted
                // body is the page.
                pageOrigin = .archive
                loadedFromArchive = true
                offlineArchiveMode = true
                restoreOnlineAfterArchiveDisplay =
                    mayFetchOnOpen
                archivePageURL = novelText.pageURL
                allowNextLocalArchiveNavigation = true
                pendingNetworkCheck = false
                showingNovelText = true
                installStorageBridge(for: novelText.pageURL)
                webView.loadHTMLString(
                    novelText.record.displayHTML(
                        showImages: NovelStore.shared
                            .openingTextShowsImages(
                                for: item)),
                    baseURL: novelText.pageURL)
            } else {
                installStorageBridge(for: effectiveLoadURL)
                lastNetworkURL = effectiveLoadURL
                var request = URLRequest(url: effectiveLoadURL)
                switch timing {
                case .always:
                    request.cachePolicy = .useProtocolCachePolicy
                case .wifiOnly:
                    request.cachePolicy = isWiFi ? .useProtocolCachePolicy : .returnCacheDataDontLoad
                case .cache, .manual:
                    request.cachePolicy = .returnCacheDataDontLoad
                }
                loadManualGated(request)
            }
        } else {
            isLoading = false
        }
    }

    /// Manual online load of a novel page: take a domain slot
    /// first (priority over prefetch, which also pauses), then
    /// load. Saved pages never come through here.
    private func loadManualGated(_ request: URLRequest) {
        guard let host = novelGateHost,
              request.url?.host?.lowercased() == host.lowercased() else {
            webView.load(request)
            return
        }
        isLoading = true
        if !manualPauseActive {
            manualPauseActive = true
            NovelPrefetchCoordinator.shared.beginManualOpen()
        }
        let settings = NovelStore.shared.domainSettings(forHost: host)
        Task { @MainActor [weak self] in
            let token = await NovelDomainGate.acquire(
                host: host, settings: settings, priority: .manual)
            guard let self else { return }
            guard let token else {
                self.endManualGate()
                self.isLoading = false
                self.loadFailed = true
                return
            }
            self.manualGateToken = token
            self.manualGateBypass = true
            self.webView.load(request)
        }
    }

    private func endManualGate() {
        manualGateBypass = false
        if let host = novelGateHost, let token = manualGateToken {
            NovelDomainGate.release(host: host, token: token)
        }
        manualGateToken = nil
        if manualPauseActive {
            manualPauseActive = false
            NovelPrefetchCoordinator.shared.endManualOpen()
        }
    }

    /// Installs the localStorage bridge seeded for this page's
    /// origin. Must run before the load it should seed; the script
    /// itself checks the origin, so a redirect elsewhere is safe.
    private func installStorageBridge(for pageURL: URL) {
        guard allowArchive, let origin = SavedPageStorageStore.origin(of: pageURL) else { return }
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(SavedPageStorageBridge.userScript(forOrigin: origin))
    }

    /// Pulls the current page's localStorage into the app's copy
    /// before switching loads, so writes inside the capture
    /// debounce window are not lost. Runs the completion either
    /// way; a page without the bridge simply has nothing to pull.
    func captureStorageNow(onlyIfChanged: Bool = false) {
        captureCurrentStorage(onlyIfChanged: onlyIfChanged) {}
    }

    private func captureCurrentStorage(
        onlyIfChanged: Bool = false,
        completion: @escaping () -> Void
    ) {
        guard allowArchive else { completion(); return }
        webView.evaluateJavaScript(
            "window.__savedPageStorageSnapshot ? window.__savedPageStorageSnapshot(\(onlyIfChanged)) : null"
        ) { [weak self] result, _ in
            if let result {
                // Part of the records could not be held
                // (too large); say so instead of letting
                // them vanish unnoticed. Background
                // safety-net captures stay quiet: leaving
                // the page captures again and tells.
                let captureResult =
                    SavedPageStorageBridge.handleCapture(result)
                if !onlyIfChanged,
                   let captureResult,
                   !captureResult.rejectedKinds.isEmpty {
                    self?.showTransientMessage(
                        "記録が大きすぎて預かれませんでした")
                }
            }
            completion()
        }
    }

    private func captureStorage() async {
        await withCheckedContinuation { continuation in
            captureCurrentStorage {
                continuation.resume()
            }
        }
    }

    func showTransientMessage(
        _ text: String, persistent: Bool = false
    ) {
        savedPageFallbackMessage = text
        savedPageMessageIsPersistent = persistent
        let token = UUID()
        savedPageFallbackMessageToken = token
        // A persistent message (the page the user tried
        // to open is not saved) stays until another page
        // actually shows, instead of fading while the
        // previous page is still on screen looking like
        // the page they asked for.
        guard !persistent else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self,
                  self.savedPageFallbackMessageToken == token
            else { return }
            self.savedPageFallbackMessage = nil
        }
    }

    private func clearSavedPageMessage() {
        savedPageFallbackMessageToken = UUID()
        savedPageMessageIsPersistent = false
        savedPageFallbackMessage = nil
    }

    private func savedPageOwnerID(for pageURL: URL) -> UUID? {
        // Saved pages are shared between same-URL
        // registrations, so the store answers for the
        // whole group when the registered URL is given.
        PageArchiveStore.hasSavedPage(
            itemID: itemID, registeredURL: url, pageURL: pageURL)
            ? itemID : nil
    }

    private func groupSavedPage(
        expectedURL: URL
    ) -> (data: Data, pageURL: URL)? {
        PageArchiveStore.load(
            itemID: itemID, registeredURL: url,
            expectedURL: expectedURL)
    }

    private func groupSavedNovelText(
        expectedURL: URL
    ) -> (record: NovelExtractedPage, pageURL: URL)? {
        PageArchiveStore.loadNovelText(
            itemID: itemID, registeredURL: url,
            pageURL: expectedURL).map {
                ($0, expectedURL)
            }
    }

    /// Shows extracted body text in place of the
    /// page. Never saved back: the page data (or its
    /// absence) stays exactly as held.
    func showNovelText(
        _ record: NovelExtractedPage, pageURL: URL,
        showImages: Bool
    ) {
        displayLoadGeneration += 1
        restoreOnlineAfterArchiveDisplay = false
        showingNovelText = true
        loadedFromArchive = true
        archivePageURL = pageURL
        // The body-text HTML is a local display
        // load under the page's own URL, online
        // too: allow that one navigation, or it
        // is judged a manual novel-page load and
        // the page itself is fetched back over
        // the text.
        allowNextLocalArchiveNavigation = true
        isLoading = true
        loadFailed = false
        webView.loadHTMLString(
            record.displayHTML(showImages: showImages),
            baseURL: pageURL)
    }

    /// Back from body text to the page itself.
    /// Switching the display is not a reload: a
    /// held saved page is shown from storage and
    /// nothing is fetched, online or offline.
    /// Without page data (discarded after
    /// extraction, or never saved) there is
    /// nothing to switch back to, so this returns
    /// false and the caller says why; fetching
    /// the page again is the explicit reload,
    /// under its fetch condition and Wi-Fi
    /// confirmation.
    @discardableResult
    func showPageDisplay(pageURL: URL) -> Bool {
        guard let saved = groupSavedPage(
            expectedURL: pageURL) else { return false }
        return showSavedArchive(
            saved,
            restoreOnlineAfterDisplay:
                !offlineArchiveMode)
    }

    /// Queues an unsaved page the user tried to open
    /// offline and tells them it is not saved. External
    /// links are queued too; the entry keeps the fetch
    /// condition in effect now.
    func registerSavedPagePending(
        url targetURL: URL, force: Bool = false
    ) {
        guard allowArchive,
              targetURL.scheme == "http" || targetURL.scheme == "https",
              force || savedPageOwnerID(for: targetURL) == nil
        else { return }
        SavedPagePendingStore.add(
            siteID: itemID, siteTitle: itemTitle,
            url: targetURL, timing: timing)
        showTransientMessage(
            "このページは保存されていません", persistent: true)
        PageDiagnostic.record(
            "保存待ちへ登録 host=" + (targetURL.host ?? "-")
                + " タイミング=" + timing.label)
    }

    /// Leaving the page the user opened: collect its
    /// records first, then save it again so content that
    /// appeared late is kept. A failure is retried once;
    /// after that the previous save stays and nothing is
    /// shown. Backgrounding never calls this.
    func leaveCurrentPage() async {
        if let leaveTask {
            await leaveTask.value
            return
        }
        let task = Task { @MainActor in
            await performLeave()
        }
        leaveTask = task
        await task.value
        leaveTask = nil
    }

    private func performLeave() async {
        await captureStorage()
        guard allowArchive, pageOrigin == .manual,
              !showingNovelText,
              !offlineArchiveMode, !loadedFromArchive,
              let pageURL = webView.url,
              pageURL.scheme == "http" || pageURL.scheme == "https",
              let finished = lastFinishedURL,
              PageArchiveStore.normalizedPageKey(finished)
                == PageArchiveStore.normalizedPageKey(pageURL)
        else { return }
        // The same body-extraction wait as every
        // other save entrance, once before saving.
        await NovelBodyExtractionService.waitBeforeSave(
            itemID: itemID, pageURL: pageURL)
        for _ in 0..<2 {
            guard webView.url == pageURL else { return }
            guard let data = await createArchiveData(),
                  !data.isEmpty, webView.url == pageURL
            else { continue }
            let extraction = await NovelBodyExtractionService
                .prepare(
                    itemID: itemID, registeredURL: url,
                    pageURL: pageURL, archiveData: data)
            if PageArchiveStore.save(
                itemID: itemID, registeredURL: url,
                pageURL: pageURL, data: data,
                novelExtraction: extraction.record,
                novelLinkRecord: extraction.linkRecord,
                discardPageData: extraction.discardPageData,
                origin: .leave) {
                SavedPagePendingStore.remove(
                    siteID: itemID, url: pageURL)
                return
            }
        }
    }

    private func createArchiveData() async -> Data? {
        await withCheckedContinuation { continuation in
            webView.createWebArchiveData { result in
                continuation.resume(
                    returning: try? result.get())
            }
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        loadFailed = false
        beginNetworkActivity()
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let targetURL = navigationAction.request.url
        let isMainFrame = navigationAction.targetFrame?.isMainFrame == true
        let isHTTP = targetURL?.scheme == "http"
            || targetURL?.scheme == "https"
        // A local display load (saved page, or the
        // extracted body text shown in its place)
        // arrives as a main-frame navigation to the
        // page's own URL; let that one through,
        // online or offline. Only that page itself,
        // never another page of the same host: a
        // script or redirect inside the shown page
        // must not slip an unsaved page in as if it
        // were the held one. The allowance is
        // consumed by this one navigation.
        if allowNextLocalArchiveNavigation,
           let targetURL, isHTTP,
           navigationAction.navigationType == .other,
           isMainFrame,
           let archivePageURL,
           NovelLinkDetector.samePath(
               targetURL, archivePageURL) {
            allowNextLocalArchiveNavigation = false
            decisionHandler(.allow)
            return
        }
        if offlineArchiveMode, let targetURL, isHTTP {
            // Links, redirects, script navigations
            // and subframes must not fetch from the
            // network while offline.
            // Moving to another saved page of the same
            // site (next / previous episode, TOP, episode
            // jump) is served from storage instead of the
            // network, so saved episodes can be read
            // offline in order. A page saved under another
            // registration of the same URL counts too.
            if isMainFrame,
               let ownerID = savedPageOwnerID(for: targetURL) {
                decisionHandler(.cancel)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if !self.loadSavedPage(
                        url: targetURL, ownerID: ownerID) {
                        // Catalogued as saved but the body
                        // could not be read: treat it as
                        // not saved, queue it again, and
                        // say so instead of silently
                        // staying on the previous page.
                        self.registerSavedPagePending(
                            url: targetURL, force: true)
                    }
                }
                return
            }
            // An unsaved page is never shown in place of
            // a saved one, and another saved page is
            // never shown in its place either: the page
            // on screen stays, the target is queued for
            // saving at the next fetch opportunity
            // (external links included), and "このページは
            // 保存されていません" stays up until another
            // page actually shows. This covers links,
            // back/forward, forms and script moves alike;
            // subframe resources are simply not fetched.
            if isMainFrame {
                registerSavedPagePending(url: targetURL)
            }
            decisionHandler(.cancel)
            return
        }
        guard isMainFrame, let targetURL, isHTTP else {
            decisionHandler(.allow)
            return
        }
        // A tapped link to a held saved page is
        // shown from storage, online too: the link
        // and the saved page are already connected,
        // so following it is not a re-fetch. An
        // unsaved target keeps the existing flow
        // below (fetch condition, domain slot,
        // saved-pending on failure). Same-page
        // anchor links stay in the page.
        if allowArchive,
           navigationAction.navigationType
            == .linkActivated,
           let currentURL = webView.url,
           PageArchiveStore.normalizedPageKey(currentURL)
               != PageArchiveStore.normalizedPageKey(
                   targetURL),
           let ownerID = savedPageOwnerID(
               for: targetURL) {
            decisionHandler(.cancel)
            let leaveFirst = pageOrigin == .manual
            Task { @MainActor [weak self] in
                guard let self else { return }
                if leaveFirst {
                    await self.leaveCurrentPage()
                }
                guard self.webView.url == currentURL
                else { return }
                self.lastNavigationType = .linkActivated
                if !self.loadSavedPage(
                    url: targetURL, ownerID: ownerID,
                    restoreOnlineAfterDisplay:
                        !self.offlineArchiveMode) {
                    self.registerSavedPagePending(
                        url: targetURL, force: true)
                }
            }
            return
        }
        lastNavigationType = navigationAction.navigationType
        let request = navigationAction.request
        let proceed = { [weak self] in
            guard let self else {
                decisionHandler(.cancel)
                return
            }
            self.showingNovelText = false
            self.lastNetworkURL = targetURL
            self.savedPageFallbackAttempted = false
            // Re-seed for the destination origin so
            // in-site moves and cross-origin links keep
            // the storage bridge.
            self.installStorageBridge(for: targetURL)
            if navigationAction.navigationType == .linkActivated
                || navigationAction.navigationType == .backForward
                || navigationAction.navigationType == .formSubmitted
                || navigationAction.navigationType == .formResubmitted {
                self.pageOrigin = .manual
            }
            if !self.manualGateBypass,
               let host = self.novelGateHost,
               targetURL.host?.lowercased() == host.lowercased(),
               navigationAction.navigationType != .backForward {
                decisionHandler(.cancel)
                self.loadManualGated(request)
                return
            }
            decisionHandler(.allow)
        }
        // Moving to another page leaves the current one:
        // collect its records and save it again first so
        // late content is kept, then continue.
        let userMove: Bool = {
            switch navigationAction.navigationType {
            case .linkActivated, .backForward,
                 .formSubmitted, .formResubmitted:
                return true
            default:
                return false
            }
        }()
        if userMove, pageOrigin == .manual,
           let currentURL = webView.url,
           currentURL.scheme == "http"
               || currentURL.scheme == "https",
           PageArchiveStore.normalizedPageKey(currentURL)
               != PageArchiveStore.normalizedPageKey(targetURL) {
            Task { @MainActor [weak self] in
                await self?.leaveCurrentPage()
                proceed()
            }
        } else {
            proceed()
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.isForMainFrame,
           let http = navigationResponse.response as? HTTPURLResponse {
            mainFrameStatusCode = http.statusCode
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        endManualGate()
        endNetworkActivity()
        isLoading = false
        loadFailed = false
        if unsavedResumeMessagePending {
            unsavedResumeMessagePending = false
            showTransientMessage(
                "このページは保存されていません",
                persistent: true)
        } else if savedPageMessageIsPersistent {
            // Another page actually showed, so the
            // not-saved notice has done its job.
            clearSavedPageMessage()
        }
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        needsAccessPrompt = false
        let wasArchive = loadedFromArchive
        loadedFromArchive = false
        if wasArchive {
            PageDiagnostic.record("保存ページ表示=完了 host=" + (webView.url?.host ?? "-"))
            // Shown successfully; the archive bytes are no longer
            // needed. offlineArchiveMode stays on until an explicit
            // network load, so the page cannot be lost to a later
            // navigation failure. The exception is a display
            // switch back from body text in an online session:
            // the archive was shown without fetching, and the
            // session is online again from here, so the next
            // explicit move follows the fetch condition as
            // it did before the switch.
            archiveFallback = nil
            allowNextLocalArchiveNavigation = false
            if restoreOnlineAfterArchiveDisplay {
                restoreOnlineAfterArchiveDisplay = false
                offlineArchiveMode = false
            }
        }
        let shouldCheck = pendingNetworkCheck
        pendingNetworkCheck = false
        let targetURL = webView.url ?? url
        let statusCode = mainFrameStatusCode
        mainFrameStatusCode = nil
        lastFinishedURL = targetURL
        let origin = pageOrigin
        // Save before reporting the check as done: checking pages are
        // discarded right after onChecked, so the archive must be in
        // storage by then. Archive-loaded pages are not re-saved.
        // A page that opened but could not be saved, or an
        // automatic check that fetched a login screen, ends
        // as a failed check instead of a fresh one.
        let suppressSave = suppressNextArchiveSave
        suppressNextArchiveSave = false
        Task { @MainActor in
            var saved = true
            if !wasArchive && !suppressSave {
                saved = await saveArchiveIfNeeded(
                    pageURL: targetURL, statusCode: statusCode,
                    origin: origin)
            }
            if shouldCheck {
                if saved {
                    let kind: CheckFetchKind
                    if let targetURL {
                        kind = await CheckValidatorStore.check(itemID: itemID, url: targetURL)
                    } else {
                        kind = .fresh
                    }
                    onChecked(itemID, Date(), kind)
                } else {
                    onCheckEnded(itemID)
                }
            }
        }
    }

    /// Saves the shown page and reports whether it was
    /// kept. An automatic check that fetched a login
    /// screen keeps the previous body instead; a page the
    /// user opened themselves is saved as before, login
    /// screen included.
    private func saveArchiveIfNeeded(
        pageURL: URL?, statusCode: Int?, origin: PageOrigin
    ) async -> Bool {
        guard allowArchive else { return true }
        guard let pageURL,
              pageURL.scheme == "http" || pageURL.scheme == "https"
        else { return false }
        if let statusCode, statusCode >= 400 { return false }
        if origin == .autoCheck {
            let html = await currentHTML()
            let assessment = LoginPageDetector.assess(
                url: pageURL, html: html)
            LoginPageDetector.recordDiagnostic(
                url: pageURL, assessment: assessment,
                entrance: PageArchiveStore.SaveOrigin.autoUpdate.rawValue)
            if assessment.isLikelyLoginPage {
                return false
            }
        }
        let before = SavedPageSaveVerifier.snapshot(
            itemID: itemID, registeredURL: url,
            pageURL: pageURL)
        let saveOrigin: PageArchiveStore.SaveOrigin =
            origin == .autoCheck ? .autoUpdate : .manual
        let saverSucceeded = await PageSaver.save(
            webView: webView, itemID: itemID,
            registeredURL: url, pageURL: pageURL,
            statusCode: statusCode, origin: saveOrigin)
        guard saverSucceeded else { return false }
        let saved = SavedPageSaveVerifier.didSave(
            itemID: itemID, registeredURL: url,
            pageURL: pageURL, before: before)
        if saved {
            SavedPagePendingStore.remove(
                siteID: itemID, url: pageURL)
        }
        return saved
    }

    private func currentHTML() async -> String? {
        await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(
                "document.documentElement ? document.documentElement.outerHTML : null"
            ) { result, _ in
                continuation.resume(returning: result as? String)
            }
        }
    }

    /// The archive load itself can fail when the app has no network
    /// access at all (for example mobile data disallowed), even
    /// though the page is already saved on the device. In that case
    /// take the main-resource HTML out of the archive and show it
    /// directly. The base URL stays the original https URL, and
    /// the storage bridge seeds the site's localStorage records,
    /// which the archive container alone does not reliably share
    /// with the live site.
    private func showArchiveHTMLFallback() -> Bool {
        guard !archiveFallbackAttempted, let saved = archiveFallback else {
            PageDiagnostic.record("本文取り出し=不可")
            return false
        }
        guard let html = PageArchiveStore.mainResourceHTML(from: saved.data) else {
            PageDiagnostic.record("本文取り出し=失敗")
            return false
        }
        PageDiagnostic.record("本文取り出し=成功 " + String(html.count) + "文字")
        archiveFallbackAttempted = true
        pageOrigin = .archive
        loadedFromArchive = true
        offlineArchiveMode = true
        allowNextLocalArchiveNavigation = true
        isLoading = true
        loadFailed = false
        needsAccessPrompt = false
        installStorageBridge(for: saved.pageURL)
        webView.loadHTMLString(html, baseURL: saved.pageURL)
        return true
    }

    /// Shows the saved copy of a page when one is
    /// held, fetching nothing. Moving to a saved
    /// episode (previous / next, jump, contents,
    /// auto advance) is reading what is held, not
    /// a re-fetch: the online session is given
    /// back once the saved page is shown, so a
    /// later explicit move to an unsaved page
    /// still follows the fetch condition as
    /// before. False when nothing is held, and
    /// the caller decides whether to fetch.
    @discardableResult
    func showSavedPageIfHeld(
        url: URL, preferNovelText: Bool = false
    ) -> Bool {
        guard savedPageOwnerID(for: url) != nil
        else { return false }
        return loadSavedPage(
            url: url,
            restoreOnlineAfterDisplay:
                !offlineArchiveMode,
            preferNovelText: preferNovelText)
    }

    /// Fetches an unsaved page an explicit move
    /// approved: mobile-data confirmation passed
    /// or turned off in the novel settings, or
    /// cache-only / manual on Wi-Fi where no
    /// mobile data is used. Leaves offline
    /// saved-page display and takes a novel
    /// domain slot like every manual load.
    func loadUnsavedPage(url: URL) {
        endNetworkActivity()
        displayLoadGeneration += 1
        restoreOnlineAfterArchiveDisplay = false
        showingNovelText = false
        loadedFromArchive = false
        offlineArchiveMode = false
        archiveFallback = nil
        archivePageURL = nil
        allowNextLocalArchiveNavigation = false
        pageOrigin = .manual
        lastNavigationType = .linkActivated
        lastNetworkURL = url
        savedPageFallbackAttempted = false
        needsAccessPrompt = false
        loadFailed = false
        isLoading = true
        installStorageBridge(for: url)
        var request = URLRequest(url: url)
        request.cachePolicy = .useProtocolCachePolicy
        loadManualGated(request)
    }

    /// Shows the saved archive for a specific page of this site,
    /// staying in offline archive mode unless the
    /// caller asks for its online session back.
    @discardableResult
    func loadSavedPage(
        url: URL, ownerID: UUID? = nil,
        restoreOnlineAfterDisplay: Bool = false,
        preferNovelText: Bool = false
    ) -> Bool {
        endNetworkActivity()
        // Body-text display carries across episode
        // moves: when the caller is in text
        // display and a record is held, show the
        // text from the start instead of showing
        // the saved page first and switching
        // after judgement. No record: the page
        // shows below, setting untouched.
        if preferNovelText,
           let record = PageArchiveStore.loadNovelText(
               itemID: ownerID ?? itemID,
               registeredURL: self.url, pageURL: url) {
            return showSavedNovelText(
                record, url: url,
                restoreOnlineAfterDisplay:
                    restoreOnlineAfterDisplay)
        }
        guard let saved = PageArchiveStore.load(
            itemID: ownerID ?? itemID, registeredURL: self.url,
            expectedURL: url)
        else {
            // Text-only page: show the extracted body.
            guard let record = PageArchiveStore.loadNovelText(
                itemID: ownerID ?? itemID,
                registeredURL: self.url, pageURL: url)
            else { return false }
            return showSavedNovelText(
                record, url: url,
                restoreOnlineAfterDisplay:
                    restoreOnlineAfterDisplay)
        }
        return showSavedArchive(
            saved,
            restoreOnlineAfterDisplay:
                restoreOnlineAfterDisplay)
    }

    /// Shows a held body-text record as the saved
    /// page, fetching nothing. One path for a
    /// text-only page and for a move made while
    /// in body-text display.
    private func showSavedNovelText(
        _ record: NovelExtractedPage, url: URL,
        restoreOnlineAfterDisplay: Bool
    ) -> Bool {
        displayLoadGeneration += 1
        let generation = displayLoadGeneration
        restoreOnlineAfterArchiveDisplay =
            restoreOnlineAfterDisplay
        pageOrigin = .archive
        loadedFromArchive = true
        offlineArchiveMode = true
        archiveFallback = nil
        archivePageURL = url
        archiveFallbackAttempted = false
        allowNextLocalArchiveNavigation = true
        pendingNetworkCheck = false
        needsAccessPrompt = false
        loadFailed = false
        isLoading = true
        showingNovelText = true
        let showImages = NovelStore.shared
            .registration(for: itemID).map {
                NovelStore.shared
                    .openingTextShowsImages(for: $0)
            } ?? true
        captureCurrentStorage { [weak self] in
            guard let self,
                  self.displayLoadGeneration
                    == generation else { return }
            self.installStorageBridge(for: url)
            self.webView.loadHTMLString(
                record.displayHTML(
                    showImages: showImages),
                baseURL: url)
        }
        return true
    }

    /// Shows a held saved archive under
    /// offline-archive protection, so showing it
    /// fetches nothing. The one caller that
    /// returns an online session to the page
    /// display asks for the online session back
    /// once the archive is shown; every other
    /// saved-page display stays offline until an
    /// explicit network load.
    @discardableResult
    private func showSavedArchive(
        _ saved: (data: Data, pageURL: URL),
        restoreOnlineAfterDisplay: Bool = false
    ) -> Bool {
        endNetworkActivity()
        displayLoadGeneration += 1
        let generation = displayLoadGeneration
        restoreOnlineAfterArchiveDisplay =
            restoreOnlineAfterDisplay
        showingNovelText = false
        pageOrigin = .archive
        loadedFromArchive = true
        offlineArchiveMode = true
        archiveFallback = saved
        archivePageURL = saved.pageURL
        archiveFallbackAttempted = false
        allowNextLocalArchiveNavigation = true
        pendingNetworkCheck = false
        needsAccessPrompt = false
        loadFailed = false
        isLoading = true
        PageDiagnostic.record("保存ページ移動 host=" + (saved.pageURL.host ?? "-"))
        captureCurrentStorage { [weak self] in
            guard let self,
                  self.displayLoadGeneration
                    == generation else { return }
            self.installStorageBridge(for: saved.pageURL)
            self.webView.load(saved.data, mimeType: "application/x-webarchive", characterEncodingName: "utf-8", baseURL: saved.pageURL)
        }
        return true
    }

    /// A visible page whose network load failed for connectivity
    /// reasons is replaced by its saved copy instead of asking
    /// whether to access the server that just proved unreachable.
    /// A pending update check still ends as a failure.
    private func showSavedPageAfterNetworkFailure(errorCode: Int) -> Bool {
        guard allowsSavedPageFallback, allowArchive, !loadedFromArchive,
              !savedPageFallbackAttempted,
              let targetURL = lastNetworkURL ?? webView.url ?? url
        else {
            return false
        }
        // Shown because fetching failed: this
        // display stays offline, whatever display
        // switch came before it.
        restoreOnlineAfterArchiveDisplay = false
        guard let saved = groupSavedPage(
            expectedURL: targetURL) else {
            // Text-only saved page: the extracted
            // body is what can be shown.
            guard let novelText = groupSavedNovelText(
                expectedURL: targetURL) else {
                return false
            }
            savedPageFallbackAttempted = true
            suppressNextArchiveSave = false
            mainFrameStatusCode = nil
            pageOrigin = .archive
            loadedFromArchive = true
            offlineArchiveMode = true
            archiveFallback = nil
            archivePageURL = novelText.pageURL
            archiveFallbackAttempted = false
            allowNextLocalArchiveNavigation = true
            needsAccessPrompt = false
            loadFailed = false
            isLoading = true
            showingNovelText = true
            if pendingNetworkCheck {
                pendingNetworkCheck = false
                onCheckEnded(itemID)
            }
            showTransientMessage(
                "通信できなかったため保存ページを表示しています")
            let showImages = NovelStore.shared
                .registration(for: itemID).map {
                    NovelStore.shared
                        .openingTextShowsImages(for: $0)
                } ?? true
            installStorageBridge(for: novelText.pageURL)
            webView.loadHTMLString(
                novelText.record.displayHTML(
                    showImages: showImages),
                baseURL: novelText.pageURL)
            return true
        }
        showingNovelText = false
        savedPageFallbackAttempted = true
        suppressNextArchiveSave = false
        mainFrameStatusCode = nil
        pageOrigin = .archive
        loadedFromArchive = true
        offlineArchiveMode = true
        archiveFallback = saved
        archivePageURL = saved.pageURL
        archiveFallbackAttempted = false
        allowNextLocalArchiveNavigation = true
        needsAccessPrompt = false
        loadFailed = false
        isLoading = true
        if pendingNetworkCheck {
            pendingNetworkCheck = false
            onCheckEnded(itemID)
        }
        PageDiagnostic.record(
            "通信失敗から保存ページへ切替 host=" + (saved.pageURL.host ?? "-")
                + " error=" + String(errorCode)
        )
        showTransientMessage(
            "通信できなかったため保存ページを表示しています")
        installStorageBridge(for: saved.pageURL)
        webView.load(saved.data, mimeType: "application/x-webarchive", characterEncodingName: "utf-8", baseURL: saved.pageURL)
        return true
    }

    func loadFromNetwork(saveArchive: Bool = true) {
        guard let targetURL = webView.url ?? url else { return }
        // A checking-only page, and a check reload of an
        // open page, are automatic fetches; a reload the
        // user asked for on the shown page is theirs.
        pageOrigin = (allowsSavedPageFallback && saveArchive)
            ? .manual : .autoCheck
        suppressNextArchiveSave = !saveArchive
        autoCheckReloadInFlight = !saveArchive
        lastNetworkURL = targetURL
        savedPageFallbackAttempted = false
        savedPageFallbackMessage = nil
        needsAccessPrompt = false
        loadFailed = false
        loadedFromArchive = false
        offlineArchiveMode = false
        restoreOnlineAfterArchiveDisplay = false
        displayLoadGeneration += 1
        let generation = displayLoadGeneration
        showingNovelText = false
        archiveFallback = nil
        archivePageURL = nil
        archiveFallbackAttempted = false
        allowNextLocalArchiveNavigation = false
        mainFrameStatusCode = nil
        pendingNetworkCheck = true
        captureCurrentStorage { [weak self] in
            guard let self,
                  self.displayLoadGeneration
                    == generation else { return }
            self.installStorageBridge(for: targetURL)
            var request = URLRequest(url: targetURL)
            request.cachePolicy = .reloadRevalidatingCacheData
            self.loadManualGated(request)
        }
    }

    /// A page the user tried to open that could not be
    /// fetched and is not saved is queued for saving.
    /// Checking-only pages never queue: an automatic
    /// check failing is not the user pressing a link.
    /// Cache-only loads that miss the cache report
    /// -2000 / -1008 instead of a connectivity error.
    private func registerPendingAfterFailure(code: Int) {
        guard allowsSavedPageFallback, allowArchive,
              !loadedFromArchive,
              Self.isConnectivityError(code)
                  || code == -2000 || code == -1008,
              lastNavigationType != .formSubmitted,
              lastNavigationType != .formResubmitted,
              lastNavigationType != .reload,
              let targetURL = lastNetworkURL
        else { return }
        registerSavedPagePending(url: targetURL)
    }

    private static func isConnectivityError(_ code: Int) -> Bool {
        [
            NSURLErrorTimedOut, NSURLErrorCannotFindHost,
            NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost,
            NSURLErrorDNSLookupFailed, NSURLErrorNotConnectedToInternet,
            NSURLErrorInternationalRoamingOff, NSURLErrorCallIsActive,
            NSURLErrorDataNotAllowed
        ].contains(code)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        // A cancelled navigation was superseded by a newer load; it
        // must not end the current check.
        if (error as NSError).code == NSURLErrorCancelled {
            // Unless nothing replaced it (stopped by hand):
            // then the communication really is over.
            if !webView.isLoading { endNetworkActivity() }
            return
        }
        endManualGate()
        endNetworkActivity()
        let nsError = error as NSError
        PageDiagnostic.record("表示失敗 error=" + nsError.domain + " " + String(nsError.code) + " 保存ページ読み込み中=" + String(loadedFromArchive))
        if Self.isConnectivityError(nsError.code),
           showSavedPageAfterNetworkFailure(errorCode: nsError.code) {
            return
        }
        registerPendingAfterFailure(code: nsError.code)
        suppressNextArchiveSave = false
        isLoading = false
        loadFailed = true
        if loadedFromArchive {
            loadedFromArchive = false
            offlineArchiveMode = false
            restoreOnlineAfterArchiveDisplay = false
            archiveFallback = nil
            archivePageURL = nil
            allowNextLocalArchiveNavigation = false
            needsAccessPrompt = true
        }
        if pendingNetworkCheck {
            pendingNetworkCheck = false
            onCheckEnded(itemID)
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let code = (error as NSError).code
        if code == NSURLErrorCancelled {
            if !webView.isLoading { endNetworkActivity() }
            return
        }
        endManualGate()
        endNetworkActivity()
        PageDiagnostic.record("読み込み失敗 error=" + (error as NSError).domain + " " + String(code) + " 保存ページ読み込み中=" + String(loadedFromArchive))
        // A saved page that cannot load because there is no usable
        // network is shown from its main-resource HTML instead of
        // asking for access the user already declined by timing.
        if loadedFromArchive, Self.isConnectivityError(code),
           showArchiveHTMLFallback() {
            return
        }
        if Self.isConnectivityError(code),
           showSavedPageAfterNetworkFailure(errorCode: code) {
            return
        }
        registerPendingAfterFailure(code: code)
        suppressNextArchiveSave = false
        isLoading = false
        loadFailed = true
        if loadedFromArchive {
            loadedFromArchive = false
            offlineArchiveMode = false
            restoreOnlineAfterArchiveDisplay = false
            archiveFallback = nil
            archivePageURL = nil
            allowNextLocalArchiveNavigation = false
        }
        if pendingNetworkCheck {
            pendingNetworkCheck = false
            onCheckEnded(itemID)
        }
        if timing == .cache || timing == .wifiOnly {
            needsAccessPrompt = true
        }
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if offlineArchiveMode {
            // Saved-page display must not fetch from the
            // network. A saved target opens from storage
            // in this view; an unsaved target is queued
            // and reported, never replaced by another
            // saved page.
            if let url = navigationAction.request.url {
                if let ownerID = savedPageOwnerID(for: url) {
                    if !loadSavedPage(
                        url: url, ownerID: ownerID) {
                        registerSavedPagePending(
                            url: url, force: true)
                    }
                } else {
                    registerSavedPagePending(url: url)
                }
            }
            return nil
        }
        if navigationAction.targetFrame == nil,
           let url = navigationAction.request.url,
           url.scheme == "http" || url.scheme == "https" {
            // A new-window link is a link like any
            // other: a held saved target opens from
            // storage without fetching, and an
            // unsaved target goes through the same
            // manual load (novel domain slot
            // included) as a tapped link, instead
            // of loading directly.
            let currentURL = webView.url
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.leaveCurrentPage()
                guard self.webView.url == currentURL else { return }
                self.lastNavigationType = .linkActivated
                if let ownerID = self.savedPageOwnerID(
                    for: url),
                   self.loadSavedPage(
                    url: url, ownerID: ownerID,
                    restoreOnlineAfterDisplay:
                        !self.offlineArchiveMode) {
                    return
                }
                self.showingNovelText = false
                self.loadedFromArchive = false
                self.offlineArchiveMode = false
                self.restoreOnlineAfterArchiveDisplay =
                    false
                self.pageOrigin = .manual
                self.lastNetworkURL = url
                self.savedPageFallbackAttempted = false
                self.installStorageBridge(for: url)
                var request = URLRequest(url: url)
                request.cachePolicy =
                    .useProtocolCachePolicy
                self.loadManualGated(request)
            }
        }
        return nil
    }
}

struct SequenceTaskView: View {
    let card: TaskCardData
    let remaining: Int
    var onStart: () -> Void
    var onAction: (SequenceAction) -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("あと\(remaining)件")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Image(systemName: "checklist")
                        .font(.title2)
                        .foregroundStyle(.teal)
                    Text(card.effective.text)
                        .font(.title2.weight(.bold))
                }
                if card.definition.photoFileName != nil {
                    TaskPhotoView(fileName: card.definition.photoFileName,
                                  width: nil, height: 220, cornerRadius: 16)
                }
                if !card.effective.memo.isEmpty {
                    Text(card.effective.memo)
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Label(card.effective.tag, systemImage: "tag")
                    if card.effective.hasStartTime {
                        Label("開始時刻 \(card.effective.timeText)", systemImage: "clock")
                    }
                    if let estimate = card.effective.estimateMinutes {
                        Label("目安時間 \(estimate)分", systemImage: "timer")
                    }
                    if let startedAt = card.occurrence.startedAt {
                        Label("開始中 " + startedAt.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)),
                              systemImage: "play.circle.fill")
                            .foregroundStyle(.teal)
                    }
                }
                .font(.subheadline)
                Spacer()
                HStack(spacing: 10) {
                    if card.occurrence.startedAt == nil {
                        Button {
                            onStart()
                        } label: {
                            Label("開始", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Button {
                            onAction(.paused)
                        } label: {
                            Label("一時停止", systemImage: "pause.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    Button {
                        onAction(.done)
                    } label: {
                        Label("完了", systemImage: "checkmark.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                HStack(spacing: 10) {
                    Button {
                        onAction(.skipped)
                    } label: {
                        Label("今日はやらない", systemImage: "moon.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        onAction(.later)
                    } label: {
                        Label("あとで", systemImage: "clock.arrow.circlepath")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(remaining <= 1)
                }
                Button(role: .destructive) {
                    onAction(.end)
                } label: {
                    Label("終了", systemImage: "stop.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .padding(20)
            .navigationTitle("タスク")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct BrowserView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var novelStore = NovelStore.shared
    // Held as plain state, not @StateObject: this view
    // must not redraw (and rebuild the toolbar menu)
    // whenever the novel controller publishes. Only
    // NovelBarView observes the controller.
    @State private var novelController = NovelBrowserController()
    let item: LinkItem
    @ObservedObject var session: BrowserSession
    let items: [LinkItem]
    /// Effective fetch condition (strictest among
    /// same-URL registrations), resolved by the owner of
    /// the site list.
    let effectiveTiming: (LinkItem) -> CheckTiming
    let globalPageZoom: Double
    var sequenceRemaining: Int = 0
    var onSequenceAction: ((SequenceAction) -> Void)? = nil
    var onExitSequence: () -> Void = {}
    let onChecked: (UUID, Date, CheckFetchKind) -> Void
    let onZoomChanged: (UUID, Double?) -> Void
    var onUpdateItem: (LinkItem) -> Void = { _ in }
    var editCategories: [String] = []
    var editGroupInfo: (LinkItem) -> (String, [UUID]) = {
        _ in ("all", [])
    }
    var onCardChanged: () -> Void = {}
    @State private var editingItem: LinkItem?
    @State private var showingReloadAccessPrompt = false
    @State private var showingSiteTitle = false
    /// A linked page handed over from the title
    /// tap to the new-registration screen.
    @State private var registeringPage:
        RegisteringPage?

    private var currentItem: LinkItem {
        items.first(where: { $0.id == session.currentID }) ?? item
    }

    /// Wi-Fi-only setting on mobile data: the
    /// reload button confirms before fetching.
    /// Unsaved-episode moves judge mobile-data
    /// use in the novel controller from the
    /// context below, across every fetch
    /// condition that does not use mobile data
    /// as a matter of course.
    private func needsNetworkConfirmation() -> Bool {
        session.refreshWiFiJudgement()
        return effectiveTiming(currentItem) == .wifiOnly
            && !session.isWiFi
    }

    private func startNovelControllerIfNeeded() {
        // One effective-timing / Wi-Fi judgement
        // for the reload button and unsaved-episode
        // moves.
        let session = session
        let effectiveTiming = effectiveTiming
        novelController.unsavedMoveContext = {
            item in
            session.refreshWiFiJudgement()
            return NovelUnsavedMoveContext(
                timing: effectiveTiming(item),
                isOnline: session.isOnline,
                isWiFi: session.isWiFi)
        }
        if novelStore.isNovel(currentItem) {
            let page = session.page(for: currentItem, timing: effectiveTiming(currentItem), globalPageZoom: globalPageZoom, onChecked: onChecked)
            novelController.start(item: currentItem, page: page)
        } else {
            novelController.stop()
        }
    }

    var body: some View {
        let page = session.page(for: currentItem, timing: effectiveTiming(currentItem), globalPageZoom: globalPageZoom, onChecked: onChecked)
        let isNovel = novelStore.isNovel(currentItem)
        NavigationStack {
            VStack(spacing: 0) {
                if isNovel && novelStore.settings.barPosition == "top" {
                    NovelBarView(
                        controller: novelController)
                }
                ZStack(alignment: .top) {
                    if currentItem.url != nil {
                        RetainedWebView(page: page)
                            .equatable()
                            .id(currentItem.id)
                    } else {
                        ContentUnavailableView("URLを開けません", systemImage: "link.badge.plus")
                    }
                    LoadingIndicator(page: page)
                        .id(currentItem.id)
                    SavedPageFallbackBanner(page: page)
                        .id(currentItem.id)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if isNovel && novelStore.settings.barPosition != "top" {
                    NovelBarView(
                        controller: novelController)
                }
            }
            .onAppear {
                startNovelControllerIfNeeded()
            }
            .onChange(of: currentItem.id) { _, _ in
                // Never leave the previous site's title popup
                // over the newly shown site.
                showingSiteTitle = false
                startNovelControllerIfNeeded()
            }
            .onChange(of: currentItem) { _, newItem in
                // Base-page / contents registration edits
                // apply to the open novel right away.
                novelController.refreshItem(newItem)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    novelController.handleInterruption()
                }
            }
            .onDisappear {
                novelController.stop()
                // Back to the list (button or swipe): leave
                // the page. Backgrounding does not disappear
                // this view, so it is not included.
                session.leaveCurrentPage()
            }
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top) {
                if sequenceRemaining > 0, let onSequenceAction {
                    HStack(spacing: 10) {
                        Text("あと\(sequenceRemaining)件")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Button("済み") { onSequenceAction(.done) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        Button("やらない") { onSequenceAction(.skipped) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button("あとで") { onSequenceAction(.later) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(sequenceRemaining <= 1)
                        Button("終了") { onSequenceAction(.end) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                    .background(.bar)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        onExitSequence()
                        session.leaveCurrentPage()
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                    }
                    .accessibilityLabel("一覧へ戻る")
                }
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 10) {
                        Button {
                            session.move(by: -1)
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .disabled(session.openedIDs.count < 2 || sequenceRemaining > 0)
                        .accessibilityLabel("前のサイト")
                        .fixedSize()
                        .layoutPriority(1)
                        BrowserTitleButton(
                            item: currentItem,
                            isNovel: isNovel,
                            controller: novelController,
                            showingSiteTitle:
                                $showingSiteTitle,
                            onUpdateItem: onUpdateItem,
                            onRegisterPage: {
                                registeringPage = $0
                            })
                        Button {
                            session.move(by: 1)
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .disabled(session.openedIDs.count < 2 || sequenceRemaining > 0)
                        .accessibilityLabel("次のサイト")
                        .fixedSize()
                        .layoutPriority(1)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        if needsNetworkConfirmation() {
                            showingReloadAccessPrompt = true
                        } else {
                            page.loadFromNetwork()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("再読み込み")

                    BrowserSiteMenuView(
                        item: currentItem,
                        isNovel: isNovel,
                        controller: novelController,
                        page: page,
                        onUpdateItem: onUpdateItem,
                        globalPageZoom: globalPageZoom,
                        onZoomChanged: onZoomChanged,
                        onEdit: { editingItem = currentItem },
                        onClose: {
                            onExitSequence()
                            session.close(currentItem.id)
                            dismiss()
                        })
                    .equatable()
                }
            }
            .alert("アクセスしますか？", isPresented: Binding(
                get: { page.needsAccessPrompt },
                set: { if !$0 { page.needsAccessPrompt = false } }
            )) {
                Button("やめる", role: .cancel) { page.needsAccessPrompt = false }
                Button("アクセスする") { page.loadFromNetwork() }
            } message: {
                Text("キャッシュに表示できる内容がありません。サーバーへアクセスしますか？")
            }
            .alert("アクセスしますか？", isPresented: $showingReloadAccessPrompt) {
                Button("やめる", role: .cancel) {}
                Button("アクセスする") { page.loadFromNetwork() }
            } message: {
                Text("Wi-Fi時のみ確認する設定です。モバイル通信で最新確認しますか？")
            }
            .sheet(item: $editingItem) { item in
                let groupInfo = editGroupInfo(item)
                LinkEditView(
                    item: item, categories: editCategories,
                    onSave: { onUpdateItem($0) },
                    onCardChanged: onCardChanged,
                    otherRegistrationsDeleteScope:
                        groupInfo.0,
                    groupRegistrationIDs: groupInfo.1)
                    .id(item.id)
            }
            .sheet(item: $registeringPage) { page in
                LinkEditView(
                    item: nil,
                    categories: editCategories,
                    initialTitle: page.title,
                    initialURLString:
                        page.url.absoluteString,
                    onSave: { onUpdateItem($0) },
                    onCardChanged: onCardChanged)
                    .id(page.id)
            }
        }
    }
}

/// A linked page to register as a new site,
/// handed over from the title tap.
struct RegisteringPage: Identifiable {
    let url: URL
    let title: String
    var id: String { url.absoluteString }
}

/// The title in the toolbar. This small view
/// observes the novel controller so the tap can
/// tell another linked page from this novel's
/// own page; BrowserView itself does not
/// observe it. On another page the tap hands
/// the page to the new-registration screen;
/// otherwise it opens the title popup as
/// before.
private struct BrowserTitleButton: View {
    let item: LinkItem
    let isNovel: Bool
    @ObservedObject var controller:
        NovelBrowserController
    @Binding var showingSiteTitle: Bool
    let onUpdateItem: (LinkItem) -> Void
    let onRegisterPage: (RegisteringPage) -> Void

    var body: some View {
        Button {
            if isNovel,
               controller.isShowingAnotherPage,
               let url = controller.currentPageURL {
                onRegisterPage(RegisteringPage(
                    url: url,
                    title: controller
                        .currentPageTitle))
            } else {
                showingSiteTitle = true
            }
        } label: {
            Text(item.title)
                .font(.headline)
                .lineLimit(1)
                .surfaceTitleClipped()
                .foregroundStyle(.primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(item.title)。タップで全文を表示")
        .popover(isPresented: $showingSiteTitle) {
            BrowserSiteTitleView(
                item: item,
                isNovel: isNovel,
                controller: controller,
                isPresented: $showingSiteTitle,
                onUpdateItem: onUpdateItem)
        }
    }
}

/// Title popup. This small view is the one that
/// observes the novel controller (for the current
/// page URL / episode); BrowserView itself does not,
/// so controller updates do not rebuild the toolbar.
private struct BrowserSiteTitleView: View {
    let item: LinkItem
    let isNovel: Bool
    @ObservedObject var controller: NovelBrowserController
    @Binding var isPresented: Bool
    let onUpdateItem: (LinkItem) -> Void
    @State private var showingBasePageConfirm = false
    @State private var contentsRegistrationMessage: String?
    @State private var showingLinkJudgement = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Long titles scroll in their
            // own area so the buttons below
            // stay visible and tappable,
            // even at large text sizes.
            ScrollView {
                Text(item.title)
                    .font(.headline)
                    .frame(maxWidth: .infinity,
                           alignment: .leading)
                    .fixedSize(horizontal: false,
                               vertical: true)
            }
            .frame(maxHeight: 180)
            if isNovel, let pageURL = controller.currentPageURL {
                Button("このページを基準ページとする") {
                    showingBasePageConfirm = true
                }
                Button("このページを目次として登録") {
                    // Appended in the order
                    // registered: that order
                    // is 目次1・2・3ページ目.
                    // The same URL is not
                    // added twice.
                    var updated = item
                    var list = updated
                        .registeredContentsURLStrings
                    let key = PageArchiveStore
                        .normalizedURLKey(pageURL)
                    if list.contains(where: {
                        URL(string: $0).map(
                            PageArchiveStore
                                .normalizedURLKey)
                            == key
                    }) {
                        contentsRegistrationMessage =
                            "このページは既に目次として登録されています。"
                    } else {
                        list.append(
                            pageURL.absoluteString)
                        updated
                            .setContentsURLStrings(
                                list)
                        onUpdateItem(updated)
                        contentsRegistrationMessage =
                            "目次\(list.count)ページ目として登録しました。"
                    }
                }
                if let contentsRegistrationMessage {
                    Text(contentsRegistrationMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("前へ・次へ判定を確認") {
                    showingLinkJudgement = true
                }
            }
            Button("閉じる") {
                isPresented = false
            }
        }
        .padding(16)
        .frame(maxWidth: 320, alignment: .leading)
        .presentationCompactAdaptation(.popover)
        .alert("基準ページの変更", isPresented: $showingBasePageConfirm) {
            Button("キャンセル", role: .cancel) {}
            Button("変更する") {
                guard let pageURL = controller.currentPageURL else { return }
                var updated = item
                updated.urlString = pageURL.absoluteString
                if let episode = controller.currentEpisode {
                    updated.baseEpisode = episode
                }
                onUpdateItem(updated)
                isPresented = false
            }
        } message: {
            Text("今の基準ページURLを、今開いているページへ変更します。保存ページ、続き位置、話一覧、前後のつながりは消えません。")
        }
        .sheet(isPresented: $showingLinkJudgement) {
            NovelLinkJudgementView(
                item: item,
                controller: controller)
        }
    }
}

/// Site menu (文字サイズ・共有・このサイトを閉じる).
/// Deliberately observes nothing: the novel controller
/// publishes while reading, and an open menu must not
/// be rebuilt by those updates.
private struct BrowserSiteMenuView: View, Equatable {
    /// The menu rebuilds only when what it shows
    /// changes. Parent redraws from update /
    /// prefetch / connectivity publishes must not
    /// rebuild (flicker) an open menu; the
    /// controller and page are the same objects
    /// for the shown site, and the closures are
    /// rebuilt by the parent every redraw.
    static func == (
        lhs: BrowserSiteMenuView,
        rhs: BrowserSiteMenuView
    ) -> Bool {
        lhs.item == rhs.item
            && lhs.isNovel == rhs.isNovel
            && lhs.controller === rhs.controller
            && lhs.page === rhs.page
            && lhs.globalPageZoom
                == rhs.globalPageZoom
    }
    let item: LinkItem
    let isNovel: Bool
    /// Held without observing, like the rest of this
    /// menu: labels read the controller's current
    /// state when the menu opens, and its publishes
    /// never rebuild an open menu.
    let controller: NovelBrowserController
    let page: WebPage
    let onUpdateItem: (LinkItem) -> Void
    let globalPageZoom: Double
    let onZoomChanged: (UUID, Double?) -> Void
    let onEdit: () -> Void
    let onClose: () -> Void
    @State private var showingNovelTextSample = false
    @State private var showingHTMLDeleteConfirm = false

    private var zoomMenu: some View {
        Menu {
            Picker("サイトの文字サイズ", selection: Binding<Double>(
                get: { item.pageZoom ?? 0 },
                set: { zoom in
                    let value = zoom == 0 ? globalPageZoom : zoom
                    if page.webView.pageZoom != value {
                        page.webView.pageZoom = value
                    }
                    onZoomChanged(item.id, zoom == 0 ? nil : zoom)
                }
            )) {
                Text("全体設定に従う").tag(0.0)
                ForEach(SiteIndividualSettings.zoomOptions, id: \.value) { option in
                    Text(option.label).tag(option.value)
                }
            }
            .tint(.primary)
        } label: {
            Label("サイトの文字サイズ", systemImage: "textformat.size")
        }
    }

    private var displaySwitchMenu: some View {
        Menu {
            Picker(
                "表示切替",
                selection: Binding<String>(
                    get: {
                        item.novelOpeningDisplayChoice
                    },
                    set: { choice in
                        var updated = item
                        updated.novelOpeningDisplay =
                            choice == "domain"
                            ? nil : choice
                        // The display choice
                        // now carries image
                        // visibility, so the
                        // older image choice
                        // stops applying.
                        updated.novelShowImages =
                            nil
                        onUpdateItem(updated)
                        // The same choice switches
                        // the page being read now;
                        // there is no separate
                        // text/page button.
                        controller.applyDisplaySwitch(
                            item: updated)
                    })
            ) {
                Text("ドメインの設定に従う")
                    .tag("domain")
                ForEach(
                    NovelOpeningDisplay.allCases
                ) { display in
                    Text(display.label)
                        .tag(display.rawValue)
                }
            }
            .tint(.primary)
        } label: {
            Label(
                "表示切替",
                systemImage: "doc.richtext")
        }
    }

    var body: some View {
        if let url = item.url {
            Menu {
                zoomMenu
                if isNovel {
                    Divider()
                    displaySwitchMenu
                }
                Button {
                    onEdit()
                } label: {
                    Label("編集", systemImage: "pencil")
                }
                ShareLink(item: url) {
                    Label("共有", systemImage: "square.and.arrow.up")
                }
                if isNovel {
                    Divider()
                    if let record = controller.currentNovelText {
                        Button {
                            UIPasteboard.general.string =
                                record.plainText
                            page.showTransientMessage(
                                "本文テキストをコピーしました")
                        } label: {
                            Label(
                                "本文テキストをコピー",
                                systemImage: "doc.on.doc")
                        }
                    }
                    Button {
                        showingNovelTextSample = true
                    } label: {
                        Label(
                            "本文テキストのサンプル",
                            systemImage: "text.magnifyingglass")
                    }
                    if let pageURL = controller.currentPageURL {
                        let state = PageArchiveStore
                            .savedPageState(
                                itemID: item.id,
                                registeredURL: item.url,
                                pageURL: pageURL)
                        if state.hasArchive {
                            Button {
                                Task { @MainActor in
                                    let succeeded = await
                                        NovelBodyExtractionService
                                        .reextractSavedPage(
                                            item: item,
                                            pageURL: pageURL)
                                    if succeeded {
                                        controller
                                            .showHeldTextAfterMenuAction()
                                        page.showTransientMessage(
                                            "保存データから本文テキストを抽出しました")
                                    } else {
                                        page.showTransientMessage(
                                            "本文テキストを抽出できませんでした")
                                    }
                                }
                            } label: {
                                Label(
                                    "テキスト抽出",
                                    systemImage: "doc.badge.plus")
                            }
                        }
                        // Shown only while this page is
                        // held saved (page data or
                        // extracted text) with the source
                        // address it was fetched from,
                        // like the items above are shown
                        // only while what they act on is
                        // held. Manual re-fetch is always
                        // available here, whatever the
                        // site's automatic-check setting.
                        if state.hasArchive
                            || state.hasNovelText,
                           PageArchiveStore.sourceURL(
                            itemID: item.id,
                            registeredURL: item.url,
                            pageURL: pageURL) != nil {
                            Button {
                                Task { @MainActor in
                                    let outcome = await
                                        NovelStore.shared
                                        .refetchSavedPage(
                                            item,
                                            pageURL: pageURL)
                                    switch outcome {
                                    case .saved(_):
                                        if controller
                                            .isTextDisplay {
                                            controller
                                                .showHeldTextAfterMenuAction()
                                        }
                                        page.showTransientMessage(
                                            "HTMLを再取得しました")
                                    case .loginPage:
                                        page.showTransientMessage(
                                            "ログイン画面のためHTMLを再取得できませんでした")
                                    case .saveFailed,
                                         .fetchFailed, nil:
                                        page.showTransientMessage(
                                            "HTMLを再取得できませんでした")
                                    }
                                }
                            } label: {
                                Label(
                                    "HTML再取得",
                                    systemImage: "arrow.clockwise")
                            }
                        }
                        if state.hasArchive,
                           state.hasNovelText {
                            Button(role: .destructive) {
                                showingHTMLDeleteConfirm = true
                            } label: {
                                Label(
                                    "HTML削除",
                                    systemImage: "trash")
                            }
                        }
                    }
                    Divider()
                }
                Button(role: .destructive) {
                    onClose()
                } label: {
                    Label("このサイトを閉じる", systemImage: "xmark")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .sheet(isPresented: $showingNovelTextSample) {
                if let pageURL = controller.currentPageURL {
                    NovelTextSampleView(
                        item: item, pageURL: pageURL)
                }
            }
            .alert(
                "HTML削除",
                isPresented: $showingHTMLDeleteConfirm
            ) {
                Button("キャンセル", role: .cancel) {}
                Button("削除する", role: .destructive) {
                    guard let pageURL =
                        controller.currentPageURL
                    else { return }
                    let result = PageArchiveStore
                        .removeSavedDataOnly(
                            itemID: item.id,
                            registeredURL: item.url,
                            pageURLs: [pageURL],
                            caller: "小説画面メニュー")
                    if result.removedFileCount > 0 {
                        controller
                            .showHeldTextAfterMenuAction()
                        page.showTransientMessage(
                            "HTML側の保存データを削除しました")
                    } else {
                        page.showTransientMessage(
                            "HTML側の保存データを削除できませんでした")
                    }
                }
            } message: {
                Text("今開いているページのHTML側の保存データだけを削除します。抽出した本文テキストとメタデータは残ります。")
            }
        }
    }
}

struct RetainedWebView: UIViewRepresentable, Equatable {
    let page: WebPage

    static func == (
        lhs: RetainedWebView, rhs: RetainedWebView
    ) -> Bool {
        lhs.page === rhs.page
    }

    func makeUIView(context: Context) -> WKWebView {
        page.webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}


struct SavedPageFallbackBanner: View {
    @ObservedObject var page: WebPage

    var body: some View {
        if let message = page.savedPageFallbackMessage {
            Text(message)
                .font(.caption.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.regularMaterial, in: Capsule())
                .shadow(radius: 3)
                .padding(.top, 8)
                .padding(.horizontal, 16)
                .accessibilityLabel(message)
        }
    }
}

struct LoadingIndicator: View {
    @ObservedObject var page: WebPage

    var body: some View {
        if page.isLoading {
            ProgressView()
                .padding(.top, 8)
        }
    }
}

// MARK: - Notification list (通知の整理→通知を確認)

/// Read-only list of what is actually reserved right now:
/// total against the 64 budget, delivered count, and every
/// pending request in fire-time order. Opening it never
/// re-allocates anything.
struct NotificationListView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var pending: [UNNotificationRequest] = []
    @State private var deliveredCount = 0
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("予約中", value: "\(pending.count)/64件")
                    LabeledContent("表示済み", value: "\(deliveredCount)件")
                    ForEach(kindCounts, id: \.kind) { row in
                        LabeledContent(row.kind, value: "\(row.count)件")
                    }
                } footer: {
                    Text("ポモドーロの通知は総数に含まれますが、通知をクリアでは消えません。")
                }
                Section("予約中の通知（時刻順）") {
                    if loaded, pending.isEmpty {
                        Text("予約中の通知はありません")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(sortedPending, id: \.identifier) { request in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .top) {
                                Text(request.content.body.isEmpty
                                     ? request.content.title
                                     : request.content.body)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(3)
                                Spacer()
                                Text(kind(of: request))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(fireText(of: request))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .navigationTitle("通知の確認")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("再読み込み") { Task { await load() } }
                }
            }
            .task { await load() }
        }
    }

    private var sortedPending: [UNNotificationRequest] {
        pending.sorted {
            NotificationBudget.fireDate(of: $0)
                < NotificationBudget.fireDate(of: $1)
        }
    }

    private var kindCounts: [(kind: String, count: Int)] {
        var counts: [String: Int] = [:]
        for request in pending {
            counts[kind(of: request), default: 0] += 1
        }
        return counts.map { (kind: $0.key, count: $0.value) }
            .sorted { $0.kind < $1.kind }
    }

    private func kind(of request: UNNotificationRequest) -> String {
        let id = request.identifier
        if id.hasPrefix("remaining.snooze.") { return "あとで知らせる" }
        if id.hasPrefix("remaining.") { return "未完了・タスク" }
        if id.hasPrefix("reminder.") { return "リマインダー" }
        if id.hasPrefix("signing.") { return "署名" }
        if id == "backup.reminder" { return "バックアップ" }
        if id.hasPrefix(PomodoroStore.phaseEndNotificationID) { return "ポモドーロ" }
        if id.hasPrefix(TimeSignalScheduler.notificationIDPrefix) { return "時報" }
        return "その他"
    }

    private func fireText(of request: UNNotificationRequest) -> String {
        let date = NotificationBudget.fireDate(of: request)
        if date == .distantFuture { return "予定時刻不明" }
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d HH:mm"
        formatter.locale = Locale(identifier: "ja_JP")
        var text = formatter.string(from: date)
        if let trigger = request.trigger as? UNCalendarNotificationTrigger,
           trigger.repeats {
            text += "（繰り返し）"
        }
        return text
    }

    private func load() async {
        let center = UNUserNotificationCenter.current()
        pending = await center.pendingNotificationRequests()
        deliveredCount = await center.deliveredNotifications().count
        loaded = true
    }
}
