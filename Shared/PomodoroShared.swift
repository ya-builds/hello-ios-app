import Foundation
#if os(iOS)
import AlarmKit
import SwiftUI
import UserNotifications
#endif

/// Independent Pomodoro timer state shared by the iPhone app and its
/// widget extension through the existing widget App Group. It is not a
/// task and is deliberately not attached to a site/task card.
/// What the compact Dynamic Island shows for each Live Activity
/// kind. The Lock Screen and expanded (long-press) presentations
/// are unaffected.
enum RemainingDynamicIslandDisplay: String, Codable, Equatable, CaseIterable {
    case nextTaskAndCount
    case countOnly
    case characterAndCount
    /// Smallest footprint: one small icon, no text, so the
    /// island stays as narrow as possible.
    case iconOnly
}

enum PomodoroDynamicIslandDisplay: String, Codable, Equatable, CaseIterable {
    case characterAndTime
    case tomatoAndTime
    case timeOnly
    case phaseAndTime
    case iconOnly
}

enum StartedEntryDynamicIslandDisplay: String, Codable, Equatable, CaseIterable {
    case titleAndTime
    case timeOnly
    case characterAndTime
    case iconOnly
}

/// Which incomplete task the remaining-task Live Activity puts
/// first: the top of the list, or the nearest start time /
/// deadline within the configured range.
enum RemainingTaskSelectionMode: String, Codable, Equatable, CaseIterable {
    case first
    case near
}

/// In near mode, which time orders the near tasks. Tasks without
/// the priority time go after the ones that have it, ordered by
/// their other time.
enum RemainingNearPriority: String, Codable, Equatable, CaseIterable {
    case startTime
    case deadline
}

/// The one 直近 rule shared by the remaining-task Live Activity,
/// the widget, the iPhone list's 直近順 sort and the Watch list:
/// candidates whose start time or deadline is within the range
/// (past times included) come first, ordered by the priority
/// time; entries without the priority time go after those that
/// have it, ordered by their other time, and ties keep the
/// incoming order. Everything else keeps its incoming order
/// behind them. Callers decide candidacy (for example started
/// or done entries, and sites without a start time, are not
/// candidates); the range/priority judgement itself lives only
/// here so the surfaces cannot drift apart.
enum NearOrdering {
    static func partition<T>(
        _ items: [T],
        rangeMinutes: Int,
        priority: RemainingNearPriority,
        now: Date,
        isCandidate: (T) -> Bool,
        scheduledStartAt: (T) -> Date?,
        deadlineAt: (T) -> Date?
    ) -> (near: [T], rest: [T]) {
        let range = TimeInterval(min(max(rangeMinutes, 1), 1440) * 60)
        let horizon = now.addingTimeInterval(range)
        func isNear(_ item: T) -> Bool {
            guard isCandidate(item) else { return false }
            return [scheduledStartAt(item), deadlineAt(item)]
                .compactMap { $0 }
                .contains { $0 <= horizon }
        }
        let indexed = Array(items.enumerated())
        let near = indexed.filter { isNear($0.element) }
        guard !near.isEmpty else { return ([], items) }
        func priorityTime(_ item: T) -> Date? {
            priority == .startTime
                ? scheduledStartAt(item) : deadlineAt(item)
        }
        func otherTime(_ item: T) -> Date? {
            priority == .startTime
                ? deadlineAt(item) : scheduledStartAt(item)
        }
        let orderedNear = near.sorted { lhs, rhs in
            switch (priorityTime(lhs.element), priorityTime(rhs.element)) {
            case let (left?, right?):
                if left != right { return left < right }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                let left = otherTime(lhs.element) ?? .distantFuture
                let right = otherTime(rhs.element) ?? .distantFuture
                if left != right { return left < right }
            }
            return lhs.offset < rhs.offset
        }
        let nearOffsets = Set(orderedNear.map(\.offset))
        return (
            orderedNear.map(\.element),
            indexed.filter { !nearOffsets.contains($0.offset) }
                .map(\.element))
    }

    static func ordered<T>(
        _ items: [T],
        rangeMinutes: Int,
        priority: RemainingNearPriority,
        now: Date,
        isCandidate: (T) -> Bool,
        scheduledStartAt: (T) -> Date?,
        deadlineAt: (T) -> Date?
    ) -> [T] {
        let parts = partition(
            items, rangeMinutes: rangeMinutes, priority: priority,
            now: now, isCandidate: isCandidate,
            scheduledStartAt: scheduledStartAt, deadlineAt: deadlineAt)
        return parts.near + parts.rest
    }
}

/// How the compact Dynamic Island writes the remaining-task
/// count. In near mode with 2 near tasks out of 3 incomplete:
/// `none` shows no count, `nearAndTotal` reads 2/3件,
/// `remainingNear` reads 残2件, `remainingShort` reads 残2 and
/// `numberOnly` reads 2, so the island can stay narrow. Outside
/// near mode the count is the incomplete total, with 残 added
/// only for the two remaining forms.
enum RemainingCountDisplay: String, Codable, Equatable, CaseIterable {
    case nearAndTotal
    case plainCount
    case remainingNear
    case remainingShort
    case numberOnly
    case none
    /// Right side shows the next task's start time instead of a
    /// count. Added when the started-entry and remaining-task
    /// settings were unified into one common screen.
    case time
}

/// What the right side of the compact Dynamic Island shows, set
/// separately for started entries and remaining tasks through the
/// same common settings screen.
enum LiveActivityRightDisplay: String, Codable, Equatable, CaseIterable {
    case count
    case time
    case fixedText
    case none
}

/// Whether the compact Dynamic Island uses the normal
/// remaining-task display settings when the list has nothing
/// to show, or its own set of the same items. This only
/// changes the small Dynamic Island look at zero; whether the
/// activity itself stays is
/// `remainingLiveActivityKeepWhenZeroEnabled`, and the Lock
/// Screen and widget are unaffected.
enum RemainingZeroDynamicIslandMode: String, Codable, Equatable, CaseIterable {
    case followNormal
    case custom
}

/// The 0件のとき Dynamic Island settings: the same items as
/// the normal remaining-task Dynamic Island settings, kept
/// as one value so settings, backup, reset and Live Activity
/// content cannot drop individual fields. Defaults match the
/// normal defaults except the left fixed text, which starts
/// as 完了 at zero; switching to 個別に設定する in settings
/// first copies the current normal values but keeps this
/// fixed text (see `hasBeenCustomized`), so existing saved
/// values are not replaced.
struct RemainingZeroDynamicIslandSettings: Codable, Equatable, Hashable {
    var mode: RemainingZeroDynamicIslandMode = .followNormal
    var leadingItems: RemainingDynamicIslandLeadingItems = .default
    var nameCharacterLimit: Int = 6
    var rightDisplay: LiveActivityRightDisplay = .count
    var countDisplay: RemainingCountDisplay = .nearAndTotal
    var fixedText: String = "完了"
    var rightFixedText: String = ""
    /// True once the user has opened the custom values, so
    /// switching back and forth does not overwrite them with
    /// the normal values again.
    var hasBeenCustomized: Bool = false
}

/// Values available to the fixed-text format on both sides of
/// the compact Dynamic Island, for remaining and started
/// entries alike. Missing values are empty strings.
struct LiveActivityFixedTextValues: Equatable {
    var taskName: String = ""
    var count: String = ""
    var time: String = ""
    var deadline: String = ""
    var estimate: String = ""
    var doneCount: String = ""
    var targetCount: String = ""
    var nextTaskName: String = ""
    var nextStartTime: String = ""
    var isOverdue: Bool = false
}

/// The one fixed-text expansion shared by the left and right
/// sides and by remaining and started entries: %1 task name,
/// %2 count, %3 time, %4 deadline, %5 estimate, %6 done today,
/// %7 today's target total, %8 next task name, %9 next start
/// time, %A 超過 / %B 超 while overdue, %% a literal %. Any
/// other use of % is left exactly as written.
enum LiveActivityFixedTextFormat {
    static func expand(
        _ template: String, values: LiveActivityFixedTextValues
    ) -> String {
        var result = ""
        var index = template.startIndex
        while index < template.endIndex {
            let character = template[index]
            guard character == "%" else {
                result.append(character)
                index = template.index(after: index)
                continue
            }
            let next = template.index(after: index)
            guard next < template.endIndex else {
                result.append(character)
                break
            }
            switch template[next] {
            case "1": result += values.taskName
            case "2": result += values.count
            case "3": result += values.time
            case "4": result += values.deadline
            case "5": result += values.estimate
            case "6": result += values.doneCount
            case "7": result += values.targetCount
            case "8": result += values.nextTaskName
            case "9": result += values.nextStartTime
            case "A": if values.isOverdue { result += "超過" }
            case "B": if values.isOverdue { result += "超" }
            case "%": result += "%"
            default:
                result.append(character)
                result.append(template[next])
            }
            index = template.index(after: next)
        }
        return result
    }

    /// Clock time as H:mm, matching the other island times.
    static func clockText(_ date: Date?) -> String {
        guard let date else { return "" }
        let parts = Calendar.current.dateComponents(
            [.hour, .minute], from: date)
        return String(
            format: "%d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// Elapsed time as m:ss, or h:mm:ss past an hour, matching
    /// the started-entry timer.
    static func elapsedText(
        since start: Date, at date: Date = Date()
    ) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(start)))
        if seconds >= 3600 {
            return String(
                format: "%d:%02d:%02d",
                seconds / 3600, (seconds / 60) % 60, seconds % 60)
        }
        return String(
            format: "%d:%02d", seconds / 60, seconds % 60)
    }

    static func estimateText(_ minutes: Int?) -> String {
        guard let minutes, minutes > 0 else { return "" }
        return "\(minutes)分"
    }
}

/// The display settings started entries and remaining tasks share:
/// same items, separate values per kind. The settings screen is
/// one common component bound to this value for each kind.
struct LiveActivityKindDisplaySettings: Equatable {
    var leadingItems: RemainingDynamicIslandLeadingItems
    var rightDisplay: LiveActivityRightDisplay
    /// This kind's own count pattern, used when `rightDisplay`
    /// is `.count` and for the fixed-text %2 value.
    var countDisplay: RemainingCountDisplay
    var nameCharacterLimit: Int
    var overdueColor: RemainingOverdueColor
    var lockRowCount: Int
    var lockTextSize: RemainingLockTextSize
    var lockButtonSize: RemainingLockButtonSize
    var lockCharacterSize: RemainingLockCharacterSize
    /// Widget rows show the scheduled start time ("9:00").
    var widgetShowsTime: Bool
    /// Live Activity row buttons for this kind.
    var liveActivityShowsPause: Bool
    var liveActivityAdditionalAction: PhoneWidgetAdditionalAction
    /// Lock Screen / expanded Dynamic Island content. The name
    /// is always present; the other items are independent.
    var displayContent: LiveActivityDisplayContent
    /// Fixed text for the compact Dynamic Island left side,
    /// shown when `leadingItems` contains `.fixedText`.
    var fixedText: String
    /// Fixed text for the compact Dynamic Island right side,
    /// shown when `rightDisplay` is `.fixedText`. Empty by
    /// default, and empty shows nothing on the right.
    var rightFixedText: String
}

/// Content shown for one remaining or started entry on the Lock
/// Screen and in the expanded Dynamic Island. Both kinds use the
/// same items with separate values. `name` is mandatory and is
/// forced back on by `PomodoroSettings.normalized`.
struct LiveActivityDisplayContent: OptionSet, Codable, Equatable, Hashable {
    let rawValue: Int

    static let name = LiveActivityDisplayContent(rawValue: 1 << 0)
    static let time = LiveActivityDisplayContent(rawValue: 1 << 1)
    static let tag = LiveActivityDisplayContent(rawValue: 1 << 2)
    static let estimate = LiveActivityDisplayContent(rawValue: 1 << 3)
    static let memo = LiveActivityDisplayContent(rawValue: 1 << 4)

    static let remainingDefault: LiveActivityDisplayContent = [.name, .time]

    /// Started-entry initial content matching the former row-count
    /// look: name/time always, tag/estimate from two rows, memo
    /// from three rows.
    static func startedDefault(lockRowCount: Int) -> LiveActivityDisplayContent {
        var content: LiveActivityDisplayContent = [.name, .time]
        if lockRowCount >= 2 { content.formUnion([.tag, .estimate]) }
        if lockRowCount >= 3 { content.insert(.memo) }
        return content
    }

    var rawNames: [String] {
        var names: [String] = []
        if contains(.name) { names.append("name") }
        if contains(.time) { names.append("time") }
        if contains(.tag) { names.append("tag") }
        if contains(.estimate) { names.append("estimate") }
        if contains(.memo) { names.append("memo") }
        return names
    }

    init(rawValue: Int) { self.rawValue = rawValue }

    init(rawNames: [String]) {
        var content: LiveActivityDisplayContent = [.name]
        for name in rawNames {
            switch name {
            case "name": content.insert(.name)
            case "time": content.insert(.time)
            case "tag": content.insert(.tag)
            case "estimate": content.insert(.estimate)
            case "memo": content.insert(.memo)
            default: break
            }
        }
        self = content
    }
}

/// Lock Screen sizes for the remaining-task Live Activity. The
/// activity height follows its content, so there is deliberately
/// no separate height setting: row count, text, buttons and the
/// character decide it. Dynamic Island is unaffected.
enum RemainingLockTextSize: String, Codable, Equatable, CaseIterable {
    case small
    case standard
    case large
}

enum RemainingLockButtonSize: String, Codable, Equatable, CaseIterable {
    case small
    case standard
    case large
}

enum RemainingLockCharacterSize: String, Codable, Equatable, CaseIterable {
    case none
    case small
    case standard
    case large
}

/// Color of the shown items (name and time text) while a shown
/// entry is overdue, on the Lock Screen, in Dynamic Island and
/// in the widget. `none` keeps the usual colors. There is no
/// 超過 badge; the text colour alone carries it, so the name
/// keeps its width.
enum RemainingOverdueColor: String, Codable, Equatable, CaseIterable {
    case lightRed
    case red
    case orange
    case none

    /// Choice names and order are defined once in AppSettings
    /// (the list setting); each kind keeps its own value.
    var label: String {
        AppSettings.choiceLabel(.listOverdueColor, value: rawValue)
            ?? rawValue
    }

    /// Hex for the colored choices; nil for 色なし.
    var hex: String? {
        switch self {
        case .lightRed: return "FF9E99"
        case .red: return "FF453A"
        case .orange: return "FF9F0A"
        case .none: return nil
        }
    }
}

/// What the left side of the compact Dynamic Island shows for
/// the remaining-task activity; the right side is the count
/// (`RemainingCountDisplay`). Each item is an independent
/// on/off choice, so they can be combined (for example the paw
/// icon plus the task name, as the old combined choice showed);
/// all off is the なし state. Displayed in icon, character,
/// task-name order.
struct RemainingDynamicIslandLeadingItems:
    OptionSet, Codable, Equatable, Hashable {
    let rawValue: Int

    static let icon = RemainingDynamicIslandLeadingItems(rawValue: 1 << 0)
    static let character = RemainingDynamicIslandLeadingItems(rawValue: 1 << 1)
    static let name = RemainingDynamicIslandLeadingItems(rawValue: 1 << 2)
    static let fixedText = RemainingDynamicIslandLeadingItems(rawValue: 1 << 3)

    /// The default combination, matching the look before the
    /// left/right split: paw icon plus task name.
    static let `default`: RemainingDynamicIslandLeadingItems = [.icon, .name]

    /// Stable string names for settings/backups and Live
    /// Activity content, in display order.
    var rawNames: [String] {
        var names: [String] = []
        if contains(.icon) { names.append("icon") }
        if contains(.character) { names.append("character") }
        if contains(.name) { names.append("name") }
        if contains(.fixedText) { names.append("fixedText") }
        return names
    }

    init(rawValue: Int) {
        self.rawValue = rawValue
    }

    init(rawNames: [String]) {
        var items: RemainingDynamicIslandLeadingItems = []
        for name in rawNames {
            switch name {
            case "icon": items.insert(.icon)
            case "character": items.insert(.character)
            case "name": items.insert(.name)
            case "fixedText": items.insert(.fixedText)
            default: break
            }
        }
        self = items
    }

    /// The combination the old combined choice maps to.
    init(legacy: RemainingDynamicIslandDisplay) {
        switch legacy {
        case .nextTaskAndCount: self = [.icon, .name]
        case .countOnly: self = []
        case .characterAndCount: self = [.character]
        case .iconOnly: self = [.icon]
        }
    }

    /// The combination the short-lived single-choice left side
    /// (タスク名 / キャラクター / アイコン / なし) maps to.
    init(singleChoiceRawValue: String) {
        switch singleChoiceRawValue {
        case "name": self = [.name]
        case "character": self = [.character]
        case "icon": self = [.icon]
        case "none": self = []
        default: self = .default
        }
    }

    /// Approximate single-choice value, written so a version
    /// with the single-choice left side reading a newer backup
    /// gets a close look.
    var approximateSingleChoiceRawValue: String {
        if contains(.name) { return "name" }
        if contains(.character) { return "character" }
        if contains(.icon) { return "icon" }
        return "none"
    }
}

/// Which kind of Live Activity is prominent in the compact
/// Dynamic Island. `automatic` follows the situation (Pomodoro,
/// then started entries, then remaining tasks). A prioritised kind
/// moves to the front while it is active; when it is not active,
/// the automatic order decides among the kinds that are.
enum DynamicIslandPriorityMode: String, Codable, Equatable, CaseIterable {
    case automatic
    case pomodoro
    case startedEntry
    case remainingTasks
}

/// Ambient sound played only while a focus phase is running.
/// `none` is the default. Each kind is a downloaded loop file
/// (see PomodoroAmbientDownloadStore); no audio files are
/// bundled and nothing is synthesised. A selected kind whose
/// file is not on the device stays silent.
enum PomodoroAmbientSound: String, Codable, Equatable, CaseIterable {
    case none
    case rain
    case waves
    case wind
    case stream
    case forest
    case whiteNoise
    case campfire
    case cafe
    case rainyCafe
    case library
    case livelyCafe

    var label: String {
        switch self {
        case .none: return "なし"
        case .rain: return "雨"
        case .waves: return "波"
        case .wind: return "風"
        case .stream: return "川のせせらぎ"
        case .forest: return "森の音・鳥のさえずり"
        case .whiteNoise: return "ホワイトノイズ"
        case .campfire: return "焚き火"
        case .cafe: return "カフェのざわめき"
        case .rainyCafe: return "雨の日のカフェ"
        case .library: return "図書館"
        case .livelyCafe: return "賑やかなカフェ"
        }
    }
}

/// One registered Pomodoro combination: focus, break, how
/// many focus rounds before a long break, the long break,
/// the two auto-start switches and the ambient sound. A
/// user-added preset's name defaults to the time combination
/// itself (「25分・5分・4回・15分」); the initial preset is
/// 「基本設定」. Either can be renamed freely.
/// Editing the active values never edits a preset; a preset
/// changes only through its explicit edit action, and it
/// takes effect only through its explicit apply action.
///
/// The auto-start and ambient fields are optional only for
/// presets saved before they were part of a preset. Such a
/// preset does not specify them, so applying it leaves the
/// current switches and sound as they are instead of
/// converting the old preset to guessed values. Adding or
/// editing a preset records the current values, after which
/// they are part of that preset.
struct PomodoroPreset: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var focusMinutes: Int
    var breakMinutes: Int
    var longBreakEvery: Int
    var longBreakMinutes: Int
    var autoStartBreakAfterFocus: Bool?
    var autoStartFocusAfterBreak: Bool?
    var ambientSound: PomodoroAmbientSound?
    /// Phase-end announcement choices, optional for the
    /// same reason as the fields above: a preset saved
    /// before they were part of a preset does not specify
    /// them, so applying it leaves the current choices.
    var focusEndAlert: PomodoroEndAlertSettings?
    var breakEndAlert: PomodoroEndAlertSettings?

    init(
        id: UUID = UUID(),
        name: String? = nil,
        focusMinutes: Int,
        breakMinutes: Int,
        longBreakEvery: Int,
        longBreakMinutes: Int,
        autoStartBreakAfterFocus: Bool? = nil,
        autoStartFocusAfterBreak: Bool? = nil,
        ambientSound: PomodoroAmbientSound? = nil,
        focusEndAlert: PomodoroEndAlertSettings? = nil,
        breakEndAlert: PomodoroEndAlertSettings? = nil
    ) {
        self.id = id
        self.focusMinutes = focusMinutes
        self.breakMinutes = breakMinutes
        self.longBreakEvery = longBreakEvery
        self.longBreakMinutes = longBreakMinutes
        self.autoStartBreakAfterFocus = autoStartBreakAfterFocus
        self.autoStartFocusAfterBreak = autoStartFocusAfterBreak
        self.ambientSound = ambientSound
        self.focusEndAlert = focusEndAlert
        self.breakEndAlert = breakEndAlert
        self.name = name ?? Self.defaultName(
            focusMinutes: focusMinutes,
            breakMinutes: breakMinutes,
            longBreakEvery: longBreakEvery,
            longBreakMinutes: longBreakMinutes)
    }

    static func defaultName(
        focusMinutes: Int, breakMinutes: Int,
        longBreakEvery: Int, longBreakMinutes: Int
    ) -> String {
        "\(focusMinutes)分・\(breakMinutes)分"
            + "・\(longBreakEvery)回・\(longBreakMinutes)分"
    }

    var defaultName: String {
        Self.defaultName(
            focusMinutes: focusMinutes,
            breakMinutes: breakMinutes,
            longBreakEvery: longBreakEvery,
            longBreakMinutes: longBreakMinutes)
    }

    var normalized: PomodoroPreset {
        var copy = self
        copy.focusMinutes = min(max(focusMinutes, 1), 240)
        copy.breakMinutes = min(max(breakMinutes, 1), 120)
        copy.longBreakEvery = min(max(longBreakEvery, 1), 20)
        copy.longBreakMinutes = min(max(longBreakMinutes, 1), 180)
        if copy.name.trimmingCharacters(
            in: .whitespacesAndNewlines).isEmpty {
            copy.name = copy.defaultName
        }
        return copy
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, focusMinutes, breakMinutes
        case longBreakEvery, longBreakMinutes
        case autoStartBreakAfterFocus
        case autoStartFocusAfterBreak
        case ambientSound
        case focusEndAlert
        case breakEndAlert
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id)
            ?? UUID()
        focusMinutes = try container.decodeIfPresent(
            Int.self, forKey: .focusMinutes) ?? 25
        breakMinutes = try container.decodeIfPresent(
            Int.self, forKey: .breakMinutes) ?? 5
        longBreakEvery = try container.decodeIfPresent(
            Int.self, forKey: .longBreakEvery) ?? 4
        longBreakMinutes = try container.decodeIfPresent(
            Int.self, forKey: .longBreakMinutes) ?? 15
        name = try container.decodeIfPresent(
            String.self, forKey: .name)
            ?? Self.defaultName(
                focusMinutes: focusMinutes,
                breakMinutes: breakMinutes,
                longBreakEvery: longBreakEvery,
                longBreakMinutes: longBreakMinutes)
        // Absent in presets saved before these were part of
        // a preset: nil keeps them unspecified (see above).
        // An unknown ambient raw value also stays nil rather
        // than failing the whole settings decode.
        autoStartBreakAfterFocus = try container.decodeIfPresent(
            Bool.self, forKey: .autoStartBreakAfterFocus)
        autoStartFocusAfterBreak = try container.decodeIfPresent(
            Bool.self, forKey: .autoStartFocusAfterBreak)
        ambientSound = try container.decodeIfPresent(
            String.self, forKey: .ambientSound)
            .flatMap(PomodoroAmbientSound.init(rawValue:))
        focusEndAlert = try container.decodeIfPresent(
            PomodoroEndAlertSettings.self, forKey: .focusEndAlert)
        breakEndAlert = try container.decodeIfPresent(
            PomodoroEndAlertSettings.self, forKey: .breakEndAlert)
    }
}

struct PomodoroSettings: Codable, Equatable {
    var focusMinutes: Int = 25
    var breakMinutes: Int = 5
    var longBreakEvery: Int = 4
    var longBreakMinutes: Int = 15
    /// Registered combinations. The values above stay the
    /// active combination (older versions and the widget read
    /// only those); applying a preset copies its values into
    /// them, while editing the active values never edits a
    /// preset. Settings/backups saved before presets existed
    /// get one preset made from the values they carry.
    var presets: [PomodoroPreset] = [
        PomodoroSettings.initialPreset(
            focusMinutes: 25, breakMinutes: 5,
            longBreakEvery: 4, longBreakMinutes: 15,
            autoStartBreakAfterFocus: false,
            autoStartFocusAfterBreak: false,
            ambientSound: PomodoroAmbientSound.none,
            focusEndAlert: .default,
            breakEndAlert: .default)
    ]
    var selectedPresetID: UUID? = PomodoroSettings.defaultPresetID

    static let defaultPresetID = UUID(
        uuidString: "00000000-0000-4000-8000-000000000001")!

    /// Name of the preset created for a new/reset settings
    /// value (and when an older settings/backup value has no
    /// preset list yet). Existing presets are never renamed
    /// to this; a restored preset keeps its saved name.
    static let initialPresetName = "基本設定"

    /// The one initial-preset construction, shared by the
    /// new/reset default, the memberwise initializer's
    /// no-preset-list case and decoding a value saved before
    /// presets existed. The deterministic id keeps the
    /// shared and local copies identical on every load.
    static func initialPreset(
        focusMinutes: Int,
        breakMinutes: Int,
        longBreakEvery: Int,
        longBreakMinutes: Int,
        autoStartBreakAfterFocus: Bool? = nil,
        autoStartFocusAfterBreak: Bool? = nil,
        ambientSound: PomodoroAmbientSound? = nil,
        focusEndAlert: PomodoroEndAlertSettings? = nil,
        breakEndAlert: PomodoroEndAlertSettings? = nil
    ) -> PomodoroPreset {
        PomodoroPreset(
            id: defaultPresetID,
            name: initialPresetName,
            focusMinutes: focusMinutes,
            breakMinutes: breakMinutes,
            longBreakEvery: longBreakEvery,
            longBreakMinutes: longBreakMinutes,
            autoStartBreakAfterFocus: autoStartBreakAfterFocus,
            autoStartFocusAfterBreak: autoStartFocusAfterBreak,
            ambientSound: ambientSound,
            focusEndAlert: focusEndAlert,
            breakEndAlert: breakEndAlert)
    }
    /// Start the break automatically when a focus phase ends.
    /// Separate from `autoStartFocusAfterBreak`; both default
    /// off, keeping the previous awaiting-choice behaviour.
    var autoStartBreakAfterFocus: Bool = false
    /// Start the next focus automatically when a break ends.
    var autoStartFocusAfterBreak: Bool = false
    /// Ambient sound during focus only. Defaults to none.
    var ambientSound: PomodoroAmbientSound = .none
    /// How the end of a focus phase / a break announces
    /// itself. Optional only so a value saved before this
    /// setting existed (an older settings value or backup)
    /// can be told apart from a chosen one: absent reads
    /// as the default through `effectiveFocusEndAlert` /
    /// `effectiveBreakEndAlert`, and restoring such a
    /// backup keeps the current choices instead of
    /// resetting them. Encoding always writes the
    /// effective values, so a new backup carries them.
    var focusEndAlert: PomodoroEndAlertSettings? = .default
    var breakEndAlert: PomodoroEndAlertSettings? = .default

    var effectiveFocusEndAlert: PomodoroEndAlertSettings {
        focusEndAlert ?? .default
    }

    var effectiveBreakEndAlert: PomodoroEndAlertSettings {
        breakEndAlert ?? .default
    }

    /// The announcement choice for a running phase: focus
    /// uses the focus-end choice, both breaks use the
    /// break-end choice.
    func endAlert(for phase: PomodoroPhase)
        -> PomodoroEndAlertSettings {
        phase == .focus
            ? effectiveFocusEndAlert : effectiveBreakEndAlert
    }
    /// Master switch for every Live Activity kind. When off, no
    /// Live Activity is shown and any showing are ended; the
    /// per-kind switches below keep their values and take effect
    /// again when this is turned back on.
    var allLiveActivitiesEnabled: Bool = true
    /// Show the running Pomodoro timer on the Lock Screen and
    /// Dynamic Island.
    var pomodoroLiveActivityEnabled: Bool = true
    /// Keep the Pomodoro Live Activity showing even
    /// while no session is running (idle), with a
    /// start button. Default off: it shows only
    /// during a session, as before.
    var pomodoroLiveActivityAlwaysShow: Bool = false
    /// Show each started site/task on the Lock Screen and Dynamic
    /// Island.
    var startedEntryLiveActivityEnabled: Bool = true
    /// Show all incomplete tasks on the Lock Screen.
    var remainingLiveActivityEnabled: Bool = true
    /// Keep the incomplete-task activity visible even when
    /// there is nothing to show in its list. This is the
    /// Dynamic Island / Live Activity visibility switch; what
    /// the list contains in near mode is the separate
    /// `remainingNearFallbackToFirst` below.
    var remainingLiveActivityKeepWhenZeroEnabled: Bool = false
    /// Legacy combined compact Dynamic Island choice, kept only
    /// so older settings/backups migrate to the split left/right
    /// choices below and older versions reading a newer backup
    /// get an approximate value. Kept in step by `normalized`.
    var remainingDynamicIslandDisplay: RemainingDynamicIslandDisplay =
        .nextTaskAndCount
    /// Left side of the compact Dynamic Island: any combination
    /// of アイコン / キャラクター / タスク名, all off for なし.
    var remainingDynamicIslandLeadingItems:
        RemainingDynamicIslandLeadingItems = .default
    var pomodoroDynamicIslandDisplay: PomodoroDynamicIslandDisplay =
        .characterAndTime
    var startedEntryDynamicIslandDisplay: StartedEntryDynamicIslandDisplay =
        .characterAndTime
    var dynamicIslandPriorityMode: DynamicIslandPriorityMode = .automatic
    /// Show task/site names in Live Activities. When off, the
    /// remaining-task rows read タスク1, タスク2, ... and a started
    /// entry reads タスク or サイト, while the buttons still work.
    var liveActivityShowsTaskNames: Bool = true
    /// Target tags for the remaining and started Live
    /// Activities, set separately in 共通. "すべて"
    /// (the default for each) is every tag shown in
    /// すべて, "なし" is tagless entries, anything
    /// else is that tag.
    var remainingLiveActivityTag: String = "すべて"
    var startedLiveActivityTag: String = "すべて"
    /// How many leading characters of a name the compact Dynamic
    /// Island shows before an ellipsis, set separately for the
    /// started-entry and remaining-task activities. The island
    /// width (and whether iOS hides the clock/battery) depends
    /// on the device, so this is adjustable per device.
    var startedEntryNameCharacterLimit: Int = 6
    var remainingNameCharacterLimit: Int = 6
    /// Remaining-task Live Activity selection (上から1件 / 直近).
    /// Defaults to near tasks only.
    var remainingTaskSelectionMode: RemainingTaskSelectionMode = .near
    /// Near range in minutes: a task whose start time or deadline
    /// is at or before now + this range counts as near (past times
    /// always count).
    var remainingNearMinutes: Int = 120
    var remainingNearPriority: RemainingNearPriority = .startTime
    /// In near mode with nothing near, show the top task anyway
    /// (「直近がないとき：上から1件を出す」). Defaults to
    /// showing no task in the list (「出さない」). This only
    /// decides the list contents, not whether the activity
    /// itself stays: that is
    /// `remainingLiveActivityKeepWhenZeroEnabled`.
    var remainingNearFallbackToFirst: Bool = false
    /// Count pattern for the compact Dynamic Island (なし /
    /// 2/3件 / 残2件 / 残2 / 2). Defaults to the near/total form.
    var remainingCountDisplay: RemainingCountDisplay = .nearAndTotal
    /// Shared count pattern for remaining and started entries.
    /// Only the pattern cases are stored here; each kind keeps
    /// its own right-side choice separately.
    var liveActivityCountDisplay: RemainingCountDisplay = .nearAndTotal
    /// Per-kind count patterns. Absent in settings/backups saved
    /// before the split, where both kinds inherit the shared
    /// `liveActivityCountDisplay` above.
    var remainingIslandCountDisplay: RemainingCountDisplay = .nearAndTotal
    var startedIslandCountDisplay: RemainingCountDisplay = .nearAndTotal
    /// Remaining-entry right side, split from the legacy combined
    /// `remainingCountDisplay` so the shared pattern survives
    /// choosing 時間 or なし.
    var remainingRightDisplay: LiveActivityRightDisplay = .count
    var remainingDisplayContent: LiveActivityDisplayContent =
        .remainingDefault
    /// Lock Screen remaining-task display: 1...5 rows and the
    /// text / button / character sizes. Defaults match the look
    /// before these settings existed.
    var remainingLockRowCount: Int = 3
    var remainingLockTextSize: RemainingLockTextSize = .standard
    var remainingLockButtonSize: RemainingLockButtonSize = .standard
    var remainingLockCharacterSize: RemainingLockCharacterSize = .standard
    /// Tomato (Pomodoro start) button on the remaining-task
    /// Lock Screen. Remaining only: the Pomodoro and
    /// started-entry activities and the Dynamic Island keep
    /// their own tomato display. Defaults on, matching the
    /// look before this setting existed; absent in older
    /// settings/backups, where it also reads as on.
    var remainingLockShowsTomatoButton: Bool = true
    /// Compact Dynamic Island color while a shown task is
    /// overdue. Defaults to a light red, softer than the bright
    /// red used before this setting existed.
    var remainingOverdueColor: RemainingOverdueColor = .lightRed
    /// Remaining-task widget rows show the start time. Off by
    /// default, matching the widget look before this setting.
    var remainingWidgetShowsTime: Bool = false
    /// Live Activity row buttons (expanded Dynamic Island +
    /// Lock Screen), judged like the widget's: pause opt-in,
    /// one extra slot. App settings, so reset/backup include
    /// them; not the widget long-press settings.
    var remainingLiveActivityShowsPause: Bool = false
    var remainingLiveActivityAdditionalAction:
        PhoneWidgetAdditionalAction = .none
    /// Fixed text on the compact Dynamic Island left side for
    /// remaining tasks. Defaults 未完.
    var remainingFixedText: String = "未完"
    /// Right-side fixed text for remaining tasks. Empty by
    /// default; empty shows nothing on the right.
    var remainingRightFixedText: String = ""
    /// 0件のとき Dynamic Island display. Defaults to following
    /// the normal settings above; absent in older
    /// settings/backups, where it also follows the normal
    /// settings. No conversion from existing settings.
    var remainingZeroDynamicIsland:
        RemainingZeroDynamicIslandSettings = .init()
    /// Started-entry counterparts of the remaining-task display
    /// settings above, so both kinds share one settings screen
    /// with separate values. Defaults reproduce the started-entry
    /// look from before the unification: character on the left,
    /// elapsed/estimate time on the right, no overdue color,
    /// standard Lock Screen sizes.
    var startedLeadingItems: RemainingDynamicIslandLeadingItems =
        [.character]
    var startedRightDisplay: LiveActivityRightDisplay = .time
    var startedOverdueColor: RemainingOverdueColor = .none
    var startedLockRowCount: Int = 3
    var startedLockTextSize: RemainingLockTextSize = .standard
    var startedLockButtonSize: RemainingLockButtonSize = .standard
    var startedLockCharacterSize: RemainingLockCharacterSize = .standard
    /// Started-entry widget rows show the start time.
    var startedWidgetShowsTime: Bool = false
    /// Started-entry counterparts of the Live Activity button
    /// settings above, with separate values.
    var startedLiveActivityShowsPause: Bool = false
    var startedLiveActivityAdditionalAction:
        PhoneWidgetAdditionalAction = .none
    /// Started-entry fixed text counterpart. Defaults 開始.
    var startedFixedText: String = "開始"
    /// Right-side fixed text for started entries. Empty by
    /// default; empty shows nothing on the right.
    var startedRightFixedText: String = ""
    var startedDisplayContent: LiveActivityDisplayContent =
        .startedDefault(lockRowCount: 3)
    /// Lock Screen Pomodoro character size, the same choices the
    /// started-entry and remaining-task activities use. Defaults
    /// to standard, the size shown before this setting existed;
    /// なし hides the character (and the tomato fallback).
    var pomodoroLockCharacterSize: RemainingLockCharacterSize = .standard
    /// Used only to reconcile the local and App Group copies when
    /// sharing becomes available again. Optional for older backups.
    var updatedAt: Date? = nil

    init(
        focusMinutes: Int = 25,
        breakMinutes: Int = 5,
        longBreakEvery: Int = 4,
        longBreakMinutes: Int = 15,
        presets: [PomodoroPreset]? = nil,
        selectedPresetID: UUID? = nil,
        autoStartBreakAfterFocus: Bool = false,
        autoStartFocusAfterBreak: Bool = false,
        ambientSound: PomodoroAmbientSound = .none,
        focusEndAlert: PomodoroEndAlertSettings? = .default,
        breakEndAlert: PomodoroEndAlertSettings? = .default,
        allLiveActivitiesEnabled: Bool = true,
        pomodoroLiveActivityEnabled: Bool = true,
        pomodoroLiveActivityAlwaysShow: Bool = false,
        startedEntryLiveActivityEnabled: Bool = true,
        remainingLiveActivityEnabled: Bool = true,
        remainingLiveActivityKeepWhenZeroEnabled: Bool = false,
        remainingDynamicIslandDisplay: RemainingDynamicIslandDisplay =
            .nextTaskAndCount,
        remainingDynamicIslandLeadingItems:
            RemainingDynamicIslandLeadingItems = .default,
        pomodoroDynamicIslandDisplay: PomodoroDynamicIslandDisplay =
            .characterAndTime,
        startedEntryDynamicIslandDisplay: StartedEntryDynamicIslandDisplay =
            .characterAndTime,
        dynamicIslandPriorityMode: DynamicIslandPriorityMode = .automatic,
        liveActivityShowsTaskNames: Bool = true,
        remainingLiveActivityTag: String = "すべて",
        startedLiveActivityTag: String = "すべて",
        startedEntryNameCharacterLimit: Int = 6,
        remainingNameCharacterLimit: Int = 6,
        remainingTaskSelectionMode: RemainingTaskSelectionMode = .near,
        remainingNearMinutes: Int = 120,
        remainingNearPriority: RemainingNearPriority = .startTime,
        remainingNearFallbackToFirst: Bool = false,
        remainingCountDisplay: RemainingCountDisplay = .nearAndTotal,
        liveActivityCountDisplay: RemainingCountDisplay = .nearAndTotal,
        remainingIslandCountDisplay: RemainingCountDisplay = .nearAndTotal,
        startedIslandCountDisplay: RemainingCountDisplay = .nearAndTotal,
        remainingRightDisplay: LiveActivityRightDisplay = .count,
        remainingDisplayContent: LiveActivityDisplayContent =
            .remainingDefault,
        remainingLockRowCount: Int = 3,
        remainingLockTextSize: RemainingLockTextSize = .standard,
        remainingLockButtonSize: RemainingLockButtonSize = .standard,
        remainingLockCharacterSize: RemainingLockCharacterSize = .standard,
        remainingLockShowsTomatoButton: Bool = true,
        remainingOverdueColor: RemainingOverdueColor = .lightRed,
        remainingWidgetShowsTime: Bool = false,
        remainingLiveActivityShowsPause: Bool = false,
        remainingLiveActivityAdditionalAction:
            PhoneWidgetAdditionalAction = .none,
        remainingFixedText: String = "未完",
        remainingRightFixedText: String = "",
        remainingZeroDynamicIsland:
            RemainingZeroDynamicIslandSettings = .init(),
        startedLeadingItems: RemainingDynamicIslandLeadingItems =
            [.character],
        startedRightDisplay: LiveActivityRightDisplay = .time,
        startedOverdueColor: RemainingOverdueColor = .none,
        startedLockRowCount: Int = 3,
        startedLockTextSize: RemainingLockTextSize = .standard,
        startedLockButtonSize: RemainingLockButtonSize = .standard,
        startedLockCharacterSize: RemainingLockCharacterSize = .standard,
        startedWidgetShowsTime: Bool = false,
        startedLiveActivityShowsPause: Bool = false,
        startedLiveActivityAdditionalAction:
            PhoneWidgetAdditionalAction = .none,
        startedFixedText: String = "開始",
        startedRightFixedText: String = "",
        startedDisplayContent: LiveActivityDisplayContent =
            .startedDefault(lockRowCount: 3),
        pomodoroLockCharacterSize: RemainingLockCharacterSize = .standard,
        updatedAt: Date? = nil
    ) {
        self.focusMinutes = focusMinutes
        self.breakMinutes = breakMinutes
        self.longBreakEvery = longBreakEvery
        self.longBreakMinutes = longBreakMinutes
        // No preset list passed: one preset from these values,
        // selected. An explicitly empty list stays empty.
        if let presets {
            self.presets = presets
            self.selectedPresetID = selectedPresetID
        } else {
            let preset = PomodoroSettings.initialPreset(
                focusMinutes: focusMinutes,
                breakMinutes: breakMinutes,
                longBreakEvery: longBreakEvery,
                longBreakMinutes: longBreakMinutes,
                autoStartBreakAfterFocus: autoStartBreakAfterFocus,
                autoStartFocusAfterBreak: autoStartFocusAfterBreak,
                ambientSound: ambientSound,
                focusEndAlert: focusEndAlert,
                breakEndAlert: breakEndAlert)
            self.presets = [preset]
            self.selectedPresetID = preset.id
        }
        self.autoStartBreakAfterFocus = autoStartBreakAfterFocus
        self.autoStartFocusAfterBreak = autoStartFocusAfterBreak
        self.ambientSound = ambientSound
        self.focusEndAlert = focusEndAlert
        self.breakEndAlert = breakEndAlert
        self.allLiveActivitiesEnabled = allLiveActivitiesEnabled
        self.pomodoroLiveActivityEnabled = pomodoroLiveActivityEnabled
        self.pomodoroLiveActivityAlwaysShow =
            pomodoroLiveActivityAlwaysShow
        self.startedEntryLiveActivityEnabled = startedEntryLiveActivityEnabled
        self.remainingLiveActivityEnabled = remainingLiveActivityEnabled
        self.remainingLiveActivityKeepWhenZeroEnabled =
            remainingLiveActivityKeepWhenZeroEnabled
        self.remainingDynamicIslandDisplay = remainingDynamicIslandDisplay
        self.remainingDynamicIslandLeadingItems =
            remainingDynamicIslandLeadingItems
        self.pomodoroDynamicIslandDisplay = pomodoroDynamicIslandDisplay
        self.startedEntryDynamicIslandDisplay =
            startedEntryDynamicIslandDisplay
        self.dynamicIslandPriorityMode = dynamicIslandPriorityMode
        self.liveActivityShowsTaskNames = liveActivityShowsTaskNames
        self.remainingLiveActivityTag =
            remainingLiveActivityTag
        self.startedLiveActivityTag = startedLiveActivityTag
        self.startedEntryNameCharacterLimit =
            startedEntryNameCharacterLimit
        self.remainingNameCharacterLimit =
            remainingNameCharacterLimit
        self.remainingTaskSelectionMode = remainingTaskSelectionMode
        self.remainingNearMinutes = remainingNearMinutes
        self.remainingNearPriority = remainingNearPriority
        self.remainingNearFallbackToFirst = remainingNearFallbackToFirst
        self.remainingCountDisplay = remainingCountDisplay
        self.liveActivityCountDisplay = liveActivityCountDisplay
        self.remainingIslandCountDisplay = remainingIslandCountDisplay
        self.startedIslandCountDisplay = startedIslandCountDisplay
        self.remainingRightDisplay = remainingRightDisplay
        self.remainingDisplayContent = remainingDisplayContent
        self.remainingLockRowCount = remainingLockRowCount
        self.remainingLockTextSize = remainingLockTextSize
        self.remainingLockButtonSize = remainingLockButtonSize
        self.remainingLockCharacterSize = remainingLockCharacterSize
        self.remainingLockShowsTomatoButton =
            remainingLockShowsTomatoButton
        self.remainingOverdueColor = remainingOverdueColor
        self.remainingWidgetShowsTime = remainingWidgetShowsTime
        self.remainingLiveActivityShowsPause =
            remainingLiveActivityShowsPause
        self.remainingLiveActivityAdditionalAction =
            remainingLiveActivityAdditionalAction
        self.remainingFixedText = remainingFixedText
        self.remainingRightFixedText = remainingRightFixedText
        self.remainingZeroDynamicIsland = remainingZeroDynamicIsland
        self.startedLeadingItems = startedLeadingItems
        self.startedRightDisplay = startedRightDisplay
        self.startedOverdueColor = startedOverdueColor
        self.startedLockRowCount = startedLockRowCount
        self.startedLockTextSize = startedLockTextSize
        self.startedLockButtonSize = startedLockButtonSize
        self.startedLockCharacterSize = startedLockCharacterSize
        self.startedWidgetShowsTime = startedWidgetShowsTime
        self.startedLiveActivityShowsPause =
            startedLiveActivityShowsPause
        self.startedLiveActivityAdditionalAction =
            startedLiveActivityAdditionalAction
        self.startedFixedText = startedFixedText
        self.startedRightFixedText = startedRightFixedText
        self.startedDisplayContent = startedDisplayContent
        self.pomodoroLockCharacterSize = pomodoroLockCharacterSize
        self.updatedAt = updatedAt
    }

    /// Initial values for a new install and a settings
    /// reset. The plain initializer above keeps the older
    /// Dynamic Island values (six characters, 2/3件): an
    /// existing install with nothing stored, and a settings
    /// or backup value saved before those fields existed,
    /// must keep reading as before. Only the Dynamic Island
    /// name length and count pattern differ, for the
    /// remaining, started-entry and zero-count displays
    /// alike; the zero display still follows the normal
    /// settings until it is customised.
    static var initial: PomodoroSettings {
        var settings = PomodoroSettings()
        settings.remainingNameCharacterLimit = 4
        settings.startedEntryNameCharacterLimit = 4
        settings.remainingIslandCountDisplay = .numberOnly
        settings.startedIslandCountDisplay = .numberOnly
        settings.remainingZeroDynamicIsland.nameCharacterLimit = 4
        settings.remainingZeroDynamicIsland.countDisplay =
            .numberOnly
        return settings
    }

    private enum CodingKeys: String, CodingKey {
        case focusMinutes
        case breakMinutes
        case longBreakEvery
        case longBreakMinutes
        case presets
        case selectedPresetID
        case autoStartBreakAfterFocus
        case autoStartFocusAfterBreak
        case ambientSound
        case focusEndAlert
        case breakEndAlert
        case allLiveActivitiesEnabled
        case pomodoroLiveActivityEnabled
        case pomodoroLiveActivityAlwaysShow
        case startedEntryLiveActivityEnabled
        /// Legacy combined Pomodoro + started-entry switch. Decoded
        /// for settings/backups saved before the switches were split,
        /// and still written so an older version reading a newer
        /// backup keeps an approximate value instead of defaulting on.
        case liveActivityEnabled
        case remainingLiveActivityEnabled
        case remainingLiveActivityKeepWhenZeroEnabled
        case remainingDynamicIslandDisplay
        /// Short-lived single-choice left side, decoded for
        /// migration and still written as an approximation.
        case remainingDynamicIslandLeadingDisplay
        case remainingDynamicIslandLeadingItems
        case pomodoroDynamicIslandDisplay
        case startedEntryDynamicIslandDisplay
        case dynamicIslandPriorityMode
        case liveActivityShowsTaskNames
        case remainingLiveActivityTag
        case startedLiveActivityTag
        case startedEntryNameCharacterLimit
        case remainingNameCharacterLimit
        case remainingTaskSelectionMode
        case remainingNearMinutes
        case remainingNearPriority
        case remainingNearFallbackToFirst
        case remainingCountDisplay
        case liveActivityCountDisplay
        case remainingIslandCountDisplay
        case startedIslandCountDisplay
        case remainingRightDisplay
        case remainingDisplayContent
        case remainingLockRowCount
        case remainingLockTextSize
        case remainingLockButtonSize
        case remainingLockCharacterSize
        case remainingLockShowsTomatoButton
        case remainingOverdueColor
        case remainingWidgetShowsTime
        case remainingLiveActivityShowsPause
        case remainingLiveActivityAdditionalAction
        case remainingFixedText
        case remainingRightFixedText
        case remainingZeroDynamicIsland
        case startedLeadingItems
        case startedRightDisplay
        case startedOverdueColor
        case startedLockRowCount
        case startedLockTextSize
        case startedLockButtonSize
        case startedLockCharacterSize
        case startedWidgetShowsTime
        case startedLiveActivityShowsPause
        case startedLiveActivityAdditionalAction
        case startedFixedText
        case startedRightFixedText
        case startedDisplayContent
        case pomodoroLockCharacterSize
        case updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        focusMinutes = try container.decodeIfPresent(Int.self, forKey: .focusMinutes) ?? 25
        breakMinutes = try container.decodeIfPresent(Int.self, forKey: .breakMinutes) ?? 5
        longBreakEvery = try container.decodeIfPresent(Int.self, forKey: .longBreakEvery) ?? 4
        longBreakMinutes = try container.decodeIfPresent(Int.self, forKey: .longBreakMinutes) ?? 15
        // Presets. Absent in settings/backups saved before
        // presets existed: the current combination becomes the
        // first preset, selected (the approved conversion). A
        // present-but-empty list stays empty.
        let hadPresets = container.contains(.presets)
        if hadPresets {
            presets = ((try? container.decodeIfPresent(
                [PomodoroPreset].self, forKey: .presets)) ?? nil) ?? []
            selectedPresetID = try container.decodeIfPresent(
                UUID.self, forKey: .selectedPresetID)
        } else {
            let preset = PomodoroSettings.initialPreset(
                focusMinutes: focusMinutes,
                breakMinutes: breakMinutes,
                longBreakEvery: longBreakEvery,
                longBreakMinutes: longBreakMinutes)
            presets = [preset]
            selectedPresetID = preset.id
        }
        // Absent in older settings/backups: both auto-starts
        // off, no ambient sound, as before.
        autoStartBreakAfterFocus = try container.decodeIfPresent(
            Bool.self, forKey: .autoStartBreakAfterFocus) ?? false
        autoStartFocusAfterBreak = try container.decodeIfPresent(
            Bool.self, forKey: .autoStartFocusAfterBreak) ?? false
        ambientSound = try container.decodeIfPresent(
            String.self, forKey: .ambientSound)
            .flatMap(PomodoroAmbientSound.init(rawValue:)) ?? .none
        // Absent in older settings/backups: nil, which
        // reads as the default (normal notification,
        // standard sound) and lets a restore keep the
        // current choices. Never converted to the alarm
        // mode on its own.
        focusEndAlert = try container.decodeIfPresent(
            PomodoroEndAlertSettings.self, forKey: .focusEndAlert)
        breakEndAlert = try container.decodeIfPresent(
            PomodoroEndAlertSettings.self, forKey: .breakEndAlert)
        if !hadPresets, presets.count == 1 {
            // The first preset made above is the current
            // combination, auto-start and ambient included.
            presets[0].autoStartBreakAfterFocus =
                autoStartBreakAfterFocus
            presets[0].autoStartFocusAfterBreak =
                autoStartFocusAfterBreak
            presets[0].ambientSound = ambientSound
            presets[0].focusEndAlert = focusEndAlert
            presets[0].breakEndAlert = breakEndAlert
        }
        // Settings and backups saved before Live Activities existed
        // have no value here; the feature defaults to on. The legacy
        // combined switch controlled both Pomodoro and started
        // entries, so both inherit it when their own key is absent.
        let legacyLiveActivityEnabled = try container.decodeIfPresent(
            Bool.self, forKey: .liveActivityEnabled
        ) ?? true
        // Absent in settings/backups saved before the master
        // switch existed: all kinds follow their own switches.
        allLiveActivitiesEnabled = try container.decodeIfPresent(
            Bool.self, forKey: .allLiveActivitiesEnabled
        ) ?? true
        pomodoroLiveActivityEnabled = try container.decodeIfPresent(
            Bool.self, forKey: .pomodoroLiveActivityEnabled
        ) ?? legacyLiveActivityEnabled
        // Absent in older settings/backups: session only.
        pomodoroLiveActivityAlwaysShow =
            try container.decodeIfPresent(
                Bool.self,
                forKey: .pomodoroLiveActivityAlwaysShow
            ) ?? false
        startedEntryLiveActivityEnabled = try container.decodeIfPresent(
            Bool.self, forKey: .startedEntryLiveActivityEnabled
        ) ?? legacyLiveActivityEnabled
        remainingLiveActivityEnabled = try container.decodeIfPresent(
            Bool.self, forKey: .remainingLiveActivityEnabled
        ) ?? true
        // Absent in older settings/backups: do not keep it at zero.
        remainingLiveActivityKeepWhenZeroEnabled =
            try container.decodeIfPresent(
                Bool.self,
                forKey: .remainingLiveActivityKeepWhenZeroEnabled
            ) ?? false
        // Absent in older settings/backups, and decoded through the
        // raw string so an unknown future value falls back to the
        // default instead of failing the whole settings decode.
        let legacyRemainingDisplay = try container.decodeIfPresent(
            String.self, forKey: .remainingDynamicIslandDisplay
        ).flatMap(RemainingDynamicIslandDisplay.init(rawValue:))
        remainingDynamicIslandDisplay = legacyRemainingDisplay
            ?? .nextTaskAndCount
        // Split left/right choices. The left side is a set of
        // on/off items; settings/backups saved with the
        // short-lived single choice map to that one item, and
        // older ones carrying only the combined choice map as
        // アイコン＋タスク名 / なし / キャラクター / アイコン.
        let decodedLeadingItems = try container.decodeIfPresent(
            [String].self, forKey: .remainingDynamicIslandLeadingItems
        ).map(RemainingDynamicIslandLeadingItems.init(rawNames:))
        let decodedLeadingSingleChoice = try container.decodeIfPresent(
            String.self, forKey: .remainingDynamicIslandLeadingDisplay
        )
        if let decodedLeadingItems {
            remainingDynamicIslandLeadingItems = decodedLeadingItems
        } else if let decodedLeadingSingleChoice,
                  ["name", "character", "icon", "none"]
                    .contains(decodedLeadingSingleChoice) {
            remainingDynamicIslandLeadingItems =
                RemainingDynamicIslandLeadingItems(
                    singleChoiceRawValue: decodedLeadingSingleChoice)
        } else if let legacyRemainingDisplay {
            remainingDynamicIslandLeadingItems =
                RemainingDynamicIslandLeadingItems(
                    legacy: legacyRemainingDisplay)
        } else {
            remainingDynamicIslandLeadingItems = .default
        }
        pomodoroDynamicIslandDisplay = try container.decodeIfPresent(
            String.self, forKey: .pomodoroDynamicIslandDisplay
        ).flatMap(PomodoroDynamicIslandDisplay.init(rawValue:))
            ?? .characterAndTime
        startedEntryDynamicIslandDisplay = try container.decodeIfPresent(
            String.self, forKey: .startedEntryDynamicIslandDisplay
        ).flatMap(StartedEntryDynamicIslandDisplay.init(rawValue:))
            ?? .characterAndTime
        dynamicIslandPriorityMode = try container.decodeIfPresent(
            String.self, forKey: .dynamicIslandPriorityMode
        ).flatMap(DynamicIslandPriorityMode.init(rawValue:))
            ?? .automatic
        liveActivityShowsTaskNames = try container.decodeIfPresent(
            Bool.self, forKey: .liveActivityShowsTaskNames
        ) ?? true
        // Absent in older settings/backups: every tag.
        remainingLiveActivityTag =
            try container.decodeIfPresent(
                String.self,
                forKey: .remainingLiveActivityTag
            ) ?? "すべて"
        startedLiveActivityTag =
            try container.decodeIfPresent(
                String.self,
                forKey: .startedLiveActivityTag
            ) ?? "すべて"
        // Absent in older settings/backups: six characters each.
        startedEntryNameCharacterLimit = try container.decodeIfPresent(
            Int.self, forKey: .startedEntryNameCharacterLimit
        ) ?? 6
        remainingNameCharacterLimit = try container.decodeIfPresent(
            Int.self, forKey: .remainingNameCharacterLimit
        ) ?? 6
        // Absent in older settings/backups: near selection,
        // 120-minute near range, start-time priority, no fallback.
        remainingTaskSelectionMode = try container.decodeIfPresent(
            String.self, forKey: .remainingTaskSelectionMode
        ).flatMap(RemainingTaskSelectionMode.init(rawValue:)) ?? .near
        remainingNearMinutes = try container.decodeIfPresent(
            Int.self, forKey: .remainingNearMinutes
        ) ?? 120
        remainingNearPriority = try container.decodeIfPresent(
            String.self, forKey: .remainingNearPriority
        ).flatMap(RemainingNearPriority.init(rawValue:)) ?? .startTime
        remainingNearFallbackToFirst = try container.decodeIfPresent(
            Bool.self, forKey: .remainingNearFallbackToFirst
        ) ?? false
        // Absent in older settings/backups: near/total count,
        // except a migrated アイコンだけ, which showed no count.
        remainingCountDisplay = try container.decodeIfPresent(
            String.self, forKey: .remainingCountDisplay
        ).flatMap(RemainingCountDisplay.init(rawValue:))
            ?? (decodedLeadingItems == nil
                && decodedLeadingSingleChoice == nil
                && legacyRemainingDisplay == .iconOnly
                ? .none : .nearAndTotal)
        // Shared pattern / remaining right side. Absent in older
        // settings/backups: derive both from the legacy combined
        // remaining count value, preserving the previous look.
        liveActivityCountDisplay = try container.decodeIfPresent(
            String.self, forKey: .liveActivityCountDisplay
        ).flatMap(RemainingCountDisplay.init(rawValue:))
            .flatMap { pattern in
                pattern == .none || pattern == .time ? nil : pattern
            }
            ?? (remainingCountDisplay == .none
                || remainingCountDisplay == .time
                ? .nearAndTotal : remainingCountDisplay)
        // Per-kind patterns. Absent in settings/backups saved
        // before the split: both kinds inherit the shared value.
        remainingIslandCountDisplay = try container.decodeIfPresent(
            String.self, forKey: .remainingIslandCountDisplay
        ).flatMap(RemainingCountDisplay.init(rawValue:))
            .flatMap { pattern in
                pattern == .none || pattern == .time ? nil : pattern
            } ?? liveActivityCountDisplay
        startedIslandCountDisplay = try container.decodeIfPresent(
            String.self, forKey: .startedIslandCountDisplay
        ).flatMap(RemainingCountDisplay.init(rawValue:))
            .flatMap { pattern in
                pattern == .none || pattern == .time ? nil : pattern
            } ?? liveActivityCountDisplay
        remainingRightDisplay = try container.decodeIfPresent(
            String.self, forKey: .remainingRightDisplay
        ).flatMap(LiveActivityRightDisplay.init(rawValue:))
            ?? (remainingCountDisplay == .none
                ? .none
                : (remainingCountDisplay == .time ? .time : .count))
        remainingDisplayContent = try container.decodeIfPresent(
            [String].self, forKey: .remainingDisplayContent
        ).map(LiveActivityDisplayContent.init(rawNames:))
            ?? .remainingDefault
        // Both sides empty is allowed (Lock Screen only).
        // Absent in older settings/backups: 3 rows, standard sizes.
        remainingLockRowCount = try container.decodeIfPresent(
            Int.self, forKey: .remainingLockRowCount
        ) ?? 3
        remainingLockTextSize = try container.decodeIfPresent(
            String.self, forKey: .remainingLockTextSize
        ).flatMap(RemainingLockTextSize.init(rawValue:)) ?? .standard
        remainingLockButtonSize = try container.decodeIfPresent(
            String.self, forKey: .remainingLockButtonSize
        ).flatMap(RemainingLockButtonSize.init(rawValue:)) ?? .standard
        remainingLockCharacterSize = try container.decodeIfPresent(
            String.self, forKey: .remainingLockCharacterSize
        ).flatMap(RemainingLockCharacterSize.init(rawValue:)) ?? .standard
        // Absent in older settings/backups: show the tomato
        // button, as before this setting existed.
        remainingLockShowsTomatoButton =
            try container.decodeIfPresent(
                Bool.self,
                forKey: .remainingLockShowsTomatoButton) ?? true
        // Absent in older settings/backups: light red.
        remainingOverdueColor = try container.decodeIfPresent(
            String.self, forKey: .remainingOverdueColor
        ).flatMap(RemainingOverdueColor.init(rawValue:)) ?? .lightRed
        // Absent in older settings/backups: no time in the widget.
        remainingWidgetShowsTime = try container.decodeIfPresent(
            Bool.self, forKey: .remainingWidgetShowsTime
        ) ?? false
        // Absent in older settings/backups: pause hidden, no
        // extra action. No conversion of existing data.
        remainingLiveActivityShowsPause =
            try container.decodeIfPresent(
                Bool.self,
                forKey: .remainingLiveActivityShowsPause) ?? false
        remainingLiveActivityAdditionalAction =
            try container.decodeIfPresent(
                PhoneWidgetAdditionalAction.self,
                forKey: .remainingLiveActivityAdditionalAction)
            ?? .none
        // Absent in older settings/backups, and empty input
        // returns to the default: 未完.
        let decodedRemainingFixedText = try container.decodeIfPresent(
            String.self, forKey: .remainingFixedText
        ) ?? ""
        remainingFixedText = decodedRemainingFixedText
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "未完" : decodedRemainingFixedText
        // Absent in older settings/backups: empty, and empty
        // stays empty (nothing on the right).
        remainingRightFixedText = try container.decodeIfPresent(
            String.self, forKey: .remainingRightFixedText
        ) ?? ""
        // Absent in older settings/backups: follow the normal
        // Dynamic Island settings at zero. Decoded tolerantly
        // so an unknown future mode falls back to following
        // the normal settings instead of failing the decode.
        remainingZeroDynamicIsland =
            ((try? container.decodeIfPresent(
                RemainingZeroDynamicIslandSettings.self,
                forKey: .remainingZeroDynamicIsland
            )) ?? nil) ?? .init()
        // Started-entry display settings. Absent in older
        // settings/backups: derive the left/right sides from the
        // old combined choice so the look does not change, and
        // default the rest (no overdue color, standard sizes).
        if let decodedStartedLeading = try container.decodeIfPresent(
            [String].self, forKey: .startedLeadingItems
        ) {
            startedLeadingItems = RemainingDynamicIslandLeadingItems(
                rawNames: decodedStartedLeading)
        } else {
            switch startedEntryDynamicIslandDisplay {
            case .titleAndTime: startedLeadingItems = [.name]
            case .timeOnly: startedLeadingItems = []
            case .characterAndTime: startedLeadingItems = [.character]
            case .iconOnly: startedLeadingItems = [.icon]
            }
        }
        startedRightDisplay = try container.decodeIfPresent(
            String.self, forKey: .startedRightDisplay
        ).flatMap(LiveActivityRightDisplay.init(rawValue:))
            ?? (startedEntryDynamicIslandDisplay == .iconOnly
                ? .none : .time)
        startedOverdueColor = try container.decodeIfPresent(
            String.self, forKey: .startedOverdueColor
        ).flatMap(RemainingOverdueColor.init(rawValue:)) ?? .none
        startedLockRowCount = try container.decodeIfPresent(
            Int.self, forKey: .startedLockRowCount
        ) ?? 3
        startedLockTextSize = try container.decodeIfPresent(
            String.self, forKey: .startedLockTextSize
        ).flatMap(RemainingLockTextSize.init(rawValue:)) ?? .standard
        startedLockButtonSize = try container.decodeIfPresent(
            String.self, forKey: .startedLockButtonSize
        ).flatMap(RemainingLockButtonSize.init(rawValue:)) ?? .standard
        startedLockCharacterSize = try container.decodeIfPresent(
            String.self, forKey: .startedLockCharacterSize
        ).flatMap(RemainingLockCharacterSize.init(rawValue:)) ?? .standard
        startedWidgetShowsTime = try container.decodeIfPresent(
            Bool.self, forKey: .startedWidgetShowsTime
        ) ?? false
        startedLiveActivityShowsPause =
            try container.decodeIfPresent(
                Bool.self,
                forKey: .startedLiveActivityShowsPause) ?? false
        startedLiveActivityAdditionalAction =
            try container.decodeIfPresent(
                PhoneWidgetAdditionalAction.self,
                forKey: .startedLiveActivityAdditionalAction)
            ?? .none
        let decodedStartedFixedText = try container.decodeIfPresent(
            String.self, forKey: .startedFixedText
        ) ?? ""
        startedFixedText = decodedStartedFixedText
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "開始" : decodedStartedFixedText
        startedRightFixedText = try container.decodeIfPresent(
            String.self, forKey: .startedRightFixedText
        ) ?? ""
        // Absent in older settings/backups: keep the look the
        // former started row count produced.
        startedDisplayContent = try container.decodeIfPresent(
            [String].self, forKey: .startedDisplayContent
        ).map(LiveActivityDisplayContent.init(rawNames:))
            ?? .startedDefault(lockRowCount: startedLockRowCount)
        // Absent in older settings/backups: standard, the size
        // shown before this setting existed.
        pomodoroLockCharacterSize = try container.decodeIfPresent(
            String.self, forKey: .pomodoroLockCharacterSize
        ).flatMap(RemainingLockCharacterSize.init(rawValue:)) ?? .standard
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(focusMinutes, forKey: .focusMinutes)
        try container.encode(breakMinutes, forKey: .breakMinutes)
        try container.encode(longBreakEvery, forKey: .longBreakEvery)
        try container.encode(longBreakMinutes, forKey: .longBreakMinutes)
        try container.encode(presets, forKey: .presets)
        try container.encodeIfPresent(
            selectedPresetID, forKey: .selectedPresetID)
        try container.encode(
            autoStartBreakAfterFocus,
            forKey: .autoStartBreakAfterFocus)
        try container.encode(
            autoStartFocusAfterBreak,
            forKey: .autoStartFocusAfterBreak)
        try container.encode(ambientSound, forKey: .ambientSound)
        // Always the effective values: a backup made now
        // carries the choices even if they were never
        // changed from the default.
        try container.encode(
            effectiveFocusEndAlert, forKey: .focusEndAlert)
        try container.encode(
            effectiveBreakEndAlert, forKey: .breakEndAlert)
        try container.encode(
            allLiveActivitiesEnabled,
            forKey: .allLiveActivitiesEnabled
        )
        try container.encode(
            pomodoroLiveActivityEnabled,
            forKey: .pomodoroLiveActivityEnabled
        )
        try container.encode(
            pomodoroLiveActivityAlwaysShow,
            forKey: .pomodoroLiveActivityAlwaysShow
        )
        try container.encode(
            startedEntryLiveActivityEnabled,
            forKey: .startedEntryLiveActivityEnabled
        )
        // Approximate legacy value for older versions: the combined
        // switch is on only when the master switch and both kinds
        // it controlled are on.
        try container.encode(
            allLiveActivitiesEnabled
                && pomodoroLiveActivityEnabled
                && startedEntryLiveActivityEnabled,
            forKey: .liveActivityEnabled
        )
        try container.encode(
            remainingLiveActivityEnabled,
            forKey: .remainingLiveActivityEnabled
        )
        try container.encode(
            remainingLiveActivityKeepWhenZeroEnabled,
            forKey: .remainingLiveActivityKeepWhenZeroEnabled
        )
        try container.encode(
            legacyRemainingDynamicIslandDisplay,
            forKey: .remainingDynamicIslandDisplay
        )
        try container.encode(
            remainingDynamicIslandLeadingItems
                .approximateSingleChoiceRawValue,
            forKey: .remainingDynamicIslandLeadingDisplay
        )
        try container.encode(
            remainingDynamicIslandLeadingItems.rawNames,
            forKey: .remainingDynamicIslandLeadingItems
        )
        try container.encode(
            pomodoroDynamicIslandDisplay,
            forKey: .pomodoroDynamicIslandDisplay
        )
        try container.encode(
            startedEntryDynamicIslandDisplay,
            forKey: .startedEntryDynamicIslandDisplay
        )
        try container.encode(
            dynamicIslandPriorityMode,
            forKey: .dynamicIslandPriorityMode
        )
        try container.encode(
            liveActivityShowsTaskNames,
            forKey: .liveActivityShowsTaskNames
        )
        try container.encode(
            remainingLiveActivityTag,
            forKey: .remainingLiveActivityTag
        )
        try container.encode(
            startedLiveActivityTag,
            forKey: .startedLiveActivityTag
        )
        try container.encode(
            startedEntryNameCharacterLimit,
            forKey: .startedEntryNameCharacterLimit
        )
        try container.encode(
            remainingNameCharacterLimit,
            forKey: .remainingNameCharacterLimit
        )
        try container.encode(
            remainingTaskSelectionMode,
            forKey: .remainingTaskSelectionMode
        )
        try container.encode(
            remainingNearMinutes,
            forKey: .remainingNearMinutes
        )
        try container.encode(
            remainingNearPriority,
            forKey: .remainingNearPriority
        )
        try container.encode(
            remainingNearFallbackToFirst,
            forKey: .remainingNearFallbackToFirst
        )
        try container.encode(
            remainingCountDisplay,
            forKey: .remainingCountDisplay
        )
        try container.encode(
            liveActivityCountDisplay,
            forKey: .liveActivityCountDisplay
        )
        try container.encode(
            remainingIslandCountDisplay,
            forKey: .remainingIslandCountDisplay
        )
        try container.encode(
            startedIslandCountDisplay,
            forKey: .startedIslandCountDisplay
        )
        try container.encode(
            remainingRightDisplay,
            forKey: .remainingRightDisplay
        )
        try container.encode(
            remainingDisplayContent.rawNames,
            forKey: .remainingDisplayContent
        )
        try container.encode(
            remainingLockRowCount,
            forKey: .remainingLockRowCount
        )
        try container.encode(
            remainingLockTextSize,
            forKey: .remainingLockTextSize
        )
        try container.encode(
            remainingLockButtonSize,
            forKey: .remainingLockButtonSize
        )
        try container.encode(
            remainingLockCharacterSize,
            forKey: .remainingLockCharacterSize
        )
        try container.encode(
            remainingLockShowsTomatoButton,
            forKey: .remainingLockShowsTomatoButton
        )
        try container.encode(
            remainingOverdueColor,
            forKey: .remainingOverdueColor
        )
        try container.encode(
            remainingWidgetShowsTime,
            forKey: .remainingWidgetShowsTime
        )
        try container.encode(
            remainingLiveActivityShowsPause,
            forKey: .remainingLiveActivityShowsPause
        )
        try container.encode(
            remainingLiveActivityAdditionalAction,
            forKey: .remainingLiveActivityAdditionalAction
        )
        try container.encode(
            remainingFixedText, forKey: .remainingFixedText
        )
        try container.encode(
            remainingRightFixedText,
            forKey: .remainingRightFixedText
        )
        try container.encode(
            remainingZeroDynamicIsland,
            forKey: .remainingZeroDynamicIsland
        )
        try container.encode(
            startedLeadingItems.rawNames,
            forKey: .startedLeadingItems
        )
        try container.encode(
            startedRightDisplay,
            forKey: .startedRightDisplay
        )
        try container.encode(
            startedOverdueColor,
            forKey: .startedOverdueColor
        )
        try container.encode(
            startedLockRowCount,
            forKey: .startedLockRowCount
        )
        try container.encode(
            startedLockTextSize,
            forKey: .startedLockTextSize
        )
        try container.encode(
            startedLockButtonSize,
            forKey: .startedLockButtonSize
        )
        try container.encode(
            startedLockCharacterSize,
            forKey: .startedLockCharacterSize
        )
        try container.encode(
            startedWidgetShowsTime,
            forKey: .startedWidgetShowsTime
        )
        try container.encode(
            startedLiveActivityShowsPause,
            forKey: .startedLiveActivityShowsPause
        )
        try container.encode(
            startedLiveActivityAdditionalAction,
            forKey: .startedLiveActivityAdditionalAction
        )
        try container.encode(
            startedFixedText, forKey: .startedFixedText
        )
        try container.encode(
            startedRightFixedText,
            forKey: .startedRightFixedText
        )
        try container.encode(
            startedDisplayContent.rawNames,
            forKey: .startedDisplayContent
        )
        try container.encode(
            pomodoroLockCharacterSize,
            forKey: .pomodoroLockCharacterSize
        )
        try container.encodeIfPresent(updatedAt, forKey: .updatedAt)
    }

    /// Per-kind switches combined with the master switch. Every
    /// place that starts, updates or ends a Live Activity uses
    /// these, so turning the master switch off ends all kinds.
    var effectivePomodoroLiveActivityEnabled: Bool {
        allLiveActivitiesEnabled && pomodoroLiveActivityEnabled
    }

    var effectiveStartedEntryLiveActivityEnabled: Bool {
        allLiveActivitiesEnabled && startedEntryLiveActivityEnabled
    }

    var effectiveRemainingLiveActivityEnabled: Bool {
        allLiveActivitiesEnabled && remainingLiveActivityEnabled
    }

    // Whether the incomplete-task activity shows is decided in
    // one place: `RemainingLiveActivitySelection.showsLiveActivity`,
    // which combines the master/per-kind switches above with
    // whether the list has anything to show and
    // `remainingLiveActivityKeepWhenZeroEnabled`. Callers must
    // not re-derive it from the pool count: in near mode with
    // nothing near and 「出さない」, the pool can be non-empty
    // while the list is empty.

    /// Approximate legacy combined choice for older versions
    /// reading a newer backup.
    var legacyRemainingDynamicIslandDisplay:
        RemainingDynamicIslandDisplay {
        if remainingDynamicIslandLeadingItems.contains(.name) {
            return .nextTaskAndCount
        }
        if remainingDynamicIslandLeadingItems.contains(.character) {
            return .characterAndCount
        }
        if remainingDynamicIslandLeadingItems.contains(.icon) {
            return remainingCountDisplay == .none
                ? .iconOnly : .characterAndCount
        }
        return .countOnly
    }

    /// Approximate legacy combined started-entry choice for older
    /// versions reading a newer backup.
    var legacyStartedEntryDynamicIslandDisplay:
        StartedEntryDynamicIslandDisplay {
        if startedLeadingItems.contains(.name) { return .titleAndTime }
        if startedLeadingItems.contains(.character) {
            return .characterAndTime
        }
        if startedLeadingItems.contains(.icon) { return .iconOnly }
        return .timeOnly
    }

    /// Started-entry display settings as the common value the
    /// shared settings screen edits.
    var startedDisplaySettings: LiveActivityKindDisplaySettings {
        get {
            LiveActivityKindDisplaySettings(
                leadingItems: startedLeadingItems,
                rightDisplay: startedRightDisplay,
                countDisplay: startedIslandCountDisplay,
                nameCharacterLimit: startedEntryNameCharacterLimit,
                overdueColor: startedOverdueColor,
                lockRowCount: startedLockRowCount,
                lockTextSize: startedLockTextSize,
                lockButtonSize: startedLockButtonSize,
                lockCharacterSize: startedLockCharacterSize,
                widgetShowsTime: startedWidgetShowsTime,
                liveActivityShowsPause:
                    startedLiveActivityShowsPause,
                liveActivityAdditionalAction:
                    startedLiveActivityAdditionalAction,
                displayContent: startedDisplayContent,
                fixedText: startedFixedText,
                rightFixedText: startedRightFixedText)
        }
        set {
            startedLeadingItems = newValue.leadingItems
            startedRightDisplay = newValue.rightDisplay
            if newValue.countDisplay != .none
                && newValue.countDisplay != .time {
                startedIslandCountDisplay = newValue.countDisplay
            }
            startedEntryNameCharacterLimit =
                newValue.nameCharacterLimit
            startedOverdueColor = newValue.overdueColor
            startedLockRowCount = newValue.lockRowCount
            startedLockTextSize = newValue.lockTextSize
            startedLockButtonSize = newValue.lockButtonSize
            startedLockCharacterSize = newValue.lockCharacterSize
            startedWidgetShowsTime = newValue.widgetShowsTime
            startedLiveActivityShowsPause =
                newValue.liveActivityShowsPause
            startedLiveActivityAdditionalAction =
                newValue.liveActivityAdditionalAction
            startedDisplayContent = newValue.displayContent
            startedFixedText = newValue.fixedText
            startedRightFixedText = newValue.rightFixedText
        }
    }

    /// Remaining-task display settings as the same common value.
    /// The right side maps onto the count pattern: 件数 keeps the
    /// chosen pattern, 時間 and なし are their own patterns.
    var remainingDisplaySettings: LiveActivityKindDisplaySettings {
        get {
            LiveActivityKindDisplaySettings(
                leadingItems: remainingDynamicIslandLeadingItems,
                rightDisplay: remainingRightDisplay,
                countDisplay: remainingIslandCountDisplay,
                nameCharacterLimit: remainingNameCharacterLimit,
                overdueColor: remainingOverdueColor,
                lockRowCount: remainingLockRowCount,
                lockTextSize: remainingLockTextSize,
                lockButtonSize: remainingLockButtonSize,
                lockCharacterSize: remainingLockCharacterSize,
                widgetShowsTime: remainingWidgetShowsTime,
                liveActivityShowsPause:
                    remainingLiveActivityShowsPause,
                liveActivityAdditionalAction:
                    remainingLiveActivityAdditionalAction,
                displayContent: remainingDisplayContent,
                fixedText: remainingFixedText,
                rightFixedText: remainingRightFixedText)
        }
        set {
            remainingDynamicIslandLeadingItems = newValue.leadingItems
            remainingRightDisplay = newValue.rightDisplay
            if newValue.countDisplay != .none
                && newValue.countDisplay != .time {
                remainingIslandCountDisplay = newValue.countDisplay
            }
            // Legacy combined value for older versions. The
            // right-side fixed text has no older equivalent, so
            // it approximates to showing nothing.
            switch newValue.rightDisplay {
            case .count:
                remainingCountDisplay = remainingIslandCountDisplay
            case .time: remainingCountDisplay = .time
            case .fixedText, .none: remainingCountDisplay = .none
            }
            remainingNameCharacterLimit = newValue.nameCharacterLimit
            remainingOverdueColor = newValue.overdueColor
            remainingLockRowCount = newValue.lockRowCount
            remainingLockTextSize = newValue.lockTextSize
            remainingLockButtonSize = newValue.lockButtonSize
            remainingLockCharacterSize = newValue.lockCharacterSize
            remainingWidgetShowsTime = newValue.widgetShowsTime
            remainingLiveActivityShowsPause =
                newValue.liveActivityShowsPause
            remainingLiveActivityAdditionalAction =
                newValue.liveActivityAdditionalAction
            remainingDisplayContent = newValue.displayContent
            remainingFixedText = newValue.fixedText
            remainingRightFixedText = newValue.rightFixedText
        }
    }

    /// The 0件のとき Dynamic Island items as the same common
    /// value the shared settings rows edit, so the normal and
    /// zero rows are one component with separate values. Only
    /// the Dynamic Island items are read/written; the Lock
    /// Screen and widget items ride along from the normal
    /// remaining settings and are ignored on write.
    var remainingZeroDisplaySettings: LiveActivityKindDisplaySettings {
        get {
            var value = remainingDisplaySettings
            value.leadingItems = remainingZeroDynamicIsland.leadingItems
            value.rightDisplay = remainingZeroDynamicIsland.rightDisplay
            value.countDisplay = remainingZeroDynamicIsland.countDisplay
            value.nameCharacterLimit =
                remainingZeroDynamicIsland.nameCharacterLimit
            value.fixedText = remainingZeroDynamicIsland.fixedText
            value.rightFixedText =
                remainingZeroDynamicIsland.rightFixedText
            return value
        }
        set {
            remainingZeroDynamicIsland.leadingItems = newValue.leadingItems
            remainingZeroDynamicIsland.rightDisplay = newValue.rightDisplay
            if newValue.countDisplay != .none
                && newValue.countDisplay != .time {
                remainingZeroDynamicIsland.countDisplay =
                    newValue.countDisplay
            }
            remainingZeroDynamicIsland.nameCharacterLimit =
                newValue.nameCharacterLimit
            remainingZeroDynamicIsland.fixedText = newValue.fixedText
            remainingZeroDynamicIsland.rightFixedText =
                newValue.rightFixedText
            remainingZeroDynamicIsland.hasBeenCustomized = true
        }
    }

    var selectedPreset: PomodoroPreset? {
        presets.first { $0.id == selectedPresetID }
    }

    /// Applies a preset's combination as the active values.
    /// Fields an older preset does not specify (nil) leave
    /// the current auto-start switches and ambient sound
    /// unchanged.
    mutating func selectPreset(_ preset: PomodoroPreset) {
        focusMinutes = preset.focusMinutes
        breakMinutes = preset.breakMinutes
        longBreakEvery = preset.longBreakEvery
        longBreakMinutes = preset.longBreakMinutes
        if let value = preset.autoStartBreakAfterFocus {
            autoStartBreakAfterFocus = value
        }
        if let value = preset.autoStartFocusAfterBreak {
            autoStartFocusAfterBreak = value
        }
        if let value = preset.ambientSound {
            ambientSound = value
        }
        if let value = preset.focusEndAlert {
            focusEndAlert = value
        }
        if let value = preset.breakEndAlert {
            breakEndAlert = value
        }
        selectedPresetID = preset.id
    }

    /// A preset capturing the active combination, used by
    /// both adding a preset and explicitly editing one, so
    /// the two entrances record exactly the same fields.
    func presetFromCurrent(
        id: UUID = UUID(), name: String? = nil
    ) -> PomodoroPreset {
        PomodoroPreset(
            id: id,
            name: name,
            focusMinutes: focusMinutes,
            breakMinutes: breakMinutes,
            longBreakEvery: longBreakEvery,
            longBreakMinutes: longBreakMinutes,
            autoStartBreakAfterFocus: autoStartBreakAfterFocus,
            autoStartFocusAfterBreak: autoStartFocusAfterBreak,
            ambientSound: ambientSound,
            focusEndAlert: effectiveFocusEndAlert,
            breakEndAlert: effectiveBreakEndAlert)
    }

    /// Settings restored from a backup, keeping the
    /// current phase-end choices wherever the backup does
    /// not carry them (a backup made before this setting
    /// existed, or one with no Pomodoro settings at all).
    /// Everything else follows the backup as before,
    /// including returning to the initial values when the
    /// backup carries no Pomodoro settings, except the
    /// Dynamic Island name length and count pattern: a
    /// backup that does not carry the Pomodoro settings
    /// leaves those as they are, like the phase-end
    /// choices. A backup that does carry them uses its
    /// values as decoded, so fields saved before they
    /// existed keep their older meaning.
    static func restored(
        from backup: PomodoroSettings?,
        keepingEndAlertsFrom current: PomodoroSettings
    ) -> PomodoroSettings {
        var restored = backup ?? PomodoroSettings.initial
        if backup == nil {
            restored.remainingNameCharacterLimit =
                current.remainingNameCharacterLimit
            restored.startedEntryNameCharacterLimit =
                current.startedEntryNameCharacterLimit
            restored.remainingIslandCountDisplay =
                current.remainingIslandCountDisplay
            restored.startedIslandCountDisplay =
                current.startedIslandCountDisplay
            restored.remainingZeroDynamicIsland
                .nameCharacterLimit = current
                .remainingZeroDynamicIsland.nameCharacterLimit
            restored.remainingZeroDynamicIsland.countDisplay =
                current.remainingZeroDynamicIsland.countDisplay
        }
        if restored.focusEndAlert == nil {
            restored.focusEndAlert =
                current.effectiveFocusEndAlert
        }
        if restored.breakEndAlert == nil {
            restored.breakEndAlert =
                current.effectiveBreakEndAlert
        }
        return restored
    }

    private static func normalizedPresetName(
        _ name: String
    ) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The name an add/edit save would store: surrounding
    /// whitespace is removed, and an empty field falls back
    /// to the current time combination, as before.
    func presetNameToSave(_ rawName: String) -> String {
        let name = Self.normalizedPresetName(rawName)
        return name.isEmpty
            ? presetFromCurrent().defaultName
            : name
    }

    /// Whether saving `rawName` would newly duplicate
    /// another preset's name. Names already duplicated in
    /// restored or older data are left alone: editing one
    /// of them without changing its name stays allowed, so
    /// only a name change into another preset's name (or a
    /// new preset reusing an existing name) conflicts.
    func hasPresetNameConflict(
        _ rawName: String,
        editingPresetID: UUID? = nil
    ) -> Bool {
        let name = presetNameToSave(rawName)
        if let editingPresetID,
           let original = presets.first(
               where: { $0.id == editingPresetID }),
           Self.normalizedPresetName(original.name) == name {
            return false
        }
        return presets.contains {
            $0.id != editingPresetID
                && Self.normalizedPresetName($0.name) == name
        }
    }

    /// Adds the active combination as a preset unless its
    /// name would duplicate an existing preset's name.
    @discardableResult
    mutating func addPresetFromCurrent(
        name rawName: String
    ) -> PomodoroPreset? {
        guard !hasPresetNameConflict(rawName) else {
            return nil
        }
        let preset = presetFromCurrent(
            name: presetNameToSave(rawName))
        presets.append(preset)
        selectedPresetID = preset.id
        return preset
    }

    /// Overwrites a preset with the active combination
    /// unless the save would newly duplicate another
    /// preset's name.
    @discardableResult
    mutating func updatePresetFromCurrent(
        id: UUID,
        name rawName: String
    ) -> Bool {
        guard let index = presets.firstIndex(
            where: { $0.id == id }),
              !hasPresetNameConflict(
                  rawName, editingPresetID: id) else {
            return false
        }
        presets[index] = presetFromCurrent(
            id: id, name: presetNameToSave(rawName))
        selectedPresetID = id
        return true
    }

    /// Whether the active values still match the selected
    /// (last applied) preset. Unspecified fields of an older
    /// preset match anything, as applying it left them alone.
    var activeValuesMatchSelectedPreset: Bool {
        guard let preset = selectedPreset else { return false }
        return focusMinutes == preset.focusMinutes
            && breakMinutes == preset.breakMinutes
            && longBreakEvery == preset.longBreakEvery
            && longBreakMinutes == preset.longBreakMinutes
            && (preset.autoStartBreakAfterFocus == nil
                || preset.autoStartBreakAfterFocus
                    == autoStartBreakAfterFocus)
            && (preset.autoStartFocusAfterBreak == nil
                || preset.autoStartFocusAfterBreak
                    == autoStartFocusAfterBreak)
            && (preset.ambientSound == nil
                || preset.ambientSound == ambientSound)
            && (preset.focusEndAlert == nil
                || preset.focusEndAlert
                    == effectiveFocusEndAlert)
            && (preset.breakEndAlert == nil
                || preset.breakEndAlert
                    == effectiveBreakEndAlert)
    }

    var normalized: PomodoroSettings {
        // Both sides of the compact Dynamic Island may be empty
        // (Lock Screen only); keep restored values as they are.
        let legacyDisplay = legacyRemainingDynamicIslandDisplay
        func sanitizedPattern(
            _ pattern: RemainingCountDisplay
        ) -> RemainingCountDisplay {
            pattern == .none || pattern == .time
                ? .nearAndTotal : pattern
        }
        let remainingPattern = sanitizedPattern(
            remainingIslandCountDisplay)
        let startedPattern = sanitizedPattern(
            startedIslandCountDisplay)
        let legacyCount: RemainingCountDisplay =
            switch remainingRightDisplay {
            case .count: remainingPattern
            case .time: .time
            case .fixedText, .none: .none
            }
        var remainingContent = remainingDisplayContent
        remainingContent.insert(.name)
        var startedContent = startedDisplayContent
        startedContent.insert(.name)
        var zeroIsland = remainingZeroDynamicIsland
        zeroIsland.nameCharacterLimit =
            min(max(zeroIsland.nameCharacterLimit, 1), 10)
        zeroIsland.countDisplay = sanitizedPattern(
            zeroIsland.countDisplay)
        if zeroIsland.fixedText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty {
            zeroIsland.fixedText = "完了"
        }
        // Presets: clamp each and drop duplicate ids. The
        // selected preset is never rewritten from the active
        // values: editing the times, switches or sound must
        // not silently edit a preset. An unknown selected id
        // becomes no selection.
        let activeFocus = min(max(focusMinutes, 1), 240)
        let activeBreak = min(max(breakMinutes, 1), 120)
        let activeEvery = min(max(longBreakEvery, 1), 20)
        let activeLong = min(max(longBreakMinutes, 1), 180)
        var seenPresetIDs: Set<UUID> = []
        var normalizedPresets: [PomodoroPreset] = []
        for preset in presets where seenPresetIDs.insert(preset.id).inserted {
            normalizedPresets.append(preset.normalized)
        }
        var normalizedSelectedID = selectedPresetID
        if let selectedID = normalizedSelectedID,
           !normalizedPresets.contains(
               where: { $0.id == selectedID }) {
            normalizedSelectedID = nil
        }
        return PomodoroSettings(
            focusMinutes: activeFocus,
            breakMinutes: activeBreak,
            longBreakEvery: activeEvery,
            longBreakMinutes: activeLong,
            presets: normalizedPresets,
            selectedPresetID: normalizedSelectedID,
            autoStartBreakAfterFocus: autoStartBreakAfterFocus,
            autoStartFocusAfterBreak: autoStartFocusAfterBreak,
            ambientSound: ambientSound,
            focusEndAlert: focusEndAlert,
            breakEndAlert: breakEndAlert,
            allLiveActivitiesEnabled: allLiveActivitiesEnabled,
            pomodoroLiveActivityEnabled: pomodoroLiveActivityEnabled,
            pomodoroLiveActivityAlwaysShow:
                pomodoroLiveActivityAlwaysShow,
            startedEntryLiveActivityEnabled: startedEntryLiveActivityEnabled,
            remainingLiveActivityEnabled: remainingLiveActivityEnabled,
            remainingLiveActivityKeepWhenZeroEnabled:
                remainingLiveActivityKeepWhenZeroEnabled,
            remainingDynamicIslandDisplay: legacyDisplay,
            remainingDynamicIslandLeadingItems:
                remainingDynamicIslandLeadingItems,
            pomodoroDynamicIslandDisplay: pomodoroDynamicIslandDisplay,
            startedEntryDynamicIslandDisplay:
                legacyStartedEntryDynamicIslandDisplay,
            dynamicIslandPriorityMode: dynamicIslandPriorityMode,
            liveActivityShowsTaskNames: liveActivityShowsTaskNames,
            remainingLiveActivityTag:
                remainingLiveActivityTag,
            startedLiveActivityTag: startedLiveActivityTag,
            startedEntryNameCharacterLimit:
                min(max(startedEntryNameCharacterLimit, 1), 10),
            remainingNameCharacterLimit:
                min(max(remainingNameCharacterLimit, 1), 10),
            remainingTaskSelectionMode: remainingTaskSelectionMode,
            remainingNearMinutes: min(max(remainingNearMinutes, 1), 1440),
            remainingNearPriority: remainingNearPriority,
            remainingNearFallbackToFirst: remainingNearFallbackToFirst,
            remainingCountDisplay: legacyCount,
            // Shared legacy value for older versions, which read
            // one pattern for both kinds: the remaining pattern.
            liveActivityCountDisplay: remainingPattern,
            remainingIslandCountDisplay: remainingPattern,
            startedIslandCountDisplay: startedPattern,
            remainingRightDisplay: remainingRightDisplay,
            remainingDisplayContent: remainingContent,
            remainingLockRowCount: min(max(remainingLockRowCount, 1), 5),
            remainingLockTextSize: remainingLockTextSize,
            remainingLockButtonSize: remainingLockButtonSize,
            remainingLockCharacterSize: remainingLockCharacterSize,
            remainingLockShowsTomatoButton:
                remainingLockShowsTomatoButton,
            remainingOverdueColor: remainingOverdueColor,
            remainingWidgetShowsTime: remainingWidgetShowsTime,
            remainingLiveActivityShowsPause:
                remainingLiveActivityShowsPause,
            remainingLiveActivityAdditionalAction:
                remainingLiveActivityAdditionalAction,
            remainingFixedText: remainingFixedText
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty ? "未完" : remainingFixedText,
            remainingRightFixedText: remainingRightFixedText,
            remainingZeroDynamicIsland: zeroIsland,
            startedLeadingItems: startedLeadingItems,
            startedRightDisplay: startedRightDisplay,
            startedOverdueColor: startedOverdueColor,
            startedLockRowCount: min(max(startedLockRowCount, 1), 5),
            startedLockTextSize: startedLockTextSize,
            startedLockButtonSize: startedLockButtonSize,
            startedLockCharacterSize: startedLockCharacterSize,
            startedWidgetShowsTime: startedWidgetShowsTime,
            startedLiveActivityShowsPause:
                startedLiveActivityShowsPause,
            startedLiveActivityAdditionalAction:
                startedLiveActivityAdditionalAction,
            startedFixedText: startedFixedText
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty ? "開始" : startedFixedText,
            startedRightFixedText: startedRightFixedText,
            startedDisplayContent: startedContent,
            pomodoroLockCharacterSize: pomodoroLockCharacterSize,
            updatedAt: updatedAt
        )
    }
}

enum PomodoroPhase: String, Codable, Equatable {
    case idle
    case focus
    case breakTime
    case longBreak
    case awaitingBreak
    case awaitingFocus

    var isRunningPhase: Bool {
        self == .focus || self == .breakTime || self == .longBreak
    }

    var isBreak: Bool {
        self == .breakTime || self == .longBreak
    }

    var label: String {
        switch self {
        case .idle: return "ポモドーロ"
        case .focus: return "集中"
        case .breakTime: return "休憩"
        case .longBreak: return "長い休憩"
        case .awaitingBreak: return "集中おわり"
        case .awaitingFocus: return "休憩おわり"
        }
    }
}

/// One finished Pomodoro step. `endedAt - startedAt` is the
/// whole step, including any time spent in the awaiting-choice
/// state; `pausedSeconds` is only the paused part of that total,
/// never added on top of it.
struct PomodoroRecord: Codable, Equatable, Identifiable {
    var id: UUID
    var phase: PomodoroPhase
    var startedAt: Date
    var endedAt: Date
    var pausedSeconds: Int

    var totalSeconds: Int {
        max(0, Int(endedAt.timeIntervalSince(startedAt).rounded()))
    }

    var normalized: PomodoroRecord {
        var copy = self
        if copy.endedAt < copy.startedAt {
            copy.endedAt = copy.startedAt
        }
        copy.pausedSeconds = min(
            max(0, copy.pausedSeconds), copy.totalSeconds)
        return copy
    }
}

struct PomodoroState: Codable, Equatable {
    private enum CodingKeys: String, CodingKey {
        case phase, startedAt, endsAt, pausedRemainingSeconds
        case phaseDurationSeconds, completedFocusCount, updatedAt
        case recordID, recordStartedAt, recordPausedSeconds
        case recordPauseStartedAt, storedRecordPhase
    }

    /// Tolerant decode: a field added by a newer version must not
    /// make an older saved session undecodable (which would reset
    /// it to idle while its notification stayed scheduled).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        phase = try container.decodeIfPresent(
            PomodoroPhase.self, forKey: .phase) ?? .idle
        startedAt = try container.decodeIfPresent(
            Date.self, forKey: .startedAt)
        endsAt = try container.decodeIfPresent(
            Date.self, forKey: .endsAt)
        pausedRemainingSeconds = try container.decodeIfPresent(
            Int.self, forKey: .pausedRemainingSeconds)
        phaseDurationSeconds = try container.decodeIfPresent(
            Int.self, forKey: .phaseDurationSeconds) ?? 0
        completedFocusCount = try container.decodeIfPresent(
            Int.self, forKey: .completedFocusCount) ?? 0
        updatedAt = try container.decodeIfPresent(
            Date.self, forKey: .updatedAt) ?? Date()
        // Absent in a state saved before records existed. Such
        // a step is not reconstructed from guesses: it simply
        // has no record, and the next started step is the
        // first one recorded.
        recordID = try container.decodeIfPresent(
            UUID.self, forKey: .recordID)
        recordStartedAt = try container.decodeIfPresent(
            Date.self, forKey: .recordStartedAt)
        recordPausedSeconds = try container.decodeIfPresent(
            Int.self, forKey: .recordPausedSeconds) ?? 0
        recordPauseStartedAt = try container.decodeIfPresent(
            Date.self, forKey: .recordPauseStartedAt)
        storedRecordPhase = try container.decodeIfPresent(
            PomodoroPhase.self, forKey: .storedRecordPhase)
    }

    init(
        phase: PomodoroPhase = .idle,
        startedAt: Date? = nil,
        endsAt: Date? = nil,
        pausedRemainingSeconds: Int? = nil,
        phaseDurationSeconds: Int = 0,
        completedFocusCount: Int = 0,
        updatedAt: Date = Date(),
        recordID: UUID? = nil,
        recordStartedAt: Date? = nil,
        recordPausedSeconds: Int = 0,
        recordPauseStartedAt: Date? = nil,
        storedRecordPhase: PomodoroPhase? = nil
    ) {
        self.phase = phase
        self.startedAt = startedAt
        self.endsAt = endsAt
        self.pausedRemainingSeconds = pausedRemainingSeconds
        self.phaseDurationSeconds = phaseDurationSeconds
        self.completedFocusCount = completedFocusCount
        self.updatedAt = updatedAt
        self.recordID = recordID
        self.recordStartedAt = recordStartedAt
        self.recordPausedSeconds = recordPausedSeconds
        self.recordPauseStartedAt = recordPauseStartedAt
        self.storedRecordPhase = storedRecordPhase
    }

    var phase: PomodoroPhase = .idle
    var startedAt: Date?
    var endsAt: Date?
    var pausedRemainingSeconds: Int?
    var phaseDurationSeconds: Int = 0
    var completedFocusCount: Int = 0
    var updatedAt: Date = Date()
    /// Identity and start of the step being recorded. These
    /// survive pauses and the awaiting-choice state, unlike
    /// `startedAt`, which is the current running segment.
    var recordID: UUID?
    var recordStartedAt: Date?
    var recordPausedSeconds: Int = 0
    var recordPauseStartedAt: Date?
    var storedRecordPhase: PomodoroPhase?

    var isPaused: Bool { pausedRemainingSeconds != nil }

    func remainingSeconds(at date: Date = Date()) -> Int {
        if let pausedRemainingSeconds {
            return max(0, pausedRemainingSeconds)
        }
        guard phase.isRunningPhase, let endsAt else { return 0 }
        return max(0, Int(ceil(endsAt.timeIntervalSince(date))))
    }

    /// The state as it should be displayed at `date`. A running phase
    /// whose end has passed becomes an awaiting-choice state; the
    /// caller decides whether to persist that transition.
    /// With auto-start on, a finished phase rolls straight
    /// into the next one starting at the previous phase's end,
    /// chaining through as many phases as have elapsed while
    /// the app was closed. With it off, the phase ends in the
    /// awaiting-choice state as before. Callers that only
    /// display the state should pass the real settings, or an
    /// auto-started phase would show as awaiting.
    func effective(
        at date: Date = Date(),
        settings: PomodoroSettings = PomodoroSettings()
    ) -> PomodoroState {
        effectiveWithRecords(at: date, settings: settings).state
    }

    /// The same clock calculation as `effective`, also
    /// returning one record for every auto-started step that
    /// elapsed. A step that stops in an awaiting-choice state
    /// is not returned yet: its waiting time belongs to that
    /// step, so it is finished only when the next step starts
    /// or the session ends. Display-only callers use
    /// `effective`; the store uses this and appends the
    /// records idempotently by their stable IDs.
    func effectiveWithRecords(
        at date: Date = Date(),
        settings: PomodoroSettings = PomodoroSettings()
    ) -> (state: PomodoroState, records: [PomodoroRecord]) {
        var copy = self
        var records: [PomodoroRecord] = []
        // Bounded chain: each step advances endsAt by at least
        // a minute, so this only guards pathological dates.
        for _ in 0..<10_000 {
            guard copy.phase.isRunningPhase, !copy.isPaused,
                  let endsAt = copy.endsAt, endsAt <= date else {
                return (copy, records)
            }
            if copy.phase == .focus {
                copy.completedFocusCount += 1
                if settings.autoStartBreakAfterFocus {
                    if let record = copy.finishedRecord(at: endsAt) {
                        records.append(record)
                    }
                    copy.startBreak(settings: settings, at: endsAt)
                    continue
                }
                copy.phase = .awaitingBreak
            } else {
                if settings.autoStartFocusAfterBreak {
                    if let record = copy.finishedRecord(at: endsAt) {
                        records.append(record)
                    }
                    copy.startFocus(settings: settings, at: endsAt)
                    continue
                }
                copy.phase = .awaitingFocus
            }
            copy.startedAt = nil
            copy.endsAt = nil
            copy.pausedRemainingSeconds = nil
            copy.updatedAt = endsAt
            return (copy, records)
        }
        return (copy, records)
    }

    /// The record for the current step if it ended at `date`,
    /// or nil when this step predates record keeping (its real
    /// start and paused time are not known, so none is
    /// invented). Awaiting states still belong to the step
    /// that just ran: 集中おわり records as 集中, and
    /// 休憩おわり as the break that ran. The exact break kind
    /// is kept in `recordPhase` for that reason.
    func finishedRecord(at date: Date) -> PomodoroRecord? {
        guard let recordID, let recordStartedAt,
              let recordPhase else { return nil }
        var paused = max(0, recordPausedSeconds)
        if let recordPauseStartedAt {
            paused += max(
                0, Int(date.timeIntervalSince(
                    recordPauseStartedAt).rounded()))
        }
        return PomodoroRecord(
            id: recordID,
            phase: recordPhase,
            startedAt: recordStartedAt,
            endedAt: max(recordStartedAt, date),
            pausedSeconds: paused).normalized
    }

    /// Running phase this step records as. Stored separately
    /// from `phase` so an awaiting state does not lose
    /// whether the break was a long break.
    var recordPhase: PomodoroPhase? {
        get {
            if phase.isRunningPhase { return phase }
            return storedRecordPhase
        }
        set { storedRecordPhase = newValue }
    }

    mutating func startFocus(settings: PomodoroSettings, at date: Date = Date()) {
        let settings = settings.normalized
        phase = .focus
        phaseDurationSeconds = settings.focusMinutes * 60
        startedAt = date
        endsAt = date.addingTimeInterval(TimeInterval(phaseDurationSeconds))
        pausedRemainingSeconds = nil
        updatedAt = date
        beginRecord(phase: .focus, at: date)
    }

    mutating func startBreak(settings: PomodoroSettings, at date: Date = Date()) {
        let settings = settings.normalized
        let isLong = completedFocusCount > 0
            && completedFocusCount % settings.longBreakEvery == 0
        phase = isLong ? .longBreak : .breakTime
        phaseDurationSeconds = (isLong ? settings.longBreakMinutes : settings.breakMinutes) * 60
        startedAt = date
        endsAt = date.addingTimeInterval(TimeInterval(phaseDurationSeconds))
        pausedRemainingSeconds = nil
        updatedAt = date
        beginRecord(phase: phase, at: date)
    }

    private mutating func beginRecord(
        phase: PomodoroPhase, at date: Date
    ) {
        recordID = UUID()
        recordStartedAt = date
        recordPausedSeconds = 0
        recordPauseStartedAt = nil
        storedRecordPhase = phase
    }

    mutating func pause(at date: Date = Date()) {
        let current = effective(at: date)
        self = current
        guard phase.isRunningPhase, !isPaused else { return }
        pausedRemainingSeconds = remainingSeconds(at: date)
        endsAt = nil
        updatedAt = date
        if recordStartedAt != nil, recordPauseStartedAt == nil {
            recordPauseStartedAt = date
        }
    }

    mutating func resume(at date: Date = Date()) {
        guard phase.isRunningPhase, let remaining = pausedRemainingSeconds else { return }
        if let recordPauseStartedAt {
            recordPausedSeconds += max(
                0, Int(date.timeIntervalSince(
                    recordPauseStartedAt).rounded()))
            self.recordPauseStartedAt = nil
        }
        pausedRemainingSeconds = nil
        startedAt = date
        endsAt = date.addingTimeInterval(TimeInterval(max(1, remaining)))
        updatedAt = date
    }

    mutating func end(at date: Date = Date()) {
        self = PomodoroState(updatedAt: date)
    }
}


/// On-device diagnostic log for Pomodoro operations, shown in
/// Settings -> Data -> 診断 together with the page diagnostic.
/// Kept in the App Group (and mirrored locally in the app process)
/// so widget/Live Activity operations are recorded too. Only the
/// most recent lines are kept.
enum PomodoroDiagnostic {
    private static let key = "pomodoro.diagnostic.v1"
    private static let sequenceKey = "pomodoro.diagnostic.sequence.v1"
    private static let maxLines = 80
    private static let lock = NSLock()

    private static var stores: [UserDefaults] {
        var result: [UserDefaults] = []
        if let shared = PhoneWidgetAppGroup.defaults {
            result.append(shared)
        }
        if Bundle.main.bundleURL.pathExtension != "appex" {
            result.append(.standard)
        }
        return result
    }

    static var text: String {
        // The copy with the most lines is the newest; both copies
        // are written together whenever the App Group is available.
        let candidates = stores.compactMap { $0.string(forKey: key) }
        return candidates.max(by: { $0.count < $1.count })
            ?? "まだありません。"
    }

    static func record(_ line: String) {
        guard DiagnosticRecordingStore.isEnabled else { return }
        lock.lock()
        defer { lock.unlock() }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        let stores = stores
        let sequence = (stores.map { $0.integer(forKey: sequenceKey) }
            .max() ?? 0) + 1
        var lines = (stores.compactMap { $0.string(forKey: key) }
            .max(by: { $0.count < $1.count }) ?? "")
            .split(separator: "\n").map(String.init)
        lines.append(
            "\(formatter.string(from: Date())) #\(sequence) \(line)")
        if lines.count > maxLines {
            lines.removeFirst(lines.count - maxLines)
        }
        let joined = lines.joined(separator: "\n")
        for store in stores {
            store.set(joined, forKey: key)
            store.set(sequence, forKey: sequenceKey)
            store.synchronize()
        }
    }

    /// Manual clear from Settings -> Data. Removes the log
    /// body from every store (App Group and local) and the
    /// process-local same-line suppression memory, so the
    /// same line can be recorded again right away. The
    /// sequence number is kept so new lines are not confused
    /// with cleared ones.
    static func clear() {
        lock.lock()
        defer { lock.unlock() }
        for store in stores {
            store.removeObject(forKey: key)
            store.synchronize()
        }
        lastLineByKey.removeAll()
    }

    private static var lastLineByKey: [String: String] = [:]
    private static var countByKey: [String: Int] = [:]

    /// Process-local execution count for one diagnostic kind.
    /// Counts are not saved as a setting and restart with the
    /// process; they only tell repeated executions apart in
    /// the capped diagnostic log.
    static func nextCount(key: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let count = (countByKey[key] ?? 0) + 1
        countByKey[key] = count
        return count
    }

    /// Records only when the line differs from the previous one
    /// for the same key, so repeated relevance re-sends do not
    /// push operation lines out of the log.
    static func recordIfChanged(key: String, _ line: String) {
        recordIfChanged(key: key, comparison: line, line)
    }

    /// Same as above, but the comparison text can exclude an
    /// execution count: the count stays visible in the newest
    /// recorded line without making every identical execution
    /// add another line.
    static func recordIfChanged(
        key: String, comparison: String, _ line: String
    ) {
        guard DiagnosticRecordingStore.isEnabled else { return }
        lock.lock()
        let changed = lastLineByKey[key] != comparison
        if changed { lastLineByKey[key] = comparison }
        lock.unlock()
        if changed { record(line) }
    }

    /// Compact state summary for one log line, e.g.
    /// `focus/実行中/残り24:31/更新17:01:02.123`.
    static func summary(_ state: PomodoroState) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        let running = state.phase.isRunningPhase && !state.isPaused
        let status = state.isPaused ? "停止中"
            : (running ? "実行中" : "停止中")
        return "\(state.phase.rawValue)/\(status)"
            + "/残り\(PomodoroStore.formatRemaining(state.remainingSeconds()))"
            + "/更新\(formatter.string(from: state.updatedAt))"
    }
}

enum PomodoroStore {
    /// Posted on iOS after state/settings are saved, so the iPhone
    /// app can republish the Watch snapshot promptly.
    static let changedNotification = Notification.Name("pocketLink.pomodoroChanged")
    static var appGroupID: String { PhoneWidgetAppGroup.id }
    static var isAppGroupAvailable: Bool { PhoneWidgetAppGroup.isAvailable }
    private static var settingsKey: String {
        AppSettings.key(.pomodoroSettings)
    }
    private static let stateKey = "pomodoro.state.v1"
    private static let recordsKey = "pomodoro.records.v1"
    private static let recordsLock = NSLock()

    /// Finished-step records plus the IDs the user deleted.
    /// The deleted IDs travel with the records so merging the
    /// App Group and local copies (or replaying a transition
    /// another entrance already applied) cannot resurrect a
    /// deleted record. Nothing here expires by age or count.
    private struct RecordStoreData: Codable, Equatable {
        var records: [PomodoroRecord] = []
        var deletedRecordIDs: [UUID] = []
        var updatedAt: Date = Date()

        private enum CodingKeys: String, CodingKey {
            case records, deletedRecordIDs, updatedAt
        }

        init(records: [PomodoroRecord] = [],
             deletedRecordIDs: [UUID] = [],
             updatedAt: Date = Date()) {
            self.records = records
            self.deletedRecordIDs = deletedRecordIDs
            self.updatedAt = updatedAt
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(
                keyedBy: CodingKeys.self)
            records = try container.decodeIfPresent(
                [PomodoroRecord].self, forKey: .records) ?? []
            deletedRecordIDs = try container.decodeIfPresent(
                [UUID].self, forKey: .deletedRecordIDs) ?? []
            updatedAt = try container.decodeIfPresent(
                Date.self, forKey: .updatedAt) ?? Date()
        }
    }

    /// Shared storage when the App Group is actually granted.
    private static var sharedDefaults: UserDefaults? {
        PhoneWidgetAppGroup.defaults
    }

    /// Process-local storage. This is essential when SideStore signs
    /// the app without the App Group: the widget cannot link, but the
    /// in-app timer must still keep running instead of resetting to
    /// idle on the next one-second refresh. Values are mirrored to
    /// the shared store whenever it is available, and reconciled by
    /// `updatedAt` when sharing becomes available again.
    private static var localDefaults: UserDefaults? {
        // A widget extension's standard defaults are a third, app-
        // invisible container. Extensions use only the App Group;
        // the app process (including Live Activity intents) uses its
        // local copy as the fallback.
        Bundle.main.bundleURL.pathExtension == "appex" ? nil : .standard
    }

    private static func decodeSettings(from defaults: UserDefaults?) -> PomodoroSettings? {
        StoredJSON.load(
            PomodoroSettings.self, key: settingsKey, defaults: defaults)
    }

    private static func writeSettings(_ settings: PomodoroSettings,
                                      to defaults: UserDefaults?) {
        StoredJSON.save(
            settings.normalized, key: settingsKey,
            defaults: defaults, synchronize: true)
    }

    static func loadSettings() -> PomodoroSettings {
        let shared = decodeSettings(from: sharedDefaults)?.normalized
        let local = decodeSettings(from: localDefaults)?.normalized
        let winner: PomodoroSettings?
        switch (shared, local) {
        case let (shared?, local?):
            winner = (local.updatedAt ?? .distantPast)
                > (shared.updatedAt ?? .distantPast) ? local : shared
        case let (shared?, nil):
            winner = shared
        case let (nil, local?):
            winner = local
        case (nil, nil):
            winner = nil
        }
        guard let winner else { return PomodoroSettings() }
        if local != winner {
            writeSettings(winner, to: localDefaults)
        }
        if sharedDefaults != nil, shared != winner {
            writeSettings(winner, to: sharedDefaults)
        }
        return winner
    }

    /// New-install seed, called only for a genuine first
    /// launch: stores the initial settings when neither
    /// copy carries any yet. An existing install never
    /// passes through here, so its stored (or still
    /// unstored) values keep their older meaning. Written
    /// directly, like the health / weather seeds, instead
    /// of through `saveSettings`: no screen is up yet to
    /// reconcile.
    static func seedNewInstallInitial() {
        guard decodeSettings(from: sharedDefaults) == nil,
              decodeSettings(from: localDefaults) == nil
        else { return }
        var settings = PomodoroSettings.initial
        settings.updatedAt = Date()
        writeSettings(settings, to: localDefaults)
        writeSettings(settings, to: sharedDefaults)
    }

    static func saveSettings(_ settings: PomodoroSettings) {
        var stamped = settings.normalized
        stamped.updatedAt = Date()
        writeSettings(stamped, to: localDefaults)
        writeSettings(stamped, to: sharedDefaults)
        #if os(iOS)
        NotificationCenter.default.post(name: changedNotification, object: nil)
        // Every settings entrance (Pomodoro screen, Live
        // Activity settings, reset, backup restore) re-syncs
        // through the one coordinator, so widget timelines
        // and the Live Activity content snapshot are rebuilt
        // with the newest auto-start values instead of
        // keeping the previous ones.
        PomodoroSyncCoordinator.reconcile(
            source: "設定変更", settingsChanged: true)
        #endif
    }

    private static func decodeState(from defaults: UserDefaults?) -> PomodoroState? {
        StoredJSON.load(
            PomodoroState.self, key: stateKey, defaults: defaults)
    }

    private static func writeState(_ state: PomodoroState,
                                   to defaults: UserDefaults?) {
        StoredJSON.save(
            state, key: stateKey, defaults: defaults,
            synchronize: true)
    }

    private static func newestStoredState() -> PomodoroState? {
        let shared = decodeState(from: sharedDefaults)
        let local = decodeState(from: localDefaults)
        switch (shared, local) {
        case let (shared?, local?):
            return shared.updatedAt >= local.updatedAt ? shared : local
        case let (shared?, nil):
            return shared
        case let (nil, local?):
            return local
        case (nil, nil):
            return nil
        }
    }

    static func loadStoredState() -> PomodoroState? {
        // Decode each copy once and compare in memory,
        // instead of decoding again for the alignment
        // check below.
        let shared = decodeState(from: sharedDefaults)
        let local = decodeState(from: localDefaults)
        let state: PomodoroState?
        switch (shared, local) {
        case let (shared?, local?):
            state = shared.updatedAt >= local.updatedAt
                ? shared : local
        case let (shared?, nil):
            state = shared
        case let (nil, local?):
            state = local
        case (nil, nil):
            state = nil
        }
        guard let state else { return nil }
        // Keep both copies aligned with the newest state. In
        // particular, a session started in the app while sharing was
        // unavailable is copied to the App Group once it is granted,
        // and a widget-started session is mirrored back locally.
        if local != state {
            writeState(state, to: localDefaults)
        }
        if sharedDefaults != nil, shared != state {
            writeState(state, to: sharedDefaults)
        }
        return state
    }

    static func loadState() -> PomodoroState {
        loadStoredState() ?? PomodoroState()
    }

    /// Saves unless a newer state is already stored, and
    /// returns the state that stands afterwards, so
    /// callers do not decode the stored copies again to
    /// find out which one won.
    @discardableResult
    static func saveState(_ state: PomodoroState) -> PomodoroState {
        // Never let an older state overwrite a newer one. In
        // particular, persisting a finished phase (whose updatedAt is
        // the phase end) must not clobber a focus session the widget
        // started after that moment.
        if let stored = newestStoredState(),
           stored.updatedAt > state.updatedAt {
            return stored
        }
        writeState(state, to: localDefaults)
        writeState(state, to: sharedDefaults)
        #if os(iOS)
        NotificationCenter.default.post(name: changedNotification, object: nil)
        #endif
        return state
    }

    private static func decodeRecordData(
        from defaults: UserDefaults?
    ) -> RecordStoreData? {
        StoredJSON.load(
            RecordStoreData.self, key: recordsKey,
            defaults: defaults)
    }

    private static func writeRecordData(_ data: RecordStoreData) {
        StoredJSON.save(
            data, key: recordsKey, defaults: localDefaults,
            synchronize: true)
        StoredJSON.save(
            data, key: recordsKey, defaults: sharedDefaults,
            synchronize: true)
    }

    /// Union of the shared and local copies. Records are
    /// keyed by their stable step ID, so the same transition
    /// applied by two entrances is one record; deleted IDs
    /// win over either copy.
    private static func mergedRecordDataLocked()
        -> RecordStoreData {
        mergedRecordDataWithCopiesLocked().merged
    }

    /// Merged records plus the two stored copies as
    /// decoded, so alignment checks compare in memory
    /// instead of decoding both copies a second time.
    private static func mergedRecordDataWithCopiesLocked()
        -> (merged: RecordStoreData,
            shared: RecordStoreData?,
            local: RecordStoreData?) {
        let sharedCopy = decodeRecordData(from: sharedDefaults)
        let localCopy = decodeRecordData(from: localDefaults)
        let copies = [sharedCopy, localCopy].compactMap { $0 }
        var deleted = Set<UUID>()
        var byID: [UUID: PomodoroRecord] = [:]
        var updatedAt = Date.distantPast
        for copy in copies {
            deleted.formUnion(copy.deletedRecordIDs)
            updatedAt = max(updatedAt, copy.updatedAt)
            for record in copy.records {
                let record = record.normalized
                if let existing = byID[record.id] {
                    // Same step from both copies: keep the
                    // later-ending copy if they ever differ.
                    if record.endedAt > existing.endedAt {
                        byID[record.id] = record
                    }
                } else {
                    byID[record.id] = record
                }
            }
        }
        let records = byID.values
            .filter { !deleted.contains($0.id) }
            .sorted {
                if $0.endedAt != $1.endedAt {
                    return $0.endedAt > $1.endedAt
                }
                return $0.startedAt > $1.startedAt
            }
        return (merged: RecordStoreData(
            records: records,
            deletedRecordIDs: Array(deleted),
            updatedAt: updatedAt == .distantPast
                ? Date() : updatedAt),
            shared: sharedCopy, local: localCopy)
    }

    /// All finished-step records, newest first. Reading also
    /// re-aligns the shared and local copies.
    static func loadRecords() -> [PomodoroRecord] {
        recordsLock.lock()
        defer { recordsLock.unlock() }
        let (data, sharedCopy, localCopy) =
            mergedRecordDataWithCopiesLocked()
        // Reading must not rewrite (and synchronize) both
        // copies every time: the Pomodoro screen loads
        // records on open and after each operation, and
        // that write sat in front of the start button.
        // Only re-align a copy that actually differs,
        // comparing the copies already decoded above.
        if localCopy != data {
            StoredJSON.save(
                data, key: recordsKey, defaults: localDefaults,
                synchronize: true)
        }
        if sharedDefaults != nil, sharedCopy != data {
            StoredJSON.save(
                data, key: recordsKey, defaults: sharedDefaults,
                synchronize: true)
        }
        return data.records
    }

    /// Appends finished steps, skipping IDs already recorded
    /// or deleted. This is the one record-writing path: auto
    /// transitions, manual next-step and end all come here.
    static func appendRecords(_ newRecords: [PomodoroRecord]) {
        guard !newRecords.isEmpty else { return }
        recordsLock.lock()
        defer { recordsLock.unlock() }
        var data = mergedRecordDataLocked()
        let deleted = Set(data.deletedRecordIDs)
        var known = Set(data.records.map(\.id))
        var changed = false
        for record in newRecords {
            let record = record.normalized
            guard !deleted.contains(record.id),
                  !known.contains(record.id) else { continue }
            data.records.append(record)
            known.insert(record.id)
            changed = true
        }
        guard changed else { return }
        data.records.sort {
            if $0.endedAt != $1.endedAt {
                return $0.endedAt > $1.endedAt
            }
            return $0.startedAt > $1.startedAt
        }
        data.updatedAt = Date()
        writeRecordData(data)
        #if os(iOS)
        NotificationCenter.default.post(
            name: changedNotification, object: nil)
        #endif
    }

    /// Deletes records. The IDs stay as deleted markers
    /// so a stale copy cannot bring them back; undo removes
    /// the markers through `restoreRecords`. One record and
    /// the displayed set share this path.
    static func deleteRecords(ids: [UUID]) {
        let ids = Set(ids)
        guard !ids.isEmpty else { return }
        recordsLock.lock()
        defer { recordsLock.unlock() }
        var data = mergedRecordDataLocked()
        data.records.removeAll { ids.contains($0.id) }
        for id in ids
        where !data.deletedRecordIDs.contains(id) {
            data.deletedRecordIDs.append(id)
        }
        data.updatedAt = Date()
        writeRecordData(data)
    }

    static func deleteRecord(id: UUID) {
        deleteRecords(ids: [id])
    }

    /// Undo of `deleteRecords`: the same records go back in
    /// and their deleted markers are removed.
    static func restoreRecords(_ records: [PomodoroRecord]) {
        guard !records.isEmpty else { return }
        recordsLock.lock()
        defer { recordsLock.unlock() }
        var data = mergedRecordDataLocked()
        let ids = Set(records.map(\.id))
        data.deletedRecordIDs.removeAll { ids.contains($0) }
        var known = Set(data.records.map(\.id))
        for record in records where !known.contains(record.id) {
            data.records.append(record.normalized)
            known.insert(record.id)
        }
        data.records.sort {
            if $0.endedAt != $1.endedAt {
                return $0.endedAt > $1.endedAt
            }
            return $0.startedAt > $1.startedAt
        }
        data.updatedAt = Date()
        writeRecordData(data)
    }

    static func restoreRecord(_ record: PomodoroRecord) {
        restoreRecords([record])
    }

    /// Backup restore with 置換: the imported records become
    /// the whole list. IDs that were here and are not in the
    /// import stay deleted, so a stale shared copy cannot
    /// resurrect them after the restore.
    static func replaceRecords(_ imported: [PomodoroRecord]) {
        recordsLock.lock()
        defer { recordsLock.unlock() }
        let current = mergedRecordDataLocked()
        var seen = Set<UUID>()
        let records = imported.map(\.normalized).filter {
            seen.insert($0.id).inserted
        }
        let importedIDs = Set(records.map(\.id))
        var deleted = Set(current.deletedRecordIDs)
            .union(current.records.map(\.id))
            .subtracting(importedIDs)
        deleted.subtract(importedIDs)
        writeRecordData(RecordStoreData(
            records: records.sorted {
                if $0.endedAt != $1.endedAt {
                    return $0.endedAt > $1.endedAt
                }
                return $0.startedAt > $1.startedAt
            },
            deletedRecordIDs: Array(deleted),
            updatedAt: Date()))
    }

    /// Backup restore with 統合: imported records are added;
    /// a same-ID conflict keeps the current record unless
    /// `overwriteConflicts`. Importing a record the user had
    /// deleted brings it back, as an explicit restore should.
    static func mergeRecords(
        _ imported: [PomodoroRecord],
        overwriteConflicts: Bool
    ) {
        recordsLock.lock()
        defer { recordsLock.unlock() }
        var data = mergedRecordDataLocked()
        let importedIDs = Set(imported.map(\.id))
        data.deletedRecordIDs.removeAll {
            importedIDs.contains($0)
        }
        for record in imported {
            let record = record.normalized
            if let index = data.records.firstIndex(
                where: { $0.id == record.id }) {
                if overwriteConflicts {
                    data.records[index] = record
                }
            } else {
                data.records.append(record)
            }
        }
        data.records.sort {
            if $0.endedAt != $1.endedAt {
                return $0.endedAt > $1.endedAt
            }
            return $0.startedAt > $1.startedAt
        }
        data.updatedAt = Date()
        writeRecordData(data)
    }

    /// Loads the state and persists a finished phase as awaiting the
    /// user's next choice.
    @discardableResult
    static func loadEffectiveState(at date: Date = Date()) -> PomodoroState {
        loadEffectiveState(
            stored: loadState(), settings: loadSettings(),
            at: date)
    }

    /// Same as `loadEffectiveState(at:)`, reusing the
    /// state/settings the caller already loaded instead
    /// of decoding both copies again.
    @discardableResult
    static func loadEffectiveState(
        stored: PomodoroState,
        settings: PomodoroSettings,
        at date: Date = Date()
    ) -> PomodoroState {
        let transition = stored.effectiveWithRecords(
            at: date, settings: settings)
        let effective = transition.state
        if effective != stored {
            // Record every auto-started step that elapsed,
            // each with its own start/end, before persisting
            // the rolled-over state. IDs are stable, so a
            // second entrance replaying this adds nothing.
            appendRecords(transition.records)
            // If a newer state (for example a widget start)
            // won the race, saveState returns that instead
            // of the finished phase.
            return saveState(effective)
        }
        return effective
    }

    /// Applies a widget/app action string and returns the new state.
    /// Unless `synchronize` is off (the coordinator's awaited
    /// variant reconciles right after), the result is pushed
    /// to every surface through the one coordinator, whichever
    /// entrance the action came from.
    @discardableResult
    static func perform(action: String, at date: Date = Date(),
                        synchronize: Bool = true) -> PomodoroState {
        let settings = loadSettings()
        var state = loadEffectiveState(at: date)
        let before = state
        // Starting the next step or ending finishes the
        // current step at this moment, including any
        // awaiting-choice waiting time. Other actions
        // (pause/resume) keep the same step open.
        let finishesStep =
            (action == "startFocus"
                && state.phase == .awaitingFocus)
            || (action == "startBreak"
                && state.phase == .awaitingBreak)
            || (action == "end" && state.phase != .idle)
        if finishesStep, let record = state.finishedRecord(at: date) {
            appendRecords([record])
        }
        switch action {
        case "startFocus":
            if state.phase == .idle || state.phase == .awaitingFocus {
                state.startFocus(settings: settings, at: date)
            }
        case "startBreak":
            if state.phase == .awaitingBreak {
                state.startBreak(settings: settings, at: date)
            }
        case "pause":
            state.pause(at: date)
        case "resume":
            state.resume(at: date)
        case "togglePause":
            if state.isPaused {
                state.resume(at: date)
            } else {
                state.pause(at: date)
            }
        case "end":
            state.end(at: date)
        default:
            break
        }
        let result = saveState(state)
        PomodoroDiagnostic.record(
            "操作 \(action) 前=\(PomodoroDiagnostic.summary(before))"
            + " 後=\(PomodoroDiagnostic.summary(result))"
            + (result.updatedAt > state.updatedAt ? " 保存済みの新しい状態を採用" : ""))
        #if os(iOS)
        if synchronize {
            PomodoroSyncCoordinator.reconcile(
                source: "操作経由", forceSync: true)
        }
        #endif
        _ = synchronize
        return result
    }

    static func formatRemaining(_ seconds: Int) -> String {
        let value = max(0, seconds)
        return String(format: "%d:%02d", value / 60, value % 60)
    }

    /// Identifier of the single phase-end notification.
    /// The notification list / clear-all code keeps this
    /// one so a running timer still announces its end.
    static let phaseEndNotificationID = "pomodoro.phaseEnd"

    #if os(iOS)
    /// Signature of the phase-end announcement last
    /// reserved by this process, so the coordinator can
    /// re-run the reservation on every reconciliation
    /// (settings change, notification master change,
    /// foreground return) without deleting and re-adding
    /// the same reservation every second. A changed
    /// signature cancels the previous reservation first,
    /// whichever kind it was, so the four announcement
    /// kinds never stack.
    private static var lastEndAlertSignature: String?
    private static var endAlertGeneration = 0
    private static let endAlertLock = NSLock()
    /// The AlarmKit alarm last reserved, and when it
    /// fires, kept in the App Group (mirrored locally)
    /// so a pause or end from the widget extension can
    /// cancel an alarm the app reserved, and the other
    /// way round. An alarm whose time has passed is
    /// alerting (or already stopped by the user) and is
    /// never cancelled by a later reconciliation: only
    /// the user stops it. Each phase end gets its own
    /// alarm ID, so an auto-started next phase can reserve
    /// its alarm without cancelling the one still ringing.
    private static let scheduledEndAlarmKey =
        "pomodoro.endAlarm.v1"

    private static var endAlarmStores: [UserDefaults] {
        var stores: [UserDefaults] = []
        if Bundle.main.bundleURL.pathExtension != "appex" {
            stores.append(.standard)
        }
        if let shared = PhoneWidgetAppGroup.defaults {
            stores.append(shared)
        }
        return stores
    }

    private static func loadScheduledEndAlarms()
        -> [(id: UUID, date: Date)] {
        for store in endAlarmStores {
            guard let raw = store.string(
                forKey: scheduledEndAlarmKey) else { continue }
            return raw.split(separator: ";").compactMap { entry in
                let parts = entry.split(separator: "|")
                guard parts.count == 2,
                      let id = UUID(
                        uuidString: String(parts[0])),
                      let seconds = TimeInterval(parts[1])
                else { return nil }
                return (id, Date(timeIntervalSince1970: seconds))
            }
        }
        return []
    }

    private static func saveScheduledEndAlarms(
        _ alarms: [(id: UUID, date: Date)]
    ) {
        for store in endAlarmStores {
            if alarms.isEmpty {
                store.removeObject(forKey: scheduledEndAlarmKey)
            } else {
                store.set(
                    alarms.map {
                        "\($0.id.uuidString)|\($0.date.timeIntervalSince1970)"
                    }.joined(separator: ";"),
                    forKey: scheduledEndAlarmKey)
            }
        }
    }

    private static func endAlarmID(
        phase: PomodoroPhase, endsAt: Date
    ) -> UUID {
        let seconds = UInt64(
            max(0, Int64(endsAt.timeIntervalSince1970)))
        let phaseBits: UInt64 = phase == .focus ? 1 : 2
        let tail = (phaseBits << 40) | (seconds & 0xFF_FFFF_FFFF)
        return UUID(uuidString: String(
            format: "00000000-0000-4000-8000-%012llx", tail))!
    }
    #endif

    /// Reserves (or cancels) the single phase-end
    /// announcement for the current phase, in whichever
    /// kind the settings choose for that phase end:
    /// nothing, sound only (played by the app itself, so
    /// nothing is reserved here), a normal notification
    /// with the chosen sound, or an AlarmKit alarm that
    /// rings even in silent mode. This is the one
    /// reservation path: start, pause, resume, end,
    /// auto-start, settings and preset changes, the
    /// notification master switch and widget / Watch /
    /// shortcut entrances all funnel through the
    /// coordinator into here. The widget extension calls
    /// this too, so starting from the widget does not
    /// depend on the app being opened before the phase
    /// ends; an alarm that could not be reserved from
    /// the extension (for example before authorization)
    /// is retried on the next reconciliation instead of
    /// falling back to a normal notification.
    static func schedulePhaseEndAlert(for state: PomodoroState) {
        #if os(iOS)
        let settings = loadSettings()
        // The one notification master switch, the same
        // value remaining-item notifications and reminders
        // read. Never set counts as on, as before. It
        // governs the sound-only and normal-notification
        // kinds; the alarm kind rings even when it is off.
        let masterEnabled =
            NotificationMasterStore.currentValue() ?? true
        let hidesContent =
            AppLockStore.surfaceConfig().hidesNotificationContent

        // The current phase end, plus the next phase end
        // when auto-start will roll into it: reserving
        // only the current one would leave the next
        // phase's end silent whenever no entrance
        // reconciles in between (the app stopped, the
        // alarm only stopped, the notification ignored).
        // Sound-only cannot be pre-reserved either way;
        // it rings from the app process at each end.
        struct Announcement {
            var phase: PomodoroPhase
            var endsAt: Date
            var alert: PomodoroEndAlertSettings
            var isNext: Bool
        }
        var announcements: [Announcement] = []
        if state.phase.isRunningPhase, !state.isPaused,
           let endsAt = state.endsAt, endsAt > Date() {
            announcements.append(Announcement(
                phase: state.phase, endsAt: endsAt,
                alert: settings.endAlert(for: state.phase),
                isNext: false))
            let autoStarts = state.phase == .focus
                ? settings.autoStartBreakAfterFocus
                : settings.autoStartFocusAfterBreak
            if autoStarts {
                let nextPhase: PomodoroPhase
                let nextMinutes: Int
                if state.phase == .focus {
                    let completed =
                        state.completedFocusCount + 1
                    let isLong = completed > 0
                        && completed
                            % settings.longBreakEvery == 0
                    nextPhase = isLong ? .longBreak : .breakTime
                    nextMinutes = isLong
                        ? settings.longBreakMinutes
                        : settings.breakMinutes
                } else {
                    nextPhase = .focus
                    nextMinutes = settings.focusMinutes
                }
                announcements.append(Announcement(
                    phase: nextPhase,
                    endsAt: endsAt.addingTimeInterval(
                        TimeInterval(nextMinutes * 60)),
                    alert: settings.endAlert(for: nextPhase),
                    isNext: true))
            }
        }

        let signature = ([
            state.phase.rawValue,
            masterEnabled ? "masterOn" : "masterOff",
            hidesContent ? "hidden" : "shown",
            settings.autoStartBreakAfterFocus ? "ab" : "-",
            settings.autoStartFocusAfterBreak ? "af" : "-",
        ] + announcements.map {
            "\($0.phase.rawValue)@\(Int64($0.endsAt.timeIntervalSince1970))"
                + ":\($0.alert.mode.rawValue)"
                + ":\($0.alert.sound.rawValue)"
                + ($0.isNext ? ":next" : "")
        }).joined(separator: "|")

        endAlertLock.lock()
        if signature == lastEndAlertSignature {
            endAlertLock.unlock()
            return
        }
        endAlertGeneration += 1
        let generation = endAlertGeneration
        let previousAlarms = loadScheduledEndAlarms()
        // Optimistic for the kinds that reserve
        // synchronously; an alarm that fails to reserve
        // clears this again so it is retried.
        lastEndAlertSignature = signature
        endAlertLock.unlock()

        let desiredAlarmIDs = Set(announcements
            .filter { $0.alert.mode == .alarm }
            .map { endAlarmID(phase: $0.phase, endsAt: $0.endsAt) })
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(
            withIdentifiers: [
                phaseEndNotificationID,
                phaseEndNotificationID + ".next",
            ])
        if #available(iOS 26.0, *) {
            for previous in previousAlarms
            where previous.date > Date()
                && !desiredAlarmIDs.contains(previous.id) {
                // Not fired yet and no longer wanted. An
                // alarm whose time has passed is left for
                // the user to stop, and one still wanted
                // (the pre-reserved next phase, now
                // current) is kept as it stands.
                AnnouncementAlarmScheduler.cancel(id: previous.id)
            }
        }
        saveScheduledEndAlarms(previousAlarms.filter {
            desiredAlarmIDs.contains($0.id) && $0.date > Date()
        })

        for announcement in announcements {
            switch announcement.alert.mode {
            case .none, .soundOnly:
                // Nothing to reserve. Sound-only is played
                // by the app process at the phase end
                // while it is alive; if the app has been
                // stopped, nothing rings and no
                // notification is substituted.
                continue
            case .notification:
                guard masterEnabled else { continue }
                let content = UNMutableNotificationContent()
                // Face ID lock, 内容を隠す: generic text only.
                if hidesContent {
                    content.title = "毎日ちょっとずつ"
                    content.body = "お知らせがあります"
                } else {
                    content.title = "ポモドーロ"
                    if announcement.phase == .focus {
                        content.body =
                            settings.autoStartBreakAfterFocus
                            ? "集中が終わりました。休憩を始めます。"
                            : "集中が終わりました。休憩する？"
                    } else {
                        content.body =
                            settings.autoStartFocusAfterBreak
                            ? "休憩が終わりました。集中を始めます。"
                            : "休憩が終わりました。始める？"
                    }
                }
                content.sound =
                    announcement.alert.sound.notificationSound
                content.categoryIdentifier = "pomodoro.phaseEnd"
                content.userInfo = ["kind": "pomodoro"]
                let components = Calendar.current.dateComponents(
                    [.year, .month, .day, .hour, .minute, .second],
                    from: announcement.endsAt)
                let trigger = UNCalendarNotificationTrigger(
                    dateMatching: components, repeats: false)
                let request = UNNotificationRequest(
                    identifier: announcement.isNext
                        ? phaseEndNotificationID + ".next"
                        : phaseEndNotificationID,
                    content: content, trigger: trigger)
                Task { await NotificationBudget.add(request) }
            case .alarm:
                // Rings even when the notification master
                // switch is off. Without AlarmKit (before
                // iOS 26) or without authorization nothing
                // is reserved and no normal notification
                // is substituted; the settings screen
                // says so.
                guard #available(iOS 26.0, *) else {
                    PomodoroDiagnostic.record(
                        "終了アラーム予約不可 iOS26未満")
                    clearEndAlertSignature(
                        generation: generation)
                    continue
                }
                let alarmID = endAlarmID(
                    phase: announcement.phase,
                    endsAt: announcement.endsAt)
                if previousAlarms.contains(
                    where: { $0.id == alarmID }) {
                    // Already reserved (pre-reserved as
                    // the next phase, or by another
                    // process): keep it as it stands.
                    continue
                }
                let title = hidesContent
                    ? "毎日ちょっとずつ"
                    : (announcement.phase == .focus
                        ? "集中が終わりました"
                        : "休憩が終わりました")
                let sound = announcement.alert.sound
                let endsAt = announcement.endsAt
                Task {
                    let scheduled = await scheduleEndAlarm(
                        id: alarmID, at: endsAt,
                        title: title, sound: sound)
                    endAlertLock.lock()
                    let isCurrent =
                        generation == endAlertGeneration
                    if scheduled, isCurrent {
                        var alarms = loadScheduledEndAlarms()
                        if !alarms.contains(
                            where: { $0.id == alarmID }) {
                            alarms.append((alarmID, endsAt))
                            saveScheduledEndAlarms(alarms)
                        }
                    } else if !scheduled, isCurrent {
                        // Retry on the next reconciliation
                        // (for example after authorization
                        // is granted in the app).
                        lastEndAlertSignature = nil
                    }
                    endAlertLock.unlock()
                    if scheduled, !isCurrent,
                       endsAt > Date() {
                        // Superseded while reserving.
                        AnnouncementAlarmScheduler.cancel(
                            id: alarmID)
                    }
                }
            }
        }
        #endif
    }

    #if os(iOS)
    private static func clearEndAlertSignature(
        generation: Int
    ) {
        endAlertLock.lock()
        if generation == endAlertGeneration {
            lastEndAlertSignature = nil
        }
        endAlertLock.unlock()
    }

    /// Reserves the AlarmKit alarm through the shared
    /// announcement path (the same one the time signals
    /// use), recording the outcome for diagnostics.
    @available(iOS 26.0, *)
    private static func scheduleEndAlarm(
        id: UUID, at endsAt: Date,
        title: String, sound: PomodoroEndSound
    ) async -> Bool {
        let scheduled = await AnnouncementAlarmScheduler.schedule(
            id: id, at: endsAt, title: title, sound: sound)
        PomodoroDiagnostic.record(
            scheduled ? "終了アラーム予約" : "終了アラーム未許可")
        return scheduled
    }

    /// Asks for AlarmKit authorization from the settings
    /// screen when the alarm kind is chosen.
    @discardableResult
    static func requestEndAlarmAuthorization() async -> Bool {
        await AnnouncementAlarmScheduler.requestAuthorization()
    }

    /// Whether the alarm kind can currently ring, for
    /// the settings note. Nil before iOS 26.
    static var endAlarmAuthorizationGranted: Bool? {
        AnnouncementAlarmScheduler.authorizationGranted
    }
    #endif
}

