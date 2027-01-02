import SwiftUI
import UIKit
import UserNotifications

/// Remaining-item notifications.
///
/// The scheduler deliberately reserves only a bounded, near-term set of
/// local notifications. iOS keeps at most 64 pending requests per app and
/// does not run app code when a notification is delivered while the app is
/// closed, so ContentView replenishes the reservations whenever it can
/// observe a relevant state change.
enum RemainingNotificationScope: String, Codable, CaseIterable, Identifiable {
    case allRemaining
    case todayTarget

    var id: String { rawValue }
    var label: String {
        switch self {
        case .allRemaining: return "残り全部"
        case .todayTarget: return "今日の対象だけ"
        }
    }
}

/// Which kind of day a rule applies to. `unspecified` is the
/// pre-existing behaviour (every day) and the default, so rules
/// saved by older versions and older backups decode as
/// unspecified and keep notifying exactly as before. Every
/// named 過ごし方 -- 通常の日, 休みの日 and any the user added
/// -- is held the same way, as "style:<style id>", and judged
/// by the logical day the notification chain belongs to,
/// through the shared `DayTypeCalendar` (registered periods,
/// then Japanese holidays, then weekday) -- the same judgement
/// the tag target days use, never a second weekday/holiday
/// table. The older dedicated values "normalOnly" / "restOnly"
/// still decode, as the unified form naming 通常の日 /
/// 休みの日, so an older save or backup keeps its exact
/// meaning and the next save writes the unified form. A value
/// in neither form is kept as read and matches no day, never
/// quietly moved to another target.
struct RemainingNotificationTargetDay: Codable, CaseIterable,
    Identifiable, Equatable, Hashable {
    var rawValue: String

    init(rawValue: String) {
        switch rawValue {
        case "normalOnly":
            self.rawValue = "style:\(DayKind.normal.rawValue)"
        case "restOnly":
            self.rawValue = "style:\(DayKind.rest.rawValue)"
        default:
            self.rawValue = rawValue
        }
    }

    static let unspecified = RemainingNotificationTargetDay(
        rawValue: "unspecified")
    /// 通常の日だけ / 休みの日だけ, in the same unified
    /// form as every added style.
    static let normalOnly = style(DayKind.normal.rawValue)
    static let restOnly = style(DayKind.rest.rawValue)

    static func style(_ id: String)
        -> RemainingNotificationTargetDay {
        RemainingNotificationTargetDay(rawValue: "style:\(id)")
    }

    var styleID: String? {
        rawValue.hasPrefix("style:")
            ? String(rawValue.dropFirst("style:".count))
            : nil
    }

    var id: String { rawValue }

    /// 指定なし, then every active 過ごし方 in registration
    /// order, 通常の日 and 休みの日 included in the same
    /// form as the added styles.
    static var allCases: [RemainingNotificationTargetDay] {
        [.unspecified] + DayStyleStore.activeStyles().map {
            .style($0.id)
        }
    }

    /// The choices an editor offers for `current`: the
    /// active choices, plus the current one itself when it
    /// is no longer among them (its 過ごし方 was deleted, or
    /// the value is one this version does not know), so
    /// opening the editor shows the current setting and
    /// saving without touching it changes nothing. The
    /// same shape the tag target setting uses.
    static func editorCases(
        current: RemainingNotificationTargetDay
    ) -> [RemainingNotificationTargetDay] {
        let cases = allCases
        return cases.contains(current) ? cases : cases + [current]
    }

    var label: String {
        if self == .unspecified { return "指定なし" }
        let name = styleID.flatMap {
            DayStyleStore.style(id: $0)?.name
        } ?? "過ごし方"
        return "\(name)だけ"
    }

    /// The editor's wording: a deleted 過ごし方 says so,
    /// so it is clear the rule cannot take effect until
    /// another style is chosen. List summaries keep the
    /// plain `label`, as before.
    var editorLabel: String {
        guard let styleID,
              let style = DayStyleStore.style(id: styleID),
              style.isDeleted else {
            return label
        }
        return "\(style.name)だけ（削除済み）"
    }

    func matches(_ kind: DayKind) -> Bool {
        if self == .unspecified { return true }
        guard let styleID else { return false }
        return kind == DayKind(styleID: styleID)
    }

    func matches(logicalDay: Date,
                 overrides: [DayPeriodOverride]) -> Bool {
        matches(DayTypeCalendar.kind(for: logicalDay,
                                     overrides: overrides))
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(rawValue: try container.decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

enum RemainingNotificationIntervalMode: String, Codable, CaseIterable, Identifiable {
    case fixed
    case additive

    var id: String { rawValue }
    var label: String {
        switch self {
        case .fixed: return "等間隔"
        case .additive: return "加算式"
        }
    }
}

enum RemainingNotificationStopMode: String, Codable, CaseIterable, Identifiable {
    case sameDay
    case untilStoppedOrCompleted

    var id: String { rawValue }
    var label: String {
        switch self {
        case .sameDay: return "当日中だけ"
        case .untilStoppedOrCompleted: return "止めるまで／完了するまで"
        }
    }
}

extension Optional where Wrapped == String {
    /// How a notification target stored as an optional
    /// tag reads: nil is 「全体」, a string is itself
    /// (「なし」 included). The one wording shared by a
    /// rule's 対象 and a 事前通知 combination, which
    /// store their target the same way.
    var remainingNotificationTargetLabel: String {
        self ?? "全体"
    }
}

/// One 事前通知 combination inside an individual
/// notification rule: targets matching `tag` also ring
/// once, `minutesBefore` before their start time. The
/// tag means exactly what the rule's own 対象 means,
/// and is stored the same way: nil is 「全体」 (every
/// target of this rule's individual notifications),
/// 「なし」 is targets carrying no tag, and any other
/// string is that tag, judged within this rule's
/// individual targets. Combinations saved before
/// 「全体」 and 「なし」 could be chosen hold a plain
/// tag string and read back unchanged; nothing is
/// converted and none is added automatically. The
/// choices are fixed (no free input); a stored value
/// outside them (a hand-edited backup) is kept as read
/// and ignored when generating, never dropped on read.
struct RemainingPreNotification: Codable, Equatable, Hashable {
    var tag: String?
    var minutesBefore: Int

    static let choices = [5, 10, 15, 30, 45, 60, 90, 120]

    var isValidChoice: Bool {
        Self.choices.contains(minutesBefore)
    }

    /// 「全体」 for nil, otherwise the tag itself
    /// (「なし」 included), as the rule's 対象 shows.
    var targetLabel: String {
        tag.remainingNotificationTargetLabel
    }

    /// Whether a target carrying `targetTags` (empty
    /// when it has no tag) matches this combination.
    /// The caller only asks about targets of the
    /// rule's individual notifications, so 「全体」
    /// matches all of them and a tag matches within
    /// them, never widening the rule's own 対象.
    func matches(targetTags: [String]) -> Bool {
        guard let tag else { return true }
        if tag == "なし" { return targetTags.isEmpty }
        return targetTags.contains(tag)
    }

    static func label(minutesBefore: Int) -> String {
        switch minutesBefore {
        case 60: return "1時間前"
        case 90: return "1時間30分前"
        case 120: return "2時間前"
        default: return "\(minutesBefore)分前"
        }
    }

    var label: String { Self.label(minutesBefore: minutesBefore) }
}

struct RemainingNotificationRule: Identifiable, Codable, Equatable {
    var id = UUID()
    /// Nil means the overall rule. A string is a tag rule; "なし" is the
    /// existing pseudo-tag for untagged sites.
    var tag: String?
    var isEnabled = true
    var hour = 20
    var minute = 0
    var scope: RemainingNotificationScope = .todayTarget
    var includeOptional = false
    /// Nil means notify once for each chain. Otherwise this is the repeat
    /// interval in minutes (5...1440).
    var intervalMinutes: Int?
    /// How the repeat interval grows. Optional so rules saved by older
    /// versions (and older backups) decode as fixed-interval.
    var intervalMode: RemainingNotificationIntervalMode? = nil
    /// Includes the first notification. Nil means no count limit.
    var maxCount: Int?
    /// End time for same-day rules, stored as minutes after midnight.
    var endTimeMinutes: Int?
    /// End date/time for until-stopped-or-completed rules.
    var endDate: Date?
    var stopMode: RemainingNotificationStopMode = .sameDay
    /// まとめ通知 (the remaining-items notification at this rule's
    /// time) and 個別通知 (start/completion timing chains) can be
    /// switched separately; the repeat interval stays shared.
    /// Both default on, which is the pre-7.32 behaviour, so rules
    /// saved by older versions decode as both on.
    var aggregateEnabled = true
    var individualEnabled = true
    /// Free-form note shown in the rule list, so several overall
    /// rules (for example まとめ-only at 20:00 and 個別-only all
    /// day) can be told apart. Empty means no memo; rules saved
    /// by older versions decode as empty.
    var memo = ""
    /// 対象の日: unspecified (every day, the default and the
    /// meaning of a missing value in older saves/backups),
    /// normal days only, or rest days only. Applies to both
    /// the まとめ and 個別 notifications of this rule.
    var targetDay: RemainingNotificationTargetDay = .unspecified
    /// 事前通知 combinations for this rule's individual
    /// notifications. Empty is off, and is the default:
    /// existing rules and the initial rules gain none
    /// automatically, and rules saved before this existed
    /// (and older backups) decode as empty.
    var preNotifications: [RemainingPreNotification] = []

    var targetLabel: String {
        tag.remainingNotificationTargetLabel
    }
    var timeText: String { String(format: "%d:%02d", hour, minute) }
    var bodyText: String {
        if let tag {
            return "\(tag)の残りがあります"
        }
        return "今日の残りがあります"
    }

    var summaryText: String { summaryText(isTask: false) }

    /// 「開始前：外出15分前・準備30分前」, smallest
    /// minutes first; nil when no combination is
    /// registered, so only rules with combinations show
    /// it in the list summary.
    var preNotificationSummary: String? {
        guard !preNotifications.isEmpty else { return nil }
        let parts = preNotifications
            .sorted {
                if $0.minutesBefore != $1.minutesBefore {
                    return $0.minutesBefore < $1.minutesBefore
                }
                return $0.targetLabel < $1.targetLabel
            }
            .map { "\($0.targetLabel)\($0.label)" }
        return "開始前：" + parts.joined(separator: "・")
    }

    /// For a task-tag rule the start time, scope and optional-site setting
    /// do not apply (each task starts at its own time), so they are left
    /// out of the summary. The same applies to a normal rule whose
    /// まとめ通知 is off: those fields only describe the aggregate
    /// notification. When every notification this rule could send is
    /// off, the repeat and ending settings are unused too, so only the
    /// off states are shown. Saved values are left untouched.
    func summaryText(isTask: Bool) -> String {
        // The target day is shown whenever it is set, even
        // when every notification is off: a duplicated rule
        // starts off, and without this a normal-day copy and
        // a rest-day copy would read identically in the list.
        // Unspecified adds nothing, as before.
        let dayParts: [String] = targetDay == .unspecified
            ? [] : [targetDay.label]
        let preParts = preNotificationSummary.map { [$0] } ?? []
        if isTask, !individualEnabled {
            return (dayParts + ["個別なし"] + preParts)
                .joined(separator: "・")
        }
        if !isTask, !aggregateEnabled, !individualEnabled {
            return (dayParts + ["まとめなし・個別なし"] + preParts)
                .joined(separator: "・")
        }
        var parts: [String] = dayParts
            + (!isTask && aggregateEnabled
                ? [timeText, scope.label]
                : [])
        if !isTask, aggregateEnabled, includeOptional {
            parts.append("任意サイト含む")
        }
        if let intervalMinutes {
            let intervalText = intervalMinutes >= 60 && intervalMinutes % 60 == 0
                ? "\(intervalMinutes / 60)時間おき"
                : "\(intervalMinutes)分おき"
            parts.append(effectiveIntervalMode == .additive
                ? "\(intervalText)・加算式"
                : intervalText)
        } else {
            parts.append("繰り返しなし")
        }
        if !isTask, !aggregateEnabled { parts.append("まとめなし") }
        if !individualEnabled { parts.append("個別なし") }
        parts.append(stopMode == .sameDay ? "当日中" : "止めるまで")
        if let maxCount { parts.append("最大\(maxCount)回") }
        if stopMode == .sameDay, let endTimeMinutes {
            parts.append(String(format: "%d:%02dまで", endTimeMinutes / 60, endTimeMinutes % 60))
        }
        if stopMode == .untilStoppedOrCompleted, let endDate {
            parts.append(endDate.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) + "まで")
        }
        parts += preParts
        return parts.joined(separator: "・")
    }

    var effectiveIntervalMode: RemainingNotificationIntervalMode {
        intervalMode ?? .fixed
    }

    /// The configured repeat interval in seconds, clamped to the
    /// supported 5 minutes...24 hours range.
    var repeatInterval: TimeInterval? {
        intervalMinutes.map { TimeInterval(max(5, min(1440, $0)) * 60) }
    }

    /// Date of the checkpoint with the given zero-based index in a
    /// chain whose first notification is at `start`. Fixed mode keeps
    /// every gap at the configured interval; additive mode grows the
    /// gaps by one interval each time (5 minutes, then 10, then 15,
    /// ...), so checkpoint offsets are 0, 5, 15, 30, ... minutes.
    func checkpointDate(start: Date, index: Int) -> Date? {
        guard let interval = repeatInterval, index >= 0 else { return nil }
        let offset: TimeInterval
        switch effectiveIntervalMode {
        case .fixed:
            offset = interval * TimeInterval(index)
        case .additive:
            offset = interval * TimeInterval(index) * TimeInterval(index + 1) / 2
        }
        return start.addingTimeInterval(offset)
    }

    /// Gap between the checkpoint with the given zero-based index and
    /// the next checkpoint.
    func gapAfterCheckpoint(index: Int) -> TimeInterval? {
        guard let interval = repeatInterval, index >= 0 else { return nil }
        switch effectiveIntervalMode {
        case .fixed:
            return interval
        case .additive:
            return interval * TimeInterval(index + 1)
        }
    }

    /// Date of checkpoint `index` (zero-based, counted from
    /// the chain start) after a snooze resumed the chain at
    /// `resumeDate`, where the resume notification itself is
    /// checkpoint `resumeIndex`. Gaps keep following the
    /// rule's interval mode and checkpoint count, so an
    /// additive chain does not restart its growing gaps;
    /// checkpoints that would have rung while snoozed are
    /// simply not in this sequence and do not consume the
    /// maximum count.
    func resumedCheckpointDate(
        resumeDate: Date, resumeIndex: Int, index: Int
    ) -> Date? {
        guard let interval = repeatInterval,
              resumeIndex >= 0, index >= resumeIndex else {
            return nil
        }
        let offset: TimeInterval
        switch effectiveIntervalMode {
        case .fixed:
            offset = interval * TimeInterval(index - resumeIndex)
        case .additive:
            offset = interval * TimeInterval(
                index * (index + 1)
                    - resumeIndex * (resumeIndex + 1)) / 2
        }
        return resumeDate.addingTimeInterval(offset)
    }

    /// Number of checkpoints at or before `date` in a chain starting
    /// at `start`. Zero when the chain has not started yet.
    func checkpointCount(start: Date, through date: Date) -> Int {
        guard start <= date else { return 0 }
        guard let interval = repeatInterval else { return 1 }
        let elapsed = date.timeIntervalSince(start)
        var lastIndex: Int
        switch effectiveIntervalMode {
        case .fixed:
            lastIndex = Int(elapsed / interval)
        case .additive:
            // Solve index * (index + 1) / 2 <= elapsed / interval.
            lastIndex = Int(((-1 + (1 + 8 * elapsed / interval).squareRoot()) / 2).rounded(.down))
        }
        // Correct any floating-point error at exact boundaries.
        while let next = checkpointDate(start: start, index: lastIndex + 1), next <= date {
            lastIndex += 1
        }
        while lastIndex > 0, let current = checkpointDate(start: start, index: lastIndex), current > date {
            lastIndex -= 1
        }
        return lastIndex + 1
    }

    static func == (lhs: RemainingNotificationRule, rhs: RemainingNotificationRule) -> Bool {
        lhs.id == rhs.id
            && lhs.tag == rhs.tag
            && lhs.isEnabled == rhs.isEnabled
            && lhs.hour == rhs.hour
            && lhs.minute == rhs.minute
            && lhs.scope == rhs.scope
            && lhs.includeOptional == rhs.includeOptional
            && lhs.intervalMinutes == rhs.intervalMinutes
            && lhs.effectiveIntervalMode == rhs.effectiveIntervalMode
            && lhs.maxCount == rhs.maxCount
            && lhs.endTimeMinutes == rhs.endTimeMinutes
            && lhs.endDate == rhs.endDate
            && lhs.stopMode == rhs.stopMode
            && lhs.aggregateEnabled == rhs.aggregateEnabled
            && lhs.individualEnabled == rhs.individualEnabled
            && lhs.memo == rhs.memo
            && lhs.targetDay == rhs.targetDay
            && lhs.preNotifications == rhs.preNotifications
    }
}

// In an extension so the memberwise initializer stays available;
// `encode(to:)` remains synthesized.
extension RemainingNotificationRule {
    /// Tolerant decoding: a missing or mistyped field falls back
    /// to that field's initial value only — the same defaults a
    /// new rule starts with, so a partly broken rule keeps
    /// notifying instead of dropping the whole settings decode.
    /// The optional fields are legitimately absent (nil tag is
    /// the overall rule, nil interval notifies once, and so on),
    /// so their absence is not recorded.
    init(from decoder: Decoder) throws {
        _ = decoder.decodeIssues
        enum CodingKeys: String, CodingKey {
            case id, tag, isEnabled, hour, minute, scope
            case includeOptional, intervalMinutes, intervalMode
            case maxCount, endTimeMinutes, endDate, stopMode
            case aggregateEnabled, individualEnabled, memo
            case targetDay, preNotifications
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.tolerant(
            UUID.self, forKey: .id,
            default: UUID(), label: "未完了通知ルールのID")
        tag = container.tolerantOptional(
            String.self, forKey: .tag,
            label: "未完了通知ルールのタグ")
        isEnabled = container.tolerant(
            Bool.self, forKey: .isEnabled,
            default: true, label: "未完了通知ルールの有効状態")
        hour = container.tolerantInt(
            forKey: .hour, default: 20,
            label: "未完了通知ルールの開始時", range: 0...23)
        minute = container.tolerantInt(
            forKey: .minute, default: 0,
            label: "未完了通知ルールの開始分", range: 0...59)
        scope = container.tolerant(
            RemainingNotificationScope.self, forKey: .scope,
            default: .todayTarget, label: "未完了通知ルールの範囲")
        includeOptional = container.tolerant(
            Bool.self, forKey: .includeOptional,
            default: false, label: "未完了通知ルールの任意サイト")
        intervalMinutes = container.tolerantOptionalInt(
            forKey: .intervalMinutes,
            label: "未完了通知ルールの繰り返し間隔",
            range: 5...1440)
        intervalMode = container.tolerantOptional(
            RemainingNotificationIntervalMode.self,
            forKey: .intervalMode,
            label: "未完了通知ルールの繰り返し方法")
        maxCount = container.tolerantOptionalInt(
            forKey: .maxCount,
            label: "未完了通知ルールの最大回数",
            range: 1...Int.max)
        endTimeMinutes = container.tolerantOptionalInt(
            forKey: .endTimeMinutes,
            label: "未完了通知ルールの終了時刻",
            range: 0...1439)
        endDate = container.tolerantOptional(
            Date.self, forKey: .endDate,
            label: "未完了通知ルールの終了日時")
        stopMode = container.tolerant(
            RemainingNotificationStopMode.self, forKey: .stopMode,
            default: .sameDay, label: "未完了通知ルールの止め方")
        aggregateEnabled = container.tolerant(
            Bool.self, forKey: .aggregateEnabled,
            default: true, label: "未完了通知ルールのまとめ通知")
        individualEnabled = container.tolerant(
            Bool.self, forKey: .individualEnabled,
            default: true, label: "未完了通知ルールの個別通知")
        memo = container.tolerant(
            String.self, forKey: .memo,
            default: "", label: "未完了通知ルールのメモ")
        // Missing in rules saved before 対象の日 existed
        // (and in older backups): unspecified, every day.
        // Optional decoding, so an older backup is not
        // reported as missing a field it never had.
        targetDay = container.tolerantOptional(
            RemainingNotificationTargetDay.self, forKey: .targetDay,
            label: "未完了通知ルールの過ごし方") ?? .unspecified
        // Missing in rules saved before 事前通知 existed
        // (and in older backups): no combinations, off.
        // Optional decoding, so an older backup is not
        // reported as missing a field it never had.
        preNotifications = container.tolerantOptionalArray(
            RemainingPreNotification.self,
            forKey: .preNotifications,
            label: "未完了通知ルールの事前通知") ?? []
    }
}

struct RemainingNotificationChainState: Codable, Equatable {
    var lastRemaining: Bool
    var lastObservedAt: Date
    var started: Bool
    var checksUsed: Int
    var revivalUsed: Bool
    var revivalStartAt: Date? = nil
}

/// One pressed 「あとで知らせる」: the pressed target's
/// repeats pause until `resumeAt`, the snooze notification
/// rings then, and repeats resume from there. Runtime
/// state like the stop records: it is not in a backup, and
/// a settings reset or replace-restore clears it with the
/// other runtime state. `desiredResumeAt` is the pressed
/// time plus the snooze setting; `resumeAt` is the later
/// of that and the day's 通知開始時刻, recomputed on every
/// rebuild so delaying the start time after pressing still
/// holds the snooze back. `checksUsedBeforeResume` counts
/// the notifications already counted before the resume
/// (the pressed one included); the resume notification
/// itself is the next count.
struct RemainingNotificationSnoozeState: Codable, Equatable {
    var ruleID: String
    var kind: String?
    var phase: String?
    var entryID: String?
    var entryIDs: [String] = []
    var occurrenceID: String?
    var definitionID: String? = nil
    var scheduledDay: Date? = nil
    var chainStart: Date
    var logicalDay: Date?
    var pressedAt: Date
    var desiredResumeAt: Date
    var resumeAt: Date
    var checksUsedBeforeResume: Int
    /// The pressed notification's userInfo, kept so the
    /// preserved-snooze eligibility judgement (target still
    /// remaining, rule still applying) runs unchanged for
    /// a state whose request already delivered or was
    /// dropped by the budget.
    var userInfo: [String: String] = [:]
}

struct RemainingNotificationSettings: Codable, Equatable {
    /// Legacy location of the notification master switch.
    /// The one current value lives in `NotificationMasterStore`
    /// and is read by remaining-item notifications, reminders
    /// and the Pomodoro phase-end notification alike; this
    /// field only carries the value found in settings saved
    /// by an older version until `load()` migrates it, and
    /// `save()` never writes it again.
    var masterEnabled: Bool?
    var snoozeMinutes: Int
    var rules: [RemainingNotificationRule]
    /// Same-day chains stopped from a notification, keyed by rule ID.
    /// The value is the chain-start time. A later day's chain is unaffected.
    var stoppedChains: [String: Double]
    /// Until-stopped rules stopped from a notification.
    var stoppedRuleIDs: [String]
    var didRequestFirstLaunchPermission: Bool
    /// Observation state for revival after remaining items return from
    /// zero. Optional so settings saved by older versions still decode.
    var chainStates: [String: RemainingNotificationChainState]? = nil
    /// Whether day rollover removes delivered notifications from
    /// before the current logical day. Optional so settings saved
    /// by older versions still decode; missing means off, which
    /// is also the initial value for every install.
    var clearYesterdayDeliveredNotifications: Bool? = nil
    /// Time signals （時報）, stored with the notification
    /// settings they are edited and rebuilt with. Optional
    /// so settings saved before the feature decode as no
    /// time signals; nothing is registered automatically
    /// for an existing install, a fresh install or a
    /// settings reset — the list starts empty and the user
    /// adds times.
    var storedTimeSignals: [TimeSignal]? = nil
    /// Pressed 「あとで知らせる」 pauses, keyed by target
    /// (see `RemainingNotificationActionHandler.snoozeKey`).
    /// Optional so settings saved by older versions decode
    /// as no pauses.
    var snoozeStates: [String: RemainingNotificationSnoozeState]? = nil

    var timeSignals: [TimeSignal] {
        get { storedTimeSignals ?? [] }
        set { storedTimeSignals = newValue }
    }

    var clearsYesterdayDeliveredNotifications: Bool {
        clearYesterdayDeliveredNotifications ?? false
    }

    static let storageKey = "pocketLink.remainingNotifications.v1"
    static let existedBeforeFeatureKey = "pocketLink.remainingNotifications.existedBeforeFeature"

    /// The master switch as every notification kind sees it.
    var effectiveMasterEnabled: Bool {
        NotificationMasterStore.currentValue()
            ?? masterEnabled ?? false
    }

    private static let masterMigrationLock = NSLock()
    private nonisolated(unsafe) static var masterMigrationChecked = false

    /// Moves the master switch out of settings saved by an
    /// older version into `NotificationMasterStore`, once.
    /// The settings-screen value wins over the old Pomodoro
    /// copy that used to be written under the same key, so
    /// the current 「通知」 toggle state is kept exactly.
    /// Entrances that read the switch without loading these
    /// settings (reminders) call this first.
    static func migrateMasterEnabledIfNeeded() {
        masterMigrationLock.lock()
        let checked = masterMigrationChecked
        masterMigrationLock.unlock()
        guard !checked else { return }
        _ = load()
    }

    private static func markMasterMigrationChecked() {
        masterMigrationLock.lock()
        masterMigrationChecked = true
        masterMigrationLock.unlock()
    }

    /// Whether a stored value exists but cannot be
    /// read back. The rules and time signals in it
    /// are user-made data: `load()` returning nil
    /// for it must not be treated as "nothing was
    /// saved", and no ordinary save may overwrite
    /// it with initial values built without seeing
    /// it. Only an explicit settings reset or a
    /// confirmed restore replacement may.
    static var hasUnreadableStoredValue: Bool {
        UserDefaults.standard.object(forKey: storageKey) != nil
            && StoredJSON.load(
                RemainingNotificationSettings.self,
                key: storageKey, defaults: .standard) == nil
    }

    static func load() -> RemainingNotificationSettings? {
        guard let decoded = StoredJSON.load(
            RemainingNotificationSettings.self, key: storageKey,
            defaults: .standard) else {
            return nil
        }
        if let legacy = decoded.masterEnabled {
            NotificationMasterStore.setValue(legacy)
            var migrated = decoded
            migrated.masterEnabled = nil
            migrated.save()
            markMasterMigrationChecked()
            return migrated
        }
        markMasterMigrationChecked()
        return decoded
    }

    func save(replacingUnreadableStoredValue: Bool = false) {
        // Never overwrite a stored value that cannot
        // be read back with one built without seeing
        // it, unless the caller is the explicit
        // reset / confirmed-restore replacement.
        guard replacingUnreadableStoredValue
                || !Self.hasUnreadableStoredValue
        else { return }
        // The master switch is not copied into these settings
        // any more; NotificationMasterStore holds the one value.
        var stored = self
        stored.masterEnabled = nil
        StoredJSON.save(
            stored, key: Self.storageKey, defaults: .standard)
        Self.markMasterMigrationChecked()
    }

    /// Records, before the rest of the app creates its first-launch data,
    /// whether this install already had app data when this feature arrived.
    /// Existing users must not have the new remaining notifications turned
    /// on for them; a genuinely new install gets the approved defaults.
    static func prepareExistingUserFlag() {
        let defaults = UserDefaults.standard
        guard defaults.data(forKey: storageKey) == nil,
              defaults.object(forKey: existedBeforeFeatureKey) == nil else { return }
        let oldKeys = [
            "pocketLink.items.v1",
            "pocketLink.seeded.v1",
            "pocketLink.categories.v1",
            "pocketLink.reminders.v1",
            "pocketLink.signingReminder.enabled",
            "pocketLink.displayMode"
        ]
        // Centre data lives in the database now and migration
        // deletes the old keys, so an existing install is also
        // recognised by the database / marker / any legacy data
        // still waiting to migrate. A genuinely new install has
        // none of these at this point (this runs before the
        // first database is created).
        let existed = oldKeys.contains {
                defaults.object(forKey: $0) != nil
            }
            || CoreDatabase.databaseExists
            || CoreDatabase.legacyDataExists
            || StartupGuard.markerExists
        defaults.set(existed, forKey: existedBeforeFeatureKey)
    }

    static var isFreshInstall: Bool {
        UserDefaults.standard.object(forKey: existedBeforeFeatureKey) as? Bool == false
    }

    /// The two default overall rules, in list order. The first is
    /// used for individual notifications from 5:00; the second is
    /// a single aggregate notification at 20:00. Existing settings
    /// are never replaced with these automatically: they are only
    /// created for a fresh install or a settings reset. An
    /// existing install without remaining-notification settings
    /// starts with no rules and registers them manually.
    static func defaultRules() -> [RemainingNotificationRule] {
        var individualRule = RemainingNotificationRule()
        individualRule.tag = nil
        individualRule.isEnabled = true
        individualRule.hour = 5
        individualRule.minute = 0
        individualRule.scope = .todayTarget
        individualRule.includeOptional = false
        individualRule.intervalMinutes = 10
        individualRule.intervalMode = .fixed
        individualRule.maxCount = nil
        individualRule.endTimeMinutes = nil
        individualRule.endDate = nil
        individualRule.stopMode = .sameDay
        individualRule.aggregateEnabled = false
        individualRule.individualEnabled = true
        individualRule.memo = "個別通知設定"

        var aggregateRule = RemainingNotificationRule()
        aggregateRule.tag = nil
        aggregateRule.isEnabled = true
        aggregateRule.hour = 20
        aggregateRule.minute = 0
        aggregateRule.scope = .todayTarget
        aggregateRule.includeOptional = false
        aggregateRule.intervalMinutes = nil
        aggregateRule.intervalMode = nil
        aggregateRule.maxCount = nil
        aggregateRule.endTimeMinutes = nil
        aggregateRule.endDate = nil
        aggregateRule.stopMode = .sameDay
        aggregateRule.aggregateEnabled = true
        aggregateRule.individualEnabled = false
        aggregateRule.memo = "まとめ通知（一回のみ）"

        return [individualRule, aggregateRule]
    }

    enum InitialPurpose {
        /// No saved settings on launch. Only a fresh install
        /// gets the default rules; an existing install starts
        /// with an empty rule list.
        case firstLaunch
        /// Settings reset: the default rules, enabled.
        case reset
        /// Replace-restore of a backup without
        /// remaining-notification settings: no default rules
        /// are registered.
        case restoreWithoutSettings
    }

    /// Initial settings. A fresh install and a settings reset get
    /// the default rules enabled with the master switch on. An
    /// existing install that has no remaining-notification
    /// settings yet, and a replace-restore without those
    /// settings, get no rules at all, so neither updating nor
    /// restoring registers defaults the user did not ask for;
    /// the master state follows the notifications already had.
    static func initial(
        purpose: InitialPurpose = .firstLaunch
    ) -> RemainingNotificationSettings {
        let usesDefaultRules: Bool
        switch purpose {
        case .firstLaunch:
            usesDefaultRules = isFreshInstall
        case .reset:
            usesDefaultRules = true
        case .restoreWithoutSettings:
            usesDefaultRules = false
        }

        let masterEnabled: Bool
        if usesDefaultRules {
            masterEnabled = true
        } else if purpose == .firstLaunch,
                  let stored = NotificationMasterStore.currentValue() {
            // No remaining-notification settings, but the old
            // Pomodoro copy of the switch exists: that is the
            // last state the toggle had, so keep it instead of
            // deriving a new one.
            masterEnabled = stored
        } else if AppSettings.bool(.signingEnabled) {
            masterEnabled = true
        } else if CoreDatabase.loadReminders()
            .contains(where: \.isEnabled) {
            masterEnabled = true
        } else {
            masterEnabled = false
        }

        return RemainingNotificationSettings(
            masterEnabled: masterEnabled,
            snoozeMinutes: 30,
            rules: usesDefaultRules ? defaultRules() : [],
            stoppedChains: [:],
            stoppedRuleIDs: [],
            didRequestFirstLaunchPermission: false,
            clearYesterdayDeliveredNotifications: false
        )
    }
}

/// Delivered-notification cleanup for day rollover. Only the
/// notification kinds that belong to a day are removed, and only
/// when they were delivered before the current logical day
/// started: today's delivered notifications stay, because the
/// scheduler uses them as evidence a chain already notified.
/// Signing and backup notices stay as well, and pending
/// reservations are never touched here.
enum DeliveredNotificationCleaner {
    static func clearYesterdayDeliveredNotifications(
        boundary: DayBoundary, now: Date = Date()
    ) async {
        guard RemainingNotificationSettings.load()?
            .clearsYesterdayDeliveredNotifications == true else { return }
        let cutoff = boundary.actualStart(
            ofLogicalDay: boundary.logicalDate(for: now))
        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications()
        let identifiers = delivered.filter { notification in
            guard notification.date < cutoff else { return false }
            let identifier = notification.request.identifier
            return identifier.hasPrefix("remaining.")
                || identifier.hasPrefix("reminder.")
                || identifier.hasPrefix(
                    TimeSignalScheduler.notificationIDPrefix)
                || identifier.hasPrefix(PomodoroStore.phaseEndNotificationID)
        }.map { $0.request.identifier }
        if !identifiers.isEmpty {
            center.removeDeliveredNotifications(
                withIdentifiers: identifiers)
        }
    }
}

struct RemainingNotificationContext {
    var items: [LinkItem]
    /// Resolved unified day selection per target tag (毎日／通常の日／
    /// 休みの日／平日／土日／曜日指定). Callers resolve the legacy
    /// form through BackgroundBadgeTargets; an empty dictionary here
    /// means no target tags and is never revived from legacy data.
    var badgeDaySelectionsByTag: [String: DaySelection] = [:]
    /// Registered 通常の日／休みの日 periods.
    var dayPeriodOverrides: [DayPeriodOverride] = []
    /// Task cards currently visible (pending occurrences are the ones that
    /// count as remaining). Defaulted so existing call sites keep working.
    var taskCards: [TaskCardData] = []
    /// Active task definitions only, used to assume future
    /// occurrences when reserving notifications ahead of time.
    /// A deleted definition must never be assumed to schedule
    /// anything new, so generation-style loops use this list.
    var taskDefinitions: [TaskDefinition] = []
    /// The definition each existing occurrence is shown and
    /// judged with, keyed by occurrence ID
    /// (`TaskStore.displayDefinitionsByOccurrenceID()`): the
    /// frozen version for a finished occurrence or one left
    /// behind by a deleted definition, otherwise the latest
    /// definition. Real occurrences (a future pending one
    /// included) are judged by this, so their notification
    /// text, time and tag stay at the values of the time.
    /// Callers that have a task store must pass it; when it is
    /// empty, lookups fall back to `taskDefinitions`, which
    /// cannot see a deleted definition's occurrences.
    var displayDefinitionsByOccurrenceID: [UUID: TaskDefinition] = [:]
    /// Active and deleted definitions together
    /// (`TaskStore.definitionsIncludingDeleted`), for origin
    /// lookups only: a pending occurrence left behind by a
    /// deleted definition still belongs to its repeat, so it
    /// still blocks the next scheduled occurrence. Never use
    /// this list to assume future occurrences.
    var definitionsIncludingDeleted: [TaskDefinition] = []
    /// All task occurrences, including future pending ones moved ahead,
    /// used to skip creating/reserving the next repeat occurrence.
    var taskOccurrences: [TaskOccurrence] = []
    /// Tags whose kind is `.task`. A rule for one of these tags is a task
    /// notification rule instead of a remaining-item rule.
    var taskTags: Set<String> = []
    /// Tag display order; for a multi-tag site the highest tag in this
    /// order supplies the notification settings.
    var tagOrder: [String] = []
    /// Minutes after midnight at which the logical day rolls over.
    var dayBoundaryMinutes: Int = 0
    /// 過ごし方ごとの通知開始時刻: the start time each 過ごし方
    /// holds unfinished-item notifications back to. A kind
    /// with no entry is 「いつも通り」. Read from the stored
    /// setting when the context is built, so the app entrance
    /// and the background entrance judge the same way without
    /// either passing it separately. 時報 and reminders never
    /// read this.
    var dayKindNotificationStarts: [DayKind: Int] =
        DayKindNotificationStartStore.load()
}

/// Rebuilds every local notification within iOS's 64
/// pending-request limit, in the one priority order both
/// entrances use: reminders / signing / backup are estimated
/// first, remaining-item notifications use the rest, and
/// reminders are then capped to whatever capacity remains
/// (the Pomodoro phase-end request counts in the budget).
/// The screen (ContentView.refreshNotifications) and the
/// background rebuild (BackgroundNotificationUpdater) differ
/// only around this: snapshots, Live Activities, permission
/// requests, cancellation and completion stay with the
/// caller, as does building the context from live or stored
/// state. Reminder conditions are judged from the same
/// context here, so the two entrances never disagree.
@MainActor
enum NotificationRebuilder {
    /// Returns false when `shouldContinue` stopped the
    /// rebuild between the remaining-item and reminder
    /// passes (the screen cancelling a superseded refresh).
    @discardableResult
    static func rebuild(
        notificationStore: RemainingNotificationStore,
        reminderStore: ReminderStore,
        context: RemainingNotificationContext,
        requestPermission: Bool,
        diagnostic: BackgroundDiagnosticRun? = nil,
        shouldContinue: () -> Bool = { true }
    ) async -> Bool {
        guard shouldContinue() else {
            diagnostic?.skip(stage: "通知再予約", reason: "中断")
            return false
        }
        diagnostic?.stageStart("通知条件判定")
        reminderStore.updateConditionResults(
            context: context,
            notificationStore: notificationStore)
        diagnostic?.stageEnd("通知条件判定")
        diagnostic?.stageStart("通知予約確認")
        let pomodoroCount = await UNUserNotificationCenter.current()
            .pendingNotificationRequests()
            .filter { $0.identifier.hasPrefix(PomodoroStore.phaseEndNotificationID) }.count
        diagnostic?.stageEnd(
            "通知予約確認",
            counts: "ポモドーロ予約=\(pomodoroCount)")
        // Time signals reserve after the reminders /
        // signing / backup estimate and the Pomodoro phase
        // end, before the remaining-item notifications:
        // a fixed clock time cannot be delayed, while the
        // remaining-item chains repeat and are the kind
        // the budget may drop. Their normal notifications
        // only take the next 48 hours (see
        // TimeSignalScheduler), so they cannot starve the
        // chains of the whole budget.
        diagnostic?.stageStart("時報予約")
        let scheduledTimeSignals = await TimeSignalScheduler.rebuild(
            signals: notificationStore.timeSignals,
            masterEnabled: notificationStore.masterEnabled,
            hidesContent: AppLockStore.currentConfig()
                .hidesNotificationContent,
            overrides: context.dayPeriodOverrides,
            boundaryMinutes: context.dayBoundaryMinutes,
            notificationBudget: max(
                0, 64 - reminderStore.estimatedPendingCount
                    - pomodoroCount),
            requestPermission: requestPermission)
        diagnostic?.stageEnd(
            "時報予約",
            counts: "予約=\(scheduledTimeSignals)")
        let remainingBudget = max(
            0, 64 - reminderStore.estimatedPendingCount
                - pomodoroCount - scheduledTimeSignals)
        diagnostic?.stageStart(
            "未完了通知予約",
            counts: "上限=\(remainingBudget)")
        let scheduledRemaining = await notificationStore.schedule(
            context: context,
            budget: remainingBudget,
            requestPermission: requestPermission
        )
        diagnostic?.stageEnd(
            "未完了通知予約",
            counts: "予約=\(scheduledRemaining)")
        guard shouldContinue() else {
            diagnostic?.skip(stage: "通知再予約", reason: "中断")
            return false
        }
        reminderStore.pendingLimit = max(
            0, 64 - scheduledRemaining - pomodoroCount
                - scheduledTimeSignals)
        diagnostic?.stageStart(
            "リマインダー予約",
            counts: "上限=\(reminderStore.pendingLimit)")
        await reminderStore.scheduleAll(
            requestPermission: requestPermission
                && notificationStore.masterEnabled)
        diagnostic?.stageEnd("リマインダー予約")
        return true
    }
}

@MainActor
final class RemainingNotificationStore: ObservableObject {
    @Published private(set) var settings: RemainingNotificationSettings {
        didSet {
            settings.save(
                replacingUnreadableStoredValue:
                    replaceUnreadableOnNextSave)
            replaceUnreadableOnNextSave = false
        }
    }
    /// Set only by the explicit reset / confirmed
    /// restore replacement, for the one assignment
    /// that follows it.
    private var replaceUnreadableOnNextSave = false
    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published private(set) var alertSetting: UNNotificationSetting = .notSupported
    @Published private(set) var soundSetting: UNNotificationSetting = .notSupported
    @Published private(set) var badgeSetting: UNNotificationSetting = .notSupported

    private var scheduleGeneration = 0
    /// Master switch value last seen by this store, so a
    /// change made by a background entrance still redraws
    /// the toggle on reload.
    private var lastKnownMasterEnabled = false

    init() {
        if let loaded = RemainingNotificationSettings.load() {
            settings = loaded
        } else if RemainingNotificationSettings
            .hasUnreadableStoredValue {
            // Stored rules / time signals exist but
            // cannot be read: run on the initial
            // values in memory, but write nothing
            // over the stored value.
            var initial = RemainingNotificationSettings.initial()
            initial.masterEnabled = nil
            settings = initial
        } else {
            var initial = RemainingNotificationSettings.initial()
            if let master = initial.masterEnabled {
                NotificationMasterStore.setValue(master)
            }
            initial.masterEnabled = nil
            settings = initial
            initial.save()
        }
        lastKnownMasterEnabled = masterEnabled
        RemainingNotificationActionHandler.registerCategories()
        Task { await refreshAuthorization() }
    }

    /// The one notification master switch, shared by
    /// remaining-item notifications, reminders and Pomodoro.
    var masterEnabled: Bool { settings.effectiveMasterEnabled }
    var rules: [RemainingNotificationRule] { settings.rules }
    var timeSignals: [TimeSignal] { settings.timeSignals }
    var snoozeMinutes: Int { settings.snoozeMinutes }
    var clearsYesterdayDeliveredNotifications: Bool {
        settings.clearsYesterdayDeliveredNotifications
    }
    /// The overall rule used for individual notifications on
    /// days of `kind`: the first (topmost) enabled overall
    /// rule with 個別通知 on whose 対象の日 matches that kind,
    /// matching the scheduler's choice. This is the one
    /// selection path; the scheduler and the site/task
    /// fallbacks all judge through it (or
    /// through the logical-day form below), so reordering
    /// the list or splitting rules by day kind moves the
    /// label and the actual choice together.
    func individualOverallRule(for kind: DayKind)
        -> RemainingNotificationRule? {
        settings.rules.first {
            $0.isEnabled && $0.tag == nil && $0.individualEnabled
                && $0.targetDay.matches(kind)
                && !settings.stoppedRuleIDs.contains($0.id.uuidString)
        }
    }

    var isFreshInstall: Bool { RemainingNotificationSettings.isFreshInstall }

    var authorizationText: String {
        switch authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            if alertSetting == .enabled {
                return soundSetting == .enabled ? "通知は許可されています" : "通知は許可されています（サウンドなし）"
            }
            return "通知のバナーが許可されていません"
        case .denied:
            return "通知は許可されていません"
        case .notDetermined:
            return "通知許可はまだ設定されていません"
        @unknown default:
            return "通知許可の状態を確認できません"
        }
    }

    func reloadFromDefaults() {
        if let loaded = RemainingNotificationSettings.load(), loaded != settings {
            settings = loaded
        }
        if masterEnabled != lastKnownMasterEnabled {
            lastKnownMasterEnabled = masterEnabled
            objectWillChange.send()
        }
    }

    /// Settings reset: master switch, snooze and rules return to
    /// the default values, with the two default rules enabled
    /// even on an existing install. The first-launch permission
    /// flag is local state, so it stays.
    func resetSettings() {
        applyInitialSettings(purpose: .reset)
    }

    /// Applies the initial settings without treating it as a
    /// settings reset. Used when a backup being restored in
    /// replace mode has no remaining-notification settings: no
    /// default rules are registered, as when updating from a
    /// version without the feature.
    func applyInitialSettings() {
        applyInitialSettings(purpose: .restoreWithoutSettings)
    }

    private func applyInitialSettings(
        purpose: RemainingNotificationSettings.InitialPurpose
    ) {
        var initial = RemainingNotificationSettings.initial(purpose: purpose)
        initial.didRequestFirstLaunchPermission =
            settings.didRequestFirstLaunchPermission
        if purpose == .restoreWithoutSettings {
            // A backup without notification settings has no
            // time signals either: keep the current ones,
            // as with an old backup. A settings reset
            // returns to no time signals.
            initial.timeSignals = settings.timeSignals
        }
        if let master = initial.masterEnabled {
            NotificationMasterStore.setValue(master)
        }
        initial.masterEnabled = nil
        // An explicit reset, or a confirmed replace
        // restore without notification settings, is
        // the replacement the user chose.
        replaceUnreadableOnNextSave = true
        settings = initial
        lastKnownMasterEnabled = masterEnabled
    }

    func setMasterEnabled(_ enabled: Bool) {
        NotificationMasterStore.setValue(enabled)
        lastKnownMasterEnabled = enabled
        objectWillChange.send()
    }

    func setSnoozeMinutes(_ minutes: Int) {
        settings.snoozeMinutes = minutes
    }

    func setClearsYesterdayDeliveredNotifications(_ enabled: Bool) {
        settings.clearYesterdayDeliveredNotifications = enabled
    }

    /// Replaces notification settings from a backup. Manual-stop and
    /// chain-observation state are processing state, so they are not
    /// imported; the first-launch permission flag stays local as well.
    func replaceSettingsFromBackup(_ backup: RemainingNotificationSettings) {
        var updated = backup
        updated.stoppedChains = [:]
        updated.stoppedRuleIDs = []
        updated.chainStates = nil
        updated.snoozeStates = nil
        updated.didRequestFirstLaunchPermission = settings.didRequestFirstLaunchPermission
        if updated.storedTimeSignals == nil {
            // An old backup has no time signals: keep the
            // current ones. An explicitly empty list in
            // the backup replaces them with none.
            updated.timeSignals = settings.timeSignals
        }
        if let master = updated.masterEnabled {
            NotificationMasterStore.setValue(master)
        }
        updated.masterEnabled = nil
        // A confirmed restore replacement.
        replaceUnreadableOnNextSave = true
        settings = updated
        lastKnownMasterEnabled = masterEnabled
    }

    /// Appends imported rules, skipping only rules that are exactly the
    /// same apart from their ID. Returns how many were added.
    @discardableResult
    func appendImportedRules(_ imported: [RemainingNotificationRule]) -> Int {
        var updated = settings
        var added = 0
        for rule in imported {
            let duplicate = updated.rules.contains { existing in
                var a = existing
                let b = rule
                a.id = b.id
                return a == b
            }
            guard !duplicate else { continue }
            var copy = rule
            copy.id = UUID()
            updated.rules.append(copy)
            added += 1
        }
        if added > 0 {
            settings = updated
        }
        return added
    }

    /// Adds or replaces one time signal. Several signals
    /// may share the same time; identity is the ID.
    func saveTimeSignal(_ signal: TimeSignal) {
        var updated = settings
        if let index = updated.timeSignals.firstIndex(
            where: { $0.id == signal.id }) {
            updated.timeSignals[index] = signal
        } else {
            updated.timeSignals.append(signal)
        }
        settings = updated
    }

    /// Duplicates one time signal directly below the
    /// original, with every setting copied and the copy
    /// off, the same shape as duplicating a
    /// remaining-notification rule. The list is shown
    /// sorted by time and 対象の日; the copy has the same
    /// sort keys as the original and is inserted right
    /// after it in the stored order, so it also sits
    /// directly below it in the sorted list.
    func duplicateTimeSignal(id: UUID) {
        var updated = settings
        guard let index = updated.timeSignals.firstIndex(
            where: { $0.id == id }) else { return }
        var copy = updated.timeSignals[index]
        copy.id = UUID()
        copy.isEnabled = false
        updated.timeSignals.insert(copy, at: index + 1)
        settings = updated
    }

    func deleteTimeSignal(id: UUID) {
        var updated = settings
        updated.timeSignals.removeAll { $0.id == id }
        settings = updated
    }

    func setTimeSignalEnabled(id: UUID, enabled: Bool) {
        var updated = settings
        guard let index = updated.timeSignals.firstIndex(
            where: { $0.id == id }) else { return }
        updated.timeSignals[index].isEnabled = enabled
        settings = updated
    }

    /// Appends imported time signals, skipping only ones
    /// that are exactly the same apart from their ID, the
    /// same duplicate rule as imported rules. Returns how
    /// many were added.
    @discardableResult
    func appendImportedTimeSignals(
        _ imported: [TimeSignal]
    ) -> Int {
        var updated = settings
        var added = 0
        for signal in imported {
            let duplicate = updated.timeSignals.contains {
                existing in
                var a = existing
                a.id = signal.id
                return a == signal
            }
            guard !duplicate else { continue }
            var copy = signal
            copy.id = UUID()
            updated.timeSignals.append(copy)
            added += 1
        }
        if added > 0 {
            settings = updated
        }
        return added
    }

    /// Adds back whichever of the default rules are missing,
    /// using the same duplicate check as imported rules: a rule
    /// that differs in any field apart from its ID counts as a
    /// different rule, so the default is added again. Existing
    /// rules are kept as they are, in their current order. When
    /// at least one rule is added the master switch is turned
    /// on; when nothing is added nothing changes. Returns how
    /// many were added.
    @discardableResult
    func addMissingDefaultRules() -> Int {
        let added = appendImportedRules(
            RemainingNotificationSettings.defaultRules())
        if added > 0 {
            setMasterEnabled(true)
        }
        return added
    }

    /// Reorders the rules. The order is the saved rules array
    /// itself, so backup/restore keeps it and a settings reset
    /// returns to the default order; for overall rules the
    /// topmost individual-on rule is the one used.
    func moveRules(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        var updated = settings
        updated.rules.move(fromOffsets: offsets, toOffset: destination)
        settings = updated
    }

    /// Duplicates a rule directly below the original, with
    /// every setting copied (memo and 対象の日 included) and
    /// a new ID. The copy starts off, so duplicating never
    /// doubles a notification before the user edits and
    /// enables it. Runtime state (stopped chains, chain
    /// observation) is keyed by rule ID and is not copied.
    func duplicateRule(_ rule: RemainingNotificationRule) {
        var updated = settings
        guard let index = updated.rules.firstIndex(
            where: { $0.id == rule.id }) else { return }
        var copy = updated.rules[index]
        copy.id = UUID()
        copy.isEnabled = false
        updated.rules.insert(copy, at: index + 1)
        settings = updated
    }

    func upsertRule(_ rule: RemainingNotificationRule) {
        var updated = settings
        if let index = updated.rules.firstIndex(where: { $0.id == rule.id }) {
            updated.rules[index] = rule
        } else {
            updated.rules.append(rule)
        }
        // Saving or re-enabling a rule in the app is the way to undo a
        // notification-side stop for that rule.
        clearStopped(forRuleID: rule.id.uuidString, in: &updated)
        settings = updated
    }

    /// Clears every notification-side stop recorded for a rule: the legacy
    /// rule-level entries (key is the rule ID) and the per-task-occurrence
    /// entries (key is "<ruleID>|task|<occurrenceID>").
    private func clearStopped(forRuleID ruleID: String, in settings: inout RemainingNotificationSettings) {
        settings.stoppedChains = settings.stoppedChains.filter {
            $0.key != ruleID && !$0.key.hasPrefix("\(ruleID)|")
        }
        settings.stoppedRuleIDs.removeAll { $0 == ruleID }
        settings.chainStates = settings.chainStates?.filter {
            !$0.key.hasPrefix("\(ruleID)|")
        }
        // Saving or re-enabling the rule also ends its
        // snooze pauses, like its stops.
        if let states = settings.snoozeStates {
            let kept = states.filter {
                $0.value.ruleID != ruleID
            }
            settings.snoozeStates = kept.isEmpty
                ? nil : kept
        }
    }

    func deleteRule(_ rule: RemainingNotificationRule) {
        var updated = settings
        updated.rules.removeAll { $0.id == rule.id }
        clearStopped(forRuleID: rule.id.uuidString, in: &updated)
        settings = updated
        let center = UNUserNotificationCenter.current()
        Task {
            let pending = await center.pendingNotificationRequests()
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter {
                $0.hasPrefix("remaining.\(rule.id.uuidString).")
                    || $0.hasPrefix("remaining.snooze.\(rule.id.uuidString)")
            })
        }
    }

    func setRuleEnabled(_ rule: RemainingNotificationRule, enabled: Bool) {
        var updated = settings
        guard let index = updated.rules.firstIndex(where: { $0.id == rule.id }) else { return }
        updated.rules[index].isEnabled = enabled
        if enabled {
            clearStopped(forRuleID: rule.id.uuidString, in: &updated)
        } else if let states = updated.snoozeStates {
            // A disabled rule's pauses do not revive when
            // it is enabled again later.
            let kept = states.filter {
                $0.value.ruleID != rule.id.uuidString
            }
            updated.snoozeStates = kept.isEmpty ? nil : kept
        }
        settings = updated
    }

    /// How many enabled rules and time signals name only
    /// the 過ごし方 `styleID` as their target day: the
    /// ones deleting that style would turn off. Shown in
    /// the deletion confirmation, so the counts there and
    /// the switch-off below judge the same way.
    func enabledTargetCounts(
        styleID: String
    ) -> (rules: Int, timeSignals: Int) {
        (
            rules: settings.rules.filter {
                $0.isEnabled
                    && $0.targetDay.styleID == styleID
            }.count,
            timeSignals: settings.timeSignals.filter {
                $0.isEnabled
                    && $0.targetDay.styleID == styleID
            }.count
        )
    }

    /// Turns off every enabled rule and time signal that
    /// names only the 過ごし方 `styleID`, when that style
    /// is deleted: its registered periods are released
    /// with it, so such a rule could never take effect
    /// again until another style is chosen, and leaving
    /// it on would read as still working. The target
    /// itself is kept, so the editor still shows
    /// 「○○だけ（削除済み）」 and choosing another style
    /// and turning it back on revives it. Rules and
    /// signals already off, and ones naming another
    /// style or 指定なし, are untouched; turning one back
    /// on by hand without choosing another style leaves
    /// it matching no day, as its periods are gone.
    /// Snooze pauses of a rule turned off here end with
    /// it, the same as switching the rule off by hand.
    func disableTargeting(styleID: String) {
        var updated = settings
        var changed = false
        for index in updated.rules.indices
        where updated.rules[index].isEnabled
            && updated.rules[index].targetDay.styleID
                == styleID {
            updated.rules[index].isEnabled = false
            changed = true
            if let states = updated.snoozeStates {
                let kept = states.filter {
                    $0.value.ruleID
                        != updated.rules[index].id.uuidString
                }
                updated.snoozeStates = kept.isEmpty
                    ? nil : kept
            }
        }
        for index in updated.timeSignals.indices
        where updated.timeSignals[index].isEnabled
            && updated.timeSignals[index].targetDay.styleID
                == styleID {
            updated.timeSignals[index].isEnabled = false
            changed = true
        }
        if changed { settings = updated }
    }

    func renameTag(_ old: String, to new: String) {
        guard old != new else { return }
        var updated = settings
        var changed = false
        for index in updated.rules.indices {
            if updated.rules[index].tag == old {
                updated.rules[index].tag = new
                changed = true
            }
            // 事前通知 combinations follow the tag name;
            // a rename merging into an existing tag can
            // make the same combination twice in one rule,
            // which is kept once.
            if updated.rules[index].preNotifications
                .contains(where: { $0.tag == old }) {
                var seen = Set<RemainingPreNotification>()
                updated.rules[index].preNotifications =
                    updated.rules[index].preNotifications
                        .map {
                            $0.tag == old
                                ? RemainingPreNotification(
                                    tag: new,
                                    minutesBefore: $0.minutesBefore)
                                : $0
                        }
                        .filter { seen.insert($0).inserted }
                changed = true
            }
        }
        if changed { settings = updated }
    }

    func deleteTag(_ tag: String) {
        var updated = settings
        let removed = updated.rules.filter { $0.tag == tag }
        var changed = !removed.isEmpty
        updated.rules.removeAll { $0.tag == tag }
        for rule in removed {
            clearStopped(forRuleID: rule.id.uuidString, in: &updated)
        }
        // 事前通知 combinations naming the deleted tag
        // go with it, in every remaining rule.
        for index in updated.rules.indices
        where updated.rules[index].preNotifications
            .contains(where: { $0.tag == tag }) {
            updated.rules[index].preNotifications.removeAll {
                $0.tag == tag
            }
            changed = true
        }
        if changed { settings = updated }
    }

    func refreshAuthorization() async {
        let current = await UNUserNotificationCenter.current().notificationSettings()
        if authorizationStatus != current.authorizationStatus {
            authorizationStatus = current.authorizationStatus
        }
        if alertSetting != current.alertSetting {
            alertSetting = current.alertSetting
        }
        if soundSetting != current.soundSetting {
            soundSetting = current.soundSetting
        }
        if badgeSetting != current.badgeSetting {
            badgeSetting = current.badgeSetting
        }
    }

    /// Requests full notification permission only for a fresh install's
    /// first launch, or when the caller knows the user has just enabled a
    /// notification feature in the app.
    func requestAuthorizationIfNeeded(firstLaunch: Bool) async {
        await refreshAuthorization()
        if firstLaunch {
            guard isFreshInstall, !settings.didRequestFirstLaunchPermission else { return }
            settings.didRequestFirstLaunchPermission = true
        }
        guard authorizationStatus == .notDetermined || alertSetting != .enabled else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        await refreshAuthorization()
    }

    /// Schedules remaining and task notifications within `budget` pending
    /// requests. Allocation is grouped by rule (and by task definition for
    /// task-tag rules) so one short-interval rule or task cannot starve
    /// every other group of its first notification.
    @discardableResult
    func schedule(context: RemainingNotificationContext, budget: Int, requestPermission: Bool = false) async -> Int {
        scheduleGeneration += 1
        let generation = scheduleGeneration
        reloadFromDefaults()
        RemainingNotificationActionHandler.registerCategories()

        if requestPermission {
            await requestAuthorizationIfNeeded(firstLaunch: false)
            guard generation == scheduleGeneration else { return 0 }
        } else {
            await refreshAuthorization()
            guard generation == scheduleGeneration else { return 0 }
        }

        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        guard generation == scheduleGeneration else { return 0 }
        var remainingPending = pending.filter { $0.identifier.hasPrefix("remaining.") }

        let canNotify = masterEnabled
            && (authorizationStatus == .authorized || authorizationStatus == .provisional || authorizationStatus == .ephemeral)
        guard canNotify, budget > 0 else {
            center.removePendingNotificationRequests(withIdentifiers: remainingPending.map(\.identifier))
            if settings.snoozeStates != nil {
                settings.snoozeStates = nil
            }
            return 0
        }

        let now = Date()
        // 「あとで知らせる」 follows a 通知開始時刻 delayed
        // after it was pressed, and pauses whose target is
        // no longer remaining are dropped, before anything
        // is preserved or generated from them.
        remainingPending = await adjustedSnoozeRequests(
            remainingPending, context: context, now: now)
        guard generation == scheduleGeneration else { return 0 }
        pruneSnoozeStates(context: context, now: now)
        // Snoozes count in the 64 budget too: keep the nearest
        // ones when they alone would exceed it.
        let preservedSnoozes = Array(remainingPending.filter {
            isPreservedSnooze($0, context: context, now: now)
        }.sorted {
            NotificationBudget.fireDate(of: $0)
                < NotificationBudget.fireDate(of: $1)
        }.prefix(max(0, budget)))
        let preservedIDs = Set(preservedSnoozes.map(\.identifier))
        center.removePendingNotificationRequests(withIdentifiers: remainingPending.map(\.identifier).filter { !preservedIDs.contains($0) })

        let regularBudget = max(0, budget - preservedSnoozes.count)
        guard regularBudget > 0 else { return preservedSnoozes.count }

        // Chains that already delivered a notification, so a
        // chain first observed after its start is not notified
        // again immediately when the start notification did fire.
        let delivered = await center.deliveredNotifications()
        guard generation == scheduleGeneration else { return 0 }
        let deliveredChainKeys = Set(delivered.compactMap { notification -> String? in
            let info = notification.request.content.userInfo
            // A delivered 事前通知 is not the start chain
            // having rung: it must not suppress the start
            // notification's immediate revival.
            guard info["phase"] as? String != "pre",
                  let ruleID = info["ruleID"] as? String,
                  let chainStartText = info["chainStart"] as? String,
                  let chainStart = Double(chainStartText) else { return nil }
            return "\(ruleID)|\(Int(chainStart))"
        })
        let chainDecisions = updateChainStates(
            context: context, now: now,
            deliveredChainKeys: deliveredChainKeys)

        // Allocation groups: one group per remaining rule, and one group per
        // task definition for a task-tag rule, so a single task cannot fill
        // the whole reservation budget with its repeats.
        var candidateGroups = settings.rules
            .filter { $0.isEnabled && !settings.stoppedRuleIDs.contains($0.id.uuidString) }
            .flatMap { rule -> [[Candidate]] in
                // Task-tag rules are handled with the other task
                // timing chains below.
                if isTaskRule(rule, context: context) { return [] }
                if !rule.aggregateEnabled { return [] }
                let candidates = remainingCandidates(for: rule, context: context, now: now, limit: regularBudget, decisions: chainDecisions)
                return candidates.isEmpty ? [] : [candidates]
            }
        candidateGroups += taskTimingCandidateGroups(context: context, now: now, limit: regularBudget, decisions: chainDecisions)
        candidateGroups += siteTimingCandidateGroups(context: context, now: now, limit: regularBudget)
        candidateGroups = mergeCompletionCandidates(groups: candidateGroups)
        // 事前通知 are derived from the start chains
        // themselves, so their target judgement (rule
        // assignment, 対象の日, started/completed/また今度,
        // stops) is exactly the start notification's.
        candidateGroups += preNotificationCandidateGroups(
            from: candidateGroups, context: context, now: now)
        // 過ごし方ごとの通知開始時刻, final check: a chain
        // that started on an earlier logical day and repeats
        // past 日替わり時刻 (止めるまで／完了するまで, with no
        // next chain to replace it) must not ring in the held
        // morning either. The day a candidate rings in is
        // judged by its logical day, so repeats before
        // 日替わり時刻 still belong to the previous day and
        // ring as before, and repeats resume from the floor.
        // Chains that start on the held day itself are
        // already delayed at generation; this only removes
        // what generation could not see. A preserved
        // 「あとで知らせる」 reservation is held the same
        // way above, before this filter runs.
        let boundary = DayBoundary(
            minutes: context.dayBoundaryMinutes)
        candidateGroups = candidateGroups.map { group in
            group.filter { candidate in
                guard let floor = notificationFloor(
                    logicalDay: boundary.logicalDate(
                        for: candidate.date),
                    context: context,
                    boundary: boundary) else {
                    return true
                }
                return candidate.date >= floor
            }
        }.filter { !$0.isEmpty }
        let selected = allocate(groups: candidateGroups, budget: regularBudget, now: now)

        var scheduled = preservedSnoozes.count
        for candidate in selected {
            guard generation == scheduleGeneration, !Task.isCancelled else { return scheduled }
            let content = UNMutableNotificationContent()
            content.title = "毎日ちょっとずつ"
            // Face ID lock, 内容を隠す: no titles in notifications.
            content.body = AppLockStore.currentConfig().hidesNotificationContent
                ? (candidate.phase == "start"
                    || candidate.phase == "pre"
                    ? "開始時刻です" : "未完了があります")
                : (candidate.bodyText ?? candidate.taskText ?? candidate.rule.bodyText)
            content.sound = .default
            content.categoryIdentifier =
                RemainingNotificationActionHandler.categoryID(
                    kind: candidate.notificationKind,
                    phase: candidate.phase,
                    intervalMinutes:
                        candidate.rule.intervalMinutes)
            var userInfo: [String: String] = [
                "kind": candidate.notificationKind,
                "ruleID": candidate.rule.id.uuidString,
                "tag": candidate.rule.tag ?? "すべて",
                "chainStart": String(candidate.chainStart.timeIntervalSince1970),
                "stopMode": candidate.rule.stopMode.rawValue
            ]
            if let phase = candidate.phase { userInfo["phase"] = phase }
            if let entryID = candidate.entryID { userInfo["entryID"] = entryID }
            if !candidate.entryIDs.isEmpty {
                userInfo["entryIDs"] = candidate.entryIDs.joined(separator: ",")
            }
            if let logicalDay = candidate.logicalDay {
                userInfo["logicalDay"] = String(logicalDay.timeIntervalSince1970)
            }
            if let occurrenceID = candidate.occurrenceID,
               let definitionID = candidate.definitionID,
               let scheduledDay = candidate.scheduledDay {
                userInfo["occurrenceID"] = occurrenceID.uuidString
                userInfo["definitionID"] = definitionID.uuidString
                userInfo["scheduledDay"] = String(scheduledDay.timeIntervalSince1970)
            }
            // How many notifications this chain has counted
            // including this one, and the repeat interval
            // this candidate was generated with (a merged
            // completion aggregate carries the shortest of
            // its entries): a pressed 「あとで知らせる」
            // resumes the count and the repeat from here
            // instead of recounting from the chain start.
            if let checksUsedAfter = candidate.checksUsedAfter {
                userInfo["checksUsedAfter"] =
                    String(checksUsedAfter)
            }
            if !candidate.entryChecksUsedAfter.isEmpty {
                userInfo["entryChecksUsedAfter"] =
                    candidate.entryChecksUsedAfter
                        .sorted { $0.key < $1.key }
                        .map { "\($0.key):\($0.value)" }
                        .joined(separator: ",")
            }
            if let intervalMinutes =
                candidate.rule.intervalMinutes {
                userInfo["intervalMinutes"] =
                    String(intervalMinutes)
            }
            content.userInfo = userInfo
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: candidate.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let identifier: String
            if candidate.notificationKind == "aggregate" {
                identifier = "remaining.\(candidate.rule.id.uuidString).aggregate.\(Int(candidate.chainStart.timeIntervalSince1970)).\(Int(candidate.date.timeIntervalSince1970))"
            } else if let occurrenceID = candidate.occurrenceID {
                identifier = "remaining.\(candidate.rule.id.uuidString).task.\(occurrenceID.uuidString).\(candidate.phase ?? "start").\(Int(candidate.chainStart.timeIntervalSince1970)).\(Int(candidate.date.timeIntervalSince1970))"
            } else if let entryID = candidate.entryID {
                identifier = "remaining.\(candidate.rule.id.uuidString).entry.\(entryID).\(candidate.phase ?? "start").\(Int(candidate.chainStart.timeIntervalSince1970)).\(Int(candidate.date.timeIntervalSince1970))"
            } else {
                identifier = "remaining.\(candidate.rule.id.uuidString).\(Int(candidate.chainStart.timeIntervalSince1970)).\(Int(candidate.date.timeIntervalSince1970))"
            }
            do {
                try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
                scheduled += 1
                if !candidate.immediateKeys.isEmpty {
                    var states = settings.chainStates ?? [:]
                    for immediateKey in candidate.immediateKeys {
                        states[immediateKey] = RemainingNotificationChainState(
                            lastRemaining: true,
                            lastObservedAt: now,
                            started: true,
                            checksUsed: 1,
                            revivalUsed: true,
                            revivalStartAt: nil
                        )
                    }
                    settings.chainStates = states
                }
            } catch {
                // A failed reservation is retried on the next refresh. Do
                // not let one request prevent the rest from being reserved.
                continue
            }
        }
        return scheduled
    }

    private struct Candidate {
        var rule: RemainingNotificationRule
        var chainStart: Date
        var date: Date
        /// Set only for task notifications.
        var occurrenceID: UUID?
        var definitionID: UUID?
        var scheduledDay: Date?
        var taskText: String?
        /// First reserved notification of its chain (used to guarantee the
        /// next occurrence's first notification when switching chains).
        var isChainFirst = false
        var bodyText: String? = nil
        /// "remaining", "task", "siteTiming" or "aggregate".
        var notificationKind: String = "remaining"
        /// "start" or "completion" for individual timing chains.
        var phase: String? = nil
        var entryID: String? = nil
        var entryIDs: [String] = []
        var logicalDay: Date? = nil
        var immediateKeys: [String] = []
        /// Notifications counted in this chain including
        /// this candidate, for a pressed 「あとで知らせる」.
        var checksUsedAfter: Int? = nil
        /// The same count per entry, for a merged
        /// completion aggregate whose entries resume
        /// separately.
        var entryChecksUsedAfter: [String: Int] = [:]
        /// A 事前通知 derived from a start chain. It does
        /// not consume the rule's maximum count and is
        /// dropped before every other candidate when the
        /// reservation budget is full.
        var isPreNotification = false
        /// Tags the target carries, for matching 事前通知
        /// combinations on a start chain.
        var targetTags: [String] = []

        var key: String {
            "\(rule.id.uuidString)|\(notificationKind)|\(phase ?? "-")|\(entryID ?? occurrenceID?.uuidString ?? "-")|\(entryIDs.joined(separator: ","))|\(chainStart.timeIntervalSince1970)|\(date.timeIntervalSince1970)"
        }
    }

    private func isTaskRule(_ rule: RemainingNotificationRule, context: RemainingNotificationContext) -> Bool {
        guard let tag = rule.tag else { return false }
        return context.taskTags.contains(tag)
    }

    /// Whether `rule` applies to the logical day a chain
    /// belongs to, by its 対象の日. Every selection below
    /// judges through this (or the day-kind form on the
    /// store), so the aggregate chains, task/site timing
    /// chains, fallback blocking and the rule-list label
    /// never disagree about which rule a day uses. A chain
    /// that crosses the day boundary keeps the rule of the
    /// logical day it started in.
    private func ruleApplies(
        _ rule: RemainingNotificationRule,
        on logicalDay: Date,
        context: RemainingNotificationContext
    ) -> Bool {
        rule.targetDay.matches(
            logicalDay: logicalDay,
            overrides: context.dayPeriodOverrides)
    }

    /// Task tags with their own enabled notification rule
    /// applying on `logicalDay`. Tasks on other tags take
    /// their start/completion timing from the overall rule,
    /// the same way sites do; before this, a task with a
    /// start time but no task-tag rule never got a start
    /// notification and only counted in the overall
    /// remaining notification at the rule's own time. A
    /// task-tag rule for the other kind of day does not
    /// block the overall fallback on this day.
    private func tagsWithEnabledTaskRule(
        on logicalDay: Date,
        context: RemainingNotificationContext
    ) -> Set<String> {
        Set(settings.rules.compactMap { rule -> String? in
            guard rule.isEnabled,
                  !settings.stoppedRuleIDs.contains(rule.id.uuidString),
                  let tag = rule.tag,
                  context.taskTags.contains(tag),
                  ruleApplies(rule, on: logicalDay, context: context)
            else { return nil }
            return tag
        })
    }

    /// Task tags whose own rule applying on `logicalDay`
    /// has 個別通知 on. A task-tag rule with 個別通知 off
    /// still blocks the overall fallback on the days it
    /// applies to (see `tagsWithEnabledTaskRule`), but its
    /// tasks then count for the まとめ notification instead
    /// of being covered.
    private func tagsWithIndividualTaskRule(
        on logicalDay: Date,
        context: RemainingNotificationContext
    ) -> Set<String> {
        Set(settings.rules.compactMap { rule -> String? in
            guard rule.isEnabled, rule.individualEnabled,
                  !settings.stoppedRuleIDs.contains(rule.id.uuidString),
                  let tag = rule.tag,
                  context.taskTags.contains(tag),
                  ruleApplies(rule, on: logicalDay, context: context)
            else { return nil }
            return tag
        })
    }

    /// The tag whose rule decides a task's individual
    /// timing: among the tags it carries, the highest in
    /// tag-list order that has an enabled task-tag rule
    /// applying that day — the same judgement a
    /// multi-tag site gets in `assignedRule`. Nil when
    /// none of its tags has such a rule, so the overall
    /// rule supplies the timing instead. One task gets
    /// one rule, however many tags it carries.
    private func assignedTaskTag(
        tags: [String],
        tagsWithEnabledRule: Set<String>,
        context: RemainingNotificationContext
    ) -> String? {
        let ordered = context.tagOrder.filter {
            tags.contains($0)
        } + tags.filter {
            !context.tagOrder.contains($0)
        }
        return ordered.first {
            tagsWithEnabledRule.contains($0)
        }
    }

    /// Whether a task carrying `tags` is covered by
    /// individual timing on one logical day: the
    /// assigned tag's enabled rule decides when one
    /// exists (個別通知 off there blocks the overall
    /// fallback, so the task counts as remaining
    /// instead), otherwise the overall individual rule
    /// for that day supplies the timing.
    private func taskTagsHaveIndividualCoverage(
        _ tags: [String],
        tagsWithEnabledRule: Set<String>,
        tagsWithIndividualRule: Set<String>,
        hasOverallRule: Bool,
        context: RemainingNotificationContext
    ) -> Bool {
        if let assigned = assignedTaskTag(
            tags: tags,
            tagsWithEnabledRule: tagsWithEnabledRule,
            context: context) {
            return tagsWithIndividualRule.contains(assigned)
        }
        return hasOverallRule
    }

    /// The overall rule supplying individual
    /// (start/completion) timing for tasks and sites
    /// without their own tag rule on `logicalDay`: the
    /// first enabled overall rule whose 個別通知 is on and
    /// whose 対象の日 matches that day. An overall rule
    /// with 個別通知 off (for example a 20:00 まとめ-only
    /// rule), or one for the other kind of day, must not
    /// shadow another overall rule that does individual
    /// notifications that day.
    private func overallIndividualRule(
        on logicalDay: Date,
        context: RemainingNotificationContext
    ) -> RemainingNotificationRule? {
        individualOverallRule(
            for: DayTypeCalendar.kind(
                for: logicalDay,
                overrides: context.dayPeriodOverrides))
    }

    /// The definition an existing occurrence is judged with:
    /// its frozen version when it has one, otherwise the
    /// latest definition, deleted definitions included. The
    /// fallbacks keep callers that do not pass the display
    /// definitions yet working for active definitions.
    private func displayDefinition(
        for occurrence: TaskOccurrence,
        context: RemainingNotificationContext
    ) -> TaskDefinition? {
        if let definition =
            context.displayDefinitionsByOccurrenceID[occurrence.id] {
            return definition
        }
        return context.definitionsIncludingDeleted.first {
            $0.id == occurrence.definitionID
        } ?? context.taskDefinitions.first {
            $0.id == occurrence.definitionID
        }
    }

    /// Definitions by ID for origin lookups, deleted ones
    /// included. Falls back to the active definitions when
    /// the caller did not pass the combined list.
    private func originDefinitionsByID(
        context: RemainingNotificationContext
    ) -> [UUID: TaskDefinition] {
        let definitions = context.definitionsIncludingDeleted.isEmpty
            ? context.taskDefinitions
            : context.definitionsIncludingDeleted
        return Dictionary(definitions.map { ($0.id, $0) },
                          uniquingKeysWith: { first, _ in first })
    }

    /// Start moments of the occurrences of one definition
    /// after `scheduledDay`, for ending the current chain
    /// where the next occurrence begins. Occurrences that
    /// already exist start at their effective time judged by
    /// their display (frozen) definition, so a future pending
    /// occurrence left behind by a deleted definition still
    /// replaces the chain; occurrences that have not been
    /// generated yet are assumed from the active definition
    /// only, so a deleted definition assumes nothing.
    private func nextTaskStarts(
        definitionID: UUID,
        after scheduledDay: Date,
        logicalToday: Date,
        context: RemainingNotificationContext,
        boundary: DayBoundary
    ) -> [Date] {
        let calendar = Calendar.current
        var starts: [Date] = []
        var existingDays: Set<Date> = []
        for occurrence in context.taskOccurrences
        where occurrence.definitionID == definitionID
            && occurrence.status == .pending
            && !occurrence.manuallyCreated {
            let day = calendar.startOfDay(for: occurrence.scheduledDay)
            guard day > scheduledDay else { continue }
            existingDays.insert(day)
            guard let definition = displayDefinition(
                for: occurrence, context: context),
                  let start = EffectiveTaskValues(
                    definition: definition, occurrence: occurrence)
                    .scheduledStartDate(
                        effectiveDay: occurrence.effectiveDay,
                        boundary: boundary)
            else { continue }
            starts.append(start)
        }
        if let definition = context.taskDefinitions.first(where: {
            $0.id == definitionID
        }) {
            let from = calendar.date(
                byAdding: .day, value: 1, to: scheduledDay)
                ?? scheduledDay
            let through = calendar.date(
                byAdding: .day, value: 400, to: logicalToday)
                ?? logicalToday
            for day in TaskStore.occurrenceDates(
                for: definition, from: from, through: through)
            where !existingDays.contains(day) {
                // An occurrence that exists but is not pending
                // (finished or deleted that day) still decides
                // that day, as before; only a day with no
                // occurrence at all is assumed.
                let occurrence = context.taskOccurrences.first {
                    $0.definitionID == definitionID
                        && calendar.startOfDay(
                            for: $0.scheduledDay) == day
                }
                if let occurrence,
                   let definition = displayDefinition(
                    for: occurrence, context: context),
                   let start = EffectiveTaskValues(
                    definition: definition, occurrence: occurrence)
                    .scheduledStartDate(
                        effectiveDay: occurrence.effectiveDay,
                        boundary: boundary) {
                    starts.append(start)
                } else if occurrence == nil,
                          let start = EffectiveTaskValues(
                            definition: definition)
                            .scheduledStartDate(
                                effectiveDay: day,
                                boundary: boundary) {
                    starts.append(start)
                }
            }
        }
        return starts
    }

    private func hasPendingTask(forRepeatOriginID originID: UUID,
                                context: RemainingNotificationContext) -> Bool {
        // Deleted definitions included: a pending occurrence
        // left behind by one still belongs to its repeat and
        // still blocks the next scheduled occurrence.
        let definitionsByID = originDefinitionsByID(context: context)
        return context.taskOccurrences.contains { occurrence in
            occurrence.status == .pending
                && definitionsByID[occurrence.definitionID]?.repeatOriginID == originID
        }
    }

    /// The resume moment for a snooze desired at
    /// `desiredResumeAt`: the later of that moment and the
    /// 通知開始時刻 of the logical day it falls in. The one
    /// floor judgement every snooze path uses — pressing,
    /// and re-reserving after the start time was delayed.
    nonisolated static func snoozeResumeDate(
        desiredResumeAt: Date,
        context: RemainingNotificationContext
    ) -> Date {
        let boundary = DayBoundary(
            minutes: context.dayBoundaryMinutes)
        let logicalDay = boundary.logicalDate(
            for: desiredResumeAt)
        guard let floor = DayKindNotificationStartStore
            .floorDate(
                logicalDay: logicalDay,
                overrides: context.dayPeriodOverrides,
                boundary: boundary,
                starts: context.dayKindNotificationStarts)
        else { return desiredResumeAt }
        return max(desiredResumeAt, floor)
    }

    /// Holds pending 「あとで知らせる」 reservations to the
    /// current 通知開始時刻: delaying the start time after
    /// pressing moves the reservation (and the pause's
    /// resume) later; moving it earlier never moves the
    /// reservation earlier than the pressed snooze time.
    /// A reservation made before pauses were recorded gets
    /// its state here, so its repeats pause the same way.
    private func adjustedSnoozeRequests(
        _ requests: [UNNotificationRequest],
        context: RemainingNotificationContext,
        now: Date
    ) async -> [UNNotificationRequest] {
        var states = settings.snoozeStates ?? [:]
        var result: [UNNotificationRequest] = []
        var changed = false
        for request in requests {
            guard request.identifier
                .hasPrefix("remaining.snooze.") else {
                result.append(request)
                continue
            }
            let userInfo = RemainingNotificationActionHandler
                .stringUserInfo(request.content.userInfo)
            let keys = RemainingNotificationActionHandler
                .snoozeKeys(userInfo: userInfo)
            let fireDate = NotificationBudget.fireDate(
                of: request)
            var desired = keys.compactMap {
                states[$0]?.desiredResumeAt
            }.first ?? fireDate
            if desired <= now, fireDate > now {
                desired = fireDate
            }
            let resume = max(
                Self.snoozeResumeDate(
                    desiredResumeAt: desired,
                    context: context),
                fireDate > now ? fireDate : desired)
            for key in keys {
                if var state = states[key] {
                    if state.resumeAt != resume
                        || state.desiredResumeAt != desired {
                        state.resumeAt = resume
                        state.desiredResumeAt = desired
                        states[key] = state
                        changed = true
                    }
                } else if let state =
                    RemainingNotificationActionHandler
                        .snoozeState(
                            userInfo: userInfo,
                            key: key,
                            pressedAt: desired.addingTimeInterval(
                                -TimeInterval(
                                    max(1, settings.snoozeMinutes)
                                        * 60)),
                            desiredResumeAt: desired,
                            resumeAt: resume,
                            rules: settings.rules,
                            now: now) {
                    states[key] = state
                    changed = true
                }
            }
            if resume > fireDate, resume > now,
               let content = request.content.mutableCopy()
                   as? UNMutableNotificationContent {
                var info = userInfo
                info["snoozeResumeAt"] =
                    String(resume.timeIntervalSince1970)
                content.userInfo = info
                let components = Calendar.current
                    .dateComponents(
                        [.year, .month, .day,
                         .hour, .minute, .second],
                        from: resume)
                let adjusted = UNNotificationRequest(
                    identifier: request.identifier,
                    content: content,
                    trigger: UNCalendarNotificationTrigger(
                        dateMatching: components,
                        repeats: false))
                // Same identifier: adding replaces the
                // earlier reservation in its budget slot.
                try? await UNUserNotificationCenter.current()
                    .add(adjusted)
                result.append(adjusted)
            } else {
                result.append(request)
            }
        }
        if changed {
            settings.snoozeStates = states.isEmpty
                ? nil : states
        }
        return result
    }

    /// Drops snooze pauses whose target is no longer
    /// remaining (completed, skipped, started, rule
    /// disabled or stopped), judged by the same eligibility
    /// as a preserved snooze reservation, so reopening the
    /// target later is a revival, not a resumed pause.
    private func pruneSnoozeStates(
        context: RemainingNotificationContext, now: Date
    ) {
        guard var states = settings.snoozeStates,
              !states.isEmpty else { return }
        let cutoff = now.addingTimeInterval(
            -400 * 24 * 60 * 60)
        states = states.filter { key, state in
            guard state.pressedAt >= cutoff,
                  let rule = settings.rules.first(where: {
                      $0.id.uuidString == state.ruleID
                  }),
                  rule.isEnabled,
                  !settings.stoppedRuleIDs
                      .contains(state.ruleID) else {
                return false
            }
            if key.hasPrefix("aggregateEntry|"),
               let entryID = state.entryIDs.first {
                return rule.individualEnabled
                    && isCompletionEntryRemaining(
                        entryID: entryID, context: context)
            }
            let probe = UNNotificationRequest(
                identifier: "remaining.snooze.probe",
                content: {
                    let content =
                        UNMutableNotificationContent()
                    content.userInfo = state.userInfo
                    return content
                }(),
                trigger: nil)
            return isPreservedSnooze(
                probe, context: context, now: now)
        }
        if states != settings.snoozeStates {
            settings.snoozeStates = states.isEmpty
                ? nil : states
        }
    }

    /// Whether one completion-check entry is still started
    /// and remaining: the judgement a merged aggregate
    /// snooze and its per-entry pauses share.
    private func isCompletionEntryRemaining(
        entryID: String,
        context: RemainingNotificationContext
    ) -> Bool {
        if entryID.hasPrefix("site-"),
           let itemID = UUID(
               uuidString: String(entryID.dropFirst(5))),
           let item = context.items.first(
               where: { $0.id == itemID }) {
            return item.isStartedToday
                && !item.isDoneToday && !item.isSkippedToday
        }
        if entryID.hasPrefix("task-"),
           let occurrenceID = UUID(
               uuidString: String(entryID.dropFirst(5))) {
            return context.taskCards.contains {
                $0.id == occurrenceID
                    && $0.isRemainingToday
                    && $0.occurrence.startedAt != nil
            }
        }
        return false
    }

    /// Whether a pending "あとで知らせる" reservation should survive a
    /// reschedule. Remaining snoozes survive while the rule still has
    /// remaining items/tasks; task snoozes survive only while that exact
    /// occurrence is still pending (or still scheduled in the future).
    private func isPreservedSnooze(_ request: UNNotificationRequest, context: RemainingNotificationContext, now: Date) -> Bool {
        guard request.identifier.hasPrefix("remaining.snooze.") else { return false }
        let userInfo = request.content.userInfo
        guard let ruleID = userInfo["ruleID"] as? String,
              let rule = settings.rules.first(where: { $0.id.uuidString == ruleID }),
              rule.isEnabled,
              !settings.stoppedRuleIDs.contains(ruleID) else { return false }
        // The snooze belongs to its chain's logical day: it
        // survives only while the rule still applies to that
        // day (the rule's 対象の日 may have been edited since).
        // Older reservations without a logical day fall back
        // to the scheduled day, then to today.
        let snoozeBoundary = DayBoundary(
            minutes: context.dayBoundaryMinutes)
        let snoozeLogicalDay =
            (userInfo["logicalDay"] as? String)
                .flatMap(Double.init)
                .map { Calendar.current.startOfDay(
                    for: Date(timeIntervalSince1970: $0)) }
            ?? (userInfo["scheduledDay"] as? String)
                .flatMap(Double.init)
                .map { Calendar.current.startOfDay(
                    for: Date(timeIntervalSince1970: $0)) }
            ?? snoozeBoundary.logicalDate(for: now)
        guard ruleApplies(rule, on: snoozeLogicalDay,
                          context: context) else { return false }

        if userInfo["kind"] as? String == "task" {
            guard rule.individualEnabled else { return false }
            guard let occurrenceID = userInfo["occurrenceID"] as? String,
                  let definitionIDText = userInfo["definitionID"] as? String,
                  let definitionID = UUID(uuidString: definitionIDText),
                  let scheduledDayText = userInfo["scheduledDay"] as? String,
                  let scheduledDayEpoch = Double(scheduledDayText) else { return false }
            let calendar = Calendar.current
            let scheduledDay = calendar.startOfDay(for: Date(timeIntervalSince1970: scheduledDayEpoch))
            if let chainStartText = userInfo["chainStart"] as? String,
               let chainStartEpoch = Double(chainStartText),
               isStoppedTask(
                   rule,
                   occurrenceID: occurrenceID,
                   definitionID: definitionID,
                   scheduledDay: scheduledDay,
                   chainStart: Date(timeIntervalSince1970: chainStartEpoch)
               ) {
                return false
            }
            let phase = userInfo["phase"] as? String
            let stillPending = context.taskCards.contains { card in
                card.isRemainingToday
                    && card.occurrence.definitionID == definitionID
                    && (rule.tag == nil
                        || card.effective.tags.contains(rule.tag!))
                    && calendar.startOfDay(for: card.occurrence.scheduledDay) == scheduledDay
                    && (phase != "completion" || card.occurrence.startedAt != nil)
                    && (phase != "start" || card.occurrence.startedAt == nil)
            }
            if stillPending { return true }
            let boundary = DayBoundary(minutes: context.dayBoundaryMinutes)
            guard scheduledDay > boundary.logicalDate(for: now),
                  rule.tag.map({
                      isBadgeTargetTag($0, on: scheduledDay, context: context)
                  }) ?? true else { return false }
            // A real future pending occurrence keeps its snooze
            // even when its definition was deleted: it is judged
            // by its frozen version, not by whether the
            // definition is still active or enabled.
            if let exactPendingOccurrence = context.taskOccurrences.first(where: {
                $0.definitionID == definitionID
                    && $0.status == .pending
                    && calendar.startOfDay(for: $0.scheduledDay) == scheduledDay
            }) {
                guard let definition = displayDefinition(
                    for: exactPendingOccurrence, context: context)
                else { return false }
                let effectiveTags = EffectiveTaskValues(
                    definition: definition,
                    occurrence: exactPendingOccurrence).tags
                return rule.tag == nil
                    || effectiveTags.contains(rule.tag!)
            }
            // A snooze of a future occurrence that has not been
            // generated yet: keep it while the active definition
            // still schedules that day. A deleted definition
            // schedules nothing new, so it is not looked up here.
            guard let definition = context.taskDefinitions.first(where: {
                $0.id == definitionID && $0.isEnabled
            }) else { return false }
            guard rule.tag == nil
                    || definition.tags.contains(rule.tag!) else {
                return false
            }
            if definition.skipsNextIfPendingExists,
               hasPendingTask(forRepeatOriginID: definition.repeatOriginID, context: context) {
                return false
            }
            if (definition.skippedScheduledDays ?? []).contains(where: {
                calendar.startOfDay(for: $0) == scheduledDay
            }) {
                return false
            }
            return !TaskStore.occurrenceDates(for: definition, from: scheduledDay, through: scheduledDay).isEmpty
        }

        if userInfo["kind"] as? String == "siteTiming" {
            guard rule.individualEnabled else { return false }
            guard let entryID = userInfo["entryID"] as? String,
                  entryID.hasPrefix("site-"),
                  let itemID = UUID(uuidString: String(entryID.dropFirst(5))),
                  let item = context.items.first(where: { $0.id == itemID }),
                  item.isArchived != true, !item.isDoneToday, !item.isSkippedToday else {
                return false
            }
            if userInfo["phase"] as? String == "completion" {
                return item.isStartedToday
            }
            return !item.isStartedToday
        }
        if userInfo["kind"] as? String == "aggregate" {
            // Merged completion checks are individual notifications.
            guard rule.individualEnabled else { return false }
            let entryIDs = (userInfo["entryIDs"] as? String ?? "")
                .split(separator: ",").map(String.init)
            return entryIDs.contains {
                isCompletionEntryRemaining(
                    entryID: $0, context: context)
            }
        }
        if let chainStartText = userInfo["chainStart"] as? String,
           let chainStartEpoch = Double(chainStartText),
           isStopped(rule, chainStart: Date(timeIntervalSince1970: chainStartEpoch)) {
            return false
        }
        guard rule.aggregateEnabled else { return false }
        return hasCurrentRemaining(rule: rule, context: context, now: now)
    }

    /// 事前通知 candidates derived from the start chains
    /// in `groups`: for each start chain whose rule has a
    /// combination matching the target (「全体」 every
    /// target of the rule, 「なし」 a target with no tag,
    /// a tag within the rule's targets), one
    /// candidate per combination, that many minutes
    /// before the start moment. A fire time before the
    /// day's 通知開始時刻 or 日替わり時刻 is delayed to
    /// that floor and the body's あと○分 follows the real
    /// remainder; a delayed time at or past the start, or
    /// a fire time already past when this runs (the
    /// combination was registered, or the app opened,
    /// after it), produces nothing for that combination.
    /// Combinations outside the fixed choices and
    /// duplicates are ignored here, never dropped from
    /// the stored rule. The same target ringing at the
    /// same moment from several combinations (the floor
    /// can merge them) is one notification.
    private func preNotificationCandidateGroups(
        from groups: [[Candidate]],
        context: RemainingNotificationContext,
        now: Date
    ) -> [[Candidate]] {
        let boundary = DayBoundary(
            minutes: context.dayBoundaryMinutes)
        // One representative per start chain: its earliest
        // candidate. Repeats of the chain derive nothing.
        var chains: [String: Candidate] = [:]
        for candidate in groups.flatMap({ $0 })
        where candidate.phase == "start"
            && candidate.rule.individualEnabled
            && !candidate.rule.preNotifications.isEmpty {
            let key = "\(candidate.rule.id.uuidString)|\(candidate.entryID ?? candidate.occurrenceID?.uuidString ?? "-")|\(Int(candidate.chainStart.timeIntervalSince1970))"
            if let existing = chains[key],
               existing.date <= candidate.date {
                continue
            }
            chains[key] = candidate
        }
        var result: [Candidate] = []
        var seen = Set<String>()
        for chain in chains.values.sorted(by: {
            $0.chainStart < $1.chainStart
        }) {
            let start = chain.chainStart
            guard start > now else { continue }
            let logicalDay = chain.logicalDay
                ?? boundary.logicalDate(for: start)
            let floor = max(
                notificationFloor(
                    logicalDay: logicalDay,
                    context: context,
                    boundary: boundary) ?? .distantPast,
                boundary.actualStart(ofLogicalDay: logicalDay))
            var combinations = Set<RemainingPreNotification>()
            for combination in chain.rule.preNotifications
                .filter({
                    $0.isValidChoice
                        && $0.matches(
                            targetTags: chain.targetTags)
                })
                .sorted(by: {
                    $0.minutesBefore < $1.minutesBefore
                })
            where combinations.insert(combination).inserted {
                let fire = max(
                    start.addingTimeInterval(
                        -TimeInterval(
                            combination.minutesBefore * 60)),
                    floor)
                guard fire < start,
                      fire > now.addingTimeInterval(1)
                else { continue }
                let dedupeKey = "\(chain.rule.id.uuidString)|\(chain.entryID ?? "-")|\(Int(start.timeIntervalSince1970))|\(Int(fire.timeIntervalSince1970))"
                guard seen.insert(dedupeKey).inserted
                else { continue }
                let remainingMinutes = Int(
                    start.timeIntervalSince(fire) / 60)
                let startParts = Calendar.current
                    .dateComponents([.hour, .minute], from: start)
                var candidate = chain
                candidate.date = fire
                candidate.phase = "pre"
                candidate.isChainFirst = false
                candidate.isPreNotification = true
                candidate.immediateKeys = []
                candidate.checksUsedAfter = nil
                candidate.entryChecksUsedAfter = [:]
                candidate.bodyText =
                    "\(chain.taskText ?? "")はあと\(remainingMinutes)分で開始です（\(startParts.hour ?? 0):\(String(format: "%02d", startParts.minute ?? 0))開始）"
                result.append(candidate)
            }
        }
        return result.map { [$0] }
    }

    /// Allocation across groups (remaining rules and individual task
    /// definitions), in priority order:
    ///
    /// 1. Every group's earliest notification, soonest first. A task
    ///    starting soon is a group of its own, so its first
    ///    notification is reserved before any other group's repeats,
    ///    however long those repeats have been running. When there
    ///    are more groups than the budget, the soonest groups win.
    /// 2. Every remaining candidate in fire-date order. A nearer
    ///    repeat therefore always wins over a farther repeat or a
    ///    farther chain's first notification; no round-robin or
    ///    per-group cap may let a later notification take the slot
    ///    of an earlier one.
    /// 事前通知 are allocated only with what the other
    /// candidates leave: when the budget is full they are
    /// dropped first, and the start-time notification
    /// itself always keeps its place ahead of them.
    private func allocate(groups: [[Candidate]], budget: Int, now: Date) -> [Candidate] {
        guard budget > 0 else { return [] }
        let ordinaryGroups = groups.map {
            $0.filter { !$0.isPreNotification }
        }.filter { !$0.isEmpty }
        let selected = allocateOrdinary(
            groups: ordinaryGroups, budget: budget, now: now)
        let remaining = budget - selected.count
        guard remaining > 0 else { return selected }
        var seen = Set<String>()
        let pre = groups.flatMap { $0 }
            .filter { $0.isPreNotification }
            .sorted {
                if $0.date != $1.date { return $0.date < $1.date }
                return $0.key < $1.key
            }
            .filter { seen.insert($0.key).inserted }
            .prefix(remaining)
        return (selected + Array(pre)).sorted { $0.date < $1.date }
    }

    private func allocateOrdinary(groups: [[Candidate]], budget: Int, now: Date) -> [Candidate] {
        guard budget > 0 else { return [] }
        var selected: [Candidate] = []
        var selectedKeys = Set<String>()

        let sortedGroups = groups.map { $0.sorted { $0.date < $1.date } }.filter { !$0.isEmpty }

        func add(_ candidate: Candidate, group: Int) {
            guard selected.count < budget, !selectedKeys.contains(candidate.key) else { return }
            selected.append(candidate)
            selectedKeys.insert(candidate.key)
        }

        // Soonest first; a chain's first notification wins a tie
        // against a repeat firing at the same moment, and the
        // group index / key keep the order deterministic.
        func byPriority(_ lhs: (group: Int, candidate: Candidate),
                        _ rhs: (group: Int, candidate: Candidate)) -> Bool {
            if lhs.candidate.date != rhs.candidate.date {
                return lhs.candidate.date < rhs.candidate.date
            }
            if lhs.candidate.isChainFirst != rhs.candidate.isChainFirst {
                return lhs.candidate.isChainFirst
            }
            if lhs.group != rhs.group { return lhs.group < rhs.group }
            return lhs.candidate.key < rhs.candidate.key
        }

        let indexed = sortedGroups.enumerated().flatMap { group, candidates in
            candidates.map { (group: group, candidate: $0) }
        }

        // 1. Each group's earliest notification.
        for entry in sortedGroups.enumerated()
            .compactMap({ group, candidates in
                candidates.first.map { (group: group, candidate: $0) }
            })
            .sorted(by: byPriority) {
            add(entry.candidate, group: entry.group)
        }
        // 2. Everything else, soonest first.
        for entry in indexed.sorted(by: byPriority) {
            add(entry.candidate, group: entry.group)
        }
        return selected.sorted { $0.date < $1.date }
    }


    struct ChainDecision {
        var checksUsed: Int
        var immediateDate: Date?
        var scheduleStart: Date?
    }

    private struct ChainInfo {
        var key: String
        var groupKey: String
        var rule: RemainingNotificationRule
        var chainStart: Date
        var boundary: Date
        var remaining: Bool
        var pastCheckpointCount: Int
        var lastPastCheckpoint: Date?
        var nextCheckpoint: Date?
        var revivalEligible: Bool
        var started: Bool
        var checksUsed: Int
        /// Today's chain start (by the day-boundary logical day) has
        /// already passed when this chain is first observed, e.g.
        /// the rule time was just changed to 5:00 in the afternoon:
        /// notify immediately as today's chain instead of waiting
        /// for the next checkpoint or tomorrow.
        var forceImmediate: Bool = false
    }

    private static func chainStateKey(rule: RemainingNotificationRule, logicalDay: Date, chainStart: Date) -> String {
        "\(rule.id.uuidString)|day|\(Int(logicalDay.timeIntervalSince1970))|\(Int(chainStart.timeIntervalSince1970))"
    }

    private static func taskChainStateKey(rule: RemainingNotificationRule, definitionID: UUID, scheduledDay: Date, chainStart: Date) -> String {
        "\(rule.id.uuidString)|task|\(definitionID.uuidString)|\(Int(scheduledDay.timeIntervalSince1970))|\(Int(chainStart.timeIntervalSince1970))"
    }

    /// Checkpoint arithmetic for one chain. The maximum count means
    /// "how many checkpoints after the chain starts", so this only
    /// reports which checkpoints have passed; the caller decides whether
    /// they count (they do not when nothing remained at the time).
    private func checkpointInfo(rule: RemainingNotificationRule,
                                chainStart: Date,
                                boundary: Date,
                                now: Date) -> (pastCount: Int, lastPast: Date?, next: Date?) {
        let maxCount = rule.maxCount ?? Int.max
        guard maxCount > 0, chainStart <= boundary else { return (0, nil, nil) }
        guard rule.intervalMinutes != nil else {
            return chainStart <= now ? (1, chainStart, nil) : (0, nil, chainStart)
        }
        if chainStart > now {
            return (0, nil, chainStart)
        }
        let actualPastCount = rule.checkpointCount(start: chainStart, through: now)
        let pastCount = min(actualPastCount, maxCount)
        let lastPast = rule.checkpointDate(start: chainStart, index: max(0, pastCount - 1))
        var next: Date?
        if actualPastCount < maxCount,
           let candidate = rule.checkpointDate(start: chainStart, index: actualPastCount),
           candidate <= boundary {
            next = candidate
        }
        return (pastCount, lastPast, next)
    }

    /// Observes the current remaining state for every active chain and
    /// decides revival behaviour:
    ///
    /// - Remaining returned from zero and a checkpoint remains today:
    ///   wait for that checkpoint; earlier checkpoints that passed while
    ///   nothing remained do not consume the maximum count.
    /// - Remaining returned from zero and no checkpoint remains today:
    ///   notify immediately, as a new start.
    /// - Several rules for the same target are checkpoints of one
    ///   another, so only one immediate revival notification is made.
    ///
    /// Manual stops are excluded before this point and are never revived
    /// by remaining items returning.
    private func updateChainStates(context: RemainingNotificationContext, now: Date, deliveredChainKeys: Set<String> = []) -> [String: ChainDecision] {
        let calendar = Calendar.current
        let boundary = DayBoundary(minutes: context.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: now)
        let endOfLogicalToday = boundary.actualStart(
            ofLogicalDay: calendar.date(byAdding: .day, value: 1, to: logicalToday) ?? logicalToday
        ).addingTimeInterval(-1)
        var states = settings.chainStates ?? [:]
        var infos: [ChainInfo] = []

        func makeInfo(key: String,
                      groupKey: String,
                      rule: RemainingNotificationRule,
                      chainStart: Date,
                      chainBoundary: Date,
                      remaining: Bool,
                      isCurrentLogicalDay: Bool = false,
                      heldStart: Date? = nil,
                      allRemainingCreatedAfter: (Date) -> Bool) -> ChainInfo {
            let previous = states[key]
            // 過ごし方ごとの通知開始時刻: checkpoints are
            // counted from the held start, so nothing before
            // the floor counts as a passed checkpoint and no
            // immediate notification is forced before it.
            // The chain's identity stays its own start.
            let heldStart = heldStart ?? chainStart
            let effectiveStart = max(
                previous?.revivalStartAt ?? heldStart, heldStart)
            let checkpoints = checkpointInfo(rule: rule, chainStart: effectiveStart, boundary: chainBoundary, now: now)
            var revivalEligible = false
            var started = false
            var checksUsed = 0
            if remaining {
                if previous?.lastRemaining == false {
                    revivalEligible = true
                } else if previous?.started == true || previous?.revivalStartAt != nil {
                    started = true
                    checksUsed = max(previous?.checksUsed ?? 0, checkpoints.pastCount)
                } else if checkpoints.pastCount > 0, let lastPast = checkpoints.lastPast {
                    if previous?.lastRemaining == true, (previous?.lastObservedAt ?? .distantPast) <= lastPast {
                        started = true
                        checksUsed = checkpoints.pastCount
                    } else if allRemainingCreatedAfter(lastPast) {
                        revivalEligible = true
                    } else {
                        started = true
                        checksUsed = checkpoints.pastCount
                    }
                }
                if let maxCount = rule.maxCount {
                    checksUsed = min(checksUsed, maxCount)
                }
            }
            // Today's chain whose start has already passed (by
            // the day-boundary logical day) starts notifying
            // immediately when it is first observed in that
            // state: the rule time or boundary was just changed,
            // the task was added after its start time, or the app
            // was not opened before the start. The old condition
            // also required an empty state store or an earlier
            // observation today under a different start, so in
            // the ordinary case (states from yesterday, first
            // open after the start) nothing was sent and a
            // no-repeat chain never notified at all. A chain that
            // already delivered, or was already started/revived,
            // is not forced again.
            let deliveredKey =
                "\(rule.id.uuidString)|\(Int(chainStart.timeIntervalSince1970))"
            let forceImmediate = remaining
                && isCurrentLogicalDay && heldStart <= now
                && now <= chainBoundary
                && previous?.started != true
                && previous?.revivalUsed != true
                && !deliveredChainKeys.contains(deliveredKey)
            return ChainInfo(
                key: key,
                groupKey: groupKey,
                rule: rule,
                chainStart: chainStart,
                boundary: chainBoundary,
                remaining: remaining,
                pastCheckpointCount: checkpoints.pastCount,
                lastPastCheckpoint: checkpoints.lastPast,
                nextCheckpoint: checkpoints.next,
                revivalEligible: revivalEligible && previous?.revivalUsed != true,
                started: started,
                checksUsed: checksUsed,
                forceImmediate: forceImmediate
            )
        }

        // Day-kind selection is judged per occurrence day,
        // cached by day: a normal-day overall rule and a
        // rest-day overall rule each observe only their own
        // days' chains, and a task-tag rule blocks the
        // overall fallback only on the days it applies to.
        var enabledTaskTagsByDay: [Date: Set<String>] = [:]
        func enabledTaskTags(on day: Date) -> Set<String> {
            if let cached = enabledTaskTagsByDay[day] {
                return cached
            }
            let tags = tagsWithEnabledTaskRule(
                on: day, context: context)
            enabledTaskTagsByDay[day] = tags
            return tags
        }
        for rule in settings.rules where rule.isEnabled && !settings.stoppedRuleIDs.contains(rule.id.uuidString) {
            // Task timing chains: a task-tag rule covers its tag;
            // the overall rule chosen for that day covers every
            // other task, like sites. The overall rule also
            // keeps its remaining chain below, so it does not
            // continue here.
            let taskRuleTag = isTaskRule(rule, context: context)
                ? rule.tag : nil
            if rule.individualEnabled,
               taskRuleTag != nil || rule.tag == nil {
                for card in context.taskCards {
                    // A started occurrence is in its completion phase;
                    // revival observation resumes when it completes/skips.
                    if card.isPending, card.occurrence.startedAt != nil { continue }
                    // No start time means no start notification chain;
                    // the task still counts for overall remaining
                    // notifications. The occurrence's effective
                    // values decide, not the definition's.
                    guard card.effective.hasStartTime else { continue }
                    let scheduledDay = calendar.startOfDay(for: card.occurrence.scheduledDay)
                    // A dateless task's chain belongs to today,
                    // matching candidate generation.
                    let effectiveDay = card.effective.hasScheduledDate
                        ? card.occurrence.effectiveDay : logicalToday
                    guard effectiveDay <= logicalToday else {
                        continue
                    }
                    // One task, one rule: the highest tag
                    // it carries that has an enabled rule
                    // that day decides; the overall rule
                    // covers it only when no carried tag
                    // has one.
                    let assignedTag = assignedTaskTag(
                        tags: card.effective.tags,
                        tagsWithEnabledRule:
                            enabledTaskTags(on: effectiveDay),
                        context: context)
                    if let taskRuleTag {
                        guard assignedTag == taskRuleTag,
                              ruleApplies(rule, on: effectiveDay,
                                          context: context),
                              isBadgeTargetTag(
                                taskRuleTag, on: effectiveDay,
                                context: context) else {
                            continue
                        }
                    } else {
                        guard rule.id == overallIndividualRule(
                                on: effectiveDay,
                                context: context)?.id,
                              assignedTag == nil else {
                            continue
                        }
                    }
                    let start = boundary.notificationStart(
                        scheduledDay: effectiveDay,
                        hour: card.effective.hour,
                        minute: card.effective.minute
                    )
                    guard !isStoppedTask(
                        rule,
                        occurrenceID: card.occurrence.id.uuidString,
                        definitionID: card.definition.id,
                        scheduledDay: scheduledDay,
                        chainStart: start
                    ) else { continue }
                    var chainBoundary = chainBoundaryDate(rule: rule, scheduledDay: effectiveDay, boundary: boundary)
                    // The next occurrence of the same definition replaces
                    // this chain, matching candidate generation. A
                    // next occurrence that already exists starts at
                    // its effective time (and does not replace this
                    // chain when it has no start time); one that has
                    // not been generated yet follows the definition.
                    let nextStarts = nextTaskStarts(
                        definitionID: card.occurrence.definitionID,
                        after: scheduledDay,
                        logicalToday: logicalToday,
                        context: context,
                        boundary: boundary
                    ).filter { $0 > start }
                    if let nextStart = nextStarts.min() {
                        chainBoundary = min(chainBoundary, nextStart.addingTimeInterval(-1))
                        // A next occurrence held by its day's
                        // 通知開始時刻 also stops this chain at
                        // the end of its own logical day, so it
                        // does not repeat into the held morning.
                        if let cap = heldMorningCap(
                            nextChainStart: nextStart,
                            nextLogicalDay: boundary.logicalDate(
                                for: nextStart),
                            context: context,
                            boundary: boundary) {
                            chainBoundary = min(chainBoundary, cap)
                        }
                    }
                    if card.effective.autoExpires,
                       let deadline = card.effective.deadlineDate(
                           effectiveDay: effectiveDay, boundary: boundary) {
                        chainBoundary = min(chainBoundary, deadline.addingTimeInterval(-1))
                    }
                    let createdAt = card.definition.createdAt
                    infos.append(makeInfo(
                        key: Self.taskChainStateKey(rule: rule, definitionID: card.definition.id, scheduledDay: scheduledDay, chainStart: start),
                        groupKey: "task|\(card.definition.id.uuidString)|\(Int(scheduledDay.timeIntervalSince1970))",
                        rule: rule,
                        chainStart: start,
                        chainBoundary: chainBoundary,
                        remaining: card.isPending,
                        isCurrentLogicalDay: effectiveDay == logicalToday,
                        heldStart: delayedChainStart(
                            start, logicalDay: effectiveDay,
                            context: context, boundary: boundary),
                        allRemainingCreatedAfter: { createdAt > $0 }
                    ))
                }
                // Completed/skipped occurrences above are observed as
                // zero, so reopening one is recognised as a revival. A
                // brand-new task is recognised by its creation time.
                if taskRuleTag != nil { continue }
            }

            // まとめ通知 off: no remaining chain to observe. Skipping
            // also keeps this rule out of the same-target revival
            // group, so it cannot suppress another rule's まとめ.
            guard rule.aggregateEnabled, taskRuleTag == nil else { continue }

            // Current chain: today's chain once it has started, otherwise
            // yesterday's until-stopped chain if it is still the active one.
            var chains: [(logicalDay: Date, start: Date)] = []
            for offset in -1...1 {
                guard let logicalDay = calendar.date(byAdding: .day, value: offset, to: logicalToday),
                      ruleApplies(rule, on: logicalDay, context: context),
                      isBadgeTarget(logicalDay: logicalDay, rule: rule, context: context) else { continue }
                chains.append((logicalDay, boundary.notificationStart(scheduledDay: logicalDay, hour: rule.hour, minute: rule.minute)))
            }
            chains.sort { $0.start < $1.start }
            guard let current = chains.last(where: { $0.start <= now }) ?? chains.first(where: { $0.logicalDay == logicalToday }) else {
                continue
            }
            if rule.stopMode == .sameDay, current.logicalDay < logicalToday {
                continue
            }
            guard !isStopped(rule, chainStart: current.start) else { continue }
            var chainBoundary = chainBoundaryDate(rule: rule, scheduledDay: current.logicalDay, boundary: boundary)
            if let next = chains.filter({ $0.start > current.start })
                .min(by: { $0.start < $1.start }) {
                chainBoundary = min(chainBoundary, next.start.addingTimeInterval(-1))
                if let cap = heldMorningCap(
                    nextChainStart: next.start,
                    nextLogicalDay: next.logicalDay,
                    context: context, boundary: boundary) {
                    chainBoundary = min(chainBoundary, cap)
                }
            }
            let remaining = hasRemaining(rule: rule, logicalDay: current.logicalDay, context: context, now: now)
            let scopedRemainingItems = scopedItems(rule: rule, logicalDay: current.logicalDay, context: context)
                .filter { !$0.isDoneToday && !$0.isSkippedToday }
            let scopedRemainingTasks = scopedPendingTasks(
                rule: rule,
                logicalDay: current.logicalDay,
                context: context,
                through: logicalToday
            )
            infos.append(makeInfo(
                key: Self.chainStateKey(rule: rule, logicalDay: current.logicalDay, chainStart: current.start),
                groupKey: "remaining|\(rule.tag ?? "__overall__")|\(rule.scope.rawValue)|\(rule.includeOptional)",
                rule: rule,
                chainStart: current.start,
                chainBoundary: chainBoundary,
                remaining: remaining,
                isCurrentLogicalDay: current.logicalDay == logicalToday,
                heldStart: delayedChainStart(
                    current.start, logicalDay: current.logicalDay,
                    context: context, boundary: boundary),
                allRemainingCreatedAfter: { checkpoint in
                    let itemDates = scopedRemainingItems.map { $0.createdAt ?? .distantPast }
                    let taskDates = scopedRemainingTasks.map(\.definition.createdAt)
                    let dates = itemDates + taskDates
                    return !dates.isEmpty && dates.allSatisfy { $0 > checkpoint }
                }
            ))
        }

        // One immediate revival per target group, and only when no
        // checkpoint for that target remains today.
        var immediateKeys = Set<String>()
        for (groupKey, group) in Dictionary(grouping: infos, by: \.groupKey) {
            _ = groupKey
            let hasCheckpointToday = group.contains { info in
                guard let next = info.nextCheckpoint else { return false }
                return next <= endOfLogicalToday
            }
            let candidates = group.filter {
                $0.remaining && now <= $0.boundary
                    && ($0.forceImmediate
                        || (!hasCheckpointToday && $0.revivalEligible
                            && $0.pastCheckpointCount > 0))
            }
            if let chosen = candidates.max(by: { $0.chainStart < $1.chainStart }) {
                immediateKeys.insert(chosen.key)
            }
        }

        let immediateGroupKeys = Set(infos.filter { immediateKeys.contains($0.key) }.map(\.groupKey))
        var decisions: [String: ChainDecision] = [:]
        for info in infos {
            let immediate = immediateKeys.contains(info.key)
            let groupRevived = immediateGroupKeys.contains(info.groupKey)
            let previousRevivalStart = states[info.key]?.revivalStartAt
            decisions[info.key] = ChainDecision(
                // Other rules for the same target do not also notify for
                // this revival; their next day's chain is unaffected.
                checksUsed: groupRevived && !immediate ? (info.rule.maxCount ?? Int.max) : info.checksUsed,
                immediateDate: immediate ? now.addingTimeInterval(2) : nil,
                scheduleStart: immediate ? now.addingTimeInterval(2) : previousRevivalStart
            )
            states[info.key] = RemainingNotificationChainState(
                lastRemaining: info.remaining,
                lastObservedAt: now,
                started: info.remaining && (info.started || groupRevived),
                checksUsed: info.remaining ? info.checksUsed : 0,
                revivalUsed: info.remaining && (groupRevived || (states[info.key]?.revivalUsed == true && info.started)),
                revivalStartAt: info.remaining
                    ? (immediate ? now.addingTimeInterval(2) : previousRevivalStart)
                    : nil
            )
        }
        // Keep only recent observation state.
        let cutoff = now.addingTimeInterval(-7 * 24 * 60 * 60)
        states = states.filter { $0.value.lastObservedAt >= cutoff }
        if states.count > 200 {
            let kept = states.sorted { $0.value.lastObservedAt > $1.value.lastObservedAt }.prefix(200)
            states = Dictionary(uniqueKeysWithValues: Array(kept))
        }
        if settings.chainStates != states {
            settings.chainStates = states
        }
        return decisions
    }

    /// Candidates for an overall or normal-tag rule. Chain starts are
    /// placed inside each logical day (the day boundary shifts both the
    /// weekday used for badge targeting and the same-day end).
    private func remainingCandidates(for rule: RemainingNotificationRule, context: RemainingNotificationContext, now: Date, limit: Int, decisions: [String: ChainDecision] = [:]) -> [Candidate] {
        let calendar = Calendar.current
        let boundary = DayBoundary(minutes: context.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: now)

        var chains: [(logicalDay: Date, start: Date)] = []
        // Yesterday is included so an until-stopped chain that crossed the
        // logical day boundary can continue. The horizon is bounded because
        // future remaining state is necessarily an assumption; reservations
        // are replenished whenever the app observes a state change.
        for offset in -1...400 {
            guard let logicalDay = calendar.date(byAdding: .day, value: offset, to: logicalToday),
                  ruleApplies(rule, on: logicalDay, context: context),
                  isBadgeTarget(logicalDay: logicalDay, rule: rule, context: context) else { continue }
            let start = boundary.notificationStart(scheduledDay: logicalDay, hour: rule.hour, minute: rule.minute)
            chains.append((logicalDay, start))
        }

        var result: [Candidate] = []
        for (index, chain) in chains.enumerated() {
            let nextStart = index + 1 < chains.count ? chains[index + 1].start : nil
            if rule.stopMode == .sameDay, chain.logicalDay < logicalToday {
                continue
            }
            if rule.stopMode == .untilStoppedOrCompleted, let nextStart, nextStart <= now {
                // This chain has already been superseded by the next start.
                continue
            }
            if isStopped(rule, chainStart: chain.start) { continue }
            guard hasRemaining(rule: rule, logicalDay: chain.logicalDay, context: context, now: now) else { continue }

            var chainBoundary = chainBoundaryDate(
                rule: rule,
                scheduledDay: chain.logicalDay,
                boundary: boundary
            )
            if let nextStart {
                // At the next start, the old chain is discarded and the new
                // chain begins. An occurrence exactly at that time belongs
                // to the new chain only.
                chainBoundary = min(chainBoundary, nextStart.addingTimeInterval(-1))
                // A next chain held by its day's 通知開始時刻
                // also stops this chain at the end of its own
                // logical day, so it does not repeat into the
                // held morning.
                if let cap = heldMorningCap(
                    nextChainStart: nextStart,
                    nextLogicalDay: chains[index + 1].logicalDay,
                    context: context, boundary: boundary) {
                    chainBoundary = min(chainBoundary, cap)
                }
            }
            let decision = decisions[Self.chainStateKey(rule: rule, logicalDay: chain.logicalDay, chainStart: chain.start)]
            // 過ごし方ごとの通知開始時刻: ringing starts at
            // the later of the rule's start and the day's
            // floor. A revival start recorded before the
            // floor was set does not ring before it either;
            // an immediate date before the floor is dropped
            // in favour of the floor itself.
            let heldStart = delayedChainStart(
                chain.start, logicalDay: chain.logicalDay,
                context: context, boundary: boundary)
            appendChainCandidates(
                rule: rule,
                chainStart: chain.start,
                boundary: chainBoundary,
                now: now,
                perChainLimit: limit,
                initialCount: decision?.checksUsed,
                immediateDate: decision?.immediateDate.flatMap {
                    $0 >= heldStart ? $0 : nil
                },
                scheduleStart: max(
                    decision?.scheduleStart ?? heldStart,
                    heldStart),
                snooze: snoozeState(
                    rule: rule, chainStart: chain.start),
                logicalDay: chain.logicalDay,
                into: &result
            )
            if chain.start > now.addingTimeInterval(48 * 60 * 60), result.count >= limit {
                break
            }
        }
        return trimmedCandidates(result, limit: limit, now: now)
    }

    /// All task timing chains: each enabled task-tag rule for
    /// its tag, plus the overall rule for every other task (the
    /// same fallback sites use), so a task with a start time
    /// notifies at that time even without a task-tag rule.
    private func taskTimingCandidateGroups(context: RemainingNotificationContext, now: Date, limit: Int, decisions: [String: ChainDecision] = [:]) -> [[Candidate]] {
        var groups: [[Candidate]] = []
        for rule in settings.rules
        where rule.isEnabled && rule.individualEnabled
            && !settings.stoppedRuleIDs.contains(rule.id.uuidString)
            && isTaskRule(rule, context: context) {
            groups += taskCandidateGroups(
                for: rule, tag: rule.tag, context: context, now: now,
                limit: limit, decisions: decisions)
        }
        // Every overall individual rule is offered; each
        // chain is kept only by the rule chosen for its
        // occurrence day (see `covers` below), so a
        // normal-day rule and a rest-day rule split the
        // days without duplicating a chain.
        for rule in settings.rules
        where rule.isEnabled && rule.individualEnabled
            && rule.tag == nil
            && !settings.stoppedRuleIDs.contains(rule.id.uuidString) {
            groups += taskCandidateGroups(
                for: rule, tag: nil, context: context, now: now,
                limit: limit, decisions: decisions)
        }
        return groups
    }

    /// Candidates for one task timing rule, grouped by task
    /// definition. `tag` is the task tag the rule covers; nil is
    /// an overall rule covering, on the days it is the chosen
    /// overall individual rule, tasks whose tag has no enabled
    /// task-tag rule applying that day. Each occurrence first has a start phase
    /// ("○○の時間です", repeated until start is pressed) and,
    /// once started, a completion phase counted from the actual
    /// start tap plus the estimate. Future occurrences that have
    /// not been generated yet are assumed from the definition's
    /// repeat schedule.
    private func taskCandidateGroups(for rule: RemainingNotificationRule, tag: String?, context: RemainingNotificationContext, now: Date, limit: Int, decisions: [String: ChainDecision] = [:]) -> [[Candidate]] {
        let calendar = Calendar.current
        let boundary = DayBoundary(minutes: context.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: now)
        // Coverage is judged on the occurrence's logical
        // day, cached by day (assumed future occurrences
        // span many days): a task-tag rule covers only the
        // days its 対象の日 matches, and an overall rule
        // covers only the days it is the chosen overall
        // individual rule and no task-tag rule applying
        // that day blocks the fallback.
        var enabledTaskTagsByDay: [Date: Set<String>] = [:]
        var overallRuleIDByDay: [Date: UUID?] = [:]
        func covers(_ effectiveTags: [String],
                    on day: Date) -> Bool {
            let enabledTags: Set<String>
            if let cached = enabledTaskTagsByDay[day] {
                enabledTags = cached
            } else {
                enabledTags = tagsWithEnabledTaskRule(
                    on: day, context: context)
                enabledTaskTagsByDay[day] = enabledTags
            }
            // One task, one rule: the highest carried tag
            // with an enabled rule that day decides, and
            // the overall rule covers the task only when
            // no carried tag has one.
            let assignedTag = assignedTaskTag(
                tags: effectiveTags,
                tagsWithEnabledRule: enabledTags,
                context: context)
            if let tag {
                return assignedTag == tag
                    && ruleApplies(rule, on: day, context: context)
            }
            let overallID: UUID?
            if let cached = overallRuleIDByDay[day] {
                overallID = cached
            } else {
                overallID = overallIndividualRule(
                    on: day, context: context)?.id
                overallRuleIDByDay[day] = overallID
            }
            guard overallID == rule.id else { return false }
            return assignedTag == nil
        }

        struct Chain {
            var definition: TaskDefinition
            /// The occurrence's effective values (definition
            /// values with its overrides applied). For an assumed
            /// future occurrence there is no occurrence yet, so
            /// these are the definition values.
            var effective: EffectiveTaskValues
            var scheduledDay: Date
            var effectiveDay: Date
            var occurrenceID: UUID
            var start: Date
            var startedAt: Date?
        }

        // Chains are collected by tag alone and filtered by
        // day coverage below, so the next occurrence still
        // ends this chain even when that occurrence's day
        // belongs to the other kind's rule.
        func tagMatches(_ effectiveTags: [String]) -> Bool {
            tag.map { effectiveTags.contains($0) } ?? true
        }
        var chainsByDefinition: [UUID: [Chain]] = [:]
        var existingKeys = Set<String>()
        for card in context.taskCards where card.isRemainingToday {
            let scheduledDay = calendar.startOfDay(for: card.occurrence.scheduledDay)
            // Recorded even when this rule does not cover the
            // occurrence's effective tag, so the assumed-future
            // pass below does not invent a second chain for a
            // day whose real occurrence follows another tag.
            // A manually created occurrence is a separate task
            // and does not suppress the scheduled occurrence's
            // chain for the same day.
            if !card.occurrence.manuallyCreated {
                existingKeys.insert("\(card.definition.id.uuidString)|\(scheduledDay.timeIntervalSince1970)")
            }
            // No start time and not started: no start notification.
            // Once started, completion checks still apply.
            guard card.effective.hasStartTime
                    || card.occurrence.startedAt != nil else { continue }
            // A dateless task has no start chain; once
            // started, its completion chain belongs to
            // today, not to its anchor day.
            let effectiveDay = card.effective.hasScheduledDate
                ? card.occurrence.effectiveDay : logicalToday
            guard tagMatches(card.effective.tags) else { continue }
            let start = card.effective.scheduledStartDate(
                    effectiveDay: effectiveDay, boundary: boundary)
                ?? card.occurrence.startedAt
                ?? boundary.actualStart(ofLogicalDay: effectiveDay)
            chainsByDefinition[card.definition.id, default: []].append(
                Chain(definition: card.definition,
                      effective: card.effective,
                      scheduledDay: scheduledDay,
                      effectiveDay: effectiveDay,
                      occurrenceID: card.occurrence.id, start: start,
                      startedAt: card.occurrence.startedAt)
            )
        }
        // Future pending occurrences (for example moved to a later day)
        // get their own chain on their scheduled day. They are
        // judged by their display definition, so one left
        // behind by a deleted definition still gets its
        // individual notification, with the text, time and tag
        // of its frozen version.
        for occurrence in context.taskOccurrences where occurrence.status == .pending {
            guard let definition = displayDefinition(
                for: occurrence, context: context)
            else { continue }
            let effective = EffectiveTaskValues(
                definition: definition, occurrence: occurrence)
            let scheduledDay = calendar.startOfDay(for: occurrence.scheduledDay)
            let effectiveDay = occurrence.effectiveDay
            guard effective.hasScheduledDate,
                  effectiveDay > logicalToday else { continue }
            let key = "\(definition.id.uuidString)|\(scheduledDay.timeIntervalSince1970)"
            guard occurrence.manuallyCreated
                    || !existingKeys.contains(key) else { continue }
            // Recorded even when this rule does not cover the
            // occurrence's effective tag (see the card pass).
            // Manual occurrences do not record the key, so the
            // scheduled occurrence for the same day still gets
            // its own assumed chain below.
            if !occurrence.manuallyCreated {
                existingKeys.insert(key)
            }
            guard tagMatches(effective.tags) else { continue }
            guard effective.hasStartTime
                    || occurrence.startedAt != nil else { continue }
            chainsByDefinition[definition.id, default: []].append(
                Chain(definition: definition,
                      effective: effective,
                      scheduledDay: scheduledDay,
                      effectiveDay: effectiveDay,
                      occurrenceID: occurrence.id,
                      start: effective.scheduledStartDate(
                              effectiveDay: effectiveDay,
                              boundary: boundary)
                          ?? occurrence.startedAt
                          ?? boundary.actualStart(
                              ofLogicalDay: effectiveDay),
                      startedAt: occurrence.startedAt)
            )
        }
        // Assumed future occurrences come from active
        // definitions only: a deleted definition schedules
        // nothing new, however many pending occurrences it
        // left behind above.
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: logicalToday),
           let horizon = calendar.date(byAdding: .day, value: 400, to: logicalToday) {
            for definition in context.taskDefinitions where tagMatches(definition.tags) && definition.generatesOccurrences {
                // Judged once per definition, not once per
                // assumed day: the answer cannot change
                // within this pass.
                let blockedByPending =
                    definition.skipsNextIfPendingExists
                    && hasPendingTask(
                        forRepeatOriginID: definition.repeatOriginID,
                        context: context)
                for scheduledDay in TaskStore.occurrenceDates(for: definition, from: tomorrow, through: horizon) {
                    let key = "\(definition.id.uuidString)|\(scheduledDay.timeIntervalSince1970)"
                    guard !existingKeys.contains(key) else { continue }
                    if (definition.skippedScheduledDays ?? []).contains(where: {
                        calendar.startOfDay(for: $0) == scheduledDay
                    }) {
                        continue
                    }
                    if blockedByPending {
                        continue
                    }
                    // No start time: no start notification for
                    // assumed future occurrences either. A
                    // dateless one-off has no start chain at
                    // all, however its stored time reads.
                    guard definition.hasStartTimeValue,
                          !definition.isDatelessOneOff else { continue }
                    let start = boundary.notificationStart(
                        scheduledDay: scheduledDay,
                        hour: definition.hour,
                        minute: definition.minute
                    )
                    chainsByDefinition[definition.id, default: []].append(
                        Chain(
                            definition: definition,
                            effective: EffectiveTaskValues(
                                definition: definition),
                            scheduledDay: scheduledDay,
                            effectiveDay: scheduledDay,
                            occurrenceID: Self.assumedOccurrenceID(definitionID: definition.id, scheduledDay: scheduledDay),
                            start: start,
                            startedAt: nil
                        )
                    )
                }
            }
        }

        var groups: [[Candidate]] = []
        for chains in chainsByDefinition.values {
            // A task-tag rule follows its tag's target days; the
            // overall fallback notifies on the task's own day,
            // like a site's individual chain under the overall
            // rule.
            let sortedChains = chains.sorted { $0.start < $1.start }
            let badgeChains = sortedChains
                .filter { chain in
                    covers(chain.effective.tags,
                           on: chain.effectiveDay)
                        && (tag.map {
                            isBadgeTargetTag(
                                $0, on: chain.effectiveDay,
                                context: context)
                        } ?? true)
                }
            var result: [Candidate] = []
            for chain in badgeChains {
                // The next occurrence replaces this chain
                // even when its day belongs to another rule.
                let nextChain = sortedChains
                    .first { $0.start > chain.start }
                let nextStart = nextChain?.start
                // "当日中" is judged by the day the occurrence
                // belongs to now (effectiveDay), not its original
                // scheduled day: an occurrence postponed to today
                // is today's occurrence and must notify today.
                if rule.stopMode == .sameDay, chain.effectiveDay < logicalToday {
                    continue
                }
                if rule.stopMode == .untilStoppedOrCompleted, let nextStart, nextStart <= now,
                   chain.startedAt == nil {
                    continue
                }
                var chainBoundary = chainBoundaryDate(
                    rule: rule,
                    scheduledDay: chain.effectiveDay,
                    boundary: boundary
                )
                if let nextChain {
                    chainBoundary = min(chainBoundary, nextChain.start.addingTimeInterval(-1))
                    // A next occurrence held by its day's
                    // 通知開始時刻 also stops this chain at
                    // the end of its own logical day, so it
                    // does not repeat into the held morning.
                    if let cap = heldMorningCap(
                        nextChainStart: nextChain.start,
                        nextLogicalDay: nextChain.effectiveDay,
                        context: context, boundary: boundary) {
                        chainBoundary = min(chainBoundary, cap)
                    }
                }
                if chain.effective.autoExpires,
                   let deadline = chain.effective.deadlineDate(
                       effectiveDay: chain.effectiveDay, boundary: boundary) {
                    chainBoundary = min(chainBoundary, deadline.addingTimeInterval(-1))
                }
                let entryID = "task-\(chain.occurrenceID.uuidString)"
                if let startedAt = chain.startedAt {
                    if isStoppedTiming(rule, entryID: entryID, phase: "completion", chainStart: startedAt) {
                        continue
                    }
                    appendCompletionCandidates(
                        rule: rule,
                        startedAt: startedAt,
                        estimateMinutes: chain.effective.estimateMinutes,
                        boundary: chainBoundary,
                        now: now,
                        limit: limit,
                        title: chain.effective.text,
                        notificationKind: "task",
                        entryID: entryID,
                        logicalDay: chain.effectiveDay,
                        occurrenceID: chain.occurrenceID,
                        definitionID: chain.definition.id,
                        scheduledDay: chain.scheduledDay,
                        heldUntil: notificationFloor(
                            logicalDay: chain.effectiveDay,
                            context: context,
                            boundary: boundary),
                        into: &result
                    )
                } else {
                    if isStoppedTask(
                        rule,
                        occurrenceID: chain.occurrenceID.uuidString,
                        definitionID: chain.definition.id,
                        scheduledDay: chain.scheduledDay,
                        chainStart: chain.start
                    ) || isStoppedTiming(rule, entryID: entryID, phase: "start", chainStart: chain.start) {
                        continue
                    }
                    let decision = decisions[Self.taskChainStateKey(rule: rule, definitionID: chain.definition.id, scheduledDay: chain.scheduledDay, chainStart: chain.start)]
                    // 開始時刻ちょうどの個別通知も未完了通知
                    // として、その日の通知開始時刻まで止める。
                    let heldStart = delayedChainStart(
                        chain.start,
                        logicalDay: chain.effectiveDay,
                        context: context, boundary: boundary)
                    appendChainCandidates(
                        rule: rule,
                        chainStart: chain.start,
                        boundary: chainBoundary,
                        now: now,
                        perChainLimit: limit,
                        initialCount: decision?.checksUsed,
                        immediateDate: decision?.immediateDate
                            .flatMap {
                                $0 >= heldStart ? $0 : nil
                            },
                        scheduleStart: max(
                            decision?.scheduleStart ?? heldStart,
                            heldStart),
                        snooze: snoozeState(
                            rule: rule, entryID: entryID,
                            phase: "start",
                            chainStart: chain.start,
                            definitionID: chain.definition.id,
                            scheduledDay: chain.scheduledDay),
                        occurrenceID: chain.occurrenceID,
                        definitionID: chain.definition.id,
                        scheduledDay: chain.scheduledDay,
                        taskText: chain.effective.text,
                        bodyText: "\(chain.effective.text)の時間です",
                        notificationKind: "task",
                        phase: "start",
                        entryID: entryID,
                        logicalDay: chain.effectiveDay,
                        targetTags: chain.effective.tags,
                        into: &result
                    )
                }
                if chain.start > now.addingTimeInterval(48 * 60 * 60), result.count >= limit {
                    break
                }
            }
            let group = trimmedCandidates(result, limit: limit, now: now)
            if !group.isEmpty {
                groups.append(group)
            }
        }
        return groups.sorted { ($0.first?.date ?? .distantFuture) < ($1.first?.date ?? .distantFuture) }
    }

    /// The rule supplying repeat/stop settings for a site's
    /// individual chain on `logicalDay`: the highest tag in
    /// tag-list order that has an enabled normal-tag rule
    /// applying that day, otherwise the first enabled
    /// overall rule applying that day, otherwise a one-shot
    /// implicit rule (start once, completion once at the
    /// estimate). A tag rule for the other kind of day does
    /// not block the overall fallback on this day.
    private func assignedRule(
        for item: LinkItem,
        on logicalDay: Date,
        context: RemainingNotificationContext
    ) -> RemainingNotificationRule {
        let enabled = settings.rules.filter {
            $0.isEnabled
                && !settings.stoppedRuleIDs.contains($0.id.uuidString)
                && ruleApplies($0, on: logicalDay, context: context)
        }
        let itemTags = item.tagNames.isEmpty ? ["なし"] : item.tagNames
        let orderedTags = context.tagOrder.filter { itemTags.contains($0) }
            + itemTags.filter { !context.tagOrder.contains($0) }
        for tag in orderedTags {
            if let rule = enabled.first(where: { $0.tag == tag && !context.taskTags.contains(tag) }) {
                return rule
            }
        }
        if let overall = enabled.first(where: { $0.tag == nil && $0.individualEnabled }) {
            return overall
        }
        if let overall = enabled.first(where: { $0.tag == nil }) {
            // Overall rules exist but every one has 個別通知 off:
            // return one so the caller suppresses the chain instead
            // of falling back to the implicit one-shot rule.
            return overall
        }
        var rule = RemainingNotificationRule()
        rule.id = Self.assumedOccurrenceID(
            definitionID: item.id,
            scheduledDay: Date(timeIntervalSince1970: 0))
        rule.tag = orderedTags.first
        rule.intervalMinutes = nil
        rule.stopMode = .sameDay
        return rule
    }

    /// Individual start/completion chains for sites that have a start
    /// time, plus completion chains for estimate-only sites that have
    /// been started today. Sites without either keep using only the
    /// overall/tag remaining notifications.
    private func siteTimingCandidateGroups(context: RemainingNotificationContext, now: Date, limit: Int) -> [[Candidate]] {
        let calendar = Calendar.current
        let boundary = DayBoundary(minutes: context.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: now)
        var groups: [[Candidate]] = []

        for item in context.items where item.isArchived != true {
            let startedToday = item.startedAt.map {
                boundary.logicalDate(for: $0) == logicalToday
            } ?? false
            guard item.hasStartTime || startedToday else { continue }
            let entryID = "site-\(item.id.uuidString)"
            var result: [Candidate] = []

            if !item.hasStartTime {
                // Estimate-only site, started manually today:
                // today's rule decides.
                let rule = assignedRule(
                    for: item, on: logicalToday, context: context)
                guard rule.individualEnabled,
                      startedToday, let startedAt = item.startedAt,
                      !item.isDoneToday, !item.isSkippedToday,
                      !isStoppedTiming(rule, entryID: entryID, phase: "completion", chainStart: startedAt)
                else { continue }
                appendCompletionCandidates(
                    rule: rule,
                    startedAt: startedAt,
                    estimateMinutes: item.estimateMinutes,
                    boundary: chainBoundaryDate(rule: rule, scheduledDay: logicalToday, boundary: boundary),
                    now: now,
                    limit: limit,
                    title: item.title,
                    notificationKind: "siteTiming",
                    entryID: entryID,
                    logicalDay: logicalToday,
                    occurrenceID: nil,
                    definitionID: nil,
                    scheduledDay: nil,
                    heldUntil: notificationFloor(
                        logicalDay: logicalToday,
                        context: context, boundary: boundary),
                    into: &result
                )
            } else if let startHour = item.startHour, let startMinute = item.startMinute {
                for offset in -1...14 {
                    guard let logicalDay = calendar.date(byAdding: .day, value: offset, to: logicalToday) else {
                        continue
                    }
                    // Each day's chain uses that day's rule, so
                    // a normal-day rule and a rest-day rule
                    // split the coming days between them.
                    let rule = assignedRule(
                        for: item, on: logicalDay, context: context)
                    guard rule.individualEnabled else { continue }
                    if let tag = rule.tag,
                       settings.rules.contains(where: { $0.id == rule.id }),
                       !isBadgeTargetTag(tag, on: logicalDay, context: context) {
                        continue
                    }
                    let scheduledStart = boundary.notificationStart(
                        scheduledDay: logicalDay, hour: startHour, minute: startMinute)
                    var chainBoundary = chainBoundaryDate(
                        rule: rule, scheduledDay: logicalDay, boundary: boundary)
                    if let nextDay = calendar.date(byAdding: .day, value: 1, to: logicalDay) {
                        let nextStart = boundary.notificationStart(
                            scheduledDay: nextDay, hour: startHour, minute: startMinute)
                        chainBoundary = min(chainBoundary, nextStart.addingTimeInterval(-1))
                        // A next day held by its 通知開始時刻
                        // also stops this chain at the end of
                        // its own logical day, so it does not
                        // repeat into the held morning.
                        if let cap = heldMorningCap(
                            nextChainStart: nextStart,
                            nextLogicalDay: nextDay,
                            context: context,
                            boundary: boundary) {
                            chainBoundary = min(chainBoundary, cap)
                        }
                    }
                    if rule.stopMode == .sameDay, logicalDay < logicalToday {
                        continue
                    }
                    let startedThisDay = item.startedAt.map {
                        boundary.logicalDate(for: $0) == logicalDay
                    } ?? false
                    if logicalDay == logicalToday, item.isDoneToday || item.isSkippedToday {
                        continue
                    }
                    if startedThisDay, let startedAt = item.startedAt {
                        if logicalDay < logicalToday, item.isDoneToday || item.isSkippedToday {
                            continue
                        }
                        guard !isStoppedTiming(rule, entryID: entryID, phase: "completion", chainStart: startedAt) else {
                            continue
                        }
                        appendCompletionCandidates(
                            rule: rule,
                            startedAt: startedAt,
                            estimateMinutes: item.estimateMinutes,
                            boundary: chainBoundary,
                            now: now,
                            limit: limit,
                            title: item.title,
                            notificationKind: "siteTiming",
                            entryID: entryID,
                            logicalDay: logicalDay,
                            occurrenceID: nil,
                            definitionID: nil,
                            scheduledDay: nil,
                            heldUntil: notificationFloor(
                                logicalDay: logicalDay,
                                context: context,
                                boundary: boundary),
                            into: &result
                        )
                    } else if logicalDay >= logicalToday {
                        guard !isStoppedTiming(rule, entryID: entryID, phase: "start", chainStart: scheduledStart) else {
                            continue
                        }
                        appendChainCandidates(
                            rule: rule,
                            chainStart: scheduledStart,
                            boundary: chainBoundary,
                            now: now,
                            perChainLimit: limit,
                            // 開始時刻ちょうどの個別通知も
                            // 未完了通知として、その日の
                            // 通知開始時刻まで止める。
                            scheduleStart: delayedChainStart(
                                scheduledStart,
                                logicalDay: logicalDay,
                                context: context,
                                boundary: boundary),
                            snooze: snoozeState(
                                rule: rule, entryID: entryID,
                                phase: "start",
                                chainStart: scheduledStart),
                            taskText: item.title,
                            bodyText: "\(item.title)の時間です",
                            notificationKind: "siteTiming",
                            phase: "start",
                            entryID: entryID,
                            logicalDay: logicalDay,
                            targetTags: item.tagNames,
                            into: &result
                        )
                    }
                    if scheduledStart > now.addingTimeInterval(48 * 60 * 60), result.count >= limit {
                        break
                    }
                }
            }

            let group = trimmedCandidates(result, limit: limit, now: now)
            if !group.isEmpty {
                groups.append(group)
            }
        }
        return groups
    }

    /// Completion-phase candidates. With an estimate the first check is
    /// at start+estimate; without one it is one repeat interval after
    /// the start tap (and there is no completion check when the rule
    /// does not repeat). If the first check is already past when the
    /// app applies a late widget/Watch start, one immediate check is
    /// scheduled and recorded so refreshes do not repeat it.
    /// `heldUntil` is the day's 通知開始時刻: a completion
    /// check is an unfinished-item notification too, so its
    /// first check is held to the floor and repeats are
    /// measured from there, exactly like a start chain. A
    /// floor past the boundary (the rule's 終了時刻 included)
    /// means no check that day.
    private func appendCompletionCandidates(
        rule: RemainingNotificationRule,
        startedAt: Date,
        estimateMinutes: Int?,
        boundary: Date,
        now: Date,
        limit: Int,
        title: String,
        notificationKind: String,
        entryID: String,
        logicalDay: Date,
        occurrenceID: UUID?,
        definitionID: UUID?,
        scheduledDay: Date?,
        heldUntil: Date? = nil,
        into result: inout [Candidate]
    ) {
        let interval = rule.repeatInterval
        let firstCheck: Date?
        if let estimateMinutes {
            firstCheck = startedAt.addingTimeInterval(TimeInterval(max(1, estimateMinutes) * 60))
        } else if let interval {
            firstCheck = startedAt.addingTimeInterval(interval)
        } else {
            firstCheck = nil
        }
        let firstDate = firstCheck.map {
            max($0, heldUntil ?? $0)
        }
        guard let firstDate, firstDate <= boundary, limit > 0 else { return }
        let maxCount = rule.maxCount ?? Int.max
        guard maxCount > 0 else { return }

        func makeCandidate(
            date: Date, isFirst: Bool,
            immediateKey: String? = nil,
            checksUsedAfter: Int
        ) -> Candidate {
            Candidate(
                rule: rule,
                chainStart: firstDate,
                date: date,
                occurrenceID: occurrenceID,
                definitionID: definitionID,
                scheduledDay: scheduledDay,
                taskText: title,
                isChainFirst: isFirst,
                bodyText: "\(title)、完了した？",
                notificationKind: notificationKind,
                phase: "completion",
                entryID: entryID,
                logicalDay: logicalDay,
                immediateKeys: immediateKey.map { [$0] } ?? [],
                checksUsedAfter: checksUsedAfter
            )
        }

        if let snooze = snoozeState(
            rule: rule, entryID: entryID,
            phase: "completion", chainStart: firstDate,
            definitionID: definitionID,
            scheduledDay: scheduledDay) {
            // 「あとで知らせる」 pressed on this entry's
            // completion check (directly, or through a
            // merged aggregate): pause until the resume
            // time, then resume at the rule's interval,
            // counting the resume notification and not
            // the paused checkpoints. A resume past the
            // boundary leaves that one snooze notification
            // as the last of the chain.
            guard rule.intervalMinutes != nil,
                  snooze.resumeAt <= boundary else { return }
            let resumeIndex = snooze.checksUsedBeforeResume
            var count = resumeIndex + 1
            var index = resumeIndex + 1
            guard count < maxCount,
                  var date = rule.resumedCheckpointDate(
                    resumeDate: snooze.resumeAt,
                    resumeIndex: resumeIndex,
                    index: index) else { return }
            let threshold = now.addingTimeInterval(1)
            while date <= threshold, count < maxCount {
                count += 1
                index += 1
                guard let next = rule.resumedCheckpointDate(
                    resumeDate: snooze.resumeAt,
                    resumeIndex: resumeIndex,
                    index: index) else { return }
                date = next
            }
            var generated = 0
            while date <= boundary, count < maxCount,
                  generated < limit {
                result.append(makeCandidate(
                    date: date, isFirst: generated == 0,
                    checksUsedAfter: count + 1))
                generated += 1
                count += 1
                index += 1
                guard let next = rule.resumedCheckpointDate(
                    resumeDate: snooze.resumeAt,
                    resumeIndex: resumeIndex,
                    index: index) else { break }
                date = next
            }
            return
        }

        var generated = 0
        if firstDate > now.addingTimeInterval(1) {
            var date = firstDate
            var count = 0
            var index = 0
            while date <= boundary, count < maxCount, generated < limit {
                result.append(makeCandidate(
                    date: date, isFirst: generated == 0,
                    checksUsedAfter: count + 1))
                generated += 1
                count += 1
                guard let gap = rule.gapAfterCheckpoint(index: index) else { break }
                date = date.addingTimeInterval(gap)
                index += 1
            }
            return
        }

        // First check already past (or due within a second, in which
        // case the immediate check below stands in for it).
        var pastCount = 1
        var nextIndex = 1
        var nextDate: Date?
        if interval != nil {
            let actualPastCount = rule.checkpointCount(start: firstDate, through: now)
            pastCount = min(max(actualPastCount, 1), maxCount)
            nextIndex = max(actualPastCount, 1)
            if nextIndex < maxCount,
               let candidate = rule.checkpointDate(start: firstDate, index: nextIndex),
               candidate <= boundary {
                nextDate = candidate
            }
        }
        let immediateKey = "timingImmediate|\(entryID)|\(Int(firstDate.timeIntervalSince1970))"
        let immediateRecorded = settings.chainStates?[immediateKey]?.started == true
        if !immediateRecorded, now <= boundary {
            result.append(makeCandidate(
                date: now.addingTimeInterval(2), isFirst: true,
                immediateKey: immediateKey,
                checksUsedAfter: pastCount))
            generated += 1
        }
        if var date = nextDate {
            var count = pastCount
            var index = nextIndex
            while date <= boundary, count < maxCount, generated < limit {
                result.append(makeCandidate(
                    date: date, isFirst: generated == 0,
                    checksUsedAfter: count + 1))
                generated += 1
                count += 1
                guard let gap = rule.gapAfterCheckpoint(index: index) else { break }
                date = date.addingTimeInterval(gap)
                index += 1
            }
        }
    }

    /// Merges completion checks for several unfinished entries that
    /// would fire within five minutes into one aggregate notification.
    private func mergeCompletionCandidates(groups: [[Candidate]]) -> [[Candidate]] {
        let completion = groups.flatMap { $0 }
            .filter { $0.phase == "completion" && $0.entryID != nil }
            .sorted { $0.date < $1.date }
        guard completion.count > 1 else { return groups }

        var clusters: [[Candidate]] = []
        for candidate in completion {
            if var last = clusters.last,
               let first = last.first,
               candidate.date.timeIntervalSince(first.date) <= 5 * 60,
               !last.contains(where: { $0.entryID == candidate.entryID }) {
                last.append(candidate)
                clusters[clusters.count - 1] = last
            } else {
                clusters.append([candidate])
            }
        }
        let mergedClusters = clusters.filter { $0.count > 1 }
        guard !mergedClusters.isEmpty else { return groups }
        let mergedKeys = Set(mergedClusters.flatMap { $0 }.map(\.key))

        var result = groups.map { group in
            group.filter { !mergedKeys.contains($0.key) }
        }.filter { !$0.isEmpty }

        var aggregates: [Candidate] = []
        for cluster in mergedClusters {
            guard let first = cluster.first else { continue }
            var rule = first.rule
            if let shortest = cluster.filter({ $0.rule.intervalMinutes != nil })
                .min(by: { ($0.rule.intervalMinutes ?? .max) < ($1.rule.intervalMinutes ?? .max) }) {
                rule.intervalMinutes = shortest.rule.intervalMinutes
                rule.intervalMode = shortest.rule.intervalMode
            } else {
                rule.intervalMinutes = nil
                rule.intervalMode = nil
            }
            aggregates.append(Candidate(
                rule: rule,
                chainStart: cluster.map(\.chainStart).min() ?? first.chainStart,
                date: first.date,
                isChainFirst: true,
                bodyText: "終わっていないものがあります",
                notificationKind: "aggregate",
                phase: "completion",
                entryIDs: cluster.compactMap(\.entryID),
                logicalDay: first.logicalDay,
                immediateKeys: Array(Set(cluster.flatMap { $0.immediateKeys })).sorted(),
                checksUsedAfter: cluster.compactMap(
                    \.checksUsedAfter).max(),
                entryChecksUsedAfter: Dictionary(
                    uniqueKeysWithValues: cluster.compactMap {
                        candidate in
                        candidate.entryID.flatMap { entryID in
                            candidate.checksUsedAfter.map {
                                (entryID, $0)
                            }
                        }
                    })
            ))
        }
        if !aggregates.isEmpty {
            result.append(aggregates.sorted { $0.date < $1.date })
        }
        return result
    }

    /// The pressed 「あとで知らせる」 pause for a まとめ
    /// chain, if any. The key shape is defined once in
    /// `RemainingNotificationActionHandler.snoozeKeys`.
    private func snoozeState(
        rule: RemainingNotificationRule, chainStart: Date
    ) -> RemainingNotificationSnoozeState? {
        if let exact = settings.snoozeStates?[
            RemainingNotificationActionHandler
                .remainingSnoozeKey(
                    ruleID: rule.id.uuidString,
                    chainStart: chainStart)] {
            return exact
        }
        // A snooze held to the next day's 通知開始時刻 can
        // outlast its own chain: the next chain of the same
        // rule is the same target, so it stays paused until
        // the resume, and the resume notification counts as
        // that chain's first. Other rules are untouched.
        guard let carried = settings.snoozeStates?.values
            .filter({
                $0.ruleID == rule.id.uuidString
                    && $0.kind == "remaining"
                    && $0.chainStart < chainStart
                    && $0.resumeAt > chainStart
            })
            .max(by: { $0.pressedAt < $1.pressedAt })
        else { return nil }
        var adjusted = carried
        adjusted.checksUsedBeforeResume = 0
        return adjusted
    }

    /// The pressed 「あとで知らせる」 pause for one entry's
    /// start/completion chain, pressed directly or through
    /// a merged completion aggregate. An aggregate pause
    /// carries the aggregate's chain start (the earliest
    /// entry's first check), so it matches an entry whose
    /// own first check is within the merge window of the
    /// press; a later, newly started chain for the same
    /// entry does not match.
    private func snoozeState(
        rule: RemainingNotificationRule, entryID: String,
        phase: String, chainStart: Date,
        definitionID: UUID? = nil,
        scheduledDay: Date? = nil
    ) -> RemainingNotificationSnoozeState? {
        if let exact = settings.snoozeStates?[
            RemainingNotificationActionHandler
                .entrySnoozeKey(
                    ruleID: rule.id.uuidString,
                    entryID: entryID, phase: phase,
                    chainStart: chainStart)] {
            return exact
        }
        // The same target under a different assigned rule
        // (a tag rule added since), or a task occurrence
        // that only existed as a placeholder when its
        // notification was reserved: the pause follows the
        // target, and repeats resume under the current
        // rule.
        if let sameTarget = settings.snoozeStates?.values
            .filter({ state in
                guard state.phase == phase,
                      abs(state.chainStart
                          .timeIntervalSince(chainStart)) < 1
                else { return false }
                if state.entryID == entryID {
                    return true
                }
                guard let definitionID, let scheduledDay,
                      state.definitionID
                          == definitionID.uuidString,
                      let stateDay = state.scheduledDay else {
                    return false
                }
                return Calendar.current.isDate(
                    stateDay, inSameDayAs: scheduledDay)
            })
            .max(by: { $0.pressedAt < $1.pressedAt }) {
            return sameTarget
        }
        guard phase == "completion",
              let aggregate = settings.snoozeStates?[
                RemainingNotificationActionHandler
                    .aggregateEntrySnoozeKey(entryID: entryID)],
              aggregate.entryIDs.contains(entryID),
              chainStart <= aggregate.pressedAt
                .addingTimeInterval(5 * 60) else {
            return nil
        }
        return aggregate
    }

    private func isStoppedTiming(_ rule: RemainingNotificationRule, entryID: String, phase: String, chainStart: Date) -> Bool {
        if settings.stoppedRuleIDs.contains(rule.id.uuidString) { return true }
        // Only this entry's own stop record counts. The legacy
        // rule-level record (key is the rule ID) belongs to the
        // aggregate chain; matching it by start time here would
        // silently suppress an unrelated task/site chain that
        // happens to start at the aggregate rule's time.
        return settings.stoppedChains["\(rule.id.uuidString)|\(entryID)|\(phase)"] != nil
    }

    /// 過ごし方ごとの通知開始時刻: the moment before which
    /// unfinished-item notifications for `logicalDay` must
    /// not ring, or nil when that day is 「いつも通り」. Every
    /// unfinished-item candidate path (まとめ, task start,
    /// site start, 完了確認) judges through here, so the
    /// hold cannot leak through one entrance. 時報 and
    /// reminders are built elsewhere and never ask.
    private func notificationFloor(
        logicalDay: Date,
        context: RemainingNotificationContext,
        boundary: DayBoundary
    ) -> Date? {
        DayKindNotificationStartStore.floorDate(
            logicalDay: logicalDay,
            overrides: context.dayPeriodOverrides,
            boundary: boundary,
            starts: context.dayKindNotificationStarts)
    }

    /// A chain's effective start under the day's floor: the
    /// later of the chain's own start and the floor, never
    /// the two added together. The chain keeps its own start
    /// as its identity (stop records, delivered keys, snooze
    /// bookkeeping); only the ringing moves. Repeats and the
    /// maximum count are measured from the effective start,
    /// so checkpoints before the floor neither ring nor
    /// consume the count, and a chain whose boundary (the
    /// rule's 終了時刻 included) is before the floor produces
    /// no candidates that day.
    private func delayedChainStart(
        _ start: Date,
        logicalDay: Date,
        context: RemainingNotificationContext,
        boundary: DayBoundary
    ) -> Date {
        DayKindNotificationStartStore.delayedStart(
            start, logicalDay: logicalDay,
            overrides: context.dayPeriodOverrides,
            boundary: boundary,
            starts: context.dayKindNotificationStarts)
    }

    /// Where a chain that continues past its own logical day
    /// (止めるまで／完了するまで) must stop when the next
    /// chain is held back by its day's floor. Without this,
    /// yesterday's chain would keep repeating into the held
    /// morning until the next chain's own start time. The
    /// held day itself starts at 日替わり時刻, so the older
    /// chain stops at the end of its own logical day and
    /// the morning stays quiet until the floor, when the
    /// next chain rings. Nil when the next chain is not
    /// held, leaving the usual next-start cap in charge.
    private func heldMorningCap(
        nextChainStart: Date,
        nextLogicalDay: Date,
        context: RemainingNotificationContext,
        boundary: DayBoundary
    ) -> Date? {
        guard delayedChainStart(
            nextChainStart, logicalDay: nextLogicalDay,
            context: context, boundary: boundary)
            > nextChainStart else {
            return nil
        }
        return boundary.actualStart(
            ofLogicalDay: nextLogicalDay)
            .addingTimeInterval(-1)
    }

    private func chainBoundaryDate(rule: RemainingNotificationRule, scheduledDay: Date, boundary: DayBoundary) -> Date {
        switch rule.stopMode {
        case .sameDay:
            let calendar = Calendar.current
            let nextLogicalDay = calendar.date(byAdding: .day, value: 1, to: scheduledDay) ?? scheduledDay
            let endOfLogicalDay = boundary.actualStart(ofLogicalDay: nextLogicalDay).addingTimeInterval(-1)
            if let endTimeMinutes = rule.endTimeMinutes {
                let end = boundary.notificationStart(
                    scheduledDay: scheduledDay,
                    hour: endTimeMinutes / 60,
                    minute: endTimeMinutes % 60
                )
                return min(endOfLogicalDay, end)
            }
            return endOfLogicalDay
        case .untilStoppedOrCompleted:
            return rule.endDate ?? .distantFuture
        }
    }

    private func appendChainCandidates(
        rule: RemainingNotificationRule,
        chainStart: Date,
        boundary: Date,
        now: Date,
        perChainLimit: Int,
        initialCount: Int? = nil,
        immediateDate: Date? = nil,
        scheduleStart: Date? = nil,
        snooze: RemainingNotificationSnoozeState? = nil,
        occurrenceID: UUID? = nil,
        definitionID: UUID? = nil,
        scheduledDay: Date? = nil,
        taskText: String? = nil,
        bodyText: String? = nil,
        notificationKind: String = "remaining",
        phase: String? = nil,
        entryID: String? = nil,
        logicalDay: Date? = nil,
        targetTags: [String] = [],
        into result: inout [Candidate]
    ) {
        let maxCount = rule.maxCount ?? Int.max
        guard maxCount > 0, perChainLimit > 0 else { return }
        let threshold = now.addingTimeInterval(1)

        func makeCandidate(
            date: Date, isFirst: Bool, checksUsedAfter: Int
        ) -> Candidate {
            Candidate(
                rule: rule,
                chainStart: chainStart,
                date: date,
                occurrenceID: occurrenceID,
                definitionID: definitionID,
                scheduledDay: scheduledDay,
                taskText: taskText,
                isChainFirst: isFirst,
                bodyText: bodyText,
                notificationKind: notificationKind,
                phase: phase,
                entryID: entryID,
                logicalDay: logicalDay,
                checksUsedAfter: checksUsedAfter,
                targetTags: targetTags
            )
        }

        if let snooze {
            // 「あとで知らせる」 pressed on this chain: the
            // repeats pause until the resume time, the
            // snooze notification itself rings then (the
            // preserved reservation, not a candidate here),
            // and repeats resume from there at the rule's
            // interval. The resume notification counts
            // toward the maximum; checkpoints that would
            // have rung while paused do not. A resume past
            // the boundary (the rule's 終了時刻 included)
            // produces no candidates: that one snooze
            // notification is the last of the chain. A
            // revival immediate date does not break the
            // pause either.
            guard rule.intervalMinutes != nil,
                  snooze.resumeAt <= boundary else { return }
            let resumeIndex = snooze.checksUsedBeforeResume
            var count = resumeIndex + 1
            var index = resumeIndex + 1
            guard count < maxCount,
                  var date = rule.resumedCheckpointDate(
                    resumeDate: snooze.resumeAt,
                    resumeIndex: resumeIndex,
                    index: index) else { return }
            // Skip resumed checkpoints already past, counting
            // them: they rang (or were reserved) after the
            // resume, unlike the paused ones.
            while date <= threshold, count < maxCount {
                count += 1
                index += 1
                guard let next = rule.resumedCheckpointDate(
                    resumeDate: snooze.resumeAt,
                    resumeIndex: resumeIndex,
                    index: index) else { return }
                date = next
            }
            var generated = 0
            while date <= boundary, count < maxCount,
                  generated < perChainLimit {
                result.append(makeCandidate(
                    date: date, isFirst: generated == 0,
                    checksUsedAfter: count + 1))
                generated += 1
                count += 1
                index += 1
                guard let next = rule.resumedCheckpointDate(
                    resumeDate: snooze.resumeAt,
                    resumeIndex: resumeIndex,
                    index: index) else { break }
                date = next
            }
            return
        }
        if let immediateDate {
            // Revival after remaining items returned from zero when no
            // checkpoint remains today. This becomes the new start, so
            // repeats and the maximum count are measured from here.
            var count = 0
            var date = immediateDate
            var index = 0
            var generated = 0
            while date <= boundary, count < maxCount, generated < perChainLimit {
                result.append(makeCandidate(
                    date: date, isFirst: generated == 0,
                    checksUsedAfter: count + 1))
                generated += 1
                count += 1
                guard let gap = rule.gapAfterCheckpoint(index: index) else { break }
                date = date.addingTimeInterval(gap)
                index += 1
            }
            return
        }
        if rule.intervalMinutes != nil {
            let start = scheduleStart ?? chainStart
            var date = start
            var count = initialCount ?? 0
            var index = 0
            if date <= threshold {
                // Skip repetitions that are already in the past. When the
                // caller supplies initialCount, it has already decided how
                // many of those checkpoints count: checkpoints that passed
                // while nothing remained do not consume the maximum. The
                // checkpoint index still follows the schedule from the
                // chain start, so additive gaps keep growing.
                let steps = rule.checkpointCount(start: start, through: threshold)
                if initialCount == nil {
                    count += steps
                }
                index = steps
                guard let nextDate = rule.checkpointDate(start: start, index: index) else { return }
                date = nextDate
            }
            var generated = 0
            while date <= boundary, count < maxCount, generated < perChainLimit {
                result.append(makeCandidate(
                    date: date, isFirst: generated == 0,
                    checksUsedAfter: count + 1))
                generated += 1
                count += 1
                guard let gap = rule.gapAfterCheckpoint(index: index) else { break }
                date = date.addingTimeInterval(gap)
                index += 1
            }
        } else if (initialCount ?? 0) < maxCount, (scheduleStart ?? chainStart) > threshold, (scheduleStart ?? chainStart) <= boundary {
            result.append(makeCandidate(
                date: scheduleStart ?? chainStart,
                isFirst: true,
                checksUsedAfter: (initialCount ?? 0) + 1))
        }
    }

    /// Bounds one allocation group to `limit` candidates, preserving the
    /// first notification of chains starting within 48 hours so a later
    /// chain is not lost behind an earlier chain's repeats.
    private func trimmedCandidates(_ candidates: [Candidate], limit: Int, now: Date) -> [Candidate] {
        guard limit > 0 else { return [] }
        let sorted = candidates.sorted { $0.date < $1.date }
        guard sorted.count > limit else { return sorted }
        var selected: [Candidate] = []
        var selectedKeys = Set<String>()
        let horizon = now.addingTimeInterval(48 * 60 * 60)
        for candidate in sorted where candidate.isChainFirst && candidate.date <= horizon {
            guard selected.count < limit else { break }
            selected.append(candidate)
            selectedKeys.insert(candidate.key)
        }
        for candidate in sorted where selected.count < limit {
            guard !selectedKeys.contains(candidate.key) else { continue }
            selected.append(candidate)
            selectedKeys.insert(candidate.key)
        }
        return selected.sorted { $0.date < $1.date }
    }

    /// Stable placeholder ID for a future occurrence that has not been
    /// generated yet. It identifies the chain for stop/snooze bookkeeping;
    /// the real occurrence is resolved by definition and scheduled day
    /// when a notification action arrives.
    private static func assumedOccurrenceID(definitionID: UUID, scheduledDay: Date) -> UUID {
        let seed = Array("\(definitionID.uuidString)|\(Int(scheduledDay.timeIntervalSince1970))".utf8)
        func fnv1a(_ bytes: [UInt8], offset: UInt64) -> UInt64 {
            var hash = offset
            for byte in bytes {
                hash ^= UInt64(byte)
                hash &*= 1099511628211
            }
            return hash
        }
        let first = fnv1a(seed, offset: 14695981039346656037)
        let second = fnv1a(Array(seed.reversed()), offset: 0x9e3779b97f4a7c15)
        var bytes: [UInt8] = []
        for value in [first, second] {
            for shift in stride(from: 56, through: 0, by: -8) {
                bytes.append(UInt8((value >> UInt64(shift)) & 0xff))
            }
        }
        bytes[6] = (bytes[6] & 0x0f) | 0x50
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    private func isStopped(_ rule: RemainingNotificationRule, chainStart: Date?) -> Bool {
        if settings.stoppedRuleIDs.contains(rule.id.uuidString) { return true }
        guard let chainStart,
              let stopped = settings.stoppedChains[rule.id.uuidString] else { return false }
        return abs(stopped - chainStart.timeIntervalSince1970) < 1
    }

    /// A stop pressed on a task notification stops only that occurrence's
    /// chain, never other occurrences of the same rule. The per-occurrence
    /// key lives in the existing `stoppedChains` dictionary alongside the
    /// legacy rule-level keys, so old saved settings keep working.
    private func isStoppedTask(
        _ rule: RemainingNotificationRule,
        occurrenceID: String,
        definitionID: UUID? = nil,
        scheduledDay: Date? = nil,
        chainStart: Date
    ) -> Bool {
        if settings.stoppedRuleIDs.contains(rule.id.uuidString) { return true }
        if settings.stoppedChains["\(rule.id.uuidString)|task|\(occurrenceID)"] != nil {
            return true
        }
        // A stop may have been pressed on a reservation made before the
        // occurrence existed, recorded under its placeholder ID; the same
        // occurrence later carries its real ID, so check both.
        if let definitionID, let scheduledDay {
            let placeholder = Self.assumedOccurrenceID(definitionID: definitionID, scheduledDay: scheduledDay)
            if settings.stoppedChains["\(rule.id.uuidString)|task|\(placeholder.uuidString)"] != nil {
                return true
            }
        }
        // As in isStoppedTiming, the legacy rule-level record
        // is the aggregate chain's stop and must not suppress
        // a task chain starting at the same moment.
        return false
    }

    /// Tags counting as targets on `logicalDay`, under the unified
    /// day selections and registered periods.
    private func badgeTags(on logicalDay: Date, context: RemainingNotificationContext) -> BadgeTargetScope {
        return context.badgeDaySelectionsByTag.targetScope(
            on: logicalDay, overrides: context.dayPeriodOverrides)
    }

    private func isBadgeTargetTag(_ tag: String, on day: Date, context: RemainingNotificationContext) -> Bool {
        badgeTags(on: day, context: context).includes(tag: tag)
    }

    private func isBadgeTarget(logicalDay: Date, rule: RemainingNotificationRule, context: RemainingNotificationContext) -> Bool {
        let tags = badgeTags(on: logicalDay, context: context)
        if let tag = rule.tag {
            return tags.includes(tag: tag)
        }
        return !tags.isEmpty
    }

    private func scopedItems(rule: RemainingNotificationRule, logicalDay: Date, context: RemainingNotificationContext) -> [LinkItem] {
        let badgeTags = badgeTags(on: logicalDay, context: context)
        let boundary = DayBoundary(minutes: context.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: Date())
        return context.items.filter { item in
            guard item.isArchived != true else { return false }
            // A site with its own start chain (or an estimate-only site
            // already started today) is notified individually, so it is
            // excluded from overall/tag remaining notifications — but
            // only while that individual notification is actually on.
            // With 個別通知 off it counts for the まとめ instead, so a
            // まとめ-only rule still reports it.
            if item.hasStartTime || (logicalDay == logicalToday && item.isStartedToday) {
                if assignedRule(for: item, on: logicalDay, context: context).individualEnabled {
                    return false
                }
            }
            if !rule.includeOptional, item.isOptionalSite { return false }
            if let tag = rule.tag {
                if tag == "なし" {
                    guard item.tagNames.isEmpty else { return false }
                } else {
                    guard item.tagNames.contains(tag) else { return false }
                }
            }
            if rule.scope == .todayTarget {
                let inScope = badgeTags.includes(tags: item.tagNames)
                guard inScope else { return false }
            }
            return true
        }
    }

    /// Pending task occurrences that count as remaining for an overall
    /// rule. Normal-tag rules count only their own sites; task-tag rules
    /// are handled as task notifications. The optional-site setting never applies to tasks;
    /// `todayTarget` scope keeps only tasks whose tag is a badge target on
    /// the logical day.
    private func scopedPendingTasks(
        rule: RemainingNotificationRule,
        logicalDay: Date,
        context: RemainingNotificationContext,
        through: Date
    ) -> [TaskCardData] {
        guard rule.tag == nil else { return [] }
        let calendar = Calendar.current
        let badgeTags = badgeTags(on: logicalDay, context: context)
        let tagsWithEnabledRule = tagsWithEnabledTaskRule(
            on: logicalDay, context: context)
        let tagsWithIndividualRule = tagsWithIndividualTaskRule(
            on: logicalDay, context: context)
        let hasOverallRule = overallIndividualRule(
            on: logicalDay, context: context) != nil
        return context.taskCards.filter { card in
            // A task with a start time (or already started) is
            // covered by its timing chain: its task-tag rule, or
            // the overall rule as fallback. Without either it
            // counts here instead. A task-tag rule with 個別通知
            // off blocks the fallback without covering the task,
            // so it counts here too.
            let coveredByTaskRule = taskTagsHaveIndividualCoverage(
                    card.effective.tags,
                    tagsWithEnabledRule: tagsWithEnabledRule,
                    tagsWithIndividualRule: tagsWithIndividualRule,
                    hasOverallRule: hasOverallRule,
                    context: context)
                && (card.effective.hasStartTime
                    || card.occurrence.startedAt != nil)
            guard card.isRemainingToday,
                  !coveredByTaskRule,
                  // A dateless task counts for every day
                  // until done, like a site; its anchor day
                  // does not hold it back.
                  !card.effective.hasScheduledDate
                    || card.occurrence.effectiveDay <= through
            else { return false }
            if rule.scope == .todayTarget {
                return badgeTags.includes(tags: card.effective.tags)
            }
            return true
        }
    }

    private func hasRemaining(rule: RemainingNotificationRule, logicalDay: Date, context: RemainingNotificationContext, now: Date) -> Bool {
        let boundary = DayBoundary(minutes: context.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: now)
        let items = scopedItems(rule: rule, logicalDay: logicalDay, context: context)
        if logicalDay > logicalToday {
            // Done/skipped state resets on a future logical day. Reserve on
            // the assumption that scoped items will remain then; for tasks,
            // reserve when an occurrence is scheduled that day or an
            // unfinished occurrence is carried over. Opening the app or
            // changing state replenishes/cancels reservations.
            if !items.isEmpty { return true }
            if !scopedPendingTasks(rule: rule, logicalDay: logicalDay, context: context, through: logicalDay).isEmpty {
                return true
            }
            // A pending occurrence moved to a future day is not in the
            // visible cards yet, but it still counts as remaining
            // then, judged by its display definition so one left
            // behind by a deleted definition counts with the tag
            // of its frozen version.
            let futureBadgeTags = badgeTags(on: logicalDay, context: context)
            if rule.tag == nil,
               context.taskOccurrences.contains(where: { occurrence in
                   guard occurrence.status == .pending,
                         let definition = displayDefinition(
                            for: occurrence, context: context) else {
                       return false
                   }
                   let effective = EffectiveTaskValues(
                       definition: definition,
                       occurrence: occurrence)
                   guard !effective.hasScheduledDate
                       || occurrence.effectiveDay <= logicalDay
                   else { return false }
                   if rule.scope == .todayTarget {
                       return futureBadgeTags.includes(
                           tags: effective.tags)
                   }
                   return true
               }) {
                return true
            }
            let badgeTags = badgeTags(on: logicalDay, context: context)
            guard rule.tag == nil else { return false }
            let tagsWithEnabledRule = tagsWithEnabledTaskRule(
                on: logicalDay, context: context)
            let tagsWithIndividualRule = tagsWithIndividualTaskRule(
                on: logicalDay, context: context)
            let hasOverallRule = overallIndividualRule(
                on: logicalDay, context: context) != nil
            // Assumed future occurrences have no occurrence yet,
            // so the active definition values decide here; a
            // deleted definition assumes nothing.
            return context.taskDefinitions.contains { definition in
                guard definition.repeatKind != .once,
                      definition.generatesOccurrences,
                      !(taskTagsHaveIndividualCoverage(
                            definition.tags,
                            tagsWithEnabledRule: tagsWithEnabledRule,
                            tagsWithIndividualRule: tagsWithIndividualRule,
                            hasOverallRule: hasOverallRule,
                            context: context)
                        && definition.hasStartTimeValue) else { return false }
                if (definition.skippedScheduledDays ?? []).contains(where: {
                    Calendar.current.startOfDay(for: $0) == logicalDay
                }) {
                    return false
                }
                if definition.skipsNextIfPendingExists,
                   hasPendingTask(forRepeatOriginID: definition.repeatOriginID, context: context) {
                    return false
                }
                if rule.scope == .todayTarget,
                   !badgeTags.includes(tags: definition.tags) {
                    return false
                }
                // A real pending occurrence that day was already
                // judged by its effective values above; do not
                // let the assumed occurrence override that.
                if context.taskOccurrences.contains(where: {
                    $0.definitionID == definition.id
                        && $0.status == .pending
                        && Calendar.current.startOfDay(
                            for: $0.scheduledDay) == logicalDay
                }) {
                    return false
                }
                return !TaskStore.occurrenceDates(for: definition, from: logicalDay, through: logicalDay).isEmpty
            }
        }
        if items.contains(where: { !$0.isDoneToday && !$0.isSkippedToday }) {
            return true
        }
        return !scopedPendingTasks(rule: rule, logicalDay: logicalDay, context: context, through: logicalToday).isEmpty
    }

    private func hasCurrentRemaining(rule: RemainingNotificationRule, context: RemainingNotificationContext, now: Date) -> Bool {
        let boundary = DayBoundary(minutes: context.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: now)
        if isTaskRule(rule, context: context), let tag = rule.tag {
            return context.taskCards.contains { card in
                card.isRemainingToday
                    && card.effective.tags.contains(tag)
                    && (!card.effective.hasScheduledDate
                        || card.occurrence.effectiveDay <= logicalToday)
            }
        }
        if scopedItems(rule: rule, logicalDay: logicalToday, context: context)
            .contains(where: { !$0.isDoneToday && !$0.isSkippedToday }) {
            return true
        }
        return !scopedPendingTasks(rule: rule, logicalDay: logicalToday, context: context, through: logicalToday).isEmpty
    }

    /// Whether anything remains that individual notifications
    /// do not cover, for a reminder condition: today's target
    /// sites (任意サイト excluded) and pending tasks dated
    /// today or earlier, judged by the same scoping as the
    /// まとめ notification. Completed, また今度, and
    /// expired items are not pending / not remaining, so they
    /// never count; items whose individual notification is off
    /// count, because nothing notifies them individually.
    func hasNonIndividualRemaining(
        context: RemainingNotificationContext,
        now: Date = Date()
    ) -> Bool {
        let boundary = DayBoundary(minutes: context.dayBoundaryMinutes)
        let logicalToday = boundary.logicalDate(for: now)
        let siteRule = RemainingNotificationRule(
            hour: 0, minute: 0, scope: .todayTarget)
        if scopedItems(rule: siteRule, logicalDay: logicalToday,
                       context: context)
            .contains(where: { !$0.isDoneToday && !$0.isSkippedToday }) {
            return true
        }
        let taskRule = RemainingNotificationRule(
            hour: 0, minute: 0, scope: .allRemaining)
        return !scopedPendingTasks(
            rule: taskRule, logicalDay: logicalToday,
            context: context, through: logicalToday).isEmpty
    }
}

enum RemainingNotificationActionHandler {
    static let repeatCategoryID = "remaining.repeat"
    static let onceCategoryID = "remaining.once"
    static let taskRepeatCategoryID = "task.repeat"
    static let taskOnceCategoryID = "task.once"
    static let startRepeatCategoryID = "timing.start.repeat"
    static let startOnceCategoryID = "timing.start.once"
    static let siteCompletionRepeatCategoryID = "timing.siteCompletion.repeat"
    static let siteCompletionOnceCategoryID = "timing.siteCompletion.once"
    static let aggregateRepeatCategoryID = "timing.aggregate.repeat"
    static let aggregateOnceCategoryID = "timing.aggregate.once"
    static let pomodoroCategoryID = "pomodoro.phaseEnd"
    static let preCategoryID = "timing.pre"
    static let stopActionID = "remaining.stop"
    static let snoozeActionID = "remaining.snooze"
    static let startActionID = "timing.start"
    static let pauseActionID = "task.pause"
    static let completeActionID = "task.complete"
    static let skipActionID = "task.skip"

    /// The category for one unfinished-item notification:
    /// kind and phase decide the actions, and whether the
    /// rule repeats decides once/repeat. Every category
    /// carries 「あとで知らせる」; on a repeating chain it
    /// pauses that target's repeats until the snooze time
    /// and resumes them from there, while 「この通知を
    /// 止める」 stops the chain for the day / until
    /// completed. Scheduling and the snooze handler judge
    /// through here so a snoozed notification keeps the
    /// same actions as the one that was pressed.
    static func categoryID(
        kind: String?, phase: String?,
        intervalMinutes: Int?
    ) -> String {
        let repeats = intervalMinutes != nil
        if phase == "pre" {
            // 事前通知 carry no buttons.
            return preCategoryID
        }
        if kind == "aggregate" {
            return repeats
                ? aggregateRepeatCategoryID
                : aggregateOnceCategoryID
        }
        if phase == "start" {
            return repeats
                ? startRepeatCategoryID : startOnceCategoryID
        }
        if kind == "siteTiming" {
            return repeats
                ? siteCompletionRepeatCategoryID
                : siteCompletionOnceCategoryID
        }
        if kind == "task" {
            return repeats
                ? taskRepeatCategoryID : taskOnceCategoryID
        }
        return repeats ? repeatCategoryID : onceCategoryID
    }

    static func stringUserInfo(
        _ userInfo: [AnyHashable: Any]
    ) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in userInfo {
            if let key = key as? String,
               let value = value as? String {
                result[key] = value
            }
        }
        return result
    }

    // Snooze pause keys, defined once here: candidate
    // generation, the press handler and the stop handler
    // all name a paused target the same way.
    static func remainingSnoozeKey(
        ruleID: String, chainStart: Date
    ) -> String {
        "\(ruleID)|remaining|\(Int(chainStart.timeIntervalSince1970))"
    }

    static func entrySnoozeKey(
        ruleID: String, entryID: String, phase: String,
        chainStart: Date
    ) -> String {
        "\(ruleID)|entry|\(entryID)|\(phase)|\(Int(chainStart.timeIntervalSince1970))"
    }

    static func aggregateEntrySnoozeKey(
        entryID: String
    ) -> String {
        "aggregateEntry|\(entryID)|completion"
    }

    /// Every pause key a notification's userInfo names: one
    /// per entry for a merged completion aggregate, one
    /// for an individual entry, one for a まとめ chain.
    static func snoozeKeys(
        userInfo: [String: String]
    ) -> [String] {
        guard let ruleID = userInfo["ruleID"] else {
            return []
        }
        let chainStart = Date(
            timeIntervalSince1970:
                Double(userInfo["chainStart"] ?? "") ?? 0)
        if let entryIDs = userInfo["entryIDs"],
           !entryIDs.isEmpty {
            return entryIDs.split(separator: ",")
                .map(String.init)
                .map { aggregateEntrySnoozeKey(entryID: $0) }
        }
        if let entryID = userInfo["entryID"],
           !entryID.isEmpty,
           let phase = userInfo["phase"] {
            return [entrySnoozeKey(
                ruleID: ruleID, entryID: entryID,
                phase: phase, chainStart: chainStart)]
        }
        if userInfo["kind"] == "task",
           let occurrenceID = userInfo["occurrenceID"] {
            return [entrySnoozeKey(
                ruleID: ruleID,
                entryID: "task-\(occurrenceID)",
                phase: userInfo["phase"] ?? "start",
                chainStart: chainStart)]
        }
        return [remainingSnoozeKey(
            ruleID: ruleID, chainStart: chainStart)]
    }

    /// Builds the pause state for one key from a pressed
    /// (or preserved) notification. The counted
    /// notifications come from the candidate's own record;
    /// a notification reserved before that record existed
    /// is estimated from its chain start, capped by the
    /// rule's maximum.
    static func snoozeState(
        userInfo: [String: String],
        key: String,
        pressedAt: Date,
        desiredResumeAt: Date,
        resumeAt: Date,
        rules: [RemainingNotificationRule],
        now: Date
    ) -> RemainingNotificationSnoozeState? {
        guard let ruleID = userInfo["ruleID"] else {
            return nil
        }
        let chainStart = Date(
            timeIntervalSince1970:
                Double(userInfo["chainStart"] ?? "") ?? 0)
        let entryIDs = (userInfo["entryIDs"] ?? "")
            .split(separator: ",").map(String.init)
        let entryID = userInfo["entryID"]
        let keyEntryID: String?
        if key.hasPrefix("aggregateEntry|") {
            keyEntryID = entryIDs.first {
                aggregateEntrySnoozeKey(entryID: $0) == key
            }
        } else {
            keyEntryID = entryID
        }
        let checksUsed: Int
        if let keyEntryID,
           let recorded = entryChecksUsed(
               userInfo: userInfo, entryID: keyEntryID) {
            checksUsed = recorded
        } else if let recorded =
            Int(userInfo["checksUsedAfter"] ?? "") {
            checksUsed = recorded
        } else if let rule = rules.first(where: {
            $0.id.uuidString == ruleID
        }) {
            let counted = rule.checkpointCount(
                start: chainStart, through: now)
            checksUsed = min(
                max(counted, 1), rule.maxCount ?? Int.max)
        } else {
            checksUsed = 1
        }
        return RemainingNotificationSnoozeState(
            ruleID: ruleID,
            kind: userInfo["kind"],
            phase: userInfo["phase"],
            entryID: keyEntryID,
            entryIDs: key.hasPrefix("aggregateEntry|")
                ? (keyEntryID.map { [$0] } ?? [])
                : entryIDs,
            occurrenceID: userInfo["occurrenceID"],
            definitionID: userInfo["definitionID"],
            scheduledDay: Double(userInfo["scheduledDay"] ?? "")
                .map { Date(timeIntervalSince1970: $0) },
            chainStart: chainStart,
            logicalDay: Double(userInfo["logicalDay"] ?? "")
                .map { Date(timeIntervalSince1970: $0) },
            pressedAt: pressedAt,
            desiredResumeAt: desiredResumeAt,
            resumeAt: resumeAt,
            checksUsedBeforeResume: max(0, checksUsed),
            userInfo: userInfo)
    }

    private static func entryChecksUsed(
        userInfo: [String: String], entryID: String
    ) -> Int? {
        for part in (userInfo["entryChecksUsedAfter"] ?? "")
            .split(separator: ",") {
            let pair = part.split(
                separator: ":", maxSplits: 1)
            if pair.count == 2,
               String(pair[0]) == entryID {
                return Int(pair[1])
            }
        }
        return nil
    }

    static func registerCategories() {
        let stop = UNNotificationAction(identifier: stopActionID, title: "この通知を止める", options: [])
        let snooze = UNNotificationAction(identifier: snoozeActionID, title: "あとで知らせる", options: [])
        let complete = UNNotificationAction(identifier: completeActionID, title: "完了", options: [])
        let skip = UNNotificationAction(identifier: skipActionID, title: SkipActionWording.title, options: [])
        let start = UNNotificationAction(identifier: startActionID, title: "開始", options: [])
        let pause = UNNotificationAction(identifier: pauseActionID, title: "一時停止", options: [])
        let repeatCategory = UNNotificationCategory(
            identifier: repeatCategoryID,
            actions: [stop, snooze],
            intentIdentifiers: [],
            options: []
        )
        let onceCategory = UNNotificationCategory(
            identifier: onceCategoryID,
            actions: [stop, snooze],
            intentIdentifiers: [],
            options: []
        )
        let taskRepeatCategory = UNNotificationCategory(
            identifier: taskRepeatCategoryID,
            actions: [pause, complete, skip, stop, snooze],
            intentIdentifiers: [],
            options: []
        )
        let taskOnceCategory = UNNotificationCategory(
            identifier: taskOnceCategoryID,
            actions: [pause, complete, skip, stop, snooze],
            intentIdentifiers: [],
            options: []
        )
        let startRepeatCategory = UNNotificationCategory(
            identifier: startRepeatCategoryID,
            actions: [start, skip, stop, snooze],
            intentIdentifiers: [],
            options: []
        )
        let startOnceCategory = UNNotificationCategory(
            identifier: startOnceCategoryID,
            actions: [start, skip, stop, snooze],
            intentIdentifiers: [],
            options: []
        )
        let siteCompletionRepeatCategory = UNNotificationCategory(
            identifier: siteCompletionRepeatCategoryID,
            actions: [complete, skip, stop, snooze],
            intentIdentifiers: [],
            options: []
        )
        let siteCompletionOnceCategory = UNNotificationCategory(
            identifier: siteCompletionOnceCategoryID,
            actions: [complete, skip, stop, snooze],
            intentIdentifiers: [],
            options: []
        )
        let aggregateRepeatCategory = UNNotificationCategory(
            identifier: aggregateRepeatCategoryID,
            actions: [stop, snooze],
            intentIdentifiers: [],
            options: []
        )
        let aggregateOnceCategory = UNNotificationCategory(
            identifier: aggregateOnceCategoryID,
            actions: [stop, snooze],
            intentIdentifiers: [],
            options: []
        )
        let pomodoroCategory = UNNotificationCategory(
            identifier: pomodoroCategoryID,
            actions: [],
            intentIdentifiers: [],
            options: []
        )
        let preCategory = UNNotificationCategory(
            identifier: preCategoryID,
            actions: [],
            intentIdentifiers: [],
            options: []
        )
        // Defining the actions on iPhone also makes them available when
        // the notification is presented on Apple Watch.
        UNUserNotificationCenter.current().setNotificationCategories([
            repeatCategory, onceCategory, taskRepeatCategory, taskOnceCategory,
            startRepeatCategory, startOnceCategory,
            siteCompletionRepeatCategory, siteCompletionOnceCategory,
            aggregateRepeatCategory, aggregateOnceCategory, pomodoroCategory,
            preCategory
        ])
    }

    static func handleStop(userInfo: [AnyHashable: Any]) {
        guard let ruleID = userInfo["ruleID"] as? String,
              var settings = RemainingNotificationSettings.load() else { return }

        let chainStartValue = Double(userInfo["chainStart"] as? String ?? "") ?? Date().timeIntervalSince1970
        if let entryIDsText = userInfo["entryIDs"] as? String, !entryIDsText.isEmpty {
            for entryID in entryIDsText.split(separator: ",").map(String.init) {
                settings.stoppedChains["\(ruleID)|\(entryID)|completion"] = chainStartValue
            }
            // Stopping also ends any snooze pause on the
            // same targets: a pause must not revive a
            // stopped chain.
            clearSnoozeStates(
                in: &settings,
                keys: snoozeKeys(
                    userInfo: stringUserInfo(userInfo)))
            settings.save()
            finishStop {
                await removePendingTimingNotificationsAndWait(
                    userInfo: userInfo)
            }
            return
        }
        if let entryID = userInfo["entryID"] as? String, !entryID.isEmpty,
           let phase = userInfo["phase"] as? String {
            settings.stoppedChains["\(ruleID)|\(entryID)|\(phase)"] = chainStartValue
            clearSnoozeStates(
                in: &settings,
                keys: snoozeKeys(
                    userInfo: stringUserInfo(userInfo)))
            settings.save()
            finishStop {
                await removePendingTimingNotificationsAndWait(
                    userInfo: userInfo)
            }
            return
        }

        if userInfo["kind"] as? String == "task",
           let occurrenceID = userInfo["occurrenceID"] as? String {
            // Stopping a task notification stops only that occurrence's
            // chain, whatever the rule's stop mode. The entry shares the
            // existing stoppedChains dictionary under a per-occurrence key,
            // so settings saved by older versions keep their meaning.
            let chainStart = Double(userInfo["chainStart"] as? String ?? "") ?? Date().timeIntervalSince1970
            settings.stoppedChains["\(ruleID)|task|\(occurrenceID)"] = chainStart
            clearSnoozeStates(
                in: &settings,
                keys: snoozeKeys(
                    userInfo: stringUserInfo(userInfo)))
            settings.save()
            finishStop {
                await removePendingTaskNotificationsAndWait(
                    userInfo: userInfo)
            }
            return
        }

        let stopMode = RemainingNotificationStopMode(rawValue: userInfo["stopMode"] as? String ?? "") ?? .sameDay
        switch stopMode {
        case .sameDay:
            if let chainStart = Double(userInfo["chainStart"] as? String ?? "") {
                settings.stoppedChains[ruleID] = chainStart
            }
        case .untilStoppedOrCompleted:
            if !settings.stoppedRuleIDs.contains(ruleID) {
                settings.stoppedRuleIDs.append(ruleID)
            }
        }
        switch stopMode {
        case .sameDay:
            clearSnoozeStates(
                in: &settings,
                keys: snoozeKeys(
                    userInfo: stringUserInfo(userInfo)))
        case .untilStoppedOrCompleted:
            clearSnoozeStates(
                in: &settings, ruleID: ruleID)
        }
        settings.save()

        finishStop {
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests()
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter {
                $0.hasPrefix("remaining.\(ruleID).") || $0.hasPrefix("remaining.snooze.\(ruleID)")
            })
        }
    }

    static func clearSnoozeStates(
        in settings: inout RemainingNotificationSettings,
        keys: [String]
    ) {
        guard var states = settings.snoozeStates else {
            return
        }
        for key in keys {
            states[key] = nil
        }
        settings.snoozeStates = states.isEmpty ? nil : states
    }

    static func clearSnoozeStates(
        in settings: inout RemainingNotificationSettings,
        ruleID: String
    ) {
        guard var states = settings.snoozeStates else {
            return
        }
        states = states.filter { $0.value.ruleID != ruleID }
        settings.snoozeStates = states.isEmpty ? nil : states
    }

    /// After a stop, rebuilds the notifications straight away
    /// through the same route a 完了 action uses: the change
    /// is posted for the open screen, and the background
    /// updater rebuilds when the app is not active. The
    /// stopped chain's reservations are removed first, so
    /// the rebuild refills the freed places within the
    /// existing 64-request budget and priority order.
    private static func finishStop(
        removing remove: @escaping () async -> Void
    ) {
        Task {
            await remove()
            await MainActor.run {
                NotificationCenter.default.post(
                    name: Notification.Name(
                        "pocketLink.notificationsChanged"),
                    object: nil)
            }
            await BackgroundHomeUpdater.runIfAppNotActive()
        }
    }

    /// Removes pending reservations (including a snooze) for the single
    /// task occurrence named in `userInfo`, leaving other occurrences of
    /// the same rule untouched.
    static func removePendingTaskNotifications(userInfo: [AnyHashable: Any]) {
        Task {
            await removePendingTaskNotificationsAndWait(
                userInfo: userInfo)
        }
    }

    static func removePendingTaskNotificationsAndWait(
        userInfo: [AnyHashable: Any],
        includeSnoozes: Bool = true
    ) async {
        guard let ruleID = userInfo["ruleID"] as? String,
              let occurrenceID = userInfo["occurrenceID"] as? String else { return }
        let definitionID = userInfo["definitionID"] as? String
        let scheduledDay = userInfo["scheduledDay"] as? String
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { request in
            if !includeSnoozes,
               request.identifier.hasPrefix("remaining.snooze.") {
                return false
            }
            if request.identifier.hasPrefix("remaining.\(ruleID).task.\(occurrenceID).")
                || request.identifier == "remaining.snooze.\(ruleID).task.\(occurrenceID)" {
                return true
            }
            // Reservations made before the occurrence existed carry a
            // placeholder ID and later ones its real ID; matching by
            // definition and scheduled day catches both.
            let info = request.content.userInfo
            return info["kind"] as? String == "task"
                && info["ruleID"] as? String == ruleID
                && definitionID != nil
                && info["definitionID"] as? String == definitionID
                && scheduledDay != nil
                && info["scheduledDay"] as? String == scheduledDay
        }.map(\.identifier))
    }

    /// Removes pending reservations for the timing entry/entries named
    /// in `userInfo` (one phase when a phase is present).
    static func removePendingTimingNotifications(userInfo: [AnyHashable: Any]) {
        Task {
            await removePendingTimingNotificationsAndWait(
                userInfo: userInfo)
        }
    }

    static func removePendingTimingNotificationsAndWait(
        userInfo: [AnyHashable: Any],
        includeSnoozes: Bool = true
    ) async {
        let entryIDs: [String]
        if let text = userInfo["entryIDs"] as? String, !text.isEmpty {
            entryIDs = text.split(separator: ",").map(String.init)
        } else if let entryID = userInfo["entryID"] as? String, !entryID.isEmpty {
            entryIDs = [entryID]
        } else {
            return
        }
        let phase = userInfo["phase"] as? String
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { request in
            if !includeSnoozes,
               request.identifier.hasPrefix("remaining.snooze.") {
                return false
            }
            let info = request.content.userInfo
            if let infoEntryIDs = info["entryIDs"] as? String {
                let ids = infoEntryIDs.split(separator: ",").map(String.init)
                if !Set(ids).isDisjoint(with: Set(entryIDs)) { return true }
            }
            guard let infoEntryID = info["entryID"] as? String,
                  entryIDs.contains(infoEntryID) else { return false }
            if let phase, info["phase"] as? String != phase { return false }
            return true
        }.map(\.identifier))
    }

    static func postNotificationsChanged() {
        Task { @MainActor in
            NotificationCenter.default.post(name: Notification.Name("pocketLink.notificationsChanged"), object: nil)
        }
    }

    /// 「あとで知らせる」: reserve the same notification at
    /// the later of the snooze setting from now and that
    /// day's 通知開始時刻, pause only the pressed target's
    /// repeats until then, and let them resume from there
    /// (candidate generation reads the pause state). Other
    /// tasks and other rules keep notifying. The pending
    /// repeats of the pressed target are removed here so
    /// none rings before the rebuild; the rebuild (screen
    /// or background entrance) reserves the resumed
    /// repeats and refills the budget.
    static func handleSnooze(content: UNNotificationContent, userInfo: [AnyHashable: Any]) async {
        guard let ruleID = userInfo["ruleID"] as? String,
              var settings = RemainingNotificationSettings.load(),
              settings.effectiveMasterEnabled else { return }
        let now = Date()
        let info = stringUserInfo(userInfo)
        let kind = info["kind"]
        let isTask = kind == "task"
        let rule = settings.rules.first {
            $0.id.uuidString == ruleID
        }
        let intervalMinutes = Int(info["intervalMinutes"] ?? "")
            ?? rule?.intervalMinutes
        let desiredResumeAt = now.addingTimeInterval(
            TimeInterval(max(1, settings.snoozeMinutes) * 60))
        let context = RemainingNotificationContext(
            items: [],
            dayPeriodOverrides: DayPeriodStore.load(),
            dayBoundaryMinutes: DayBoundary.currentMinutes)
        let resumeAt = RemainingNotificationStore
            .snoozeResumeDate(
                desiredResumeAt: desiredResumeAt,
                context: context)
        let keys = snoozeKeys(userInfo: info)
        var states = settings.snoozeStates ?? [:]
        var newStates: [String: RemainingNotificationSnoozeState] = [:]
        for key in keys {
            if let state = snoozeState(
                userInfo: info, key: key, pressedAt: now,
                desiredResumeAt: desiredResumeAt,
                resumeAt: resumeAt,
                rules: settings.rules, now: now) {
                states[key] = state
                newStates[key] = state
            }
        }
        settings.snoozeStates = states.isEmpty ? nil : states
        settings.save()

        let snoozed = UNMutableNotificationContent()
        snoozed.title = content.title
        snoozed.body = content.body
        snoozed.sound = .default
        snoozed.categoryIdentifier = categoryID(
            kind: kind, phase: info["phase"],
            intervalMinutes: intervalMinutes)
        var snoozedInfo = info
        snoozedInfo["snoozeResumeAt"] =
            String(resumeAt.timeIntervalSince1970)
        if let intervalMinutes {
            snoozedInfo["intervalMinutes"] =
                String(intervalMinutes)
        }
        // The resume notification itself counts toward the
        // maximum, so pressing it again resumes the count
        // from there.
        if let checks = newStates.values
            .map(\.checksUsedBeforeResume).max() {
            snoozedInfo["checksUsedAfter"] = String(checks + 1)
        }
        if !newStates.isEmpty,
           info["entryIDs"] != nil {
            snoozedInfo["entryChecksUsedAfter"] = newStates
                .values
                .compactMap { state in
                    state.entryID.map {
                        "\($0):\(state.checksUsedBeforeResume + 1)"
                    }
                }
                .sorted()
                .joined(separator: ",")
        }
        snoozed.userInfo = snoozedInfo
        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: resumeAt)
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: components, repeats: false)
        // A task snooze is identified per occurrence so several tasks under
        // one rule do not overwrite each other's snooze reservation.
        let identifier: String
        if let entryID = info["entryID"], !entryID.isEmpty {
            identifier = "remaining.snooze.\(ruleID).entry.\(entryID).\(info["phase"] ?? "start")"
        } else if let entryIDs = info["entryIDs"], !entryIDs.isEmpty {
            identifier = "remaining.snooze.\(ruleID).aggregate.\(entryIDs)"
        } else if isTask, let occurrenceID = info["occurrenceID"] {
            identifier = "remaining.snooze.\(ruleID).task.\(occurrenceID)"
        } else {
            identifier = "remaining.snooze.\(ruleID)"
        }
        let added = await NotificationBudget.add(
            UNNotificationRequest(identifier: identifier, content: snoozed, trigger: trigger)
        )
        guard added else {
            // No resume notification could be reserved:
            // do not leave the repeats paused with nothing
            // to resume them.
            if var current = RemainingNotificationSettings.load() {
                var currentStates = current.snoozeStates ?? [:]
                for (key, state) in newStates
                where currentStates[key]?.pressedAt
                    == state.pressedAt {
                    currentStates[key] = nil
                }
                current.snoozeStates = currentStates.isEmpty
                    ? nil : currentStates
                current.save()
            }
            return
        }
        // Remove the pressed target's pending repeats (not
        // the snooze just reserved, not other targets).
        if info["entryIDs"] != nil || info["entryID"] != nil {
            await removePendingTimingNotificationsAndWait(
                userInfo: userInfo, includeSnoozes: false)
        } else if isTask {
            await removePendingTaskNotificationsAndWait(
                userInfo: userInfo, includeSnoozes: false)
        } else {
            let center = UNUserNotificationCenter.current()
            let pending = await center
                .pendingNotificationRequests()
            center.removePendingNotificationRequests(
                withIdentifiers: pending.filter { request in
                    guard !request.identifier.hasPrefix(
                        "remaining.snooze.") else {
                        return false
                    }
                    let requestInfo =
                        request.content.userInfo
                    return requestInfo["kind"] as? String
                        == "remaining"
                        && requestInfo["ruleID"] as? String
                            == ruleID
                        && requestInfo["chainStart"] as? String
                            == info["chainStart"]
                }.map(\.identifier))
        }
        await MainActor.run {
            NotificationCenter.default.post(name: Notification.Name("pocketLink.notificationsChanged"), object: nil)
        }
        await BackgroundHomeUpdater.runIfAppNotActive()
    }
}

struct RemainingNotificationRuleRow: View {
    let rule: RemainingNotificationRule
    let onEdit: () -> Void
    let onEnabledChanged: (Bool) -> Void
    var taskTags: Set<String> = []

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onEdit) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(rule.memo.isEmpty
                         ? rule.targetLabel
                         : "\(rule.targetLabel)：\(rule.memo)")
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Text(rule.summaryText(isTask: rule.tag.map { taskTags.contains($0) } ?? false))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            Toggle("", isOn: Binding(get: { rule.isEnabled }, set: onEnabledChanged))
                .labelsHidden()
        }
    }
}

struct RemainingNotificationRuleEditView: View {
    @Environment(\.dismiss) private var dismiss
    let original: RemainingNotificationRule?
    let categories: [String]
    /// Tags whose kind is `.task`; rules for them start at each task's own
    /// time, so start time / scope / optional-site fields are hidden.
    let taskTags: Set<String>
    let onSave: (RemainingNotificationRule) -> Void
    let onDelete: (() -> Void)?

    @State private var isEnabled: Bool
    @State private var aggregateEnabled: Bool
    @State private var individualEnabled: Bool
    @State private var memo: String
    @State private var target: String
    @State private var targetDay: RemainingNotificationTargetDay
    @State private var startTime: Date
    @State private var scope: RemainingNotificationScope
    @State private var includeOptional: Bool
    @State private var repeats: Bool
    @State private var intervalPreset: Int
    @State private var customIntervalMinutes: Int
    @State private var intervalMode: RemainingNotificationIntervalMode
    @State private var stopMode: RemainingNotificationStopMode
    @State private var hasMaxCount: Bool
    @State private var maxCountText: String
    @State private var preNotifications:
        [RemainingPreNotification]
    @State private var hasEnd: Bool
    @State private var endTime: Date
    @State private var endDate: Date
    @State private var errorMessage: String?

    /// Picker value standing for 「全体」 (a nil tag),
    /// shared by the 対象 picker and every 事前通知
    /// combination picker in this editor.
    private static let overallValue = "__overall__"

    init(
        rule: RemainingNotificationRule?,
        categories: [String],
        taskTags: Set<String> = [],
        onSave: @escaping (RemainingNotificationRule) -> Void,
        onDelete: (() -> Void)? = nil
    ) {
        original = rule
        self.categories = categories
        self.taskTags = taskTags
        self.onSave = onSave
        self.onDelete = onDelete

        let calendar = Calendar.current
        let now = Date()
        _isEnabled = State(initialValue: rule?.isEnabled ?? true)
        _aggregateEnabled = State(initialValue: rule?.aggregateEnabled ?? true)
        _individualEnabled = State(initialValue: rule?.individualEnabled ?? true)
        _memo = State(initialValue: rule?.memo ?? "")
        _target = State(initialValue: rule?.tag ?? Self.overallValue)
        _targetDay = State(initialValue: rule?.targetDay ?? .unspecified)
        _startTime = State(initialValue: calendar.date(bySettingHour: rule?.hour ?? 20, minute: rule?.minute ?? 0, second: 0, of: now) ?? now)
        _scope = State(initialValue: rule?.scope ?? .todayTarget)
        _includeOptional = State(initialValue: rule?.includeOptional ?? false)
        _repeats = State(initialValue: rule?.intervalMinutes != nil)
        let interval = rule?.intervalMinutes ?? 30
        _intervalPreset = State(initialValue: [15, 30, 60, 120].contains(interval) ? interval : 0)
        _customIntervalMinutes = State(initialValue: interval)
        _intervalMode = State(initialValue: rule?.effectiveIntervalMode ?? .fixed)
        _stopMode = State(initialValue: rule?.stopMode ?? .sameDay)
        _hasMaxCount = State(initialValue: rule?.maxCount != nil)
        _maxCountText = State(initialValue: String(rule?.maxCount ?? 3))
        _preNotifications = State(
            initialValue: rule?.preNotifications ?? [])
        _hasEnd = State(initialValue: rule?.endTimeMinutes != nil || rule?.endDate != nil)
        let endMinutes = rule?.endTimeMinutes ?? 22 * 60
        _endTime = State(initialValue: calendar.date(bySettingHour: endMinutes / 60, minute: endMinutes % 60, second: 0, of: now) ?? now)
        _endDate = State(initialValue: rule?.endDate ?? calendar.date(byAdding: .day, value: 1, to: now) ?? now)
    }

    private var isTaskTarget: Bool {
        target != Self.overallValue && taskTags.contains(target)
    }

    /// The one list both the rule's 対象 and each
    /// 事前通知 combination choose from, in the same
    /// order: 「全体」, every tag (normal and task tags
    /// alike), then 「なし」. The value is the stored
    /// form with 「全体」 as "__overall__", the same
    /// stand-in the 対象 picker has always used, so a
    /// combination's nil tag and the rule's nil tag
    /// read as the same choice. A combination naming
    /// something outside this list (a hand-edited
    /// backup) stays listed after 「なし」, as before,
    /// so it can still be seen and deleted.
    private var targetOptions:
        [(value: String, label: String)] {
        var options: [(value: String, label: String)] = [
            (value: Self.overallValue, label: "全体")
        ]
        options += categories.map {
            (value: $0, label: $0)
        }
        options.append((value: "なし", label: "なし"))
        return options
    }

    private func preNotificationOptions(
        for combination: RemainingPreNotification
    ) -> [(value: String, label: String)] {
        let current = combination.tag ?? Self.overallValue
        guard !targetOptions.contains(
            where: { $0.value == current })
        else { return targetOptions }
        return targetOptions
            + [(value: current, label: current)]
    }

    private func preNotificationTagBinding(
        _ index: Int
    ) -> Binding<String> {
        Binding(
            get: {
                preNotifications[index].tag ?? Self.overallValue
            },
            set: { value in
                var updated = preNotifications[index]
                updated.tag = value == Self.overallValue
                    ? nil : value
                // The same tag and minutes twice in one
                // rule is not registered.
                guard !preNotifications.enumerated().contains(
                    where: {
                        $0.offset != index && $0.element == updated
                    }) else { return }
                preNotifications[index] = updated
            })
    }

    private func preNotificationMinutesBinding(
        _ index: Int
    ) -> Binding<Int> {
        Binding(
            get: { preNotifications[index].minutesBefore },
            set: { minutes in
                var updated = preNotifications[index]
                updated.minutesBefore = minutes
                guard !preNotifications.enumerated().contains(
                    where: {
                        $0.offset != index && $0.element == updated
                    }) else { return }
                preNotifications[index] = updated
            })
    }

    /// The combination 「事前通知を追加」 starts from:
    /// the first choice in list order (「全体」, then
    /// the tags, then 「なし」) and the smallest minutes
    /// not already registered for it, so a fresh row
    /// starts as 「全体・5分前」.
    private var nextPreNotification:
        RemainingPreNotification? {
        for option in targetOptions {
            for minutes in RemainingPreNotification.choices {
                let candidate = RemainingPreNotification(
                    tag: option.value == Self.overallValue
                        ? nil : option.value,
                    minutesBefore: minutes)
                if !preNotifications.contains(candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("通知する", isOn: $isEnabled)
                    Picker("対象", selection: $target) {
                        ForEach(targetOptions, id: \.value) {
                            option in
                            Text(option.label).tag(option.value)
                        }
                    }
                    .tint(.primary)
                    Picker("過ごし方", selection: $targetDay) {
                        ForEach(RemainingNotificationTargetDay
                            .editorCases(current: targetDay)) { value in
                            Text(value.editorLabel).tag(value)
                        }
                    }
                    .tint(.primary)
                    if !isTaskTarget {
                        Toggle("まとめ通知", isOn: $aggregateEnabled)
                    }
                    Toggle("個別通知（開始時刻・完了確認）", isOn: $individualEnabled)
                    TextField("メモ", text: $memo)
                    if isTaskTarget {
                        Text("タスクの時刻から通知します")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if aggregateEnabled {
                        DatePicker("開始時刻", selection: $startTime, displayedComponents: .hourAndMinute)
                        Picker("残りの範囲", selection: $scope) {
                            ForEach(RemainingNotificationScope.allCases) { value in
                                Text(value.label).tag(value)
                            }
                        }
                        .tint(.primary)
                        Toggle("任意サイトを含める", isOn: $includeOptional)
                    }
                }

                Section("事前通知（開始前）") {
                    ForEach(
                        Array(preNotifications.enumerated()),
                        id: \.offset
                    ) { index, combination in
                        HStack(spacing: 8) {
                            Picker(
                                "対象",
                                selection:
                                    preNotificationTagBinding(index)
                            ) {
                                ForEach(
                                    preNotificationOptions(
                                        for: combination),
                                    id: \.value
                                ) { option in
                                    Text(option.label)
                                        .tag(option.value)
                                }
                            }
                            .labelsHidden()
                            .tint(.primary)
                            Picker(
                                "何分前か",
                                selection:
                                    preNotificationMinutesBinding(
                                        index)
                            ) {
                                ForEach(
                                    Array(Set(
                                        RemainingPreNotification
                                            .choices
                                            + [combination
                                                .minutesBefore]))
                                        .sorted(),
                                    id: \.self
                                ) { minutes in
                                    Text(RemainingPreNotification
                                        .label(
                                            minutesBefore: minutes))
                                        .tag(minutes)
                                }
                            }
                            .labelsHidden()
                            .tint(.primary)
                            .fixedSize()
                            Spacer(minLength: 0)
                            // Borderless, like the other
                            // icon buttons inside list rows:
                            // without it the row's pickers
                            // take the tap and the trash
                            // never receives it, so the row
                            // could not be deleted before
                            // saving either.
                            Button(role: .destructive) {
                                preNotifications.remove(
                                    at: index)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(
                                "事前通知の組み合わせを削除")
                        }
                    }
                    Button {
                        if let next = nextPreNotification {
                            preNotifications.append(next)
                        }
                    } label: {
                        Label("事前通知を追加",
                              systemImage: "plus.circle")
                    }
                    .disabled(nextPreNotification == nil)
                    Text("開始時刻のあるタスクとサイトに、開始時刻ちょうどの個別通知とは別に1回だけ出します。個別通知がオフのときは出ません。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("繰り返し") {
                    Toggle("繰り返す", isOn: $repeats)
                    if repeats {
                        Picker("間隔", selection: $intervalPreset) {
                            Text("15分").tag(15)
                            Text("30分").tag(30)
                            Text("1時間").tag(60)
                            Text("2時間").tag(120)
                            Text("自由入力").tag(0)
                        }
                        .tint(.primary)
                        if intervalPreset == 0 {
                            MinutesDurationField(
                                title: "間隔",
                                minutes: $customIntervalMinutes,
                                range: 5...1440)
                        }
                        Picker("間隔の方式", selection: $intervalMode) {
                            ForEach(RemainingNotificationIntervalMode.allCases) { value in
                                Text(value.label).tag(value)
                            }
                        }
                        .tint(.primary)
                        if intervalMode == .additive {
                            Text("間隔が少しずつ伸びます。5分なら、5分後、次は10分後、その次は15分後…と通知します。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Picker("止め方", selection: $stopMode) {
                        ForEach(RemainingNotificationStopMode.allCases) { value in
                            Text(value.label).tag(value)
                        }
                    }
                    .tint(.primary)
                }

                Section("終わり") {
                    Toggle("最大回数を指定", isOn: $hasMaxCount)
                    if hasMaxCount {
                        HStack {
                            Text("最大回数")
                            Spacer()
                            TextField("回", text: $maxCountText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 80)
                            Text("回")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Toggle("終了を指定", isOn: $hasEnd)
                    if hasEnd {
                        if stopMode == .sameDay {
                            DatePicker("終了時刻", selection: $endTime, displayedComponents: .hourAndMinute)
                        } else {
                            DatePicker("終了日時", selection: $endDate, displayedComponents: [.date, .hourAndMinute])
                        }
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }

                if original != nil, let onDelete {
                    Section {
                        Button(role: .destructive) {
                            onDelete()
                            dismiss()
                        } label: {
                            Label("この通知ルールを削除", systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle(original == nil ? "未完了通知を追加" : "未完了通知を編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                }
            }
        }
    }

    private func save() {
        let calendar = Calendar.current
        let startParts = calendar.dateComponents([.hour, .minute], from: startTime)
        let startMinutes = (startParts.hour ?? 20) * 60 + (startParts.minute ?? 0)

        var interval: Int?
        if repeats {
            interval = intervalPreset == 0 ? customIntervalMinutes : intervalPreset
            guard let interval, (5...1440).contains(interval) else {
                errorMessage = "間隔は5分から24時間（1440分）で入力してください。"
                return
            }
        }

        var maxCount: Int?
        if hasMaxCount {
            maxCount = Int(maxCountText.trimmingCharacters(in: .whitespacesAndNewlines))
            guard let maxCount, maxCount >= 1 else {
                errorMessage = "最大回数は1回以上で入力してください。"
                return
            }
        }

        var endTimeMinutes: Int?
        var savedEndDate: Date?
        if hasEnd {
            switch stopMode {
            case .sameDay:
                let parts = calendar.dateComponents([.hour, .minute], from: endTime)
                endTimeMinutes = (parts.hour ?? 22) * 60 + (parts.minute ?? 0)
                // A task rule has no start time of its own, so its end time
                // is not compared against the stored start value.
                guard let endTimeMinutes, isTaskTarget || !aggregateEnabled || endTimeMinutes > startMinutes else {
                    errorMessage = "終了時刻は開始時刻より後にしてください。"
                    return
                }
            case .untilStoppedOrCompleted:
                let normalizedEndDate =
                    dateWithSecondsZeroed(endDate)
                guard normalizedEndDate > Date() else {
                    errorMessage = "終了日時は未来の日時を指定してください。"
                    return
                }
                savedEndDate = normalizedEndDate
            }
        }

        var rule = original ?? RemainingNotificationRule()
        rule.tag = target == Self.overallValue ? nil : target
        rule.targetDay = targetDay
        rule.isEnabled = isEnabled
        rule.aggregateEnabled = aggregateEnabled
        rule.individualEnabled = individualEnabled
        rule.preNotifications = preNotifications
        rule.memo = memo.trimmingCharacters(in: .whitespacesAndNewlines)
        rule.hour = startParts.hour ?? 20
        rule.minute = startParts.minute ?? 0
        rule.scope = scope
        rule.includeOptional = includeOptional
        rule.intervalMinutes = interval
        rule.intervalMode = interval == nil ? nil : intervalMode
        rule.maxCount = maxCount
        rule.stopMode = stopMode
        if stopMode == .sameDay {
            rule.endTimeMinutes = endTimeMinutes
            rule.endDate = nil
        } else {
            rule.endTimeMinutes = nil
            rule.endDate = savedEndDate
        }
        onSave(rule)
        dismiss()
    }
}
