import PhotosUI
import SwiftUI
import UIKit

// MARK: - Tag kind

/// Whether a tag holds sites (normal) or recurring tasks (task).
enum TagKind: String, Codable, CaseIterable, Equatable {
    case normal
    case task

    var label: String {
        switch self {
        case .normal: return "通常"
        case .task: return "タスク"
        }
    }
}


// MARK: - Task photo store

/// Compressed copies of photos attached to task definitions. The
/// originals in the photo library are never modified. Files live in
/// the app container under Application Support/TaskPhotos and are
/// named with a fresh UUID on every change, so a changed photo never
/// shows a stale cached image. Files no definition references any
/// more (photo removed or changed, task or tag deleted, backup
/// replaced) are pruned by the store after each save.
enum TaskPhotoStore {
    private static let cache = NSCache<NSString, UIImage>()
    /// Files just written by the editor or an import, not yet
    /// referenced by a saved definition. Pruning skips these so a
    /// save that happens between writing the file and upserting the
    /// definition cannot delete the new photo. Protection is
    /// in-memory only: an orphan left by a killed app is pruned on
    /// the next launch.
    private static var protectedNames: Set<String> = []
    private static let protectedLock = NSLock()

    private static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask)[0]
        return base.appendingPathComponent("TaskPhotos", isDirectory: true)
    }

    private static func fileURL(_ fileName: String) -> URL {
        directory.appendingPathComponent(fileName)
    }

    /// Shrinks a picked photo to at most 1200pt on the long side and
    /// re-encodes it as JPEG, so a task photo stays small.
    static func compressedData(from data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        return compressedData(from: image)
    }

    static func compressedData(from image: UIImage) -> Data? {
        let maxSide: CGFloat = 1200
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }
        let scale = min(1, maxSide / longest)
        let target = CGSize(width: max(1, image.size.width * scale),
                            height: max(1, image.size.height * scale))
        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.72)
    }

    /// Saves compressed photo data under a new file name and returns
    /// that name, or nil when the data is not a readable image or the
    /// file could not be written.
    static func save(data: Data) -> String? {
        guard let compressed = compressedData(from: data) else { return nil }
        let fileName = "\(UUID().uuidString).jpg"
        do {
            try FileManager.default.createDirectory(at: directory,
                                                    withIntermediateDirectories: true)
            try compressed.write(to: fileURL(fileName), options: .atomic)
            protectedLock.lock()
            protectedNames.insert(fileName)
            protectedLock.unlock()
            return fileName
        } catch {
            return nil
        }
    }

    static func loadData(fileName: String?) -> Data? {
        guard let fileName, !fileName.isEmpty else { return nil }
        return try? Data(contentsOf: fileURL(fileName))
    }

    static func loadImage(fileName: String?) -> UIImage? {
        guard let fileName, !fileName.isEmpty else { return nil }
        if let cached = cache.object(forKey: fileName as NSString) {
            return cached
        }
        guard let data = loadData(fileName: fileName),
              let image = UIImage(data: data) else { return nil }
        cache.setObject(image, forKey: fileName as NSString)
        return image
    }

    /// Deletes every stored photo file that no task definition
    /// references, so removed photos and deleted tasks do not leave
    /// files behind.
    static func pruneUnreferenced(referenced: Set<String>) {
        protectedLock.lock()
        protectedNames.subtract(referenced)
        let keep = referenced.union(protectedNames)
        protectedLock.unlock()
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where !keep.contains(file.lastPathComponent) {
            cache.removeObject(forKey: file.lastPathComponent as NSString)
            try? FileManager.default.removeItem(at: file)
        }
    }
}

/// A task photo shown at a fixed size, cropped to fill.
struct TaskPhotoView: View {
    let fileName: String?
    /// Nil stretches to the available width.
    var width: CGFloat?
    var height: CGFloat
    var cornerRadius: CGFloat = 10

    var body: some View {
        if let image = TaskPhotoStore.loadImage(fileName: fileName) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .frame(maxWidth: width == nil ? .infinity : nil)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
                .accessibilityLabel("タスクの写真")
        }
    }
}

// MARK: - Day boundary

/// The logical day used by tasks. A logical day starts at
/// `dayBoundaryMinutes` after midnight instead of at 0:00, so with a
/// boundary of 4:00, 2026-12-23 02:00 still belongs to the logical day
/// whose calendar date is 2026-12-22.
///
/// A scheduled day (`scheduledDay`) is always stored as the calendar date
/// of the logical day, normalised with `Calendar.startOfDay`.
struct DayBoundary: Equatable {
    static let defaultsKey = "pocketLink.dayBoundaryMinutes"

    /// Minutes after midnight at which the logical day rolls over (0...1439).
    let minutes: Int

    /// With no argument, reads the stored boundary (default 0).
    init(minutes: Int? = nil) {
        let value = minutes ?? UserDefaults.standard.integer(forKey: Self.defaultsKey)
        self.minutes = Self.normalised(value)
    }

    static func normalised(_ value: Int) -> Int {
        ((value % 1440) + 1440) % 1440
    }

    static var currentMinutes: Int {
        normalised(UserDefaults.standard.integer(forKey: defaultsKey))
    }

    static var current: DayBoundary { DayBoundary(minutes: currentMinutes) }

    /// Calendar date (start of day) of the logical day containing `date`.
    func logicalDate(for date: Date) -> Date {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        let minuteOfDay = calendar.component(.hour, from: date) * 60
            + calendar.component(.minute, from: date)
        if minuteOfDay < minutes {
            return calendar.date(byAdding: .day, value: -1, to: start) ?? start
        }
        return start
    }

    /// Same as `logicalDate(for:)`.
    func logicalDay(for date: Date) -> Date { logicalDate(for: date) }

    /// Weekday of the logical day containing `date` (1 = Sunday ... 7 = Saturday).
    func weekday(for date: Date) -> Int {
        Calendar.current.component(.weekday, from: logicalDate(for: date))
    }

    /// The real moment a logical day begins.
    func actualStart(ofLogicalDay scheduledDay: Date) -> Date {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: scheduledDay)
        return calendar.date(byAdding: .minute, value: minutes, to: start) ?? start
    }

    func isSameLogicalDay(_ lhs: Date, _ rhs: Date) -> Bool {
        logicalDate(for: lhs) == logicalDate(for: rhs)
    }

    /// The real moment notifications for a scheduled day begin.
    /// A time before the day boundary falls inside the logical day only on
    /// the next calendar day (e.g. boundary 4:00, time 2:00 -> next day 2:00).
    func notificationStart(scheduledDay: Date, hour: Int, minute: Int) -> Date {
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: scheduledDay)
        if hour * 60 + minute < minutes {
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? day
        }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
    }

    // Convenience wrappers using the stored boundary.
    static func logicalDate(for date: Date) -> Date { current.logicalDate(for: date) }
    static func logicalDay(for date: Date) -> Date { current.logicalDay(for: date) }
    static func weekday(for date: Date) -> Int { current.weekday(for: date) }
    static func actualStart(ofLogicalDay scheduledDay: Date) -> Date {
        current.actualStart(ofLogicalDay: scheduledDay)
    }
    static func isSameLogicalDay(_ lhs: Date, _ rhs: Date) -> Bool {
        current.isSameLogicalDay(lhs, rhs)
    }
    static func notificationStart(scheduledDay: Date, hour: Int, minute: Int) -> Date {
        current.notificationStart(scheduledDay: scheduledDay, hour: hour, minute: minute)
    }
}

// MARK: - Repeat kind

enum TaskRepeatKind: String, Codable, CaseIterable, Identifiable, Equatable {
    case once
    case daily
    case normalDays
    case restDays
    case weekdays
    case weekends
    case weekly
    case monthly
    case everyDays
    case everyWeeks

    var id: String { rawValue }

    var label: String {
        switch self {
        case .once: return "1回だけ"
        case .daily: return "毎日"
        case .normalDays: return "通常の日"
        case .restDays: return "休みの日"
        case .weekdays: return "平日（月〜金）"
        case .weekends: return "土日"
        case .weekly: return "曜日指定"
        case .monthly: return "毎月"
        case .everyDays: return "○日ごと"
        case .everyWeeks: return "○週間ごと"
        }
    }
}

/// Japanese weekday label for a Calendar weekday value (1 = Sunday).
func taskWeekdayLabel(_ weekday: Int) -> String {
    let labels = ["日", "月", "火", "水", "木", "金", "土"]
    guard (1...7).contains(weekday) else { return "" }
    return labels[weekday - 1]
}

// MARK: - Models

struct TaskDefinition: Identifiable, Codable, Equatable {
    var id: UUID
    var tag: String
    var text: String
    var memo: String
    /// Notification start time within the logical day.
    var hour: Int
    var minute: Int
    var repeatKind: TaskRepeatKind
    /// Calendar weekday values (1 = Sunday ... 7 = Saturday) for `.weekly`.
    var weekdays: [Int]
    /// Day of month for `.monthly` (clamped to the last day of short months).
    var monthDay: Int
    /// Interval for `.everyDays` / `.everyWeeks`.
    var intervalValue: Int
    /// First scheduled day (start of day). Also the anchor for intervals.
    var startDay: Date
    /// Last scheduled day, inclusive. Nil means no end.
    var endDay: Date?
    /// When false, no new occurrences are generated; existing pending
    /// occurrences are kept.
    var isEnabled: Bool
    var createdAt: Date
    /// Optional estimate in minutes, counted from the actual start tap.
    var estimateMinutes: Int?
    /// Previous actual duration in seconds. Never changes the estimate.
    var lastActualSeconds: Int?
    /// When true (the default, including definitions saved before this
    /// setting existed), a scheduled occurrence is not created while an
    /// earlier occurrence from the same repeat definition is still pending.
    var skipNextIfPendingExists: Bool?
    /// For a one-off remaining task created by pausing, the repeat
    /// definition it came from. Nil for ordinary definitions.
    var originDefinitionID: UUID?
    /// Scheduled days whose occurrence creation was skipped because a
    /// pending occurrence remained. Kept so skipped days are not
    /// backfilled after that pending occurrence is finished.
    var skippedScheduledDays: [Date]?
    /// File name of the attached photo in TaskPhotoStore, if any.
    /// Optional so definitions saved before photos existed (and old
    /// backups) decode as having no photo. The photo belongs to the
    /// definition, so every occurrence of a repeating task shows it.
    var photoFileName: String?

    init(id: UUID = UUID(),
         tag: String,
         text: String,
         memo: String = "",
         hour: Int = 9,
         minute: Int = 0,
         repeatKind: TaskRepeatKind = .once,
         weekdays: [Int] = [],
         monthDay: Int = 1,
         intervalValue: Int = 1,
         startDay: Date = Date(),
         endDay: Date? = nil,
         isEnabled: Bool = true,
         createdAt: Date = Date(),
         estimateMinutes: Int? = nil,
         lastActualSeconds: Int? = nil,
         skipNextIfPendingExists: Bool? = true,
         originDefinitionID: UUID? = nil,
         skippedScheduledDays: [Date]? = nil,
         photoFileName: String? = nil) {
        self.id = id
        self.tag = tag
        self.text = text
        self.memo = memo
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
        self.repeatKind = repeatKind
        self.weekdays = Array(Set(weekdays.filter { (1...7).contains($0) })).sorted()
        self.monthDay = min(max(monthDay, 1), 31)
        self.intervalValue = max(intervalValue, 1)
        self.startDay = Calendar.current.startOfDay(for: startDay)
        self.endDay = endDay.map { Calendar.current.startOfDay(for: $0) }
        self.isEnabled = isEnabled
        self.createdAt = createdAt
        self.estimateMinutes = estimateMinutes.map { min(max($0, 0), 1440) }
        self.lastActualSeconds = lastActualSeconds
        self.skipNextIfPendingExists = skipNextIfPendingExists
        self.originDefinitionID = originDefinitionID
        self.skippedScheduledDays = skippedScheduledDays?.map {
            Calendar.current.startOfDay(for: $0)
        }
        self.photoFileName = photoFileName
    }

    /// Existing definitions without the stored setting default to on.
    var skipsNextIfPendingExists: Bool { skipNextIfPendingExists ?? true }

    /// The repeat definition this task belongs to: itself, or the origin
    /// for a remaining task created by pausing.
    var repeatOriginID: UUID { originDefinitionID ?? id }

    var timeText: String { String(format: "%d:%02d", hour, minute) }

    var repeatText: String {
        switch repeatKind {
        case .once:
            return "1回だけ"
        case .daily:
            return "毎日"
        case .normalDays:
            return "通常の日"
        case .restDays:
            return "休みの日"
        case .weekdays:
            return "平日"
        case .weekends:
            return "土日"
        case .weekly:
            let names = weekdays.sorted().map(taskWeekdayLabel).joined(separator: "・")
            return names.isEmpty ? "曜日指定" : names
        case .monthly:
            return "毎月\(monthDay)日"
        case .everyDays:
            return "\(intervalValue)日ごと"
        case .everyWeeks:
            return "\(intervalValue)週間ごと"
        }
    }

    var summaryText: String {
        var text = "\(repeatText) \(timeText)"
        if let estimateMinutes { text += "・目安\(estimateMinutes)分" }
        if !isEnabled { text += "（停止中）" }
        return text
    }

    var timingSummaryText: String? {
        var parts: [String] = []
        if let estimateMinutes { parts.append("目安\(estimateMinutes)分") }
        if let lastActualSeconds { parts.append("前回\(actualDurationText(lastActualSeconds))") }
        return parts.isEmpty ? nil : parts.joined(separator: "・")
    }
}

enum TaskOccurrenceStatus: String, Codable, Equatable {
    case pending
    case completed
    case skipped
    case deleted
}

struct TaskOccurrence: Identifiable, Codable, Equatable {
    var id: UUID
    var definitionID: UUID
    /// Logical day this occurrence is for (start of day).
    var scheduledDay: Date
    var status: TaskOccurrenceStatus
    /// Memo added for this occurrence only.
    var extraMemo: String
    var completedAt: Date?
    var skippedAt: Date?
    /// When the user pressed start for this occurrence.
    var startedAt: Date?
    /// Actual duration in seconds for this occurrence, when completed
    /// after a start tap.
    var actualSeconds: Int?

    init(id: UUID = UUID(),
         definitionID: UUID,
         scheduledDay: Date,
         status: TaskOccurrenceStatus = .pending,
         extraMemo: String = "",
         completedAt: Date? = nil,
         skippedAt: Date? = nil,
         startedAt: Date? = nil,
         actualSeconds: Int? = nil) {
        self.id = id
        self.definitionID = definitionID
        self.scheduledDay = Calendar.current.startOfDay(for: scheduledDay)
        self.status = status
        self.extraMemo = extraMemo
        self.completedAt = completedAt
        self.skippedAt = skippedAt
        self.startedAt = startedAt
        self.actualSeconds = actualSeconds
    }

    /// When it was completed or skipped, if it was.
    var operatedAt: Date? { completedAt ?? skippedAt }
}

struct TaskCardData: Identifiable, Equatable {
    var occurrence: TaskOccurrence
    var definition: TaskDefinition

    var id: UUID { occurrence.id }
    var isPending: Bool { occurrence.status == .pending }
    var isCompleted: Bool { occurrence.status == .completed }
    var isSkipped: Bool { occurrence.status == .skipped }

    /// Definition memo plus this occurrence's extra memo.
    var displayMemo: String {
        [definition.memo, occurrence.extraMemo]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

/// A reusable set of task settings the user saved from an existing
/// task (long-press menu). Picking a template in the add-task screen
/// fills in the tag, repeat, start time, estimate, memo and photo, so
/// only the task name needs changing. The template itself can be
/// edited and deleted from that same list.
struct TaskTemplate: Identifiable, Codable, Equatable {
    var id: UUID
    /// Name shown in the template list. Defaults to the task text.
    var name: String
    var tag: String
    /// Default task text filled in when the template is picked.
    var text: String
    var memo: String
    var hour: Int
    var minute: Int
    var repeatKind: TaskRepeatKind
    var weekdays: [Int]
    var monthDay: Int
    var intervalValue: Int
    var estimateMinutes: Int?
    var skipNextIfPendingExists: Bool?
    /// File name in TaskPhotoStore. A template saved from a task
    /// shares the task's photo file; pruning keeps files referenced
    /// by either a definition or a template.
    var photoFileName: String?
    var createdAt: Date

    init(id: UUID = UUID(),
         name: String,
         tag: String,
         text: String,
         memo: String = "",
         hour: Int = 9,
         minute: Int = 0,
         repeatKind: TaskRepeatKind = .once,
         weekdays: [Int] = [],
         monthDay: Int = 1,
         intervalValue: Int = 1,
         estimateMinutes: Int? = nil,
         skipNextIfPendingExists: Bool? = true,
         photoFileName: String? = nil,
         createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.tag = tag
        self.text = text
        self.memo = memo
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
        self.repeatKind = repeatKind
        self.weekdays = Array(Set(weekdays.filter { (1...7).contains($0) })).sorted()
        self.monthDay = min(max(monthDay, 1), 31)
        self.intervalValue = max(intervalValue, 1)
        self.estimateMinutes = estimateMinutes.map { min(max($0, 0), 1440) }
        self.skipNextIfPendingExists = skipNextIfPendingExists
        self.photoFileName = photoFileName
        self.createdAt = createdAt
    }

    init(name: String, from definition: TaskDefinition) {
        self.init(
            name: name,
            tag: definition.tag,
            text: definition.text,
            memo: definition.memo,
            hour: definition.hour,
            minute: definition.minute,
            repeatKind: definition.repeatKind,
            weekdays: definition.weekdays,
            monthDay: definition.monthDay,
            intervalValue: definition.intervalValue,
            estimateMinutes: definition.estimateMinutes,
            skipNextIfPendingExists: definition.skipNextIfPendingExists,
            photoFileName: definition.photoFileName
        )
    }

    var skipsNextIfPendingExists: Bool { skipNextIfPendingExists ?? true }

    var timeText: String { String(format: "%d:%02d", hour, minute) }

    var repeatText: String {
        switch repeatKind {
        case .once: return "1回だけ"
        case .daily: return "毎日"
        case .normalDays: return "通常の日"
        case .restDays: return "休みの日"
        case .weekdays: return "平日"
        case .weekends: return "土日"
        case .weekly:
            let names = weekdays.sorted().map(taskWeekdayLabel).joined(separator: "・")
            return names.isEmpty ? "曜日指定" : names
        case .monthly: return "毎月\(monthDay)日"
        case .everyDays: return "\(intervalValue)日ごと"
        case .everyWeeks: return "\(intervalValue)週間ごと"
        }
    }

    /// One-line summary for the template list, e.g. "仕事・平日 9:00・目安30分".
    var summaryText: String {
        var parts = [tag, "\(repeatText) \(timeText)"]
        if let estimateMinutes { parts.append("目安\(estimateMinutes)分") }
        return parts.filter { !$0.isEmpty }.joined(separator: "・")
    }
}

// MARK: - Store

@MainActor
final class TaskStore: ObservableObject {
    /// Only task tags are stored; a missing tag is `.normal`.
    @Published var tagKinds: [String: TagKind] = [:]
    @Published var definitions: [TaskDefinition] = []
    @Published var occurrences: [TaskOccurrence] = []
    @Published var templates: [TaskTemplate] = []
    @Published var dayBoundaryMinutes: Int = 0

    static let defaultsKey = "pocketLink.taskFeature.v1"

    private struct State: Codable {
        var tagKinds: [String: TagKind] = [:]
        var definitions: [TaskDefinition] = []
        var occurrences: [TaskOccurrence] = []
        /// Optional so state saved before templates existed decodes.
        var templates: [TaskTemplate]? = nil
    }

    init() {
        loadFromDefaults()
        generateOccurrences()
        prunePhotoFiles()
    }

    var dayBoundary: DayBoundary { DayBoundary(minutes: dayBoundaryMinutes) }

    // MARK: Persistence

    private func loadFromDefaults() {
        dayBoundaryMinutes = DayBoundary.currentMinutes
        let state = Self.loadState()
        tagKinds = state.tagKinds
        definitions = state.definitions
        occurrences = state.occurrences
        templates = state.templates ?? []
    }

    private func save() {
        Self.saveState(State(tagKinds: tagKinds, definitions: definitions,
                             occurrences: occurrences, templates: templates))
        prunePhotoFiles()
    }

    /// Removes photo files no definition or template references any
    /// more (photo changed or removed, task or tag deleted, backup
    /// replaced).
    private func prunePhotoFiles() {
        TaskPhotoStore.pruneUnreferenced(
            referenced: Set(definitions.compactMap(\.photoFileName))
                .union(templates.compactMap(\.photoFileName))
        )
    }

    private nonisolated static func loadState() -> State {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let state = try? JSONDecoder().decode(State.self, from: data) else {
            return State()
        }
        return state
    }

    private nonisolated static func saveState(_ state: State) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }

    /// Re-reads UserDefaults (e.g. after a notification action changed an
    /// occurrence while the app was in the background), then generates any
    /// occurrences that have become due.
    func reloadFromDefaults() {
        loadFromDefaults()
        generateOccurrences()
    }

    func setDayBoundaryMinutes(_ minutes: Int) {
        dayBoundaryMinutes = DayBoundary.normalised(minutes)
        UserDefaults.standard.set(dayBoundaryMinutes, forKey: DayBoundary.defaultsKey)
        generateOccurrences()
    }

    /// Applies a notification action directly to the stored state, without
    /// needing a live store. `action` is "start", "pause", "complete" or "skip".
    nonisolated static func applyNotificationAction(occurrenceID: UUID, action: String, at date: Date = Date()) -> Bool {
        var state = loadState()
        guard let index = state.occurrences.firstIndex(where: { $0.id == occurrenceID }),
              state.occurrences[index].status != .deleted else {
            return false
        }
        switch action.lowercased() {
        case "pause":
            guard state.occurrences[index].status == .pending,
                  state.occurrences[index].startedAt != nil else { return false }
            let paused = pauseInState(&state, occurrenceID: occurrenceID, at: date)
            if paused { saveState(state) }
            return paused
        case "start":
            guard state.occurrences[index].status == .pending else { return false }
            if let existing = state.occurrences[index].startedAt, existing <= date {
                return true
            }
            state.occurrences[index].startedAt = date
        case "complete", "completed", "done":
            guard state.occurrences[index].status == .pending else { return false }
            if let startedAt = state.occurrences[index].startedAt, date >= startedAt {
                let actual = Int(date.timeIntervalSince(startedAt))
                state.occurrences[index].actualSeconds = actual
                if let definitionIndex = state.definitions.firstIndex(where: {
                    $0.id == state.occurrences[index].definitionID
                }) {
                    state.definitions[definitionIndex].lastActualSeconds = actual
                }
            }
            state.occurrences[index].status = .completed
            state.occurrences[index].completedAt = date
            state.occurrences[index].skippedAt = nil
            state.occurrences[index].startedAt = nil
            if let definition = state.definitions.first(where: {
                $0.id == state.occurrences[index].definitionID
            }) {
                DoneHistoryStore.record(kind: .task, sourceID: occurrenceID,
                                        name: definition.text, at: date)
            }
        case "skip", "skipped":
            guard state.occurrences[index].status == .pending else { return false }
            state.occurrences[index].status = .skipped
            state.occurrences[index].skippedAt = date
            state.occurrences[index].completedAt = nil
            state.occurrences[index].startedAt = nil
            DoneHistoryStore.removeAll(kind: .task, sourceID: occurrenceID)
        default:
            return false
        }
        saveState(state)
        return true
    }

    enum ShortcutTaskAddResult: Equatable {
        case added(tag: String)
        case alreadyExists(tag: String)
    }

    /// Adds a one-off task for the logical today directly to the stored
    /// state, so a Shortcut / Siri intent works while the app is not
    /// running. The destination is the first task tag in category order;
    /// when no task tag exists, one is created the same way the app's
    /// default task tag is. Repeating the same add while an identical
    /// one-off task for today is still pending does not create a second
    /// copy, and the deterministic definition ID also keeps a retried
    /// intent from appending the task twice.
    nonisolated static func addShortcutTask(title: String, at date: Date = Date()) -> ShortcutTaskAddResult? {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        let defaults = UserDefaults.standard
        let categoriesKey = "pocketLink.categories.v1"
        var categories = defaults.stringArray(forKey: categoriesKey) ?? []
        if categories.isEmpty {
            categories = ["勉強", "ゲーム", "ナレッジ", "タスク"]
        }

        var state = loadState()
        var createdTag = false
        let tag: String
        if let existing = categories.first(where: { state.tagKinds[$0] == .task }) {
            tag = existing
        } else {
            var name = "タスク"
            if categories.contains(name) { name = "やること" }
            var suffix = 2
            while categories.contains(name) {
                name = "タスク\(suffix)"
                suffix += 1
            }
            tag = name
            categories.insert(name, at: 0)
            defaults.set(categories, forKey: categoriesKey)
            state.tagKinds[name] = .task
            defaults.set(true, forKey: "pocketLink.defaultTaskTagEnsured")
            // Keep the tag bar order in step: the new task tag goes
            // right after 「すべて」, matching the in-app default.
            let orderKey = "pocketLink.tagDisplayOrder"
            if let raw = defaults.string(forKey: orderKey),
               let data = raw.data(using: .utf8),
               var order = try? JSONDecoder().decode([String].self, from: data) {
                order.removeAll { $0 == name }
                let insertIndex = (order.firstIndex(of: "すべて") ?? -1) + 1
                order.insert(name, at: min(insertIndex, order.count))
                if let encoded = try? JSONEncoder().encode(order),
                   let text = String(data: encoded, encoding: .utf8) {
                    defaults.set(text, forKey: orderKey)
                }
            }
            createdTag = true
        }

        let calendar = Calendar.current
        let logicalToday = DayBoundary.current.logicalDate(for: date)
        let matching = state.definitions.filter { definition in
            definition.tag == tag
                && definition.text == text
                && definition.repeatKind == .once
                && calendar.startOfDay(for: definition.startDay) == logicalToday
        }
        let matchingIDs = Set(matching.map(\.id))
        let hasPendingToday = state.occurrences.contains { occurrence in
            matchingIDs.contains(occurrence.definitionID)
                && occurrence.status == .pending
                && calendar.startOfDay(for: occurrence.scheduledDay) == logicalToday
        }
        if hasPendingToday {
            if createdTag { saveState(state) }
            return .alreadyExists(tag: tag)
        }

        // A completed / skipped copy from earlier today does not block
        // adding the task again; the suffix keeps that new copy's ID
        // deterministic as well.
        var suffix = matching.count
        var definitionID = shortcutTaskID(tag: tag, text: text, day: logicalToday, suffix: suffix)
        while state.definitions.contains(where: { $0.id == definitionID }) {
            suffix += 1
            definitionID = shortcutTaskID(tag: tag, text: text, day: logicalToday, suffix: suffix)
        }
        let definition = TaskDefinition(
            id: definitionID,
            tag: tag,
            text: text,
            hour: 9,
            minute: 0,
            repeatKind: .once,
            startDay: logicalToday,
            endDay: logicalToday,
            createdAt: date
        )
        state.definitions.append(definition)
        state.occurrences.append(
            TaskOccurrence(definitionID: definitionID, scheduledDay: logicalToday)
        )
        saveState(state)
        return .added(tag: tag)
    }

    /// Stable UUID for a shortcut-added task, derived from its tag,
    /// title, logical day and copy number (FNV-1a, two seeds).
    private nonisolated static func shortcutTaskID(tag: String, text: String, day: Date, suffix: Int) -> UUID {
        let key = "\(tag)\u{1}\(text)\u{1}\(Int(day.timeIntervalSince1970))\u{1}\(suffix)"
        let bytes = Array(key.utf8)
        func hash(seed: UInt64, reversed: Bool) -> UInt64 {
            var value = seed
            for byte in (reversed ? Array(bytes.reversed()) : bytes) {
                value ^= UInt64(byte)
                value &*= 0x100000001b3
            }
            return value
        }
        let high = hash(seed: 0xcbf29ce484222325, reversed: false)
        let low = hash(seed: 0x84222325cbf29ce4, reversed: true)
        var uuidBytes: [UInt8] = []
        for value in [high, low] {
            for shift in stride(from: 56, through: 0, by: -8) {
                uuidBytes.append(UInt8((value >> UInt64(shift)) & 0xff))
            }
        }
        uuidBytes[6] = (uuidBytes[6] & 0x0f) | 0x50
        uuidBytes[8] = (uuidBytes[8] & 0x3f) | 0x80
        return UUID(uuid: (
            uuidBytes[0], uuidBytes[1], uuidBytes[2], uuidBytes[3],
            uuidBytes[4], uuidBytes[5], uuidBytes[6], uuidBytes[7],
            uuidBytes[8], uuidBytes[9], uuidBytes[10], uuidBytes[11],
            uuidBytes[12], uuidBytes[13], uuidBytes[14], uuidBytes[15]
        ))
    }

    // MARK: Backup

    func exportBackup() -> TaskBackup {
        // Photo files themselves are not in the definition, so the
        // compressed image data travels with the backup keyed by
        // definition ID.
        var photoData: [String: Data] = [:]
        for definition in definitions {
            if let data = TaskPhotoStore.loadData(fileName: definition.photoFileName) {
                photoData[definition.id.uuidString] = data
            }
        }
        var templatePhotoData: [String: Data] = [:]
        for template in templates {
            if let data = TaskPhotoStore.loadData(fileName: template.photoFileName) {
                templatePhotoData[template.id.uuidString] = data
            }
        }
        return TaskBackup(
            tagKinds: tagKinds,
            definitions: definitions,
            occurrences: occurrences,
            dayBoundaryMinutes: dayBoundaryMinutes,
            photoDataByDefinitionID: photoData.isEmpty ? nil : photoData,
            templates: templates.isEmpty ? nil : templates,
            templatePhotoDataByTemplateID: templatePhotoData.isEmpty ? nil : templatePhotoData
        )
    }

    /// Writes an imported photo to a fresh file and returns its name.
    /// Old backups carry no photo data, so their definitions simply
    /// end up with no photo.
    private func importedPhotoFileName(for definition: TaskDefinition,
                                       in backup: TaskBackup) -> String? {
        guard let data = backup.photoDataByDefinitionID?[definition.id.uuidString] else {
            return nil
        }
        return TaskPhotoStore.save(data: data)
    }

    private func importedPhotoFileName(for template: TaskTemplate,
                                       in backup: TaskBackup) -> String? {
        guard let data = backup.templatePhotoDataByTemplateID?[template.id.uuidString] else {
            return nil
        }
        return TaskPhotoStore.save(data: data)
    }

    /// Imports task definitions and occurrences. In add mode every
    /// imported definition is appended as a separate task (even when the
    /// same tag and text already exist), with fresh IDs so occurrences
    /// stay attached to the imported copy. In replace mode the imported
    /// state, including tag kinds and the day boundary, replaces the
    /// current one.
    func importBackup(_ backup: TaskBackup, replace: Bool) {
        if replace {
            tagKinds = backup.tagKinds
            definitions = backup.definitions.map { definition in
                var copy = definition
                copy.photoFileName = importedPhotoFileName(for: definition, in: backup)
                return copy
            }
            occurrences = backup.occurrences
            // Old backups carry no templates, so a replace import of
            // one leaves no templates, like its definitions.
            templates = (backup.templates ?? []).map { template in
                var copy = template
                copy.photoFileName = importedPhotoFileName(for: template, in: backup)
                return copy
            }
            for template in templates where !template.tag.isEmpty {
                tagKinds[template.tag] = .task
            }
            dayBoundaryMinutes = DayBoundary.normalised(backup.dayBoundaryMinutes)
            UserDefaults.standard.set(dayBoundaryMinutes, forKey: DayBoundary.defaultsKey)
        } else {
            var definitionIDMap: [UUID: UUID] = [:]
            for definition in backup.definitions {
                var copy = definition
                copy.id = UUID()
                definitionIDMap[definition.id] = copy.id
            }
            for definition in backup.definitions {
                var copy = definition
                copy.id = definitionIDMap[definition.id] ?? UUID()
                copy.originDefinitionID = definition.originDefinitionID.map {
                    definitionIDMap[$0] ?? $0
                }
                copy.photoFileName = importedPhotoFileName(for: definition, in: backup)
                definitions.append(copy)
                if !copy.tag.isEmpty {
                    tagKinds[copy.tag] = .task
                }
            }
            for occurrence in backup.occurrences {
                guard let definitionID = definitionIDMap[occurrence.definitionID] else { continue }
                var copy = occurrence
                copy.id = UUID()
                copy.definitionID = definitionID
                occurrences.append(copy)
            }
            for (tag, kind) in backup.tagKinds where kind == .task {
                tagKinds[tag] = .task
            }
            for template in backup.templates ?? [] {
                var copy = template
                copy.id = UUID()
                copy.photoFileName = importedPhotoFileName(for: template, in: backup)
                templates.append(copy)
                if !copy.tag.isEmpty {
                    tagKinds[copy.tag] = .task
                }
            }
        }
        save()
        generateOccurrences()
    }

    // MARK: Tag kinds

    func kind(for tag: String) -> TagKind {
        tagKinds[tag] ?? .normal
    }

    func isTaskTag(_ tag: String) -> Bool {
        kind(for: tag) == .task
    }

    func setKind(_ kind: TagKind, for tag: String) {
        let name = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if kind == .task {
            tagKinds[name] = .task
        } else {
            tagKinds.removeValue(forKey: name)
        }
        save()
    }

    func renameTag(_ old: String, to new: String) {
        let newName = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, old != newName else { return }
        if isTaskTag(old) || isTaskTag(newName) {
            tagKinds[newName] = .task
        }
        tagKinds.removeValue(forKey: old)
        for index in definitions.indices where definitions[index].tag == old {
            definitions[index].tag = newName
        }
        for index in templates.indices where templates[index].tag == old {
            templates[index].tag = newName
        }
        save()
    }

    /// Removes the tag kind together with its task definitions and their
    /// occurrences.
    func deleteTag(_ tag: String) {
        tagKinds.removeValue(forKey: tag)
        let removedIDs = Set(definitions.filter { $0.tag == tag }.map(\.id))
        definitions.removeAll { removedIDs.contains($0.id) }
        occurrences.removeAll { removedIDs.contains($0.definitionID) }
        save()
    }

    // MARK: Definitions

    func upsertDefinition(_ definition: TaskDefinition) {
        var definition = definition
        definition.tag = definition.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        definition.text = definition.text.trimmingCharacters(in: .whitespacesAndNewlines)
        definition.startDay = Calendar.current.startOfDay(for: definition.startDay)
        definition.endDay = definition.endDay.map { Calendar.current.startOfDay(for: $0) }
        definition.weekdays = Array(Set(definition.weekdays.filter { (1...7).contains($0) })).sorted()
        definition.monthDay = min(max(definition.monthDay, 1), 31)
        definition.intervalValue = max(definition.intervalValue, 1)
        definition.hour = min(max(definition.hour, 0), 23)
        definition.minute = min(max(definition.minute, 0), 59)
        definition.estimateMinutes = definition.estimateMinutes.map { min(max($0, 0), 1440) }
        if let index = definitions.firstIndex(where: { $0.id == definition.id }) {
            let old = definitions[index]
            if old.repeatKind != definition.repeatKind
                || old.weekdays != definition.weekdays
                || old.monthDay != definition.monthDay
                || old.intervalValue != definition.intervalValue
                || old.startDay != definition.startDay
                || old.endDay != definition.endDay {
                definition.skippedScheduledDays = nil
            }
            definitions[index] = definition
        } else {
            definitions.append(definition)
        }
        if !definition.tag.isEmpty {
            tagKinds[definition.tag] = .task
        }
        save()
        generateOccurrences()
    }

    func deleteDefinition(_ definition: TaskDefinition) {
        deleteDefinition(id: definition.id)
    }

    func deleteDefinition(id: UUID) {
        definitions.removeAll { $0.id == id }
        occurrences.removeAll { $0.definitionID == id }
        save()
    }

    // MARK: Templates

    /// Saves an existing task's settings as a template. The photo file
    /// is shared with the task; pruning keeps it while either side
    /// references it.
    func saveTemplate(from definition: TaskDefinition, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        templates.append(TaskTemplate(
            name: trimmed.isEmpty ? definition.text : trimmed,
            from: definition
        ))
        save()
    }

    func upsertTemplate(_ template: TaskTemplate) {
        var template = template
        template.name = template.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if template.name.isEmpty { template.name = template.text }
        template.tag = template.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        template.text = template.text.trimmingCharacters(in: .whitespacesAndNewlines)
        template.weekdays = Array(Set(template.weekdays.filter { (1...7).contains($0) })).sorted()
        template.monthDay = min(max(template.monthDay, 1), 31)
        template.intervalValue = max(template.intervalValue, 1)
        template.hour = min(max(template.hour, 0), 23)
        template.minute = min(max(template.minute, 0), 59)
        template.estimateMinutes = template.estimateMinutes.map { min(max($0, 0), 1440) }
        if let index = templates.firstIndex(where: { $0.id == template.id }) {
            templates[index] = template
        } else {
            templates.append(template)
        }
        if !template.tag.isEmpty {
            tagKinds[template.tag] = .task
        }
        save()
    }

    func deleteTemplate(id: UUID) {
        templates.removeAll { $0.id == id }
        save()
    }

    /// Used when registered items are reset to defaults, together
    /// with deleting every task tag.
    func clearAllTemplates() {
        templates = []
        save()
    }

    func setDefinitionEnabled(_ definition: TaskDefinition, _ isEnabled: Bool) {
        setDefinitionEnabled(definition.id, isEnabled)
    }

    func setDefinitionEnabled(_ id: UUID, _ isEnabled: Bool) {
        guard let index = definitions.firstIndex(where: { $0.id == id }) else { return }
        definitions[index].isEnabled = isEnabled
        save()
        if isEnabled {
            generateOccurrences()
        }
    }

    // MARK: Schedule

    /// Whether `definition` is scheduled on the logical day `day`
    /// (any time within that calendar date is accepted).
    nonisolated static func isScheduled(_ definition: TaskDefinition, on day: Date) -> Bool {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: day)
        let start = calendar.startOfDay(for: definition.startDay)
        guard day >= start else { return false }
        if let endDay = definition.endDay, day > calendar.startOfDay(for: endDay) {
            return false
        }
        let weekday = calendar.component(.weekday, from: day)
        switch definition.repeatKind {
        case .once:
            return day == start
        case .daily:
            return true
        case .normalDays:
            return DayTypeCalendar.kind(for: day, overrides: DayPeriodStore.load()) == .normal
        case .restDays:
            return DayTypeCalendar.kind(for: day, overrides: DayPeriodStore.load()) == .rest
        case .weekdays:
            return (2...6).contains(weekday)
        case .weekends:
            return weekday == 1 || weekday == 7
        case .weekly:
            return definition.weekdays.contains(weekday)
        case .monthly:
            let lastDay = calendar.range(of: .day, in: .month, for: day)?.count ?? 31
            return calendar.component(.day, from: day) == min(definition.monthDay, lastDay)
        case .everyDays:
            let diff = calendar.dateComponents([.day], from: start, to: day).day ?? 0
            return diff % max(definition.intervalValue, 1) == 0
        case .everyWeeks:
            let diff = calendar.dateComponents([.day], from: start, to: day).day ?? 0
            return diff % (7 * max(definition.intervalValue, 1)) == 0
        }
    }

    /// Scheduled days of `definition` within `from`...`through`, also clipped
    /// to the definition's start and end days. Returned as start-of-day dates
    /// in ascending order. The notification side can use this to look ahead
    /// at future occurrences that have not been generated yet.
    nonisolated static func occurrenceDates(for definition: TaskDefinition,
                                            from: Date,
                                            through: Date) -> [Date] {
        let calendar = Calendar.current
        var day = max(calendar.startOfDay(for: from),
                      calendar.startOfDay(for: definition.startDay))
        var last = calendar.startOfDay(for: through)
        if let endDay = definition.endDay {
            last = min(last, calendar.startOfDay(for: endDay))
        }
        guard day <= last else { return [] }
        var result: [Date] = []
        while day <= last {
            if isScheduled(definition, on: day) {
                result.append(day)
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }

    func occurrenceDates(for definition: TaskDefinition, from: Date, through: Date) -> [Date] {
        Self.occurrenceDates(for: definition, from: from, through: through)
    }

    /// Creates due occurrences for enabled definitions, from their start day
    /// through the logical today (or their end day, whichever is earlier).
    /// Existing occurrences are never duplicated, whatever their status, so
    /// an unfinished Monday occurrence stays on Tuesday while Wednesday's is
    /// added. Future pending occurrences that no longer match an edited
    /// definition are removed; past and today's pending occurrences are
    /// kept, and a stopped definition generates nothing new but keeps its
    /// existing pending occurrences.
    func generateOccurrences(now: Date = Date()) {
        let calendar = Calendar.current
        let logicalToday = dayBoundary.logicalDate(for: now)
        let definitionIDs = Set(definitions.map(\.id))
        var changed = false

        // Drop occurrences whose definition no longer exists.
        let beforeOrphans = occurrences.count
        occurrences.removeAll { !definitionIDs.contains($0.definitionID) }
        changed = changed || occurrences.count != beforeOrphans

        for definition in definitions where definition.isEnabled {
            // Remove future pending occurrences outside the edited schedule.
            // A remaining task from pausing is a one-off definition of its
            // own, so it is not removed by the origin definition's schedule.
            let beforeRemoval = occurrences.count
            occurrences.removeAll { occurrence in
                occurrence.definitionID == definition.id
                    && occurrence.status == .pending
                    && calendar.startOfDay(for: occurrence.scheduledDay) > logicalToday
                    && !Self.isScheduled(definition, on: occurrence.scheduledDay)
            }
            changed = changed || occurrences.count != beforeRemoval

            let existingDays = Set(
                occurrences
                    .filter { $0.definitionID == definition.id }
                    .map { calendar.startOfDay(for: $0.scheduledDay) }
            )
            let skippedDays = Set(
                (definition.skippedScheduledDays ?? []).map {
                    calendar.startOfDay(for: $0)
                }
            )
            let dueDays = Self.occurrenceDates(for: definition,
                                               from: definition.startDay,
                                               through: logicalToday)
            let missingDays = dueDays.filter {
                !existingDays.contains($0) && !skippedDays.contains($0)
            }
            guard !missingDays.isEmpty else { continue }

            // Create missing days in order. With skipping on, the first
            // created occurrence is itself pending, so later missing days
            // in the same catch-up pass are skipped rather than created
            // all at once. A pending occurrence moved to a future day, or
            // a remaining task from pausing, also blocks creation.
            // Skipped days are remembered so they are not backfilled after
            // the pending occurrence is finished.
            for day in missingDays {
                if definition.skipsNextIfPendingExists,
                   hasPendingOccurrence(forRepeatOriginID: definition.repeatOriginID) {
                    if let index = definitions.firstIndex(where: { $0.id == definition.id }) {
                        var days = definitions[index].skippedScheduledDays ?? []
                        if !days.contains(where: { calendar.startOfDay(for: $0) == day }) {
                            days.append(day)
                            definitions[index].skippedScheduledDays = days
                            changed = true
                        }
                    }
                    continue
                }
                occurrences.append(TaskOccurrence(definitionID: definition.id, scheduledDay: day))
                changed = true
            }
        }

        if changed {
            save()
        }
    }

    // MARK: Cards

    /// Cards to show now: pending occurrences scheduled up to the logical
    /// today, plus occurrences completed or skipped on the logical today.
    /// Deleted and future occurrences are not shown.
    func visibleCards(now: Date = Date()) -> [TaskCardData] {
        cards(now: now)
    }

    /// Same set as `visibleCards(now:)`; whether each card counts towards a
    /// badge is decided by the caller.
    func targetCards(now: Date = Date()) -> [TaskCardData] {
        cards(now: now)
    }

    /// Future one-off tasks and recurring tasks whose first day is still
    /// in the future. They stay out of the normal list, badge, widget,
    /// Watch and remaining counts, and are shown only in the folded
    /// "未来のタスク" editing area.
    func futureDefinitions(now: Date = Date()) -> [TaskDefinition] {
        let calendar = Calendar.current
        let logicalToday = dayBoundary.logicalDate(for: now)
        let horizon = calendar.date(byAdding: .day, value: 400, to: logicalToday) ?? logicalToday
        return definitions.filter { definition in
            guard definition.repeatKind == .once
                    || calendar.startOfDay(for: definition.startDay) > logicalToday else {
                return false
            }
            let hasDuePending = occurrences.contains {
                $0.definitionID == definition.id
                    && $0.status == .pending
                    && calendar.startOfDay(for: $0.scheduledDay) <= logicalToday
            }
            guard !hasDuePending else { return false }
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: logicalToday) ?? logicalToday
            return !Self.occurrenceDates(for: definition, from: tomorrow, through: horizon).isEmpty
        }.sorted {
            let lhs = Self.occurrenceDates(for: $0, from: logicalToday, through: horizon).first ?? .distantFuture
            let rhs = Self.occurrenceDates(for: $1, from: logicalToday, through: horizon).first ?? .distantFuture
            if lhs != rhs { return lhs < rhs }
            return $0.createdAt < $1.createdAt
        }
    }

    func nextScheduledDay(for definition: TaskDefinition, now: Date = Date()) -> Date? {
        let calendar = Calendar.current
        let logicalToday = dayBoundary.logicalDate(for: now)
        let horizon = calendar.date(byAdding: .day, value: 400, to: logicalToday) ?? logicalToday
        return Self.occurrenceDates(for: definition, from: logicalToday, through: horizon).first
    }

    private func cards(now: Date) -> [TaskCardData] {
        let calendar = Calendar.current
        let boundary = dayBoundary
        let logicalToday = boundary.logicalDate(for: now)
        let definitionsByID = Dictionary(definitions.map { ($0.id, $0) },
                                         uniquingKeysWith: { first, _ in first })
        let result = occurrences.compactMap { occurrence -> TaskCardData? in
            guard let definition = definitionsByID[occurrence.definitionID] else { return nil }
            let scheduledDay = calendar.startOfDay(for: occurrence.scheduledDay)
            guard scheduledDay <= logicalToday else { return nil }
            switch occurrence.status {
            case .pending:
                break
            case .completed, .skipped:
                let operatedDay = boundary.logicalDate(for: occurrence.operatedAt ?? scheduledDay)
                guard operatedDay == logicalToday else { return nil }
            case .deleted:
                return nil
            }
            return TaskCardData(occurrence: occurrence, definition: definition)
        }
        return result.sorted { lhs, rhs in
            let lhsDay = calendar.startOfDay(for: lhs.occurrence.scheduledDay)
            let rhsDay = calendar.startOfDay(for: rhs.occurrence.scheduledDay)
            if lhsDay != rhsDay { return lhsDay < rhsDay }
            let lhsStart = boundary.notificationStart(scheduledDay: lhsDay,
                                                      hour: lhs.definition.hour,
                                                      minute: lhs.definition.minute)
            let rhsStart = boundary.notificationStart(scheduledDay: rhsDay,
                                                      hour: rhs.definition.hour,
                                                      minute: rhs.definition.minute)
            if lhsStart != rhsStart { return lhsStart < rhsStart }
            if lhs.definition.createdAt != rhs.definition.createdAt {
                return lhs.definition.createdAt < rhs.definition.createdAt
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    // MARK: Occurrence actions

    func start(_ card: TaskCardData, at date: Date = Date()) { start(occurrenceID: card.id, at: date) }
    func start(occurrenceID: UUID, at date: Date = Date()) {
        updateOccurrence(id: occurrenceID) { occurrence in
            guard occurrence.status == .pending else { return }
            if let existing = occurrence.startedAt, existing <= date { return }
            occurrence.startedAt = date
        }
    }

    func complete(_ card: TaskCardData, at date: Date = Date()) { complete(occurrenceID: card.id, at: date) }
    func complete(_ occurrence: TaskOccurrence, at date: Date = Date()) { complete(occurrenceID: occurrence.id, at: date) }
    func complete(occurrenceID: UUID, at date: Date = Date()) {
        var actual: Int?
        var definitionID: UUID?
        updateOccurrence(id: occurrenceID) { occurrence in
            if let startedAt = occurrence.startedAt, date >= startedAt {
                actual = Int(date.timeIntervalSince(startedAt))
                occurrence.actualSeconds = actual
            }
            definitionID = occurrence.definitionID
            occurrence.status = .completed
            occurrence.completedAt = date
            occurrence.skippedAt = nil
            occurrence.startedAt = nil
        }
        if let definitionID,
           let definition = definitions.first(where: { $0.id == definitionID }) {
            DoneHistoryStore.record(kind: .task, sourceID: occurrenceID,
                                    name: definition.text, at: date)
        }
        if let actual, let definitionID,
           let index = definitions.firstIndex(where: { $0.id == definitionID }) {
            definitions[index].lastActualSeconds = actual
            save()
        }
    }

    /// Whether any pending occurrence belongs to the repeat definition
    /// `originID`, including a remaining task created by pausing.
    func hasPendingOccurrence(forRepeatOriginID originID: UUID) -> Bool {
        let definitionsByID = Dictionary(definitions.map { ($0.id, $0) },
                                         uniquingKeysWith: { first, _ in first })
        return occurrences.contains { occurrence in
            occurrence.status == .pending
                && definitionsByID[occurrence.definitionID]?.repeatOriginID == originID
        }
    }

    @discardableResult
    func pause(_ card: TaskCardData, at date: Date = Date()) -> Bool {
        pause(occurrenceID: card.id, at: date)
    }

    /// Pauses a started task in the Taskuma style: the current occurrence
    /// is completed with its actual duration, and one new pending
    /// one-off task is created for the remaining estimate. Remaining time
    /// is clamped at zero, and a zero-minute remaining task is still
    /// created. The remaining task keeps the origin repeat definition ID
    /// so it can be recognised as belonging to that repeat, but it is not
    /// itself a repeat definition.
    @discardableResult
    func pause(occurrenceID: UUID, at date: Date = Date()) -> Bool {
        var state = State(tagKinds: tagKinds, definitions: definitions,
                          occurrences: occurrences, templates: templates)
        guard Self.pauseInState(&state, occurrenceID: occurrenceID, at: date) else { return false }
        definitions = state.definitions
        occurrences = state.occurrences
        save()
        return true
    }

    private nonisolated static func pauseInState(_ state: inout State,
                                                 occurrenceID: UUID,
                                                 at date: Date) -> Bool {
        guard let occurrenceIndex = state.occurrences.firstIndex(where: { $0.id == occurrenceID }),
              state.occurrences[occurrenceIndex].status == .pending,
              let startedAt = state.occurrences[occurrenceIndex].startedAt,
              date >= startedAt,
              let definitionIndex = state.definitions.firstIndex(where: {
                  $0.id == state.occurrences[occurrenceIndex].definitionID
              }) else {
            return false
        }
        let definition = state.definitions[definitionIndex]
        let occurrence = state.occurrences[occurrenceIndex]
        let actual = Int(date.timeIntervalSince(startedAt))
        let estimateSeconds = (definition.estimateMinutes ?? 0) * 60
        let remainingSeconds = max(0, estimateSeconds - actual)
        let remainingMinutes = (remainingSeconds + 59) / 60

        state.occurrences[occurrenceIndex].actualSeconds = actual
        state.occurrences[occurrenceIndex].status = .completed
        state.occurrences[occurrenceIndex].completedAt = date
        state.occurrences[occurrenceIndex].skippedAt = nil
        state.occurrences[occurrenceIndex].startedAt = nil
        state.definitions[definitionIndex].lastActualSeconds = actual

        let memo = [definition.memo, occurrence.extraMemo]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        let remainingDefinition = TaskDefinition(
            tag: definition.tag,
            text: definition.text,
            memo: memo,
            hour: definition.hour,
            minute: definition.minute,
            repeatKind: .once,
            startDay: DayBoundary.current.logicalDate(for: date),
            isEnabled: true,
            estimateMinutes: remainingMinutes,
            skipNextIfPendingExists: true,
            originDefinitionID: definition.repeatOriginID,
            photoFileName: definition.photoFileName
        )
        state.definitions.append(remainingDefinition)
        state.occurrences.append(TaskOccurrence(
            definitionID: remainingDefinition.id,
            scheduledDay: remainingDefinition.startDay
        ))
        return true
    }

    func skip(_ card: TaskCardData, at date: Date = Date()) { skip(occurrenceID: card.id, at: date) }
    func skip(_ occurrence: TaskOccurrence, at date: Date = Date()) { skip(occurrenceID: occurrence.id, at: date) }
    func skip(occurrenceID: UUID, at date: Date = Date()) {
        updateOccurrence(id: occurrenceID) { occurrence in
            occurrence.status = .skipped
            occurrence.skippedAt = date
            occurrence.completedAt = nil
            occurrence.startedAt = nil
        }
        DoneHistoryStore.removeAll(kind: .task, sourceID: occurrenceID)
    }

    func deleteOccurrence(_ card: TaskCardData) { deleteOccurrence(occurrenceID: card.id) }
    func deleteOccurrence(_ occurrence: TaskOccurrence) { deleteOccurrence(occurrenceID: occurrence.id) }
    func deleteOccurrence(occurrenceID: UUID) {
        updateOccurrence(id: occurrenceID) { occurrence in
            occurrence.status = .deleted
        }
        DoneHistoryStore.removeAll(kind: .task, sourceID: occurrenceID)
    }

    func reopen(_ card: TaskCardData) { reopen(occurrenceID: card.id) }
    func reopen(_ occurrence: TaskOccurrence) { reopen(occurrenceID: occurrence.id) }
    func reopen(occurrenceID: UUID) {
        updateOccurrence(id: occurrenceID) { occurrence in
            occurrence.status = .pending
            occurrence.completedAt = nil
            occurrence.skippedAt = nil
            occurrence.startedAt = nil
            occurrence.actualSeconds = nil
        }
        DoneHistoryStore.removeAll(kind: .task, sourceID: occurrenceID)
    }

    func setExtraMemo(_ memo: String, for card: TaskCardData) {
        setExtraMemo(memo, forOccurrenceID: card.id)
    }

    func setExtraMemo(_ memo: String, for occurrence: TaskOccurrence) {
        setExtraMemo(memo, forOccurrenceID: occurrence.id)
    }

    func setExtraMemo(_ memo: String, forOccurrenceID id: UUID) {
        updateOccurrence(id: id) { occurrence in
            occurrence.extraMemo = memo.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func updateOccurrence(id: UUID, _ change: (inout TaskOccurrence) -> Void) {
        guard let index = occurrences.firstIndex(where: { $0.id == id }) else { return }
        change(&occurrences[index])
        save()
    }
}

// MARK: - Row / card views

private func taskScheduleText(for card: TaskCardData) -> String {
    let calendar = Calendar.current
    let scheduledDay = calendar.startOfDay(for: card.occurrence.scheduledDay)
    let logicalToday = DayBoundary.current.logicalDate(for: Date())
    let time = card.definition.timeText
    if scheduledDay == logicalToday {
        return "今日 \(time)"
    }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ja_JP")
    formatter.dateFormat = calendar.component(.year, from: scheduledDay)
        == calendar.component(.year, from: logicalToday) ? "M/d" : "yyyy/M/d"
    let dayText = formatter.string(from: scheduledDay)
    if scheduledDay < logicalToday {
        return "\(dayText)分 \(time)"
    }
    return "\(dayText) \(time)"
}

func taskTimingText(for card: TaskCardData) -> String? {
    var parts: [String] = []
    if let estimate = card.definition.estimateMinutes {
        parts.append("目安\(estimate)分")
    }
    if let lastActual = card.definition.lastActualSeconds {
        parts.append("前回\(actualDurationText(lastActual))")
    }
    if let startedAt = card.occurrence.startedAt, card.isPending {
        parts.append("開始中 " + startedAt.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
    }
    return parts.isEmpty ? nil : parts.joined(separator: "・")
}

private struct TaskStatusMark: View {
    let card: TaskCardData

    var body: some View {
        if card.isCompleted {
            Label("完了", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else if card.isSkipped {
            Label("やらない", systemImage: "moon.fill")
                .foregroundStyle(.indigo)
        }
    }
}

struct TaskRow: View {
    let card: TaskCardData
    var isSimple: Bool = false
    var tagColors: [String: String] = [:]
    var onStart: (() -> Void)? = nil
    var onComplete: (() -> Void)? = nil
    var onPause: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            if card.definition.photoFileName != nil {
                TaskPhotoView(fileName: card.definition.photoFileName,
                              width: isSimple ? 32 : 42,
                              height: isSimple ? 32 : 42,
                              cornerRadius: 10)
            } else if !isSimple {
                Image(systemName: "checklist")
                    .font(.title3)
                    .foregroundStyle(.teal)
                    .frame(width: 42, height: 42)
                    .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(card.definition.text)
                        .font(.body.weight(.semibold))
                        .strikethrough(card.isCompleted)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    TaskStatusMark(card: card)
                        .font(.caption)
                        .fixedSize()
                }
                HStack(spacing: 6) {
                    TagNamesText(tags: [card.definition.tag], tagColors: tagColors)
                    Text(taskScheduleText(for: card))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !isSimple, !card.displayMemo.isEmpty {
                    Text(card.displayMemo)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let timing = taskTimingText(for: card) {
                    Text(timing)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if card.isPending, card.occurrence.startedAt == nil, let onStart {
                Button { onStart() } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.teal)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(card.definition.text)を開始")
            } else if card.isPending, card.occurrence.startedAt != nil {
                if let onPause {
                    Button { onPause() } label: {
                        Image(systemName: "pause.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(card.definition.text)を一時停止")
                }
                if let onComplete {
                    Button { onComplete() } label: {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.green)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(card.definition.text)を完了")
                }
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, isSimple ? 1 : 3)
        .opacity(card.isPending ? 1 : 0.5)
    }
}

struct TaskCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let card: TaskCardData
    var tagColors: [String: String] = [:]
    var onStart: (() -> Void)? = nil
    var onComplete: (() -> Void)? = nil
    var onPause: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "checklist")
                    .font(.title3)
                    .foregroundStyle(.teal)
                Spacer()
                if card.isPending, card.occurrence.startedAt == nil, let onStart {
                    Button { onStart() } label: {
                        Image(systemName: "play.circle.fill")
                            .foregroundStyle(.teal)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(card.definition.text)を開始")
                } else if card.isPending, card.occurrence.startedAt != nil {
                    if let onPause {
                        Button { onPause() } label: {
                            Image(systemName: "pause.circle.fill")
                                .foregroundStyle(.orange)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(card.definition.text)を一時停止")
                    }
                    if let onComplete {
                        Button { onComplete() } label: {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("\(card.definition.text)を完了")
                    }
                }
                TaskStatusMark(card: card)
                    .font(.caption)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            if card.definition.photoFileName != nil {
                TaskPhotoView(fileName: card.definition.photoFileName,
                              width: nil, height: 84, cornerRadius: 12)
            }
            Text(card.definition.text)
                .font(.headline)
                .strikethrough(card.isCompleted)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
            Spacer(minLength: 0)
            TagNamesText(tags: [card.definition.tag], tagColors: tagColors)
            if !card.displayMemo.isEmpty {
                Text(card.displayMemo)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(taskScheduleText(for: card))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let timing = taskTimingText(for: card) {
                Text(timing)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .leading)
        .padding(14)
        .background((colorScheme == .dark
                        ? Color(red: 0.17, green: 0.16, blue: 0.21)
                        : Color(red: 1.0, green: 0.98, blue: 0.93)).opacity(colorScheme == .dark ? 0.94 : 0.92),
                    in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: Color.brown.opacity(0.15), radius: 4, y: 2)
        .opacity(card.isPending ? 1 : 0.5)
    }
}

// MARK: - Definition edit view

struct TaskDefinitionEditView: View {
    @Environment(\.dismiss) private var dismiss

    private let definition: TaskDefinition?
    private let tagOptions: [String]
    /// When set, this screen edits the template itself instead of a
    /// task: the fields start from the template, a template-name
    /// field is shown, and saving calls `onSaveTemplate`.
    private let editingTemplate: TaskTemplate?
    private let onUpsertTemplate: ((TaskTemplate) -> Void)?
    private let onDeleteTemplate: ((UUID) -> Void)?
    private let onSave: (TaskDefinition) -> Void
    private let onDelete: (() -> Void)?

    private static let newTagValue = "\u{0}new-tag"

    @State private var text: String
    @State private var memo: String
    @State private var selectedTag: String
    @State private var newTag: String
    @State private var time: Date
    @State private var repeatKind: TaskRepeatKind
    @State private var weekdays: Set<Int>
    @State private var monthDay: Int
    @State private var intervalValue: Int
    @State private var startDay: Date
    @State private var hasEndDay: Bool
    @State private var endDay: Date
    @State private var isEnabled: Bool
    @State private var skipNextIfPendingExists: Bool
    @State private var hasEstimate: Bool
    @State private var estimateText: String
    @State private var scheduledDateTime: Date
    @State private var showsDeleteConfirmation = false
    /// Draft photo (already compressed). Written to TaskPhotoStore
    /// only when saving, so cancelling changes nothing.
    @State private var photoData: Data?
    @State private var photoChanged = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var photoMessage: String?
    /// Templates offered at the top of the add-task screen. Kept
    /// locally so editing or deleting one from the list updates the
    /// list right away; changes also go to the store via callbacks.
    @State private var templates: [TaskTemplate]
    @State private var templateName: String
    @State private var appliedTemplateID: UUID?
    @State private var editingTemplateItem: TaskTemplate?
    @State private var templateToDelete: TaskTemplate?

    init(definition: TaskDefinition?,
         taskTags: [String],
         initialTag: String?,
         templates: [TaskTemplate] = [],
         editingTemplate: TaskTemplate? = nil,
         onUpsertTemplate: ((TaskTemplate) -> Void)? = nil,
         onDeleteTemplate: ((UUID) -> Void)? = nil,
         onSave: @escaping (TaskDefinition) -> Void,
         onDelete: (() -> Void)? = nil) {
        self.editingTemplate = editingTemplate
        self.onUpsertTemplate = onUpsertTemplate
        self.onDeleteTemplate = onDeleteTemplate
        self.onSave = onSave
        self.onDelete = onDelete
        // Editing a template reuses the task fields, seeded from a
        // throwaway definition built from the template.
        let definition = editingTemplate.map { template in
            TaskDefinition(
                tag: template.tag,
                text: template.text,
                memo: template.memo,
                hour: template.hour,
                minute: template.minute,
                repeatKind: template.repeatKind,
                weekdays: template.weekdays,
                monthDay: template.monthDay,
                intervalValue: template.intervalValue,
                startDay: DayBoundary.current.logicalDate(for: Date()),
                estimateMinutes: template.estimateMinutes,
                skipNextIfPendingExists: template.skipNextIfPendingExists,
                photoFileName: template.photoFileName
            )
        } ?? definition
        self.definition = definition

        var options: [String] = []
        for tag in taskTags + templates.map(\.tag)
            + [definition?.tag, initialTag].compactMap({ $0 }) {
            let name = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, !options.contains(name) { options.append(name) }
        }
        self.tagOptions = options

        let calendar = Calendar.current
        let logicalToday = DayBoundary.current.logicalDate(for: Date())
        let start = definition?.startDay ?? logicalToday
        _text = State(initialValue: definition?.text ?? "")
        _memo = State(initialValue: definition?.memo ?? "")
        let candidateTag = (definition?.tag ?? initialTag ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        _selectedTag = State(initialValue: options.contains(candidateTag)
            ? candidateTag
            : (options.first ?? Self.newTagValue))
        _newTag = State(initialValue: "")
        _time = State(initialValue: calendar.date(bySettingHour: definition?.hour ?? 9,
                                                  minute: definition?.minute ?? 0,
                                                  second: 0,
                                                  of: Date()) ?? Date())
        _repeatKind = State(initialValue: definition?.repeatKind ?? .once)
        _weekdays = State(initialValue: Set(definition?.weekdays
            ?? [calendar.component(.weekday, from: logicalToday)]))
        _monthDay = State(initialValue: definition?.monthDay
            ?? calendar.component(.day, from: logicalToday))
        _intervalValue = State(initialValue: definition?.intervalValue ?? 2)
        _startDay = State(initialValue: start)
        _hasEndDay = State(initialValue: definition?.endDay != nil)
        _endDay = State(initialValue: definition?.endDay ?? start)
        _isEnabled = State(initialValue: definition?.isEnabled ?? true)
        _skipNextIfPendingExists = State(
            initialValue: definition?.skipsNextIfPendingExists ?? true
        )
        _hasEstimate = State(initialValue: definition?.estimateMinutes != nil)
        _estimateText = State(initialValue: String(definition?.estimateMinutes ?? 10))
        _scheduledDateTime = State(initialValue: DayBoundary.current.notificationStart(
            scheduledDay: start,
            hour: definition?.hour ?? 9,
            minute: definition?.minute ?? 0
        ))
        _photoData = State(initialValue: TaskPhotoStore.loadData(
            fileName: definition?.photoFileName
        ))
        _templates = State(initialValue: templates)
        _templateName = State(initialValue: editingTemplate?.name ?? "")
    }

    private var tagName: String {
        selectedTag == Self.newTagValue
            ? newTag.trimmingCharacters(in: .whitespacesAndNewlines)
            : selectedTag
    }

    private var validationMessage: String? {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "文言を入力してください。"
        }
        if tagName.isEmpty {
            return "タグを選ぶか、新しいタグ名を入力してください。"
        }
        if repeatKind == .weekly, weekdays.isEmpty {
            return "曜日を1つ以上選んでください。"
        }
        if hasEndDay, Calendar.current.startOfDay(for: endDay) < Calendar.current.startOfDay(for: startDay) {
            return "終了日は開始日以降にしてください。"
        }
        if hasEstimate {
            guard let estimate = Int(estimateText.trimmingCharacters(in: .whitespacesAndNewlines)),
                  (0...1440).contains(estimate) else {
                return "目安時間は0分から1440分で入力してください。"
            }
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if editingTemplate != nil {
                    Section("テンプレート名") {
                        TextField("テンプレート名", text: $templateName)
                    }
                } else if definition == nil {
                    templateSection
                }
                Section {
                    TextField("文言", text: $text)
                    TextField("メモ（任意）", text: $memo, axis: .vertical)
                        .lineLimit(1...3)
                }
                Section("写真") {
                    if let photoData, let image = UIImage(data: photoData) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(height: 180)
                            .frame(maxWidth: .infinity)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .listRowInsets(EdgeInsets())
                    }
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label(photoData == nil ? "写真を選ぶ" : "写真を変える",
                              systemImage: "photo")
                    }
                    .onChange(of: pickerItem) { _, item in
                        guard let item else { return }
                        Task {
                            if let data = try? await item.loadTransferable(type: Data.self),
                               let compressed = TaskPhotoStore.compressedData(from: data) {
                                photoData = compressed
                                photoChanged = true
                                photoMessage = nil
                            } else {
                                photoMessage = "写真を読み込めませんでした。"
                            }
                            pickerItem = nil
                        }
                    }
                    if photoData != nil {
                        Button(role: .destructive) {
                            photoData = nil
                            photoChanged = true
                            photoMessage = nil
                        } label: {
                            Label("写真を外す", systemImage: "trash")
                        }
                    }
                    if let photoMessage {
                        Text(photoMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                Section("タグ") {
                    if tagOptions.isEmpty {
                        TextField("新しいタグ名", text: $newTag)
                    } else {
                        Picker("タグ", selection: $selectedTag) {
                            ForEach(tagOptions, id: \.self) { tag in
                                Text(tag).tag(tag)
                            }
                            Text("新しいタグ…").tag(Self.newTagValue)
                        }
                        if selectedTag == Self.newTagValue {
                            TextField("新しいタグ名", text: $newTag)
                        }
                    }
                }
                Section {
                    if repeatKind == .once, editingTemplate == nil {
                        DatePicker("開始日時", selection: $scheduledDateTime,
                                   displayedComponents: [.date, .hourAndMinute])
                    } else {
                        DatePicker("開始時刻", selection: $time, displayedComponents: .hourAndMinute)
                    }
                    Toggle("目安時間を設定", isOn: $hasEstimate)
                    if hasEstimate {
                        HStack {
                            Text("目安時間")
                            Spacer()
                            TextField("分", text: $estimateText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 80)
                            Text("分").foregroundStyle(.secondary)
                        }
                    }
                    if let lastActual = definition?.lastActualSeconds {
                        LabeledContent("前回の実際時間", value: actualDurationText(lastActual))
                    }
                    Picker("繰り返し", selection: $repeatKind) {
                        ForEach(TaskRepeatKind.allCases) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    if repeatKind == .normalDays || repeatKind == .restDays {
                        Text("通常の日／休みの日は、土日・祝日と記録カレンダーで登録した期間で決まります。平日・土日は曜日のみです。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if repeatKind == .weekly {
                        weekdayPicker
                    }
                    if repeatKind == .monthly {
                        Stepper("毎月\(monthDay)日", value: $monthDay, in: 1...31)
                    }
                    if repeatKind == .everyDays {
                        Stepper("\(intervalValue)日ごと", value: $intervalValue, in: 1...365)
                    }
                    if repeatKind == .everyWeeks {
                        Stepper("\(intervalValue)週間ごと", value: $intervalValue, in: 1...52)
                    }
                }
                if editingTemplate == nil || repeatKind != .once {
                    Section {
                        if editingTemplate == nil {
                            if repeatKind != .once {
                                DatePicker("開始日", selection: $startDay, displayedComponents: .date)
                            }
                            Toggle("終了日を指定", isOn: $hasEndDay)
                            if hasEndDay {
                                DatePicker("終了日", selection: $endDay, displayedComponents: .date)
                            }
                            Toggle("繰り返し有効", isOn: $isEnabled)
                        }
                        if repeatKind != .once {
                            Toggle("未完了が残っていたら次回分を作らない",
                                   isOn: $skipNextIfPendingExists)
                        }
                    }
                }
                if let validationMessage {
                    Section {
                        Text(validationMessage)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                if definition != nil, onDelete != nil {
                    Section {
                        Button(editingTemplate == nil
                                   ? "このタスクを削除" : "このテンプレートを削除",
                               role: .destructive) {
                            showsDeleteConfirmation = true
                        }
                    }
                }
            }
            .navigationTitle(editingTemplate != nil
                                 ? "テンプレートを編集"
                                 : (definition == nil ? "新しいタスク" : "タスクを編集"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(validationMessage != nil)
                }
            }
            .confirmationDialog(editingTemplate == nil
                                    ? "このタスクを削除しますか？"
                                    : "このテンプレートを削除しますか？",
                                isPresented: $showsDeleteConfirmation,
                                titleVisibility: .visible) {
                Button("削除", role: .destructive) {
                    onDelete?()
                    dismiss()
                }
                Button("キャンセル", role: .cancel) {}
            }
            .sheet(item: $editingTemplateItem) { template in
                TaskDefinitionEditView(
                    definition: nil,
                    taskTags: tagOptions,
                    initialTag: template.tag,
                    editingTemplate: template,
                    onUpsertTemplate: { updated in
                        upsertTemplate(updated)
                    },
                    onSave: { _ in },
                    onDelete: {
                        deleteTemplate(template)
                    }
                )
            }
            .confirmationDialog("このテンプレートを削除しますか？",
                                isPresented: Binding(
                                    get: { templateToDelete != nil },
                                    set: { if !$0 { templateToDelete = nil } }
                                ),
                                titleVisibility: .visible) {
                Button("削除", role: .destructive) {
                    if let templateToDelete {
                        deleteTemplate(templateToDelete)
                    }
                    templateToDelete = nil
                }
                Button("キャンセル", role: .cancel) { templateToDelete = nil }
            } message: {
                Text(templateToDelete.map { "「\($0.name)」を削除します。登録済みのタスクは消えません。" } ?? "")
            }
        }
    }

    // MARK: Templates in the add-task screen

    @ViewBuilder
    private var templateSection: some View {
        Section {
            if templates.isEmpty {
                Text("タスクを長押しして「テンプレートに保存」すると、ここから選んでタスク名だけ変えて登録できます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(templates) { template in
                    Button {
                        applyTemplate(template)
                    } label: {
                        HStack(spacing: 10) {
                            if template.photoFileName != nil {
                                TaskPhotoView(fileName: template.photoFileName,
                                              width: 36, height: 36, cornerRadius: 8)
                            } else {
                                Image(systemName: "doc.on.doc")
                                    .foregroundStyle(.teal)
                                    .frame(width: 36, height: 36)
                                    .background(Color.teal.opacity(0.12),
                                                in: RoundedRectangle(cornerRadius: 8))
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(template.name)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(template.summaryText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if appliedTemplateID == template.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.teal)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            editingTemplateItem = template
                        } label: {
                            Label("テンプレートを編集", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            templateToDelete = template
                        } label: {
                            Label("テンプレートを削除", systemImage: "trash")
                        }
                    }
                }
            }
        } header: {
            Text("テンプレート")
        } footer: {
            if !templates.isEmpty {
                Text("選ぶと設定が入ります。長押しでテンプレート自体の編集と削除ができます。")
            }
        }
    }

    /// Fills every field from the template, leaving only the task
    /// name to change. Dates start from the logical today.
    private func applyTemplate(_ template: TaskTemplate) {
        let calendar = Calendar.current
        let logicalToday = DayBoundary.current.logicalDate(for: Date())
        text = template.text
        memo = template.memo
        if tagOptions.contains(template.tag) {
            selectedTag = template.tag
        } else {
            selectedTag = Self.newTagValue
            newTag = template.tag
        }
        time = calendar.date(bySettingHour: template.hour,
                             minute: template.minute,
                             second: 0,
                             of: Date()) ?? Date()
        repeatKind = template.repeatKind
        weekdays = Set(template.weekdays)
        monthDay = template.monthDay
        intervalValue = template.intervalValue
        startDay = logicalToday
        hasEndDay = false
        endDay = logicalToday
        isEnabled = true
        skipNextIfPendingExists = template.skipsNextIfPendingExists
        hasEstimate = template.estimateMinutes != nil
        estimateText = String(template.estimateMinutes ?? 10)
        scheduledDateTime = DayBoundary.current.notificationStart(
            scheduledDay: logicalToday,
            hour: template.hour,
            minute: template.minute
        )
        photoData = TaskPhotoStore.loadData(fileName: template.photoFileName)
        // Saving writes a copy of the photo for the new task, so the
        // task and the template do not share one file afterwards.
        photoChanged = true
        photoMessage = nil
        appliedTemplateID = template.id
    }

    private func upsertTemplate(_ template: TaskTemplate) {
        if let index = templates.firstIndex(where: { $0.id == template.id }) {
            templates[index] = template
        } else {
            templates.append(template)
        }
        onUpsertTemplate?(template)
    }

    private func deleteTemplate(_ template: TaskTemplate) {
        templates.removeAll { $0.id == template.id }
        if appliedTemplateID == template.id {
            appliedTemplateID = nil
        }
        onDeleteTemplate?(template.id)
    }

    private var weekdayPicker: some View {
        HStack(spacing: 6) {
            ForEach(1...7, id: \.self) { weekday in
                let isSelected = weekdays.contains(weekday)
                Button {
                    if isSelected {
                        weekdays.remove(weekday)
                    } else {
                        weekdays.insert(weekday)
                    }
                } label: {
                    Text(taskWeekdayLabel(weekday))
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .background(isSelected ? Color.teal : Color.secondary.opacity(0.15),
                                    in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func save() {
        guard validationMessage == nil else { return }
        if let editingTemplate {
            saveTemplate(editingTemplate)
            return
        }
        var photoFileName = definition?.photoFileName
        if photoChanged {
            if let photoData {
                guard let savedName = TaskPhotoStore.save(data: photoData) else {
                    photoMessage = "写真を保存できませんでした。"
                    return
                }
                photoFileName = savedName
            } else {
                photoFileName = nil
            }
        }
        let calendar = Calendar.current
        let isOnce = repeatKind == .once
        let savedStartDay = isOnce
            ? DayBoundary.current.logicalDate(for: scheduledDateTime)
            : startDay
        let savedTime = isOnce ? scheduledDateTime : time
        let saved = TaskDefinition(
            id: definition?.id ?? UUID(),
            tag: tagName,
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            memo: memo.trimmingCharacters(in: .whitespacesAndNewlines),
            hour: calendar.component(.hour, from: savedTime),
            minute: calendar.component(.minute, from: savedTime),
            repeatKind: repeatKind,
            weekdays: Array(weekdays),
            monthDay: monthDay,
            intervalValue: intervalValue,
            startDay: savedStartDay,
            endDay: hasEndDay ? endDay : nil,
            isEnabled: isEnabled,
            createdAt: definition?.createdAt ?? Date(),
            estimateMinutes: hasEstimate
                ? Int(estimateText.trimmingCharacters(in: .whitespacesAndNewlines))
                : nil,
            lastActualSeconds: definition?.lastActualSeconds,
            skipNextIfPendingExists: skipNextIfPendingExists,
            originDefinitionID: definition?.originDefinitionID,
            skippedScheduledDays: definition?.skippedScheduledDays,
            photoFileName: photoFileName
        )
        onSave(saved)
        dismiss()
    }

    private func saveTemplate(_ editingTemplate: TaskTemplate) {
        var photoFileName = editingTemplate.photoFileName
        if photoChanged {
            if let photoData {
                guard let savedName = TaskPhotoStore.save(data: photoData) else {
                    photoMessage = "写真を保存できませんでした。"
                    return
                }
                photoFileName = savedName
            } else {
                photoFileName = nil
            }
        }
        let calendar = Calendar.current
        let trimmedName = templateName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = TaskTemplate(
            id: editingTemplate.id,
            name: trimmedName.isEmpty ? trimmedText : trimmedName,
            tag: tagName,
            text: trimmedText,
            memo: memo.trimmingCharacters(in: .whitespacesAndNewlines),
            hour: calendar.component(.hour, from: time),
            minute: calendar.component(.minute, from: time),
            repeatKind: repeatKind,
            weekdays: Array(weekdays),
            monthDay: monthDay,
            intervalValue: intervalValue,
            estimateMinutes: hasEstimate
                ? Int(estimateText.trimmingCharacters(in: .whitespacesAndNewlines))
                : nil,
            skipNextIfPendingExists: skipNextIfPendingExists,
            photoFileName: photoFileName,
            createdAt: editingTemplate.createdAt
        )
        onUpsertTemplate?(saved)
        dismiss()
    }
}

// MARK: - Occurrence edit view

struct TaskOccurrenceEditView: View {
    @Environment(\.dismiss) private var dismiss

    let card: TaskCardData
    let onSaveMemo: (String) -> Void
    var onPause: (() -> Void)? = nil
    let onEditDefinition: () -> Void

    @State private var extraMemo: String

    init(card: TaskCardData,
         onSaveMemo: @escaping (String) -> Void,
         onPause: (() -> Void)? = nil,
         onEditDefinition: @escaping () -> Void) {
        self.card = card
        self.onSaveMemo = onSaveMemo
        self.onPause = onPause
        self.onEditDefinition = onEditDefinition
        _extraMemo = State(initialValue: card.occurrence.extraMemo)
    }

    var body: some View {
        NavigationStack {
            Form {
                if card.definition.photoFileName != nil {
                    Section {
                        TaskPhotoView(fileName: card.definition.photoFileName,
                                      width: nil, height: 220, cornerRadius: 16)
                            .listRowInsets(EdgeInsets())
                    }
                }
                Section {
                    Text(card.definition.text)
                        .font(.body.weight(.semibold))
                    HStack(spacing: 6) {
                        TagNamesText(tags: [card.definition.tag], tagColors: [:])
                        Text(taskScheduleText(for: card))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let estimate = card.definition.estimateMinutes {
                        LabeledContent("目安時間", value: "\(estimate)分")
                    }
                    if let lastActual = card.definition.lastActualSeconds {
                        LabeledContent("前回の実際時間", value: actualDurationText(lastActual))
                    }
                    if let startedAt = card.occurrence.startedAt, card.isPending {
                        LabeledContent("開始", value: startedAt.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                    }
                    if !card.definition.memo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        LabeledContent("メモ") {
                            Text(card.definition.memo)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
                Section("今回分の追記メモ") {
                    TextEditor(text: $extraMemo)
                        .frame(minHeight: 80)
                }
                if card.isPending, card.occurrence.startedAt != nil, let onPause {
                    Section {
                        Button {
                            onPause()
                            dismiss()
                        } label: {
                            Label("一時停止", systemImage: "pause.circle.fill")
                        }
                    }
                }
                Section {
                    Button {
                        onSaveMemo(extraMemo.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                        // Let this sheet close before the caller presents the
                        // definition editor.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            onEditDefinition()
                        }
                    } label: {
                        Label("繰り返し設定を開く", systemImage: "repeat")
                    }
                }
            }
            .navigationTitle("タスク")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSaveMemo(extraMemo.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    }
                }
            }
        }
    }
}
