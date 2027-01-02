import SwiftUI

// MARK: - Generic import file
//
// A human-readable JSON file that adds tasks, repeat
// definitions, templates and sites (ordinary and
// novel; see SiteImportFeature for the `sites`
// entries). The app only carries the import
// processing; the data itself always comes from a
// file the user picks, never from anything bundled
// with the app.
//
// {
//   "format": "mainichi-chotto-task-import",
//   "version": 1,
//   "tasks": [ { ... } ],
//   "templates": [ { ... } ],
//   "sites": [ { ... } ]
// }
//
// Each entry uses the fields of TaskImportEntry /
// SiteImportEntry. Unknown fields are ignored, so a
// file written before `sites` existed (tasks and
// templates only) reads exactly as before. Entries
// with invalid values are reported in the preview
// and left out; the valid entries are added only
// after the whole file has been checked, so an
// import never stops halfway. Adding never replaces
// or deletes anything that already exists; a site
// whose URL is already registered only has its
// reading position moved forward, and only when the
// imported position is ahead.

enum TaskImportFormat {
    static let name = "mainichi-chotto-task-import"
    static let version = 1
}

/// One entry of an import file, shared by tasks and templates.
/// Every field is optional in the file; `name` is the only one
/// that must be present and non-empty. Dates are "yyyy-MM-dd"
/// and times are "H:mm", both read as the actual local date and
/// time (the day-boundary setting only decides which logical
/// day a task belongs to, as everywhere else).
struct TaskImportEntry: Decodable {
    var name: String?
    /// Template only: task text filled in when picked.
    /// Defaults to `name`.
    var text: String?
    var memo: String?
    /// One task tag, the older writing.
    var tag: String?
    /// Every task tag, the newer writing. When both
    /// are written, `tags` decides (an empty list is
    /// タグなし); when neither is, the task is tagless.
    var tags: [String]?
    /// Scheduled day for a one-off task, first day (and interval
    /// anchor) for a repeat. Defaults to today.
    var startDate: String?
    var endDate: String?
    /// Start time "H:mm". Absent means no start time.
    var startTime: String?
    var estimateMinutes: Int?
    /// One of TaskRepeatKind's raw values. Defaults to "once".
    var repeatKind: String?
    var interval: Int?
    /// Calendar weekday values, 1 = Sunday ... 7 = Saturday.
    var weekdays: [Int]?
    /// Day of month, or nth weekday / nth normal day.
    var monthDay: Int?
    /// Month (1...12) for yearly repeats.
    var month: Int?
    /// "none" / "forward" / "backward".
    var normalDayShift: String?
    /// The 過ごし方 a day-style repeat ("dayStyle" /
    /// "monthlyDayStyle" / "monthlyLastDayStyle") names,
    /// by its registered name and/or its id, 通常の日
    /// and 休みの日 included. Either one alone is
    /// enough; when both are written they must name the
    /// same active style. The older dedicated kinds
    /// ("normalDays" / "restDays" / "monthlyNormalDay" /
    /// "monthlyLastNormalDay") still read, as the unified
    /// form naming 通常の日 / 休みの日, and these fields
    /// are ignored beside them, as they always were.
    var repeatStyleName: String?
    var repeatStyleID: String?
    var shortcutName: String?
    var enabled: Bool?
    var skipNextIfPending: Bool?
    /// "none" / "endOfDay" / "time".
    var deadlineKind: String?
    var deadlineTime: String?
    var autoExpire: Bool?
}

struct TaskImportFile: Decodable {
    var format: String?
    var version: Int?
    var tasks: [TaskImportEntry]?
    var templates: [TaskImportEntry]?
    var sites: [SiteImportEntry]?
}

/// A checked import entry ready for the preview. Exactly one of
/// `definition` / `template` is set.
struct TaskImportItem: Identifiable {
    let id = UUID()
    var definition: TaskDefinition?
    var template: TaskTemplate?
    var title: String
    var detail: String
    var tags: [String]
    /// Set by the preview when this entry duplicates an
    /// existing task/template or an earlier entry in the
    /// same file. Duplicates start turned off so the same
    /// file is not registered twice by accident; turning
    /// one back on adds it anyway.
    var duplicateReason: String? = nil
}

struct TaskImportPreviewData: Identifiable {
    let id = UUID()
    var items: [TaskImportItem]
    /// Site entries of the same file (empty for a
    /// task-only file).
    var siteItems: [SiteImportItem] = []
    /// Human-readable problems, one per rejected entry or field.
    var problems: [String]
    /// Counts and exclusions stated at the top of
    /// the preview, before anything is added.
    var summaryLines: [String] = []

    var title: String {
        if items.isEmpty { return "サイトの取り込み" }
        if siteItems.isEmpty {
            return "タスクの取り込み"
        }
        return "タスクとサイトの取り込み"
    }
}

enum TaskImportParser {
    /// True when the data declares itself as a task import file,
    /// so the shared file picker can route it here instead of to
    /// the backup restore. Only the format name is looked at;
    /// full checking happens in `parse`.
    static func isImportFile(_ data: Data) -> Bool {
        struct Header: Decodable { var format: String? }
        let header = try? JSONDecoder().decode(Header.self, from: data)
        return header?.format == TaskImportFormat.name
    }

    /// Checks the whole file and converts every valid entry.
    /// Returns nil with a message when the file as a whole is
    /// unusable (not JSON, wrong format or version, no entries).
    static func parse(
        _ data: Data, today: Date = Date()
    ) -> (preview: TaskImportPreviewData?, error: String?) {
        let file: TaskImportFile
        do {
            file = try JSONDecoder().decode(TaskImportFile.self, from: data)
        } catch {
            return (nil, "取り込みファイルを読み取れませんでした。JSONの書き方を確認してください。")
        }
        guard file.format == TaskImportFormat.name else {
            return (nil, "取り込みファイルではありません。")
        }
        guard file.version == TaskImportFormat.version else {
            return (nil, "対応していない取り込みファイルの版です（version: \(file.version.map(String.init) ?? "なし")）。")
        }
        let taskEntries = file.tasks ?? []
        let templateEntries = file.templates ?? []
        let siteEntries = file.sites ?? []
        guard !taskEntries.isEmpty
                || !templateEntries.isEmpty
                || !siteEntries.isEmpty else {
            return (nil, "取り込むものが入っていません。")
        }

        var items: [TaskImportItem] = []
        var problems: [String] = []
        for (index, entry) in taskEntries.enumerated() {
            switch convert(entry, isTemplate: false, today: today) {
            case .success(let item):
                items.append(item)
            case .failure(let message):
                problems.append("タスク\(index + 1)件目: \(message)")
            }
        }
        for (index, entry) in templateEntries.enumerated() {
            switch convert(entry, isTemplate: true, today: today) {
            case .success(let item):
                items.append(item)
            case .failure(let message):
                problems.append("テンプレート\(index + 1)件目: \(message)")
            }
        }
        var siteItems: [SiteImportItem] = []
        for (index, entry) in siteEntries.enumerated() {
            switch SiteImportParser.convert(entry) {
            case .success(let item):
                siteItems.append(item)
            case .failure(let message):
                problems.append("サイト\(index + 1)件目: \(message)")
            }
        }
        guard !items.isEmpty || !siteItems.isEmpty else {
            return (nil, "取り込めるものがありませんでした。\n"
                + problems.joined(separator: "\n"))
        }
        var preview = TaskImportPreviewData(
            items: items, siteItems: siteItems,
            problems: problems)
        var counts: [String] = []
        if !items.isEmpty {
            counts.append("タスク・テンプレート\(items.count)件")
        }
        if !siteItems.isEmpty {
            counts.append("サイト\(siteItems.count)件")
        }
        preview.summaryLines = [
            "取り込みファイルです。" + counts.joined(separator: "、") + "が対象です。"
        ]
        return (preview, nil)
    }

    private enum ConvertResult {
        case success(TaskImportItem)
        case failure(String)
    }

    private static func convert(
        _ entry: TaskImportEntry, isTemplate: Bool, today: Date
    ) -> ConvertResult {
        let calendar = Calendar.current
        let name = (entry.name ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            return .failure("名前がありません。")
        }

        var kind: TaskRepeatKind
        if let raw = entry.repeatKind {
            guard let parsed = TaskRepeatKind(rawValue: raw) else {
                return .failure("繰り返しの種類「\(raw)」が分かりません。")
            }
            kind = parsed
        } else {
            kind = .once
        }
        // An older file's dedicated 通常の日 / 休みの日
        // kind reads as the unified named-過ごし方 form;
        // the style it already meant needs no name field.
        var impliedStyleID: String?
        let unified = kind.unified(styleID: nil)
        if unified.kind != kind {
            kind = unified.kind
            impliedStyleID = unified.styleID
        }

        // No start date means a blank date, like the other
        // outside routes; the import day stays as the anchor
        // a repeat counts from.
        let hasScheduledDate = entry.startDate != nil
        let startDay: Date
        if let text = entry.startDate {
            guard let parsed = parseDay(text) else {
                return .failure("開始日「\(text)」は yyyy-MM-dd の形にしてください。")
            }
            startDay = parsed
        } else {
            startDay = calendar.startOfDay(for: today)
        }
        var endDay: Date?
        if let text = entry.endDate {
            guard let parsed = parseDay(text) else {
                return .failure("終了日「\(text)」は yyyy-MM-dd の形にしてください。")
            }
            // With a blank start date there is no start day
            // for the end day to precede.
            guard !hasScheduledDate || parsed >= startDay else {
                return .failure("終了日が開始日より前です。")
            }
            endDay = parsed
        }

        var hour = 9
        var minute = 0
        var hasStartTime = false
        if let text = entry.startTime {
            guard let parsed = parseTime(text) else {
                return .failure("開始時刻「\(text)」は H:mm の形にしてください。")
            }
            hour = parsed.hour
            minute = parsed.minute
            hasStartTime = true
        }

        var estimate: Int?
        if let value = entry.estimateMinutes {
            guard (0...1440).contains(value) else {
                return .failure("目安時間は0〜1440分にしてください。")
            }
            // 0 minutes stays 0, like manual entry; only a
            // missing value means no estimate.
            estimate = value
        }

        let interval = entry.interval ?? 1
        let intervalLimit: Int
        if kind.isMonthlyKind {
            intervalLimit = 24
        } else {
            switch kind {
            case .yearly:
                intervalLimit = 10
            case .everyDays:
                intervalLimit = 365
            case .everyWeeks:
                intervalLimit = 52
            default:
                intervalLimit = 1
            }
        }
        guard (1...intervalLimit).contains(interval) else {
            return .failure("間隔は1〜\(intervalLimit)にしてください。")
        }

        let weekdays = entry.weekdays ?? []
        guard weekdays.allSatisfy({ (1...7).contains($0) }) else {
            return .failure("曜日は1（日）〜7（土）で書いてください。")
        }
        if kind == .weekly, weekdays.isEmpty {
            return .failure("曜日指定には曜日が必要です。")
        }
        if kind == .monthlyWeekday, weekdays.count != 1 {
            return .failure("毎月第○曜日には曜日を1つ書いてください。")
        }

        let monthDay: Int
        switch kind {
        case .monthlyWeekday:
            monthDay = entry.monthDay ?? 1
            guard (1...5).contains(monthDay) else {
                return .failure("何回目の曜日は1〜5（5は最終）にしてください。")
            }
        case .monthly, .monthlyDayStyle, .yearly:
            monthDay = entry.monthDay
                ?? calendar.component(.day, from: startDay)
            guard (1...31).contains(monthDay) else {
                return .failure("日は1〜31にしてください。")
            }
        default:
            monthDay = entry.monthDay ?? 1
        }

        var yearMonth: Int?
        if kind == .yearly {
            yearMonth = entry.month
                ?? calendar.component(.month, from: startDay)
            guard let month = yearMonth, (1...12).contains(month) else {
                return .failure("月は1〜12にしてください。")
            }
        } else if let month = entry.month, !(1...12).contains(month) {
            return .failure("月は1〜12にしてください。")
        }

        var shift = TaskNormalDayShift.none
        if let raw = entry.normalDayShift {
            guard let parsed = TaskNormalDayShift(rawValue: raw) else {
                return .failure("ずらし「\(raw)」が分かりません。")
            }
            // Kinds the editor does not offer the choice for keep
            // their own meaning, so a shift written for them is
            // ignored rather than applied.
            shift = TaskNormalDayShift.isOffered(for: kind) ? parsed : .none
        }

        // A day-style repeat names one active 過ごし方,
        // 通常の日 and 休みの日 included, checked against
        // the same choices the in-app editor offers.
        // Naming none, or naming a style that is not an
        // active one, rejects the entry instead of saving
        // a repeat that lands on no day. For other kinds
        // the fields are ignored, like a shift written
        // for a kind that does not offer it.
        var repeatStyleID: String? = impliedStyleID
        if kind.isDayStyleKind, impliedStyleID == nil {
            let writtenID = normalizedRepeatStyleID(
                entry.repeatStyleID)
            let writtenName = (entry.repeatStyleName ?? "")
                .trimmingCharacters(
                    in: .whitespacesAndNewlines)
            let activeStyles =
                DayStyleStore.activeStyles()
            let byID = writtenID.flatMap { id in
                activeStyles.first { $0.id == id }
            }
            let byName = writtenName.isEmpty ? nil
                : activeStyles.first {
                    $0.name == writtenName
                }
            if writtenID != nil, byID == nil {
                return .failure(
                    "過ごし方「\(writtenID ?? "")」が登録されていません。")
            }
            if !writtenName.isEmpty, byName == nil {
                return .failure(
                    "過ごし方「\(writtenName)」が登録されていません。")
            }
            if let byID, let byName, byID.id != byName.id {
                return .failure(
                    "過ごし方の名前とIDが食い違っています。")
            }
            guard let style = byID ?? byName else {
                return .failure(
                    "繰り返し「\(kind.label)」には過ごし方の名前（repeatStyleName）が必要です。")
            }
            // The resolved choice is one of the shared
            // repeat options, so import, the editor and
            // Shortcuts cannot drift apart.
            guard TaskRepeatOption.options().contains(
                TaskRepeatOption(
                    kind: kind, styleID: style.id,
                    label: ""))
            else {
                return .failure(
                    "過ごし方「\(style.name)」は選べません。")
            }
            repeatStyleID = style.id
        }

        var deadlineKind = TaskDeadlineKind.none
        var deadlineHour: Int?
        var deadlineMinute: Int?
        if let raw = entry.deadlineKind {
            guard let parsed = TaskDeadlineKind(rawValue: raw) else {
                return .failure("期限の種類「\(raw)」が分かりません。")
            }
            deadlineKind = parsed
        }
        if let text = entry.deadlineTime {
            guard let parsed = parseTime(text) else {
                return .failure("期限の時刻「\(text)」は H:mm の形にしてください。")
            }
            deadlineHour = parsed.hour
            deadlineMinute = parsed.minute
            if deadlineKind == .none {
                deadlineKind = .time
            }
        }
        if deadlineKind == .time, deadlineHour == nil {
            return .failure("期限の時刻が必要です。")
        }

        let tags = TaskTags.normalized(
            entry.tags ?? [entry.tag ?? ""])
        let memo = entry.memo ?? ""
        let repeatText = taskRepeatText(
            kind: kind, weekdays: weekdays, monthDay: monthDay,
            intervalValue: interval, yearMonth: yearMonth,
            styleID: repeatStyleID,
            normalDayShift: shift)
        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "ja_JP")
        dayFormatter.dateFormat = "yyyy/M/d"

        if isTemplate {
            let template = TaskTemplate(
                name: name,
                tags: tags,
                text: (entry.text ?? name)
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                memo: memo,
                hour: hour, minute: minute,
                repeatKind: kind, weekdays: weekdays,
                monthDay: monthDay, intervalValue: interval,
                yearMonth: yearMonth, normalDayShift: shift,
                repeatStyleID: repeatStyleID,
                estimateMinutes: estimate,
                skipNextIfPendingExists: entry.skipNextIfPending ?? true,
                hasStartTime: hasStartTime,
                deadlineKind: deadlineKind,
                deadlineHour: deadlineHour,
                deadlineMinute: deadlineMinute,
                autoExpire: entry.autoExpire,
                shortcutName: entry.shortcutName,
                hasScheduledDate: hasScheduledDate)
            return .success(TaskImportItem(
                template: template,
                title: name,
                detail: "テンプレート・\(repeatText)",
                tags: tags))
        }

        let definition = TaskDefinition(
            tags: tags,
            text: name,
            memo: memo,
            hour: hour, minute: minute,
            repeatKind: kind, weekdays: weekdays,
            monthDay: monthDay, intervalValue: interval,
            yearMonth: yearMonth, normalDayShift: shift,
            repeatStyleID: repeatStyleID,
            startDay: startDay,
            hasScheduledDate: hasScheduledDate,
            endDay: endDay,
            isEnabled: entry.enabled ?? true,
            estimateMinutes: estimate,
            skipNextIfPendingExists: entry.skipNextIfPending ?? true,
            hasStartTime: hasStartTime,
            deadlineKind: deadlineKind,
            deadlineHour: deadlineHour,
            deadlineMinute: deadlineMinute,
            autoExpire: entry.autoExpire,
            shortcutName: entry.shortcutName)
        var detail: String
        if !hasScheduledDate {
            // Blank date: no day to show. A one-off also
            // shows no start time, since it does not apply
            // while the date is blank.
            detail = kind == .once ? "日付なし" : repeatText
        } else {
            detail = kind == .once
                ? dayFormatter.string(from: startDay)
                : "\(repeatText)・\(dayFormatter.string(from: startDay))から"
        }
        if hasStartTime, hasScheduledDate || kind != .once {
            detail += String(format: " %d:%02d", hour, minute)
        }
        if let estimate {
            detail += "・目安\(estimate)分"
        }
        return .success(TaskImportItem(
            definition: definition,
            title: name,
            detail: detail,
            tags: tags))
    }

    /// Strict "yyyy-MM-dd": the components must round-trip, so
    /// a day that does not exist (2026-02-30) is rejected
    /// instead of rolling into the next month.
    private static func parseDay(_ text: String) -> Date? {
        let parts = text.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]),
              let day = Int(parts[2]),
              (1970...2200).contains(year),
              (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        let calendar = Calendar.current
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let date = calendar.date(from: components) else {
            return nil
        }
        let roundTrip = calendar.dateComponents(
            [.year, .month, .day], from: date)
        guard roundTrip.year == year, roundTrip.month == month,
              roundTrip.day == day else {
            return nil
        }
        return calendar.startOfDay(for: date)
    }

    private static func parseTime(
        _ text: String
    ) -> (hour: Int, minute: Int)? {
        let parts = text.split(separator: ":")
        guard parts.count == 2,
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute)
        else { return nil }
        return (hour, minute)
    }
}

// MARK: - Preview

/// Preview of a checked import file: the kind and
/// counts are stated first, task entries can be
/// turned off individually, sites are shown only
/// as per-domain counts with one switch per
/// domain, problems and exclusions are shown, and
/// adding asks for a backup confirmation first.
/// Nothing is added until the user confirms, and
/// adding only appends (an already-registered
/// site only has its reading position moved
/// forward).
struct TaskImportPreviewView: View {
    @Environment(\.dismiss) private var dismiss
    let preview: TaskImportPreviewData
    let onAdd: ([TaskImportItem], [SiteImportItem]) -> Void
    /// Preview items with duplicates marked against the
    /// current tasks/templates and within the file.
    private let items: [TaskImportItem]
    /// Site entries with their action judged against
    /// the current registrations and positions.
    private let siteItems: [SiteImportItem]
    /// Import tags that already exist as a normal (site)
    /// tag. Adding tasks under that name would turn the
    /// tag into a task tag and strip it from sites, so
    /// the user is asked for a different name instead;
    /// nothing is converted behind their back.
    private let collidingTags: [String]
    private let existingCategories: [String]
    private let existingTagKinds: [String: TagKind]
    @State private var selectedIDs: Set<UUID>
    /// Domains whose sites are imported. Every
    /// domain starts on; turning one off excludes
    /// both its new registrations and its reading
    /// position advances.
    @State private var enabledSiteDomains: Set<String>
    @State private var renamedTags: [String: String] = [:]
    @State private var showingBackupConfirm = false
    @State private var expandedGroups: Set<String> = [
        "繰り返しの定義", "タスク定義", "テンプレート"]

    init(preview: TaskImportPreviewData,
         onAdd: @escaping ([TaskImportItem],
                            [SiteImportItem]) -> Void) {
        self.preview = preview
        self.onAdd = onAdd
        let taskData = CoreDatabase.loadTaskData()
        let linkData = CoreDatabase.loadLinkData()
        // Tags sites actually carry count too, even if
        // the category list somehow lacks them.
        let categories = Array(Set(
            linkData.categories
                + (linkData.items
                    + linkData.deletionPendingItems)
                    .flatMap(\.tagNames)))
        existingCategories = categories
        existingTagKinds = taskData.tagKinds
        let annotated = Self.annotatingDuplicates(
            preview.items,
            existingDefinitions: taskData.definitions,
            existingTemplates: taskData.templates)
        items = annotated
        let annotatedSites = Self.annotatingSites(
            preview.siteItems,
            existingSites: linkData.items
                + linkData.deletionPendingItems,
            taskTagNames: Set(
                taskData.tagKinds.filter {
                    $0.value == .task
                }.map(\.key))
                .union(preview.items.flatMap(\.tags)))
        siteItems = annotatedSites
        _selectedIDs = State(initialValue: Set(
            annotated.filter { $0.duplicateReason == nil }
                .map(\.id)))
        _enabledSiteDomains = State(initialValue: Set(
            annotatedSites.map(\.host)))
        let importTags = Set(
            preview.items.flatMap(\.tags))
        collidingTags = importTags.filter { tag in
            categories.contains(tag)
                && taskData.tagKinds[tag] != .task
        }.sorted()
    }

    private var duplicateCount: Int {
        items.filter { $0.duplicateReason != nil }.count
    }

    /// Sites excluded before the domain switches:
    /// duplicates within the file and existing
    /// registrations already at or past the
    /// imported position. A domain switch being on
    /// does not bring these back.
    private var excludedSiteCount: Int {
        siteItems.filter { $0.offReason != nil }.count
    }

    private var selectedSiteItems: [SiteImportItem] {
        siteItems.filter {
            $0.offReason == nil
                && enabledSiteDomains.contains($0.host)
        }
    }

    private var selectedCount: Int {
        selectedItems.count + selectedSiteItems.count
    }

    /// Judges each site entry against the current
    /// registrations: a new URL is added; an
    /// existing URL is never re-registered, and its
    /// reading position moves only when the import
    /// is ahead (no position yet counts as behind).
    /// An existing site already at or past the
    /// imported position, or one whose position
    /// cannot be compared, starts turned off so a
    /// position never moves backwards by accident.
    /// A domain outside the novel domain settings
    /// is noted as entering as an ordinary site,
    /// and a tag that is (or is becoming, through
    /// this file's tasks) a task tag is dropped
    /// with a note, since a site must not carry one.
    private static func annotatingSites(
        _ siteItems: [SiteImportItem],
        existingSites: [LinkItem],
        taskTagNames: Set<String>
    ) -> [SiteImportItem] {
        var existingByKey: [String: LinkItem] = [:]
        for site in existingSites {
            guard let key = SameURLSiteGroup.key(
                for: site),
                  existingByKey[key] == nil else {
                continue
            }
            existingByKey[key] = site
        }
        var seenKeys: Set<String> = []
        return siteItems.map { item in
            var copy = item
            let droppedTags = copy.linkItem.tagNames
                .filter { taskTagNames.contains($0) }
            if !droppedTags.isEmpty {
                let kept = copy.linkItem.tagNames
                    .filter { !taskTagNames.contains($0) }
                copy.linkItem.tags = kept
                copy.linkItem.category = kept.first
                for tag in droppedTags {
                    copy.notes.append(
                        "タグ「\(tag)」はタスク用のため付けません。")
                }
            }
            if !NovelStore.shared.isNovelURLString(
                copy.linkItem.urlString) {
                copy.notes.append(
                    "小説ドメイン設定にないため、普通のサイトとして入ります。")
            }
            guard let key = SameURLSiteGroup.key(
                for: copy.linkItem) else {
                return copy
            }
            if !seenKeys.insert(key).inserted {
                copy.offReason = "ファイル内で重複"
                return copy
            }
            guard let existing = existingByKey[key]
            else { return copy }
            guard let readingEpisode =
                    copy.readingEpisode,
                  copy.readingURL != nil else {
                copy.action = .existingNotBehind(
                    existing.id)
                copy.offReason =
                    "既に登録されています"
                return copy
            }
            let progress = NovelStore.shared.progress(
                for: existing)
            let current = progress?.currentEpisode
                ?? NovelStore.shared
                    .heldEpisodeNumbers(for: existing)?
                    .currentEpisode
            if progress == nil
                || (current.map {
                    readingEpisode > $0
                } ?? false) {
                copy.action = .advanceExisting(
                    existing.id)
                copy.notes.append(
                    "既に登録されているため、登録し直さず続き位置だけ進めます。")
            } else {
                copy.action = .existingNotBehind(
                    existing.id)
                copy.offReason = current == nil
                    ? "既に登録されています（続き位置を比べられません）"
                    : "既に同じか先まで読んでいます"
            }
            return copy
        }
    }

    /// Selected items with any tag rename applied, ready
    /// to hand to the add step.
    private var selectedItems: [TaskImportItem] {
        items.filter { selectedIDs.contains($0.id) }
            .map { item in
                // Each colliding tag in the combination
                // takes its new name alone; the rest stay,
                // and merging into a tag already present
                // leaves it once.
                var tags = item.tags
                for tag in item.tags {
                    guard let renamed = renamedTags[tag]?
                        .trimmingCharacters(
                            in: .whitespacesAndNewlines),
                          !renamed.isEmpty, renamed != tag
                    else { continue }
                    tags = TaskTags.replacing(
                        tag, with: renamed, in: tags)
                }
                guard tags != item.tags else { return item }
                var copy = item
                copy.tags = tags
                copy.definition?.tags = tags
                copy.template?.tags = tags
                return copy
            }
    }

    /// Colliding tags still used by a selected item whose
    /// new name is missing or unusable. Adding waits
    /// until each is renamed (or its items are turned
    /// off).
    private var unresolvedCollidingTags: [String] {
        let selectedTags = Set(
            items.filter { selectedIDs.contains($0.id) }
                .flatMap(\.tags))
        return collidingTags.filter { tag in
            selectedTags.contains(tag)
                && !isUsableRename(for: tag)
        }
    }

    private func isUsableRename(for tag: String) -> Bool {
        let renamed = (renamedTags[tag] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !renamed.isEmpty, renamed != tag else {
            return false
        }
        // An existing normal tag would collide the same
        // way; an existing task tag is a deliberate merge.
        if existingCategories.contains(renamed),
           existingTagKinds[renamed] != .task {
            return false
        }
        let otherRenames = collidingTags
            .filter { $0 != tag }
            .compactMap {
                renamedTags[$0]?.trimmingCharacters(
                    in: .whitespacesAndNewlines)
            }
        if otherRenames.contains(renamed) { return false }
        let otherImportTags = Set(items.flatMap(\.tags))
            .subtracting([tag])
        return !otherImportTags.contains(renamed)
    }

    // MARK: Duplicate judgement

    /// Marks entries that duplicate an existing
    /// definition/template or an earlier entry in the
    /// same file. Identity is the entry's own content
    /// (name, tag combination, repeat shape, day and
    /// time), not its
    /// fresh ID, so importing the same file again marks
    /// every entry.
    private static func annotatingDuplicates(
        _ items: [TaskImportItem],
        existingDefinitions: [TaskDefinition],
        existingTemplates: [TaskTemplate]
    ) -> [TaskImportItem] {
        let existingDefinitionKeys = Set(
            existingDefinitions
                .filter { $0.deletedAt == nil }
                .map(definitionKey))
        let existingTemplateKeys = Set(
            existingTemplates.map(templateKey))
        var seenDefinitionKeys: Set<String> = []
        var seenTemplateKeys: Set<String> = []
        return items.map { item in
            var copy = item
            if let definition = item.definition {
                let key = definitionKey(definition)
                if existingDefinitionKeys.contains(key) {
                    copy.duplicateReason = "既にあるタスクと重複"
                } else if seenDefinitionKeys.contains(key) {
                    copy.duplicateReason = "ファイル内で重複"
                }
                seenDefinitionKeys.insert(key)
            } else if let template = item.template {
                let key = templateKey(template)
                if existingTemplateKeys.contains(key) {
                    copy.duplicateReason =
                        "既にあるテンプレートと重複"
                } else if seenTemplateKeys.contains(key) {
                    copy.duplicateReason = "ファイル内で重複"
                }
                seenTemplateKeys.insert(key)
            }
            return copy
        }
    }

    private static func definitionKey(
        _ definition: TaskDefinition
    ) -> String {
        let calendar = Calendar.current
        let hasDate = definition.hasScheduledDate ?? true
        // A blank-date one-off has no day to match on; its
        // stored start day is only the day it was made.
        let day = hasDate || definition.repeatKind != .once
            ? calendar.startOfDay(for: definition.startDay)
                .timeIntervalSince1970
            : 0
        return [
            definition.text,
            definition.tags.sorted().joined(separator: ","),
            definition.repeatKind.rawValue,
            definition.repeatStyleID ?? "",
            String(hasDate), String(day),
            String(definition.endDay.map {
                calendar.startOfDay(for: $0)
                    .timeIntervalSince1970
            } ?? 0),
            String(definition.hour), String(definition.minute),
            String(definition.hasStartTime ?? true),
            definition.weekdays.map(String.init)
                .joined(separator: ","),
            String(definition.monthDay),
            String(definition.intervalValue),
            String(definition.yearMonth ?? 0),
        ].joined(separator: "|")
    }

    private static func templateKey(
        _ template: TaskTemplate
    ) -> String {
        [
            template.name,
            template.tags.sorted().joined(separator: ","),
            template.text,
            template.repeatKind.rawValue,
            template.repeatStyleID ?? "",
            String(template.hour), String(template.minute),
            String(template.hasStartTime ?? true),
            template.weekdays.map(String.init)
                .joined(separator: ","),
            String(template.monthDay),
            String(template.intervalValue),
            String(template.yearMonth ?? 0),
        ].joined(separator: "|")
    }

    private struct ImportGroup: Identifiable {
        var title: String
        var items: [TaskImportItem]
        var id: String { title }
    }

    private var importGroups: [ImportGroup] {
        let repeating = items.filter {
            $0.definition.map { $0.repeatKind != .once } ?? false
        }
        let oneOff = items.filter {
            $0.definition.map { $0.repeatKind == .once } ?? false
        }
        let templates = items.filter { $0.template != nil }
        return [
            ImportGroup(title: "繰り返しの定義", items: repeating),
            ImportGroup(title: "タスク定義", items: oneOff),
            ImportGroup(title: "テンプレート", items: templates),
        ].filter { !$0.items.isEmpty }
    }

    /// One domain's site counts for the preview.
    /// Sites are confirmed by domain only; the
    /// individual rows are not shown.
    private struct SiteDomainGroup: Identifiable {
        var host: String
        var total: Int
        var newCount: Int
        var advancingCount: Int
        var excludedCount: Int
        var ordinaryCount: Int
        var droppedTagCount: Int
        var undeterminedCount: Int
        var id: String { host }

        var detail: String {
            var parts = [
                "新規\(newCount)件",
                "続き位置を進める\(advancingCount)件",
                "既に登録済みなどで外す\(excludedCount)件",
            ]
            if ordinaryCount > 0 {
                parts.append(
                    "普通のサイトとして入る\(ordinaryCount)件")
            }
            if droppedTagCount > 0 {
                parts.append(
                    "タスク用タグを付けない\(droppedTagCount)件")
            }
            if undeterminedCount > 0 {
                parts.append(
                    "続き位置のURLは未確定です。わかっているページから辿って取得します。（\(undeterminedCount)件）")
            }
            return parts.joined(separator: "・")
        }
    }

    private var siteDomainGroups: [SiteDomainGroup] {
        Dictionary(grouping: siteItems, by: \.host)
            .map { (host: String, items: [SiteImportItem]) -> SiteDomainGroup in
                SiteDomainGroup(
                    host: host,
                    total: items.count,
                    newCount: items.filter {
                        $0.action == .add
                            && $0.offReason == nil
                    }.count,
                    advancingCount: items.filter {
                        if case .advanceExisting =
                            $0.action {
                            return $0.offReason == nil
                        }
                        return false
                    }.count,
                    excludedCount: items.filter {
                        $0.offReason != nil
                    }.count,
                    ordinaryCount: items.filter { item in
                        item.notes.contains {
                            $0.hasPrefix(
                                "小説ドメイン設定にないため")
                        }
                    }.count,
                    droppedTagCount: items.filter { item in
                        item.notes.contains {
                            $0.hasSuffix(
                                "はタスク用のため付けません。")
                        }
                    }.count,
                    undeterminedCount: items.filter {
                        $0.readingURLUndetermined
                    }.count)
            }
            .sorted {
                $0.total != $1.total
                    ? $0.total > $1.total
                    : $0.host < $1.host
            }
    }

    private func siteDomainBinding(
        _ host: String
    ) -> Binding<Bool> {
        Binding(
            get: { enabledSiteDomains.contains(host) },
            set: { isOn in
                if isOn {
                    enabledSiteDomains.insert(host)
                } else {
                    enabledSiteDomains.remove(host)
                }
            })
    }

    private func groupHeader(
        title: String, selected: Int, total: Int
    ) -> some View {
        Button {
            if expandedGroups.contains(title) {
                expandedGroups.remove(title)
            } else {
                expandedGroups.insert(title)
            }
        } label: {
            HStack {
                Text("\(title)（\(selected)/\(total)件）")
                Spacer()
                Image(systemName: expandedGroups.contains(title)
                      ? "chevron.up" : "chevron.down")
            }
        }
    }

    private func selectionBinding(
        _ id: UUID
    ) -> Binding<Bool> {
        Binding(
            get: { selectedIDs.contains(id) },
            set: { isOn in
                if isOn {
                    selectedIDs.insert(id)
                } else {
                    selectedIDs.remove(id)
                }
            })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(preview.summaryLines, id: \.self) { line in
                        Text(line)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Text("選んだものだけを追加します。今あるタスク・サイトは消えたり置き換わったりしません。既にあるサイトは登録し直さず、続き位置が先のときだけ進めます。同じサイトが複数登録されている場合、続き位置を進めるのは最初に見つかった1件だけです。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if duplicateCount > 0 {
                        Text("最初から外しているタスクが\(duplicateCount)件あります（重複しているもの）。必要なものだけオンにしてください。")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    if excludedSiteCount > 0 {
                        Text("既に登録済みなどで外すサイトが\(excludedSiteCount)件あります。ドメインのスイッチがオンでも、この分は取り込みません。")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                if !collidingTags.isEmpty {
                    Section("タグの名前") {
                        ForEach(collidingTags, id: \.self) { tag in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("「\(tag)」はサイトのタグとして既にあります。タスク用に別の名前を付けてください。今のタグはそのまま残ります。")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                TextField(
                                    "新しいタグ名",
                                    text: Binding(
                                        get: { renamedTags[tag] ?? "" },
                                        set: { renamedTags[tag] = $0 }))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                if !(renamedTags[tag] ?? "").isEmpty,
                                   !isUsableRename(for: tag) {
                                    Text("その名前は使えません。既にあるサイトのタグや、取り込む他のタグと重ならない名前にしてください。")
                                        .font(.footnote)
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }
                // Repeat definitions, one-off tasks and templates
                // are separated under their own headings so it is
                // clear which entries repeat.
                ForEach(importGroups) { group in
                    Section {
                        if expandedGroups.contains(group.title) {
                            ForEach(group.items) { item in
                                Toggle(isOn: selectionBinding(item.id)) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title)
                                            .lineLimit(1)
                                        Text(item.tags.isEmpty
                                             ? item.detail
                                             : "\(item.tags.joined(separator: "、"))・\(item.detail)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        if let reason = item.duplicateReason {
                                            Text(reason)
                                                .font(.caption)
                                                .foregroundStyle(.orange)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                            }
                        }
                    } header: {
                        groupHeader(
                            title: group.title,
                            selected: group.items.filter {
                                selectedIDs.contains($0.id)
                            }.count,
                            total: group.items.count)
                    }
                }
                if !siteDomainGroups.isEmpty {
                    Section("サイト（ドメインごと）") {
                        ForEach(siteDomainGroups) { group in
                            Toggle(
                                isOn: siteDomainBinding(
                                    group.host)
                            ) {
                                VStack(
                                    alignment: .leading,
                                    spacing: 2
                                ) {
                                    Text(
                                        "\(group.host)（\(group.total)件）")
                                        .lineLimit(1)
                                    Text(group.detail)
                                        .font(.caption)
                                        .foregroundStyle(
                                            .secondary)
                                        .lineLimit(2)
                                }
                            }
                        }
                    }
                }
                if !preview.problems.isEmpty {
                    Section("取り込めないもの") {
                        ForEach(preview.problems, id: \.self) { problem in
                            Text(problem)
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
            .navigationTitle(preview.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("やめる") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("追加") { showingBackupConfirm = true }
                        .disabled(selectedCount == 0
                            || !unresolvedCollidingTags.isEmpty)
                }
            }
            .confirmationDialog(
                "追加する前に、バックアップは取ってありますか？",
                isPresented: $showingBackupConfirm,
                titleVisibility: .visible
            ) {
                Button("\(selectedCount)件を追加する") {
                    onAdd(selectedItems, selectedSiteItems)
                    dismiss()
                }
                Button("やめる", role: .cancel) {}
            } message: {
                Text(backupMessage)
            }
        }
    }

    private var backupMessage: String {
        if let last = BackupSettingsStore.shared.lastSuccessAt {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "ja_JP")
            formatter.dateFormat = "yyyy/M/d H:mm"
            return "最後のバックアップは\(formatter.string(from: last))です。追加だけなので今あるものは消えませんが、念のため確認してください。"
        }
        return "まだバックアップがありません。追加だけなので今あるものは消えませんが、念のため先にバックアップしておくと安心です。"
    }
}
