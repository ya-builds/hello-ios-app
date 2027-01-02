import Foundation

/// One 過ごし方: a name, a colour and a mark, plus its own
/// calendar-registration destination and event title.
/// 通常の日 is not a registered choice but the handling of
/// an unregistered day, so it carries no calendar
/// registration. Deletion is logical: a deleted style leaves
/// the choices but its record stays, so maintenance remains
/// possible and old references keep their name.
struct DayStyle: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var colorHex: String
    var symbol: String
    var isDeleted: Bool = false
    var calendarDestinationID: String = ""
    var calendarDestinationName: String = ""
    var eventTitle: String = ""

    var isBuiltIn: Bool { id == "normal" || id == "rest" }
    /// Only a style the user chose and registered goes to a
    /// calendar. 通常の日 is the unregistered-day handling,
    /// so it never does.
    var canRegisterToCalendar: Bool { id != "normal" }

    static let normal = DayStyle(
        id: "normal", name: "通常の日",
        colorHex: "F59E0B", symbol: "sun.max.fill")
    static let rest = DayStyle(
        id: "rest", name: "休みの日",
        colorHex: "6366F1", symbol: "moon.fill",
        eventTitle: "休暇")
}

/// Storage for the 過ごし方 list. The initial value is
/// 通常の日 and 休みの日 only; nothing is added
/// automatically for existing users. The rest day's
/// calendar destination and event title are carried over
/// from the older single-destination settings the first
/// time the list is read, without overwriting a list that
/// already exists.
enum DayStyleStore {
    static let defaultsKey = "pocketLink.dayStyles"

    /// Whether a stored list exists but cannot be
    /// read back. The user-added styles in it are
    /// user-made data: reading as the initial
    /// 通常の日／休みの日 list must not lead to that
    /// list being saved over the stored one. Only
    /// an explicit reset or a confirmed restore
    /// replacement may overwrite it.
    static func hasUnreadableStoredValue(
        defaults: UserDefaults = .standard
    ) -> Bool {
        defaults.object(forKey: defaultsKey) != nil
            && StoredJSON.load(
                [DayStyle].self, key: defaultsKey,
                defaults: defaults) == nil
    }

    static func loadAll(
        defaults: UserDefaults = .standard
    ) -> [DayStyle] {
        let stored = StoredJSON.load(
            [DayStyle].self, key: defaultsKey,
            defaults: defaults) ?? []
        return normalised(stored)
    }

    static func activeStyles(
        defaults: UserDefaults = .standard
    ) -> [DayStyle] {
        loadAll(defaults: defaults).filter { !$0.isDeleted }
    }

    static func style(
        id: String, defaults: UserDefaults = .standard
    ) -> DayStyle? {
        loadAll(defaults: defaults).first { $0.id == id }
    }

    static func saveAll(
        _ styles: [DayStyle],
        defaults: UserDefaults = .standard,
        replacingUnreadableStoredValue: Bool = false
    ) {
        guard replacingUnreadableStoredValue
                || !hasUnreadableStoredValue(
                    defaults: defaults)
        else { return }
        StoredJSON.save(
            normalised(styles), key: defaultsKey,
            defaults: defaults)
    }

    /// Logical deletion: the record stays, the choices lose
    /// it. Built-in styles are never deleted.
    static func softDelete(
        id: String, defaults: UserDefaults = .standard
    ) {
        var styles = loadAll(defaults: defaults)
        guard let index = styles.firstIndex(
            where: { $0.id == id && !$0.isBuiltIn })
        else { return }
        styles[index].isDeleted = true
        saveAll(styles, defaults: defaults)
    }

    /// 通常の日 and 休みの日 always come first, are never
    /// deleted, and keep their fixed name, colour and mark:
    /// only the rest day's calendar destination and event
    /// title are read back from a stored record. Duplicate
    /// ids keep the first record. When no list is stored
    /// yet, the rest day inherits the older
    /// holiday-calendar settings as they stand.
    private static func normalised(
        _ stored: [DayStyle]
    ) -> [DayStyle] {
        var seen: Set<String> = []
        var custom: [DayStyle] = []
        let normal = DayStyle.normal
        var rest = DayStyle.rest
        for style in stored where !style.id.isEmpty
            && seen.insert(style.id).inserted {
            switch style.id {
            case "normal":
                break
            case "rest":
                rest.calendarDestinationID =
                    style.calendarDestinationID
                rest.calendarDestinationName =
                    style.calendarDestinationName
                rest.eventTitle = style.eventTitle
            default: custom.append(style)
            }
        }
        if stored.isEmpty {
            rest.calendarDestinationID = AppSettings.string(
                .holidayCalendarID)
            rest.calendarDestinationName = AppSettings.string(
                .holidayCalendarName)
            let title = AppSettings.string(
                .holidayCalendarEventTitle)
            if !title.isEmpty { rest.eventTitle = title }
        }
        return [normal, rest] + custom
    }
}

/// Which 過ごし方 a day counts as, by style id. Without a
/// registered period, Saturdays, Sundays and Japanese
/// national holidays are 休みの日; other weekdays are
/// 通常の日. The stored form stays the single id string
/// ("normal" / "rest" / a custom id), so periods, rules
/// and backups saved before custom styles existed read
/// back unchanged.
struct DayKind: Codable, CaseIterable, Identifiable,
                Equatable, Hashable {
    var rawValue: String

    init(rawValue: String) { self.rawValue = rawValue }
    init(styleID: String) { self.rawValue = styleID }

    static let normal = DayKind(rawValue: "normal")
    static let rest = DayKind(rawValue: "rest")

    var id: String { rawValue }
    var style: DayStyle? { DayStyleStore.style(id: rawValue) }

    /// The registered name. A kind whose definition
    /// cannot be found (a period restored without its
    /// style list, for example) reads as the plain
    /// 「過ごし方」, never as 通常の日: the day is not a
    /// normal day, only its name is unknown. The stored
    /// id and the judgement do not change.
    var label: String {
        style?.name ?? "過ごし方"
    }

    /// The styles offered as choices: logical deletions are
    /// out, everything else in registration order.
    static var allCases: [DayKind] {
        DayStyleStore.activeStyles().map {
            DayKind(styleID: $0.id)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        rawValue = try container.decode(String.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// A user-registered span of days forced to one `DayKind`, e.g. the
/// year-end break. Dates are stored as local "yyyy-MM-dd" keys so the
/// span never shifts with time zones or the logical-day boundary.
struct DayPeriodOverride: Identifiable, Codable, Equatable {
    var id: UUID
    var startDayKey: String
    var endDayKey: String
    var kind: DayKind

    init(id: UUID = UUID(), startDay: Date, endDay: Date, kind: DayKind) {
        self.id = id
        let start = Calendar.current.startOfDay(for: startDay)
        let end = Calendar.current.startOfDay(for: endDay)
        self.startDayKey = DayTypeCalendar.dayKey(for: min(start, end))
        self.endDayKey = DayTypeCalendar.dayKey(for: max(start, end))
        self.kind = kind
    }

    init(id: UUID, startDayKey: String, endDayKey: String, kind: DayKind) {
        self.id = id
        self.startDayKey = min(startDayKey, endDayKey)
        self.endDayKey = max(startDayKey, endDayKey)
        self.kind = kind
    }

    var startDay: Date? { DayTypeCalendar.date(forDayKey: startDayKey) }
    var endDay: Date? { DayTypeCalendar.date(forDayKey: endDayKey) }

    func contains(dayKey: String) -> Bool {
        startDayKey <= dayKey && dayKey <= endDayKey
    }

    func overlaps(_ other: DayPeriodOverride) -> Bool {
        startDayKey <= other.endDayKey && other.startDayKey <= endDayKey
    }
}

// In an extension so the explicit initializers stay as they are;
// `encode(to:)` remains synthesized.
extension DayPeriodOverride {
    /// Tolerant decoding: a missing or mistyped field falls back
    /// to that field's initial value only. Empty start/end keys
    /// match no day, so a broken period is inert instead of
    /// forcing a kind onto real days; the start/end order is
    /// normalised the same way as the explicit initializer.
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        enum CodingKeys: String, CodingKey {
            case id, startDayKey, endDayKey, kind
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.tolerant(
            UUID.self, forKey: .id,
            default: UUID(), label: "通常の日／休みの日の期間のID")
        let decodedStart = container.tolerant(
            String.self, forKey: .startDayKey,
            default: "", label: "通常の日／休みの日の期間の開始日")
        let decodedEnd = container.tolerant(
            String.self, forKey: .endDayKey,
            default: "", label: "通常の日／休みの日の期間の終了日")
        if decodedStart.isEmpty || decodedEnd.isEmpty {
            // One side missing: keep the period inert rather
            // than letting an empty start match every past day.
            startDayKey = ""
            endDayKey = ""
        } else {
            startDayKey = min(decodedStart, decodedEnd)
            endDayKey = max(decodedStart, decodedEnd)
        }
        kind = container.tolerant(
            DayKind.self, forKey: .kind,
            default: .rest, label: "通常の日／休みの日の期間の種類")
    }
}

/// The unified way of choosing which days something applies to, shared
/// by badge/target tags and task repeats: every day, weekdays
/// (Mon-Fri, holidays included), weekends (Sat/Sun), specific
/// weekdays, one named 過ごし方 (通常の日 and 休みの日 included,
/// through `DaySelection.styleID`), or linked to the すべて
/// tag's selection (tags only; すべて itself cannot link to
/// itself). `normalDays` / `restDays` are the older dedicated
/// kinds, kept only so a value saved by an older version (or an
/// older backup) still decodes; reading one converts it to
/// `.dayStyle` naming 通常の日 / 休みの日, so nothing new is
/// ever stored in the dedicated form.
enum DaySelectionKind: String, Codable, CaseIterable, Identifiable, Equatable {
    case daily
    case normalDays
    case restDays
    case weekdays
    case weekends
    case weekly
    case linkedToAll
    case dayStyle

    var id: String { rawValue }

    var label: String {
        switch self {
        case .daily: return "毎日"
        case .normalDays: return "通常の日"
        case .restDays: return "休みの日"
        case .weekdays: return "平日"
        case .weekends: return "土日"
        case .weekly: return "曜日指定"
        case .linkedToAll: return "すべてと連動"
        case .dayStyle: return "過ごし方"
        }
    }
}

struct DaySelection: Codable, Equatable {
    var kind: DaySelectionKind
    /// Calendar weekday values (1 = Sunday ... 7 = Saturday), only
    /// used by `.weekly`. Kept for the other kinds so switching back
    /// to 曜日指定 restores the previous choice.
    var weekdays: [Int]
    /// Whether this tag counts as a target at all. This is
    /// separate from `kind`: turning it off keeps the chosen
    /// target days, and turning it back on reuses them.
    var isTargetEnabled: Bool
    /// The chosen 過ごし方, only used by `.dayStyle`. Kept
    /// for the other kinds so switching back restores it.
    var styleID: String?

    init(kind: DaySelectionKind, weekdays: [Int] = [],
         isTargetEnabled: Bool = true,
         styleID: String? = nil) {
        self.kind = kind
        self.weekdays = Array(Set(weekdays.filter { (1...7).contains($0) })).sorted()
        self.isTargetEnabled = isTargetEnabled
        self.styleID = styleID
        normalizeUnifiedDayStyle()
    }

    /// The one conversion from the older dedicated
    /// 通常の日 / 休みの日 kinds to the unified named-
    /// 過ごし方 form. The weekdays and the on/off switch
    /// stay as they are, and the days matched do not
    /// change. A style id kept from an earlier choice is
    /// replaced: the dedicated kind already said which
    /// style it meant.
    mutating func normalizeUnifiedDayStyle() {
        switch kind {
        case .normalDays:
            kind = .dayStyle
            styleID = DayKind.normal.rawValue
        case .restDays:
            kind = .dayStyle
            styleID = DayKind.rest.rawValue
        default:
            break
        }
    }

    /// The selection equivalent to an existing weekday set, so settings
    /// saved before day selections existed keep their exact meaning:
    /// Mon-Fri stays 平日 (holidays included), Sat/Sun stays 土日, and
    /// anything else stays 曜日指定 with the same weekdays.
    init(legacyWeekdays weekdays: Set<Int>) {
        let days = weekdays.filter { (1...7).contains($0) }
        switch days {
        case Set(1...7):
            self.init(kind: .daily, weekdays: Array(days))
        case Set(2...6):
            self.init(kind: .weekdays, weekdays: Array(days))
        case Set([1, 7]):
            self.init(kind: .weekends, weekdays: Array(days))
        default:
            // The old weekday-only form had no separate
            // on/off switch: no weekdays meant 対象なし.
            self.init(kind: .weekly, weekdays: Array(days),
                      isTargetEnabled: !days.isEmpty)
        }
    }

    var label: String {
        if kind == .dayStyle {
            return styleID.flatMap {
                DayStyleStore.style(id: $0)?.name
            } ?? kind.label
        }
        guard kind == .weekly else { return kind.label }
        let names = weekdays.sorted().map { ["日", "月", "火", "水", "木", "金", "土"][$0 - 1] }
        return names.isEmpty ? "曜日指定（曜日なし）" : names.joined(separator: "・")
    }

    /// Weekdays the chosen target days cover on a plain week,
    /// regardless of the on/off switch. Used to keep the
    /// legacy weekday settings in step for older backups/readers
    /// and to preserve the covered weekdays while switched off.
    /// 通常の日 / 休みの日 have no fixed weekdays; Mon-Fri / Sat-Sun is
    /// the closest legacy approximation.
    var legacyWeekdays: Set<Int> {
        switch kind {
        case .daily: return Set(1...7)
        case .normalDays, .weekdays: return Set(2...6)
        case .restDays, .weekends: return Set([1, 7])
        case .weekly: return Set(weekdays)
        case .dayStyle:
            // 通常の日 / 休みの日 keep the same legacy
            // approximation their dedicated kinds had, so
            // converting them does not change the legacy
            // weekday view. An added style covers no
            // fixed weekdays.
            switch styleID {
            case DayKind.normal.rawValue: return Set(2...6)
            case DayKind.rest.rawValue: return Set([1, 7])
            default: return []
            }
        // Resolved against the すべて selection by the
        // dictionary helpers below; alone it covers no
        // fixed weekdays.
        case .linkedToAll: return []
        }
    }

    func matches(_ day: Date, overrides: [DayPeriodOverride]) -> Bool {
        guard isTargetEnabled else { return false }
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: day)
        switch kind {
        case .daily:
            return true
        case .normalDays:
            return DayTypeCalendar.kind(for: day, overrides: overrides) == .normal
        case .restDays:
            return DayTypeCalendar.kind(for: day, overrides: overrides) == .rest
        case .weekdays:
            return (2...6).contains(weekday)
        case .weekends:
            return weekday == 1 || weekday == 7
        case .weekly:
            return weekdays.contains(weekday)
        case .dayStyle:
            guard let styleID else { return false }
            return DayTypeCalendar.kind(
                for: day, overrides: overrides)
                == DayKind(styleID: styleID)
        case .linkedToAll:
            // Only meaningful inside a tag-selection
            // dictionary, which resolves it to the すべて
            // selection; alone it matches no day rather
            // than every day.
            return false
        }
    }
}

/// The tags counting as targets on one day. `includedTags`
/// may contain すべて, meaning every tag counts unless that
/// tag's own switch is off (`excludedTags`); a plain set of
/// included tags could not express that exception, so badge,
/// progress, all-done, notifications and the widget / Watch
/// snapshots all judge through this one scope.
struct BadgeTargetScope: Equatable {
    var includedTags: Set<String> = []
    var excludedTags: Set<String> = []

    var isEmpty: Bool { includedTags.isEmpty }

    func includes(tag: String) -> Bool {
        if excludedTags.contains(tag) { return false }
        return includedTags.contains("すべて")
            || includedTags.contains(tag)
    }

    /// A site counts when any of its tags counts; an untagged
    /// site counts through the なし entry (or すべて, unless
    /// なし itself is switched off).
    func includes(tags: [String]) -> Bool {
        if tags.isEmpty { return includes(tag: "なし") }
        return tags.contains { includes(tag: $0) }
    }
}

extension Dictionary where Key == String, Value == DaySelection {
    /// The selection a tag actually follows: a すべてと連動
    /// tag follows the すべて selection as it stands now,
    /// so changing すべて changes every linked tag with it.
    /// すべて itself never links (a stored link there, from
    /// a broken backup, counts as no selection), and a
    /// linked tag with no すべて selection follows nothing.
    func effectiveSelection(for tag: String) -> DaySelection? {
        guard let selection = self[tag] else { return nil }
        guard selection.kind == .linkedToAll else {
            return selection
        }
        guard tag != "すべて",
              let all = self["すべて"],
              all.kind != .linkedToAll else { return nil }
        return all
    }

    /// Whether the tag's own switch is on and, for a linked
    /// tag, the すべて switch it follows is on too.
    func isTargetEnabled(for tag: String) -> Bool {
        guard let selection = self[tag],
              selection.isTargetEnabled else { return false }
        if selection.kind == .linkedToAll {
            return self["すべて"]?.isTargetEnabled == true
        }
        return true
    }

    /// The one target judgement for `day`, linked tags and
    /// switched-off exceptions included.
    func targetScope(
        on day: Date, overrides: [DayPeriodOverride]
    ) -> BadgeTargetScope {
        BadgeTargetScope(
            includedTags: Set(keys.filter { tag in
                self[tag]?.isTargetEnabled == true
                    && effectiveSelection(for: tag)?
                        .matches(day, overrides: overrides) == true
            }),
            excludedTags: Set(keys.filter {
                self[$0]?.isTargetEnabled == false
            }))
    }

    /// The legacy weekday-only view of these selections, for
    /// older backups/readers. A switched-off tag covers no
    /// weekdays. When すべて is on but some tag is switched
    /// off, すべて is expanded over the known tags instead,
    /// so the old union judgement cannot pull a switched-off
    /// tag back in through すべて.
    func legacyWeekdaysByTag(
        knownTags: Set<String> = []
    ) -> [String: Set<Int>] {
        func coveredWeekdays(for tag: String) -> Set<Int> {
            guard self[tag]?.isTargetEnabled == true,
                  let effective = effectiveSelection(for: tag),
                  effective.isTargetEnabled else { return [] }
            return effective.legacyWeekdays
        }
        let excluded = Set(keys.filter {
            self[$0]?.isTargetEnabled == false
        })
        guard let all = self["すべて"], all.isTargetEnabled,
              !excluded.isEmpty else {
            // Inside this Dictionary extension, plain
            // `Dictionary(...)` would mean Dictionary<String,
            // DaySelection>; spell out the legacy value type.
            return [String: Set<Int>](
                uniqueKeysWithValues: keys.map {
                    ($0, coveredWeekdays(for: $0))
                })
        }
        var result: [String: Set<Int>] = [:]
        for tag in knownTags.union(keys) {
            if tag == "すべて" || excluded.contains(tag) {
                result[tag] = []
            } else if self[tag] != nil {
                result[tag] = coveredWeekdays(for: tag)
                    .union(all.legacyWeekdays)
            } else {
                result[tag] = all.legacyWeekdays
            }
        }
        return result
    }
}

// In an extension so the explicit initializers stay as they are;
// `encode(to:)` remains synthesized.
extension DaySelection {
    /// Tolerant decoding: a missing or mistyped field falls back
    /// to that field's initial value only. The kind fallback is
    /// 曜日指定 with no weekdays — the same selection the app
    /// uses for a tag with no registered selection — so a broken
    /// selection matches no day instead of every day. Weekdays
    /// are normalised the same way as the explicit initializer.
    /// Backups from before the separate on/off switch have no
    /// `isTargetEnabled`; there, 曜日指定 with no weekdays was
    /// how 対象なし was stored, so it reads back as off and
    /// every other selection as on.
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        enum CodingKeys: String, CodingKey {
            case kind, weekdays, isTargetEnabled, styleID
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = container.tolerant(
            DaySelectionKind.self, forKey: .kind,
            default: .weekly, label: "対象日の種類")
        weekdays = Array(Set(container.tolerantIntArray(
            forKey: .weekdays, label: "対象日の曜日",
            range: 1...7))).sorted()
        isTargetEnabled = container.tolerantOptional(
            Bool.self, forKey: .isTargetEnabled,
            label: "対象にするかどうか")
            ?? !(kind == .weekly && weekdays.isEmpty)
        styleID = container.tolerantOptional(
            String.self, forKey: .styleID,
            label: "過ごし方", recordMissing: false)
        // An older save or backup naming 通常の日 /
        // 休みの日 by its dedicated kind reads as the
        // unified named-過ごし方 form, with the same
        // meaning; the next save writes that form.
        normalizeUnifiedDayStyle()
    }
}

/// Storage for the registered day periods. The main app owns
/// editing and registers SQLite-backed handlers at launch;
/// extensions never open the database and simply have no
/// handler. The legacy defaults value is read only before
/// migration has run, so an old install is not shown as empty.
enum DayPeriodStore {
    static let defaultsKey = "pocketLink.dayPeriodOverrides"
    nonisolated(unsafe) static var loadHandler: (() -> [DayPeriodOverride])?
    nonisolated(unsafe) static var saveHandler: (([DayPeriodOverride]) -> Void)?

    /// Empty day keys match no day; such inert periods are
    /// dropped at this boundary instead of being stored.
    private static func usable(
        _ periods: [DayPeriodOverride]
    ) -> [DayPeriodOverride] {
        periods.filter {
            !$0.startDayKey.isEmpty && !$0.endDayKey.isEmpty
                && $0.startDayKey <= $0.endDayKey
        }
    }

    static func load(defaults: UserDefaults = .standard) -> [DayPeriodOverride] {
        if let loadHandler {
            return usable(loadHandler())
                .sorted { $0.startDayKey < $1.startDayKey }
        }
        guard let decoded = StoredJSON.load(
            [DayPeriodOverride].self, key: defaultsKey,
            defaults: defaults) else {
            return []
        }
        return usable(decoded).sorted { $0.startDayKey < $1.startDayKey }
    }

    static func save(
        _ periods: [DayPeriodOverride],
        defaults: UserDefaults = .standard,
        replacingUnreadableStoredValue: Bool = false
    ) {
        let sorted = usable(periods)
            .sorted { $0.startDayKey < $1.startDayKey }
        if let saveHandler {
            // The database write preserves a stored
            // period row it cannot read.
            saveHandler(sorted)
            return
        }
        // The legacy stored list is user-registered
        // spans: a list that cannot be read back
        // (and so loaded as empty) is not
        // overwritten by an ordinary save.
        guard replacingUnreadableStoredValue
                || defaults.object(forKey: defaultsKey) == nil
                || StoredJSON.load(
                    [DayPeriodOverride].self,
                    key: defaultsKey,
                    defaults: defaults) != nil
        else { return }
        StoredJSON.save(sorted, key: defaultsKey, defaults: defaults)
    }
}

/// Offline Japanese national-holiday calculation (国民の祝日), including
/// 振替休日 and 国民の休日. Follows the current law; the one-off
/// 2019 imperial-transition holidays and the 2020/2021 Olympic shifts
/// are included so past calendar months also read correctly.
enum DayTypeCalendar {
    static func dayKey(for day: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d",
                      components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    static func date(forDayKey key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// The effective kind of a day: a registered period wins, then
    /// Saturdays, Sundays and national holidays are days off.
    static func kind(for day: Date, overrides: [DayPeriodOverride]) -> DayKind {
        let key = dayKey(for: day)
        if let period = overrides.last(where: { $0.contains(dayKey: key) }) {
            return period.kind
        }
        let weekday = Calendar.current.component(.weekday, from: day)
        if weekday == 1 || weekday == 7 || isJapaneseHoliday(day) {
            return .rest
        }
        return .normal
    }

    static func isJapaneseHoliday(_ day: Date) -> Bool {
        let calendar = Calendar.current
        let year = calendar.component(.year, from: day)
        return holidayDayKeys(year: year).contains(dayKey(for: day))
    }

    /// All holiday day keys of a year, including substitute and
    /// citizen's holidays. Cached per year; the calculation is small
    /// but scheduling checks ask about many days.
    private static var cache: [Int: Set<String>] = [:]
    private static let cacheLock = NSLock()

    static func holidayDayKeys(year: Int) -> Set<String> {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let cached = cache[year] { return cached }
        let computed = computeHolidayDayKeys(year: year)
        cache[year] = computed
        return computed
    }

    private static func computeHolidayDayKeys(year: Int) -> Set<String> {
        let calendar = Calendar.current
        func date(_ month: Int, _ day: Int) -> Date? {
            calendar.date(from: DateComponents(year: year, month: month, day: day))
        }
        func nthMonday(_ month: Int, _ nth: Int) -> Date? {
            guard let first = date(month, 1) else { return nil }
            let weekday = calendar.component(.weekday, from: first)
            let offsetToMonday = (9 - weekday) % 7
            return calendar.date(byAdding: .day, value: offsetToMonday + (nth - 1) * 7, to: first)
        }

        var holidays: [Date] = []
        func add(_ day: Date?) { if let day { holidays.append(calendar.startOfDay(for: day)) } }

        add(date(1, 1))                    // 元日
        add(nthMonday(1, 2))               // 成人の日
        add(date(2, 11))                   // 建国記念の日
        if year >= 2020 { add(date(2, 23)) } // 天皇誕生日 (2019 had none)
        add(date(3, vernalEquinoxDay(year: year)))   // 春分の日
        add(date(4, 29))                   // 昭和の日
        if year == 2019 { add(date(5, 1)) }          // 即位の日
        add(date(5, 3))                    // 憲法記念日
        add(date(5, 4))                    // みどりの日
        add(date(5, 5))                    // こどもの日
        switch year {                      // 海の日
        case 2020: add(date(7, 23))
        case 2021: add(date(7, 22))
        default: add(nthMonday(7, 3))
        }
        switch year {                      // スポーツの日 (体育の日 before 2020)
        case 2020: add(date(7, 24))
        case 2021: add(date(7, 23))
        default: add(nthMonday(10, 2))
        }
        switch year {                      // 山の日
        case 2020: add(date(8, 10))
        case 2021: add(date(8, 8))
        default: add(date(8, 11))
        }
        add(nthMonday(9, 3))               // 敬老の日
        add(date(9, autumnalEquinoxDay(year: year))) // 秋分の日
        if year == 2019 { add(date(10, 22)) }        // 即位礼正殿の儀
        add(date(11, 3))                   // 文化の日
        add(date(11, 23))                  // 勤労感謝の日

        var keys = Set(holidays.map { dayKey(for: $0) })

        // 国民の休日: a day sandwiched between two holidays becomes a
        // holiday too (unless it is a Sunday).
        for holiday in holidays {
            guard let middle = calendar.date(byAdding: .day, value: 1, to: holiday),
                  let after = calendar.date(byAdding: .day, value: 2, to: holiday),
                  keys.contains(dayKey(for: after)),
                  !keys.contains(dayKey(for: middle)),
                  calendar.component(.weekday, from: middle) != 1 else { continue }
            keys.insert(dayKey(for: middle))
        }

        // 振替休日: a holiday falling on Sunday moves to the next day
        // that is not itself a holiday.
        for holiday in holidays where calendar.component(.weekday, from: holiday) == 1 {
            var substitute = holiday
            repeat {
                guard let next = calendar.date(byAdding: .day, value: 1, to: substitute) else { break }
                substitute = next
            } while keys.contains(dayKey(for: substitute))
            keys.insert(dayKey(for: substitute))
        }

        return keys
    }

    /// Standard approximation for the March equinox day, valid for
    /// 1980-2099.
    private static func vernalEquinoxDay(year: Int) -> Int {
        let base = 20.8431 + 0.242194 * Double(year - 1980)
        return Int(base) - (year - 1980) / 4
    }

    /// Standard approximation for the September equinox day, valid for
    /// 1980-2099.
    private static func autumnalEquinoxDay(year: Int) -> Int {
        let base = 23.2488 + 0.242194 * Double(year - 1980)
        return Int(base) - (year - 1980) / 4
    }
}

/// 過ごし方ごとの通知開始時刻: one optional start time per
/// 過ごし方 (DayKind). A kind with no entry is 「いつも通り」
/// (unfinished-item notifications start as their rules say);
/// a kind with an entry holds those notifications back until
/// that time on days of that kind. Only the unfinished-item
/// notifications are held: 時報, reminders, the signing-expiry
/// notice and the Pomodoro phase-end notice never read this.
///
/// The stored form is a JSON object from the kind's raw value
/// to minutes after midnight, defined once in AppSettings
/// (.dayKindNotificationStarts). Keeping it keyed by kind —
/// instead of one setting per kind — means a future
/// user-added 過ごし方 carries the same row without a new
/// setting. Nothing is registered automatically: an install
/// that never opens the row keeps the empty value, which is
/// 「いつも通り」 for every kind.
enum DayKindNotificationStartStore {
    /// Every kind that has a start time set. Kinds missing
    /// from the result are 「いつも通り」. Unknown kinds and
    /// out-of-range minutes in the stored value are dropped,
    /// so a broken value can only ever mean 「いつも通り」,
    /// never a wrong hold.
    static func load() -> [DayKind: Int] {
        parse(AppSettings.string(.dayKindNotificationStarts))
            ?? [:]
    }

    /// Parses the stored form. Nil means the value is not a
    /// readable map at all (the restore preview reports it
    /// as unreadable); an empty string is the initial value
    /// and parses to no entries.
    static func parse(_ raw: String) -> [DayKind: Int]? {
        if raw.isEmpty { return [:] }
        guard let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(
                [String: Int].self, from: data) else {
            return nil
        }
        var result: [DayKind: Int] = [:]
        for (key, minutes) in decoded {
            guard (0...1439).contains(minutes) else {
                return nil
            }
            // A kind this version does not know (a backup
            // from a version with user-added 過ごし方) is
            // left out of the judgement here; restore keeps
            // the stored value as written, so the entry is
            // not lost.
            if DayStyleStore.style(id: key) != nil {
                result[DayKind(rawValue: key)] = minutes
            }
        }
        return result
    }

    /// Sets one kind's start time; nil returns that kind to
    /// 「いつも通り」. Other entries — including kinds this
    /// version does not know — keep their values.
    static func set(minutes: Int?, for kind: DayKind) {
        let current = AppSettings.string(
            .dayKindNotificationStarts)
        // A stored map that cannot be read back
        // holds user-set start times this edit
        // cannot see: writing only this kind's
        // entry over it would drop the rest. Leave
        // the stored value as it is; the explicit
        // reset / restore entrances still replace it.
        guard current.isEmpty || parse(current) != nil
        else { return }
        var byKey: [String: Int] = [:]
        if let data = current.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(
            [String: Int].self, from: data) {
            byKey = decoded.filter {
                (0...1439).contains($0.value)
            }
        }
        if let minutes, (0...1439).contains(minutes) {
            byKey[kind.rawValue] = minutes
        } else {
            byKey[kind.rawValue] = nil
        }
        let raw: String
        if byKey.isEmpty {
            raw = ""
        } else {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            raw = (try? encoder.encode(byKey))
                .flatMap { String(data: $0, encoding: .utf8) }
                ?? ""
        }
        AppSettings.set(.string(raw),
                        for: .dayKindNotificationStarts)
    }

    /// Every kind back to 「いつも通り」 (設定の初期化 and a
    /// restore whose file does not carry the setting).
    static func reset() {
        AppSettings.set(
            .string(AppSettings.resetString(
                .dayKindNotificationStarts)),
            for: .dayKindNotificationStarts)
    }

    /// Applies a restored stored value as written; a missing
    /// or unreadable value means 「いつも通り」 for every kind,
    /// which is how a backup from before this setting
    /// restores.
    static func restore(raw: String?) {
        guard let raw, parse(raw) != nil else {
            reset()
            return
        }
        AppSettings.set(.string(raw),
                        for: .dayKindNotificationStarts)
    }

    /// The moment before which unfinished-item notifications
    /// for `logicalDay` must not ring, or nil when that day
    /// is 「いつも通り」. The kind is judged on the logical
    /// day, so before 日替わり時刻 the previous day's kind
    /// still applies — the same judgement 時報 makes. A start
    /// time earlier than 日替わり時刻 is already past when
    /// the logical day begins, so it holds nothing back:
    /// that is 「いつも通り」 in effect, not a hold until the
    /// small hours at the logical day's end.
    static func floorDate(
        logicalDay: Date,
        overrides: [DayPeriodOverride],
        boundary: DayBoundary,
        starts: [DayKind: Int]
    ) -> Date? {
        let kind = DayTypeCalendar.kind(
            for: logicalDay, overrides: overrides)
        guard let minutes = starts[kind],
              minutes >= boundary.minutes else {
            return nil
        }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: logicalDay)
        return calendar.date(
            byAdding: .minute, value: minutes, to: start)
    }

    /// A chain's effective start: its own start, held back
    /// to the day's floor when the floor is later. The two
    /// times are never added together; the later one wins.
    static func delayedStart(
        _ start: Date,
        logicalDay: Date,
        overrides: [DayPeriodOverride],
        boundary: DayBoundary,
        starts: [DayKind: Int]
    ) -> Date {
        guard let floor = floorDate(
            logicalDay: logicalDay, overrides: overrides,
            boundary: boundary, starts: starts) else {
            return start
        }
        return max(start, floor)
    }
}
